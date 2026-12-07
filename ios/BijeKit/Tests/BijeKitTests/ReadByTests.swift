import XCTest
@testable import BijeKit

final class ReadByTests: XCTestCase {
    /// Shared cases of « Qui a lu » (`contract/cases/read_by.json`, read by every client).
    func testSharedReadByCases() throws {
        struct Case: Decodable {
            struct Message: Decodable { let author_id: String; let seq: Int64; let created_at: String }
            struct Member: Decodable {
                let user_id: String
                let display_name: String
                let kind: String
                let last_read_seq: Int64
                let joined_at: String
            }
            let name: String
            let me: String
            let message: Message
            let members: [Member]
            let read: [String]
            let unread: [String]
        }
        let url = Fixture.directory.deletingLastPathComponent().appendingPathComponent("cases/read_by.json")
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: url))
        XCTAssertFalse(cases.isEmpty)
        for item in cases {
            let sentAt = try XCTUnwrap(Timestamp.parse(item.message.created_at), item.name)
            let message = MessageRecord(MessageDTO(id: "m", conversationId: "g", seq: item.message.seq,
                                                   authorId: item.message.author_id, body: "", createdAt: sentAt))
            let members = try item.members.map { member in
                MemberRow(member: MemberRecord(MemberDTO(conversationId: "g", userId: member.user_id,
                                                         joinedAt: try XCTUnwrap(Timestamp.parse(member.joined_at), item.name),
                                                         lastReadSeq: member.last_read_seq)),
                          user: UserRecord(UserDTO(id: member.user_id, displayName: member.display_name, kind: member.kind)))
            }
            let readBy = ReadBy.of(message, members: members, me: item.me)
            XCTAssertEqual(readBy.read.map(\.id), item.read, item.name)
            XCTAssertEqual(readBy.unread.map(\.id), item.unread, item.name)
        }
    }

    func testAMessageNotAcknowledgedHasNoAudience() {
        var message = MessageRecord(MessageDTO(id: "m", conversationId: "g", seq: 1, authorId: Make.me, body: "",
                                               createdAt: Make.t0.addingTimeInterval(60)))
        message.seq = nil
        let tom = MemberRow(member: MemberRecord(Make.member("g", "tom", lastReadSeq: 5)), user: UserRecord(Make.user("tom")))
        XCTAssertEqual(ReadBy.of(message, members: [tom], me: Make.me), ReadBy())
    }

    /// Like the web and Android: only a known AI is left out.
    func testAMemberWhoseUserIsNotKnownYetCountsAsAHuman() {
        let message = MessageRecord(Make.message("m", in: "g", seq: 1))
        let unknown = MemberRow(member: MemberRecord(Make.member("g", "ghost", lastReadSeq: 5)), user: nil)
        XCTAssertEqual(ReadBy.of(message, members: [unknown], me: Make.me).read.map(\.id), ["ghost"])
    }

    func testTheReceiptIsTheReadersOutOfTheAudience() {
        let rows = ["lea": 3, "tom": 1, "zoe": 2].map { id, lastRead in
            MemberRow(member: MemberRecord(Make.member("g", id, lastReadSeq: Int64(lastRead))), user: UserRecord(Make.user(id)))
        }
        let readBy = ReadBy.of(MessageRecord(Make.message("m", in: "g", seq: 2, author: Make.me)), members: rows, me: Make.me)
        XCTAssertEqual(readBy.read.map(\.id), ["lea", "zoe"])
        XCTAssertEqual(ReadReceipt(readBy), ReadReceipt(readers: 2, audience: 3))
    }
}
