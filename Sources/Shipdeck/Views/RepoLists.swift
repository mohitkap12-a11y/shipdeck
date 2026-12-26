import ShipdeckCore
import SwiftUI

/// The parts of a repository, in GitHub's order.
struct RepoTabs: View {
    @Environment(DeckStore.self) private var store
    let repo: Repo

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 2) {
            ForEach(RepoSection.allCases) { s in UnderlineTab(title: s.title, icon: s.icon, count: count(s), isOn: store.section == s && store.overview == nil) { store.go(s) } }
        }
        .padding(.horizontal, 10)
        }
        .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true).background(Theme.muted).hairline(.bottom)
    }

    private func count(_ s: RepoSection) -> Int? {
        switch s {
        case .pulls: store.openPulls[repo.id]?.count
        case .issues: store.shelf.issues["issues|\(repo.id)|true"]?.count
        case .insights: store.insightCount(repo.id)
        case .actions: store.liveRuns(in: repo.id).count
        default: nil
        }
    }
}

/// The middle column for everything besides pull requests and insights.
struct SectionList: View {
    @Environment(DeckStore.self) private var store
    let repo: Repo
    @State private var find = ""
    @State private var openFolders: Set<String> = []

    var body: some View {
        @Bindable var store = store
        let shelf = store.shelf
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) { top }.padding(.horizontal, 16).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading).hairline(.bottom)
            ScrollView {
                LazyVStack(spacing: 0) {
                    switch store.section {
                    case .issues: issues
                    case .code: code
                    case .commits:
                        let key = store.commitsKey(repo.id)
                        list(shelf.commits[key], key, "No commits here.") { c in CommitRow(commit: c, isSelected: store.place == .commit(repo.id, c.sha)) { store.pick(c.sha) } }
                        more(key, shelf.commits[key]?.count ?? 0)
                    case .actions:
                        let key = store.runsKey(repo.id), runs = store.runList(repo.id)
                        ForEach(runs) { RunRow(run: $0) }
                        if runs.isEmpty { if shelf.runs[key] == nil && !store.isDemo { Waiting(key: key) { store.refresh() } } else { nothing("No workflow has run yet.") } }
                        more(key, shelf.runs[key]?.count ?? 0)
                    case .releases:
                        if store.dock.latest[repo.id] != nil { NextRow(repo: repo, isSelected: store.place == .next(repo.id)) { store.pick("next") } }
                        list(shelf.releases["releases|\(repo.id)"], "releases|\(repo.id)", "No releases yet.") { r in ReleaseRow(release: r, isSelected: store.place == .release(repo.id, r.id)) { store.pick(String(r.id)) } }
                    case .pulls, .insights: EmptyView()
                    }
                }
            }
        }
        .focusable().focusEffectDisabled()
        .onMoveCommand { d in if d == .down { store.step(1) } else if d == .up { store.step(-1) } }
        .onChange(of: repo.id) { find = ""; openFolders = [] }
    }

    // MARK: Above the list

    @ViewBuilder private var top: some View {
        switch store.section {
        case .issues:
            HStack(spacing: 8) {
                Picker("State", selection: Binding { store.issuesOpen } set: { store.issuesOpen = $0; store.picked["\(repo.id)|issues"] = nil; store.trail = []; store.refresh() }) { Text("Open").tag(true); Text("Closed").tag(false) }
                    .pickerStyle(.segmented).labelsHidden()
                Button("New…") { store.compose = .issue }.buttonStyle(DeckButton())
            }
            search("Filter issues")
        case .code:
            branchPicker
            search("Go to file")
        case .commits:
            branchPicker
            if let path = store.commitsPath {
                HStack(spacing: 6) {
                    IconView(icon: .history, size: 14).foregroundStyle(Theme.secondary)
                    Text(path).font(.system(size: 12, design: .monospaced)).lineLimit(1).truncationMode(.head)
                    Spacer()
                    IconButton(icon: .close, help: "Show all commits") { store.commitsPath = nil; store.picked["\(repo.id)|commits"] = nil; store.refresh() }
                }
            }
        case .actions:
            HStack(spacing: 8) {
                let all = store.shelf.workflows["workflows|\(repo.id)"] ?? []
                Menu {
                    Button("All workflows") { store.runsWorkflow = nil; store.picked["\(repo.id)|actions"] = nil; store.refresh() }
                    Divider()
                    ForEach(all) { w in Button(w.name) { store.runsWorkflow = w.id; store.picked["\(repo.id)|actions"] = nil; store.refresh() } }
                } label: { HStack(spacing: 6) { Text(all.first { $0.id == store.runsWorkflow }?.name ?? "All workflows").lineLimit(1); Spacer(minLength: 0); IconView(icon: .chevron, size: 12) } }
                    .menuStyle(.button).buttonStyle(DeckButton()).menuIndicator(.hidden)
                Button(store.isPending("start|\(repo.id)") ? "Starting…" : "Run…") { store.compose = .workflow }.buttonStyle(DeckButton()).disabled(all.isEmpty || store.isPending("start|\(repo.id)")).help("Run a workflow by hand")
            }
        case .releases:
            HStack { Text("Releases").font(.system(size: 14, weight: .semibold)); Spacer(); Button("New…") { store.compose = .release }.buttonStyle(DeckButton()) }
        case .pulls, .insights: EmptyView()
        }
    }

    private var branchPicker: some View { BranchPicker(repo: repo.id, current: store.ref(repo.id)) { store.show(branch: $0, of: repo.id) } }

    private func search(_ prompt: String) -> some View {
        HStack(spacing: 8) {
            IconView(icon: .search, size: 14).foregroundStyle(Theme.secondary)
            TextField(prompt, text: $find).textFieldStyle(.plain).onExitCommand { find = "" }
            if !find.isEmpty { Button { find = "" } label: { IconView(icon: .close, size: 12).foregroundStyle(Theme.secondary) }.buttonStyle(.plain) }
        }
        .padding(.horizontal, 8).frame(height: 28).background(Theme.canvas, in: RoundedRectangle(cornerRadius: 6)).overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.border) }
    }

    // MARK: Rows

    @ViewBuilder private func list<T: Identifiable, Row: View>(_ items: [T]?, _ key: String, _ empty: String, @ViewBuilder row: @escaping (T) -> Row) -> some View {
        if let items { ForEach(items) { row($0) }; if items.isEmpty { nothing(empty) } } else { Waiting(key: key) { store.refresh() } }
    }

    private func nothing(_ text: String) -> some View { Text(text).foregroundStyle(Theme.secondary).multilineTextAlignment(.center).padding(.horizontal, 24).padding(.vertical, 40).frame(maxWidth: .infinity) }

    @ViewBuilder private func more(_ key: String, _ count: Int) -> some View {
        if count >= 50 * (store.shelf.pages[key] ?? 1) { Button(store.shelf.loading.contains(key) ? "Loading…" : "Show More") { store.more(key) }.buttonStyle(DeckButton()).padding(16) }
    }

    @ViewBuilder private var issues: some View {
        let words = find.trimmingCharacters(in: .whitespaces)
        let all = store.issueList(repo.id)?.filter { i in words.isEmpty || i.title.localizedCaseInsensitiveContains(words) || String(i.number) == words.replacingOccurrences(of: "#", with: "") || i.labels.contains { $0.name.localizedCaseInsensitiveContains(words) } }
        list(all, store.issuesKey(repo.id), words.isEmpty ? (store.issuesOpen ? "No open issues." : "No closed issues.") : "No issues match “\(words)”.") { i in
            IssueRow(issue: i, isSelected: store.place == .issue(repo.id, i.number)) { store.pick(String(i.number)) }
        }
    }

    @ViewBuilder private var code: some View {
        let key = store.treeKey(repo.id)
        if let tree = store.shelf.trees[key] {
            if find.isEmpty {
                ForEach(rows(tree, "", 0), id: \.item.path) { r in
                    FileRow(name: r.item.name, isFolder: r.item.isFolder, isOpen: openFolders.contains(r.item.path), depth: r.depth, isSelected: isShown(r.item.path)) {
                        if r.item.isFolder { Motion.run(Motion.quick) { if !openFolders.insert(r.item.path).inserted { openFolders.remove(r.item.path) } } } else { store.pick(r.item.path) }
                    }
                }
            } else {
                let hits = tree.find(find)
                ForEach(hits, id: \.self) { path in FileRow(name: path, isFolder: false, isOpen: false, depth: 0, isSelected: isShown(path)) { store.pick(path) } }
                if hits.isEmpty { nothing("No file matches “\(find)”.") }
            }
        } else { Waiting(key: key) { store.refresh() } }
    }

    private func isShown(_ path: String) -> Bool { if case .file(_, _, let p)? = store.place { p == path } else { false } }

    private func rows(_ tree: TreeIndex, _ folder: String, _ depth: Int) -> [(item: TreeItem, depth: Int)] {
        (tree.children[folder] ?? []).flatMap { item -> [(item: TreeItem, depth: Int)] in
            [(item, depth)] + (item.isFolder && openFolders.contains(item.path) ? rows(tree, item.path, depth + 1) : [])
        }
    }
}

struct BranchPicker: View {
    @Environment(DeckStore.self) private var store
    let repo: Repo.ID
    let current: String
    let choose: (String) -> Void
    @State private var isOpen = false
    @State private var find = ""

    var body: some View {
        Button { isOpen.toggle() } label: {
            HStack(spacing: 6) { IconView(icon: .branch, size: 14).foregroundStyle(Theme.secondary); Text(current).lineLimit(1).truncationMode(.middle); Spacer(minLength: 0); IconView(icon: .chevron, size: 12).foregroundStyle(Theme.secondary) }
        }
        .buttonStyle(DeckButton())
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            let all = (store.shelf.branches["branches|\(repo)"] ?? []).filter { find.isEmpty || $0.name.localizedCaseInsensitiveContains(find) }
            VStack(spacing: 0) {
                TextField("Find a branch", text: $find).textFieldStyle(.plain).padding(10).hairline(.bottom)
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(all) { b in
                            RowButton(isSelected: b.name == current) { isOpen = false; choose(b.name) } label: {
                                HStack { Text(b.name).lineLimit(1).truncationMode(.middle); Spacer(); if b.isProtected { IconView(icon: .shield, size: 12).foregroundStyle(Theme.secondary).help("Protected") } }.padding(.horizontal, 10).frame(height: 30)
                            }
                        }
                        if all.isEmpty { Text("No branch found.").foregroundStyle(Theme.secondary).padding(16) }
                    }
                    .padding(6)
                }
                .frame(height: 280)
            }
            .frame(width: 320).foregroundStyle(Theme.text).font(.system(size: 13))
        }
    }
}

private struct FileRow: View {
    let name: String
    let isFolder: Bool
    let isOpen: Bool
    let depth: Int
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        RowButton(isSelected: isSelected, action: action) {
            HStack(spacing: 7) {
                IconView(icon: .chevron, size: 11).foregroundStyle(Theme.secondary).rotationEffect(.degrees(isOpen ? 0 : -90)).opacity(isFolder ? 1 : 0)
                IconView(icon: isFolder ? .folder : .file).foregroundStyle(isFolder ? Theme.accent : Theme.secondary)
                Text(name).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .padding(.leading, 6 + CGFloat(depth) * 14).padding(.trailing, 8).frame(height: 28)
        }
        .padding(.horizontal, 8)
    }
}

struct CommitRow: View {
    @Environment(DeckStore.self) private var store
    let commit: Commit
    var isSelected = false
    let action: () -> Void

    var body: some View {
        RowButton(isSelected: isSelected, radius: 0, action: action) {
            HStack(alignment: .top, spacing: 10) {
                Badge(text: String(commit.author.prefix(2)).uppercased(), color: Theme.badge(for: commit.author), size: 24)
                VStack(alignment: .leading, spacing: 3) {
                    Text(commit.title).fontWeight(.medium).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        Text("\(commit.author), \(Clock.ago(commit.date, now: store.now)) ago").caption().monospacedDigit().lineLimit(1)
                        Spacer(minLength: 4)
                        Text(commit.sha.prefix(7)).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Theme.secondary)
                    }
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
        }
        .hairline(.bottom)
        .contextMenu { Button("Copy Commit ID") { copy(commit.sha) } }
    }
}

private struct IssueRow: View {
    @Environment(DeckStore.self) private var store
    let issue: Issue
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        RowButton(isSelected: isSelected, radius: 0, action: action) {
            HStack(alignment: .top, spacing: 10) {
                IconView(icon: issue.isOpen ? .issue : issue.isNotPlanned ? .skipped : .issueDone).foregroundStyle(issue.isOpen ? Theme.green : issue.isNotPlanned ? Theme.secondary : Theme.purple).padding(.top, 1)
                VStack(alignment: .leading, spacing: 5) {
                    Text(issue.title).fontWeight(.semibold).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Text("#\(String(issue.number)) by \(issue.author), \(Clock.ago(issue.createdAt, now: store.now)) ago").caption().monospacedDigit().lineLimit(1)
                        Spacer(minLength: 0)
                        if issue.comments > 0 { HStack(spacing: 4) { IconView(icon: .comment, size: 12); Text("\(issue.comments)").monospacedDigit() }.caption() }
                    }
                    if !issue.labels.isEmpty { FlowRow(spacing: 4) { ForEach(issue.labels) { LabelChip(label: $0) } } }
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
        }
        .hairline(.bottom)
        .contextMenu { Button("Copy Link") { copy(issue.webURL.absoluteString) } }
    }
}

private struct RunRow: View {
    @Environment(DeckStore.self) private var store
    let run: WorkflowRun

    var body: some View {
        RowButton(isSelected: store.place == .run(run.id), radius: 0) { store.pick(run.id) } label: {
            HStack(alignment: .top, spacing: 10) {
                StateIcon(state: run.state).padding(.top, 1)
                VStack(alignment: .leading, spacing: 3) {
                    Text(run.title.isEmpty ? run.name : run.title).fontWeight(.semibold).lineLimit(1)
                    Text("\(run.name), \(run.branch)").caption().lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 3) {
                    Text(run.state.isLive ? "now" : Clock.ago(run.startedAt, now: store.now)).caption().monospacedDigit()
                    Ticking(isLive: run.state == .running) { now in Text(Clock.length(run.duration ?? now.timeIntervalSince(run.startedAt))).caption().monospacedDigit() }
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
        }
        .hairline(.bottom)
    }
}

private struct ReleaseRow: View {
    @Environment(DeckStore.self) private var store
    let release: PublishedRelease
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        RowButton(isSelected: isSelected, radius: 0, action: action) {
            HStack(alignment: .top, spacing: 10) {
                IconView(icon: .tag).foregroundStyle(Theme.secondary).padding(.top, 1)
                VStack(alignment: .leading, spacing: 3) {
                    Text(release.name).fontWeight(.semibold).lineLimit(1)
                    Text([release.isDraft ? "Draft" : release.isPrerelease ? "Pre-release" : nil, release.tag, Clock.ago(release.date, now: store.now) + " ago"].compactMap { $0 }.joined(separator: ", ")).caption().monospacedDigit().lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
        }
        .hairline(.bottom)
    }
}
