import GRDB
import XCTest
@testable import BijeKit

final class StoreEventsTests: XCTestCase {
    private var store: Store!

    override func setUpWithError() throws {
        store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(messages: [Make.message("m1", in: "g", seq: 1)]), cursor: 10)
    }

    private func apply(_ events: [EventDTO], cursor: Int64 = 99) throws -> ApplyOutcome {
        try store.apply(events: events, cursor: cursor, me: Make.me)
    }

    private func message(_ id: String) throws -> MessageRecord? {
        try store.reader.read { db in try MessageRecord.fetchOne(db, key: id) }
    }

    func testFixtureBatchAppliesInOneGo() throws {
        let store = try Store.inMemory()
        let snapshot = try XCTUnwrap(try Fixture.decode(SyncResponse.self, "sync_snapshot").snapshot)
        try store.applySnapshot(snapshot, cursor: 57)
        let batch = try Fixture.decode(SyncResponse.self, "sync_events")
        let lea = "8a1f7c2e-3b4d-4e5f-9a6b-7c8d9e0f1a2b"
        XCTAssertEqual(try store.apply(events: batch.events, cursor: batch.cursor, me: lea), .applied)
        XCTAssertEqual(try store.cursor(), 118)
        try store.reader.read { db in
            XCTAssertEqual(try MessageRecord.fetchOne(db, key: "a0000000-0000-4000-8000-000000000004")?.body, "Moi !")
            XCTAssertNotNil(try MessageRecord.fetchOne(db, key: "a0000000-0000-4000-8000-000000000001")?.deletedAt)
            XCTAssertEqual(try ConversationRecord.fetchOne(db, key: "c0000000-0000-4000-8000-00000000000a")?.lastSeq, 3)
            XCTAssertEqual(try String.fetchAll(db, sql: "SELECT emoji FROM reactions"), ["👨‍👩‍👧"])
            XCTAssertEqual(try Int64.fetchOne(db, sql: """
                SELECT lastReadSeq FROM members WHERE conversationId = 'c0000000-0000-4000-8000-00000000000a' AND userId = ?
                """, arguments: [lea]), 3)
            XCTAssertEqual(try ConversationRecord.fetchOne(db, key: "c0000000-0000-4000-8000-00000000000c")?.title, "Voisins")
            XCTAssertEqual(try UserRecord.fetchOne(db, key: "9b2a8d3f-4c5e-4f6a-8b7c-8d9e0f1a2b3c")?.displayName, "Thomas")
            XCTAssertNil(try MemberRecord.fetchOne(db, key: ["conversationId": "c0000000-0000-4000-8000-00000000000a",
                                                             "userId": "9b2a8d3f-4c5e-4f6a-8b7c-8d9e0f1a2b3c"]))
        }
    }

    func testUnknownEventIsSkippedAndTheCursorMoves() throws {
        XCTAssertEqual(try apply([Make.event(11, .unknown("server.future_thing"), conversation: nil)]), .applied)
        XCTAssertEqual(try store.cursor(), 99)
    }

    func testMessageNewForMyPendingSendReplacesItInsteadOfDuplicating() throws {
        let clientId = try store.enqueueText(conversationId: "g", body: "Salut", replyToId: nil, authorId: Make.me)
        let echoed = Make.message("m2", in: "g", seq: 2, author: Make.me, body: "Salut", clientId: clientId)
        XCTAssertEqual(try apply([Make.event(11, .messageNew(echoed), conversation: "g")]), .applied)
        try store.reader.read { db in
            let mine = try MessageRecord.filter(Column("clientId") == clientId).fetchAll(db)
            XCTAssertEqual(mine.map(\.id), ["m2"])
            XCTAssertEqual(mine.first?.status, .sent)
            XCTAssertEqual(try OutboxRecord.fetchCount(db), 0, "the outbox entry is dropped once the server has it")
        }
    }

    func testMessageUpdatedForUnknownMessageIsIgnored() throws {
        let old = Make.message("ancient", in: "g", seq: 0, body: "")
        XCTAssertEqual(try apply([Make.event(11, .messageUpdated(old), conversation: "g")]), .applied)
        XCTAssertNil(try message("ancient"))
        XCTAssertEqual(try store.cursor(), 99)
    }

    func testMessageUpdatedTombstonesKnownMessage() throws {
        var deleted = Make.message("m1", in: "g", seq: 1, body: "")
        deleted.deletedAt = Make.t0
        _ = try apply([Make.event(11, .messageUpdated(deleted), conversation: "g")])
        XCTAssertEqual(try message("m1")?.isDeleted, true)
        XCTAssertEqual(try message("m1")?.body, "")
    }

    func testMessageUpdatedAddsThenRemovesTheLinkPreview() throws {
        let preview = LinkPreviewDTO(url: "https://www.exemple.fr", siteName: "Exemple", title: "Titre",
                                     description: nil, imageMediaId: "img", imageWidth: 1200, imageHeight: 630)
        var withPreview = Make.message("m1", in: "g", seq: 1, body: "https://www.exemple.fr")
        withPreview.linkPreview = preview
        _ = try apply([Make.event(11, .messageUpdated(withPreview), conversation: "g")])
        XCTAssertEqual(try message("m1")?.linkPreview, preview)
        var without = withPreview
        without.linkPreview = nil
        _ = try apply([Make.event(12, .messageUpdated(without), conversation: "g")], cursor: 100)
        XCTAssertNil(try message("m1")?.linkPreview)
    }

    /// An edit of a `/traduire` message: the new text replaces the translation, its mark and original go.
    func testMessageUpdatedClearsTheTranslationOnceEdited() throws {
        let translation = TranslationDTO(kind: "own", from: "fr", to: "en", label: "🌐 Traduit du français",
                                         original: "On se voit samedi ?")
        var translated = Make.message("m1", in: "g", seq: 1, body: "See you Saturday?")
        translated.translation = translation
        _ = try apply([Make.event(11, .messageUpdated(translated), conversation: "g")])
        XCTAssertEqual(try message("m1")?.translation, translation)
        var edited = translated
        edited.body = "See you Sunday?"
        edited.editedAt = Make.t0
        edited.translation = nil
        _ = try apply([Make.event(12, .messageUpdated(edited), conversation: "g")], cursor: 100)
        XCTAssertNil(try message("m1")?.translation)
        XCTAssertEqual(try message("m1")?.body, "See you Sunday?")
    }

    func testEventForUnknownConversationAsksForFullResyncAndWritesNothing() throws {
        let events = [
            Make.event(11, .messageNew(Make.message("m2", in: "g", seq: 2)), conversation: "g"),
            Make.event(12, .messageNew(Make.message("x1", in: "unknown", seq: 1)), conversation: "unknown"),
        ]
        XCTAssertEqual(try apply(events), .needsFullResync)
        XCTAssertNil(try message("m2"), "the whole batch is rolled back")
        XCTAssertEqual(try store.cursor(), 10, "cursor untouched")
    }

    func testEventsBeforeTheBundleOfAConversationIJoinedAreSkipped() throws {
        // I am added to "h": its older events come first, then member.added, then the bundle.
        let bundle = ConversationBundle(conversation: Make.conversation("h", lastSeq: 1),
                                        members: [Make.member("h", Make.me), Make.member("h", "tom")],
                                        messages: [Make.message("h1", in: "h", seq: 1)], reactions: [])
        let events = [
            Make.event(11, .messageNew(Make.message("h1", in: "h", seq: 1)), conversation: "h"),
            Make.event(12, .memberAdded(MemberAddedPayload(conversationId: "h", member: Make.member("h", Make.me),
                                                           user: Make.user(Make.me, "Moi"))), conversation: "h"),
            Make.event(13, .conversationUpdated(bundle), conversation: "h"),
        ]
        XCTAssertEqual(try apply(events), .applied)
        XCTAssertEqual(try message("h1")?.seq, 1)
    }

    func testMemberRemovedForMeDeletesTheConversationLocally() throws {
        try store.enqueueText(conversationId: "g", body: "trop tard", replyToId: nil, authorId: Make.me)
        _ = try apply([Make.event(11, .memberRemoved(MemberRemovedPayload(conversationId: "g", userId: Make.me)),
                                  conversation: "g")])
        try store.reader.read { db in
            XCTAssertEqual(try ConversationRecord.fetchCount(db), 0)
            XCTAssertEqual(try MessageRecord.fetchCount(db), 0)
            XCTAssertEqual(try MemberRecord.fetchCount(db), 0)
            XCTAssertEqual(try OutboxRecord.fetchCount(db), 0)
        }
    }

    func testReadUpdatedNeverGoesBackwards() throws {
        let events = [
            Make.event(11, .readUpdated(ReadPayload(conversationId: "g", userId: "tom", seq: 5)), conversation: "g"),
            Make.event(12, .readUpdated(ReadPayload(conversationId: "g", userId: "tom", seq: 3)), conversation: "g"),
        ]
        _ = try apply(events)
        XCTAssertEqual(try store.lastReadSeq(conversationId: "g", userId: "tom"), 5)
    }

    func testMemberUpdatedSetsAndClearsTheUnreadMark() throws {
        let marked = Make.member("g", Make.me, role: "admin", markedUnread: true)
        _ = try apply([Make.event(11, .memberUpdated(MemberUpdatedPayload(conversationId: "g", member: marked)), conversation: "g")])
        let mine = { try self.store.reader.read { db in try MemberRecord.fetchOne(db, key: ["conversationId": "g", "userId": Make.me]) } }
        XCTAssertEqual(try mine()?.markedUnread, true)
        let cleared = Make.member("g", Make.me, role: "admin")
        _ = try apply([Make.event(12, .memberUpdated(MemberUpdatedPayload(conversationId: "g", member: cleared)), conversation: "g")])
        XCTAssertEqual(try mine()?.markedUnread, false)
    }

    func testReactionsSetAndUnset() throws {
        let payload = ReactionPayload(conversationId: "g", messageId: "m1", userId: "tom", emoji: "❤️")
        _ = try apply([Make.event(11, .reactionSet(payload), conversation: "g"),
                       Make.event(12, .reactionSet(payload), conversation: "g")])
        XCTAssertEqual(try store.reader.read { try ReactionRecord.fetchCount($0) }, 1)
        _ = try apply([Make.event(13, .reactionUnset(payload), conversation: "g")])
        XCTAssertEqual(try store.reader.read { try ReactionRecord.fetchCount($0) }, 0)
    }

    func testUnknownEventTypeIsIgnored() throws {
        XCTAssertEqual(try apply([Make.event(11, .unknown("server.future"), conversation: nil)]), .applied)
        XCTAssertEqual(try store.cursor(), 99)
    }
}
