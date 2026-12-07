import XCTest
@testable import BijeKit

final class DoubleTapReactionTests: XCTestCase {
    /// Shared cases of the double tap (#131, `contract/cases/double_tap.json`, read by Android too).
    func testSharedDoubleTapCases() throws {
        struct Case: Decodable {
            struct Message: Decodable { let kind: String; let status: String; let deleted: Bool }
            struct Expect: Decodable, Equatable { let emoji: String; let removes: Bool }
            let name: String
            let message: Message
            let quick: [String]
            let mine: [String]
            let expect: Expect?
        }
        let url = Fixture.directory.deletingLastPathComponent().appendingPathComponent("cases/double_tap.json")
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
            let reactions = item.mine.map { ReactionSummary(emoji: $0, reactors: [], includesMe: true) }
                + [ReactionSummary(emoji: "😂", reactors: [], includesMe: false)]
            let row = MessageRow(message: message, author: nil, isMine: false, reply: nil, reactions: reactions,
                                 receipt: nil, pendingImage: nil)
            let got = QuickReactions.bubbleReaction(on: row, quick: item.quick)
            XCTAssertEqual(got.map { Case.Expect(emoji: $0.emoji, removes: $0.removes) }, item.expect, item.name)
        }
    }
}
