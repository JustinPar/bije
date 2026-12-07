import XCTest
@testable import BijeKit

final class BubbleSwipeTests: XCTestCase {
    private let both: Set<BubbleSwipe.Direction> = [.right, .left]

    func testDirectionIsUndecidedUntilTheFingerMovedEnough() {
        XCTAssertNil(BubbleSwipe.decision(dx: 8, dy: 0, allowed: both))
        XCTAssertNil(BubbleSwipe.decision(dx: -8, dy: 0, allowed: both))
        XCTAssertNil(BubbleSwipe.decision(dx: 0, dy: -9, allowed: both))
    }

    func testOnlyAMostlyHorizontalStartInAnAllowedDirectionBegins() {
        XCTAssertEqual(BubbleSwipe.decision(dx: 14, dy: 3, allowed: both), .swiping(.right))
        XCTAssertEqual(BubbleSwipe.decision(dx: 14, dy: -6, allowed: both), .swiping(.right))
        XCTAssertEqual(BubbleSwipe.decision(dx: -14, dy: 3, allowed: both), .swiping(.left))
        XCTAssertEqual(BubbleSwipe.decision(dx: 3, dy: 14, allowed: both), .rejected, "vertical scroll")
        XCTAssertEqual(BubbleSwipe.decision(dx: 10, dy: -10, allowed: both), .rejected, "diagonal is not horizontal enough")
        XCTAssertEqual(BubbleSwipe.decision(dx: -10, dy: 10, allowed: both), .rejected, "diagonal is not horizontal enough")
        XCTAssertEqual(BubbleSwipe.decision(dx: -14, dy: 0, allowed: [.right]), .rejected, "no action to the left")
        XCTAssertEqual(BubbleSwipe.decision(dx: 14, dy: 0, allowed: [.left]), .rejected, "no action to the right")
        XCTAssertEqual(BubbleSwipe.decision(dx: 14, dy: 0, allowed: []), .rejected)
    }

    func testHorizontalDirectionRuleSharedWithTheUIKitPan() {
        XCTAssertEqual(BubbleSwipe.horizontalDirection(dx: 5, dy: 1), .right)
        XCTAssertEqual(BubbleSwipe.horizontalDirection(dx: 300, dy: -200), .right, "a velocity counts the same")
        XCTAssertEqual(BubbleSwipe.horizontalDirection(dx: -5, dy: 1), .left)
        XCTAssertEqual(BubbleSwipe.horizontalDirection(dx: -300, dy: 200), .left)
        XCTAssertNil(BubbleSwipe.horizontalDirection(dx: 4, dy: 4), "diagonal")
        XCTAssertNil(BubbleSwipe.horizontalDirection(dx: -4, dy: -4), "diagonal")
        XCTAssertNil(BubbleSwipe.horizontalDirection(dx: 0, dy: 0))
    }

    func testStartDistanceIsRemovedAlongTheMovement() {
        let still = BubbleSwipe.removingStartDistance(dx: 24, dy: 0, distance: 24)
        XCTAssertEqual(still.dx, 0, accuracy: 0.001, "no jump when the drag gesture starts")
        XCTAssertEqual(still.dy, 0, accuracy: 0.001)
        let moved = BubbleSwipe.removingStartDistance(dx: 30, dy: 40, distance: 25)
        XCTAssertEqual(moved.dx, 15, accuracy: 0.001, "direction kept, length 50 -> 25")
        XCTAssertEqual(moved.dy, 20, accuracy: 0.001)
        let left = BubbleSwipe.removingStartDistance(dx: -30, dy: 40, distance: 25)
        XCTAssertEqual(left.dx, -15, accuracy: 0.001)
        let short = BubbleSwipe.removingStartDistance(dx: 3, dy: 0, distance: 24)
        XCTAssertEqual(short.dx, 0)
        XCTAssertEqual(short.dy, 0)
    }

    func testOffsetFollowsTheFingerThenResistsUpToTheMaximum() {
        XCTAssertEqual(BubbleSwipe.offset(for: -30), 0)
        XCTAssertEqual(BubbleSwipe.offset(for: 0), 0)
        XCTAssertEqual(BubbleSwipe.offset(for: 30), 30)
        XCTAssertEqual(BubbleSwipe.offset(for: BubbleSwipe.threshold), BubbleSwipe.threshold)
        let beyond = BubbleSwipe.offset(for: 90)
        XCTAssertGreaterThan(beyond, BubbleSwipe.threshold)
        XCTAssertLessThan(beyond, 90, "rubber band past the threshold")
        XCTAssertLessThanOrEqual(BubbleSwipe.offset(for: 2_000), BubbleSwipe.maxOffset)
        XCTAssertGreaterThan(BubbleSwipe.offset(for: 2_000), BubbleSwipe.maxOffset - 1)
        XCTAssertGreaterThan(BubbleSwipe.offset(for: 120), BubbleSwipe.offset(for: 100), "keeps moving with the finger")
    }

    func testLeftwardOffsetMirrorsTheRightwardOne() {
        XCTAssertEqual(BubbleSwipe.offset(for: 30, direction: .left), 0, "never towards the other side")
        XCTAssertEqual(BubbleSwipe.offset(for: 0, direction: .left), 0)
        XCTAssertEqual(BubbleSwipe.offset(for: -30, direction: .left), -30)
        for translation: CGFloat in [10, 50, 90, 2_000] {
            XCTAssertEqual(BubbleSwipe.offset(for: -translation, direction: .left),
                           -BubbleSwipe.offset(for: translation, direction: .right), accuracy: 0.001)
        }
        XCTAssertGreaterThanOrEqual(BubbleSwipe.offset(for: -2_000, direction: .left), -BubbleSwipe.maxOffset)
    }

    func testThreshold() {
        XCTAssertFalse(BubbleSwipe.crossedThreshold(BubbleSwipe.threshold - 1))
        XCTAssertTrue(BubbleSwipe.crossedThreshold(BubbleSwipe.threshold))
    }

    func testIconProgressGrowsWithTheOffsetEitherWay() {
        XCTAssertEqual(BubbleSwipe.iconProgress(for: 0), 0)
        XCTAssertEqual(BubbleSwipe.iconProgress(for: BubbleSwipe.threshold / 2), 0.5, accuracy: 0.001)
        XCTAssertEqual(BubbleSwipe.iconProgress(for: -BubbleSwipe.threshold / 2), 0.5, accuracy: 0.001)
        XCTAssertEqual(BubbleSwipe.iconProgress(for: BubbleSwipe.threshold), 1)
        XCTAssertEqual(BubbleSwipe.iconProgress(for: BubbleSwipe.maxOffset), 1)
        XCTAssertEqual(BubbleSwipe.iconProgress(for: -BubbleSwipe.maxOffset), 1)
    }

    func testAHorizontalSwipeRightPastTheThresholdReplies() {
        var swipe = BubbleSwipe()
        XCTAssertFalse(swipe.update(dx: 6, dy: 1, allowed: both))
        XCTAssertEqual(swipe.offset, 0, "undecided: the bubble does not move yet")
        XCTAssertFalse(swipe.update(dx: 20, dy: 2, allowed: both))
        XCTAssertEqual(swipe.offset, 20)
        XCTAssertEqual(swipe.direction, .right)
        XCTAssertTrue(swipe.update(dx: 55, dy: 4, allowed: both), "crossing the threshold asks for the haptic")
        XCTAssertFalse(swipe.update(dx: 70, dy: 4, allowed: both), "only once")
        XCTAssertTrue(swipe.isArmed)
        XCTAssertEqual(swipe.end(), .right)
        XCTAssertEqual(swipe, BubbleSwipe(), "back to rest")
    }

    func testAHorizontalSwipeLeftPastTheThresholdShowsWhoRead() {
        var swipe = BubbleSwipe()
        XCTAssertFalse(swipe.update(dx: -6, dy: 1, allowed: both))
        XCTAssertEqual(swipe.offset, 0)
        XCTAssertFalse(swipe.update(dx: -20, dy: 2, allowed: both))
        XCTAssertEqual(swipe.offset, -20, "the bubble moves left")
        XCTAssertEqual(swipe.direction, .left)
        XCTAssertTrue(swipe.update(dx: -55, dy: 4, allowed: both), "crossing the threshold asks for the haptic")
        XCTAssertFalse(swipe.update(dx: -70, dy: 4, allowed: both), "only once")
        XCTAssertEqual(swipe.end(), .left)
        XCTAssertEqual(swipe, BubbleSwipe(), "back to rest")
    }

    func testComingBackBelowTheThresholdCancelsAndCanArmAgain() {
        var swipe = BubbleSwipe()
        _ = swipe.update(dx: 20, dy: 0, allowed: both)
        XCTAssertTrue(swipe.update(dx: 60, dy: 0, allowed: both))
        XCTAssertFalse(swipe.update(dx: 30, dy: 0, allowed: both))
        XCTAssertFalse(swipe.isArmed)
        XCTAssertTrue(swipe.update(dx: 52, dy: 0, allowed: both), "crossing again gives the haptic again")
        _ = swipe.update(dx: 40, dy: 0, allowed: both)
        XCTAssertNil(swipe.end(), "released before the threshold: nothing runs")
    }

    func testCrossingBackPastTheStartNeverRunsTheOtherAction() {
        var swipe = BubbleSwipe()
        _ = swipe.update(dx: -20, dy: 0, allowed: both)
        XCTAssertTrue(swipe.update(dx: -60, dy: 0, allowed: both))
        XCTAssertFalse(swipe.update(dx: 80, dy: 0, allowed: both), "the direction stays decided")
        XCTAssertEqual(swipe.offset, 0, "the bubble stops at its place")
        XCTAssertFalse(swipe.isArmed)
        XCTAssertNil(swipe.end())
    }

    func testAVerticalScrollNeverMovesTheBubble() {
        var swipe = BubbleSwipe()
        XCTAssertFalse(swipe.update(dx: 2, dy: 15, allowed: both))
        XCTAssertFalse(swipe.update(dx: 80, dy: 40, allowed: both), "rejected for the whole gesture")
        XCTAssertFalse(swipe.update(dx: -80, dy: 40, allowed: both))
        XCTAssertEqual(swipe.offset, 0)
        XCTAssertNil(swipe.end())
    }

    func testADirectionWithoutActionDoesNothing() {
        var swipe = BubbleSwipe()
        XCTAssertFalse(swipe.update(dx: -20, dy: 0, allowed: [.right]))
        XCTAssertFalse(swipe.update(dx: 60, dy: 0, allowed: [.right]), "rejected for the whole gesture")
        XCTAssertEqual(swipe.offset, 0)
        XCTAssertNil(swipe.end())
    }
}
