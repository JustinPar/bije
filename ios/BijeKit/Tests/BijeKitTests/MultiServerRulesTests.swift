import CryptoKit
import XCTest
@testable import BijeKit

/// The multi-server rules after review: shared cases (`server_color.json` with `canonical`, `server_badges.json`),
/// the routing of a notification to its account (rules 3 and 4), and independent vectors for the sealed box's
/// primitives (RFC 8439, RFC 7693, libsodium).
final class MultiServerRulesTests: XCTestCase {
    private static var cases: URL { Fixture.directory.deletingLastPathComponent().appendingPathComponent("cases") }

    private func bytes(_ hex: String) -> [UInt8] {
        var out: [UInt8] = []
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            out.append(UInt8(hex[index..<next], radix: 16)!)
            index = next
        }
        return out
    }

    private func hex(_ bytes: [UInt8]) -> String { bytes.map { String(format: "%02x", $0) }.joined() }

    // MARK: Shared cases

    /// `contract/cases/server_color.json`, `canonical` and `names` (rules 6 and 9).
    func testTheCanonicalAddressAndItsColourFollowTheSharedCases() throws {
        struct Cases: Decodable {
            struct Canonical: Decodable {
                let input: String
                let canonical: String
                let color: String
            }
            let palette: [String]
            let names: [String]
            let canonical: [Canonical]
        }
        let cases = try JSONDecoder().decode(Cases.self, from: Data(contentsOf: Self.cases.appendingPathComponent("server_color.json")))
        XCTAssertEqual(cases.palette, ServerPalette.colors)
        XCTAssertEqual(cases.names, ServerPalette.names)
        XCTAssertFalse(cases.canonical.isEmpty)
        for item in cases.canonical {
            let canonical = ServerKey.canonical(item.input)
            XCTAssertEqual(canonical, item.canonical, item.input)
            XCTAssertEqual(ServerPalette.derivedColor(canonical: canonical), item.color, item.input)
        }
        XCTAssertEqual(ServerPalette.name(of: "#7C3AED"), "Violet")
        XCTAssertNil(ServerPalette.name(of: "#123456"))
        XCTAssertEqual(ServerPalette.noneName, "Aucune")
    }

    /// `contract/cases/server_badges.json` (rule 8).
    func testTheBadgeColoursFollowTheSharedScenarios() throws {
        struct Cases: Decodable {
            struct Scenario: Decodable {
                struct Item: Decodable {
                    let id: String
                    let server_color: String?
                    let derived: String?
                    let address: String?
                    let mine: String?
                }
                let name: String
                let accounts: [Item]
                let expected: [String: String]
            }
            let palette: [String]
            let scenarios: [Scenario]
        }
        let cases = try JSONDecoder().decode(Cases.self, from: Data(contentsOf: Self.cases.appendingPathComponent("server_badges.json")))
        XCTAssertEqual(cases.palette, ServerPalette.colors)
        XCTAssertFalse(cases.scenarios.isEmpty)
        for scenario in cases.scenarios {
            let accounts = scenario.accounts.enumerated().map { index, item -> Account in
                let address = item.address ?? "https://srv-\(item.id).example"
                if let derived = item.derived {
                    XCTAssertEqual(ServerPalette.derivedColor(canonical: ServerKey.canonical(address)), derived, scenario.name)
                }
                return Account(id: item.id, serverURL: URL(string: address)!, userId: "me",
                               addedAt: Date(timeIntervalSince1970: TimeInterval(index)),
                               server: item.server_color.map { ServerInfoDTO(name: item.id, shortName: item.id, color: $0) },
                               custom: AccountCustomization(color: item.mine))
            }
            let colors = ServerBadges.resolve(accounts).mapValues(\.color)
            XCTAssertEqual(colors, scenario.expected, scenario.name)
        }
    }

    // MARK: Routing (rules 3 and 4)

    private func accountList() throws -> AccountList {
        var list = AccountList()
        try list.add(Account(id: "a", serverURL: URL(string: "https://bije.example.org")!, userId: "me", pushKeyId: "alice"))
        try list.add(Account(id: "b", serverURL: URL(string: "https://asso.example")!, userId: "me", pushKeyId: "other"))
        return list
    }

    private func pushCases() throws -> (box: String, secret: Data) {
        struct Cases: Decodable {
            struct Key: Decodable {
                let name: String
                let secret_key: String
            }
            struct Box: Decodable {
                let key: String
                let plaintext: String
                let sealed: String
            }
            let keys: [Key]
            let boxes: [Box]
        }
        let cases = try JSONDecoder().decode(Cases.self, from: Data(contentsOf: Self.cases.appendingPathComponent("push_seal.json")))
        let box = try XCTUnwrap(cases.boxes.first { $0.key == "alice-iphone" && $0.plaintext.contains("\"message\"") })
        let key = try XCTUnwrap(cases.keys.first { $0.name == "alice-iphone" })
        return (box.sealed, try XCTUnwrap(Data(base64Encoded: key.secret_key)))
    }

    func testASealedNotificationBelongsToTheAccountOfItsKeyOnly() throws {
        let (sealed, secret) = try pushCases()
        let list = try accountList()
        let keys = ["alice": secret]
        // Opened, and its `server` is the key's account's.
        guard case .opened(let opened) = RelayedPush.open(keyId: "alice", sealed: sealed, accounts: list,
                                                         secretKey: { keys[$0] }) else { return XCTFail("not opened") }
        XCTAssertEqual(opened.account.id, "a")
        // An unknown key: nothing shown, even if the payload names a server of mine.
        XCTAssertEqual(RelayedPush.open(keyId: "nobody", sealed: sealed, accounts: list, secretKey: { keys[$0] }), .unknownKey)
        // The key of another account than the server the box names: nothing shown.
        var swapped = AccountList()
        try swapped.add(Account(id: "a", serverURL: URL(string: "https://bije.example.org")!, userId: "me", pushKeyId: "x"))
        try swapped.add(Account(id: "b", serverURL: URL(string: "https://asso.example")!, userId: "me", pushKeyId: "alice"))
        XCTAssertEqual(RelayedPush.open(keyId: "alice", sealed: sealed, accounts: swapped, secretKey: { keys[$0] }), .wrongServer)
        // My key, but no secret here: « Nouveau message sur Bije » for that account.
        let a = try XCTUnwrap(list.account(id: "a"))
        XCTAssertEqual(RelayedPush.open(keyId: "alice", sealed: sealed, accounts: list, secretKey: { _ in nil }), .unopened(a))
    }

    func testADirectNotificationFindsItsAccountByServerThenConversation() throws {
        let list = try accountList()
        let holds: (Account, String) -> Bool = { account, conversation in account.id == "b" && conversation == "c-b" }
        XCTAssertEqual(RelayedPush.directAccount(server: "https://Asso.example/", conversationId: nil, accounts: list,
                                                 holds: holds)?.id, "b")
        XCTAssertEqual(RelayedPush.directAccount(server: nil, conversationId: "c-b", accounts: list, holds: holds)?.id, "b")
        XCTAssertNil(RelayedPush.directAccount(server: nil, conversationId: "unknown", accounts: list, holds: holds),
                     "two accounts, none holds it: no account (the tap still opens the app)")
        XCTAssertEqual(RelayedPush.directAccount(server: "https://left.example", conversationId: "c-b", accounts: list,
                                                 holds: holds)?.id, "b", "a server of none of mine: by the conversation")

        var single = AccountList()
        try single.add(Account(id: "only", serverURL: URL(string: "https://bije.example.org")!, userId: "me"))
        XCTAssertEqual(RelayedPush.directAccount(server: nil, conversationId: nil, accounts: single, holds: { _, _ in false })?.id,
                       "only", "an older server's notification with one account")
        XCTAssertNil(RelayedPush.directAccount(server: "https://left.example", conversationId: nil, accounts: single,
                                               holds: { _, _ in false }), "never the only account for a server I left")
    }

    func testATapOpensTheAccountTheExtensionWrote() throws {
        let list = try accountList()
        let none: (Account, String) -> Bool = { _, _ in false }
        XCTAssertEqual(RelayedPush.account(userInfo: [RelayedPush.accountIdKey: "b", "server": "https://bije.example.org"],
                                           accounts: list, holds: none)?.id, "b", "account_id first")
        XCTAssertNil(RelayedPush.account(userInfo: [RelayedPush.accountIdKey: "gone"], accounts: list, holds: none))
        XCTAssertEqual(RelayedPush.account(userInfo: ["key_id": "other"], accounts: list, holds: none)?.id, "b")
        XCTAssertEqual(RelayedPush.account(userInfo: ["server": "https://bije.example.org"], accounts: list, holds: none)?.id, "a")
    }

    // MARK: Crypto, independent vectors

    /// RFC 8439 §2.5.2.
    func testPoly1305MatchesTheRFC() {
        let key = bytes("85d6be7857556d337f4452fe42d506a80103808afb0db2fd4abff6af4149f51b")
        XCTAssertEqual(hex(Poly1305.mac(Array("Cryptographic Forum Research Group".utf8), key: key)),
                       "a8061dc1305136c6c22b8baf0c0127a9")
    }

    /// RFC 8439 appendix A.3, vectors 5, 6, 8 and 9: the final reduction when h ≥ p, and the pad's carry.
    func testPoly1305ReducesWhenTheResultIsAtLeastP() {
        let r1 = [UInt8(1)] + [UInt8](repeating: 0, count: 15)
        let r2 = [UInt8(2)] + [UInt8](repeating: 0, count: 15)
        let zero = [UInt8](repeating: 0, count: 16)
        let ones = [UInt8](repeating: 0xff, count: 16)
        XCTAssertEqual(hex(Poly1305.mac(ones, key: r2 + zero)), "03000000000000000000000000000000")
        XCTAssertEqual(hex(Poly1305.mac(r2, key: r2 + ones)), "03000000000000000000000000000000")
        let exactlyP = ones + [0xfb] + [UInt8](repeating: 0xfe, count: 15) + [UInt8](repeating: 0x01, count: 16)
        XCTAssertEqual(hex(Poly1305.mac(exactlyP, key: r1 + zero)), "00000000000000000000000000000000")
        XCTAssertEqual(hex(Poly1305.mac([0xfd] + [UInt8](repeating: 0xff, count: 15), key: r2 + zero)),
                       "faffffffffffffffffffffffffffffff")
    }

    /// RFC 7693 appendix A (« abc »), the empty input, and an input over one block (Python's `hashlib.blake2b`).
    func testBlake2bMatchesTheRFC() {
        XCTAssertEqual(hex(Blake2b.hash(Array("abc".utf8), outputLength: 64)),
                       "ba80a53f981c4d0d6a2797b69f12f6e94c212f14685ac4b74b12bb6fdbffa2d1"
                       + "7d87c5392aab792dc252d5de4533cc9518d38aa8dbf1925ab92386edd4009923")
        XCTAssertEqual(hex(Blake2b.hash([], outputLength: 64)),
                       "786a02f742015903c6c6fd852552d272912f4740e15847618a86e217f71f5419"
                       + "d25e1031afee585313896444934eb04b903a685b1448b755d56f701afe9be2ce")
        XCTAssertEqual(hex(Blake2b.hash((0..<200).map { UInt8($0) }, outputLength: 24)),
                       "e9183c766451ac26ddd03b280b4b6000802b4b7230c78bb3")
    }

    /// libsodium's `crypto_box_seal` of an empty message for alice-iphone, then the same box altered.
    func testAnEmptyBoxOpensAndAnAlteredOneDoesNot() throws {
        let (_, secret) = try pushCases()
        let empty = try XCTUnwrap(Data(base64Encoded: "IteFMehiKfLBTQ7MsCB1yDLHIDRV1x3LdWonQh7VSjnc2W1HlzDHTgGoRGU3JPJ8"))
        XCTAssertEqual(empty.count, SealedBox.overhead)
        XCTAssertEqual(SealedBox.open(empty, secretKey: secret), Data())

        var tag = empty
        tag[SealedBox.publicKeyBytes] ^= 0x01
        XCTAssertNil(SealedBox.open(tag, secretKey: secret), "tag changed")
        var ephemeral = empty
        ephemeral[0] ^= 0x01
        XCTAssertNil(SealedBox.open(ephemeral, secretKey: secret), "ephemeral key changed")
    }

    /// A low-order ephemeral key makes the X25519 secret all zeros, which anyone can compute: such a box is refused
    /// even with a tag made for that secret.
    func testABoxWithAnAllZeroSharedSecretIsRefused() throws {
        let (_, secret) = try pushCases()
        let recipient = [UInt8](try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: secret).publicKey.rawRepresentation)
        let ephemeral = [UInt8](repeating: 0, count: 32)
        let boxKey = Salsa20.hsalsa20(key: [UInt8](repeating: 0, count: 32), input: [UInt8](repeating: 0, count: 16))
        let nonce = Blake2b.hash(ephemeral + recipient, outputLength: 24)
        let message = Array(#"{"server":"https://bije.example.org","kind":"message"}"#.utf8)
        let stream = Salsa20.xsalsa20Stream(key: boxKey, nonce: nonce, count: 32 + message.count)
        let ciphertext = (0..<message.count).map { message[$0] ^ stream[32 + $0] }
        let tag = Poly1305.mac(ciphertext, key: Array(stream[0..<32]))
        XCTAssertNil(SealedBox.open(Data(ephemeral + tag + ciphertext), secretKey: secret))
        XCTAssertTrue(SealedBox.isAllZero([UInt8](repeating: 0, count: 32)))
        XCTAssertFalse(SealedBox.isAllZero([UInt8](repeating: 0, count: 31) + [1]))
    }

    // MARK: Migration and the token (rule 2)

    func testTheMigrationDecidesOnlyOnWhatItCouldRead() throws {
        let store = try Store.inMemory()
        try store.setMeta(.serverURL, "https://bije.example.fr")
        try store.setMeta(.meUserId, Make.me)
        XCTAssertEqual(AccountMigration.migrate(store: store, token: .unreadable), .retryLater)
        XCTAssertEqual(AccountMigration.migrate(store: nil, token: .present("t")), .retryLater, "database not open")
        XCTAssertEqual(AccountMigration.migrate(store: store, token: .absent), .nothing)
        guard case .account(let account) = AccountMigration.migrate(store: store, token: .present("t")) else {
            return XCTFail("not migrated")
        }
        XCTAssertEqual(account.id, Account.mainId)
        XCTAssertEqual(AccountMigration.migrate(store: try Store.inMemory(), token: .present("t")), .nothing,
                       "never signed in")
    }

    func testAnUnreadableTokenIsNotAnAbsentOne() throws {
        let tokens = InMemoryTokenStore("t")
        XCTAssertEqual(tokens.read(), .present("t"))
        tokens.unreadable = true
        XCTAssertEqual(tokens.read(), .unreadable)
        XCTAssertNil(tokens.token())
        tokens.unreadable = false
        tokens.clear()
        XCTAssertEqual(tokens.read(), .absent)
    }

    func testAnUnreadableAccountFileIsNotAMissingOne() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("accounts-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AccountsStore(directory: directory)
        XCTAssertEqual(store.read(), .missing)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("pas du json".utf8).write(to: store.fileURL)
        XCTAssertEqual(store.read(), .unreadable)
        XCTAssertNil(store.load())
    }

    // MARK: Caches (rule 13)

    func testEachServerHasItsOwnCacheFolders() {
        let a = URL(string: "https://bije.example.fr")!
        let b = URL(string: "http://localhost:8080")!
        XCTAssertNotEqual(VoiceAudio.cache(for: a), VoiceAudio.cache(for: b))
        XCTAssertEqual(VoiceAudio.cache(for: a), VoiceAudio.cache(for: URL(string: "https://BIJE.example.fr:443")!))
        XCTAssertEqual(FileDownload.cache(for: a).deletingLastPathComponent().standardizedFileURL.path,
                       FileDownload.defaultCache.standardizedFileURL.path)
        XCTAssertEqual(StagedFile.directory(for: b).deletingLastPathComponent().standardizedFileURL.path,
                       StagedFile.defaultDirectory.standardizedFileURL.path)
        XCTAssertFalse(ServerKey.folderName(b).contains("/"))
        XCTAssertTrue(MediaAuth.isOnServer(URL(string: "https://bije.example.fr/media/x"), baseURL: a))
        XCTAssertFalse(MediaAuth.isOnServer(URL(string: "https://bije.example.fr:8443/media/x"), baseURL: a))
    }
}
