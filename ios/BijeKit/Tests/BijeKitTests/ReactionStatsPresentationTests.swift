@testable import BijeKit
import XCTest

final class ReactionStatsPresentationTests: XCTestCase {
    func testUnknownPersonIsSomeone() {
        XCTAssertEqual(ReactionStats.displayName(nil), "Quelqu'un")
        XCTAssertEqual(ReactionStats.displayName(UserRecord(UserDTO(id: "lea", displayName: "Léa"))), "Léa")
    }

    func testEvolutionAgainstThePreviousPeriod() {
        XCTAssertEqual(ReactionStats.evolution(current: 7, previous: 3), "+4 vs période précédente")
        XCTAssertEqual(ReactionStats.evolution(current: 2, previous: 5), "−3 vs période précédente")
        XCTAssertEqual(ReactionStats.evolution(current: 4, previous: 4), "= période précédente")
        XCTAssertNil(ReactionStats.evolution(current: 4, previous: nil), "no previous period for « Depuis le début »")
    }

    func testStarMessageTextKeepsAPhotoCaption() {
        XCTAssertEqual(ReactionStats.starText(kind: "text", body: "Le gâteau"), "Le gâteau")
        XCTAssertEqual(ReactionStats.starText(kind: "image", body: ""), "📷 Photo")
        XCTAssertEqual(ReactionStats.starText(kind: "image", body: "  "), "📷 Photo")
        XCTAssertEqual(ReactionStats.starText(kind: "image", body: "À la plage"), "📷 À la plage")
    }
}
