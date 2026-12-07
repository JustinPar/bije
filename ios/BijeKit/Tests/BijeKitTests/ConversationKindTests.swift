import XCTest
@testable import BijeKit

/// The discussion of a Bijou (#228): a group with an agenda icon, whose name, description, photo, visibility and new
/// members' role come from the Bijou.
final class ConversationKindTests: XCTestCase {
    func testBijouDiscussionHasCalendarIcon() {
        let kind = ConversationKind(kind: "group", visibility: "private", bijouId: "b1")
        XCTAssertEqual(kind, .bijou)
        XCTAssertEqual(kind.systemImage, "calendar")
        XCTAssertEqual(kind.accessibilityLabel, "discussion d'un Bijou")
        XCTAssertTrue(kind.isGroup)
        // Never public in the list, even for a public Bijou.
        XCTAssertEqual(ConversationKind(kind: "group", visibility: "public", bijouId: "b1"), .bijou)
        XCTAssertEqual(ConversationKind(kind: "group", visibility: "private"), .privateGroup)
        XCTAssertEqual(ConversationKind(kind: "direct", visibility: "private", bijouId: nil), .direct)
    }

    func testRecordAndShareTargetsKeepTheKind() throws {
        var dto = Make.conversation("g")
        dto.bijouId = "b1"
        XCTAssertEqual(ConversationRecord(dto).conversationKind, .bijou)
        let target = ShareTargets.Conversation(id: "g", kind: .bijou, title: "Bière", avatarMediaId: nil)
        let decoded = try JSONDecoder().decode(ShareTargets.Conversation.self, from: JSONEncoder().encode(target))
        XCTAssertEqual(decoded.conversationKind, .bijou)
    }

    func testDetailsOfBijouDiscussionAreNotEditable() throws {
        let details = try makeDetails(bijouId: "b1", owner: Make.me)
        XCTAssertEqual(details.bijouId, "b1")
        XCTAssertTrue(details.amAdmin)
        XCTAssertFalse(details.canEditGroup, "name, photo and description come from the Bijou")
        XCTAssertFalse(details.canChangeVisibility)
        XCTAssertTrue(details.canManageAi, "the AI memory stays the admins'")
        XCTAssertFalse(details.canLeave, "the owner cancels instead")
        XCTAssertFalse(details.leaveNeedsNewOwner)
        let ai = try XCTUnwrap(details.members.first { $0.isBot })
        XCTAssertEqual(details.actions(for: ai), [MemberAction](), "the AI cannot be removed from a Bijou's discussion")
        let tom = try XCTUnwrap(details.members.first { $0.id == "tom" })
        XCTAssertTrue(details.actions(for: tom).contains(.remove), "removing a guest uninvites them")

        let guest = try makeDetails(bijouId: "b1", owner: "tom")
        XCTAssertTrue(guest.canLeave, "leaving is answering « Non »")

        let group = try makeDetails(bijouId: nil, owner: Make.me)
        XCTAssertNil(group.bijouId)
        XCTAssertTrue(group.canEditGroup)
        XCTAssertTrue(group.canLeave)
        XCTAssertEqual(group.actions(for: try XCTUnwrap(group.members.first { $0.isBot })), [MemberAction.remove])
    }

    private func makeDetails(bijouId: String?, owner: String) throws -> ConversationDetails {
        let store = try Store.inMemory()
        var conversation = Make.conversation("g")
        conversation.bijouId = bijouId
        conversation.ownerUserId = owner
        conversation.newMemberRole = "member"
        try store.applySnapshot(Snapshot(
            users: [Make.user(Make.me, "Moi"), Make.user("tom", "Tom"), Make.user(BotUser.id, "ia", kind: "bot")],
            conversations: [conversation],
            members: [Make.member("g", Make.me, role: "admin"), Make.member("g", "tom", role: owner == "tom" ? "admin" : "member"),
                      Make.member("g", BotUser.id)]),
            cursor: 5)
        return try XCTUnwrap(try store.reader.read { db in try Queries.conversationDetails(db, conversationId: "g", me: Make.me) })
    }
}
