import XCTest
@testable import BijeKit

/// At most 3 animated bubbles play (#13): those on screen, the newest first.
final class AnimatedSlotsTests: XCTestCase {
    func testTheThreeNewestOnScreenPlay() {
        var slots = AnimatedSlots()
        for seq in 1...5 { slots.show("m\(seq)", order: AnimatedSlots.order(seq: Int64(seq), localOrder: 0)) }
        XCTAssertEqual(slots.playing, ["m5", "m4", "m3"])
        slots.hide("m5")
        XCTAssertEqual(slots.playing, ["m4", "m3", "m2"], "a freed place goes to the next newest")
        slots.show("pending", order: AnimatedSlots.order(seq: nil, localOrder: 1))
        XCTAssertEqual(slots.playing, ["pending", "m4", "m3"], "a send under way is the newest")
        slots.show("m4", order: AnimatedSlots.order(seq: 4, localOrder: 0))
        XCTAssertEqual(slots.playing.count, 3, "shown twice counts once")
    }

    func testTheBubbleSizeComesFromTheImage() {
        XCTAssertEqual(BubbleImageSize.fitted(width: 220, height: 124), CGSize(width: 220, height: 124))
        let wide = BubbleImageSize.fitted(width: 498, height: 280)!
        XCTAssertEqual(wide.width, 240, accuracy: 0.001)
        XCTAssertEqual(wide.height, 134.94, accuracy: 0.01)
        XCTAssertEqual(BubbleImageSize.fitted(width: 1000, height: 4000), CGSize(width: 120, height: 320))
        XCTAssertEqual(BubbleImageSize.fitted(width: 50, height: 50), CGSize(width: 120, height: 120))
        XCTAssertNil(BubbleImageSize.fitted(width: 0, height: 10))
    }
}
