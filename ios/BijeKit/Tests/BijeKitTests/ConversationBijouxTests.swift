import XCTest
@testable import BijeKit

/// The « Bijoux » section of a conversation's Infos (spec 2026-11-20-conversation-bijoux-design.md): 3 rows at most in
/// the server's order, then « Voir les N Bijoux »; hidden while nothing came and when the list is empty.
final class ConversationBijouxTests: XCTestCase {
    private func bijoux(_ count: Int) -> [BijouDTO] {
        (0..<count).map { index in
            BijouDTO(id: "b\(index)", conversationId: "d\(index)", originConversationId: "g", ownerId: "tom",
                     organizerIds: ["tom"], title: "Bijou \(index)",
                     startsAt: Date(timeIntervalSince1970: 1_790_000_000 + TimeInterval(index * 3600)),
                     visibility: .public_, counts: BijouCounts(going: 1, maybe: 0, invited: 0), responses: [],
                     myStatus: nil, createdAt: Date(timeIntervalSince1970: 1_790_000_000),
                     updatedAt: Date(timeIntervalSince1970: 1_790_000_000))
        }
    }

    func testTheSectionIsHiddenUntilSomethingCame() {
        XCTAssertNil(ConversationBijoux.section(nil), "nothing received yet")
        XCTAssertNil(ConversationBijoux.section([]), "an empty list")
    }

    func testUpToThreeRowsWithoutTheLastLine() {
        for count in 1...3 {
            let section = ConversationBijoux.section(bijoux(count))
            XCTAssertEqual(section?.rows.map(\.id), bijoux(count).map(\.id))
            XCTAssertNil(section?.seeAll, "\(count) Bijoux: all shown")
        }
    }

    func testPastThreeTheFirstThreeThenSeeAll() {
        let section = ConversationBijoux.section(bijoux(7))
        XCTAssertEqual(section?.rows.map(\.id), ["b0", "b1", "b2"], "the server's order")
        XCTAssertEqual(section?.seeAll, "Voir les 7 Bijoux")
        XCTAssertEqual(ConversationBijoux.section(bijoux(4))?.seeAll, "Voir les 4 Bijoux")
        XCTAssertEqual(ConversationBijoux.title, "Bijoux")
    }

    func testOnlyAShownBijouReloadsTheSection() {
        let shown = bijoux(2)
        XCTAssertFalse(ConversationBijoux.shownChanged(shown, from: [:], to: [:]))
        XCTAssertFalse(ConversationBijoux.shownChanged(shown, from: ["b0": 1], to: ["b0": 1, "b9": 4]), "not shown")
        XCTAssertTrue(ConversationBijoux.shownChanged(shown, from: [:], to: ["b1": 1]))
        XCTAssertTrue(ConversationBijoux.shownChanged(shown, from: ["b0": 1, "b9": 4], to: ["b0": 2, "b9": 4]))
    }
}
