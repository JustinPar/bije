import CoreGraphics
import XCTest
@testable import BijeKit

/// Where the long-press overlay puts the message, the reaction bar and the action card. The content
/// area is the visible message list (iPhone 16 Pro sizes): below the header and banners (y 140),
/// above the composer (y 740).
final class ReactionOverlayLayoutTests: XCTestCase {
    private let screenHeight: CGFloat = 852
    private let content = CGRect(x: 0, y: 140, width: 393, height: 600)
    private let bar = CGSize(width: 334, height: 58)
    private let card = CGSize(width: 250, height: 180)

    private func layout(_ bubble: CGRect, isMine: Bool, card: CGSize? = nil) -> ReactionOverlayLayout.Result {
        ReactionOverlayLayout.layout(content: content, screenHeight: screenHeight, bubble: bubble,
                                     barSize: bar, cardSize: card ?? self.card, isMine: isMine)
    }

    func testIncomingMessageInTheMiddle() {
        let bubble = CGRect(x: 48, y: 400, width: 200, height: 60)
        let result = layout(bubble, isMine: false)
        XCTAssertEqual(result.bubble, bubble, "drawn where it was, same size")
        XCTAssertFalse(result.isTruncated)
        XCTAssertEqual(result.bar.origin, CGPoint(x: 48, y: 400 - 8 - 58), "above, leading edges aligned")
        XCTAssertEqual(result.card.origin, CGPoint(x: 48, y: 468), "below, leading edges aligned")
    }

    func testMessageAtTheTopOfTheListPutsTheBarBelow() {
        let bubble = CGRect(x: 233, y: 160, width: 148, height: 44)
        let result = layout(bubble, isMine: true)
        XCTAssertEqual(result.bubble, bubble, "fully visible: not moved")
        XCTAssertEqual(result.bar.minY, bubble.maxY + 8, "no room above: the bar goes below")
        XCTAssertEqual(result.card.minY, result.bar.maxY + 8, "the card follows the bar")
        XCTAssertEqual(result.bar.maxX, bubble.maxX, "mine: trailing edges aligned")
        XCTAssertEqual(result.card.maxX, bubble.maxX)
    }

    func testMessagePartlyUnderTheHeaderSlidesDownIntoTheList() {
        let bubble = CGRect(x: 183, y: 100, width: 207, height: 97)
        let result = layout(bubble, isMine: true)
        XCTAssertEqual(result.bubble.minY, content.minY + 8, "slid down under the header")
        XCTAssertEqual(result.bubble.size, bubble.size)
        XCTAssertEqual(result.bubble.minX, bubble.minX)
        XCTAssertGreaterThanOrEqual(result.bar.minY, content.minY, "nothing over the header")
        XCTAssertLessThanOrEqual(result.card.maxY, content.maxY, "nothing over the composer")
    }

    func testMessageAtTheVeryBottomPutsTheCardAboveNeverOverTheComposer() {
        let bubble = CGRect(x: 48, y: 670, width: 200, height: 60)
        let result = layout(bubble, isMine: false)
        XCTAssertEqual(result.bubble, bubble)
        XCTAssertEqual(result.bar.maxY, bubble.minY - 8, "the bar stays against the message")
        XCTAssertEqual(result.card.maxY, result.bar.minY - 8, "no room below: the card goes above the bar")
        XCTAssertLessThanOrEqual(max(result.card.maxY, result.bubble.maxY), content.maxY)
    }

    func testMessagePartlyUnderTheComposerSlidesUp() {
        let bubble = CGRect(x: 48, y: 700, width: 200, height: 80)
        let result = layout(bubble, isMine: false)
        XCTAssertEqual(result.bubble.maxY, content.maxY - 8, "slid up above the composer")
        XCTAssertLessThanOrEqual(result.card.maxY, content.maxY)
        XCTAssertGreaterThanOrEqual(min(result.card.minY, result.bar.minY), content.minY)
    }

    func testWideBubblesKeepTheBarAndCardOnScreen() {
        let incoming = layout(CGRect(x: 76, y: 400, width: 290, height: 60), isMine: false)
        XCTAssertEqual(incoming.bar.maxX, 393 - 8, "clamped to the trailing margin")
        XCTAssertEqual(incoming.card.minX, 76, "the card still fits at the leading edge")
        let mine = layout(CGRect(x: 300, y: 400, width: 81, height: 40), isMine: true)
        XCTAssertEqual(mine.bar.minX, 300 + 81 - 334, "trailing edge aligned")
        let narrowMine = layout(CGRect(x: 12, y: 400, width: 40, height: 40), isMine: true)
        XCTAssertEqual(narrowMine.bar.minX, 8, "clamped to the leading margin")
        XCTAssertEqual(narrowMine.card.minX, 8)
    }

    func testTallMessageIsTruncatedAndKeptInTheList() {
        let bubble = CGRect(x: 48, y: -300, width: 300, height: 1200)
        let result = layout(bubble, isMine: false)
        XCTAssertTrue(result.isTruncated)
        // 40 % of the screen (340.8) is more than the list leaves beside the bar and card (600 − 16 − 16 − 58 − 180).
        XCTAssertEqual(result.bubble.height, 330, accuracy: 0.001)
        XCTAssertEqual(result.bubble.width, 300)
        XCTAssertEqual(result.bubble.minY, content.minY + 8, "its top was off screen: slid to the top of the list")
        XCTAssertEqual(result.bar.minY, result.bubble.maxY + 8, "no room above: bar below")
        XCTAssertLessThanOrEqual(result.card.maxY, content.maxY)
    }

    func testTruncationAlsoLeavesRoomForTheBarAndCard() {
        let small = CGRect(x: 0, y: 140, width: 393, height: 420)
        let result = ReactionOverlayLayout.layout(content: small, screenHeight: 852,
                                                  bubble: CGRect(x: 48, y: 150, width: 300, height: 800),
                                                  barSize: bar, cardSize: card, isMine: false)
        XCTAssertTrue(result.isTruncated)
        XCTAssertGreaterThanOrEqual(result.bar.minY, small.minY)
        XCTAssertGreaterThanOrEqual(result.card.minY, small.minY)
        XCTAssertLessThanOrEqual(max(result.card.maxY, result.bar.maxY, result.bubble.maxY), small.maxY)
    }

    /// A list squeezed to ~300 pt (keyboard up, landscape-like): the card gets shorter (it scrolls)
    /// rather than covering the composer or the header.
    func testTinyListShortensTheCardInsteadOfOverflowing() {
        let tiny = CGRect(x: 0, y: 140, width: 393, height: 300)
        let result = ReactionOverlayLayout.layout(content: tiny, screenHeight: 852,
                                                  bubble: CGRect(x: 48, y: 300, width: 200, height: 120),
                                                  barSize: bar, cardSize: card, isMine: false)
        XCTAssertTrue(result.isTruncated)
        XCTAssertLessThan(result.card.height, card.height, "the card is shortened")
        XCTAssertGreaterThanOrEqual(result.card.height, 44, "at least one row stays visible")
        for rect in [result.bubble, result.bar, result.card] {
            XCTAssertGreaterThanOrEqual(rect.minY, tiny.minY, "\(rect) under the header")
            XCTAssertLessThanOrEqual(rect.maxY, tiny.maxY, "\(rect) over the composer")
        }
        XCTAssertEqual(result.card.width, card.width)
    }

    func testNothingFitsAroundTheMessageSoTheGroupMovesLeast() {
        let tallCard = CGSize(width: 250, height: 400)
        let result = layout(CGRect(x: 48, y: 250, width: 200, height: 100), isMine: false, card: tallCard)
        XCTAssertGreaterThanOrEqual(min(result.bar.minY, result.card.minY), content.minY)
        XCTAssertLessThanOrEqual(max(result.card.maxY, result.bubble.maxY), content.maxY)
        XCTAssertGreaterThanOrEqual(result.card.minY, result.bubble.maxY, "card below the message: the smaller move")
        XCTAssertLessThan(abs(result.bubble.minY - 250), 40, "the message moves only as much as needed")
    }

    /// The 6 emojis and « + » always fit side by side, never in a scroll.
    func testBarFitsOnTheSmallestIPhone() {
        let small = ReactionOverlayLayout.barMetrics(screenWidth: 320, itemCount: 7)
        XCTAssertLessThanOrEqual(small.size.width, 320 - 2 * ReactionOverlayLayout.margin)
        XCTAssertLessThan(small.itemSide, ReactionOverlayLayout.preferredItemSide)
        XCTAssertEqual(small.emojiSize / small.itemSide, ReactionOverlayLayout.preferredEmojiSize / ReactionOverlayLayout.preferredItemSide,
                       accuracy: 0.001, "the emoji shrinks with its target")
        let regular = ReactionOverlayLayout.barMetrics(screenWidth: 393, itemCount: 7)
        XCTAssertEqual(regular.itemSide, ReactionOverlayLayout.preferredItemSide)
        XCTAssertEqual(regular.emojiSize, ReactionOverlayLayout.preferredEmojiSize)
        XCTAssertLessThanOrEqual(regular.size.width, 393 - 2 * ReactionOverlayLayout.margin)
        XCTAssertGreaterThanOrEqual(regular.itemSide, 44)
    }

    /// A custom quick-reaction list (1 to 8 emojis, PR #30) and « + » always fit side by side,
    /// from the smallest iPhone to a regular one, with the largest targets that fit.
    func testBarFitsEveryQuickReactionListLength() {
        for width: CGFloat in [320, 393] {
            for emojis in [1, 6, 8] {
                let items = emojis + 1
                let metrics = ReactionOverlayLayout.barMetrics(screenWidth: width, itemCount: items)
                let label = "\(emojis) emojis at \(width) pt"
                XCTAssertLessThanOrEqual(metrics.size.width, width - 2 * ReactionOverlayLayout.margin, label)
                XCTAssertEqual(metrics.size.width, metrics.itemSide * CGFloat(items) + 2 * ReactionOverlayLayout.barPadding,
                               accuracy: 0.001, "every item drawn, no scroll: \(label)")
                XCTAssertEqual(metrics.emojiSize / metrics.itemSide,
                               ReactionOverlayLayout.preferredEmojiSize / ReactionOverlayLayout.preferredItemSide,
                               accuracy: 0.001, label)
                // As large as possible: one more point per item would overflow, unless already at the preferred size.
                if metrics.itemSide < ReactionOverlayLayout.preferredItemSide {
                    XCTAssertGreaterThan((metrics.itemSide + 1) * CGFloat(items) + 2 * ReactionOverlayLayout.barPadding,
                                         width - 2 * ReactionOverlayLayout.margin, label)
                }
                XCTAssertGreaterThanOrEqual(metrics.itemSide, 30, "still tappable: \(label)")
            }
        }
        XCTAssertEqual(ReactionOverlayLayout.barMetrics(screenWidth: 320, itemCount: 2).itemSide,
                       ReactionOverlayLayout.preferredItemSide, "a short list keeps the full size")
        XCTAssertEqual(ReactionOverlayLayout.barMetrics(screenWidth: 393, itemCount: 7).itemSide,
                       ReactionOverlayLayout.preferredItemSide, "the default 6 emojis keep the full size")
    }
}
