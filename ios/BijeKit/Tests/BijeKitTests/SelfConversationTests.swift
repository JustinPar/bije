import XCTest
@testable import BijeKit

/// « Toi », the conversation with oneself (spec docs/superpowers/specs/2026-10-24-self-conversation-design.md).
final class SelfConversationTests: XCTestCase {
    private struct Cases: Decodable {
        struct IsSelf: Decodable {
            let kind: String
            let members: [String]
            let isSelf: Bool
            enum CodingKeys: String, CodingKey { case kind, members, isSelf = "is_self" }
        }
        let me: String
        let title: String
        let newConversationSubtitle: String
        let isSelf: [IsSelf]
        enum CodingKeys: String, CodingKey {
            case me, title, newConversationSubtitle = "new_conversation_subtitle", isSelf = "is_self"
        }
    }

    private func cases() throws -> Cases {
        let url = Fixture.directory.deletingLastPathComponent().appendingPathComponent("cases/self_conversation.json")
        return try JSONDecoder().decode(Cases.self, from: Data(contentsOf: url))
    }

    /// Shared cases (`contract/cases/self_conversation.json`, read by the server and every client).
    func testSharedCases() throws {
        let shared = try cases()
        XCTAssertEqual(SelfConversation.title, shared.title)
        XCTAssertEqual(SelfConversation.newConversationSubtitle, shared.newConversationSubtitle)
        XCTAssertFalse(shared.isSelf.isEmpty)
        for item in shared.isSelf {
            XCTAssertEqual(SelfConversation.isSelf(kind: item.kind, memberIds: item.members, me: shared.me), item.isSelf,
                           "\(item.kind) \(item.members)")
        }
    }

    /// The list, the details (header) and the share targets: « Toi » with my photo, not « Conversation ».
    func testToiIsTitledWithMyOwnPhoto() throws {
        let store = try Store.inMemory()
        var snapshot = Make.snapshot()
        snapshot.users[0].avatarMediaId = "my-photo"
        snapshot.conversations.append(Make.conversation("toi", kind: "direct"))
        snapshot.members.append(Make.member("toi", Make.me))
        try store.applySnapshot(snapshot, cursor: 5)

        let items = try store.reader.read { db in try Queries.conversationList(db, me: Make.me, now: Make.t0) }
        let item = try XCTUnwrap(items.first { $0.id == "toi" })
        XCTAssertEqual(item.title, "Toi")
        XCTAssertEqual(item.avatarMediaId, "my-photo")
        XCTAssertEqual(item.kind, .direct)

        let details = try XCTUnwrap(try store.reader.read { db in
            try Queries.conversationDetails(db, conversationId: "toi", me: Make.me)
        })
        XCTAssertEqual(details.title, "Toi")
        XCTAssertEqual(details.avatarMediaId, "my-photo")
        XCTAssertTrue(details.isSelf)
        XCTAssertEqual(details.directPerson?.id, Make.me, "the header's photo is mine")

        let group = try XCTUnwrap(try store.reader.read { db in
            try Queries.conversationDetails(db, conversationId: "g", me: Make.me)
        })
        XCTAssertFalse(group.isSelf)
    }

    func testADirectConversationWithSomeoneElseIsNotToi() throws {
        let store = try Store.inMemory()
        var snapshot = Make.snapshot()
        snapshot.conversations.append(Make.conversation("d", kind: "direct"))
        snapshot.members += [Make.member("d", Make.me), Make.member("d", "tom")]
        try store.applySnapshot(snapshot, cursor: 5)
        let details = try XCTUnwrap(try store.reader.read { db in
            try Queries.conversationDetails(db, conversationId: "d", me: Make.me)
        })
        XCTAssertEqual(details.title, "Tom")
        XCTAssertFalse(details.isSelf)
        XCTAssertEqual(details.directPerson?.id, "tom")
    }
}
