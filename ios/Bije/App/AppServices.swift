import BijeKit
import Foundation
import GRDB
import Nuke
import Observation
import UserNotifications
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Process-wide objects: the on-disk store, the Keychain token, the one session (hence the one
/// LiveSession and the one Outbox), Nuke's pipeline. Created by `AppLaunch` at launch (from `AppDelegate`, when
/// `UIApplication.applicationState` already tells a normal launch from a silent-push one), once the store opened.
@MainActor
final class AppServices {
    /// Nil until the store opened (`AppLaunch`): everything that needs the session waits for it.
    static var current: AppServices? { AppLaunch.shared.services }

    let store: Store
    let tokens: TokenStore
    let session: SessionController
    let navigator = AppNavigator()
    private let imageLoader: AuthorizingDataLoader
    private var pushRegisteredForSession = false

    static var supportDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }

    /// The store on disk, or why it did not open (#287): never an in-memory fallback, the file is never deleted.
    /// UI test fixtures use their own in-memory store and never touch the file.
    static func openStore() -> Result<Store, StoreOpeningFailure> {
        #if DEBUG
        if UITestHooks.usesFixtures { return .success(UITestHooks.fixtureStore()) }
        #endif
        return StoreOpening.open(at: supportDirectory.appendingPathComponent("bije.sqlite"))
    }

    init(store: Store) {
        #if DEBUG && os(macOS)
        // In the App Group when there is one, where the share extension reads it too.
        var tokens: TokenStore = DevFileTokenStore(directory: ShareTargets.containerURL ?? Self.supportDirectory)
        #else
        var tokens: TokenStore = KeychainTokenStore()
        #endif
        #if DEBUG
        if UITestHooks.usesFixtures {
            tokens = UITestHooks.fixtureTokens()
        }
        #endif
        // XCUITest launches with -BijeResetState to start from onboarding every time.
        if ProcessInfo.processInfo.arguments.contains("-BijeResetState") {
            tokens.clear()
            try? store.wipeAll()
            try? store.setMeta(.serverURL, nil)
            Self.removeShareTargets()
        }
        self.store = store
        self.tokens = tokens
        var dependencies = SessionDependencies.live
        #if os(iOS)
        dependencies.backgroundActivity = UIKitBackgroundActivity()
        #endif
        #if DEBUG
        if UITestHooks.usesFixtures && UITestHooks.bijouxFixtures {
            let now = UITestHooks.bijouxNow
            dependencies.now = { now }
            let makeAPI = dependencies.makeAPI
            dependencies.makeAPI = { url, tokens, hooks in
                UITestBijouxAPI(base: makeAPI(url, tokens, hooks), me: PreviewData.me, now: now,
                                bijoux: PreviewData.bijoux(now: now), store: store,
                                suggestions: [UITestHooks.bijouSuggestionFixture])
            }
        }
        #endif
        session = SessionController(store: store, tokens: tokens, dependencies: dependencies)

        imageLoader = AuthorizingDataLoader(tokens: tokens)
        var configuration = ImagePipeline.Configuration.withDataCache
        configuration.dataLoader = imageLoader
        ImagePipeline.shared = ImagePipeline(configuration: configuration)

        // Set up before `restore()`, which may start a session and call `onSessionStarted`.
        session.onSessionStarted = { [unowned self] live in
            imageLoader.baseURL = live.serverURL
            live.onBadge = { count in Self.setBadge(count) }
            live.onReadPositions = { positions in Task { await Self.removeReadNotifications(positions) } }
            #if os(macOS)
            live.onLocalAlerts = { alerts in Self.postLocalAlerts(alerts) }
            #else
            // « Enregistrer les photos reçues »: the iPhone only (spec 2026-10-20-media-links-files-design.md). Never
            // asks for the Photos permission; a background task covers a save that started just before the app left
            // the screen, or during the sync of a silent push.
            // « Enregistrer aussi les vidéos (en Wi-Fi) » (#358): a video too, only while on a network not charged by use.
            let baseURL = live.serverURL
            let tokens = live.tokens
            // Started here, so the path is known by the time the first sync brings something.
            let network = UnmeteredNetwork.shared
            live.onSent = { [weak live] conversationId in
                guard let live else { return }
                Task { await Self.offerInShareSheet(conversationId, live) }
            }
            live.isNetworkUnmetered = { network.isUnmetered }
            live.onAutoSavePhoto = { photo in
                let end = await UIKitBackgroundActivity().begin("Enregistrement des photos reçues")
                let saved: Bool
                if photo.isVideo {
                    saved = await VideoSaver.saveReceived(photo, baseURL: baseURL, token: tokens.token())
                } else {
                    saved = await PhotoSaver.saveReceived(photo, baseURL: baseURL)
                }
                await end()
                return saved
            }
            #endif
            pushRegisteredForSession = false
            registerForPushIfActive()
            writeShareTargets(live)
            // Bijoux added with 📅 follow their Bijou (#255).
            BijouCalendar.shared.start(live)
        }
        session.onSessionEnded = { [imageLoader, navigator] in
            BijouCalendar.shared.stop()
            imageLoader.baseURL = nil
            navigator.pendingConversationId = nil
            navigator.pendingBijouId = nil
            navigator.section = .conversations
            // Nothing of the account may stay on disk: Nuke's memory and disk caches (its
            // removeAll is staged, so flush it now), the URLCache Nuke used before it had none,
            // and the shared URLCache.
            ImagePipeline.shared.cache.removeAll()
            (ImagePipeline.shared.configuration.dataCache as? DataCache)?.flush()
            DataLoader.sharedUrlCache.removeAllCachedResponses()
            URLCache.shared.removeAllCachedResponses()
            // Previews of the wiped account must not stay in Notification Center (nor be tapped).
            UNUserNotificationCenter.current().removeAllDeliveredNotifications()
            Self.setBadge(0)
            // The share extension must not offer this account's conversations any more.
            Self.removeShareTargets()
            #if os(iOS)
            Task { await ShareSuggestions.forgetAll() }
            #endif
        }
        // Ruling R3. Read in didFinishLaunching: a normal launch reads `.inactive` here, so the
        // restored session starts with its socket closed and the first `.active` scene phase
        // (BijeApp → `setActive(true)` → SessionController's didSet) opens it; a launch by a
        // silent push reads `.background` and never opens it.
        #if os(iOS)
        session.appIsActive = UIApplication.shared.applicationState == .active
        #else
        // The Mac: the socket opens with the app's first activation (BijeApp follows NSApplication).
        session.appIsActive = NSApplication.shared.isActive
        #endif
        session.restore()
        #if DEBUG
        UITestHooks.scheduleNotificationTap(on: navigator, session: session)
        UITestHooks.applyNavigation(to: navigator)
        #endif
    }

    /// Called by BijeApp on every scene phase change to `.active` or `.background`.
    func setActive(_ active: Bool) {
        session.appIsActive = active
        if active {
            registerForPushIfActive()
            // An event deleted in Calendrier meanwhile: 📅 is back to « Ajouter à mon agenda » at once.
            BijouCalendar.shared.reconcile()
        } else {
            writeShareTargets(session.live)
        }
    }

    /// The share extension (`BijeShare`) reads the conversations from a file of the App Group: written when a
    /// session starts and each time the app leaves the screen (a few kilobytes, the list's own query); on the Mac
    /// also when the app stops being frontmost (MacAppDelegate), its window often staying visible. Nothing without
    /// the App Group (a Mac build signed without the team).
    func writeShareTargets(_ live: LiveSession?) {
        guard let live, let url = ShareTargets.defaultURL,
              let items = try? store.reader.read({ try Queries.conversationList($0, me: live.me) }) else { return }
        let targets = ShareTargets(serverURL: live.serverURL, me: live.me, items: items)
        #if os(iOS)
        // Left or deleted since, or with someone I blocked: the share sheet must not offer them any more.
        let blocked = (try? store.reader.read { try Queries.blockedDirectConversations($0, me: live.me) }) ?? []
        let gone = ShareSuggestions.gone(from: ShareTargets.read(from: url), to: targets) + blocked
        if !gone.isEmpty {
            Task {
                let end = await UIKitBackgroundActivity().begin("Conversations du partage")
                await ShareSuggestions.forget(gone)
                await end()
            }
        }
        #endif
        try? targets.write(to: url)
    }

    #if os(iOS)
    /// I sent a message there: iOS may offer that conversation straight in the share sheet. A background task covers a
    /// message sent just before leaving the app.
    private static func offerInShareSheet(_ conversationId: String, _ live: LiveSession) async {
        guard let conversation = try? await live.store.reader.read({ [me = live.me] db in
            try Queries.shareTarget(db, conversationId: conversationId, me: me)
        }) else { return }
        let end = await UIKitBackgroundActivity().begin("Conversations du partage")
        let image = await ShareSuggestions.image(for: conversation, serverURL: live.serverURL, tokens: live.tokens)
        // Logged out meanwhile: nothing of the account may come back.
        if !live.stopped { await ShareSuggestions.donate(conversation, image: image) }
        await end()
    }
    #endif

    private static func removeShareTargets() {
        if let url = ShareTargets.defaultURL { ShareTargets.remove(at: url) }
    }

    /// Once per session, and only in the foreground (never on a silent-push launch): asks for
    /// alert/badge/sound (the system prompts once), then registers with APNs. The token arrives in
    /// AppDelegate (MacAppDelegate on the Mac), which posts it, so it is posted on every launch
    /// that reaches the foreground.
    private func registerForPushIfActive() {
        guard session.appIsActive, session.live != nil, !pushRegisteredForSession else { return }
        pushRegisteredForSession = true
        Task {
            let center = UNUserNotificationCenter.current()
            let granted: Bool
            do {
                granted = try await center.requestAuthorization(options: [.alert, .badge, .sound])
            } catch {
                Log.push.error("notification authorization failed: \(error.localizedDescription)")
                return
            }
            guard granted else {
                Log.push.notice("notifications not allowed: no APNs registration")
                return
            }
            #if os(iOS)
            UIApplication.shared.registerForRemoteNotifications()
            #else
            NSApplication.shared.registerForRemoteNotifications()
            #endif
        }
    }

    #if os(macOS)
    /// A message came over the open socket (the window is visible) while another app is in front:
    /// the server pushed nothing, so the Mac shows the notification itself, like a push's.
    private static func postLocalAlerts(_ alerts: [LocalAlert.Content]) {
        guard !NSApplication.shared.isActive else { return }
        let center = UNUserNotificationCenter.current()
        for alert in alerts {
            let content = UNMutableNotificationContent()
            content.title = alert.title
            content.body = alert.body
            content.sound = .default
            content.threadIdentifier = alert.conversationId
            // A click opens it (NotificationRouting); `seq` removes it once read (like a push's).
            content.userInfo = ["conversation_id": alert.conversationId, "seq": alert.seq, "message_id": alert.messageId]
            center.add(UNNotificationRequest(identifier: alert.messageId, content: content, trigger: nil))
        }
    }
    #endif

    /// Notifications of the messages read, here or on another device, leave Notification Center
    /// (#82). Runs after every sync, including the one of a silent push sent after a read elsewhere.
    static func removeReadNotifications(_ positions: [String: ReadNotifications.Position]) async {
        let center = UNUserNotificationCenter.current()
        let delivered = await center.deliveredNotifications().map { notification in
            let content = notification.request.content
            return ReadNotifications.Delivered(id: notification.request.identifier, conversationId: content.threadIdentifier,
                                               seq: (content.userInfo["seq"] as? NSNumber)?.int64Value)
        }
        let ids = ReadNotifications.toRemove(delivered, positions: positions)
        if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
    }

    static func setBadge(_ count: Int) {
        Task { try? await UNUserNotificationCenter.current().setBadgeCount(count) }
    }
}

#if os(iOS)
/// A `UIApplication` background task per outbox drain, so a send started just before the user
/// locks the phone still goes out. Ends when the drain returns, or when iOS expires it.
struct UIKitBackgroundActivity: BackgroundActivity {
    func begin(_ name: String) async -> @Sendable () async -> Void {
        let task = await BackgroundTask(name: name)
        return { await task.end() }
    }
}

@MainActor
private final class BackgroundTask {
    private var id: UIBackgroundTaskIdentifier = .invalid

    init(name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            MainActor.assumeIsolated { self?.end() }
        }
    }

    /// Idempotent: the drain's end and the expiration handler may both call it.
    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
#endif

/// The app's top level: the iPhone's tabs, the Mac's icon column (where « Réglages » opens the settings sheet).
enum RootSection: Hashable {
    case conversations, bijoux, settings
}

struct NotifiedMessage: Equatable {
    var conversationId: String
    var messageId: String
    /// Known for a message search result (#31): a jump that loads the history stops once past it.
    var seq: Int64? = nil
}

/// Where a notification tap asks to go. The conversation list consumes it by pushing only that
/// conversation (a deep link straight to its details is not supported).
@MainActor
@Observable
final class AppNavigator {
    /// The tab shown (iPhone) or the sidebar's content (Mac). A pending conversation shows « Discussions », a
    /// pending Bijou « Bijoux ».
    var section: RootSection = .conversations
    var pendingConversationId: String?
    /// A Bijou to open (a notification tap): the Bijoux list consumes it by opening only that Bijou.
    var pendingBijouId: String?
    /// The message of the tapped notification (#50): its conversation opens on it. Set before
    /// `pendingConversationId`; the conversation screen takes it.
    var notifiedMessage: NotifiedMessage?
    /// Bumped by the Mac's app menu (« Profil et réglages… ») to open the settings.
    var settingsRequest = 0
    /// The Mac's « Conversations » menu: ⌘F puts the cursor in the list's search field.
    var searchRequest = 0
    /// ... and ⌘1 to ⌘9 open the conversation at that position in the list as shown (1-based).
    var positionRequest: Int?
    /// ... ⌃⇥ / ⌃⇧⇥: the next (+1) or previous (-1) conversation in that order, wrapping around.
    var stepRequest: Int?
    /// Escape in the search field: the search is cleared and the open conversation's composer takes
    /// the cursor back.
    var composerFocusRequest = 0
    var clearSearchRequest = 0
    #if os(macOS)
    /// Files or images dropped on a conversation of the sidebar, for that conversation once open.
    var pendingDrop: PendingDrop?
    #endif
}
