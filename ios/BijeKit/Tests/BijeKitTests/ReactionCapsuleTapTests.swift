import XCTest
@testable import BijeKit

final class ReactionCapsuleTapTests: XCTestCase {
    /// Shared cases of a tap on a reaction capsule (`contract/cases/reaction_capsule_tap.json`, read by
    /// Android and the web too).
    func testSharedCapsuleTapCases() throws {
        struct Case: Decodable {
            struct Message: Decodable { let kind: String; let status: String; let deleted: Bool }
            struct Capsule: Decodable { let emoji: String; let mine: Bool }
            struct Expect: Decodable, Equatable { let removes: Bool }
            let name: String
            let message: Message
            let capsule: Capsule
            let expect: Expect?
        }
        let url = Fixture.directory.deletingLastPathComponent().appendingPathComponent("cases/reaction_capsule_tap.json")
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: url))
        XCTAssertFalse(cases.isEmpty)
        for item in cases {
            let message: MessageRecord
            if item.message.status == "sent" {
                message = MessageRecord(MessageDTO(id: "m1", conversationId: "c", seq: 3, authorId: "lea",
                                                   kind: item.message.kind, body: "Salut", mediaId: nil, replyToId: nil,
                                                   clientId: nil, createdAt: Date(),
                                                   deletedAt: item.message.deleted ? Date() : nil))
            } else {
                var pending = MessageRecord(pendingClientId: "abc", conversationId: "c", authorId: "me",
                                            kind: item.message.kind, body: "Salut", replyToId: nil, createdAt: Date(),
                                            localOrder: 1)
                if item.message.status == "failed" { pending.status = .failed }
                message = pending
            }
            let capsule = ReactionSummary(emoji: item.capsule.emoji,
                                          reactors: [Reactor(userId: item.capsule.mine ? "me" : "tom", reactedAt: Date())],
                                          includesMe: item.capsule.mine)
            let row = MessageRow(message: message, author: nil, isMine: false, reply: nil, reactions: [capsule],
                                 receipt: nil, pendingImage: nil)
            XCTAssertEqual(capsule.tapRemoves(on: row).map(Case.Expect.init(removes:)), item.expect, item.name)
        }
    }
}
