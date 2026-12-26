import ShipdeckCore
import SwiftUI

// MARK: - Repositories

struct RepoList: View {
    @Environment(DeckStore.self) private var store
    var filterFocused: FocusState<Bool>.Binding

    var body: some View {
        @Bindable var store = store
        let list = store.visibleRepos
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                IconView(icon: .search, size: 14).foregroundStyle(Theme.secondary)
                TextField("Filter repositories", text: $store.filter).textFieldStyle(.plain).focused(filterFocused)
                    .onExitCommand { store.filter = ""; filterFocused.wrappedValue = false }
                    .onSubmit { if let first = list.first { store.select(repo: first.id) } }
                if !store.filter.isEmpty {
                    Button { store.filter = "" } label: { IconView(icon: .close, size: 12).foregroundStyle(Theme.secondary) }.buttonStyle(.plain).help("Clear filter")
                }
            }
            .padding(.horizontal, 8).frame(height: 28)
            .background(Theme.canvas, in: RoundedRectangle(cornerRadius: 6))
            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(filterFocused.wrappedValue ? Theme.accent : Theme.border) }
            .padding(12)

            RowButton(isSelected: store.overview == .products) { store.showProducts() } label: {
                HStack(spacing: 10) {
                    IconView(icon: .package).foregroundStyle(Theme.secondary)
                    Text("Products").fontWeight(.semibold)
                    Spacer()
                    let ready = store.readyCount
                    if ready > 0 { Text("\(ready) ready").font(.system(size: 12)).foregroundStyle(Theme.green).monospacedDigit() }
                }
                .padding(.horizontal, 12).frame(height: 36)
            }
            .padding(.horizontal, 8)

            RowButton(isSelected: store.overview == .shipped) { store.showShipped() } label: {
                HStack(spacing: 10) {
                    IconView(icon: .rocket).foregroundStyle(Theme.secondary)
                    Text("Shipped").fontWeight(.semibold)
                    Spacer()
                    let today = Calendar.current.startOfDay(for: store.now), merged = Set(store.accounts.filter { store.scope == nil || store.scope == $0.id }.flatMap { store.shipped[$0.id]?.pulls ?? [] }.filter { $0.mergedAt >= today }.map(\.id)).count
                    if merged > 0 { Text("\(merged) today").caption().monospacedDigit() }
                }
                .padding(.horizontal, 12).frame(height: 36)
            }
            .padding(.horizontal, 8)

            let waiting = store.needed.count
            RowButton(isSelected: store.overview == .needs) { store.showNeeds() } label: {
                HStack(spacing: 10) {
                    IconView(icon: .inbox).foregroundStyle(Theme.secondary)
                    Text("Needs You").fontWeight(.semibold)
                    Spacer()
                    if waiting > 0 { Text("\(waiting)").font(.system(size: 11, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.onAccent).padding(.horizontal, 6).frame(minWidth: 20, minHeight: 18).background(Theme.accentFill, in: Capsule()) }
                }
                .padding(.horizontal, 12).frame(height: 36)
            }
            .padding(.horizontal, 8)

            RowButton(isSelected: store.showsAllInsights) { store.showAllInsights() } label: {
                HStack(spacing: 10) {
                    IconView(icon: .shield).foregroundStyle(Theme.secondary)
                    Text("Insights").fontWeight(.semibold)
                    Spacer()
                    Text("\(store.insightTotal)").caption().monospacedDigit()
                }
                .padding(.horizontal, 12).frame(height: 36)
            }
            .padding(.horizontal, 8)

            let pins = list.prefix { store.isPinned($0.id) }
            HStack {
                Text(pins.isEmpty ? "Repositories" : "Pinned")
                Spacer()
                Text("Latest activity")
            }
            .caption().padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 6)

            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(pins) { repo in RepoRow(repo: repo) }
                    if !pins.isEmpty, pins.count < list.count {
                        Text("Repositories").caption().frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.top, 14).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
                    }
                    ForEach(list.dropFirst(pins.count)) { repo in RepoRow(repo: repo) }
                    if list.isEmpty { empty }
                }
                .padding(.horizontal, 8).padding(.bottom, 8)
                .animation(Motion.isReduced ? nil : Motion.move, value: list.map(\.id))
            }
            .onHover { store.holdOrder($0) }
        }
        .background(Theme.muted)
    }

    @ViewBuilder private var empty: some View {
        if !store.filter.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("No repositories match “\(store.filter)”.").foregroundStyle(Theme.secondary)
                Button("Clear Filter") { store.filter = "" }.buttonStyle(DeckButton())
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        } else if store.health.values.contains(.starting) {
            ForEach(0..<7, id: \.self) { _ in Placeholder().padding(.horizontal, 12).frame(height: 50) }
        } else {
            Text("This account has no repositories yet.").foregroundStyle(Theme.secondary).padding(12).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// The shape of a row while the first answer is on its way.
struct Placeholder: View {
    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(Theme.selection).frame(width: 16, height: 16)
            VStack(alignment: .leading, spacing: 6) {
                RoundedRectangle(cornerRadius: 3).fill(Theme.selection).frame(width: 128, height: 10)
                RoundedRectangle(cornerRadius: 3).fill(Theme.hover).frame(width: 84, height: 8)
            }
            Spacer()
        }
        .accessibilityHidden(true)
    }
}

private struct RepoRow: View {
    @Environment(DeckStore.self) private var store
    @Environment(\.showsHover) private var showsHover
    let repo: Repo
    @State private var over = false

    var body: some View {
        let state = store.summary(repo)
        let isPinned = store.isPinned(repo.id), isOver = over || showsHover
        RowButton(isSelected: store.selectedRepo == repo.id && store.overview == nil) { store.select(repo: repo.id) } label: {
            HStack(spacing: 10) {
                if let state { StateIcon(state: state) } else { IconView(icon: repo.isPrivate ? .lock : .repo).foregroundStyle(Theme.secondary) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(repo.name).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                    Text(subtitle).caption().monospacedDigit().lineLimit(1)
                }
                Spacer(minLength: 4)
                Ticking(isLive: false) { now in
                    Text(state == .running ? "now" : Clock.ago(store.lastActivity(repo), now: now)).caption().monospacedDigit()
                }
                .opacity(isOver ? 0 : 1)
            }
            .padding(.horizontal, 12).frame(height: 50)
        }
        .help(repo.fullName)
        .overlay(alignment: .trailing) {
            Button { store.togglePin(repo.id) } label: {
                IconView(icon: .pin, size: 14).foregroundStyle(isPinned ? Theme.accent : Theme.secondary).frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain).padding(.trailing, 6).opacity(isOver ? 1 : 0)
            .help(isPinned ? "Unpin" : "Pin to the top").accessibilityLabel(isPinned ? "Unpin \(repo.name)" : "Pin \(repo.name)")
        }
        .onHover { over = $0 }
        .contextMenu {
            Button(isPinned ? "Unpin" : "Pin to Top") { store.togglePin(repo.id) }
            if isPinned {
                Button("Move Up") { store.movePin(repo.id, by: -1) }.disabled(store.pinNeighbour(repo.id, by: -1) == nil)
                Button("Move Down") { store.movePin(repo.id, by: 1) }.disabled(store.pinNeighbour(repo.id, by: 1) == nil)
            }
            Divider()
            ForEach(RepoSection.allCases) { s in Button(s.title) { store.go(s, in: repo.id) } }
            Divider()
            Button("Copy Link") { copy(repo.webURL.absoluteString) }
            Button("Open on GitHub") { NSWorkspace.shared.open(repo.webURL) }
        }
    }

    private var subtitle: String {
        let running = store.liveRuns(in: repo.id).count
        let open = store.openPulls[repo.id] ?? []
        let failing = open.filter { store.state(of: $0) == .failed }.count
        var parts: [String] = []
        if running > 0 { parts.append("\(running) running") } else if failing > 0 { parts.append("\(failing) failing") }
        parts.append(open.isEmpty ? "Nothing open" : "\(open.count) open")
        return parts.joined(separator: ", ")
    }
}

// MARK: - Pull requests and insights

struct PullColumn: View {
    @Environment(DeckStore.self) private var store

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if store.overview == nil, store.section == .pulls, let repo = store.selectedRepo {
                    TabPicker(items: [(.open, "Open", store.openPulls[repo]?.count), (.past, "Past", store.pastPulls[repo].map(\.count))])
                    Button("New…") { store.compose = .pull }.buttonStyle(DeckButton()).help("New pull request")
                } else { Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(1).frame(height: 28) }
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading).hairline(.bottom)

            ScrollView {
                LazyVStack(spacing: 0) {
                    if store.overview == .needs { NeedRows() } else if store.showsAllInsights || store.section == .insights { InsightRows() } else { pulls }
                }
                // The same pull request can be in both lists. Without its own identity, a lazy list would keep showing the old row.
                .id(store.overview == .needs ? "needs" : store.showsAllInsights || store.section == .insights ? "insights" : "pulls")
            }
        }
        .focusable().focusEffectDisabled()
        .onMoveCommand { direction in
            if direction == .down { store.step(1) } else if direction == .up { store.step(-1) }
        }
    }

    private var title: String {
        guard let page = store.overview else { return "Insights" }
        return (page == .needs ? "Needs You, " : "Insights, ") + (store.scope.flatMap { id in store.accounts.first { $0.id == id }?.login } ?? "all accounts")
    }

    @ViewBuilder private var pulls: some View {
        let list = store.visiblePulls
        ForEach(list) { pull in
            PullRow(pull: pull).transition(.move(edge: .top).combined(with: .opacity))
        }
        if list.isEmpty, let repo = store.currentRepo {
            VStack(spacing: 12) {
                if store.tab == .open {
                    if store.openPulls[repo.id] == nil {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("No open pull requests in \(repo.name). New ones appear here as your agents push.").multilineTextAlignment(.center)
                        Button("Show Past") { store.show(.past) }.buttonStyle(DeckButton())
                    }
                } else if store.pastPulls[repo.id] == nil {
                    ProgressView().controlSize(.small)
                } else {
                    Text("Nothing merged or closed in \(repo.name) yet.").multilineTextAlignment(.center)
                }
            }
            .foregroundStyle(Theme.secondary).padding(.horizontal, 24).padding(.vertical, 40).frame(maxWidth: .infinity)
        }
    }
}

private struct TabPicker: View {
    @Environment(DeckStore.self) private var store
    let items: [(DeckStore.Tab, String, Int?)]
    @Namespace private var space

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items, id: \.0) { tab, name, count in
                let on = store.tab == tab
                Button { Motion.run(Motion.quick) { store.show(tab) } } label: {
                    Text(count.map { "\(name) \($0)" } ?? name)
                        .font(.system(size: 12, weight: .medium)).monospacedDigit()
                        .foregroundStyle(on ? Theme.text : Theme.secondary)
                        .frame(maxWidth: .infinity).frame(height: 24)
                        .background {
                            if on {
                                RoundedRectangle(cornerRadius: 5).fill(Theme.canvas)
                                    .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.border) }
                                    .matchedGeometryEffect(id: "tab", in: space)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2).background(Theme.hover, in: RoundedRectangle(cornerRadius: 7))
    }
}

private struct PullRow: View {
    @Environment(DeckStore.self) private var store
    let pull: PullRequest
    @State private var over = false

    var body: some View {
        let parts = store.parts(for: pull)
        let canClose = pull.state.isOpen && (over || store.selectedPull == pull.id)
        RowButton(isSelected: store.selectedPull == pull.id, radius: 0) { store.select(pull: pull.id) } label: {
            HStack(alignment: .top, spacing: 10) {
                IconView(icon: pull.state.icon).foregroundStyle(pull.state.color).padding(.top, 1)
                    .accessibilityElement().accessibilityLabel(pull.state.label)
                VStack(alignment: .leading, spacing: 4) {
                    Text(pull.title).fontWeight(.semibold).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        .padding(.trailing, pull.state.isOpen ? 24 : 0) // room for the close button, so nothing moves when it shows
                    Text("#\(String(pull.number)) by \(pull.author), \(Clock.ago(pull.closedAt ?? pull.createdAt, now: store.now)) ago").caption().monospacedDigit().lineLimit(1)
                    if !parts.isEmpty {
                        HStack(spacing: 8) {
                            SegmentBar(parts: parts)
                            Text(sum(parts)).font(.system(size: 12)).monospacedDigit().foregroundStyle(parts.contains { $0.state == .failed } ? Theme.red : Theme.secondary)
                                .frame(minWidth: 62, alignment: .trailing)
                        }
                        .padding(.top, 2)
                    }
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
        }
        .overlay(alignment: .topTrailing) {
            if pull.state.isOpen {
                IconButton(icon: .closed, help: "Close Pull Request…") { store.askClose(pull) }
                    .disabled(store.isPending("close|\(pull.id)"))
                    .opacity(canClose ? 1 : 0).padding(.top, 7).padding(.trailing, 8)
            }
        }
        .onHover { over = $0 }
        .hairline(.bottom)
        .contextMenu { PullMenu(pull: pull) }
    }

    private func sum(_ parts: [SegmentBar.Part]) -> String {
        let failed = parts.filter { $0.state == .failed }.count, live = parts.contains { $0.state.isLive }
        if failed > 0 { return "\(failed) failed" }
        return live ? "\(parts.filter { !$0.state.isLive }.count) of \(parts.count)" : "All passed"
    }
}

/// The same choices in the row's context menu and behind the button in the header.
struct PullMenu: View {
    @Environment(DeckStore.self) private var store
    let pull: PullRequest

    var body: some View {
        Button("Copy Link") { copy(pull.webURL.absoluteString) }
        Button("Copy Branch Name") { copy(pull.branch) }
        if pull.state.isOpen {
            Divider()
            Button("Review…") { store.compose = .review(pull) }
            Button("Update Branch") { store.updateBranch(pull) }
            if pull.state == .draft { Button("Mark Ready for Review") { store.markReady(pull) } } else { Button("Convert to Draft") { store.convertToDraft(pull) } }
            Button("Close Pull Request…", role: .destructive) { store.askClose(pull) }
        } else if pull.state == .closed {
            Divider()
            Button("Reopen Pull Request") { store.reopen(pull) }
            Button("Delete Branch…", role: .destructive) { store.askDeleteBranch(pull) }
        }
        Divider()
        Button("Open on GitHub") { NSWorkspace.shared.open(pull.webURL) }
    }
}

private struct InsightRows: View {
    @Environment(DeckStore.self) private var store

    var body: some View {
        let list = store.visibleInsights
        let current = store.currentInsight?.id
        ForEach(list) { item in
            RowButton(isSelected: item.id == current, radius: 0) { store.selectedInsight = item.id } label: {
                HStack(alignment: .top, spacing: 10) {
                    IconView(icon: item.severity.icon).foregroundStyle(item.severity.color).padding(.top, 1)
                        .accessibilityElement().accessibilityLabel(item.severity.label)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title).fontWeight(.semibold).fixedSize(horizontal: false, vertical: true)
                        Text((store.showsAllInsights ? (store.repos[item.repoID]?.name ?? "") + ", " : "") + (item.fix == nil ? "needs you on GitHub" : "can be fixed here")).caption().lineLimit(1)
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
            }
            .hairline(.bottom)
            .transition(.opacity)
        }
        if list.isEmpty { empty }
    }

    @ViewBuilder private var empty: some View {
        let repo = store.currentRepo
        VStack(spacing: 12) {
            if store.showsAllInsights {
                if store.checkedAt.isEmpty { ProgressView().controlSize(.small); Text("Checking your repositories, one at a time.") }
                else { Text("Nothing to fix. Shipdeck checks every repository again every 6 hours.") }
            } else if let repo, store.checking.contains(repo.id) {
                ProgressView().controlSize(.small)
                Text("Checking \(repo.name) against GitHub’s guides.")
            } else if let repo, !repo.canAdmin {
                Text("Only an admin of \(repo.name) can see and change its settings.")
            } else if let repo {
                Text("\(repo.name) follows every guide Shipdeck checks.")
                Button("Check Again") { Task { await store.checkInsights(repo) } }.buttonStyle(DeckButton())
            }
        }
        .multilineTextAlignment(.center).foregroundStyle(Theme.secondary).padding(.horizontal, 24).padding(.vertical, 40).frame(maxWidth: .infinity)
    }
}
