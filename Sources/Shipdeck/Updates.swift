import AppKit
import Combine
import Observation
import ShipdeckCore
import Sparkle

/// Keeps Shipdeck up to date, through Sparkle.
///
/// A new version downloads in the background and never interrupts: a green button in the toolbar says it is ready, and it
/// installs when that is pressed or when Shipdeck quits. After an update, the What's New sheet shows every version since
/// the one that was there before.
///
/// Every download is checked against the public key in Info.plist (`SUPublicEDKey`). Builds without that key, such as
/// `swift run` and local ones, never look for updates.
@MainActor
@Observable
final class Updates: NSObject {
    enum Sheet: Identifiable {
        case ready(Release)
        case whatsNew([Release])
        var id: String {
            switch self {
            case .ready(let r): "ready \(r.version)"
            case .whatsNew(let all): "new \(all.first?.version ?? "")"
            }
        }
    }

    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    static let isSupported: Bool = {
        let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? ""
        return !key.isEmpty && Bundle.main.bundleURL.pathExtension == "app"
    }()

    /// Every version in the change log that ships inside the app.
    static let releases: [Release] = {
        guard let file = Bundle.main.url(forResource: "CHANGELOG", withExtension: "md"), let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        return ReleaseNotes.parse(text)
    }()

    var sheet: Sheet?
    /// Downloaded and waiting for a restart.
    var ready: Release?
    /// Found but not downloaded, because automatic downloads are off or macOS needs a password first.
    var found: String?
    private(set) var canCheck = false
    private(set) var checksByItself = true
    private(set) var downloadsByItself = true
    /// Whether betas are offered too. The feed marks them, and Sparkle hides them from everyone else.
    private(set) var getsBetas = UserDefaults.standard.bool(forKey: Updates.betasKey)

    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    @ObservationIgnored private var watching: [AnyCancellable] = []
    @ObservationIgnored private var installNow: (() -> Void)?

    nonisolated static let betasKey = "getsBetas"
    private static let lastVersionKey = "lastVersion"
    private static let checkAgainKey = "checkForUpdatesAfterRestart"

    func start() {
        let defaults = UserDefaults.standard
        if let last = defaults.string(forKey: Self.lastVersionKey), ReleaseNotes.isNewer(Self.version, than: last) || ReleaseNotes.finishes(Self.version, last) {
            let news = ReleaseNotes.between(last, and: Self.version, in: Self.releases)
            if !news.isEmpty { sheet = .whatsNew(news) }
        }
        defaults.set(Self.version, forKey: Self.lastVersionKey)

        guard Self.isSupported else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: self)
        self.controller = controller
        let updater = controller.updater
        updater.publisher(for: \.canCheckForUpdates).receive(on: DispatchQueue.main).sink { [weak self] in self?.canCheck = $0 }.store(in: &watching)
        // Sparkle's own window has a checkbox for these too, so follow its value instead of keeping a second one.
        updater.publisher(for: \.automaticallyChecksForUpdates).receive(on: DispatchQueue.main).sink { [weak self] in self?.checksByItself = $0 }.store(in: &watching)
        updater.publisher(for: \.automaticallyDownloadsUpdates).receive(on: DispatchQueue.main).sink { [weak self] in self?.downloadsByItself = $0 }.store(in: &watching)

        // An update can wait for days until the restart. Look once more, in case a newer one came out since.
        if defaults.bool(forKey: Self.checkAgainKey) {
            defaults.removeObject(forKey: Self.checkAgainKey)
            Task { [weak updater] in
                try? await Task.sleep(for: .seconds(5))
                updater?.checkForUpdatesInBackground()
            }
        }
    }

    /// Asked for by the person. Sparkle shows its window, also to say that there is nothing new.
    func check() {
        if let ready { sheet = .ready(ready); return }
        NSApp.activate()
        controller?.checkForUpdates(nil)
    }

    func restart() {
        guard let installNow else { return }
        UserDefaults.standard.set(true, forKey: Self.checkAgainKey)
        installNow()
    }

    func showWhatsNew() {
        let shipped = Self.releases.filter { !ReleaseNotes.isNewer($0.version, than: Self.version) }
        sheet = .whatsNew(shipped.isEmpty ? Self.releases : shipped)
    }

    func setChecks(_ on: Bool) { controller?.updater.automaticallyChecksForUpdates = on }
    func setDownloads(_ on: Bool) { controller?.updater.automaticallyDownloadsUpdates = on }

    func setBetas(_ on: Bool) {
        getsBetas = on
        UserDefaults.standard.set(on, forKey: Self.betasKey)
        // Someone who wants betas wants the one that is there now, not tomorrow.
        if on { controller?.updater.checkForUpdatesInBackground() } else { controller?.updater.resetUpdateCycle() }
    }

    private static func release(_ version: String, _ notes: String?) -> Release {
        ReleaseNotes.parse("## \(version)\n\(notes ?? "")").first ?? Release(version: version, date: nil, summary: "", groups: [])
    }
}

// Sparkle calls all of these on the main thread.
extension Updates: SPUUpdaterDelegate, SPUStandardUserDriverDelegate {
    /// Full versions always come. Betas only for those who asked for them.
    nonisolated func allowedChannels(for updater: SPUUpdater) -> Set<String> { UserDefaults.standard.bool(forKey: Updates.betasKey) ? ["beta"] : [] }

    nonisolated func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem, immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        let version = item.displayVersionString, notes = item.itemDescription
        MainActor.assumeIsolated {
            installNow = immediateInstallHandler
            found = nil
            ready = Self.release(version, notes)
        }
        return true
    }

    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    /// No window out of nowhere: the toolbar button brings Sparkle's window up when it is pressed.
    nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool { false }

    nonisolated func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        guard !handleShowingUpdate else { return }
        let version = update.displayVersionString
        MainActor.assumeIsolated { found = version }
    }

    nonisolated func standardUserDriverWillFinishUpdateSession() {
        MainActor.assumeIsolated { found = nil }
    }
}
