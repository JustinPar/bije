import GRDB
import XCTest
@testable import BijeKit

final class LocalAlertTests: XCTestCase {
    private let now = Make.t0.addingTimeInterval(3600)
    private let group = LocalAlert.Conversation(kind: "group", title: "Famille", mutedUntil: nil)
    private let direct = LocalAlert.Conversation(kind: "direct", title: nil, mutedUntil: nil)

    private func message(body: String = "Salut", kind: String = "text", author: String = "tom",
                         age: TimeInterval = 5) -> MessageDTO {
        var message = Make.message("m1", in: "g", seq: 1, author: author, body: body,
                                   createdAt: now.addingTimeInterval(-age))
        message.kind = kind
        return message
    }

    private func content(_ message: MessageDTO, _ conversation: LocalAlert.Conversation,
                         authorIsHuman: Bool = true, names: [String] = ["Tom", "Marie Claire"]) -> LocalAlert.Content? {
        LocalAlert.content(for: message, me: Make.me, myName: "Marie", memberNames: names, authorName: "Tom",
                           authorIsHuman: authorIsHuman, conversation: conversation, now: now)
    }

    func testTextLikeThePush() {
        XCTAssertEqual(content(message(), group),
                       LocalAlert.Content(messageId: "m1", conversationId: "g", seq: 1, title: "Tom dans Famille", body: "Salut"))
        XCTAssertEqual(content(message(), direct)?.title, "Tom")
        XCTAssertEqual(content(message(kind: "image"), direct)?.body, "📷 Photo")
        let long = String(repeating: "a", count: 200)
        XCTAssertEqual(content(message(body: long), direct)?.body, String(repeating: "a", count: 180) + "…")
        var animated = message(body: "Légende ignorée", kind: "image")
        animated.image = ImageDTO(mime: "image/gif", width: 10, height: 10, animated: true)
        XCTAssertEqual(content(animated, direct)?.body, "GIF")
    }

    func testPollReadsByItsQuestion() {
        let fallback = "📊 Sondage : Où dîner ?\n• Pizza\n• Sushis\n(Mets Bije à jour pour voter.)"
        var poll = message(body: fallback, kind: "poll")
        poll.poll = PollDTO(question: "Où dîner ?", options: [PollOptionDTO(id: "o1", text: "Pizza"),
                                                              PollOptionDTO(id: "o2", text: "Sushis")])
        XCTAssertEqual(content(poll, group)?.body, "📊 Où dîner ?")
        // Without its poll object (an older server): the question from the fallback body.
        XCTAssertEqual(content(message(body: fallback, kind: "poll"), group)?.body, "📊 Où dîner ?")
    }

    func testNamesTheAuthorsAgentLikeThePush() {
        var sent = message()
        sent.viaAgent = true
        XCTAssertEqual(content(sent, group)?.title, "Tom (via son IA) dans Famille")
        XCTAssertEqual(content(sent, direct)?.title, "Tom (via son IA)")
        sent.body = "Coucou @Marie"
        XCTAssertEqual(content(sent, group)?.title, "Tom (via son IA) te mentionne dans Famille")
    }

    func testMineSystemAndOldMessagesNeverAlert() {
        XCTAssertNil(content(message(author: Make.me), group))
        XCTAssertNil(content(message(kind: "system"), group))
        XCTAssertNil(content(message(age: LocalAlert.maxAge + 1), group))
    }

    func testMuteSilencesUnlessIAmMentioned() {
        let muted = LocalAlert.Conversation(kind: "group", title: "Famille", mutedUntil: now.addingTimeInterval(60))
        XCTAssertNil(content(message(), muted))
        XCTAssertEqual(content(message(body: "@Marie tu viens ?"), muted)?.title, "Tom te mentionne dans Famille")
        XCTAssertEqual(content(message(body: "@marie."), direct)?.title, "Tom te mentionne")
        // A finished silence no longer silences.
        let past = LocalAlert.Conversation(kind: "group", title: "Famille", mutedUntil: now.addingTimeInterval(-60))
        XCTAssertNotNil(content(message(), past))
    }

    func testALongerNameIsNotAMentionOfMine() {
        let muted = LocalAlert.Conversation(kind: "group", title: "Famille", mutedUntil: .distantFuture)
        XCTAssertNil(content(message(body: "@Marie Claire tu viens ?"), muted))
    }

    func testTheBotNeverMentions() {
        let muted = LocalAlert.Conversation(kind: "group", title: "Famille", mutedUntil: .distantFuture)
        XCTAssertNil(content(message(body: "@Marie voilà"), muted, authorIsHuman: false))
    }

    func testQueryReadsNamesAndMuteFromTheStore() throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 1)
        let alerts = try store.reader.read { db in
            try Queries.localAlerts(db, for: [self.message()], me: Make.me, now: self.now)
        }
        XCTAssertEqual(alerts.map(\.title), ["Tom dans Groupe"])
    }

    /// The system account (#213) is not a human: its « @Moi » does not ring a muted group.
    func testTheSystemAccountNeverMentions() throws {
        let store = try Store.inMemory()
        var snapshot = Make.snapshot()
        snapshot.users.append(Make.user("sys", "bije_app", kind: "system"))
        snapshot.members = snapshot.members.map { member in
            var member = member
            if member.userId == Make.me { member.mutedUntil = .distantFuture }
            return member
        }
        try store.applySnapshot(snapshot, cursor: 1)
        let read = { (author: String) in
            try store.reader.read { db in
                try Queries.localAlerts(db, for: [self.message(body: "@Moi disque plein", author: author)], me: Make.me, now: self.now)
            }
        }
        XCTAssertEqual(try read("tom").count, 1, "a human's mention rings a muted group")
        XCTAssertEqual(try read("sys").count, 0)
    }
}

final class SyncEngineIncomingTests: XCTestCase {
    func testIncrementalNewMessagesOfOthersReachTheHookNotSnapshotsNorMine() async throws {
        let store = try Store.inMemory()
        let api = FakeAPIClient()
        let engine = SyncEngine(api: api, store: store, me: Make.me, outbox: Outbox(api: api, store: store))
        let received = LockedBox<[String]>([])
        await engine.setOnIncoming { messages in received.mutate { $0 += messages.map(\.id) } }

        api.syncResults = [.success(SyncResponse(snapshot: Make.snapshot(messages: [Make.message("old", in: "g", seq: 1)]),
                                                 cursor: 10))]
        try await engine.sync()
        api.syncResults = [.success(SyncResponse(events: [
            Make.event(11, .messageNew(Make.message("m2", in: "g", seq: 2)), conversation: "g"),
            Make.event(12, .messageNew(Make.message("m3", in: "g", seq: 3, author: Make.me)), conversation: "g"),
        ], cursor: 12))]
        try await engine.sync()

        XCTAssertEqual(received.value, ["m2"])
    }
}

private final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value { lock.withLock { stored } }
    func mutate(_ change: (inout Value) -> Void) { lock.withLock { change(&stored) } }
}
