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

/// Process-wide objects: the main account's on-disk store, the account manager (one session per account, spec
/// `2026-12-27-multi-server-design.md`), Nuke's pipeline. Created by `AppLaunch` at launch (from `AppDelegate`, when
/// `UIApplication.applicationState` already tells a normal launch from a silent-push one), once the store opened.
@MainActor
final class AppServices {
    /// Nil until the store opened (`AppLaunch`): everything that needs the session waits for it.
    static var current: AppServices? { AppLaunch.shared.services }

    /// The main account's database (`bije.sqlite`, the single account's of before).
    let store: Store
    let accounts: AccountManager
    let navigator = AppNavigator()
    private let imageLoader: AuthorizingDataLoader
    private var pushRequested = false
    /// The other accounts' databases, opened once.
    private var stores: [String: Store] = [:]
    /// Each running account's server: what to clean once it is gone (its notifications, its media cache).
    private var servers: [String: URL] = [:]
    /// Nuke's disk cache, one folder per server: an account's logout empties only its server's.
    private let mediaCache: ServerDataCache
    #if os(iOS)
    /// Each account's conversations donated to the share sheet since the launch: to forget with it.
    private var offeredInShareSheet: [String: Set<String>] = [:]
    #endif

    static var supportDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }

    /// The main store on disk, or why it did not open (#287): never an in-memory fallback, the file is never deleted.
    /// UI test fixtures use their own in-memory store and never touch the file.
    static func openStore() -> Result<Store, StoreOpeningFailure> {
        #if DEBUG
        if UITestHooks.usesFixtures { return .success(UITestHooks.fixtureStore()) }
        #endif
        return StoreOpening.open(at: AccountsStore.databaseURL(for: Account.mainId, supportDirectory: supportDirectory))
    }

    /// The account list's place: the App Group (read by the extensions), or a fresh folder for UI test fixtures.
    private static func makeAccountsStore() -> AccountsStore {
        #if DEBUG
        if UITestHooks.usesFixtures {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("uitest-accounts", isDirectory: true)
            try? FileManager.default.removeItem(at: directory)
            return AccountsStore(directory: directory)
        }
        #endif
        return AccountsStore.shared(fallback: supportDirectory)
    }

    /// An account's token: the Keychain (`Account.tokenKey`), a file on a Debug Mac, memory for UI test fixtures.
    private static func makeTokens(_ accountId: String) -> TokenStore {
        #if DEBUG
        if UITestHooks.usesFixtures {
            return accountId == Account.mainId ? UITestHooks.fixtureTokens() : InMemoryTokenStore()
        }
        #endif
        #if DEBUG && os(macOS)
        // In the App Group when there is one, where the share extension reads it too.
        return DevFileTokenStore(directory: ShareTargets.containerURL ?? supportDirectory,
                                 fileName: DevFileTokenStore.fileName(for: accountId))
        #else
        return KeychainTokenStore(account: Account.tokenKey(for: accountId))
        #endif
    }

    /// The badge's ledger, shared with the notification extension.
    private static var ledgerURL: URL? {
        ShareTargets.containerURL?.appendingPathComponent(BadgeLedger.fileName, isDirectory: false)
    }

    init(store: Store) {
        self.store = store
        let accountsStore = Self.makeAccountsStore()
        // XCUITest launches with -BijeResetState to start from onboarding every time.
        if ProcessInfo.processInfo.arguments.contains("-BijeResetState") {
            for account in accountsStore.load()?.accounts ?? [] {
                Self.makeTokens(account.id).clear()
                Self.removeShareTargets(accountId: account.id)
            }
            Self.makeTokens(Account.mainId).clear()
            try? store.wipeAll()
            try? store.setMeta(.serverURL, nil)
            try? FileManager.default.removeItem(at: accountsStore.fileURL)
            Self.removeShareTargets(accountId: Account.mainId)
        }
        var dependencies = SessionDependencies.live
        #if os(iOS)
        dependencies.backgroundActivity = UIKitBackgroundActivity()
        #endif
        #if DEBUG
        if UITestHooks.usesFixtures && UITestHooks.appStoreLook {
            // Never offline (`-BijeUITestAppStore`): failed requests do not reach the banner, the socket stays silent.
            let makeAPI = dependencies.makeAPI
            dependencies.makeAPI = { url, tokens, hooks in
                makeAPI(url, tokens, APIHooks(onUnauthorized: hooks.onUnauthorized))
            }
            dependencies.makeSocket = { _, _ in UITestSilentSocket() }
        }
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
        let imageLoader = AuthorizingDataLoader()
        self.imageLoader = imageLoader
        var configuration = ImagePipeline.Configuration.withDataCache
        let mediaCache = ServerDataCache(shared: configuration.dataCache as? DataCache)
        self.mediaCache = mediaCache
        configuration.dataCache = mediaCache
        configuration.dataLoader = imageLoader
        ImagePipeline.shared = ImagePipeline(configuration: configuration)

        var openStoreRef: (@MainActor (String) -> Store?)?
        var removeFilesRef: (@MainActor (String) -> Void)?
        accounts = AccountManager(
            accountsStore: accountsStore, dependencies: dependencies,
            openStore: { id in openStoreRef?(id) },
            makeTokens: { Self.makeTokens($0) },
            pushKeys: KeychainPushKeyStore(), ledgerURL: Self.ledgerURL, defaults: .standard,
            removeAccountFiles: { id in removeFilesRef?(id) })
        openStoreRef = { [unowned self] id in self.openStore(id) }
        removeFilesRef = { [unowned self] id in self.removeFiles(id) }
        #if DEBUG
        accounts.apnsSandbox = true
        #endif

        // Set up before `restore()`, which may start sessions and call `onAccountStarted`.
        accounts.onAccountStarted = { [unowned self] account, live in started(account, live) }
        accounts.onAccountEnded = { [unowned self] id in ended(id) }
        accounts.onBadge = { count in Self.setBadge(count) }
        accounts.onReadPositions = { _, positions in Task { await Self.removeReadNotifications(positions) } }
        // Ruling R3. Read in didFinishLaunching: a normal launch reads `.inactive` here, so the
        // restored sessions start with their socket closed and the first `.active` scene phase
        // (BijeApp → `setActive(true)`) opens them; a launch by a silent push reads `.background` and never opens them.
        #if os(iOS)
        accounts.appIsActive = UIApplication.shared.applicationState == .active
        #else
        // The Mac: the sockets open with the app's first activation (BijeApp follows NSApplication).
        accounts.appIsActive = NSApplication.shared.isActive
        #endif
        accounts.restore()
        #if DEBUG
        UITestHooks.scheduleNotificationTap(on: navigator, accounts: accounts)
        UITestHooks.applyNavigation(to: navigator)
        #endif
    }

    /// An account's database: the main one is already open; the others in their folder (memory for UI test fixtures).
    private func openStore(_ accountId: String) -> Store? {
        if accountId == Account.mainId { return store }
        if let opened = stores[accountId] { return opened }
        #if DEBUG
        if UITestHooks.usesFixtures {
            let memory = try? Store.inMemory()
            stores[accountId] = memory
            return memory
        }
        #endif
        let url = AccountsStore.databaseURL(for: accountId, supportDirectory: Self.supportDirectory)
        guard case .success(let opened) = StoreOpening.open(at: url) else { return nil }
        stores[accountId] = opened
        return opened
    }

    /// A gone account's folder (database, outbox files), once its database is closed (multi-server rule 13). Never the
    /// main account's `bije.sqlite`.
    private func removeFiles(_ accountId: String) {
        guard accountId != Account.mainId else { return }
        stores.removeValue(forKey: accountId)?.close()
        try? FileManager.default.removeItem(at: AccountsStore.databaseFolder(for: accountId,
                                                                             supportDirectory: Self.supportDirectory))
    }

    /// The first unlock after a reboot: the accounts whose token or database could not be read at launch try again.
    func resumeInactiveAccounts() {
        if accounts.loadBlocked { accounts.retryLoading() } else { accounts.resumeInactive() }
    }

    // MARK: Sessions

    private func started(_ account: Account, _ live: LiveSession) {
        servers[account.id] = live.serverURL
        imageLoader.setServer(live.serverURL, tokens: live.tokens, accountId: account.id)
        let accountId = account.id
        #if os(macOS)
        live.onLocalAlerts = { [unowned self] alerts in postLocalAlerts(alerts, accountId: accountId) }
        #else
        // « Enregistrer les photos reçues »: the iPhone only (spec 2026-10-20-media-links-files-design.md). Never
        // asks for the Photos permission; a background task covers a save that started just before the app left
        // the screen, or during the sync of a silent push.
        // « Enregistrer aussi les vidéos (en Wi-Fi) » (#358): a video too, only while on a network not charged by use.
        let baseURL = live.serverURL
        let tokens = live.tokens
        // Started here, so the path is known by the time the first sync brings something.
        let network = UnmeteredNetwork.shared
        live.onSent = { [weak self, weak live] conversationId in
            guard let self, let live else { return }
            Task { await self.offerInShareSheet(conversationId, accountId: accountId, live) }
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
        registerForPushIfActive()
        writeShareTargets(accountId: account.id, live: live)
        // Bijoux added with 📅 follow their Bijou (#255): every account's, each with its own reconciler.
        BijouCalendar.shared.start(live, accountId: accountId)
    }

    /// Only what was this account's goes (multi-server rule 13): its media server's token and disk cache, its share
    /// file, its notifications, its calendar follow-up (its push key, token and database: the account manager and
    /// the session controller).
    private func ended(_ accountId: String) {
        imageLoader.removeServer(accountId: accountId)
        #if os(iOS)
        // Before its share file goes: it names the conversations iOS may offer.
        forgetInShareSheet(accountId: accountId)
        #endif
        Self.removeShareTargets(accountId: accountId)
        BijouCalendar.shared.stop(accountId: accountId)
        let server = servers.removeValue(forKey: accountId)
        if navigator.pendingAccountId == accountId {
            navigator.pendingAccountId = nil
            navigator.pendingConversationId = nil
            navigator.pendingBijouId = nil
            navigator.notifiedMessage = nil
        }
        if let server {
            mediaCache.removeAll(server: server)
            // Decoded images of that server would stay in memory until evicted: the memory cache is emptied, the other
            // servers' disk caches stay.
            ImagePipeline.shared.configuration.imageCache?.removeAll()
        }
        // The previews of the account must not stay in Notification Center (nor be tapped).
        let none = accounts.accounts.isEmpty
        if let server { Task { await Self.removeNotifications(ofServer: server, accountId: accountId, all: none) } }
        guard accounts.accounts.isEmpty else { return }
        // No account left: nothing of any may stay on disk (Nuke's memory and disk caches, its staged removeAll
        // flushed now, the URLCache Nuke used before it had none, and the shared URLCache).
        imageLoader.removeAll()
        navigator.pendingConversationId = nil
        navigator.pendingBijouId = nil
        navigator.section = .conversations
        ImagePipeline.shared.cache.removeAll()
        mediaCache.flush()
        DataLoader.sharedUrlCache.removeAllCachedResponses()
        URLCache.shared.removeAllCachedResponses()
        Self.setBadge(0)
    }

    /// Called by BijeApp on every scene phase change to `.active` or `.background`.
    func setActive(_ active: Bool) {
        accounts.appIsActive = active
        if active {
            registerForPushIfActive()
            // An event deleted in Calendrier meanwhile: 📅 is back to « Ajouter à mon agenda » at once.
            BijouCalendar.shared.reconcile()
        } else {
            writeAllShareTargets()
        }
    }

    /// A push arrived (multi-server rule 16): the account it is for syncs first (found by its `key_id` in clear or its
    /// `server`), the others at the same time, in parallel. Then the badge: every account's unread messages, read in
    /// each database (`AccountManager.totalUnread`).
    func syncAll(first accountId: String? = nil) async -> (synced: Bool, badge: Int) {
        let lives = accounts.lives
        let concerned = lives.first { $0.account.id == accountId }?.live
        var synced = false
        if let concerned { synced = await concerned.handleRemoteNotification().synced }
        let others = lives.filter { $0.account.id != accountId }.map { $0.live }
        await withTaskGroup(of: Bool.self) { group in
            for live in others {
                group.addTask { @MainActor in await live.handleRemoteNotification().synced }
            }
            for await result in group where result { synced = true }
        }
        return (synced, accounts.totalUnread)
    }

    /// The account a notification is for, by what it carries in clear (`account_id` written by the extension, its
    /// `key_id`, its `server`, else the account that holds its conversation).
    func account(of userInfo: [AnyHashable: Any]) -> Account? {
        RelayedPush.account(userInfo: userInfo, accounts: accounts.list) { account, conversationId in
            guard let live = accounts.live(for: account.id) else { return false }
            return ((try? live.store.reader.read { db in try Queries.conversationExists(db, id: conversationId) }) ?? false)
        }
    }

    // MARK: Share extension

    /// The share extension (`BijeShare`) reads each account's conversations from a file of the App Group: written
    /// when a session starts and each time the app leaves the screen (a few kilobytes, the list's own query); on the
    /// Mac also when the app stops being frontmost (MacAppDelegate). Nothing without the App Group.
    func writeAllShareTargets() {
        for (account, live) in accounts.lives { writeShareTargets(accountId: account.id, live: live) }
    }

    private func writeShareTargets(accountId: String, live: LiveSession) {
        guard let url = ShareTargets.url(for: accountId),
              let items = try? live.store.reader.read({ try Queries.conversationList($0, me: live.me) }) else { return }
        let targets = ShareTargets(serverURL: live.serverURL, me: live.me, items: items, accountId: accountId)
        #if os(iOS)
        // Left or deleted since, or with someone I blocked: the share sheet must not offer them any more.
        let blocked = (try? live.store.reader.read { try Queries.blockedDirectConversations($0, me: live.me) }) ?? []
        Self.forgetInShareSheet(ShareSuggestions.gone(from: ShareTargets.read(from: url), to: targets) + blocked)
        #endif
        try? targets.write(to: url)
    }

    #if os(iOS)
    /// I sent a message there: iOS may offer that conversation straight in the share sheet. A background task covers a
    /// message sent just before leaving the app.
    private func offerInShareSheet(_ conversationId: String, accountId: String, _ live: LiveSession) async {
        guard let conversation = try? await live.store.reader.read({ [me = live.me] db in
            try Queries.shareTarget(db, conversationId: conversationId, me: me)
        }) else { return }
        let end = await UIKitBackgroundActivity().begin("Conversations du partage")
        let image = await ShareSuggestions.image(for: conversation, serverURL: live.serverURL, tokens: live.tokens)
        // Logged out meanwhile: nothing of the account may come back.
        if !live.stopped {
            offeredInShareSheet[accountId, default: []].insert(conversationId)
            await ShareSuggestions.donate(conversation, image: image)
        }
        await end()
    }

    /// The account is gone: its conversations leave the share sheet, the other accounts' stay. Those of its share file,
    /// and those written to since (a conversation started after the file was written).
    private func forgetInShareSheet(accountId: String) {
        let offered = offeredInShareSheet.removeValue(forKey: accountId) ?? []
        guard !accounts.accounts.isEmpty else {
            Task { await ShareSuggestions.forgetAll() }
            return
        }
        let listed = ShareTargets.url(for: accountId).flatMap(ShareTargets.read(from:))?.conversations.map(\.id) ?? []
        Self.forgetInShareSheet(Array(offered.union(listed)))
    }

    private static func forgetInShareSheet(_ conversationIds: [String]) {
        guard !conversationIds.isEmpty else { return }
        Task {
            let end = await UIKitBackgroundActivity().begin("Conversations du partage")
            await ShareSuggestions.forget(conversationIds)
            await end()
        }
    }
    #endif

    private static func removeShareTargets(accountId: String) {
        if let url = ShareTargets.url(for: accountId) { ShareTargets.remove(at: url) }
    }

    // MARK: Notifications

    /// The device's APNs token, posted to every account's server (AppDelegate, MacAppDelegate).
    func registerPushToken(_ hexToken: String) async {
        await accounts.registerPushToken(hexToken)
    }

    /// Once per launch, and only in the foreground (never on a silent-push launch): asks for alert/badge/sound (the
    /// system prompts once), then registers with APNs. The token arrives in AppDelegate (MacAppDelegate on the Mac),
    /// which posts it to every account; an account added later gets the same token at its start.
    private func registerForPushIfActive() {
        guard accounts.appIsActive, !accounts.lives.isEmpty, !pushRequested else { return }
        pushRequested = true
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
    private func postLocalAlerts(_ alerts: [LocalAlert.Content], accountId: String) {
        guard !NSApplication.shared.isActive else { return }
        let center = UNUserNotificationCenter.current()
        let account = accounts.account(id: accountId)
        // « Notifications de ce serveur » turned off: nothing of it is shown here either.
        guard account?.notificationsEnabled != false else { return }
        let count = accounts.accounts.count
        for alert in alerts {
            let content = UNMutableNotificationContent()
            content.title = account.map { RelayedPush.title(alert.title, shortName: $0.shortName, accountCount: count) } ?? alert.title
            content.body = alert.body
            content.sound = .default
            content.threadIdentifier = alert.conversationId
            // A click opens it (NotificationRouting); `seq` removes it once read (like a push's).
            var info: [String: Any] = ["conversation_id": alert.conversationId, "seq": alert.seq, "message_id": alert.messageId,
                                       RelayedPush.accountIdKey: accountId]
            if let server = account?.serverURL.absoluteString { info["server"] = server }
            content.userInfo = info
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

    /// An account is gone: its notifications go, by the `account_id` the extension wrote or the server they name (all
    /// of them when no account is left, also those of an older server that did not name itself).
    static func removeNotifications(ofServer server: URL, accountId: String, all: Bool) async {
        let center = UNUserNotificationCenter.current()
        if all {
            center.removeAllDeliveredNotifications()
            return
        }
        let key = ServerKey.canonical(server)
        let ids = await center.deliveredNotifications().compactMap { notification -> String? in
            let info = notification.request.content.userInfo
            if let named = info[RelayedPush.accountIdKey] as? String {
                return named == accountId ? notification.request.identifier : nil
            }
            guard let named = info["server"] as? String, ServerKey.canonical(named) == key else { return nil }
            return notification.request.identifier
        }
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
    /// The account of the pending conversation or Bijou (a notification or a link names its server): the screen
    /// opens in it. Nil: the account that holds that conversation.
    var pendingAccountId: String?
    var pendingConversationId: String?
    /// A Bijou to open (a notification tap): the Bijoux list consumes it by opening only that Bijou.
    var pendingBijouId: String?
    /// The message of the tapped notification (#50): its conversation opens on it. Set before
    /// `pendingConversationId`; the conversation screen takes it.
    var notifiedMessage: NotifiedMessage?
    /// « Rejoindre » (an invitation link of a server I have no account on), opened over everything.
    var pendingJoin: PendingJoin?
    /// « Tu as déjà un compte sur … »: the alert shown once.
    var alreadyMember: String?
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

/// An invitation link to a server where I have no account yet: the « Rejoindre » sheet.
struct PendingJoin: Identifiable, Equatable {
    var link: String
    var serverURL: URL
    var id: String { link }
}
