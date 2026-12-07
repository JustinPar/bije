import GRDB
import XCTest
@testable import BijeKit

final class StoreSnapshotTests: XCTestCase {
    func testFixtureSnapshotLandsInTables() throws {
        let store = try Store.inMemory()
        let snapshot = try XCTUnwrap(try Fixture.decode(SyncResponse.self, "sync_snapshot").snapshot)
        try store.applySnapshot(snapshot, cursor: 57)
        XCTAssertEqual(try store.cursor(), 57)
        try store.reader.read { db in
            XCTAssertEqual(try UserRecord.fetchCount(db), 3)
            XCTAssertEqual(try ConversationRecord.fetchCount(db), 2)
            XCTAssertEqual(try MemberRecord.fetchCount(db), 5)
            XCTAssertEqual(try MessageRecord.fetchCount(db), 3)
            XCTAssertEqual(try ReactionRecord.fetchCount(db), 1)
            let deleted = try XCTUnwrap(try MessageRecord.fetchOne(db, key: "a0000000-0000-4000-8000-000000000003"))
            XCTAssertTrue(deleted.isDeleted)
            XCTAssertEqual(deleted.status, .sent)
        }
    }

    func testMetaRoundTripAndDefaultCursor() throws {
        let store = try Store.inMemory()
        XCTAssertEqual(try store.cursor(), 0)
        try store.setMeta(.meUserId, "me")
        XCTAssertEqual(try store.meta(.meUserId), "me")
        try store.setMeta(.meUserId, nil)
        XCTAssertNil(try store.meta(.meUserId))
    }

    func testSecondSnapshotKeepsOlderCachedHistoryAndDropsLeftConversations() throws {
        let store = try Store.inMemory()
        var first = Make.snapshot(messages: (1...3).map { Make.message("m\($0)", in: "g", seq: $0) })
        first.conversations.append(Make.conversation("old"))
        first.members.append(Make.member("old", Make.me))
        first.messages.append(Make.message("o1", in: "old", seq: 1))
        try store.applySnapshot(first, cursor: 10)

        // The server only serves the last 50; here it sends m3 only, and "old" is gone.
        try store.applySnapshot(Make.snapshot(messages: [Make.message("m3", in: "g", seq: 3, body: "edited")]), cursor: 20)
        try store.reader.read { db in
            XCTAssertEqual(try String.fetchAll(db, sql: "SELECT id FROM messages ORDER BY seq"), ["m1", "m2", "m3"])
            XCTAssertEqual(try MessageRecord.fetchOne(db, key: "m3")?.body, "edited")
            XCTAssertNil(try ConversationRecord.fetchOne(db, key: "old"))
            XCTAssertEqual(try MemberRecord.filter(Column("conversationId") == "old").fetchCount(db), 0)
        }
        XCTAssertEqual(try store.cursor(), 20)
    }

    /// Several AI personas answer one message with the same `client_id`: each row keeps its own
    /// identity (duplicate SwiftUI identities hid all but one reply).
    func testRepliesSharingAClientIdKeepDistinctIdentities() throws {
        let store = try Store.inMemory()
        let replies = [Make.message("r1", in: "g", seq: 2, author: "iada", clientId: "ai-reply-t1"),
                       Make.message("r2", in: "g", seq: 3, author: "iavener", clientId: "ai-reply-t1")]
        try store.applySnapshot(Make.snapshot(messages: replies), cursor: 5)
        let ids = try store.reader.read { db in try MessageRecord.fetchAll(db).map(\.stableId) }
        XCTAssertEqual(Set(ids).count, 2)
    }

    func testPurgeMirrorKeepsUnsentMessagesAndOutbox() throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(messages: [Make.message("m1", in: "g", seq: 1)]), cursor: 5)
        try store.setMeta(.meUserId, Make.me)
        let clientId = try store.enqueueText(conversationId: "g", body: "pas encore parti", replyToId: nil, authorId: Make.me)
        try store.purgeMirror()
        XCTAssertEqual(try store.cursor(), 0)
        XCTAssertEqual(try store.meta(.meUserId), Make.me)
        try store.reader.read { db in
            XCTAssertEqual(try ConversationRecord.fetchCount(db), 0)
            XCTAssertEqual(try String.fetchAll(db, sql: "SELECT clientId FROM messages"), [clientId])
            XCTAssertEqual(try OutboxRecord.fetchCount(db), 1)
        }
    }

    func testWipeAllKeepsOnlyServerURL() throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(messages: [Make.message("m1", in: "g", seq: 1)]), cursor: 5)
        try store.setMeta(.serverURL, "https://bije.pariente.org")
        try store.setMeta(.meUserId, Make.me)
        try store.enqueueText(conversationId: "g", body: "x", replyToId: nil, authorId: Make.me)
        try store.wipeAll()
        XCTAssertEqual(try store.meta(.serverURL), "https://bije.pariente.org")
        XCTAssertNil(try store.meta(.meUserId))
        try store.reader.read { db in
            XCTAssertEqual(try MessageRecord.fetchCount(db), 0)
            XCTAssertEqual(try OutboxRecord.fetchCount(db), 0)
            XCTAssertEqual(try UserRecord.fetchCount(db), 0)
        }
    }

    func testServerMessageReplacesPendingRowAndReadSeqNeverDecreases() throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 1)
        let clientId = try store.enqueueText(conversationId: "g", body: "yo", replyToId: nil, authorId: Make.me)
        XCTAssertEqual(try store.nextPendingOutboxItem()?.clientId, clientId)
        try store.completeOutbox(clientId: clientId, with: Make.message("s1", in: "g", seq: 1, author: Make.me, body: "yo", clientId: clientId))
        try store.reader.read { db in
            let rows = try MessageRecord.fetchAll(db)
            XCTAssertEqual(rows.map(\.id), ["s1"])
            XCTAssertEqual(rows.first?.stableId, "\(Make.me):\(clientId)")
            XCTAssertEqual(rows.first?.status, .sent)
            XCTAssertEqual(try OutboxRecord.fetchCount(db), 0)
            XCTAssertEqual(try ConversationRecord.fetchOne(db, key: "g")?.lastSeq, 1)
        }
        try store.setReadSeq(conversationId: "g", userId: Make.me, seq: 5)
        try store.setReadSeq(conversationId: "g", userId: Make.me, seq: 3)
        XCTAssertEqual(try store.lastReadSeq(conversationId: "g", userId: Make.me), 5)
    }

    func testUploadedPhotoKeepsBytesAndShowsMediaUntilAcknowledged() throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 1)
        let jpeg = Data([1, 2, 3])
        let clientId = try store.enqueueImage(conversationId: "g", jpeg: jpeg, caption: "", replyToId: nil, authorId: Make.me)
        try store.setOutboxMedia(clientId: clientId, mediaId: "media1")
        XCTAssertEqual(try store.pendingImageData(clientId: clientId), jpeg)
        try store.reader.read { db in
            let row = try XCTUnwrap(try MessageRecord.fetchOne(db, key: MessageRecord.localId(clientId: clientId)))
            XCTAssertEqual(row.mediaId, "media1")
            XCTAssertEqual(row.status, .pending)
            XCTAssertEqual(try OutboxRecord.fetchOne(db, key: clientId)?.mediaId, "media1")
        }
        try store.completeOutbox(clientId: clientId, with: Make.message("s1", in: "g", seq: 1, author: Make.me, clientId: clientId))
        XCTAssertNil(try store.pendingImageData(clientId: clientId))
        try store.reader.read { db in XCTAssertEqual(try OutboxRecord.fetchCount(db), 0) }
    }

    func testOnDiskStoreSurvivesReopen() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bije-\(UUID().uuidString)/bije.sqlite")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try Store.onDisk(at: url).setMeta(.cursor, "42")
        XCTAssertEqual(try Store.onDisk(at: url).cursor(), 42)
    }
}
