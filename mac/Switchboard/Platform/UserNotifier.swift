import Foundation
import SwitchboardShared
@preconcurrency import UserNotifications

/// Posts through the system notification centre; asks for permission at the first post, not at launch.
final class UserNotifier: NSObject, AppNotifier, UNUserNotificationCenterDelegate, @unchecked Sendable {
    private var onAction: (@Sendable (NotificationAction, [String: String]) -> Void)?
    private let lock = NSLock()
    private var categories: [String: UNNotificationCategory] = [:]
    private var asked = false

    /// Receives actions from now on, including on notifications an earlier run posted; call at launch.
    func activate(onAction: @escaping @Sendable (NotificationAction, [String: String]) -> Void) {
        lock.withLock { self.onAction = onAction }
        UNUserNotificationCenter.current().delegate = self
    }

    func post(_ notification: AppNotification) async {
        let center = UNUserNotificationCenter.current()
        if askOnce() {
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
        }
        let category = register(notification, in: center)
        let content = UNMutableNotificationContent()
        content.title = notification.title
        content.body = notification.body
        content.userInfo = notification.payload
        content.categoryIdentifier = category
        let request = UNNotificationRequest(identifier: notification.id, content: content, trigger: nil)
        try? await center.add(request)
    }

    private func askOnce() -> Bool {
        lock.withLock {
            defer { asked = true }
            return !asked
        }
    }

    /// Each set of action titles is its own category, so a *Switch to <name>* button shows that name. The whole set
    /// is kept here and set before the notification is added, so no category is lost and buttons show at once.
    private func register(_ notification: AppNotification, in center: UNUserNotificationCenter) -> String {
        guard !notification.actions.isEmpty else { return "" }
        let titles = notification.actions.map { notification.actionTitles[$0] ?? $0.rawValue }
        let identifier = "actions:" + zip(notification.actions.map(\.rawValue), titles)
            .map { "\($0)=\($1)" }.joined(separator: "|")
        let all: Set<UNNotificationCategory>? = lock.withLock {
            guard categories[identifier] == nil else { return nil }
            let actions = zip(notification.actions, titles).map { action, title in
                // Switching or restarting changes things, so it needs an unlocked Mac.
                UNNotificationAction(identifier: action.rawValue, title: title,
                                     options: action == .keep ? [] : [.authenticationRequired])
            }
            categories[identifier] = UNNotificationCategory(identifier: identifier, actions: actions,
                                                            intentIdentifiers: [])
            return Set(categories.values)
        }
        if let all { center.setNotificationCategories(all) }
        return identifier
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let payload = response.notification.request.content.userInfo as? [String: String] ?? [:]
        let handler = lock.withLock { onAction }
        if let action = NotificationAction(rawValue: response.actionIdentifier) { handler?(action, payload) }
        completionHandler()
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions)
                                    -> Void) {
        completionHandler([.banner, .list])
    }
}
