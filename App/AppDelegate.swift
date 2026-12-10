import UIKit
import UserNotifications

// Push notifications: the device token goes to the issuers this phone is paired with (through their inbox), and a
// tapped notification opens the request it names. A notification holds no check code and no secret.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
        let hex = token.map { String(format: "%02x", $0) }.joined()
        Task { @MainActor in AppModel.shared.pushToken = hex; await AppModel.shared.refresh() }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        Task { @MainActor in AppModel.shared.pushProblem = error.localizedDescription }
    }

    // In the foreground: show it, and bring the list up to date.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        Task { @MainActor in await AppModel.shared.refresh() }
        return [.banner, .list, .sound]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo["shipkey"] as? [String: Any]
        guard let kind = info?["kind"] as? String else { return }
        if let id = info?["id"] as? String {
            await AppModel.shared.openPushed(kind: kind, id: id)
        } else if info?["relay"] as? Bool == true {
            // Through a node's push relay: the notification names no request.
            await AppModel.shared.openPushed(kind: kind)
        }
    }
}
