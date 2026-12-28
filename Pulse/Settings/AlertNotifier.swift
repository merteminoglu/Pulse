import AppKit
import UserNotifications

/// Shows alerts through Notification Center. Local only: nothing is sent.
@MainActor
final class AlertNotifier: NSObject {
    static let shared = AlertNotifier()

    /// Asks macOS once; later calls return the user's earlier answer.
    func requestPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func openNotificationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    func post(_ message: AlertMessage) {
        let content = UNMutableNotificationContent()
        content.title = message.title
        content.body = message.body
        // One banner per rule: a newer one replaces the older.
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: message.rule.rawValue, content: content, trigger: nil))
    }
}
