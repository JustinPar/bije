import GRDB
import XCTest
@testable import BijeKit

final class QueriesTests: XCTestCase {
    private var store: Store!

    override func setUpWithError() throws {
        store = try Store.inMemory()
    }

    private func page(limit: Int = 50) throws -> [MessageRow] {
        try store.reader.read { db in try Queries.messagePage(db, conversationId: "g", me: Make.me, limit: limit) }
    }

    func testNewestFirstIndexLocatesCachedMessagesInPageOrder() throws {
        try store.applySnapshot(Make.snapshot(messages: (1...120).map { Make.message("m\($0)", in: "g", seq: Int64($0)) }),
                                cursor: 5)
        _ = try store.enqueueText(conversationId: "g", body: "en cours", replyToId: nil, authorId: Make.me)
        try store.reader.read { db in
            XCTAssertEqual(try Queries.newestFirstIndex(db, conversationId: "g", messageId: "m120"), 1,
                           "the pending send comes first")
            XCTAssertEqual(try Queries.newestFirstIndex(db, conversationId: "g", messageId: "m1"), 120)
            XCTAssertNil(try Queries.newestFirstIndex(db, conversationId: "g", messageId: "absent"))
            XCTAssertNil(try Queries.newestFirstIndex(db, conversationId: "other", messageId: "m1"),
                         "a message of another conversation")
        }
        let page = try page(limit: 150)
        XCTAssertEqual(page[120].message.id, "m1")
        XCTAssertEqual(page[1].message.id, "m120")
    }

    /// Review Focus 4: the device clock is wrong (an hour behind, or ahead); order must follow seq,
    /// with unacknowledged sends after every server message, in the order they were typed.
    func testOrderFollowsSeqAndLocalOrderNeverTheDeviceClock() throws {
        try store.applySnapshot(Make.snapshot(messages: [
            Make.message("s1", in: "g", seq: 1, createdAt: Make.t0),
            Make.message("s2", in: "g", seq: 2, createdAt: Make.t0.addingTimeInterval(60)),
        ]), cursor: 5)
        let early = try store.enqueueText(conversationId: "g", body: "premier", replyToId: nil, authorId: Make.me,
                                          now: Make.t0.addingTimeInterval(-3600))   // clock 1 h behind
        let late = try store.enqueueText(conversationId: "g", body: "second", replyToId: nil, authorId: Make.me,
                                         now: Make.t0.addingTimeInterval(-7200))    // and going backwards
        XCTAssertEqual(try page().map(\.id), ["\(Make.me):\(late)", "\(Make.me):\(early)", "s2", "s1"])

        // Tom's message reaches the server first (seq 3), then mine is acknowledged (seq 4).
        _ = try store.apply(events: [Make.event(6, .messageNew(Make.message("s3", in: "g", seq: 3,
                                                                             createdAt: Make.t0.addingTimeInterval(9999))),
                                                conversation: "g")], cursor: 6, me: Make.me)
        XCTAssertEqual(try page().map(\.id), ["\(Make.me):\(late)", "\(Make.me):\(early)", "s3", "s2", "s1"], "pending stay at the bottom")
        try store.completeOutbox(clientId: early, with: Make.message("s4", in: "g", seq: 4, author: Make.me, body: "premier",
                                                                     clientId: early, createdAt: Make.t0))
        XCTAssertEqual(try page().map(\.message.id), ["local:\(late)", "s4", "s3", "s2", "s1"])
        XCTAssertEqual(try page()[1].id, "\(Make.me):\(early)", "stable identity survives the acknowledgement")
    }

    func testPageLimitAndReplyAndReactions() throws {
        var messages = (1...60).map { Make.message("m\($0)", in: "g", seq: Int64($0)) }
        messages.append(Make.message("r", in: "g", seq: 61, author: Make.me, body: "oui", replyTo: "m60"))
        var snapshot = Make.snapshot(messages: messages)
        snapshot.reactions = [
            ReactionDTO(messageId: "r", userId: "tom", emoji: "👍", createdAt: Make.t0),
            ReactionDTO(messageId: "r", userId: Make.me, emoji: "👍", createdAt: Make.t0.addingTimeInterval(1)),
            ReactionDTO(messageId: "r", userId: "tom", emoji: "😂", createdAt: Make.t0.addingTimeInterval(2)),
        ]
        try store.applySnapshot(snapshot, cursor: 5)
        let rows = try page(limit: 50)
        XCTAssertEqual(rows.count, 50)
        XCTAssertEqual(rows.first?.id, "r")
        XCTAssertEqual(rows.first?.isMine, true)
        XCTAssertEqual(rows.first?.reply, ReplyPreview(messageId: "m60", authorName: "Tom", text: "hello"))
        let reactions = try XCTUnwrap(rows.first?.reactions)
        XCTAssertEqual(reactions.map(\.emoji), ["👍", "😂"])
        XCTAssertEqual(reactions.map(\.includesMe), [true, false])
        XCTAssertEqual(reactions[0].reactors.map(\.userId), [Make.me, "tom"])
        XCTAssertEqual(reactions[0].reactors.map(\.reactedAt), [Make.t0.addingTimeInterval(1), Make.t0])
        XCTAssertEqual(reactions[1].reactors.map(\.user?.displayName), ["Tom"], "reactors resolved from the users table")
        XCTAssertEqual(try page(limit: 100).count, 61)
    }

    func testReadReceiptsCountOtherHumansOnly() throws {
        var snapshot = Make.snapshot(messages: [Make.message("a", in: "g", seq: 1, author: Make.me),
                                                Make.message("b", in: "g", seq: 2, author: Make.me),
                                                Make.message("c", in: "g", seq: 3)])
        snapshot.users.append(Make.user("lea", "Léa"))
        snapshot.members += [Make.member("g", "lea", lastReadSeq: 2), Make.member("g", BotUser.id, lastReadSeq: 0)]
        snapshot.members[1].lastReadSeq = 1   // tom
        try store.applySnapshot(snapshot, cursor: 5)
        let receipts = Dictionary(uniqueKeysWithValues: try page().map { ($0.id, $0.receipt) })
        XCTAssertEqual(receipts["a"], ReadReceipt(readers: 2, audience: 2), "the bot does not count")
        XCTAssertEqual(receipts["a"]??.readByAll, true)
        XCTAssertEqual(receipts["b"], ReadReceipt(readers: 1, audience: 2))
        XCTAssertEqual(receipts["c"], .some(nil), "no receipt on other people's messages")
    }

    /// Someone who joins starts past every message (server rule) without having read them: like
    /// « Qui a lu », the receipt leaves out whoever joined after the message.
    func testReadReceiptsLeaveOutMembersWhoJoinedAfterTheMessage() throws {
        // Sent at t0 + 1 min and t0 + 2 min; Léa joins in between, already past both.
        var snapshot = Make.snapshot(messages: [Make.message("a", in: "g", seq: 1, author: Make.me),
                                                Make.message("b", in: "g", seq: 2, author: Make.me)])
        snapshot.users.append(Make.user("lea", "Léa"))
        snapshot.members.append(Make.member("g", "lea", lastReadSeq: 2, joinedAt: Make.t0.addingTimeInterval(90)))
        try store.applySnapshot(snapshot, cursor: 5)
        let receipts = Dictionary(uniqueKeysWithValues: try page().map { ($0.id, $0.receipt) })
        XCTAssertEqual(receipts["a"], ReadReceipt(readers: 0, audience: 1), "only Tom, who has not read it yet")
        XCTAssertEqual(receipts["b"], ReadReceipt(readers: 1, audience: 2))
    }

    func testConversationListUnreadPreviewAndSorting() throws {
        var snapshot = Make.snapshot(messages: [Make.message("m1", in: "g", seq: 1), Make.message("m2", in: "g", seq: 2)],
                                     myLastRead: 1)
        snapshot.conversations.append(Make.conversation("d", kind: "direct", lastSeq: 0, createdAt: Make.t0.addingTimeInterval(-10)))
        snapshot.members += [Make.member("d", Make.me, mutedUntil: Make.t0.addingTimeInterval(10_000_000)), Make.member("d", "tom")]
        try store.applySnapshot(snapshot, cursor: 5)
        let items = try store.reader.read { db in try Queries.conversationList(db, me: Make.me, now: Make.t0) }
        XCTAssertEqual(items.map(\.id), ["g", "d"])
        XCTAssertEqual(items[0].unreadCount, 1)
        XCTAssertEqual(items[0].title, "Groupe")
        XCTAssertEqual(items[0].lastMessage?.text, "hello")
        XCTAssertEqual(items[0].lastMessage?.authorName, "Tom")
        XCTAssertEqual(items[1].title, "Tom", "a direct conversation is named after the other person")
        XCTAssertTrue(items[1].isMuted)
        XCTAssertNil(items[1].lastMessage)
        XCTAssertEqual(try store.totalUnread(me: Make.me), 1)
        let positions = try store.readPositions(me: Make.me)
        XCTAssertEqual(positions["g"], ReadNotifications.Position(lastReadSeq: 1, lastSeq: 2))
        XCTAssertEqual(positions["d"]?.lastSeq, 0)
    }

    /// « Marquer comme non lu »: a dot while nothing is unread, « Lu » offered, 1 in the badge, never
    /// on top of unread messages; no « Non lu » on a conversation without messages.
    func testConversationMarkedUnread() throws {
        var snapshot = Make.snapshot(messages: [Make.message("m1", in: "g", seq: 1)], myLastRead: 1)
        snapshot.members[0].markedUnread = true
        snapshot.conversations.append(Make.conversation("d", kind: "direct", lastSeq: 0, createdAt: Make.t0.addingTimeInterval(-10)))
        snapshot.members += [Make.member("d", Make.me), Make.member("d", "tom")]
        try store.applySnapshot(snapshot, cursor: 5)
        var items = try store.reader.read { db in try Queries.conversationList(db, me: Make.me, now: Make.t0) }
        XCTAssertEqual(items.map(\.id), ["g", "d"])
        XCTAssertEqual(items[0].unreadCount, 0)
        XCTAssertTrue(items[0].markedUnread)
        XCTAssertTrue(items[0].isUnread)
        XCTAssertTrue(items[0].showsUnreadDot)
        XCTAssertEqual(items[0].readAction, .markRead)
        XCTAssertFalse(items[1].isUnread)
        XCTAssertNil(items[1].readAction, "no message: opening it could never clear the mark")
        XCTAssertEqual(try store.totalUnread(me: Make.me), 1)

        // A new message: one unread, the count replaces the dot and the mark adds nothing.
        try store.applySnapshot(Make.snapshot(messages: [Make.message("m1", in: "g", seq: 1), Make.message("m2", in: "g", seq: 2)],
                                              myLastRead: 1), cursor: 6)
        try store.setMarkedUnread(conversationId: "g", userId: Make.me)
        items = try store.reader.read { db in try Queries.conversationList(db, me: Make.me, now: Make.t0) }
        XCTAssertEqual(items[0].unreadCount, 1)
        XCTAssertFalse(items[0].showsUnreadDot)
        XCTAssertEqual(try store.totalUnread(me: Make.me), 1)

        // The answer to a read clears it.
        try store.applyReadAnswer(conversationId: "g", userId: Make.me, seq: 2)
        items = try store.reader.read { db in try Queries.conversationList(db, me: Make.me, now: Make.t0) }
        XCTAssertFalse(items[0].isUnread)
        XCTAssertEqual(items[0].readAction, .markUnread)
        XCTAssertEqual(try store.totalUnread(me: Make.me), 0)
    }

    func testReadNotificationsGoUpToTheReadPosition() {
        let positions = ["g": ReadNotifications.Position(lastReadSeq: 2, lastSeq: 5)]
        let delivered = (1...5).map { ReadNotifications.Delivered(id: "n\($0)", conversationId: "g", seq: Int64($0)) }
        XCTAssertEqual(ReadNotifications.toRemove(delivered, positions: positions), ["n1", "n2"],
                       "read the first 2 of 5: only their notifications go")
    }

    func testReadNotificationsWithoutSeqWaitForTheWholeConversation() {
        let old = [ReadNotifications.Delivered(id: "old", conversationId: "g", seq: nil)]
        XCTAssertEqual(ReadNotifications.toRemove(old, positions: ["g": .init(lastReadSeq: 2, lastSeq: 5)]), [])
        XCTAssertEqual(ReadNotifications.toRemove(old, positions: ["g": .init(lastReadSeq: 5, lastSeq: 5)]), ["old"])
    }

    func testReadNotificationsOfAnUnknownConversationStay() {
        let delivered = [ReadNotifications.Delivered(id: "n1", conversationId: "new", seq: 1)]
        XCTAssertEqual(ReadNotifications.toRemove(delivered, positions: ["g": .init(lastReadSeq: 9, lastSeq: 9)]), [])
    }

    func testDeletedAndPhotoPreviews() {
        XCTAssertEqual(Queries.previewText(kind: "text", body: "", deleted: true), "Message supprimé")
        XCTAssertEqual(Queries.previewText(kind: "image", body: "", deleted: false), "📷 Photo")
        XCTAssertEqual(Queries.previewText(kind: "image", body: "La plage", deleted: false), "📷 La plage")
    }

    func testDetailsAndDirectory() throws {
        try store.applySnapshot(Make.snapshot(lastSeq: 12, myLastRead: 2), cursor: 5)
        let details = try XCTUnwrap(try store.reader.read { db in
            try Queries.conversationDetails(db, conversationId: "g", me: Make.me)
        })
        XCTAssertTrue(details.amAdmin)
        XCTAssertEqual(details.unreadCount, 10)
        XCTAssertEqual(details.members.map(\.displayName), ["Moi", "Tom"], "admins first")
        let directory = try store.reader.read { db in try Queries.directory(db, me: Make.me) }
        XCTAssertEqual(directory.map(\.displayName), ["ia", "Tom"])
        let unread = try store.reader.read { db in try Queries.unreadCount(db, conversationId: "g", me: Make.me) }
        XCTAssertEqual(unread, details.unreadCount, "same rule as the details")
        XCTAssertNil(try store.reader.read { db in try Queries.unreadCount(db, conversationId: "nope", me: Make.me) })
    }

    /// The AI personas sit right after « ia », before people (spec 2026-10-12-ai-personas-design.md).
    func testDirectoryListsTheAIPersonasFirst() throws {
        var snapshot = Make.snapshot()
        snapshot.users += [Make.user("alice", "Alice"), Make.user("iavener-id", "iavener", kind: "bot"), Make.user("iada-id", "iada", kind: "bot")]
        try store.applySnapshot(snapshot, cursor: 5)
        let directory = try store.reader.read { db in try Queries.directory(db, me: Make.me) }
        XCTAssertEqual(directory.map(\.displayName), ["ia", "iada", "iavener", "Alice", "Tom"])
    }

    /// The system account `bije_app` (#213) is never offered: not in the directory (new conversation,
    /// add a member, people of the search), and it is neither a human nor an AI.
    func testDirectoryNeverOffersTheSystemAccount() throws {
        var snapshot = Make.snapshot()
        snapshot.users.append(Make.user("sys", "bije_app", kind: "system"))
        try store.applySnapshot(snapshot, cursor: 5)
        let directory = try store.reader.read { db in try Queries.directory(db, me: Make.me) }
        XCTAssertEqual(directory.map(\.displayName), ["ia", "Tom"])
        let system = UserRecord(Make.user("sys", "bije_app", kind: "system"))
        XCTAssertTrue(system.isSystem)
        XCTAssertFalse(system.isBot)
        XCTAssertFalse(system.isHuman)
        XCTAssertTrue(UserRecord(Make.user("tom")).isHuman)
        XCTAssertFalse(UserRecord(Make.user(BotUser.id, "ia", kind: "bot")).isHuman)
    }

    /// R4: a pending photo carries its local JPEG in the page, and loses it once acknowledged.
    func testPendingImageBytesComeWithThePage() throws {
        try store.applySnapshot(Make.snapshot(messages: [Make.message("s1", in: "g", seq: 1)]), cursor: 5)
        let jpeg = Data([0xFF, 0xD8, 0xFF, 0x01])
        let image = try store.enqueueImage(conversationId: "g", jpeg: jpeg, caption: "", replyToId: nil, authorId: Make.me)
        let text = try store.enqueueText(conversationId: "g", body: "yo", replyToId: nil, authorId: Make.me)
        let rows = try page()
        XCTAssertEqual(rows.map(\.id), ["\(Make.me):\(text)", "\(Make.me):\(image)", "s1"])
        XCTAssertNil(rows[0].pendingImage)
        XCTAssertEqual(rows[1].pendingImage, jpeg)
        XCTAssertNil(rows[2].pendingImage)
        try store.completeOutbox(clientId: image, with: Make.message("s2", in: "g", seq: 2, author: Make.me, body: "",
                                                                     clientId: image))
        XCTAssertNil(try page().first { $0.id == "\(Make.me):\(image)" }?.pendingImage)
    }

    /// The page is served by the (conversationId, seq, localOrder) index, without a sort step.
    func testPageQueriesUseTheMessageIndex() throws {
        try store.reader.read { db in
            for sql in ["SELECT * FROM messages WHERE conversationId = 'g' AND seq IS NULL ORDER BY localOrder DESC LIMIT 5",
                        "SELECT * FROM messages WHERE conversationId = 'g' AND seq IS NOT NULL ORDER BY seq DESC LIMIT 5"] {
                let plan = try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN " + sql).map { $0["detail"] as String }.joined(separator: " | ")
                XCTAssertTrue(plan.contains("messages_by_conversation"), plan)
                XCTAssertFalse(plan.contains("TEMP B-TREE"), plan)
            }
        }
    }

    func testSystemLineInTheListHasNoAuthorPrefix() throws {
        var line = Make.message("s1", in: "g", seq: 2, author: Make.me, body: "Moi a rejoint la conversation")
        line.kind = "system"
        try store.applySnapshot(Make.snapshot(messages: [Make.message("m1", in: "g", seq: 1), line]), cursor: 5)
        let item = try XCTUnwrap(try store.reader.read { db in try Queries.conversationList(db, me: Make.me) }.first)
        let preview = try XCTUnwrap(item.lastMessage)
        XCTAssertFalse(preview.isMine)
        XCTAssertNil(preview.authorName)
        XCTAssertEqual(MessageText.listPreview(preview, isGroup: true), "Moi a rejoint la conversation")
    }
}
