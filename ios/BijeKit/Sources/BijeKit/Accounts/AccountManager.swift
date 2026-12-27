import Foundation
import Observation

/// What became of a session opened by « Ajouter un serveur », « Rejoindre » or the first onboarding.
public enum AccountAddOutcome: Equatable, Sendable {
    case added(accountId: String)
    /// « Tu as déjà un compte sur … »: the session was closed again, the filter goes to that account.
    case duplicate(accountId: String)
    case limitReached
}

/// Every account at once (spec `2026-12-27-multi-server-design.md`): the list (order, cached appearance, my choices),
/// one `SessionController` per account, each with its own database, token and push key, all connected at the same
/// time; the list's filter; the badge (the sum of every account's unread messages). The single-account code runs
/// once per account, untouched.
@MainActor
@Observable
public final class AccountManager {
    public private(set) var list: AccountList
    public private(set) var controllers: [String: SessionController] = [:]
    /// The session of the onboarding (no account) or of « Ajouter un serveur », not an account yet.
    public private(set) var pending: SessionController?
    /// The last session that opened from `pending`; the screens read it to say « Tu as déjà un compte ».
    public private(set) var lastAddOutcome: AccountAddOutcome?
    /// The list's filter, kept until the next change.
    public var filter: AccountFilter {
        didSet { defaults?.set(filter.storageValue, forKey: Self.filterKey) }
    }
    /// Unread messages per account, after each sync (the badge is their sum).
    public private(set) var unread: [String: Int] = [:]

    /// Forwarded to every session (ruling R3), and applied to each new one.
    public var appIsActive = true {
        didSet { for controller in allControllers { controller.appIsActive = appIsActive } }
    }

    /// The Mac: reads held while the app is not frontmost.
    public var readsHeld = false {
        didSet { for controller in allControllers { controller.readsHeld = readsHeld } }
    }

    /// The app wires each session that starts (badge, notifications, photos, calendar…).
    @ObservationIgnored public var onAccountStarted: @MainActor (Account, LiveSession) -> Void = { _, _ in }
    /// An account is gone (logout, revoked, deleted): the app forgets what it showed of it.
    @ObservationIgnored public var onAccountEnded: @MainActor (String) -> Void = { _ in }
    /// The icon's badge: the sum over the accounts.
    @ObservationIgnored public var onBadge: @MainActor (Int) -> Void = { _ in }
    /// After each sync of an account: my read positions there (#82).
    @ObservationIgnored public var onReadPositions: @MainActor (String, [String: ReadNotifications.Position]) -> Void = { _, _ in }

    public static let filterKey = "accounts.filter"

    @ObservationIgnored private let accountsStore: AccountsStore
    @ObservationIgnored private let dependencies: SessionDependencies
    @ObservationIgnored private let openStore: @MainActor (String) -> Store?
    @ObservationIgnored private let makeTokens: @MainActor (String) -> TokenStore
    @ObservationIgnored private let pushKeys: PushKeyStore?
    @ObservationIgnored private let ledgerURL: URL?
    @ObservationIgnored private let defaults: UserDefaults?
    @ObservationIgnored private let removeAccountFiles: @MainActor (String) -> Void
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var pendingId: String?
    /// The device's APNs token once known, posted to every account (and to each one added later).
    @ObservationIgnored public private(set) var pushToken: String?
    /// A Debug build's token is from Apple's sandbox.
    @ObservationIgnored public var apnsSandbox = false

    /// `openStore`: an account's database (the main one is the app's `bije.sqlite`); nil when it does not open.
    /// `removeAccountFiles`: deletes what an account left on disk once it is gone (its folder, never the main
    /// account's `bije.sqlite`, which its logout already wiped).
    public init(accountsStore: AccountsStore, dependencies: SessionDependencies,
                openStore: @escaping @MainActor (String) -> Store?,
                makeTokens: @escaping @MainActor (String) -> TokenStore,
                pushKeys: PushKeyStore? = nil, ledgerURL: URL? = nil, defaults: UserDefaults? = nil,
                removeAccountFiles: @escaping @MainActor (String) -> Void = { _ in },
                now: @escaping () -> Date = { Date() }) {
        self.accountsStore = accountsStore
        self.dependencies = dependencies
        self.openStore = openStore
        self.makeTokens = makeTokens
        self.pushKeys = pushKeys
        self.ledgerURL = ledgerURL
        self.defaults = defaults
        self.removeAccountFiles = removeAccountFiles
        self.now = now
        list = AccountList()
        filter = AccountFilter(storageValue: defaults?.string(forKey: Self.filterKey))
    }

    // MARK: Reading

    public var accounts: [Account] { list.accounts }
    public var accountIds: [String] { list.accounts.map(\.id) }
    public var hasSeveralAccounts: Bool { list.accounts.count >= 2 }
    public var badges: [String: ServerBadge] { ServerBadges.resolve(list.accounts) }
    public var effectiveFilter: AccountFilter { UnifiedList.effective(filter, accountIds: accountIds) }

    public func account(id: String) -> Account? { list.account(id: id) }

    public func live(for accountId: String) -> LiveSession? {
        guard let controller = controllers[accountId], controller.phase == .active else { return nil }
        return controller.live
    }

    /// The accounts whose session runs, in their order.
    public var lives: [(account: Account, live: LiveSession)] {
        list.accounts.compactMap { account in live(for: account.id).map { (account: account, live: $0) } }
    }

    /// The account a notification or a link is for, by its server.
    public func account(forServer server: String) -> Account? { list.account(forServer: server) }
    public func account(forServerURL server: URL) -> Account? { list.account(forServer: server) }

    private var allControllers: [SessionController] {
        Array(controllers.values) + (pending.map { [$0] } ?? [])
    }

    // MARK: Launch

    /// App launch: the account list (made from the single account the first time, `AccountMigration`), then every
    /// account's stored session, without a network round trip. An account whose session does not resume goes.
    public func restore() {
        if let stored = accountsStore.load() {
            list = stored
        } else {
            var migrated = AccountList()
            if let mainStore = openStore(Account.mainId),
               let main = AccountMigration.legacyAccount(store: mainStore,
                                                         hasToken: makeTokens(Account.mainId).token() != nil,
                                                         now: now()) {
                try? migrated.add(main)
            }
            list = migrated
            save()
        }
        for account in list.accounts {
            guard let controller = makeController(id: account.id) else { continue }
            controllers[account.id] = controller
            controller.restore()
        }
        // Accounts whose session did not resume (no token, no store) are forgotten.
        let gone = list.accounts.filter { controllers[$0.id]?.phase != .active }.map(\.id)
        for id in gone { forget(id) }
        if !gone.isEmpty { save() }
        if list.accounts.isEmpty { _ = beginAdding() }
    }

    // MARK: Adding

    /// The session for the onboarding or « Ajouter un serveur » (its own new database and token); nil with 8 accounts.
    public func beginAdding() -> SessionController? {
        if let pending { return pending }
        guard !list.isFull else { return nil }
        let id = list.newAccountId()
        guard let controller = makeController(id: id) else { return nil }
        pendingId = id
        pending = controller
        lastAddOutcome = nil
        return controller
    }

    /// « Annuler » on « Ajouter un serveur »: the unused database goes (never the main one's file).
    public func cancelAdding() {
        guard let id = pendingId, !list.accounts.isEmpty else { return }
        pending = nil
        pendingId = nil
        if id != Account.mainId { removeAccountFiles(id) }
    }

    public func clearAddOutcome() { lastAddOutcome = nil }

    private func makeController(id: String) -> SessionController? {
        guard let store = openStore(id) else {
            Log.store.fault("an account's store did not open")
            return nil
        }
        let controller = SessionController(store: store, tokens: makeTokens(id), dependencies: dependencies)
        controller.appIsActive = appIsActive
        controller.readsHeld = readsHeld
        controller.onSessionStarted = { [weak self, weak controller] live in
            guard let self, let controller else { return }
            self.started(id: id, controller: controller, live: live)
        }
        controller.onSessionEnded = { [weak self] in self?.ended(id: id) }
        return controller
    }

    private func started(id: String, controller: SessionController, live: LiveSession) {
        if list.account(id: id) == nil {
            let account = Account(id: id, serverURL: live.serverURL, userId: live.me, addedAt: now(), lastUsedAt: now())
            do {
                try list.add(account)
            } catch let error as AccountListError {
                switch error {
                case .duplicate(let existing):
                    lastAddOutcome = .duplicate(accountId: existing)
                    filter = .account(existing)
                case .limitReached:
                    lastAddOutcome = .limitReached
                }
                pending = nil
                pendingId = nil
                Task {
                    await controller.discard()
                    if id != Account.mainId { self.removeAccountFiles(id) }
                }
                return
            } catch {
                return
            }
            controllers[id] = controller
            if pendingId == id {
                pending = nil
                pendingId = nil
            }
            save()
            lastAddOutcome = .added(accountId: id)
            // A server joined: the list shows it (spec « Ajouter un serveur »), with two accounts or more.
            if list.accounts.count >= 2 { filter = .account(id) }
        }
        wire(id: id, live: live)
        if let account = list.account(id: id) { onAccountStarted(account, live) }
    }

    private func wire(id: String, live: LiveSession) {
        live.onBadge = { [weak self] count in self?.recordUnread(id: id, count: count) }
        live.onReadPositions = { [weak self] positions in
            guard let self else { return }
            var ledger = self.readLedger()
            ledger.recordLastSeqs(accountId: id, lastSeqs: positions.mapValues(\.lastSeq))
            self.writeLedger(ledger)
            self.onReadPositions(id, positions)
        }
        live.onServerUpdated = { [weak self, weak live] in
            guard let self, let live else { return }
            Task { await self.refreshServerInfo(id: id, live: live) }
        }
        Task {
            await refreshServerInfo(id: id, live: live)
            await refreshMe(id: id, live: live)
        }
        if let pushToken { Task { await register(pushToken: pushToken, accountId: id) } }
    }

    // MARK: Ending

    private func ended(id: String) {
        guard list.account(id: id) != nil else { return }
        forget(id)
        save()
        onAccountEnded(id)
        if case .account(let filtered) = filter, filtered == id { filter = .all }
        onBadge(totalUnread)
        if list.accounts.isEmpty { _ = beginAdding() }
    }

    /// Everything of an account on this device: its place in the list, its session, push key, image, badge share and
    /// (except for the main account) its folder.
    private func forget(_ id: String) {
        let account = list.account(id: id)
        list.remove(id: id)
        controllers[id] = nil
        unread[id] = nil
        if let keyId = account?.pushKeyId { pushKeys?.remove(keyId: keyId) }
        accountsStore.removeImage(for: id)
        var ledger = readLedger()
        ledger.remove(accountId: id)
        writeLedger(ledger)
        if id != Account.mainId { removeAccountFiles(id) }
    }

    // MARK: Appearance and choices

    public func refreshServerInfo(id: String, live: LiveSession) async {
        guard let info = try? await live.loadServerInfo() else { return }
        update(id: id) { $0.server = info }
    }

    public func refreshMe(id: String, live: LiveSession) async {
        guard let me = try? await live.loadMe() else { return }
        update(id: id) {
            $0.displayName = me.user.displayName
            $0.serverAdmin = me.serverAdmin
        }
    }

    /// The answer of « Mon serveur » (or of the icon routes), shown at once.
    public func applyServerInfo(_ info: ServerInfoDTO, accountId: String) {
        update(id: accountId) { $0.server = info }
    }

    /// « Sur cet appareil »: my short name (empty: the server's) and colour (nil: the server's).
    public func setCustomization(accountId: String, shortName: String?, color: String?) {
        update(id: accountId) {
            let trimmed = shortName?.trimmingCharacters(in: .whitespacesAndNewlines)
            $0.custom.shortName = (trimmed?.isEmpty ?? true) ? nil : String(trimmed!.prefix(12))
            $0.custom.color = ServerPalette.normalized(color)
        }
    }

    /// My photo for this server's badge: square, 256 px, kept in the shared container.
    public func setCustomImage(accountId: String, _ original: Data) async throws {
        let prepared = try await Task.detached(priority: .userInitiated) {
            try ImagePreparer.prepareSquare(original, side: 256)
        }.value
        try accountsStore.saveImage(prepared.jpeg, for: accountId)
        update(id: accountId) { $0.custom.hasImage = true }
    }

    public func customImageURL(accountId: String) -> URL { accountsStore.imageURL(for: accountId) }

    /// « Rétablir l'apparence du serveur ».
    public func resetAppearance(accountId: String) {
        accountsStore.removeImage(for: accountId)
        update(id: accountId) { $0.custom = AccountCustomization() }
    }

    /// Something was created with this account: it heads « Sur quel serveur ? » next time.
    public func markUsed(accountId: String) {
        update(id: accountId) { $0.lastUsedAt = self.now() }
    }

    private func update(id: String, _ change: (inout Account) -> Void) {
        var copy = list
        copy.update(id: id, change)
        guard copy != list else { return }
        list = copy
        save()
    }

    private func save() {
        do { try accountsStore.save(list) } catch {
            Log.store.fault("account list not saved: \(String(describing: error))")
        }
    }

    // MARK: Badge

    public var totalUnread: Int { unread.values.reduce(0, +) }

    private func recordUnread(id: String, count: Int) {
        guard list.account(id: id) != nil else { return }
        unread[id] = count
        var ledger = readLedger()
        ledger.recordUnread(accountId: id, unread: count)
        writeLedger(ledger)
        onBadge(totalUnread)
    }

    private func readLedger() -> BadgeLedger {
        ledgerURL.map(BadgeLedger.read(from:)) ?? BadgeLedger()
    }

    private func writeLedger(_ ledger: BadgeLedger) {
        if let ledgerURL { ledger.write(to: ledgerURL) }
    }

    // MARK: Push

    /// The device's APNs token (hex): posted to every account's server, with its push key.
    public func registerPushToken(_ hexToken: String) async {
        pushToken = hexToken
        for account in list.accounts { await register(pushToken: hexToken, accountId: account.id) }
    }

    /// The account's key pair (made once, kept in the shared Keychain), then `POST /devices/push-token` with
    /// `computes_badge`, `push_key`, `key_id` and `apns_sandbox`. Without a key (Keychain refused) the server sends
    /// directly, as to an older app.
    func register(pushToken: String, accountId: String) async {
        guard let live = live(for: accountId) else { return }
        await live.registerPushToken(pushRequest(pushToken: pushToken, accountId: accountId))
    }

    func pushRequest(pushToken: String, accountId: String) -> PushTokenRequest {
        var request = PushTokenRequest(apnsToken: pushToken, computesBadge: true, apnsSandbox: apnsSandbox)
        if let pair = pushKeyPair(accountId: accountId), let publicKey = pair.publicKeyBase64 {
            request.pushKey = publicKey
            request.keyId = pair.keyId
        }
        return request
    }

    private func pushKeyPair(accountId: String) -> PushKeyPair? {
        guard let pushKeys, let account = list.account(id: accountId) else { return nil }
        if let keyId = account.pushKeyId, let secret = pushKeys.secretKey(keyId: keyId) {
            return PushKeyPair(keyId: keyId, secretKey: secret)
        }
        let pair = PushKeyPair.generate()
        do { try pushKeys.save(pair) } catch {
            Log.push.error("push key not saved: \(String(describing: error))")
            return nil
        }
        update(id: accountId) { $0.pushKeyId = pair.keyId }
        return pair
    }
}
