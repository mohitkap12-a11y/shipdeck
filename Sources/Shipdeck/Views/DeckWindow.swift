import ShipdeckCore
import SwiftUI

/// The main window: toolbar on top, three panes in the middle, the live strip below.
struct DeckWindow: View {
    @Environment(DeckStore.self) private var store
    @AppStorage("repoWidth") private var repoWidth = 264.0
    @AppStorage("pullWidth") private var pullWidth = 336.0
    @FocusState private var filterFocused: Bool

    var body: some View {
        @Bindable var store = store
        @Bindable var updates = store.updates
        Group {
            if store.accounts.isEmpty {
                Welcome().background(Theme.canvas)
            } else {
                VStack(spacing: 0) {
                    if store.showsLive {
                        LiveView().transition(.opacity)
                    } else {
                        HStack(spacing: 0) {
                            RepoList(filterFocused: $filterFocused).frame(width: repoWidth)
                            Splitter(width: $repoWidth, range: 210...380)
                            if store.overview == .products { ProductsView() } else if store.overview == .shipped { ShippedView() } else { VStack(spacing: 0) {
                                if let repo = store.currentRepo, store.overview == nil { RepoTabs(repo: repo) }
                                HStack(spacing: 0) {
                                    Group {
                                        if let repo = store.currentRepo, store.overview == nil, store.section != .pulls, store.section != .insights { SectionList(repo: repo) } else { PullColumn() }
                                    }
                                    .frame(width: pullWidth).background(Theme.canvas)
                                    Splitter(width: $pullWidth, range: 280...460)
                                    DetailPane().frame(maxWidth: .infinity, maxHeight: .infinity)
                                }
                            } }
                        }
                        .frame(maxHeight: .infinity)
                        LiveStrip()
                    }
                }
                .overlay(alignment: .bottomTrailing) { FailureBanner() }
                .overlay { if store.isSearching { QuickSearch().transition(.opacity) } }
            }
        }
        .frame(minWidth: 1040, minHeight: 640)
        .background { WindowGround() }
        .foregroundStyle(Theme.text)
        .font(.system(size: 13))
        .tint(Theme.accent)
        .toolbar {
            if !store.accounts.isEmpty { DeckToolbar(store: store) }
            if updates.ready != nil || updates.found != nil { ToolbarItem(placement: .primaryAction) { UpdateButton().environment(store) } }
        }
        .toolbarBackground(Theme.muted, for: .windowToolbar)
        .toolbarBackground(.visible, for: .windowToolbar)
        .sheet(isPresented: $store.isAddingAccount) { AddAccountSheet() }
        .sheet(item: $updates.sheet) { ReleaseSheet(sheet: $0) }
        .sheet(item: $store.compose) { ComposeSheet(compose: $0) }
        .environment(\.openURL, OpenURLAction { url in NSWorkspace.shared.openInside(url, store); return .handled })
        .sheet(item: $store.confirmation) { ConfirmSheet(ask: $0) }
        .onReceive(NotificationCenter.default.publisher(for: .focusFilter)) { _ in filterFocused = true }
        .background(WindowWatcher { store.isWindowVisible = $0 })
    }
}

extension Notification.Name { static let focusFilter = Notification.Name("focusFilter") }

/// Tells the store when the window is hidden, so it can ask GitHub less often.
private struct WindowWatcher: NSViewRepresentable {
    let changed: (Bool) -> Void

    func makeNSView(context: Context) -> Probe { Probe(changed) }
    func updateNSView(_ view: Probe, context: Context) {}

    final class Probe: NSView {
        private let changed: (Bool) -> Void
        private var token: NSObjectProtocol?
        init(_ changed: @escaping (Bool) -> Void) { self.changed = changed; super.init(frame: .zero) }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError("Not used") }
        deinit { if let token { NotificationCenter.default.removeObserver(token) } }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let token { NotificationCenter.default.removeObserver(token) }
            guard let window else { changed(false); return }
            changed(true)
            token = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] note in
                guard let window = note.object as? NSWindow else { return }
                self?.changed(window.occlusionState.contains(.visible))
            }
        }
    }
}

/// A draggable line between two panes. The width is remembered.
private struct Splitter: View {
    @Binding var width: Double
    let range: ClosedRange<Double>
    @State private var start: Double?

    var body: some View {
        Rectangle().fill(Theme.hairline).frame(width: 1)
            .overlay {
                Color.clear.frame(width: 9).contentShape(Rectangle())
                    .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .onChanged { drag in
                                let from = start ?? width
                                start = from
                                width = min(max(from + drag.translation.width, range.lowerBound), range.upperBound)
                            }
                            .onEnded { _ in start = nil }
                    )
            }
            .zIndex(1)
    }
}

// MARK: - Toolbar

private struct DeckToolbar: ToolbarContent {
    // Toolbar items live outside the window's view tree, so they get the store handed over.
    let store: DeckStore

    var body: some ToolbarContent {
        ToolbarItem(placement: .navigation) { AccountMenu().environment(store) }
        ToolbarItem(placement: .principal) { HostedCapsule(store: store).frame(width: 440, height: 30) }
        ToolbarItem { SyncStatus().environment(store) }
        ToolbarItem { IconButton(icon: .search, help: "Search everything (⌘K)") { Motion.run(Motion.quick) { store.isSearching.toggle() } } }
        ToolbarItem { ThemeButton() }
        ToolbarItem { InboxButton().environment(store) }
    }
}

/// Toolbars leave out items whose content is a TimelineView, so the capsule gets an AppKit view around it.
private struct HostedCapsule: NSViewRepresentable {
    let store: DeckStore

    func makeNSView(context: Context) -> NSView {
        let host = NSHostingView(rootView: ActivityCapsule().frame(width: 440, height: 30).environment(store))
        host.sizingOptions = [.intrinsicContentSize]
        return host
    }
    func updateNSView(_ view: NSView, context: Context) {}
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSView, context: Context) -> CGSize? { CGSize(width: 440, height: 30) }
}

/// The current run and its time left. Each new event slides through here for a few seconds.
private struct ActivityCapsule: View {
    @Environment(DeckStore.self) private var store

    var body: some View {
        Ticking(isLive: !store.allLiveRuns.isEmpty) { now in
            let live = store.allLiveRuns
            let news = store.events.first.flatMap { now.timeIntervalSince($0.date) < 6 ? $0 : nil }
            Button {
                if let news { store.open(news) } else if let run = live.first { store.open(run) }
            } label: {
                ZStack {
                    if let news {
                        line(icon: AnyView(IconView(icon: news.kind.look.icon).foregroundStyle(news.kind.look.color)), title: news.title, detail: label(news), trailing: "now")
                            .id(news.id).transition(swap)
                    } else if let run = live.first {
                        line(icon: AnyView(StateIcon(state: .running)), title: run.name, detail: label(run), trailing: time(run, now))
                            .id(run.id).transition(swap)
                    } else {
                        line(icon: AnyView(StateIcon(state: .passed)), title: "Nothing running", detail: "", trailing: "").id("quiet").transition(swap)
                    }
                }
                .animation(Motion.isReduced ? nil : Motion.enter, value: news?.id ?? live.first?.id ?? "quiet")
                .frame(width: 440, height: 28)
                .background(Theme.canvas)
                .overlay(alignment: .bottomLeading) {
                    if news == nil, let run = live.first, let total = Estimate.duration(of: run, in: store.runs[run.repoID] ?? []) {
                        Rectangle().fill(Theme.amber).frame(width: 440 * min(1, now.timeIntervalSince(run.startedAt) / max(total, 1)), height: 2)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 7))
                .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.border) }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open what is running")
        }
    }

    private var swap: AnyTransition { .asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .move(edge: .top).combined(with: .opacity)) }

    private func line(icon: AnyView, title: String, detail: String, trailing: String) -> some View {
        HStack(spacing: 8) {
            icon
            Text(title).fontWeight(.medium).lineLimit(1).layoutPriority(1)
            Text(detail).foregroundStyle(Theme.secondary).lineLimit(1)
            Spacer(minLength: 4)
            Text(trailing).foregroundStyle(Theme.secondary).monospacedDigit().lineLimit(1).fixedSize()
        }
        .font(.system(size: 12.5)).foregroundStyle(Theme.text).padding(.horizontal, 10)
    }

    private func label(_ e: DeckEvent) -> String { e.pull.map { "\(e.repoName) #\($0)" } ?? e.repoName }
    private func label(_ r: WorkflowRun) -> String { (store.repos[r.repoID]?.name ?? "") + (r.pulls.first.map { " #\($0)" } ?? " \(r.branch)") }
    private func time(_ run: WorkflowRun, _ now: Date) -> String {
        if run.state == .waiting { return "Waiting" }
        if let left = store.remaining(run, at: now), left > 0 { return "about \(Clock.length(left)) left" }
        return Clock.length(now.timeIntervalSince(run.startedAt))
    }
}

/// One click for light or dark. A right-click offers the themes.
private struct ThemeButton: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.openSettings) private var openSettings
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage("settingsTab") private var settingsTab = "general"

    var body: some View {
        let dark = scheme == .dark, theme = Paint.shared.coat.theme
        IconButton(icon: dark ? .sun : .moon, help: theme.isDarkOnly ? "\(theme.title) is always dark. Click to choose another theme." : "Switch to \(dark ? "light" : "dark") (⇧⌘D). Right-click for more themes.") {
            if theme.isDarkOnly { showThemes() } else { AppInfo.setAppearance(dark ? "light" : "dark") }
        }
        .contextMenu {
            Picker("Theme", selection: Binding { theme } set: { Paint.shared.set($0) }) { ForEach(ColorTheme.allCases) { Text($0.title).tag($0) } }.pickerStyle(.inline)
            Divider()
            Picker("Mode", selection: Binding { appearance } set: { AppInfo.setAppearance($0) }) {
                Text("Match System").tag("system")
                Text("Light").tag("light")
                Text("Dark").tag("dark")
            }
            .pickerStyle(.inline).labelsHidden().disabled(theme.isDarkOnly)
            Divider()
            Button("Accent and Transparency…") { showThemes() }
        }
    }

    private func showThemes() { settingsTab = "appearance"; openSettings() }
}

private struct SyncStatus: View {
    @Environment(DeckStore.self) private var store

    var body: some View {
        let (text, color) = words
        Button { if let account = store.signedOut { store.signIn(account) } else { store.syncNow() } } label: {
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 7, height: 7)
                Text(text).font(.system(size: 12)).foregroundStyle(Theme.secondary)
            }
            .padding(.horizontal, 6).frame(height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(details)
    }

    private var words: (String, Color) {
        let all = store.accounts.compactMap { store.health[$0.id] }
        if all.contains(where: \.needsSignIn) { return ("Sign in again", Theme.red) }
        if all.contains(.offline) { return ("Offline", Theme.amber) }
        for case .limited in all { return ("Paused by GitHub", Theme.amber) }
        for case .problem in all { return ("Sync problem", Theme.amber) }
        if all.contains(.starting) { return ("Syncing", Theme.amber) }
        return ("Live", Theme.green)
    }

    private var details: String {
        let lines = store.accounts.map { account -> String in
            let left = store.rates[account.id].map { ", \($0.remaining) of \($0.limit) requests left this hour" } ?? ""
            switch store.health[account.id] {
            case .ok(let date): return "\(account.login): checked \(Clock.ago(date, now: store.now))\(left)"
            case .offline: return "\(account.login): can’t reach GitHub. Trying again every few seconds."
            case .limited(let until): return "\(account.login): \(GitHubError.rateLimited(until: until).localizedDescription)"
            case .signedOut, .locked: return "\(account.login): \(DeckStore.why(store.health[account.id]))"
            case .problem(let why): return "\(account.login): \(why)"
            case .starting, nil: return "\(account.login): first sync"
            }
        }
        return (lines + [store.signedOut != nil ? "Click to sign in" : "Click to sync now (⌘R)"]).joined(separator: "\n")
    }
}

// MARK: - Accounts

struct AccountMenu: View {
    @Environment(DeckStore.self) private var store
    @State private var isOpen = false

    var body: some View {
        Button { isOpen.toggle() } label: {
            HStack(spacing: 8) {
                if let account = current {
                    Badge(text: account.initials, color: Theme.badge(for: account.login), size: 22)
                    Text(account.login).fontWeight(.semibold).lineLimit(1)
                } else {
                    Badge(text: "All", color: Theme.grayFill, size: 22)
                    Text("All accounts").fontWeight(.semibold)
                }
                IconView(icon: .chevron, size: 14).foregroundStyle(Theme.secondary)
            }
            .foregroundStyle(Theme.text).padding(.horizontal, 6).frame(height: 28).frame(maxWidth: 240).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Switch account")
        .contextMenu { if let current { AccountActions(account: current, close: {}).environment(store) } }
        .popover(isPresented: $isOpen, arrowEdge: .bottom) { AccountList(close: { isOpen = false }) }
    }

    private var current: Account? { store.scope.flatMap { id in store.accounts.first { $0.id == id } } }
}

struct AccountList: View {
    @Environment(DeckStore.self) private var store
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if store.accounts.count > 1 { AccountRow(account: nil, key: 1, close: close) }
            ForEach(Array(store.accounts.enumerated()), id: \.element.id) { i, account in AccountRow(account: account, key: i + 2, close: close) }
            Rectangle().fill(Theme.hairline).frame(height: 1).padding(.horizontal, 10).padding(.vertical, 6)
            RowButton { close(); store.isAddingAccount = true } label: {
                HStack(spacing: 16) {
                    IconView(icon: .plus).foregroundStyle(Theme.secondary)
                    Text("Add Account…")
                }
                .padding(.horizontal, 16).frame(height: 36)
            }
        }
        .padding(6).frame(width: 320).foregroundStyle(Theme.text).font(.system(size: 13))
    }
}

/// What can be done with an account, for a right-click and for the button on its row.
private struct AccountActions: View {
    @Environment(DeckStore.self) private var store
    let account: Account
    let close: () -> Void

    var body: some View {
        if store.health[account.id]?.needsSignIn == true { Button("Sign In…") { close(); store.signIn(account) } }
        Button("Open Profile on GitHub") { if let url = URL(string: "https://\(account.host)/\(account.login)") { NSWorkspace.shared.open(url) } }
        Divider()
        Button("Remove…", role: .destructive) { close(); store.askRemove(account) }
    }
}

private struct AccountRow: View {
    @Environment(DeckStore.self) private var store
    @Environment(\.showsHover) private var showsHover
    let account: Account?
    let key: Int
    let close: () -> Void
    @State private var over = false

    var body: some View {
        let mine = store.repos.values.filter { account == nil || $0.accountID == account?.id }
        let running = mine.reduce(0) { $0 + store.liveRuns(in: $1.id).count }
        let isOver = (over || showsHover) && account != nil
        RowButton(isSelected: store.scope == account?.id) { store.switchScope(to: account?.id); close() } label: {
            HStack(spacing: 10) {
                Badge(text: account?.initials ?? "All", color: account.map { Theme.badge(for: $0.login) } ?? Theme.grayFill, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(account?.login ?? "All accounts").fontWeight(.semibold)
                    Text(store.health[account?.id ?? ""]?.needsSignIn == true ? "Signed out" : "\(mine.count) \(mine.count == 1 ? "repository" : "repositories"), \(running == 0 ? "nothing" : "\(running)") running")
                        .caption().monospacedDigit()
                }
                Spacer()
                if key < 10 { Text("⌘\(key)").caption().opacity(isOver ? 0 : 1) }
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
        }
        .overlay(alignment: .trailing) {
            if let account {
                Menu { AccountActions(account: account, close: close) } label: { IconView(icon: .more).foregroundStyle(Theme.secondary).frame(width: 28, height: 28).contentShape(Rectangle()) }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().padding(.trailing, 6).opacity(isOver ? 1 : 0)
                    .help("More for \(account.login)").accessibilityLabel("More for \(account.login)")
            }
        }
        .onHover { over = $0 }
        .contextMenu { if let account { AccountActions(account: account, close: close) } }
    }
}

// MARK: - Notifications in the app

private struct InboxButton: View {
    @Environment(DeckStore.self) private var store
    @State private var isOpen = false

    var body: some View {
        IconButton(icon: .bell, help: store.unread == 0 ? "Notifications" : "Notifications, \(store.unread) new") { isOpen.toggle() }
            .overlay(alignment: .topTrailing) {
                if store.unread > 0 {
                    Text(store.unread > 99 ? "99+" : "\(store.unread)").font(.system(size: 9.5, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.onAccent)
                        .padding(.horizontal, 4).frame(minWidth: 15, minHeight: 15).background(Theme.accentFill, in: Capsule())
                        .offset(x: 3, y: -1).allowsHitTesting(false).transition(.scale.combined(with: .opacity))
                }
            }
            .popover(isPresented: $isOpen, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Notifications").fontWeight(.semibold).padding(10)
                    if store.notableEvents.isEmpty {
                        Text("Nothing yet. Finished runs and new pull requests appear here.").foregroundStyle(Theme.secondary).padding(.horizontal, 10).padding(.bottom, 12)
                    }
                    ScrollView { EventList(events: Array(store.notableEvents.prefix(30))) { isOpen = false } }
                        .frame(maxHeight: 420)
                }
                .padding(6).frame(width: 360).foregroundStyle(Theme.text).font(.system(size: 13))
                .onDisappear { store.markRead() }
            }
    }
}

struct EventList: View {
    @Environment(DeckStore.self) private var store
    let events: [DeckEvent]
    var close: () -> Void = {}

    var body: some View {
        LazyVStack(spacing: 0) {
            ForEach(events) { event in
                RowButton { close(); store.open(event) } label: {
                    HStack(alignment: .top, spacing: 10) {
                        IconView(icon: event.kind.look.icon).foregroundStyle(event.kind.look.color).padding(.top, 1)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(event.title).fontWeight(.medium).lineLimit(1)
                            Text(event.pull.map { "\(event.repoName) #\($0)" } ?? event.repoName).caption().monospacedDigit().lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Text(Clock.ago(event.date, now: store.now)).caption().monospacedDigit()
                    }
                    .padding(.horizontal, 10).padding(.vertical, 8)
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
    }
}

/// Shown when something fails while you are looking at something else.
private struct FailureBanner: View {
    @Environment(DeckStore.self) private var store
    @AppStorage("liveOpen") private var isLiveOpen = true

    var body: some View {
        if let event = store.banner {
            HStack(alignment: .top, spacing: 12) {
                IconView(icon: .failed, size: 20).foregroundStyle(Theme.red)
                VStack(alignment: .leading, spacing: 2) {
                    Text(event.title).fontWeight(.semibold)
                    Text([event.pull.map { "\(event.repoName) #\($0)" } ?? event.repoName, event.detail].filter { !$0.isEmpty }.joined(separator: ", "))
                        .foregroundStyle(Theme.secondary).lineLimit(2)
                    HStack(spacing: 8) {
                        Button("View Failure") { store.banner = nil; store.open(event) }.buttonStyle(DeckButton())
                        if let run = store.runs[event.repoID]?.first(where: { $0.id == event.runID }) {
                            Button("Re-run Failed Jobs") { store.banner = nil; store.rerunFailed(run) }.buttonStyle(DeckButton())
                        }
                    }
                    .padding(.top, 8)
                }
                Spacer(minLength: 0)
                IconButton(icon: .close, help: "Dismiss") { Motion.run(Motion.enter) { store.banner = nil } }.padding(-6)
            }
            .padding(14).frame(width: 384)
            .background(Theme.solidMuted, in: RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.border) }
            .shadow(color: .black.opacity(0.3), radius: 24, y: 12)
            .padding(16).padding(.bottom, store.showsLive ? 0 : isLiveOpen ? 196 : 36)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}
