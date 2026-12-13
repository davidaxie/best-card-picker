import Foundation
import UserNotifications
import CardPickerCore

enum Notifications {
    @discardableResult
    static func requestAuthorization() async -> Bool {
        if UITestSetup.notificationsDenied { return false }
        return (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    static func authorizationStatus() async -> UNAuthorizationStatus {
        if UITestSetup.notificationsDenied { return .denied }
        return await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    /// "Trader Joe's: use Amex Gold (4x)"
    static func postArrival(placeName: String, answer: Answer, placeId: String) async {
        let content = UNMutableNotificationContent()
        content.title = answer.notificationText(placeName: placeName)
        content.body = [answer.reasonLine, answer.runnerUpLine].compactMap { $0 }.joined(separator: "\n")
        content.sound = .default
        content.threadIdentifier = "arrival"
        // Time Sensitive: shows through Focus modes while you're at the
        // register (entitlement in BestCardPicker.entitlements).
        content.interruptionLevel = .timeSensitive
        let request = UNNotificationRequest(identifier: "arrival-\(placeId)", content: content, trigger: nil)
        try? await UNUserNotificationCenter.current().add(request)
    }

    static func removeAll() {
        let c = UNUserNotificationCenter.current()
        c.removeAllPendingNotificationRequests()
        c.removeAllDeliveredNotifications()
    }
}

/// Shows an arrival alert while Card Picker is open too. Without a delegate,
/// iOS drops a notification posted while the app is in front: it never shows
/// and never reaches Notification Center.
final class NotificationPresenter: NSObject, UNUserNotificationCenterDelegate, Sendable {
    static let shared = NotificationPresenter()

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}
