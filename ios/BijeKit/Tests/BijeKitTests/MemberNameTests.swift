import XCTest
@testable import BijeKit

/// Shared cases of the nicknames (`contract/cases/nicknames.json`, read by the server and every client).
final class MemberNameTests: XCTestCase {
    struct Cases: Decodable {
        struct Display: Decodable {
            let name: String
            let display_name: String
            let nickname: String?
            let title: String?
            let primary: String
            let real: String?
            let text: String
            let member_subtitle: String?
        }
        let display: [Display]
    }

    func testSharedDisplayCases() throws {
        let url = Fixture.directory.deletingLastPathComponent().appendingPathComponent("cases/nicknames.json")
        let cases = try JSONDecoder().decode(Cases.self, from: Data(contentsOf: url)).display
        XCTAssertFalse(cases.isEmpty)
        for item in cases {
            let name = MemberName.of(displayName: item.display_name, nickname: item.nickname, title: item.title)
            XCTAssertEqual(name.primary, item.primary, item.name)
            XCTAssertEqual(name.real, item.real, item.name)
            XCTAssertEqual(name.text, item.text, item.name)
            XCTAssertEqual(name.memberSubtitle, item.member_subtitle, item.name)
        }
    }

    /// Lengths count Unicode scalars, like the server; « @ » is refused before sending.
    func testFormLimitsAndLocalCheck() {
        let family = "👨‍👩‍👧"   // 5 scalars, 1 character
        XCTAssertEqual(NicknameForm.length(family), 5)
        XCTAssertEqual(NicknameForm.limited(String(repeating: "a", count: 30) + family, to: 32), String(repeating: "a", count: 30))
        XCTAssertEqual(NicknameForm.limited("Le Baron", to: 32), "Le Baron")
        XCTAssertEqual(NicknameForm.localError(nickname: "Le @Baron"), "Pas de « @ » dans un surnom.")
        XCTAssertNil(NicknameForm.localError(nickname: "Le Baron"))
        XCTAssertEqual(NicknameForm.errorMessage(for: APIError.http(status: 400, code: "bad_request",
                                                                    message: "nickname already taken")),
                       "Ce surnom est déjà pris dans ce groupe.")
    }

    /// Current members get their nickname; someone who left keeps the real name alone.
    func testConversationNamesResolveCurrentMembersOnly() {
        let rob = MemberRow(member: MemberRecord(MemberDTO(conversationId: "g", userId: "rob", joinedAt: Date(),
                                                           nickname: "Le Baron", title: "Mec incroyable")),
                            user: UserRecord(UserDTO(id: "rob", displayName: "Rob")))
        let names = ConversationNames(members: [rob])
        XCTAssertEqual(names.name("rob", user: nil).text, "Le Baron @Rob")
        XCTAssertEqual(names.name("ana", user: UserRecord(UserDTO(id: "ana", displayName: "Ana"))).text, "Ana")
        XCTAssertEqual(names.name("gone", user: nil, fallback: "Quelqu'un").text, "Quelqu'un")
        XCTAssertEqual(MemberName.of(displayName: "Rob", nickname: "  ", title: "").text, "Rob", "blank is none")
    }
}
