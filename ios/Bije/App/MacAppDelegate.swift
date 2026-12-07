#if os(macOS)
import AppKit
import BijeKit
import UserNotifications

/// The Mac's application delegate: the app keeps running when its window closes (a click on the
/// Dock icon reopens it), notifications route like on the iPhone, and the session follows
/// `MacForeground`: live (socket open) while the window is visible, messages read only while the app
/// is frontmost. APNs as on the iPhone: alert pushes are shown by macOS, silent pushes sync and set the badge.
final class MacAppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    private var screenLocked = false
    private var observers: [(center: NotificationCenter, token: NSObjectProtocol)] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        // A store opened only after « Réessayer » (#287) reads the foreground then.
        AppLaunch.shared.onReady = { [weak self] in self?.updateForeground() }
        AppLaunch.shared.start()
        // Window changes are read once they are done (a closing window is still visible here).
        for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.willCloseNotification,
                     NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification] {
            observe(NotificationCenter.default, name)
        }
        observe(DistributedNotificationCenter.default(), Notification.Name("com.apple.screenIsLocked")) { $0.screenLocked = true }
        observe(DistributedNotificationCenter.default(), Notification.Name("com.apple.screenIsUnlocked")) { $0.screenLocked = false }
        updateForeground()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        // A store that did not open during a background launch (#287) is tried again; `onReady` reads the foreground.
        if AppLaunch.shared.services == nil { AppLaunch.shared.start() } else { updateForeground() }
    }
    func applicationDidResignActive(_ notification: Notification) {
        updateForeground()
        // Another app in front: the share extension may open from it (#193).
        MainActor.assumeIsolated { AppServices.current.map { $0.writeShareTargets($0.session.live) } }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func application(_ application: NSApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let hex = deviceToken.map { String(format: "%02x", $0) }.joined()
        Task { @MainActor in await AppServices.current?.session.live?.registerPushToken(hex) }
    }

    func application(_ application: NSApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        Log.push.error("APNs registration failed: \(error.localizedDescription)")
    }

    /// Silent push (also delivered for alert pushes while the app runs): sync, badge from the store.
    /// The Mac gives no completion handler nor deadline: the app keeps running.
    func application(_ application: NSApplication, didReceiveRemoteNotification userInfo: [String: Any]) {
        Task { @MainActor in
            guard let live = AppServices.current?.session.live else { return }
            let outcome = await live.handleRemoteNotification()
            try? await UNUserNotificationCenter.current().setBadgeCount(outcome.badge)
        }
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name,
                         change: ((MacAppDelegate) -> Void)? = nil) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            change?(self)
            DispatchQueue.main.async { self.updateForeground() }
        }
        observers.append((center, token))
    }

    /// Opens or closes the socket, and allows or holds reads.
    private func updateForeground() {
        MainActor.assumeIsolated {
            let windowVisible = NSApp.windows.contains { window in
                !window.isSheet && window.styleMask.contains(.titled) && window.isVisible
                    && !window.isMiniaturized && window.occlusionState.contains(.visible)
            }
            guard let services = AppServices.current else { return }
            // Reads first: opening the socket re-offers the open conversation's read.
            services.session.readsHeld = !MacForeground.isForeground(appActive: NSApp.isActive,
                                                                     windowVisible: windowVisible,
                                                                     screenLocked: screenLocked)
            services.setActive(MacForeground.showsLive(windowVisible: windowVisible, screenLocked: screenLocked))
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
