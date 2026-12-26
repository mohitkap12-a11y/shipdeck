import AppKit
import ShipdeckCore
import UserNotifications

/// macOS notifications for what finished while you were elsewhere.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    /// Opens the pull request a notification is about, or re-runs its failed jobs.
    var onOpen: ((DeckEvent) -> Void)?
    var onRerun: ((DeckEvent) -> Void)?

    /// The notification system works only inside a real app bundle.
    private var center: UNUserNotificationCenter? { Bundle.main.bundleIdentifier == nil ? nil : .current() }

    func setUp() {
        guard let center else { return }
        center.delegate = self
        let view = UNNotificationAction(identifier: "view", title: "View", options: .foreground)
        let rerun = UNNotificationAction(identifier: "rerun", title: "Re-run Failed Jobs")
        center.setNotificationCategories([
            UNNotificationCategory(identifier: "failed", actions: [rerun, view], intentIdentifiers: []),
            UNNotificationCategory(identifier: "other", actions: [view], intentIdentifiers: []),
        ])
    }

    /// Asked after the first account is added, when it is clear what for.
    func askIfNeeded() { center?.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in } }

    private func wants(_ kind: DeckEvent.Kind) -> Bool {
        let d = UserDefaults.standard
        switch kind {
        case .runFailed: return d.object(forKey: "notifyFailed") as? Bool ?? true
        case .runPassed: return d.object(forKey: "notifyPassed") as? Bool ?? false
        case .pullOpened: return d.object(forKey: "notifyOpened") as? Bool ?? true
        case .pullMerged, .pullClosed: return d.object(forKey: "notifyMerged") as? Bool ?? false
        case .shipped, .shipStopped: return true
        case .runStarted, .runCancelled: return false
        }
    }

    func post(_ event: DeckEvent, isAppActive: Bool) {
        // The window already shows it.
        guard !isAppActive, wants(event.kind), let center else { return }
        let note = UNMutableNotificationContent()
        note.title = event.title
        note.subtitle = event.pull.map { "\(event.repoName) #\($0)" } ?? event.repoName
        note.body = event.detail
        note.categoryIdentifier = event.kind == .runFailed ? "failed" : "other"
        note.threadIdentifier = event.repoID
        if event.kind == .runFailed { note.sound = .default }
        if let data = try? JSONEncoder().encode(event) { note.userInfo = ["event": data] }
        center.add(UNNotificationRequest(identifier: event.id, content: note, trigger: nil))
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let action = response.actionIdentifier
        guard let data = response.notification.request.content.userInfo["event"] as? Data,
              let event = try? JSONDecoder().decode(DeckEvent.self, from: data) else { return }
        await MainActor.run {
            if action == "rerun" { onRerun?(event) } else { onOpen?(event) }
        }
    }
}
