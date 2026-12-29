import AppKit
import UserNotifications

/// Shows alerts through Notification Center. Local only: nothing is sent.
@MainActor
final class AlertNotifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = AlertNotifier()

    private var onOpen: ((AlertDestination) -> Void)?

    /// Has to happen before the app finishes launching: a click on an old
    /// alert may be what launched it.
    func start(onOpen: @escaping (AlertDestination) -> Void) {
        self.onOpen = onOpen
        UNUserNotificationCenter.current().delegate = self
    }

    /// Asks macOS once; later calls return the user's earlier answer.
    func requestPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func isDenied() async -> Bool {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
    }

    func openNotificationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    func post(_ message: AlertMessage, time: TimeInterval) {
        let content = UNMutableNotificationContent()
        content.title = message.title
        content.body = message.body
        content.userInfo = AlertDestination(message, time: time).userInfo
        // One banner per rule: a newer one replaces the older.
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: message.rule.rawValue, content: content, trigger: nil))
    }

    /// Without this macOS drops alerts while the settings window is in front,
    /// which is where they get turned on.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let destination = response.actionIdentifier == UNNotificationDefaultActionIdentifier
            ? AlertDestination(userInfo: response.notification.request.content.userInfo) : nil
        DispatchQueue.main.async {
            MainActor.assumeIsolated { if let destination { self.onOpen?(destination) } }
            completionHandler()
        }
    }
}
