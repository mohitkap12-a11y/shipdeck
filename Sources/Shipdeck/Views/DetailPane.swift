import ShipdeckCore
import SwiftUI

struct DetailPane: View {
    @Environment(DeckStore.self) var store

    var body: some View {
        VStack(spacing: 0) {
            if let failure = store.failure { FailureLine(failure: failure).transition(.move(edge: .top).combined(with: .opacity)) }
            if !store.trail.isEmpty { BackBar() }
            if let insight = store.currentInsight { InsightDetail(insight: insight).id(insight.id) } else { page }
        }
        .background(Theme.canvas)
        .animation(Motion.isReduced ? nil : Motion.enter, value: store.failure)
    }
}

extension DetailPane {
    @ViewBuilder var page: some View {
        switch store.place {
        case .pull(let id):
            if let pull = store.pull(id) { PullPage(pull: pull).id(id) } else { nothing }
        case .issue(let repo, let n):
            if let issue = store.issue(repo, n) { IssuePage(issue: issue).id(issue.id) } else { Waiting(key: "\(repo)#\(n)") { store.refresh() } }
        case .commit(let repo, let sha): CommitPage(repo: repo, sha: sha).id(sha)
        case .run(let id): RunPage(id: id).id(id)
        case .file(let repo, let ref, let path): FilePage(repo: repo, ref: ref, path: path).id("\(ref)|\(path)")
        case .release(let repo, let id):
            if let release = store.shelf.releases["releases|\(repo)"]?.first(where: { $0.id == id }) { ReleasePage(release: release, repo: repo).id(id) } else { nothing }
        case .next(let id): if let repo = store.repos[id] { NextPage(repo: repo).id("next \(id)") } else { nothing }
        case .conflicts(let id): if let pull = store.pull(id) { ConflictPage(pull: pull).id(id) } else { nothing }
        case nil: nothing
        }
    }

    private var nothing: some View {
        Text(store.overview == .needs ? (store.needed.isEmpty ? "All caught up." : "Pick a pull request on the left to see it here.") : store.section == .insights || store.showsAllInsights ? "Nothing to fix here." : "Pick something on the left to see it here.")
            .foregroundStyle(Theme.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The way back from a page that was opened from another one.
private struct BackBar: View {
    @Environment(DeckStore.self) private var store

    var body: some View {
        HStack(spacing: 8) {
            Button { store.back() } label: { HStack(spacing: 6) { IconView(icon: .back, size: 14); Text(name(store.trail.count > 1 ? store.trail[store.trail.count - 2] : store.root)) } }
                .buttonStyle(DeckButton()).keyboardShortcut("[", modifiers: .command).help("Back (⌘[)")
            Spacer()
        }
        .padding(.horizontal, 24).padding(.vertical, 8).background(Theme.muted).hairline(.bottom)
    }

    private func name(_ place: Place?) -> String {
        switch place {
        case .pull(let id): "#\(id.split(separator: "#").last ?? "")"
        case .issue(_, let n): "#\(n)"
        case .commit(_, let sha): String(sha.prefix(7))
        case .run(let id): store.run(id)?.name ?? "Run"
        case .file(_, _, let path): String(path.split(separator: "/").last ?? "File")
        case .release: "Release"
        case .next: "Next release"
        case .conflicts: "Conflicts"
        case nil: "Back"
        }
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
            if let account = failure.signIn { Button("Sign In…") { store.signIn(account) }.buttonStyle(DeckButton(kind: .go)) }
            else if let retry = failure.retry { Button("Try Again") { store.failure = nil; retry() }.buttonStyle(DeckButton()) }
            IconButton(icon: .close, help: "Dismiss") { store.failure = nil }
        }
        .padding(.leading, 24).padding(.trailing, 12).padding(.vertical, 8).background(Theme.redWash).hairline(.bottom)
    }
}

// MARK: - Pull request

private struct PullPage: View {
    @Environment(DeckStore.self) private var store
    let pull: PullRequest
    @State private var newTitle: String?

    var body: some View {
        VStack(spacing: 0) {
            header.padding(.horizontal, 24).padding(.top, 16).padding(.bottom, 12)
            ReadinessBar(pull: pull).padding(.horizontal, 24).padding(.bottom, 10)
            tabs
            switch store.pullTab {
            case .conversation: conversation
            case .commits: PullCommits(pull: pull)
            case .files:
                let key = "files|\(pull.id)"
                if let files = store.shelf.files[key] { FilesView(files: files, pull: pull) } else { Waiting(key: key) { store.refresh() } }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                if let newTitle {
                    TextField("Title", text: Binding { newTitle } set: { self.newTitle = $0 }).textFieldStyle(.plain).font(.system(size: 18, weight: .semibold))
                        .padding(.horizontal, 8).frame(height: 30).overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.accent) }
                        .onSubmit(saveTitle).onExitCommand { self.newTitle = nil }
                    Button("Save", action: saveTitle).buttonStyle(DeckButton(kind: .go))
                    Button("Cancel") { self.newTitle = nil }.buttonStyle(DeckButton())
                } else {
                    (Text(pull.title) + Text(" #\(String(pull.number))").foregroundStyle(Theme.secondary).fontWeight(.regular))
                        .font(.system(size: 20, weight: .semibold)).lineLimit(3).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    IconButton(icon: .pencil, help: "Edit title") { newTitle = pull.title }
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
            }
            HStack(spacing: 10) {
                HStack(spacing: 6) { IconView(icon: pull.state.icon, size: 14); Text(pull.state.label).fontWeight(.medium) }
                    .foregroundStyle(.white).padding(.horizontal, 10).frame(height: 26).background(pull.state.fill, in: Capsule())
                HStack(spacing: 8) {
                    // A finished pull request's branch is often deleted, so only an open one leads to it.
                    CodeLink(text: pull.branch, isOn: pull.state.isOpen, help: "Show this branch’s code", copies: "Copy Branch Name") { browse(pull.branch) }.truncationMode(.middle)
                    Text("into")
                    CodeLink(text: pull.base, help: "Show this branch’s code", copies: "Copy Branch Name") { browse(pull.base) }
                }
                Spacer(minLength: 8)
                if let d = store.details[pull.id] {
                    HStack(spacing: 5) {
                        Text("+\(d.additions)").foregroundStyle(Theme.green).fontWeight(.medium)
                        Text("−\(d.deletions)").foregroundStyle(Theme.red).fontWeight(.medium)
                    }
                    .monospacedDigit().fixedSize()
                }
            }
            .foregroundStyle(Theme.secondary)
        }
    }

    private func saveTitle() {
        if let newTitle, newTitle != pull.title { store.rename(newTitle, pull.number, in: pull.repoID) }
        newTitle = nil
    }

    private func browse(_ branch: String) {
        store.go(.code, in: pull.repoID)
        store.show(branch: branch, of: pull.repoID)
    }

    private var tabs: some View {
        HStack(spacing: 2) {
            tab(.conversation, .comment, "Conversation", nil)
            tab(.commits, .commit, "Commits", store.shelf.commits["commits|\(pull.id)"]?.count)
            tab(.files, .file, "Files changed", store.details[pull.id]?.changedFiles)
            Spacer()
            if pull.state.isOpen {
                let waiting = store.shelf.drafts[pull.id]?.count ?? 0
                Button(store.isPending("review|\(pull.id)") ? "Sending…" : waiting > 0 ? "Submit Review (\(waiting))…" : "Review…") { store.compose = .review(pull) }
                    .buttonStyle(DeckButton(kind: waiting > 0 ? .go : .plain)).padding(.bottom, 6)
            }
        }
        .padding(.horizontal, 16).padding(.trailing, 8).hairline(.bottom)
    }

    private func tab(_ tab: PullTab, _ icon: Icon, _ title: String, _ count: Int?) -> some View {
        UnderlineTab(title: title, icon: icon, count: count, isOn: store.pullTab == tab) { store.pullTab = tab; store.refresh() }
    }

    private var conversation: some View {
        let d = store.details[pull.id]
        return HStack(spacing: 0) {
            ConversationView(repo: pull.repoID, number: pull.number, pull: pull, author: pull.author, login: pull.authorLogin, created: pull.createdAt, text: pull.body ?? "", html: d?.html, reactions: d?.reactions)
                .frame(maxWidth: .infinity)
            Rectangle().fill(Theme.hairline).frame(width: 1)
            SideColumn(repo: pull.repoID, number: pull.number, pull: pull, labels: d?.labels ?? [], assignees: d?.assignees ?? []) { ActionsPart(pull: pull) }.frame(width: 300)
        }
        .frame(maxHeight: .infinity)
    }
}

/// A tab with a line under it, as on GitHub.
struct UnderlineTab: View {
    let title: String
    let icon: Icon
    var count: Int?
    let isOn: Bool
    let action: () -> Void
    @State private var over = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                IconView(icon: icon, size: 14).foregroundStyle(Theme.secondary)
                Text(title).fontWeight(isOn ? .semibold : .regular).lineLimit(1).fixedSize()
                if let count, count > 0 { Text("\(count)").font(.system(size: 11, weight: .medium)).monospacedDigit().padding(.horizontal, 6).frame(minWidth: 20).frame(height: 18).background(Theme.selection, in: Capsule()) }
            }
            .padding(.horizontal, 8).frame(height: 28).background(over ? Theme.hover : .clear, in: RoundedRectangle(cornerRadius: 6)).padding(.vertical, 6)
            .overlay(alignment: .bottom) { if isOn { Rectangle().fill(Theme.tabLine).frame(height: 2) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { over = $0 }.accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct PullCommits: View {
    @Environment(DeckStore.self) private var store
    let pull: PullRequest

    var body: some View {
        let key = "commits|\(pull.id)"
        if let commits = store.shelf.commits[key] {
            ScrollView {
                VStack(spacing: 0) { ForEach(commits.reversed()) { c in CommitRow(commit: c) { store.push(.commit(pull.repoID, c.sha)) } } }
                    .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.border) }.clipShape(RoundedRectangle(cornerRadius: 8)).padding(24)
            }
        } else { Waiting(key: key) { store.refresh() } }
    }
}

/// Blue text in code type, such as a branch.
private struct CodeLink: View {
    let text: String
    var isOn = true
    let help: String
    let copies: String
    let action: () -> Void
    @State private var over = false

    var body: some View {
        Button(action: action) {
            Text(text).font(.system(size: 12, design: .monospaced)).foregroundStyle(isOn ? Theme.accent : Theme.secondary).underline(over && isOn).lineLimit(1).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!isOn).onHover { over = $0 }.help(isOn ? help : "")
        .contextMenu { Button(copies) { copy(text) } }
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
            if behind(state) { pending("Update Branch", busy: "Updating…", keys: ["update|\(pull.id)"]) { store.updateBranch(pull) } }
            button(state)
        }
        .padding(.leading, 14).padding(.trailing, 8).frame(minHeight: 44)
        .background(face.wash, in: RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(face.border) }
        .animation(Motion.isReduced ? nil : .easeInOut(duration: 0.4), value: state)
    }

    private struct Face { var icon: Icon; var color: Color; var wash: Color; var border: Color; var title: String; var detail = "" }

    /// The base has commits this branch does not have yet.
    private func behind(_ state: Readiness) -> Bool { pull.state.isOpen && store.details[pull.id]?.mergeableState == "behind" }

    private var auto: Bool { store.details[pull.id]?.autoMerge ?? false }

    private func face(_ state: Readiness) -> Face {
        switch state {
        case .merged: Face(icon: .merged, color: Theme.purple, wash: Theme.muted, border: Theme.hairline, title: "Merged into \(pull.base)")
        case .closed: Face(icon: .closed, color: Theme.red, wash: Theme.muted, border: Theme.hairline, title: "Closed without merging")
        case .draft: Face(icon: .draft, color: Theme.secondary, wash: Theme.muted, border: Theme.hairline, title: "Draft", detail: "Not ready for review yet")
        case .failing(let n, let ok): Face(icon: .failed, color: Theme.red, wash: Theme.redWash, border: Theme.red, title: n == 1 ? "1 check failed" : "\(n) checks failed", detail: "\(ok) passed")
        case .running(let n): Face(icon: .sync, color: Theme.amber, wash: Theme.amberWash, border: Theme.amber, title: auto ? "Merges when checks pass" : n == 1 ? "1 check left" : "\(n) checks left")
        case .conflicts: Face(icon: .alert, color: Theme.red, wash: Theme.redWash, border: Theme.red, title: "Conflicts with \(pull.base)", detail: "The same lines changed on both branches")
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
        case .conflicts:
            Button("Ask \(pull.author)") {
                store.pullTab = .conversation
                store.prefill = "\(pull.author == "Claude Code" ? "@claude" : pull.author == "Codex" ? "@codex" : "@\(pull.authorLogin)") please merge `\(pull.base)` into this branch and resolve the conflicts."
            }
            .buttonStyle(DeckButton()).help("Writes a comment that asks for it, for you to send")
            if store.canResolve(pull) { Button(store.shelf.merges[pull.id] == nil ? "Resolve Conflicts" : "Continue Resolving") { store.openConflicts(pull) }.buttonStyle(DeckButton(kind: .go)) }
        case .merged:
            HStack(spacing: 8) {
                pending("Revert…", busy: "Creating…", keys: ["revert|\(pull.id)"]) { store.askRevert(pull) }
                if !(store.timelines[pull.id] ?? []).contains(where: { $0.kind == .branchDeleted }), store.details[pull.id]?.headRepo == store.repos[pull.repoID]?.fullName {
                    pending("Delete Branch…", busy: "Deleting…", keys: ["branch|\(pull.id)"]) { store.askDeleteBranch(pull) }
                }
            }
        }
    }

    private func pending(_ title: String, busy: String, keys: [String], kind: DeckButton.Kind = .plain, action: @escaping () -> Void) -> some View {
        let isBusy = keys.contains(where: store.isPending)
        return Button(isBusy ? busy : title, action: action).buttonStyle(DeckButton(kind: kind)).disabled(isBusy)
    }
}

// MARK: - Actions

private struct ActionsPart: View {
    @Environment(DeckStore.self) private var store
    let pull: PullRequest
    @State private var opened: Set<Int> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Actions").fontWeight(.semibold).padding(.bottom, -6)
            let runs = store.runs(for: pull), other = store.external[pull.id] ?? []
            ForEach(runs) { RunCard(run: $0) }
            if !other.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Other checks").fontWeight(.medium).padding(.bottom, -2)
                    ForEach(other) { check($0) }
                }
            }
            if runs.isEmpty && other.isEmpty { Text("No workflow ran for the latest commit.").foregroundStyle(Theme.secondary) }
        }
    }

    /// A check from another service opens in place and shows what that service reported.
    private func check(_ check: ExternalCheck) -> some View {
        let isOpen = opened.contains(check.id)
        return VStack(alignment: .leading, spacing: 8) {
            Button { Motion.run(Motion.quick) { if !opened.insert(check.id).inserted { opened.remove(check.id) } } } label: {
                HStack(spacing: 8) { StateIcon(state: check.state); Text(check.name).lineLimit(1); Spacer(); IconView(icon: .chevron, size: 11).foregroundStyle(Theme.secondary).rotationEffect(.degrees(isOpen ? 0 : -90)) }.contentShape(Rectangle())
            }
            .buttonStyle(.plain).help(check.app)
            if isOpen {
                VStack(alignment: .leading, spacing: 8) {
                    if let title = check.title, !title.isEmpty { Text(title).fontWeight(.medium) }
                    if let words = check.summary, !words.isEmpty { FoldingText(text: words, limit: 400) } else { Text("\(check.app) reported no details.").foregroundStyle(Theme.secondary) }
                }
                .padding(10).frame(maxWidth: .infinity, alignment: .leading).background(Theme.muted, in: RoundedRectangle(cornerRadius: 6))
            }
        }
    }
}

private struct RunCard: View {
    @Environment(DeckStore.self) private var store
    let run: WorkflowRun

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Button { store.push(.run(run.id)) } label: { Text(run.name).fontWeight(.medium).lineLimit(1).contentShape(Rectangle()) }.buttonStyle(.plain).help("Show jobs and logs")
                Spacer(minLength: 4)
                Ticking(isLive: run.state.isLive) { Text(time($0)).caption().monospacedDigit().lineLimit(1).fixedSize() }
                Menu {
                    Button("Show Jobs and Logs") { store.push(.run(run.id)) }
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
        return "\(so) of ~\(Clock.length(total))"
    }
}

private struct JobRow: View {
    @Environment(DeckStore.self) private var store
    let job: Job
    let run: WorkflowRun

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { store.push(.run(run.id)) } label: {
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
            .buttonStyle(.plain).help("Show the log")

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
                        Button("Full Log") { store.push(.run(run.id)) }.buttonStyle(DeckButton())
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

                if let pull = store.pull(for: insight) { Text("Pull request #\(String(pull.number)) does this. Merge it to finish.").fontWeight(.medium).padding(.top, 14) }

                HStack(spacing: 8) {
                    if let fix = insight.fix {
                        let busy = store.isPending("fix|\(insight.id)")
                        if let pull = store.pull(for: insight) {
                            Button("Open #\(String(pull.number))") { store.open(pull) }.buttonStyle(DeckButton(kind: .go)).help("This pull request already adds it. Merge it to finish.")
                        } else { Button(busy ? "Working…" : "\(fix.action)…") { store.askFix(insight) }.buttonStyle(DeckButton(kind: fix.isDestructive ? .risk : .go)).disabled(busy) }
                    } else {
                        Button("Open Settings on GitHub") { NSWorkspace.shared.open(insight.page) }.buttonStyle(DeckButton(kind: .go))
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
