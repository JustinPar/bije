import CoreGraphics
import Foundation
import GRDB
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import BijeKit

/// #305: an answer that comes back after a logout (and another account's login) writes nothing into the
/// store, which now holds the next account. Each case ends the session while its request is in flight.
@MainActor
final class SessionWipeTests: XCTestCase {
    private var store: Store!
    private var api: FakeAPIClient!
    private var live: LiveSession!

    override func setUpWithError() throws {
        store = try Store.inMemory()
        // Account A: me, in group "g".
        try store.applySnapshot(Make.snapshot(messages: [Make.message("m1", in: "g", seq: 1)]), cursor: 5)
        api = FakeAPIClient()
        live = LiveSession(me: Make.me, serverURL: URL(string: "http://localhost:8080")!, store: store, api: api,
                           tokens: InMemoryTokenStore("tok"), socket: FakeSocketClient(),
                           connectivity: ConnectivityMonitor(), networkUpdates: AsyncStream { _ in })
    }

    override func tearDown() async throws {
        live.stop()
    }

    /// B's store just after the login, every row.
    private var dumpAfterLogin: String?

    /// While the request named `call` is in flight: logout (the store is wiped) and login of account B, who shares
    /// group "g" with A and sees the same message.
    private func endSessionDuring(_ call: String) {
        let store = store!
        api.inFlight = { [weak self] name in
            guard name.hasPrefix(call) else { return }
            try? store.wipeAll()
            var snapshot = Make.snapshot(messages: [Make.message("m1", in: "g", seq: 1)])
            snapshot.users = [Make.user("bea", "Béa"), Make.user(Make.me, "Moi")]
            snapshot.members = [Make.member("g", "bea", role: "admin"), Make.member("g", Make.me)]
            try? store.applySnapshot(snapshot, cursor: 3)
            let dump = try? Self.dump(store)
            DispatchQueue.main.async { self?.dumpAfterLogin = dump }
        }
    }

    /// Every row of every table, and the meta.
    nonisolated private static func dump(_ store: Store) throws -> String {
        try store.reader.read { db in
            let tables = try String.fetchAll(db, sql: """
                SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'
                AND name NOT LIKE 'grdb_%' ORDER BY name
                """)
            return try tables.map { table in
                let rows = try Row.fetchAll(db, sql: "SELECT * FROM \"\(table)\"").map(\.description).sorted()
                return "\(table): \(rows.joined(separator: "; "))"
            }.joined(separator: "\n")
        }
    }

    /// Runs `action` with the session ended during `call`, then checks B's store is as B's login left it.
    /// `throwsWiped`: the action reports the wipe (`StoreError.wiped`); false for those that swallow their errors.
    private func assertNothingWritten(during call: String, throwsWiped: Bool = true,
                                      file: StaticString = #filePath, line: UInt = #line,
                                      _ action: () async throws -> Void) async throws {
        endSessionDuring(call)
        do {
            try await action()
            XCTAssertFalse(throwsWiped, "the action throws StoreError.wiped", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? StoreError, .wiped, "\(error)", file: file, line: line)
        }
        await waitUntil("the login during \(call)") { self.dumpAfterLogin != nil }
        XCTAssertTrue(api.calls.contains { $0.hasPrefix(call) }, "the request went out", file: file, line: line)
        XCTAssertEqual(try Self.dump(store), dumpAfterLogin, "nothing of A written into B's store", file: file, line: line)
    }

    func testCreateConversation() async throws {
        api.createResult = .success(ConversationWithMembers(conversation: Make.conversation("v"),
                                                            members: [Make.member("v", Make.me, role: "admin")]))
        try await assertNothingWritten(during: "create:") {
            _ = try await live.createConversation(kind: "group", title: "Vacances", memberIds: ["tom"])
        }
    }

    func testJoinPublicGroup() async throws {
        api.joinResult = .success(ConversationWithMembers(conversation: Make.conversation("v"),
                                                          members: [Make.member("v", Make.me)]))
        try await assertNothingWritten(during: "join:v") { _ = try await live.joinPublicGroup(id: "v") }
    }

    func testRefreshDirectory() async throws {
        api.usersResult = [Make.user("ann", "Ann"), Make.user(Make.me, "Moi")]
        try await assertNothingWritten(during: "users") { try await live.refreshDirectory() }
    }

    func testSendPoll() async throws {
        api.messageResult = .success(Make.message("p1", in: "g", seq: 2, author: Make.me))
        try await assertNothingWritten(during: "poll:") {
            try await live.sendPoll(conversationId: "g", poll: NewPollRequest(
                question: "Où ?", options: ["Ici", "Là"], multiple: false, anonymous: false, allowAdd: false,
                closesAt: nil))
        }
    }

    func testEditAndClosePoll() async throws {
        api.messageResult = .success(Make.message("m1", in: "g", seq: 1, body: "changé par A"))
        try await assertNothingWritten(during: "edit:m1") { try await live.edit(messageId: "m1", body: "changé par A") }
        dumpAfterLogin = nil
        try await assertNothingWritten(during: "closePoll:m1") { try await live.closePoll(messageId: "m1") }
    }

    func testUpdateDisplayName() async throws {
        try await assertNothingWritten(during: "updateProfile") { try await live.updateDisplayName("Alice") }
    }

    func testSetAvatar() async throws {
        api.uploadHandler = { _, _ in UploadResponse(id: "p1", width: 16, height: 16, size: 10) }
        api.profileHandler = { _ in UserDTO(id: Make.me, displayName: "Moi", avatarMediaId: "p1", kind: "human") }
        let png = try Self.png()
        try await assertNothingWritten(during: "updateProfile") { try await live.setAvatar(png) }
    }

    func testMarkUnreadAndMarkAllRead() async throws {
        try await assertNothingWritten(during: "unread:g") { try await live.markUnread(conversationId: "g") }
        dumpAfterLogin = nil
        try await assertNothingWritten(during: "read:g") { try await live.markAllRead(conversationId: "g") }
    }

    func testReadMarker() async throws {
        let marker = ReadMarker(api: api, store: store, me: Make.me)
        try await assertNothingWritten(during: "read:g", throwsWiped: false) { await marker.send(conversationId: "g", seq: 1) }
    }

    /// A send of A's marker due after the logout (a timer firing once B logged in) does not go out: it would carry
    /// B's token.
    func testReadMarkerSendsNothingAfterTheWipe() async throws {
        let marker = ReadMarker(api: api, store: store, me: Make.me)
        try store.wipeAll()
        await marker.send(conversationId: "g", seq: 1)
        XCTAssertFalse(api.calls.contains { $0.hasPrefix("read:") }, "\(api.calls)")
    }

    func testOutbox() async throws {
        let clientId = try store.enqueueText(conversationId: "g", body: "de A", replyToId: nil, authorId: Make.me)
        api.sendHandler = { conversationId, _ in
            Make.message("s1", in: conversationId, seq: 2, author: Make.me, body: "de A", clientId: clientId)
        }
        let outbox = Outbox(api: api, store: store)
        try await assertNothingWritten(during: "send:", throwsWiped: false) { await outbox.flush() }
    }

    /// « Traduire »: A's translation does not show in B's conversation (it holds the same message).
    func testPrivateTranslation() async throws {
        api.translateHandler = { id, _ in
            PrivateTranslationDTO(messageId: id, to: "fr", from: "en", label: "🌐 Traduit de l'anglais", text: "Salut")
        }
        try await assertNothingWritten(during: "translate:", throwsWiped: false) {
            try await live.translate(messageId: "m1", into: nil)
        }
    }

    func testShareBijou() async throws {
        api.messageResult = .success(Make.message("c1", in: "g", seq: 2, author: Make.me))
        try await assertNothingWritten(during: "shareBijou:") {
            _ = try await live.shareBijou("b1", to: "g", inviteMembers: false)
        }
    }

    func testRespondToABijou() async throws {
        let bijou = BijouDTO(id: "b1", conversationId: "g", ownerId: "tom", organizerIds: ["tom"], title: "Apéro",
                             startsAt: Date().addingTimeInterval(86_400), visibility: .private_, cancelledAt: nil,
                             counts: BijouCounts(going: 1, maybe: 0, invited: 1),
                             responses: [BijouResponseDTO(userId: "tom", status: .going)], myStatus: .going,
                             createdAt: Make.t0, updatedAt: Make.t0)
        api.bijouResult = .success(bijou)
        try await assertNothingWritten(during: "respond:b1") { try await live.respond(bijou, .going) }
    }

    /// A send started after the logout (a screen of the old session still on screen) queues nothing in B's store.
    func testASendAfterTheWipeQueuesNothing() async throws {
        try store.wipeAll()
        let before = try Self.dump(store)
        live.sendText("de A", in: "g", replyTo: nil)
        XCTAssertThrowsError(try live.sendGif(GifItem(id: "k1", title: "", width: 10, height: 10), in: "g",
                                              replyTo: nil)) { error in
            XCTAssertEqual(error as? StoreError, .wiped)
        }
        XCTAssertEqual(try Self.dump(store), before)
    }

    /// The same request with no logout meanwhile still writes (the guard keeps the session's own answers).
    func testTheCurrentSessionStillWrites() async throws {
        api.usersResult = [Make.user("ann", "Ann")]
        try await live.refreshDirectory()
        let names = try await store.reader.read { db in try String.fetchAll(db, sql: "SELECT id FROM users") }
        XCTAssertTrue(names.contains("ann"))
    }

    nonisolated private static func png() throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        let image = try XCTUnwrap(context.makeImage())
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }
}
