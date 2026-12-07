import BijeKit
import UserNotifications
#if os(macOS)
import AppKit
#endif
#if os(iOS)
import UIKit

/// APNs plumbing. Alert pushes are shown by iOS (no Notification Service Extension); the app
/// only syncs. Every push carries `content-available` (#274): an alert push wakes the app in the
/// background so the message is stored before it is touched; a silent one (after a read on
/// another device) syncs and sets the badge from the local store.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    /// iOS gives a background push about 30 s; one sync request alone may take 30 s to time out.
    static let silentPushDeadline: Duration = .seconds(25)

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        // Built here, not in BijeApp.init: the application state is known by now (R3).
        AppLaunch.shared.start()
        return true
    }

    /// The first unlock after a reboot: a store that could not open while the file was protected (a push woke the
    /// app before) opens now, so the next pushes sync without waiting for the app to come on screen (#287).
    func applicationProtectedDataDidBecomeAvailable(_ application: UIApplication) {
        AppLaunch.shared.start()
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let hex = deviceToken.map { String(format: "%02x", $0) }.joined()
        Task { @MainActor in await AppServices.current?.session.live?.registerPushToken(hex) }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        Log.push.error("APNs registration failed: \(error.localizedDescription)")
    }

    /// Any push (alert ones too, #274): sync, badge from the
    /// store (`Queries.totalUnread`, the single unread rule), then the notifications of the
    /// messages read elsewhere are removed (#82). The completion handler is called
    /// exactly once, by the deadline at the latest.
    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any],
                     fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
        Task { @MainActor in
            // A store still closed (protected file at a launch before the first unlock, #287) is tried again.
            AppLaunch.shared.start()
            guard let live = AppServices.current?.session.live else {
                completionHandler(.noData)
                return
            }
            Deadline.race(timeout: Self.silentPushDeadline, fallback: UIBackgroundFetchResult.failed, work: {
                let outcome = await live.handleRemoteNotification()
                try? await UNUserNotificationCenter.current().setBadgeCount(outcome.badge)
                await AppServices.removeReadNotifications(outcome.positions)
                return outcome.synced ? .newData : .failed
            }, completion: completionHandler)
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        await NotificationRouting.presentation(of: notification)
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse) async {
        await NotificationRouting.open(response.notification)
    }
}
#endif

/// What a notification does, the same on the iPhone and the Mac.
enum NotificationRouting {
    /// Push while the app is open: no banner if that conversation is on screen. Answered at once
    /// from `openConversationId`; the sync runs on its own. The Mac asks here even while another app
    /// is in front: the open conversation is then not being looked at, so it shows.
    @MainActor
    static func presentation(of notification: UNNotification) -> UNNotificationPresentationOptions {
        guard let live = AppServices.current?.session.live else { return [] }
        Task { await live.syncNow() }
        #if os(macOS)
        if !NSApplication.shared.isActive { return [.banner, .list, .sound] }
        #endif
        let open = live.openConversationId
        let conversationId = conversationId(of: notification)
        return open != nil && open == conversationId ? [] : [.banner, .list, .sound]
    }

    /// Tap on a notification: open its conversation, on its message when the push names it (#50;
    /// an older server's does not). Ignored without a session (a notification left from before a logout).
    @MainActor
    static func open(_ notification: UNNotification) {
        open(userInfo: notification.request.content.userInfo)
    }

    /// A Bijou's invitation, reminder, change or cancellation (`bijou_id`, no `type` over APNs) opens its page in
    /// « Bijoux »; every other push (a suggestion has only `conversation_id`) opens its conversation (`PushTarget`).
    @MainActor
    static func open(userInfo: [AnyHashable: Any]) {
        guard let target = PushTarget(userInfo: userInfo) else { return }
        guard let services = AppServices.current else {
            // The store did not open yet (#287): kept until `AppLaunch` creates the services.
            AppLaunch.shared.pendingTarget = target
            return
        }
        route(target, in: services)
    }

    /// Ignored without a session (a notification left from before a logout).
    @MainActor
    static func route(_ target: PushTarget, in services: AppServices) {
        guard services.session.live != nil else { return }
        switch target {
        case .bijou(let bijouId):
            services.navigator.section = .bijoux
            services.navigator.pendingBijouId = bijouId
        case .conversation(let conversationId, let messageId):
            services.navigator.notifiedMessage = messageId.map { NotifiedMessage(conversationId: conversationId, messageId: $0) }
            services.navigator.pendingConversationId = conversationId
        }
    }

    /// The server puts the conversation id at the top level of the payload.
    private static func conversationId(of notification: UNNotification) -> String? {
        notification.request.content.userInfo["conversation_id"] as? String
    }
}
