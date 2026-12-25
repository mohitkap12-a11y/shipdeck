import Foundation
import Observation
import ShipdeckCore

/// The decisions on a pull request's conflicts, kept while you look at other things.
@MainActor @Observable
final class MergeSession {
    enum Pick: Equatable { case ours, theirs, both(oursFirst: Bool), custom([String]) }

    let plan: MergePlan
    var file: ConflictFile.ID?
    private(set) var picks: [String: [Int: Pick]] = [:]
    /// For files that are decided as a whole: true keeps this branch's side.
    private(set) var sides: [String: Bool] = [:]

    init(_ plan: MergePlan) {
        self.plan = plan
        file = plan.conflicts.first?.path
    }

    var current: ConflictFile? { plan.conflicts.first { $0.path == file } ?? plan.conflicts.first }

    static func open(in file: ConflictFile) -> [Int] {
        guard case .text(let parts, _) = file.kind else { return [0] }
        return parts.indices.filter { if case .conflict = parts[$0] { true } else { false } }
    }

    func pick(_ file: ConflictFile, _ part: Int) -> Pick? { picks[file.path]?[part] }
    func set(_ pick: Pick?, _ file: ConflictFile, _ part: Int) { picks[file.path, default: [:]][part] = pick }
    func setAll(_ pick: Pick, _ file: ConflictFile) { for part in Self.open(in: file) { picks[file.path, default: [:]][part] = pick } }
    func set(side ours: Bool?, _ file: ConflictFile) { sides[file.path] = ours }

    func decided(_ file: ConflictFile) -> Int {
        if case .text = file.kind { return Self.open(in: file).filter { picks[file.path]?[$0] != nil }.count }
        return sides[file.path] == nil ? 0 : 1
    }

    var total: Int { plan.conflicts.reduce(0) { $0 + Self.open(in: $1).count } }
    var done: Int { plan.conflicts.reduce(0) { $0 + decided($1) } }

    static func lines(_ pick: Pick, _ c: MergeConflict) -> [String] {
        switch pick {
        case .ours: c.ours
        case .theirs: c.theirs
        case .both(let oursFirst): oursFirst ? c.ours + c.theirs : c.theirs + c.ours
        case .custom(let lines): lines
        }
    }

    /// nil until every question in the file is answered.
    func result(_ file: ConflictFile) -> MergeResult? {
        switch file.kind {
        case .text(let parts, let mode):
            var all: [String] = []
            for (i, part) in parts.enumerated() {
                switch part {
                case .same(let lines): all += lines
                case .conflict(let c):
                    guard let pick = picks[file.path]?[i] else { return nil }
                    all += Self.lines(pick, c)
                }
            }
            return .text(all.joined(separator: "\n"), mode: mode)
        case .deleted(let byOurs, let kept, _):
            guard let ours = sides[file.path] else { return nil }
            return ours == byOurs ? .delete : .take(kept)
        case .whole(let ours, let theirs):
            guard let side = sides[file.path] else { return nil }
            return .take(side ? ours : theirs)
        }
    }

    var results: [String: MergeResult]? {
        var all: [String: MergeResult] = [:]
        for file in plan.conflicts { guard let r = result(file) else { return nil }; all[file.path] = r }
        return all
    }
}

extension DeckStore {
    /// The merge can be written only when the branch lives in this repository.
    func canResolve(_ pull: PullRequest) -> Bool {
        guard let repo = repos[pull.repoID] else { return false }
        return isDemo || (repo.canPush && details[pull.id]?.headRepo == repo.fullName)
    }

    func openConflicts(_ pull: PullRequest) {
        push(.conflicts(pull.id))
        if let session = shelf.merges[pull.id], session.plan.branchSHA == pull.headSHA { return }
        restartMerge(pull)
    }

    func restartMerge(_ pull: PullRequest) {
        guard !isDemo, let repo = repos[pull.repoID] else { return }
        shelf.merges[pull.id] = nil
        load(\.plans, "merge|\(pull.id)", repo) { try await $0.planMerge(repo, branch: pull.branch, base: pull.base) }
    }

    func askCommitMerge(_ session: MergeSession, _ pull: PullRequest) {
        guard let repo = repos[pull.repoID], let results = session.results else { return }
        let plan = session.plan, names = plan.conflicts.map(\.path)
        var points: [String] = []
        if !names.isEmpty { points.append(names.count == 1 ? "\(names[0]) as you decided" : "\(names.count) files as you decided") }
        if !plan.combined.isEmpty { points.append(plan.combined.count == 1 ? "1 file with changes from both sides, combined" : "\(plan.combined.count) files with changes from both sides, combined") }
        points.append("Checks run again for \(plan.branch)")
        confirmation = Confirmation(
            title: "Merge \(plan.base) into \(plan.branch)?", message: "#\(pull.number) \(pull.title)", points: points,
            reversal: "This adds one commit to \(plan.branch), which you can revert. \(plan.base) does not change.", button: "Commit Merge"
        ) { [weak self] in
            self?.perform("resolve|\(pull.id)", repo, { client in
                try await client.commitMerge(repo, plan, choices: results, message: "Merge branch '\(plan.base)' into \(plan.branch)")
                await MainActor.run { [weak self] in self?.finishMerge(pull) }
            }, demo: { [weak self] in self?.finishMerge(pull) })
        }
    }

    private func finishMerge(_ pull: PullRequest) {
        shelf.merges[pull.id] = nil
        shelf.plans["merge|\(pull.id)"] = nil
        details[pull.id]?.mergeable = isDemo ? true : nil
        details[pull.id]?.mergeableState = nil
        if trail.last == .conflicts(pull.id) { back() }
    }
}
