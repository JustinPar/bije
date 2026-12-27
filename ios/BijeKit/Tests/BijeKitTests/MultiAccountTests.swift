import GRDB
import XCTest
@testable import BijeKit

/// Several servers at once (spec `2026-12-27-multi-server-design.md`): the pure rules of the accounts.
final class MultiAccountRulesTests: XCTestCase {
    private func account(_ id: String, _ server: String, user: String = "me", added: TimeInterval = 0,
                         info: ServerInfoDTO? = nil, custom: AccountCustomization = AccountCustomization(),
                         lastUsed: TimeInterval? = nil) -> Account {
        Account(id: id, serverURL: URL(string: server)!, userId: user, addedAt: Date(timeIntervalSince1970: added),
                lastUsedAt: lastUsed.map { Date(timeIntervalSince1970: $0) }, server: info, custom: custom)
    }

    private func item(_ id: String, at seconds: TimeInterval, unread: Int64 = 0, markedUnread: Bool = false) -> ConversationListItem {
        ConversationListItem(id: id, kind: .privateGroup, title: id, avatarMediaId: nil, unreadCount: unread, isMuted: false,
                             markedUnread: markedUnread, lastMessage: nil, lastActivity: Date(timeIntervalSince1970: seconds))
    }

    // MARK: Server colour

    /// `contract/cases/server_color.json`, the same on the web and Android.
    func testTheDerivedColourFollowsTheSharedCases() throws {
        struct Cases: Decodable {
            struct Case: Decodable {
                let address: String
                let hash: UInt32
                let index: Int
                let color: String
            }
            let palette: [String]
            let cases: [Case]
        }
        let url = Fixture.directory.deletingLastPathComponent().appendingPathComponent("cases/server_color.json")
        let cases = try JSONDecoder().decode(Cases.self, from: Data(contentsOf: url))
        XCTAssertEqual(cases.palette, ServerPalette.colors)
        XCTAssertFalse(cases.cases.isEmpty)
        for item in cases.cases {
            XCTAssertEqual(ServerPalette.fnv1a(item.address), item.hash, item.address)
            XCTAssertEqual(ServerPalette.derivedIndex(canonical: item.address), item.index, item.address)
            XCTAssertEqual(ServerPalette.derivedColor(canonical: item.address), item.color, item.address)
        }
    }

    func testTheCanonicalAddressIsLowercaseWithoutSlashNorDefaultPort() {
        XCTAssertEqual(ServerKey.canonical("https://Bije.Example.fr/"), "https://bije.example.fr")
        XCTAssertEqual(ServerKey.canonical("https://bije.example.fr:443"), "https://bije.example.fr")
        XCTAssertEqual(ServerKey.canonical("http://localhost:8080"), "http://localhost:8080")
        XCTAssertEqual(ServerKey.canonical("bije.example.fr"), "https://bije.example.fr")
        XCTAssertEqual(ServerKey.canonical("https://bije.example.fr/api/"), "https://bije.example.fr", "no path")
    }

    // MARK: Badge

    func testTheBadgeIsMyImageThenTheLogoThenTheLetter() {
        let logo = ServerInfoDTO(name: "Asso du quartier", shortName: "Asso", color: "#7c3aed",
                                 iconUrl: "https://asso.example/server/icon?v=1")
        let mine = account("a", "https://asso.example", info: logo, custom: AccountCustomization(hasImage: true))
        let official = account("b", "https://famille.example", added: 1, info: logo)
        let letter = account("c", "https://club.example", added: 2,
                             info: ServerInfoDTO(name: "Club de foot", shortName: "Club", color: "#0f9f6e"))
        let badges = ServerBadges.resolve([mine, official, letter])
        XCTAssertEqual(badges["a"]?.picture, .custom)
        XCTAssertEqual(badges["b"]?.picture, .logo(URL(string: "https://asso.example/server/icon?v=1")!))
        XCTAssertEqual(badges["c"]?.picture, .letter)
        XCTAssertEqual(badges["c"]?.letter, "C")
        XCTAssertEqual(badges["c"]?.color, "#0f9f6e")
        XCTAssertEqual(badges["c"]?.shortName, "Club")
    }

    func testTheColourIsMineThenTheServersThenTheDerivedOne() {
        let derived = account("a", "https://bije.example.fr")
        XCTAssertEqual(ServerBadges.resolve([derived])["a"]?.color, "#2450ff", "server_color.json: index 0")
        let official = account("a", "https://bije.example.fr", info: ServerInfoDTO(name: "Famille", shortName: "Famille",
                                                                                   color: "#DB2777"))
        XCTAssertEqual(ServerBadges.resolve([official])["a"]?.color, "#db2777")
        var chosen = official
        chosen.custom.color = "#ca8a04"
        XCTAssertEqual(ServerBadges.resolve([chosen])["a"]?.color, "#ca8a04")
    }

    func testTheMostRecentlyAddedTakesTheNextFreeColour() {
        let info = ServerInfoDTO(name: "Asso", shortName: "Asso", color: "#7c3aed")
        let first = account("first", "https://one.example", added: 10, info: info)
        let second = account("second", "https://two.example", added: 20, info: info)
        // Listed in another order: the age decides.
        let badges = ServerBadges.resolve([second, first])
        XCTAssertEqual(badges["first"]?.color, "#7c3aed")
        XCTAssertEqual(badges["second"]?.color, "#db2777", "the next colour after #7c3aed")
        // A colour I chose is kept, and nobody else takes it.
        var mine = second
        mine.custom.color = "#7c3aed"
        let chosen = ServerBadges.resolve([first, mine])
        XCTAssertEqual(chosen["second"]?.color, "#7c3aed")
        XCTAssertEqual(chosen["first"]?.color, "#db2777")
    }

    func testTheShortNameIsMineThenTheServersThenTheHost() {
        var item = account("a", "https://bije.example.fr")
        XCTAssertEqual(item.shortName, "bije")
        XCTAssertEqual(item.serverName, "bije.example.fr")
        item.server = ServerInfoDTO(name: "Asso du quartier", shortName: "Asso")
        XCTAssertEqual(item.shortName, "Asso")
        XCTAssertEqual(item.serverName, "Asso du quartier")
        item.custom.shortName = "Quartier"
        XCTAssertEqual(item.shortName, "Quartier")
    }

    // MARK: Account list

    func testAnAccountIsAddedOnceAndAtMostEight() throws {
        var list = AccountList()
        try list.add(account("a", "https://bije.example.fr"))
        XCTAssertThrowsError(try list.add(account("b", "https://BIJE.example.fr/"))) { error in
            XCTAssertEqual(error as? AccountListError, .duplicate(accountId: "a"))
        }
        // One account per server (rule 1): another user there too is refused.
        XCTAssertThrowsError(try list.add(account("b", "https://bije.example.fr:443", user: "other"))) { error in
            XCTAssertEqual(error as? AccountListError, .duplicate(accountId: "a"))
        }
        XCTAssertEqual(list.refusal(forServer: URL(string: "https://bije.example.fr")!), .duplicate(accountId: "a"))
        XCTAssertNil(list.refusal(forServer: URL(string: "https://autre.example")!))
        for index in 1..<AccountList.limit { try list.add(account("x\(index)", "https://s\(index).example")) }
        XCTAssertTrue(list.isFull)
        XCTAssertEqual(list.refusal(forServer: URL(string: "https://autre.example")!), .limitReached)
        XCTAssertThrowsError(try list.add(account("z", "https://z.example"))) { error in
            XCTAssertEqual(error as? AccountListError, .limitReached)
        }
    }

    func testANotificationOrALinkFindsItsAccountByServer() throws {
        var list = AccountList()
        try list.add(account("a", "https://bije.example.fr"))
        try list.add(account("b", "http://localhost:8080"))
        XCTAssertEqual(list.account(forServer: "https://bije.example.fr")?.id, "a")
        XCTAssertEqual(list.account(forServer: "https://Bije.Example.fr/")?.id, "a")
        XCTAssertEqual(list.account(forServer: URL(string: "http://localhost:8080")!)?.id, "b")
        XCTAssertNil(list.account(forServer: "http://localhost:8081"))
        XCTAssertNil(list.account(forServer: "https://autre.example"))
    }

    func testTheLastUsedAccountHeadsTheChoice() throws {
        var list = AccountList()
        try list.add(account("a", "https://a.example", lastUsed: 5))
        try list.add(account("b", "https://b.example", added: 1, lastUsed: 9))
        try list.add(account("c", "https://c.example", added: 2))
        XCTAssertEqual(list.byLastUse.map(\.id), ["b", "a", "c"])
        XCTAssertEqual(AccountList([account("a", "https://a.example"), account("b", "https://b.example")]).byLastUse.map(\.id),
                       ["a", "b"], "never used: the accounts' order")
    }

    func testTheMainIdIsReusedOnlyWhenFree() throws {
        var list = AccountList()
        XCTAssertEqual(list.newAccountId(), Account.mainId)
        try list.add(account(Account.mainId, "https://a.example"))
        XCTAssertNotEqual(list.newAccountId(), Account.mainId)
        XCTAssertEqual(Account.tokenKey(for: Account.mainId), "session-token", "the token of before stays where it was")
        XCTAssertEqual(Account.tokenKey(for: "x"), "session-token-x")
    }

    // MARK: Unified list

    func testTheListMergesEveryAccountByActivity() {
        let merged = UnifiedList.merge([
            (accountId: "a", items: [item("a1", at: 30), item("a2", at: 10)]),
            (accountId: "b", items: [item("b1", at: 20), item("b2", at: 10)]),
        ])
        XCTAssertEqual(merged.map(\.item.id), ["a1", "b1", "a2", "b2"], "equal times keep the accounts' order")
        XCTAssertEqual(merged.map(\.accountId), ["a", "b", "a", "b"])
        XCTAssertEqual(UnifiedList.filtered(merged, by: .account("b")).map(\.item.id), ["b1", "b2"])
        let twice = UnifiedList.merge([(accountId: "a", items: [item("same", at: 1)]), (accountId: "b", items: [item("same", at: 1)])])
        XCTAssertEqual(Set(twice.map(\.id)).count, 2, "one row per account even for the same conversation id")
        XCTAssertEqual(UnifiedList.filtered(merged, by: .all).count, 4)
    }

    func testEachFilterCountsItsUnreadConversations() {
        let merged = UnifiedList.merge([
            (accountId: "a", items: [item("a1", at: 3, unread: 4), item("a2", at: 2, markedUnread: true), item("a3", at: 1)]),
            (accountId: "b", items: [item("b1", at: 0)]),
        ])
        XCTAssertEqual(UnifiedList.unreadConversations(merged), ["a": 2])
    }

    func testTheFilterFallsBackToAllAndChoosesTheCreationAccount() {
        XCTAssertEqual(UnifiedList.effective(.account("b"), accountIds: ["a", "b"]), .account("b"))
        XCTAssertEqual(UnifiedList.effective(.account("gone"), accountIds: ["a", "b"]), .all)
        XCTAssertEqual(UnifiedList.effective(.account("a"), accountIds: ["a"]), .all, "one account: no filter")
        XCTAssertEqual(UnifiedList.creationAccount(filter: .all, accountIds: ["a"]), "a")
        XCTAssertNil(UnifiedList.creationAccount(filter: .all, accountIds: ["a", "b"]), "« Sur quel serveur ? »")
        XCTAssertEqual(UnifiedList.creationAccount(filter: .account("b"), accountIds: ["a", "b"]), "b")
        XCTAssertEqual(AccountFilter(storageValue: AccountFilter.account("x").storageValue), .account("x"))
        XCTAssertEqual(AccountFilter(storageValue: ""), .all)
        XCTAssertEqual(AccountFilter(storageValue: nil), .all)
    }

    func testTheSearchGroupsByServerInTheAccountsOrder() {
        let rows = [("x", "b"), ("y", "a"), ("z", "b")]
        let grouped = UnifiedList.grouped(rows, accountIds: ["a", "b", "c"]) { $0.1 }
        XCTAssertEqual(grouped.map(\.accountId), ["a", "b"])
        XCTAssertEqual(grouped.last?.rows.map(\.0), ["x", "z"])
    }

    // MARK: Badge of the icon

    func testTheBadgeIsTheSumAndANotificationCountsOnce() throws {
        var ledger = BadgeLedger()
        ledger.record(accountId: "a", unread: 3, lastSeqs: ["c1": 10])
        ledger.recordUnread(accountId: "b", unread: 2)
        XCTAssertEqual(ledger.total, 5)
        XCTAssertFalse(ledger.countMessage(accountId: "a", conversationId: "c1", seq: 10), "already counted by the sync")
        XCTAssertTrue(ledger.countMessage(accountId: "a", conversationId: "c1", seq: 11))
        XCTAssertFalse(ledger.countMessage(accountId: "a", conversationId: "c1", seq: 11), "the same notification twice")
        XCTAssertTrue(ledger.countMessage(accountId: "b", conversationId: "new", seq: 1))
        XCTAssertEqual(ledger.total, 7)
        ledger.remove(accountId: "b")
        XCTAssertEqual(ledger.total, 4)

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("badge-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(BadgeLedger.read(from: url), BadgeLedger(), "no file: nothing counted")
        ledger.write(to: url)
        XCTAssertEqual(BadgeLedger.read(from: url), ledger)
    }

    // MARK: Account file and migration

    func testTheAccountListSurvivesTheFile() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("accounts-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AccountsStore(directory: directory)
        XCTAssertNil(store.load(), "no file: the first launch of this version")
        var list = AccountList()
        try list.add(account("a", "https://a.example", info: ServerInfoDTO(name: "A", shortName: "A", color: "#0891b2",
                                                                         iconUrl: "https://a.example/server/icon?v=2",
                                                                         updatedAt: "2026-12-27T10:15:00Z"),
                             custom: AccountCustomization(shortName: "Moi", color: "#475569", hasImage: false)))
        try store.save(list)
        XCTAssertEqual(store.load(), list)
        XCTAssertEqual(AccountsStore.databaseURL(for: Account.mainId, supportDirectory: directory).lastPathComponent, "bije.sqlite")
        XCTAssertEqual(AccountsStore.databaseURL(for: Account.mainId, supportDirectory: directory).deletingLastPathComponent().path,
                       directory.path, "the main account's database stays where it was")
        XCTAssertTrue(AccountsStore.databaseURL(for: "x", supportDirectory: directory).path.contains("/Accounts/x/"))
    }

    func testTheSingleAccountBecomesTheFirstWithoutDownloadingAgain() throws {
        let store = try Store.inMemory()
        XCTAssertNil(AccountMigration.legacyAccount(store: store, hasToken: true), "never signed in")
        try store.setMeta(.serverURL, "https://bije.example.fr")
        try store.setMeta(.meUserId, Make.me)
        try store.save(users: [Make.user(Make.me, "Léa")])
        XCTAssertNil(AccountMigration.legacyAccount(store: store, hasToken: false), "no token: no session to keep")
        let migrated = try XCTUnwrap(AccountMigration.legacyAccount(store: store, hasToken: true))
        XCTAssertEqual(migrated.id, Account.mainId)
        XCTAssertEqual(migrated.serverURL.absoluteString, "https://bije.example.fr")
        XCTAssertEqual(migrated.userId, Make.me)
        XCTAssertEqual(migrated.displayName, "Léa")
    }

    // MARK: Requests

    func testTheServerInfoChangeSendsOnlyWhatChanges() throws {
        func json(_ change: ServerInfoChange) throws -> String {
            String(decoding: try BijeJSON.encoder().encode(change), as: UTF8.self)
        }
        XCTAssertEqual(try json(ServerInfoChange(name: "Asso", shortName: "Asso", color: .set("#7c3aed"))),
                       ##"{"color":"#7c3aed","name":"Asso","short_name":"Asso"}"##)
        XCTAssertEqual(try json(ServerInfoChange(color: .remove)), #"{"color":null}"#)
        XCTAssertEqual(try json(ServerInfoChange(name: "Asso")), #"{"name":"Asso"}"#)
        let token = String(decoding: try BijeJSON.encoder().encode(PushTokenRequest(apnsToken: "ab")), as: UTF8.self)
        XCTAssertEqual(token, #"{"apns_token":"ab"}"#, "an older server's body when nothing else is known")
    }
}

/// The relay's sealed boxes (#13): `contract/cases/push_seal.json`, read by the server, BijeKit and Android.
final class SealedBoxTests: XCTestCase {
    private struct Cases: Decodable {
        struct Key: Decodable {
            let name: String
            let secret_key: String
            let public_key: String
        }
        struct Box: Decodable {
            let producer: String
            let key: String
            let plaintext: String
            let sealed: String
        }
        struct Refused: Decodable {
            let why: String
            let key: String
            let sealed: String
        }
        let keys: [Key]
        let boxes: [Box]
        let must_not_open: [Refused]
    }

    private func cases() throws -> Cases {
        let url = Fixture.directory.deletingLastPathComponent().appendingPathComponent("cases/push_seal.json")
        return try JSONDecoder().decode(Cases.self, from: Data(contentsOf: url))
    }

    private func secret(_ name: String, in cases: Cases) throws -> Data {
        let key = try XCTUnwrap(cases.keys.first { $0.name == name }, name)
        return try XCTUnwrap(Data(base64Encoded: key.secret_key), name)
    }

    func testEveryBoxOpens() throws {
        let cases = try cases()
        XCTAssertFalse(cases.boxes.isEmpty)
        for box in cases.boxes {
            let sealed = try XCTUnwrap(Data(base64Encoded: box.sealed), box.producer)
            let opened = SealedBox.open(sealed, secretKey: try secret(box.key, in: cases))
            let clear = try XCTUnwrap(opened, "\(box.producer) for \(box.key)")
            XCTAssertEqual(String(decoding: clear, as: UTF8.self), box.plaintext, box.producer)
        }
    }

    func testTheBoxesThatMustNotOpenDoNot() throws {
        let cases = try cases()
        XCTAssertFalse(cases.must_not_open.isEmpty)
        for refused in cases.must_not_open {
            let sealed = try XCTUnwrap(Data(base64Encoded: refused.sealed), refused.why)
            XCTAssertNil(SealedBox.open(sealed, secretKey: try secret(refused.key, in: cases)), refused.why)
        }
        XCTAssertNil(SealedBox.open(Data(), secretKey: try secret("alice-iphone", in: cases)))
        XCTAssertNil(SealedBox.open(Data(repeating: 1, count: 80), secretKey: Data(repeating: 1, count: 31)), "not a key")
    }

    func testTheKeyPairGivesThePublicKeyTheServerSealsFor() throws {
        let cases = try cases()
        for key in cases.keys {
            let pair = PushKeyPair(keyId: "k", secretKey: try XCTUnwrap(Data(base64Encoded: key.secret_key)))
            XCTAssertEqual(pair.publicKeyBase64, key.public_key, key.name)
        }
        let generated = PushKeyPair.generate()
        XCTAssertEqual(generated.secretKey.count, 32)
        XCTAssertTrue(PushKeyPair.isValidKeyId(generated.keyId), generated.keyId)
        XCTAssertFalse(PushKeyPair.isValidKeyId(""))
        XCTAssertFalse(PushKeyPair.isValidKeyId(String(repeating: "a", count: 33)))
        XCTAssertFalse(PushKeyPair.isValidKeyId("a/b"))
    }

    func testTheExtensionFindsTheAccountAndItsTexts() throws {
        let cases = try cases()
        let box = try XCTUnwrap(cases.boxes.first { $0.key == "alice-iphone" && $0.plaintext.contains("\"message\"") })
        let keys = InMemoryPushKeyStore()
        try keys.save(PushKeyPair(keyId: "alice", secretKey: try secret("alice-iphone", in: cases)))
        var list = AccountList()
        try list.add(Account(id: "a", serverURL: URL(string: "https://autre.example")!, userId: "me", pushKeyId: "other"))
        try list.add(Account(id: "b", serverURL: URL(string: "https://bije.example.org")!, userId: "me", pushKeyId: "alice"))

        let outcome = RelayedPush.open(keyId: "alice", sealed: box.sealed, accounts: list, secretKey: keys.secretKey(keyId:))
        guard case .opened(let opened) = outcome else { return XCTFail("not opened: \(outcome)") }
        XCTAssertEqual(opened.account.id, "b")
        XCTAssertEqual(opened.payload.kind, "message")
        XCTAssertEqual(opened.payload.title, "Léa dans Famille")
        XCTAssertEqual(opened.payload.seq, 42)
        XCTAssertEqual(opened.payload.conversationId, "0b4c9f0e-6a4e-4d1e-9c55-2f5d1f7d8a01")
        let info = opened.payload.userInfo
        XCTAssertEqual(info["conversation_id"] as? String, "0b4c9f0e-6a4e-4d1e-9c55-2f5d1f7d8a01")
        XCTAssertEqual(info["server"] as? String, "https://bije.example.org")
        XCTAssertEqual((info["seq"] as? NSNumber)?.int64Value, 42)
        XCTAssertEqual(PushTarget(userInfo: info), .conversation("0b4c9f0e-6a4e-4d1e-9c55-2f5d1f7d8a01",
                                                                  messageId: "5f2b8c1d-3e4a-4b6c-8d9e-0f1a2b3c4d5e"))

        let b = try XCTUnwrap(list.account(id: "b"))
        XCTAssertEqual(RelayedPush.open(keyId: "unknown", sealed: box.sealed, accounts: list, secretKey: keys.secretKey(keyId:)),
                       .unknownKey)
        XCTAssertEqual(RelayedPush.open(keyId: "alice", sealed: "pas du base64", accounts: list, secretKey: keys.secretKey(keyId:)),
                       .unopened(b))
        XCTAssertEqual(RelayedPush.open(keyId: nil, sealed: box.sealed, accounts: list, secretKey: keys.secretKey(keyId:)),
                       .unknownKey)

        XCTAssertEqual(RelayedPush.title("Léa", shortName: "Asso", accountCount: 2), "Asso · Léa")
        XCTAssertEqual(RelayedPush.title("Léa", shortName: "Asso", accountCount: 1), "Léa")
    }

    func testABijouNoticeOpensTheBijou() throws {
        let cases = try cases()
        let box = try XCTUnwrap(cases.boxes.first { $0.plaintext.contains("\"bijou\"") })
        let clear = try XCTUnwrap(SealedBox.open(try XCTUnwrap(Data(base64Encoded: box.sealed)),
                                                 secretKey: try secret(box.key, in: cases)))
        let payload = try XCTUnwrap(RelayedPushPayload.decode(clear))
        XCTAssertEqual(PushTarget(userInfo: payload.userInfo), .bijou("c3d4e5f6-a7b8-4c9d-8e0f-1a2b3c4d5e6f"))
    }
}

/// The account manager with fake servers: migration, several sessions at once, adding, a duplicate, logging out of one.
@MainActor
final class AccountManagerTests: XCTestCase {
    private var deps: SessionDependencyRecorder!
    private var stores: [String: Store] = [:]
    private var tokens: [String: InMemoryTokenStore] = [:]
    private var removed: [String] = []
    private var directory: URL!
    /// Accounts whose database does not open.
    private var failingStores: Set<String> = []

    override func setUp() async throws {
        deps = SessionDependencyRecorder()
        stores = [:]
        tokens = [:]
        removed = []
        failingStores = []
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("manager-\(UUID().uuidString)")
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeManager(pushKeys: PushKeyStore? = InMemoryPushKeyStore()) -> AccountManager {
        AccountManager(
            accountsStore: AccountsStore(directory: directory), dependencies: deps.dependencies,
            openStore: { [unowned self] id in
                if self.failingStores.contains(id) { return nil }
                if let store = self.stores[id] { return store }
                let store = try? Store.inMemory()
                self.stores[id] = store
                return store
            },
            makeTokens: { [unowned self] id in
                if let tokens = self.tokens[id] { return tokens }
                let tokens = InMemoryTokenStore()
                self.tokens[id] = tokens
                return tokens
            },
            pushKeys: pushKeys, ledgerURL: directory.appendingPathComponent(BadgeLedger.fileName),
            removeAccountFiles: { [unowned self] id in self.removed.append(id) })
    }

    private func signedInMainStore() throws {
        let store = try Store.inMemory()
        try store.setMeta(.serverURL, "https://bije.example.fr")
        try store.setMeta(.meUserId, Make.me)
        stores[Account.mainId] = store
        tokens[Account.mainId] = InMemoryTokenStore("old-token")
    }

    func testTheSingleAccountIsMigratedAndResumes() throws {
        try signedInMainStore()
        let manager = makeManager()
        manager.restore()
        XCTAssertEqual(manager.accounts.map(\.id), [Account.mainId])
        XCTAssertEqual(manager.accounts.first?.serverURL.absoluteString, "https://bije.example.fr")
        XCTAssertNotNil(manager.live(for: Account.mainId), "resumed without signing in again")
        XCTAssertNil(manager.pending)
        XCTAssertEqual(AccountsStore(directory: directory).load()?.accounts.map(\.id), [Account.mainId], "written once")
    }

    func testAFreshInstallOffersTheOnboarding() {
        let manager = makeManager()
        manager.restore()
        XCTAssertTrue(manager.accounts.isEmpty)
        XCTAssertNotNil(manager.pending, "the onboarding's session, on the main account's database")
    }

    func testASecondServerIsAddedAndBothRun() async throws {
        try signedInMainStore()
        let manager = makeManager()
        manager.restore()
        let adding = try XCTUnwrap(manager.beginAdding())
        deps.api.sessionResult = .success(SessionResponse(token: "second", user: Make.user("other-me", "Léa"), deviceId: "d2"))
        try await adding.login(serverURL: URL(string: "https://asso.example")!, displayName: "Léa", password: "12345678",
                               deviceName: nil)
        XCTAssertEqual(manager.accounts.count, 2)
        let second = try XCTUnwrap(manager.accounts.last)
        XCTAssertNotEqual(second.id, Account.mainId)
        XCTAssertEqual(second.serverURL.absoluteString, "https://asso.example")
        XCTAssertEqual(manager.lastAddOutcome, .added(accountId: second.id))
        XCTAssertEqual(manager.filter, .account(second.id), "the list shows the server just joined")
        XCTAssertEqual(manager.lives.count, 2)
        XCTAssertNil(manager.pending)
    }

    /// Multi-server rule 1: one account per server, refused before any request (another user there too).
    func testASecondAccountOnTheSameServerIsRefusedBeforeAnyRequest() async throws {
        try signedInMainStore()
        let manager = makeManager()
        manager.restore()
        let adding = try XCTUnwrap(manager.beginAdding())
        deps.api.sessionResult = .success(SessionResponse(token: "again", user: Make.user("someone-else", "Léo"), deviceId: "d3"))
        var thrown: Error?
        do {
            try await adding.login(serverURL: URL(string: "https://BIJE.example.fr:443/")!, displayName: "Léo",
                                   password: "12345678", deviceName: nil)
        } catch {
            thrown = error
        }
        XCTAssertEqual(thrown as? OnboardingError, .alreadyHaveAccount(serverName: "bije.example.fr"))
        XCTAssertEqual(UserFacingError.message(for: try XCTUnwrap(thrown)), "Tu as déjà un compte sur bije.example.fr")
        XCTAssertFalse(deps.api.calls.contains("login"), "no request sent")
        XCTAssertEqual(manager.accounts.count, 1)
        XCTAssertEqual(manager.filter, .account(Account.mainId), "the list shows that server")
        XCTAssertEqual(adding.phase, .onboarding)
        XCTAssertEqual(manager.refusal(forServer: URL(string: "https://bije.example.fr")!), .duplicate(accountId: Account.mainId))
    }

    func testLoggingOutOfOneAccountKeepsTheOther() async throws {
        try signedInMainStore()
        let manager = makeManager()
        manager.restore()
        let adding = try XCTUnwrap(manager.beginAdding())
        deps.api.sessionResult = .success(SessionResponse(token: "second", user: Make.user("other-me", "Léa"), deviceId: "d2"))
        try await adding.login(serverURL: URL(string: "https://asso.example")!, displayName: "Léa", password: "12345678",
                               deviceName: nil)
        let second = try XCTUnwrap(manager.accounts.last?.id)
        var ended: [String] = []
        manager.onAccountEnded = { ended.append($0) }
        manager.controllers[second]?.endSession()
        XCTAssertEqual(ended, [second])
        XCTAssertEqual(manager.accounts.map(\.id), [Account.mainId])
        XCTAssertEqual(manager.filter, .all)
        XCTAssertEqual(removed, [second], "its folder goes")
        XCTAssertNil(tokens[second]?.token())
        manager.controllers[Account.mainId]?.endSession()
        XCTAssertTrue(manager.accounts.isEmpty)
        XCTAssertNotNil(manager.pending, "no account left: the onboarding")
        XCTAssertFalse(removed.contains(Account.mainId), "the main database is wiped, never deleted")
    }

    func testThePushTokenCarriesTheAccountsKeyAndComputesTheBadge() throws {
        try signedInMainStore()
        let manager = makeManager()
        manager.restore()
        manager.apnsSandbox = true
        let request = manager.pushRequest(pushToken: "abcd", accountId: Account.mainId)
        XCTAssertEqual(request.apnsToken, "abcd")
        XCTAssertEqual(request.computesBadge, true)
        XCTAssertEqual(request.apnsSandbox, true)
        let keyId = try XCTUnwrap(request.keyId)
        XCTAssertEqual(manager.account(id: Account.mainId)?.pushKeyId, keyId, "kept with the account")
        XCTAssertEqual(request.pushKey.flatMap { Data(base64Encoded: $0) }?.count, 32)
        XCTAssertEqual(manager.pushRequest(pushToken: "abcd", accountId: Account.mainId).keyId, keyId, "made once")
    }

    func testWithoutAPushKeyTheServerKeepsTheBadge() throws {
        try signedInMainStore()
        let manager = makeManager(pushKeys: nil)
        manager.restore()
        let request = manager.pushRequest(pushToken: "abcd", accountId: Account.mainId)
        XCTAssertNil(request.pushKey)
        XCTAssertNil(request.computesBadge, "computes_badge only with a push_key (rule 5)")
    }

    // MARK: Rule 2: never forget an account on a passing error

    /// The main account and a second one, both signed in, as an earlier launch left them.
    private func twoAccountsStored(secondTokenUnreadable: Bool = false) throws {
        try signedInMainStore()
        let store = try Store.inMemory()
        try store.setMeta(.serverURL, "https://asso.example")
        try store.setMeta(.meUserId, "other-me")
        stores["second"] = store
        let secondTokens = InMemoryTokenStore("second-token")
        secondTokens.unreadable = secondTokenUnreadable
        tokens["second"] = secondTokens
        var list = AccountList()
        try list.add(Account(id: Account.mainId, serverURL: URL(string: "https://bije.example.fr")!, userId: Make.me))
        try list.add(Account(id: "second", serverURL: URL(string: "https://asso.example")!, userId: "other-me"))
        try AccountsStore(directory: directory).save(list)
    }

    func testAnUnreadableTokenAtLaunchForgetsNoAccount() throws {
        try twoAccountsStored(secondTokenUnreadable: true)
        let manager = makeManager()
        manager.restore()
        XCTAssertEqual(manager.accounts.map(\.id), [Account.mainId, "second"], "kept, inactive")
        XCTAssertNotNil(manager.live(for: Account.mainId))
        XCTAssertNil(manager.live(for: "second"))
        XCTAssertTrue(removed.isEmpty, "nothing deleted")
        XCTAssertEqual(AccountsStore(directory: directory).load()?.accounts.map(\.id), [Account.mainId, "second"])
        tokens["second"]?.unreadable = false
        manager.resumeInactive()
        XCTAssertNotNil(manager.live(for: "second"), "readable again (the first unlock): it resumes")
    }

    func testADatabaseThatDoesNotOpenKeepsItsAccount() throws {
        try twoAccountsStored()
        failingStores = ["second"]
        let manager = makeManager()
        manager.restore()
        XCTAssertEqual(manager.accounts.map(\.id), [Account.mainId, "second"])
        XCTAssertNil(manager.live(for: "second"))
        XCTAssertTrue(removed.isEmpty)
        failingStores = []
        manager.resumeInactive()
        XCTAssertNotNil(manager.live(for: "second"))
    }

    func testAnAbsentTokenForgetsTheAccountButTheRestoreDeletesNoFile() throws {
        try twoAccountsStored()
        tokens["second"]?.clear()
        let manager = makeManager()
        manager.restore()
        XCTAssertEqual(manager.accounts.map(\.id), [Account.mainId])
        XCTAssertTrue(removed.isEmpty, "the restore deletes no file")
        XCTAssertEqual(AccountsStore(directory: directory).load()?.accounts.map(\.id), [Account.mainId])
    }

    func testACorruptAccountListIsNeverWrittenOver() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = AccountsStore(directory: directory).fileURL
        let garbage = Data("{ pas du json".utf8)
        try garbage.write(to: file)
        try signedInMainStore()
        let manager = makeManager()
        manager.restore()
        XCTAssertTrue(manager.loadBlocked)
        XCTAssertTrue(manager.accounts.isEmpty)
        XCTAssertNil(manager.pending, "no onboarding over the main account's database")
        XCTAssertNil(manager.beginAdding())
        XCTAssertEqual(try Data(contentsOf: file), garbage, "never written over")
        manager.retryLoading()
        XCTAssertTrue(manager.loadBlocked, "still unreadable")
        XCTAssertEqual(try Data(contentsOf: file), garbage)
    }

    func testTheMigrationIsTriedAgainWhenTheTokenCannotBeRead() throws {
        try signedInMainStore()
        tokens[Account.mainId]?.unreadable = true
        let manager = makeManager()
        manager.restore()
        XCTAssertTrue(manager.loadBlocked)
        XCTAssertEqual(AccountsStore(directory: directory).read(), .missing, "not marked done")
        XCTAssertNil(manager.pending)
        tokens[Account.mainId]?.unreadable = false
        manager.retryLoading()
        XCTAssertFalse(manager.loadBlocked)
        XCTAssertEqual(manager.accounts.map(\.id), [Account.mainId])
        XCTAssertNotNil(manager.live(for: Account.mainId))
        XCTAssertEqual(AccountsStore(directory: directory).load()?.accounts.map(\.id), [Account.mainId], "marked once done")
    }

    // MARK: Rule 10: « Notifications de ce serveur »

    func testTurningOffAServersNotificationsDeletesItsPushToken() async throws {
        try signedInMainStore()
        let manager = makeManager()
        manager.restore()
        await manager.registerPushToken("abcd")
        XCTAssertEqual(deps.api.pushTokenRequests.count, 1)
        try await manager.setNotifications(accountId: Account.mainId, enabled: false)
        XCTAssertTrue(deps.api.calls.contains("deletePushToken"))
        XCTAssertEqual(manager.account(id: Account.mainId)?.notificationsEnabled, false)
        XCTAssertEqual(AccountsStore(directory: directory).load()?.account(id: Account.mainId)?.pushDisabled, true)
        await manager.registerPushToken("abcd")
        XCTAssertEqual(deps.api.pushTokenRequests.count, 1, "nothing registered while off")
        try await manager.setNotifications(accountId: Account.mainId, enabled: true)
        XCTAssertEqual(deps.api.pushTokenRequests.count, 2, "registered again")
        XCTAssertEqual(manager.account(id: Account.mainId)?.notificationsEnabled, true)
    }

    // MARK: Rule 16: the badge from every database

    func testTheBadgeIsReadInEveryAccountsDatabase() throws {
        try signedInMainStore()
        let manager = makeManager()
        manager.restore()
        XCTAssertEqual(manager.totalUnread, 0)
        let live = try XCTUnwrap(manager.live(for: Account.mainId))
        let snapshot = Make.snapshot(messages: [Make.message("m1", in: "g", seq: 1), Make.message("m2", in: "g", seq: 2)],
                                     myLastRead: 1)
        try live.store.applySnapshot(snapshot, cursor: 5)
        XCTAssertEqual(manager.totalUnread, 1, "read in the account's database, not the last recorded count")
    }
}
