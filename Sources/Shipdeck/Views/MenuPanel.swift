import ServiceManagement
import ShipdeckCore
import SwiftUI

/// The panel under the menu bar icon: what runs, what needs you, and the way back in.
struct MenuPanel: View {
    @Environment(DeckStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            let live = Array(store.allLiveRuns.prefix(6)), needs = store.needed
            if store.accounts.isEmpty {
                Text("Add a GitHub account to see your builds here.").foregroundStyle(Theme.secondary).padding(10)
            } else {
                Text(live.isEmpty ? "Nothing running" : "Running").fontWeight(.semibold).padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 4)
                ForEach(live) { run in LiveRow(run: run) { show(); store.open(run) } }
                if !needs.isEmpty {
                    line
                    HStack {
                        Text("Needs you").fontWeight(.semibold)
                        Spacer()
                        if needs.count > 5 { Button("Show All \(needs.count)") { show(); store.showNeeds() }.buttonStyle(.plain).foregroundStyle(Theme.accent) }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    ForEach(needs.prefix(5)) { item in
                        RowButton(radius: 8) { show(); store.overview = .needs; store.showsLive = false; store.select(need: item) } label: {
                            HStack(alignment: .top, spacing: 10) {
                                IconView(icon: item.need.icon).foregroundStyle(item.need.color).padding(.top, 1)
                                VStack(alignment: .leading, spacing: 1) {
                                    (Text(item.repo.name).fontWeight(.semibold) + Text(" #\(String(item.facts.number))").foregroundStyle(Theme.secondary)).lineLimit(1)
                                    Text(item.reason).caption()
                                }
                                Spacer()
                                Text(Clock.ago(item.facts.updatedAt, now: store.now)).caption().monospacedDigit()
                            }
                            .padding(.horizontal, 10).padding(.vertical, 7)
                        }
                    }
                }
            }
            line
            if let version = store.updates.ready?.version ?? store.updates.found {
                command("Update to Shipdeck \(version)…", "") { show(); store.updates.check() }
            }
            command("Open Shipdeck", "⌘O") { show() }.keyboardShortcut("o")
            command("Settings…", "⌘,") { dismiss(); NSApp.activate(); openSettings() }.keyboardShortcut(",")
            command("Quit", "⌘Q") { NSApp.terminate(nil) }.keyboardShortcut("q")
        }
        .padding(8).frame(width: 360)
        .foregroundStyle(Theme.text).font(.system(size: 13)).background(Theme.solidMuted)
    }

    private var line: some View { Rectangle().fill(Theme.hairline).frame(height: 1).padding(.horizontal, 10).padding(.vertical, 6) }

    private func show() {
        dismiss()
        openWindow(id: "main")
        NSApp.activate()
    }

    private func command(_ title: String, _ key: String, action: @escaping () -> Void) -> some View {
        RowButton(radius: 8, action: action) {
            HStack { Text(title).fontWeight(.medium); Spacer(); Text(key).foregroundStyle(Theme.secondary) }.padding(.horizontal, 10).frame(height: 30)
        }
    }
}

private struct LiveRow: View {
    @Environment(DeckStore.self) private var store
    let run: WorkflowRun
    let action: () -> Void

    var body: some View {
        let jobs = store.jobs[run.id] ?? []
        RowButton(radius: 8, action: action) {
            HStack(alignment: .top, spacing: 10) {
                StateIcon(state: run.state).padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        (Text(store.repos[run.repoID]?.name ?? "").fontWeight(.semibold) + Text(run.pulls.first.map { " #\($0)" } ?? " \(run.branch)").foregroundStyle(Theme.secondary)).lineLimit(1)
                        Spacer(minLength: 4)
                        Ticking(isLive: true) { now in
                            Text(store.remaining(run, at: now).map { $0 > 0 ? "\(Clock.length($0)) left" : "almost done" } ?? Clock.length(now.timeIntervalSince(run.startedAt))).foregroundStyle(Theme.secondary).monospacedDigit()
                        }
                    }
                    let active = jobs.filter { $0.state == .running }.map(\.name)
                    Text(active.isEmpty ? run.name : active.joined(separator: ", ")).caption().lineLimit(1)
                    if !jobs.isEmpty { SegmentBar(parts: jobs.map { .init(progress: $0.progress, state: $0.state) }).padding(.top, 5) }
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
        }
    }
}

/// The icon in the menu bar. A number appears while something runs.
struct MenuBarLabel: View {
    let store: DeckStore

    var body: some View {
        let count = store.allLiveRuns.count
        let failing = store.needed.contains { $0.need == .failing }
        HStack(spacing: 4) {
            Image(nsImage: Self.glyph(alert: failing && count == 0))
            if count > 0 { Text("\(count)").monospacedDigit() }
        }
        .accessibilityLabel(count > 0 ? "Shipdeck, \(count) running" : failing ? "Shipdeck, a check failed" : "Shipdeck")
    }

    /// Three decks of a ship, drawn as a template so it follows the menu bar's color.
    static func glyph(alert: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: NSRect(x: 7.5, y: 3, width: 5, height: 2.6), xRadius: 1.3, yRadius: 1.3).fill()
            NSBezierPath(roundedRect: NSRect(x: 4.5, y: 6.9, width: 9.5, height: 2.6), xRadius: 1.3, yRadius: 1.3).fill()
            let hull = NSBezierPath()
            hull.move(to: NSPoint(x: 1.6, y: 10.8))
            hull.line(to: NSPoint(x: 16.4, y: 10.8))
            hull.curve(to: NSPoint(x: 12.2, y: 15.4), controlPoint1: NSPoint(x: 15.8, y: 13.6), controlPoint2: NSPoint(x: 14.4, y: 15.4))
            hull.line(to: NSPoint(x: 5.2, y: 15.4))
            hull.curve(to: NSPoint(x: 1.6, y: 10.8), controlPoint1: NSPoint(x: 3.2, y: 15.4), controlPoint2: NSPoint(x: 2.0, y: 13.6))
            hull.close()
            hull.fill()
            if alert { NSBezierPath(ovalIn: NSRect(x: 13.6, y: 1.6, width: 4, height: 4)).fill() }
            return true
        }
        image.isTemplate = true
        return image
    }
}

// MARK: - Settings

struct SettingsView: View {
    @AppStorage("settingsTab") private var tab = "general"

    var body: some View {
        TabView(selection: $tab) {
            GeneralSettings().tabItem { Label("General", systemImage: "gearshape") }.tag("general")
            AppearanceSettings().tabItem { Label("Appearance", systemImage: "paintpalette") }.tag("appearance")
            NotificationSettings().tabItem { Label("Notifications", systemImage: "bell") }.tag("notifications")
            AccountSettings().tabItem { Label("Accounts", systemImage: "person.crop.circle") }.tag("accounts")
        }
        .frame(width: 560)
    }
}

private struct GeneralSettings: View {
    @Environment(DeckStore.self) private var store
    @AppStorage("menuBar") private var menuBar = true
    @AppStorage("mergeMethod") private var mergeMethod = MergeMethod.squash.rawValue
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @State private var problem: String?

    var body: some View {
        Form {
            Picker("When merging", selection: $mergeMethod) { ForEach(MergeMethod.allCases, id: \.rawValue) { Text($0.label).tag($0.rawValue) } }
            Toggle("Show in menu bar", isOn: $menuBar)
            Toggle("Open at login", isOn: $opensAtLogin).onChange(of: opensAtLogin) { _, on in
                do {
                    if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                    problem = nil
                } catch { problem = "macOS would not change this. Look in System Settings, General, Login Items." }
            }
            if let problem { Text(problem).foregroundStyle(.red) }
            updates
        }
        .formStyle(.grouped)
    }

    @ViewBuilder private var updates: some View {
        let updates = store.updates
        Section {
            if Updates.isSupported {
                Toggle("Look for updates once a day", isOn: Binding { updates.checksByItself } set: { updates.setChecks($0) })
                Toggle("Download them in the background", isOn: Binding { updates.downloadsByItself } set: { updates.setDownloads($0) }).disabled(!updates.checksByItself)
                Toggle(isOn: Binding { updates.getsBetas } set: { updates.setBetas($0) }) {
                    Text("Get beta versions")
                    if !updates.getsBetas, let waiting = updates.ready?.version, waiting.contains("-") {
                        Text("Shipdeck \(waiting) is downloaded already and still installs when you quit.")
                    } else {
                        Text(updates.getsBetas ? "You get new features before they are fully tested. Switch this off, and you keep your version until the next full one." : "New features sooner, before they are fully tested.")
                    }
                }
            }
            LabeledContent("Shipdeck \(Updates.version)") {
                if Updates.isSupported {
                    Button(updates.ready == nil ? "Check Now" : "Update…") { updates.check() }.disabled(!updates.canCheck && updates.ready == nil)
                } else {
                    Text("This build does not update itself").foregroundStyle(.secondary)
                }
            }
        } header: { Text("Updates") }
    }
}

private struct NotificationSettings: View {
    @AppStorage("notifyFailed") private var failed = true
    @AppStorage("notifyPassed") private var passed = false
    @AppStorage("notifyOpened") private var opened = true
    @AppStorage("notifyMerged") private var merged = false

    var body: some View {
        Form {
            Section {
                Toggle("A run fails", isOn: $failed)
                Toggle("A run passes", isOn: $passed)
                Toggle("A pull request opens", isOn: $opened)
                Toggle("A pull request is merged or closed", isOn: $merged)
            } footer: {
                Text("macOS shows these only while Shipdeck is in the background. The bell in the window always lists all of them.").foregroundStyle(.secondary)
            }
            Button("Open Notification Settings") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!) }
        }
        .formStyle(.grouped)
    }
}

private struct AccountSettings: View {
    @Environment(DeckStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    @State private var leaving: Account?

    var body: some View {
        Form {
            Section {
                ForEach(store.accounts) { account in
                    HStack(spacing: 10) {
                        Badge(text: account.initials, color: Theme.badge(for: account.login), size: 28)
                        VStack(alignment: .leading) {
                            Text(account.login).fontWeight(.medium)
                            Text(account.host).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if let page = AppInfo.accessPage, Vault.isSignIn(account) {
                            Button("Access…") { NSWorkspace.shared.open(page) }.help("Opens GitHub, where you ask an organization to let Shipdeck in, or end its access")
                        }
                        if store.health[account.id]?.needsSignIn == true { Button("Sign In…") { openWindow(id: "main"); store.signIn(account) } }
                        Button("Remove…") { leaving = account }
                    }
                }
                if store.accounts.isEmpty { Text("No accounts yet.").foregroundStyle(.secondary) }
            }
            Button("Add Account…") { openWindow(id: "main"); store.isAddingAccount = true }
        }
        .formStyle(.grouped)
        .confirmationDialog("Remove \(leaving?.login ?? "") from Shipdeck?", isPresented: Binding(get: { leaving != nil }, set: { if !$0 { leaving = nil } })) {
            Button("Remove", role: .destructive) { if let leaving { store.remove(leaving) } }
        } message: { Text(DeckStore.removing) }
    }
}
