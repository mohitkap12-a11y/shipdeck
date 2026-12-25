import ShipdeckCore
import SwiftUI

struct DetailPane: View {
    @Environment(DeckStore.self) private var store

    var body: some View {
        VStack(spacing: 0) {
            if let failure = store.failure { FailureLine(failure: failure).transition(.move(edge: .top).combined(with: .opacity)) }
            if let insight = store.currentInsight {
                InsightDetail(insight: insight).id(insight.id)
            } else if let pull = store.currentPull {
                PullDetailView(pull: pull).id(pull.id)
            } else {
                Text(store.tab == .insights || store.showsAllInsights ? "Nothing to fix here." : "Pick a pull request to see its activity and actions.")
                    .foregroundStyle(Theme.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Theme.canvas)
        .animation(Motion.isReduced ? nil : Motion.enter, value: store.failure)
    }
}

/// Says what went wrong right where the action was, with a way to try again.
private struct FailureLine: View {
    @Environment(DeckStore.self) private var store
    let failure: DeckStore.Failure

    var body: some View {
        HStack(spacing: 10) {
            IconView(icon: .alert).foregroundStyle(Theme.red)
            Text(failure.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Spacer()
            if let retry = failure.retry { Button("Try Again") { store.failure = nil; retry() }.buttonStyle(DeckButton()) }
            IconButton(icon: .close, help: "Dismiss") { store.failure = nil }
        }
        .padding(.leading, 24).padding(.trailing, 12).padding(.vertical, 8).background(Theme.redWash).hairline(.bottom)
    }
}

// MARK: - Pull request

private struct PullDetailView: View {
    @Environment(DeckStore.self) private var store
    let pull: PullRequest

    private func branchPage(_ branch: String) -> URL? { store.repos[pull.repoID]?.webURL.appending(path: "tree/\(branch)") }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 8) {
                    (Text(pull.title) + Text(" #\(String(pull.number))").foregroundStyle(Theme.secondary).fontWeight(.regular))
                        .font(.system(size: 20, weight: .semibold)).lineLimit(3).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button { NSWorkspace.shared.open(pull.webURL) } label: { HStack(spacing: 6) { IconView(icon: .external, size: 14); Text("Open on GitHub") } }.buttonStyle(DeckButton())
                    if pull.state.isOpen {
                        let busy = store.isPending("close|\(pull.id)")
                        Button { store.askClose(pull) } label: {
                            HStack(spacing: 6) { IconView(icon: .closed, size: 14).foregroundStyle(Theme.red); Text(busy ? "Closing…" : "Close…") }
                        }
                        .buttonStyle(DeckButton()).disabled(busy).help("Close this pull request without merging")
                    }
                    Menu { PullMenu(pull: pull) } label: { IconView(icon: .more) }
                        .menuStyle(.button).buttonStyle(DeckButton()).menuIndicator(.hidden).fixedSize().help("More actions")
                }
                HStack(spacing: 10) {
                    HStack(spacing: 6) { IconView(icon: pull.state.icon, size: 14); Text(pull.state.label).fontWeight(.medium) }
                        .foregroundStyle(.white).padding(.horizontal, 10).frame(height: 26).background(pull.state.fill, in: Capsule())
                    HStack(spacing: 8) {
                        // A finished pull request's branch is often deleted, so only an open one links to it.
                        CodeLink(text: pull.branch, url: pull.state.isOpen ? branchPage(pull.branch) : nil, help: "Open this branch on GitHub", copies: "Copy Branch Name").truncationMode(.middle)
                        Text("into")
                        CodeLink(text: pull.base, url: branchPage(pull.base), help: "Open this branch on GitHub", copies: "Copy Branch Name")
                    }
                    Spacer(minLength: 8)
                    if let d = store.details[pull.id] {
                        HStack(spacing: 5) {
                            Text("\(d.changedFiles) \(d.changedFiles == 1 ? "file" : "files")")
                            Text("+\(d.additions)").foregroundStyle(Theme.green).fontWeight(.medium)
                            Text("−\(d.deletions)").foregroundStyle(Theme.red).fontWeight(.medium)
                        }
                        .monospacedDigit().fixedSize()
                    }
                }
                .foregroundStyle(Theme.secondary)
            }
            .padding(.horizontal, 24).padding(.top, 16).padding(.bottom, 14)

            ReadinessBar(pull: pull).padding(.horizontal, 24).padding(.bottom, 14)

            HStack(spacing: 0) {
                Activity(pull: pull).frame(maxWidth: .infinity)
                Rectangle().fill(Theme.hairline).frame(width: 1)
                ActionsColumn(pull: pull).frame(width: 340)
            }
            .frame(maxHeight: .infinity).hairline(.top)
        }
    }
}

/// Blue text in code type, such as a commit or a branch. Opens on GitHub.
private struct CodeLink: View {
    let text: String
    let url: URL?
    let help: String
    let copies: String
    var full: String?
    @State private var over = false

    var body: some View {
        Button { if let url { NSWorkspace.shared.open(url) } } label: {
            Text(text).font(.system(size: 12, design: .monospaced)).foregroundStyle(url == nil ? Theme.secondary : Theme.accent).underline(over && url != nil).lineLimit(1).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(url == nil)
        .onHover { over = $0; if url != nil { if $0 { NSCursor.pointingHand.push() } else { NSCursor.pop() } } }
        .onDisappear { if over, url != nil { NSCursor.pop() } }
        .help(url == nil ? "" : help)
        .contextMenu {
            if let url { Button("Open on GitHub") { NSWorkspace.shared.open(url) } }
            Button(copies) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(full ?? text, forType: .string) }
        }
    }
}

/// One line that says whether this can merge, and the one button that makes sense now.
private struct ReadinessBar: View {
    @Environment(DeckStore.self) private var store
    let pull: PullRequest

    var body: some View {
        let state = store.readiness(pull)
        let face = face(state)
        HStack(spacing: 10) {
            if case .running = state { StateIcon(state: .running) } else { IconView(icon: face.icon).foregroundStyle(face.color) }
            Text(face.title).fontWeight(.semibold)
            Group {
                if case .running = state { Ticking(isLive: true) { Text(left($0)).monospacedDigit() } } else { Text(face.detail) }
            }
            .foregroundStyle(Theme.secondary).lineLimit(1)
            Spacer(minLength: 8)
            button(state)
        }
        .padding(.leading, 14).padding(.trailing, 8).frame(minHeight: 44)
        .background(face.wash, in: RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(face.border) }
        .animation(Motion.isReduced ? nil : .easeInOut(duration: 0.4), value: state)
    }

    private struct Face { var icon: Icon; var color: Color; var wash: Color; var border: Color; var title: String; var detail = "" }

    private var auto: Bool { store.details[pull.id]?.autoMerge ?? false }

    private func face(_ state: Readiness) -> Face {
        switch state {
        case .merged: Face(icon: .merged, color: Theme.purple, wash: Theme.muted, border: Theme.hairline, title: "Merged into \(pull.base)")
        case .closed: Face(icon: .closed, color: Theme.red, wash: Theme.muted, border: Theme.hairline, title: "Closed without merging")
        case .draft: Face(icon: .draft, color: Theme.secondary, wash: Theme.muted, border: Theme.hairline, title: "Draft", detail: "Not ready for review yet")
        case .failing(let n, let ok): Face(icon: .failed, color: Theme.red, wash: Theme.redWash, border: Theme.red, title: n == 1 ? "1 check failed" : "\(n) checks failed", detail: "\(ok) passed")
        case .running(let n): Face(icon: .sync, color: Theme.amber, wash: Theme.amberWash, border: Theme.amber, title: auto ? "Merges when checks pass" : n == 1 ? "1 check left" : "\(n) checks left")
        case .conflicts: Face(icon: .alert, color: Theme.red, wash: Theme.redWash, border: Theme.red, title: "Conflicts with \(pull.base)", detail: "Ask \(pull.author) to update the branch")
        case .blocked: Face(icon: .lock, color: Theme.amber, wash: Theme.amberWash, border: Theme.amber, title: "Blocked by a branch rule", detail: "A review or a required check is missing")
        case .ready(let n): Face(icon: .passed, color: Theme.green, wash: Theme.greenWash, border: Theme.green, title: "Ready to merge", detail: n == 0 ? "This repository has no checks" : n == 1 ? "1 check passed" : "\(n) checks passed")
        }
    }

    private func left(_ now: Date) -> String {
        let times = store.runs(for: pull).compactMap { store.remaining($0, at: now) }
        guard let longest = times.max() else { return "" }
        return longest > 0 ? "about \(Clock.length(longest))" : "longer than usual"
    }

    @ViewBuilder private func button(_ state: Readiness) -> some View {
        switch state {
        case .failing:
            let failed = store.runs(for: pull).filter { $0.state == .failed }
            if !failed.isEmpty {
                pending("Re-run Failed Jobs", busy: "Starting…", keys: failed.map { "rerun|\($0.id)" }) { failed.forEach(store.rerunFailed) }
            }
        case .running, .blocked:
            if auto { pending("Cancel Auto-merge", busy: "Cancelling…", keys: ["auto|\(pull.id)"]) { store.cancelAutoMerge(pull) } }
            else { pending("Merge When Ready…", busy: "Setting up…", keys: ["auto|\(pull.id)"]) { store.askAutoMerge(pull) } }
        case .ready: pending("Merge Pull Request…", busy: "Merging…", keys: ["merge|\(pull.id)"], kind: .go) { store.askMerge(pull) }
        case .draft: pending("Mark Ready for Review", busy: "Updating…", keys: ["ready|\(pull.id)"]) { store.markReady(pull) }
        case .closed: pending("Reopen", busy: "Reopening…", keys: ["reopen|\(pull.id)"]) { store.reopen(pull) }
        case .conflicts: Button("Resolve on GitHub") { NSWorkspace.shared.open(pull.webURL.appending(path: "conflicts")) }.buttonStyle(DeckButton())
        case .merged: EmptyView()
        }
    }

    private func pending(_ title: String, busy: String, keys: [String], kind: DeckButton.Kind = .plain, action: @escaping () -> Void) -> some View {
        let isBusy = keys.contains(where: store.isPending)
        return Button(isBusy ? busy : title, action: action).buttonStyle(DeckButton(kind: kind)).disabled(isBusy)
    }
}

// MARK: - Activity

private struct Activity: View {
    @Environment(DeckStore.self) private var store
    let pull: PullRequest
    @State private var draft = ""

    private struct Entry: Identifiable {
        var id: String; var date: Date; var icon: Icon; var tint: Color; var wash: Color
        var who: String; var what: String; var text: String?; var sha: String?; var title: String?; var isLive = false
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Activity").fontWeight(.semibold).padding(.bottom, 12)
                let list = entries
                ForEach(list) { entry in
                    row(entry, isLast: entry.id == list.last?.id).transition(.move(edge: .top).combined(with: .opacity))
                }
                if store.timelines[pull.id] == nil { ForEach(0..<3, id: \.self) { _ in Placeholder().frame(height: 44) } }
            }
            .padding(.horizontal, 24).padding(.top, 14).padding(.bottom, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { composer }
    }

    private var composer: some View {
        let busy = store.isPending("comment|\(pull.id)")
        return HStack(spacing: 8) {
            TextField("Comment, or tell the agent what to change", text: $draft, axis: .vertical).textFieldStyle(.plain).lineLimit(1...5)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Theme.canvas, in: RoundedRectangle(cornerRadius: 6)).overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.border) }
            Button(busy ? "Sending…" : "Comment") { store.comment(draft, on: pull) { draft = "" } }
                .buttonStyle(DeckButton()).disabled(busy || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .keyboardShortcut(.return, modifiers: .command).help("Comment (⌘↩)")
        }
        .padding(.horizontal, 24).padding(.vertical, 10).background(Theme.canvas).hairline(.top)
    }

    private var entries: [Entry] {
        var list = (store.timelines[pull.id] ?? []).map { item in
            let approved = item.kind == .approved
            return Entry(
                id: item.id, date: item.date, icon: icon(item.kind), tint: approved ? .white : Theme.secondary, wash: approved ? Theme.greenFill : Theme.control,
                who: store.accounts.contains { $0.login == item.actor } ? "You" : item.actor, what: item.action, text: item.kind == .commit ? nil : item.text, sha: item.kind == .commit ? item.sha : nil, title: item.kind == .commit ? item.text : nil
            )
        }
        for run in store.runs(for: pull) {
            let jobs = store.jobs[run.id] ?? []
            let look = run.state.look
            let what: String = switch run.state {
            case .waiting: "is waiting to start"
            case .running: "is running, \(jobs.filter { !$0.state.isLive }.count) of \(jobs.count) jobs done"
            case .passed: "passed in \(Clock.length(run.duration ?? 0))"
            case .failed: "failed after \(Clock.length(run.duration ?? 0))"
            case .skipped: "was skipped"
            case .cancelled: "was cancelled"
            }
            list.append(Entry(id: run.id, date: run.state.isLive ? .distantFuture : run.updatedAt, icon: look.icon, tint: look.color, wash: look.wash, who: run.name, what: what, isLive: run.state == .running))
            if run.state == .running {
                for job in jobs where job.state == .passed {
                    list.append(Entry(id: "job\(job.id)", date: job.completedAt ?? run.startedAt, icon: .check, tint: Theme.green, wash: Theme.greenWash, who: job.name, what: "passed in \(Clock.length(job.duration(at: store.now) ?? 0))"))
                }
            }
        }
        return list.sorted { $0.date > $1.date }
    }

    private func icon(_ kind: TimelineItem.Kind) -> Icon {
        switch kind {
        case .opened, .reopened, .ready, .other: .pull
        case .commit, .forcePush: .commit
        case .comment: .comment
        case .approved: .check
        case .changesRequested, .reviewed: .review
        case .merged: .merged
        case .closed: .closed
        }
    }

    private func row(_ e: Entry, isLast: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 0) {
                ZStack {
                    Circle().fill(e.wash)
                    if e.isLive { RunningIcon(size: 14) } else { IconView(icon: e.icon, size: 14).foregroundStyle(e.tint) }
                }
                .frame(width: 26, height: 26)
                if !isLast { Rectangle().fill(Theme.hairline).frame(width: 2).frame(minHeight: 10, maxHeight: .infinity) }
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    (Text(e.who).fontWeight(.semibold) + Text(" \(e.what)").foregroundStyle(Theme.secondary)).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Text(e.date == .distantFuture ? "now" : Clock.ago(e.date, now: store.now)).caption().monospacedDigit()
                }
                if let sha = e.sha {
                    HStack(spacing: 8) {
                        CodeLink(text: String(sha.prefix(7)), url: pull.webURL.appending(path: "commits/\(sha)"), help: "Open this commit on GitHub", copies: "Copy Commit ID", full: sha)
                        Text(e.title ?? "").font(.system(size: 12)).lineLimit(1).textSelection(.enabled)
                    }
                }
                if let text = e.text { CommentBody(text: text) }
            }
            .padding(.top, 4).padding(.bottom, 14)
        }
    }
}

// MARK: - Actions

private struct ActionsColumn: View {
    @Environment(DeckStore.self) private var store
    let pull: PullRequest

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Actions").fontWeight(.semibold).padding(.bottom, -6)
                let runs = store.runs(for: pull), other = store.external[pull.id] ?? []
                ForEach(runs) { RunCard(run: $0) }
                if !other.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Other checks").fontWeight(.medium).padding(.bottom, -2).frame(maxWidth: .infinity, alignment: .leading)
                        ForEach(other) { check in
                            Button { if let url = check.webURL { NSWorkspace.shared.open(url) } } label: {
                                HStack(spacing: 8) { StateIcon(state: check.state); Text(check.name).lineLimit(1); Spacer(); Text(check.app).caption().lineLimit(1) }.contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                if runs.isEmpty && other.isEmpty { Text("No workflow ran for the latest commit.").foregroundStyle(Theme.secondary) }
            }
            .padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct RunCard: View {
    @Environment(DeckStore.self) private var store
    let run: WorkflowRun

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(run.name).fontWeight(.medium).lineLimit(1)
                Spacer(minLength: 4)
                Ticking(isLive: run.state.isLive) { Text(time($0)).caption().monospacedDigit() }
                Menu {
                    Button("Open on GitHub") { NSWorkspace.shared.open(run.webURL) }
                    if run.state.isLive { Button("Stop Run…", role: .destructive) { store.askCancel(run) } }
                    if run.state == .failed { Button("Re-run Failed Jobs") { store.rerunFailed(run) } }
                } label: { IconView(icon: .more, size: 14).foregroundStyle(Theme.secondary) }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("Run actions")
            }
            .padding(.bottom, 6).hairline(.bottom)
            let jobs = store.jobs[run.id] ?? []
            ForEach(jobs) { JobRow(job: $0, run: run) }
            if jobs.isEmpty { HStack(spacing: 8) { StateIcon(state: run.state); Text(run.state.label).foregroundStyle(Theme.secondary) }.padding(.top, 8) }
        }
    }

    private func time(_ now: Date) -> String {
        if let done = run.duration { return Clock.length(done) }
        if run.state == .waiting { return "Waiting" }
        let so = Clock.length(now.timeIntervalSince(run.startedAt))
        guard let total = Estimate.duration(of: run, in: store.runs[run.repoID] ?? []) else { return so }
        return "\(so) of about \(Clock.length(total))"
    }
}

private struct JobRow: View {
    @Environment(DeckStore.self) private var store
    let job: Job
    let run: WorkflowRun

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { if let url = job.webURL { NSWorkspace.shared.open(url) } } label: {
                HStack(spacing: 8) {
                    StateIcon(state: job.state)
                    Text(job.name).lineLimit(1).truncationMode(.middle).foregroundStyle(job.state == .waiting ? Theme.secondary : Theme.text)
                    Spacer(minLength: 4)
                    Ticking(isLive: job.state == .running) { now in
                        Text(job.state == .waiting || job.state == .skipped ? job.state.label : job.duration(at: now).map(Clock.length) ?? "").caption().monospacedDigit()
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("Open the log on GitHub")

            if job.state == .running, !job.steps.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    SegmentBar(parts: job.steps.map { .init(progress: $0.state.isLive ? ($0.state == .running ? 0.5 : 0) : 1, state: .running) })
                    Text(job.currentStep?.name ?? "").font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.secondary).lineLimit(1).contentTransition(.opacity)
                }
                .padding(.leading, 24).padding(.top, 5).padding(.bottom, 2)
            }
            if job.state == .failed {
                VStack(alignment: .leading, spacing: 8) {
                    if let log = store.logs[job.id], !log.isEmpty {
                        Text(log).font(.system(size: 11, design: .monospaced)).lineSpacing(2).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("Reading the log…").foregroundStyle(Theme.secondary)
                    }
                    HStack(spacing: 8) {
                        let busy = store.isPending("rerun|\(run.id)")
                        Button { store.rerun(job, in: run) } label: { HStack(spacing: 6) { IconView(icon: .sync, size: 14); Text(busy ? "Starting…" : "Re-run Job") } }
                            .buttonStyle(DeckButton()).disabled(busy)
                        Button("Open Log") { if let url = job.webURL { NSWorkspace.shared.open(url) } }.buttonStyle(DeckButton())
                    }
                }
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.redWash, in: RoundedRectangle(cornerRadius: 6))
                .padding(.leading, 24).padding(.top, 6).padding(.bottom, 4)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .padding(.top, 8)
    }
}

// MARK: - Insight

private struct InsightDetail: View {
    @Environment(DeckStore.self) private var store
    let insight: Insight

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(insight.title).font(.system(size: 20, weight: .semibold)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                HStack(spacing: 12) {
                    HStack(spacing: 6) { IconView(icon: insight.severity.icon); Text(insight.severity.label).fontWeight(.medium) }.foregroundStyle(insight.severity.color)
                    Text(store.repos[insight.repoID]?.name ?? "").foregroundStyle(Theme.secondary)
                }
                .padding(.top, 8).padding(.bottom, 20)

                Text(insight.why).font(.system(size: 14)).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 4) {
                    Text("From GitHub’s guide:").foregroundStyle(Theme.secondary)
                    Link(insight.guide.title, destination: insight.guide.url).foregroundStyle(Theme.accent).underline()
                }
                .padding(.top, 6).padding(.bottom, 22)

                if insight.fix != nil {
                    Text("What Shipdeck will change").fontWeight(.semibold).padding(.bottom, 8)
                    VStack(spacing: 0) {
                        ForEach(insight.changes, id: \.self) { change in
                            HStack(spacing: 12) {
                                Text(change.what).fontWeight(.medium).frame(maxWidth: .infinity, alignment: .leading)
                                Text(change.from).foregroundStyle(Theme.secondary).frame(width: 120, alignment: .leading)
                                IconView(icon: .arrow).foregroundStyle(Theme.secondary)
                                Text(change.to).fontWeight(.medium).foregroundStyle(change.to == "Deleted" ? Theme.red : Theme.green).frame(width: 120, alignment: .leading)
                            }
                            .padding(.horizontal, 14).padding(.vertical, 10)
                            .overlay(alignment: .bottom) { if change != insight.changes.last { Rectangle().fill(Theme.hairline).frame(height: 1) } }
                        }
                    }
                    .background(Theme.muted, in: RoundedRectangle(cornerRadius: 8)).overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.hairline) }
                } else {
                    Text("You need to do this one").fontWeight(.semibold).padding(.bottom, 4)
                    if let because = insight.because { Text(because).foregroundStyle(Theme.secondary).padding(.bottom, 8) }
                    ForEach(Array(insight.steps.enumerated()), id: \.offset) { i, step in
                        HStack(alignment: .top, spacing: 12) {
                            Text("\(i + 1)").font(.system(size: 12, weight: .semibold)).frame(width: 24, height: 24).background(Theme.control, in: Circle())
                            Text(step).fixedSize(horizontal: false, vertical: true).padding(.top, 3)
                        }
                        .padding(.vertical, 6)
                    }
                }
                if let note = insight.note { Text(note).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 14) }

                HStack(spacing: 8) {
                    if let fix = insight.fix {
                        let busy = store.isPending("fix|\(insight.id)")
                        Button(busy ? "Working…" : "\(fix.action)…") { store.askFix(insight) }.buttonStyle(DeckButton(kind: fix.isDestructive ? .risk : .go)).disabled(busy)
                        Button("Open on GitHub") { NSWorkspace.shared.open(insight.page) }.buttonStyle(DeckButton())
                    } else {
                        Button("Open on GitHub") { NSWorkspace.shared.open(insight.page) }.buttonStyle(DeckButton(kind: .go))
                        let busy = store.checking.contains(insight.repoID)
                        Button(busy ? "Checking…" : "Check Again") { store.recheck(insight) }.buttonStyle(DeckButton()).disabled(busy)
                    }
                    Button("Ignore for This Repo") { store.ignore(insight) }.buttonStyle(DeckButton())
                }
                .padding(.top, 22)
            }
            .frame(maxWidth: 680, alignment: .leading)
            .padding(.horizontal, 24).padding(.vertical, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
