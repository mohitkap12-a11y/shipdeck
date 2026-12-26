import AppKit
import ShipdeckCore
import SwiftUI

@main
struct ShipdeckApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @AppStorage("menuBar") private var menuBar = true

    var body: some Scene {
        Window("Shipdeck", id: "main") { DeckWindow().environment(delegate.store) }
            .defaultSize(width: 1440, height: 900)
            .windowToolbarStyle(.unified(showsTitle: false))
            .commands { DeckCommands(store: delegate.store) }

        MenuBarExtra(isInserted: $menuBar) { MenuPanel().environment(delegate.store) } label: { MenuBarLabel(store: delegate.store) }
            .menuBarExtraStyle(.window)

        Settings { SettingsView().environment(delegate.store) }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = DeckStore()

    func applicationWillFinishLaunching(_ notification: Notification) { AppInfo.applyAppearance() }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let folder = AppInfo.argument(after: "--snapshot") {
            Snapshots(store: store, folder: URL(filePath: folder)).start()
            return
        }
        if CommandLine.arguments.contains("--demo") { SampleData.fill(store, now: Date()); return }

        store.notifier.setUp()
        store.notifier.onOpen = { [weak self] event in
            NSApp.activate()
            NSApp.windows.first { $0.identifier?.rawValue == "main" }?.makeKeyAndOrderFront(nil)
            self?.store.open(event)
        }
        store.notifier.onRerun = { [weak self] event in
            guard let run = self?.store.runs[event.repoID]?.first(where: { $0.id == event.runID }) else { return }
            self?.store.rerunFailed(run)
        }
        store.start()
        store.updates.start()
    }

    /// Closing the window leaves the menu bar icon at work. Without the icon, there is nothing left to keep running for.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !(UserDefaults.standard.object(forKey: "menuBar") as? Bool ?? true)
    }
}

enum AppInfo {
    /// The public ID of Shipdeck's GitHub sign-in. Not a secret. Without it, accounts are added with a token.
    static let clientID: String? = (Bundle.main.object(forInfoDictionaryKey: "SDGitHubClientID") as? String).flatMap { $0.isEmpty ? nil : $0 }

    static let isSnapshot = CommandLine.arguments.contains("--snapshot")

    /// Where GitHub lists what Shipdeck may see. Organizations approve apps there, and access ends there.
    static var accessPage: URL? { clientID.flatMap { URL(string: "https://github.com/settings/connections/applications/\($0)") } }

    static func argument(after flag: String) -> String? {
        let all = CommandLine.arguments
        guard let at = all.firstIndex(of: flag), at + 1 < all.count else { return nil }
        return all[at + 1]
    }

    @MainActor static var isDark: Bool { NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }

    /// "light", "dark" or "system". The windows fade over to the new colors.
    @MainActor static func setAppearance(_ name: String) {
        UserDefaults.standard.set(name, forKey: "appearance")
        fade()
        applyAppearance()
    }

    @MainActor static func fade() {
        guard !Motion.isReduced else { return }
        for window in NSApp.windows where window.isVisible {
            let fade = CATransition()
            fade.duration = 0.25
            window.contentView?.superview?.layer?.add(fade, forKey: "theme")
        }
    }

    @MainActor static func applyAppearance() {
        // Aurora and Graphite have no light version.
        if Paint.shared.coat.theme.isDarkOnly { NSApp.appearance = NSAppearance(named: .darkAqua); return }
        switch UserDefaults.standard.string(forKey: "appearance") {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }
    }
}

struct DeckCommands: Commands {
    let store: DeckStore
    @Environment(\.openWindow) private var openWindow

    @AppStorage("liveOpen") private var isLiveOpen = true

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") { openWindow(id: "main"); store.updates.check() }.disabled(!store.updates.canCheck && store.updates.ready == nil)
            Button("What’s New in Shipdeck") { openWindow(id: "main"); store.updates.showWhatsNew() }.disabled(Updates.releases.isEmpty)
        }
        CommandGroup(replacing: .newItem) {
            Button("Add Account…") { store.isAddingAccount = true }.keyboardShortcut("n")
        }
        CommandGroup(after: .textEditing) {
            Button("Search Everything…") { Motion.run(Motion.quick) { store.isSearching.toggle() } }.keyboardShortcut("k").disabled(store.accounts.isEmpty)
            Button("Filter Repositories") { NotificationCenter.default.post(name: .focusFilter, object: nil) }.keyboardShortcut("f")
        }
        CommandGroup(before: .toolbar) {
            Button("Open Pull Requests") { store.showsLive = false; store.show(.open) }
            Button("Past Pull Requests") { store.showsLive = false; store.show(.past) }
            ForEach(RepoSection.allCases.dropFirst().dropLast()) { s in Button(s.title) { store.go(s) } }
            Button("Back") { store.back() }.disabled(store.trail.isEmpty)
            Button("Products") { store.showProducts() }.keyboardShortcut("0")
            Button("Shipped") { store.showShipped() }.keyboardShortcut("s", modifiers: [.command, .shift])
            Button("Needs You") { store.showNeeds() }.keyboardShortcut("n", modifiers: [.command, .shift])
            Button("Insights") { store.showAllInsights() }.keyboardShortcut("i", modifiers: [.command, .shift])
            Button(store.showsLive ? "Close Full Live View" : "Open Full Live View") { Motion.run(Motion.enter) { store.showsLive.toggle() } }.keyboardShortcut("l")
            Button(isLiveOpen ? "Collapse Live Panel" : "Expand Live Panel") { store.showsLive = false; Motion.run(Motion.enter) { isLiveOpen.toggle() } }.keyboardShortcut("l", modifiers: [.command, .shift])
            if let repo = store.selectedRepo { Button(store.isPinned(repo) ? "Unpin Repository" : "Pin Repository") { store.togglePin(repo) }.keyboardShortcut("p", modifiers: [.command, .shift]) }
            Divider()
            Button("Switch Light and Dark") { AppInfo.setAppearance(AppInfo.isDark ? "light" : "dark") }.keyboardShortcut("d", modifiers: [.command, .shift])
                .disabled(Paint.shared.coat.theme.isDarkOnly)
            Button("Match System Light and Dark") { AppInfo.setAppearance("system") }.disabled(Paint.shared.coat.theme.isDarkOnly)
            Picker("Color Theme", selection: Binding { Paint.shared.coat.theme } set: { Paint.shared.set($0) }) { ForEach(ColorTheme.allCases) { Text($0.title).tag($0) } }
            Divider()
            Button("Sync Now") { store.syncNow() }.keyboardShortcut("r")
            Divider()
        }
        CommandMenu("Account") {
            Button("All Accounts") { store.switchScope(to: nil) }.keyboardShortcut("1")
            ForEach(Array(store.accounts.prefix(8).enumerated()), id: \.element.id) { i, account in
                Button(account.login) { store.switchScope(to: account.id) }.keyboardShortcut(KeyEquivalent(Character("\(i + 2)")))
            }
        }
        CommandMenu("Pull Request") {
            let pull = store.currentPull
            Button("Open on GitHub") { if let pull { NSWorkspace.shared.open(pull.webURL) } }.keyboardShortcut("o", modifiers: [.command, .shift]).disabled(pull == nil)
            Button("Merge…") { if let pull { store.askMerge(pull) } }.keyboardShortcut("m", modifiers: [.command, .shift]).disabled(!canMerge(pull))
            Button("Close…") { if let pull { store.askClose(pull) } }.disabled(!(pull?.state.isOpen ?? false))
        }
    }

    private func canMerge(_ pull: PullRequest?) -> Bool {
        guard let pull, case .ready = store.readiness(pull) else { return false }
        return true
    }
}
