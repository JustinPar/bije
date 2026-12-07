import XCTest
@testable import BijeKit

final class SuggestionMenuTests: XCTestCase {
    private let ids = ["ia", "Léa", "Tom"]

    func testAnchorIsWhereTheTriggerStarts() {
        XCTAssertEqual(SuggestionMenuState.anchor(text: "Salut @Lé", query: "Lé"), 6)
        XCTAssertEqual(SuggestionMenuState.anchor(text: "👋 @", query: ""), 2)
        XCTAssertNil(SuggestionMenuState.anchor(text: "Salut", query: nil))
    }

    func testSelectsTheFirstRowAndAgainWhenTheListChanges() {
        var state = SuggestionMenuState()
        XCTAssertEqual(state.selectedIndex(in: ids), 0)
        state.select(2, in: ids)
        XCTAssertEqual(state.selectedIndex(in: ids), 2)
        XCTAssertEqual(state.selectedIndex(in: ["Léa", "Tom"]), 0)
    }

    func testArrowsMoveInALoop() {
        var state = SuggestionMenuState()
        XCTAssertNil(state.handle(.next, ids: ids, anchor: 0))
        XCTAssertEqual(state.selectedIndex(in: ids), 1)
        _ = state.handle(.next, ids: ids, anchor: 0)
        _ = state.handle(.next, ids: ids, anchor: 0)
        XCTAssertEqual(state.selectedIndex(in: ids), 0)
        _ = state.handle(.previous, ids: ids, anchor: 0)
        XCTAssertEqual(state.selectedIndex(in: ids), 2)
    }

    func testCompleteGivesTheSelectedRow() {
        var state = SuggestionMenuState()
        state.select(1, in: ids)
        XCTAssertEqual(state.handle(.complete, ids: ids, anchor: 0), 1)
        XCTAssertNil(state.handle(.complete, ids: [], anchor: 0))
    }

    func testEscapeClosesTheMenuForThisTriggerOnly() {
        var state = SuggestionMenuState()
        XCTAssertNil(state.handle(.dismiss, ids: ids, anchor: 6))
        XCTAssertFalse(state.isOpen(anchor: 6, count: 3))
        // Typing on after the same « @ » keeps it closed.
        state.textChanged(anchor: 6)
        XCTAssertFalse(state.isOpen(anchor: 6, count: 3))
        // Another « @ » further on opens it.
        state.textChanged(anchor: 12)
        XCTAssertTrue(state.isOpen(anchor: 12, count: 3))
    }

    func testADismissalIsForgottenOnceTheTriggerIsGone() {
        var state = SuggestionMenuState()
        _ = state.handle(.dismiss, ids: ids, anchor: 6)
        state.textChanged(anchor: nil)
        state.textChanged(anchor: 6)
        XCTAssertTrue(state.isOpen(anchor: 6, count: 3))
    }

    func testOpenNeedsRowsAndATrigger() {
        let state = SuggestionMenuState()
        XCTAssertFalse(state.isOpen(anchor: nil, count: 3))
        XCTAssertFalse(state.isOpen(anchor: 0, count: 0))
        XCTAssertTrue(state.isOpen(anchor: 0, count: 1))
    }
}
