import AppKit
import ShipdeckCore
import SwiftUI

/// Photographs the app with sample data: `Shipdeck --snapshot <folder>`.
/// CI uses it to show what a change looks like, and the website uses the pictures.
@MainActor
final class Snapshots {
    private let store: DeckStore
    private let folder: URL

    init(store: DeckStore, folder: URL) {
        self.store = store
        self.folder = folder
    }

    func start() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let now = Date()
        Spinner.isStill = true
        Self.allowWindowsLargerThanTheScreen()
        store.frozenNow = now
        SampleData.fill(store, now: now)
        Task {
            await run()
            NSApp.terminate(nil)
        }
    }

    private func run() async {
        await pause(2)
        guard let window = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" }) ?? NSApp.windows.first(where: { $0.styleMask.contains(.titled) }) else {
            print("SNAP no window")
            return
        }
        window.setFrame(NSRect(x: 0, y: 0, width: 1440, height: 900), display: true)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        await pause(1)
        for item in window.toolbar?.items ?? [] { print("SNAP toolbar \(item.itemIdentifier.rawValue) visible=\(item.isVisible) frame=\(item.view?.frame ?? .zero)") }

        for (look, name) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
            NSApp.appearance = NSAppearance(named: name)
            await pause(1)
            await take("dashboard-\(look)", window)

            if let failed = store.openPulls.values.flatMap({ $0 }).first(where: { $0.number == 94 }) { store.open(failed) }
            await pause(0.8)
            await take("failure-\(look)", window)

            if look == "dark", let pull = store.openPulls.values.flatMap({ $0 }).first(where: { $0.number == 218 }) {
                store.open(pull)
                store.pullTab = .files
                await pause(0.8)
                await take("files-dark", window)
                store.push(.commit(pull.repoID, "a41c9e2"))
                await pause(0.8)
                await take("commit-dark", window)
                for (section, name) in [(RepoSection.issues, "issues"), (.code, "code"), (.commits, "commits"), (.actions, "actions"), (.releases, "releases")] {
                    store.go(section)
                    await pause(0.8)
                    await take("\(name)-dark", window)
                }
                if let failed = store.openPulls.values.flatMap({ $0 }).first(where: { $0.number == 94 }), let run = store.runs(for: failed).first {
                    store.push(.run(run.id))
                    await pause(0.8)
                    await take("run-dark", window)
                }
            }

            if let pull = store.openPulls.values.flatMap({ $0 }).first(where: { $0.number == 211 }), let session = store.shelf.merges[pull.id], let file = session.plan.conflicts.first {
                store.open(pull)
                await pause(0.6)
                await take("conflicted-\(look)", window)
                store.openConflicts(pull)
                session.file = file.path
                session.set(.ours, file, MergeSession.open(in: file)[0])
                session.set(.theirs, file, MergeSession.open(in: file)[1])
                await pause(1)
                await take("conflicts-\(look)", window)
                session.file = session.plan.conflicts.last?.path
                await pause(0.6)
                await take("conflict-deleted-\(look)", window)
            }

            UserDefaults.standard.set(false, forKey: "liveOpen")
            for name in ["lamplight", "press-kit"] { if let repo = store.repos.values.first(where: { $0.name == name }) { store.togglePin(repo.id) } }
            await pause(1)
            await take("pinned-\(look)", window)
            UserDefaults.standard.removeObject(forKey: "liveOpen")
            for (name, view) in [("accounts", AnyView(AccountList(close: {}))), ("repo-hover", AnyView(HoveredList().frame(width: 264, height: 480)))] {
                let small = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
                small.isReleasedWhenClosed = false
                small.contentView = NSHostingView(rootView: view.environment(store).environment(\.showsHover, true).background(Theme.muted).foregroundStyle(Theme.text).font(.system(size: 13)))
                small.setContentSize(small.contentView!.fittingSize)
                small.orderFront(nil)
                await pause(0.6)
                await take("\(name)-\(look)", small)
                small.close()
            }
            store.pinned = []

            for period in Period.allCases {
                UserDefaults.standard.set(period.rawValue, forKey: "shippedPeriod")
                store.showShipped()
                await pause(1)
                await take("shipped-\(period.rawValue)-\(look)", window)
            }
            UserDefaults.standard.set(false, forKey: "liveOpen")
            UserDefaults.standard.set("week", forKey: "shippedPeriod")
            await pause(1)
            await take("shipped-\(look)", window)
            UserDefaults.standard.removeObject(forKey: "liveOpen")
            store.compose = .recap(.week)
            await pause(1)
            await take("recap-\(look)", window)
            store.compose = nil
            await pause(0.8)

            await products(look, window)

            store.showNeeds()
            await pause(0.8)
            await take("needs-\(look)", window)
            store.isSearching = true
            await pause(0.8)
            await take("search-\(look)", window)
            store.isSearching = false
            if let tide = store.repos.values.first(where: { $0.name == "tidewater" }) {
                store.go(.actions, in: tide.id)
                store.compose = .workflow
                await pause(1)
                await take("workflow-\(look)", window)
                store.compose = nil
                await pause(0.8)
            }

            store.showsLive = true
            await pause(0.8)
            await take("live-\(look)", window)

            store.showAllInsights()
            await pause(0.8)
            await take("insights-\(look)", window)

            store.scope = nil
            store.selectedInsight = store.visibleInsights.first { $0.fix == nil }?.id
            await pause(0.6)
            await take("insight-manual-\(look)", window)
            store.scope = store.accounts.first?.id
            if let missing = store.visibleInsights.first(where: { $0.rule == "license" }), let repo = store.repos[missing.repoID], let account = store.accounts.first {
                store.selectedInsight = missing.id
                store.failure = DeckStore.Failure(text: "\(account.login): \(DeckStore.why(.signedOut))", signIn: account)
                await pause(0.6)
                await take("signed-out-\(look)", window)
                store.failure = nil
                store.compose = .license(repo)
                await pause(1)
                await take("license-\(look)", window)
                store.compose = nil
                await pause(0.8)
                store.compose = .policy(repo)
                await pause(1)
                await take("policy-\(look)", window)
                store.compose = nil
                await pause(0.8)
            }

            if let risky = store.repos.values.flatMap({ store.insights[$0.id] ?? [] }).first(where: { $0.fix?.isDestructive == true }) { store.askFix(risky) }
            await pause(1.2)
            await take("confirm-\(look)", window)
            store.confirmation = nil
            await pause(0.8)

            if let next = Updates.releases.first { store.updates.ready = next }
            await pause(0.6)
            await take("update-\(look)", window)
            store.updates.check()
            await pause(1.2)
            await take("update-ready-\(look)", window)
            store.updates.sheet = nil
            store.updates.ready = nil
            await pause(0.8)
            store.updates.showWhatsNew()
            await pause(1.2)
            await take("whats-new-\(look)", window)
            store.updates.sheet = nil
            await pause(0.8)

            store.isAddingAccount = true
            await pause(1.2)
            await take("add-account-\(look)", window)
            store.isAddingAccount = false
            await pause(0.8)

            if let first = store.openPulls.values.flatMap({ $0 }).first(where: { $0.number == 218 }) { store.open(first) }
            await pause(0.4)
        }
        await panel()
    }

    /// A product from the list to "out everywhere", and the themes.
    private func products(_ look: String, _ window: NSWindow) async {
        UserDefaults.standard.set(false, forKey: "liveOpen")
        store.showProducts()
        await pause(0.8)
        await take("products-\(look)", window)
        guard let tide = store.repos.values.first(where: { $0.name == "tidewater" }), let kiln = store.repos.values.first(where: { $0.name == "kiln-cli" }) else { return }
        store.showNext(tide.id)
        await pause(0.8)
        await take("next-\(look)", window)
        for (name, sheet) in [("ship", Compose.ship(tide)), ("beta", .beta(tide)), ("version", .version(tide)), ("setup", .setup(tide)), ("secret", .secret(kiln, "NPM_TOKEN"))] {
            store.compose = sheet
            await pause(1)
            await take("\(name)-\(look)", window)
            store.compose = nil
            await pause(0.8)
        }
        store.showNext(kiln.id)
        await pause(0.8)
        await take("blocked-\(look)", window)

        let before = (store.dock.latest[tide.id], store.dock.waiting[tide.id], store.dock.readings[tide.id])
        store.startShip(tide)
        store.demoShip(tide, stopsAt: 5)
        await pause(1.5)
        await take("shipping-\(look)", window)
        store.dock.runs[tide.id]?.state = .failed
        if let run = store.dock.runs[tide.id], let at = store.jobs[run.id]?.firstIndex(where: { $0.state == .running }) {
            store.jobs[run.id]?[at].state = .failed
            store.dock.excerpts[store.jobs[run.id]![at].id] = "error: The specified item could not be found in the keychain.\ncodesign failed with exit code 1"
        }
        await pause(0.6)
        await take("stopped-\(look)", window)
        store.endPlan(tide)
        if let atlas = store.repos.values.first(where: { $0.name == "lamplight" }) { store.showNext(atlas.id); await pause(0.8); await take("out-\(look)", window) }
        (store.dock.latest[tide.id], store.dock.waiting[tide.id], store.dock.readings[tide.id]) = before

        // Each theme once, in the look that shows it best.
        for theme in ColorTheme.allCases where theme != .github && (look == "dark" || !theme.isDarkOnly) {
            Paint.shared.set(theme)
            NSApp.appearance = NSAppearance(named: look == "dark" ? .darkAqua : .aqua)
            store.showNext(tide.id)
            await pause(0.8)
            await take("theme-\(theme.rawValue)-\(look)", window)
            store.showProducts()
            await pause(0.6)
            await take("theme-\(theme.rawValue)-products-\(look)", window)
        }
        Paint.shared.set(.liquidGlass)
        NSApp.appearance = NSAppearance(named: look == "dark" ? .darkAqua : .aqua)
        let small = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
        small.isReleasedWhenClosed = false
        small.title = "Appearance"
        small.contentView = NSHostingView(rootView: AppearanceSettings().frame(width: 560, height: 330).environment(store))
        small.setContentSize(small.contentView!.fittingSize)
        small.orderFront(nil)
        await pause(0.8)
        await take("appearance-\(look)", small)
        small.close()
        Paint.shared.set(.github)
        NSApp.appearance = NSAppearance(named: look == "dark" ? .darkAqua : .aqua)
        UserDefaults.standard.removeObject(forKey: "liveOpen")
        await pause(0.6)
    }

    /// The menu bar panel lives in a window of its own, so it is hosted separately.
    private func panel() async {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        let host = NSHostingView(rootView: MenuPanel().environment(store))
        host.frame.size = host.fittingSize
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: 40, y: 40), size: host.fittingSize), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        await pause(1)
        await take("menu-dark", window)
    }

    private func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

    private func take(_ name: String, _ window: NSWindow) async {
        guard let data = Self.png(of: window) else { print("SNAP failed \(name)"); return }
        try? data.write(to: folder.appending(path: "\(name).png"))
        // Drawn again at twice the size, for the website.
        if window.sheets.isEmpty, let sharp = Self.sharp(window) { try? sharp.write(to: folder.appending(path: "\(name)@2x.png")) }
        print("SNAP \(name)")
    }

    private static func sharp(_ window: NSWindow) -> Data? {
        guard let view = window.contentView?.superview ?? window.contentView else { return nil }
        let size = view.bounds.size
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return nil }
        rep.size = size
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }

    /// CI has a small screen, and macOS would shrink the window to fit it.
    private static func allowWindowsLargerThanTheScreen() {
        let selector = #selector(NSWindow.constrainFrameRect(_:to:))
        guard let method = class_getInstanceMethod(NSWindow.self, selector) else { return }
        let same: @convention(block) (NSWindow, NSRect, NSScreen?) -> NSRect = { _, rect, _ in rect }
        method_setImplementation(method, imp_implementationWithBlock(same))
    }

    private static func png(of window: NSWindow) -> Data? {
        // An app may picture its own windows without asking for screen recording.
        typealias Capture = @convention(c) (CGRect, CGWindowListOption, CGWindowID, CGWindowImageOption) -> Unmanaged<CGImage>?
        if let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") {
            let capture = unsafeBitCast(symbol, to: Capture.self)
            // A sheet is a window of its own, so take the screen area around the window.
            let ids: [CGWindowID] = ([window] + window.sheets).map { CGWindowID($0.windowNumber) }
            let height = NSScreen.screens.first?.frame.height ?? 0
            let f = window.frame
            let area = CGRect(x: f.minX, y: height - f.maxY, width: f.width, height: f.height)
            let option: CGWindowListOption = ids.count > 1 ? .optionOnScreenOnly : .optionIncludingWindow
            if let image = capture(ids.count > 1 ? area : .null, option, ids.count > 1 ? kCGNullWindowID : ids[0], [.bestResolution, .boundsIgnoreFraming])?.takeRetainedValue(), image.width > 10 {
                return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
            }
        }
        guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }
}

private struct HoveredList: View {
    @FocusState private var focused: Bool
    var body: some View { RepoList(filterFocused: $focused) }
}
