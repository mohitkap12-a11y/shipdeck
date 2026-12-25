import Foundation

// Pure decisions about the live picture: what changed, what to ask for next,
// and where a bar sits on the timeline. No clocks and no network in here.

// MARK: - What changed

public enum Changes {
    /// Compares two answers for the same repository.
    /// The first sync has nothing to compare with, so it reports only runs that finished lately, for the feed.
    public static func events(
        repo: Repo, oldPulls: [PullRequest]?, newPulls: [PullRequest], oldRuns: [WorkflowRun]?, newRuns: [WorkflowRun], now: Date
    ) -> [DeckEvent] {
        var out: [DeckEvent] = []

        if let oldPulls {
            let known = Set(oldPulls.map(\.number))
            for p in newPulls where p.state.isOpen && !known.contains(p.number) && now.timeIntervalSince(p.createdAt) < 3600 {
                out.append(DeckEvent(kind: .pullOpened, date: p.createdAt, repoID: repo.id, repoName: repo.name, pull: p.number, title: "\(p.author) opened a pull request", detail: p.title))
            }
        }

        let before = Dictionary((oldRuns ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for run in newRuns {
            let old = before[run.id]
            let pull = newPulls.first { run.belongs(to: $0) }?.number ?? run.pulls.first
            func event(_ kind: DeckEvent.Kind, _ words: String, _ date: Date) -> DeckEvent {
                DeckEvent(kind: kind, date: date, repoID: repo.id, repoName: repo.name, pull: pull, runID: run.id, title: "\(run.name) \(words)", detail: run.title)
            }
            let wasLive = old.map { $0.state.isLive || $0.attempt < run.attempt }
            let isNews = oldRuns == nil ? now.timeIntervalSince(run.updatedAt) < 86_400 : (wasLive ?? true)
            guard isNews else { continue }

            switch run.state {
            case .passed: out.append(event(.runPassed, "passed", run.updatedAt))
            case .failed: out.append(event(.runFailed, "failed", run.updatedAt))
            case .cancelled: out.append(event(.runCancelled, "was cancelled", run.updatedAt))
            case .waiting, .running: if oldRuns != nil, old == nil || (old?.attempt ?? 0) < run.attempt { out.append(event(.runStarted, "started", run.startedAt)) }
            case .skipped: break
            }
        }
        return out.sorted { $0.date > $1.date }
    }

    /// A pull request that left the open list was merged or closed.
    public static func finished(repo: Repo, _ pull: PullRequest) -> DeckEvent? {
        guard let date = pull.closedAt else { return nil }
        let merged = pull.state == .merged
        return DeckEvent(
            kind: merged ? .pullMerged : .pullClosed, date: date, repoID: repo.id, repoName: repo.name, pull: pull.number,
            title: merged ? "#\(pull.number) was merged" : "#\(pull.number) was closed", detail: pull.title
        )
    }
}

// MARK: - How often to ask

public enum Pace {
    public enum Heat: Int, Comparable, Sendable {
        case cold, warm, hot
        public static func < (a: Heat, b: Heat) -> Bool { a.rawValue < b.rawValue }
    }

    /// A repository is hot while something runs in it or you are looking at it.
    public static func heat(hasLiveRun: Bool, isSelected: Bool, lastActivity: Date?, now: Date) -> Heat {
        if hasLiveRun || isSelected { return .hot }
        guard let lastActivity else { return .cold }
        let age = now.timeIntervalSince(lastActivity)
        return age < 900 ? .hot : age < 7 * 86_400 ? .warm : .cold
    }

    /// Seconds between two checks of one repository.
    public static func interval(_ heat: Heat, windowVisible: Bool, rate: RateLimit?) -> TimeInterval {
        var seconds: TimeInterval
        switch heat {
        case .hot: seconds = windowVisible ? 5 : 15
        case .warm: seconds = windowVisible ? 45 : 120
        case .cold: seconds = 600
        }
        // Slow down before GitHub makes us.
        if let rate, rate.limit > 0 {
            let left = Double(rate.remaining) / Double(rate.limit)
            if left < 0.05 { seconds *= 8 } else if left < 0.2 { seconds *= 3 }
        }
        return seconds
    }
}

// MARK: - How long things take

public enum Estimate {
    /// The middle duration of the last finished runs of the same workflow.
    public static func duration(of run: WorkflowRun, in history: [WorkflowRun]) -> TimeInterval? {
        median(history.filter { $0.workflowID == run.workflowID && $0.state == .passed && $0.id != run.id && $0.attempt == 1 }.compactMap(\.duration))
    }

    public static func remaining(_ run: WorkflowRun, in history: [WorkflowRun], now: Date) -> TimeInterval? {
        guard run.state == .running, let total = duration(of: run, in: history) else { return nil }
        return max(0, total - now.timeIntervalSince(run.startedAt))
    }

    public static func median(_ values: [TimeInterval]) -> TimeInterval? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2
    }
}

// MARK: - Whether a pull request can be merged

public enum Readiness: Equatable, Sendable {
    case merged, closed, draft
    case failing(Int, passed: Int)
    case running(left: Int)
    case conflicts
    case blocked
    case ready(checks: Int)

    public static func of(_ pull: PullRequest, detail: PullDetail?, checks: [CheckState]) -> Readiness {
        switch pull.state {
        case .merged: return .merged
        case .closed: return .closed
        default: break
        }
        let failed = checks.filter { $0 == .failed }.count
        let left = checks.filter(\.isLive).count
        if failed > 0 && left == 0 { return .failing(failed, passed: checks.filter { $0 == .passed }.count) }
        if detail?.mergeable == false || detail?.mergeableState == "dirty" { return .conflicts }
        if left > 0 { return .running(left: left) }
        if pull.state == .draft { return .draft }
        if detail?.mergeableState == "blocked" { return .blocked }
        return .ready(checks: checks.filter { $0 == .passed }.count)
    }
}

// MARK: - The timeline

public struct Lane: Hashable, Sendable {
    public var run: WorkflowRun
    public var row: Int
}

public enum Lanes {
    /// Puts each run in the first row where it does not touch another one.
    /// Runs keep the row they already have, so bars never jump while you watch.
    public static func place(_ runs: [WorkflowRun], previous: [String: Int], from start: Date, now: Date, rows limit: Int, gap: TimeInterval = 12) -> [Lane] {
        let shown = runs.filter { ($0.finishedAt ?? now) > start && $0.state != .skipped }.sorted { ($0.startedAt, $0.id) < ($1.startedAt, $1.id) }
        var taken: [[ClosedRange<Date>]] = Array(repeating: [], count: limit)
        var out: [Lane] = []

        func span(_ run: WorkflowRun) -> ClosedRange<Date> {
            // A live run reserves the space ahead of it.
            let end = run.finishedAt ?? .distantFuture
            return run.startedAt...max(run.startedAt, end == .distantFuture ? end : end.addingTimeInterval(gap))
        }
        func fits(_ s: ClosedRange<Date>, _ row: Int) -> Bool { !taken[row].contains { $0.overlaps(s) } }

        let (kept, fresh) = (shown.filter { previous[$0.id].map { $0 < limit } ?? false }, shown.filter { previous[$0.id].map { $0 >= limit } ?? true })
        for run in kept {
            let row = previous[run.id]!
            let s = span(run)
            if fits(s, row) {
                taken[row].append(s)
                out.append(Lane(run: run, row: row))
            } else if let free = (0..<limit).first(where: { fits(s, $0) }) {
                taken[free].append(s)
                out.append(Lane(run: run, row: free))
            }
        }
        // Live runs first: they matter more than old ones when rows are short.
        for run in fresh.sorted(by: { $0.state.isLive && !$1.state.isLive }) {
            let s = span(run)
            guard let row = (0..<limit).first(where: { fits(s, $0) }) else { continue }
            taken[row].append(s)
            out.append(Lane(run: run, row: row))
        }
        return out.sorted { ($0.row, $0.run.startedAt) < ($1.row, $1.run.startedAt) }
    }
}

// MARK: - Words for time

public enum Clock {
    public static func length(_ seconds: TimeInterval) -> String {
        let s = Int(max(0, seconds).rounded())
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m \(String(format: "%02d", s % 60))s" }
        return "\(s / 3600)h \(String(format: "%02d", s % 3600 / 60))m"
    }

    public static func ago(_ date: Date, now: Date) -> String {
        let s = Int(now.timeIntervalSince(date))
        if s < 5 { return "now" }
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m" }
        if s < 86_400 { return "\(s / 3600)h" }
        if s < 86_400 * 60 { return "\(s / 86_400)d" }
        return "\(s / (86_400 * 30))mo"
    }
}
