import PortierCore
import UserNotifications

final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    private static let category = "suspected-port"
    private static let stopAction = "stop"
    private static let ignoreAction = "ignore"

    var onStop: (String) -> Void = { _ in }
    var onIgnore: (String) -> Void = { _ in }

    private var announced: Set<String>
    private var center: UNUserNotificationCenter { .current() }

    /// Notifications outlive the app, so the ones from an earlier run are still tracked.
    init(announced: Set<String>) {
        self.announced = announced
        super.init()
    }

    func requestPermission() async {
        center.delegate = self
        center.setNotificationCategories([
            UNNotificationCategory(
                identifier: Self.category,
                actions: [
                    UNNotificationAction(identifier: Self.stopAction, title: "Stop", options: .destructive),
                    UNNotificationAction(identifier: Self.ignoreAction, title: "Ignore"),
                ],
                intentIdentifiers: [])
        ])
        // Without permission the count in the menu bar still works.
        _ = try? await center.requestAuthorization(options: [.alert])
    }

    func announce(_ entry: PortEntry) {
        let content = UNMutableNotificationContent()
        content.title = "Port \(String(entry.port)) looks forgotten"
        content.body = [entry.projectName, entry.name, Wording.session(entry) ?? Wording.origin(entry)]
            .compactMap(\.self).joined(separator: " · ")
        content.categoryIdentifier = Self.category
        announced.insert(entry.id)
        center.add(UNNotificationRequest(identifier: entry.id, content: content, trigger: nil))
    }

    /// Removes warnings that no longer apply, so an old notification cannot offer to stop a port that is in use.
    func withdraw(except current: Set<String>) {
        let outdated = announced.subtracting(current)
        guard !outdated.isEmpty else { return }
        center.removeDeliveredNotifications(withIdentifiers: Array(outdated))
        announced.subtract(outdated)
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        let id = response.notification.request.identifier
        let action = response.actionIdentifier
        await MainActor.run {
            if action == Self.stopAction { onStop(id) }
            if action == Self.ignoreAction { onIgnore(id) }
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions { [.banner, .list] }
}
