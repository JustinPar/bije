package com.riento.bije.kit.presentation

import com.riento.bije.kit.presentation.ReactionOverlayLayout.Rect
import com.riento.bije.kit.presentation.ReactionOverlayLayout.Size
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs

/**
 * Where the long-press overlay puts the message, the reaction bar and the action card. The content
 * area is the visible message list (iPhone 16 Pro sizes, in points): below the header and banners
 * (y 140), above the composer (y 740).
 */
class ReactionOverlayLayoutTest {
    private val screenHeight = 852.0
    private val content = Rect(0.0, 140.0, 393.0, 600.0)
    private val bar = Size(334.0, 58.0)
    private val card = Size(250.0, 180.0)
    private val margin = ReactionOverlayLayout.MARGIN
    private val padding = ReactionOverlayLayout.BAR_PADDING
    private val preferredSide = ReactionOverlayLayout.PREFERRED_ITEM_SIDE
    private val preferredEmoji = ReactionOverlayLayout.PREFERRED_EMOJI_SIZE

    private fun layout(bubble: Rect, isMine: Boolean, card: Size = this.card) =
        ReactionOverlayLayout.layout(content, screenHeight, bubble, bar, card, isMine)

    @Test
    fun incomingMessageInTheMiddle() {
        val bubble = Rect(48.0, 400.0, 200.0, 60.0)
        val result = layout(bubble, isMine = false)
        assertEquals("drawn where it was, same size", bubble, result.bubble)
        assertFalse(result.isTruncated)
        assertEquals("above, leading edges aligned", Pair(48.0, 400.0 - 8 - 58), Pair(result.bar.x, result.bar.y))
        assertEquals("below, leading edges aligned", Pair(48.0, 468.0), Pair(result.card.x, result.card.y))
    }

    @Test
    fun messageAtTheTopOfTheListPutsTheBarBelow() {
        val bubble = Rect(233.0, 160.0, 148.0, 44.0)
        val result = layout(bubble, isMine = true)
        assertEquals("fully visible: not moved", bubble, result.bubble)
        assertEquals("no room above: the bar goes below", bubble.maxY + 8, result.bar.minY, 0.0)
        assertEquals("the card follows the bar", result.bar.maxY + 8, result.card.minY, 0.0)
        assertEquals("mine: trailing edges aligned", bubble.maxX, result.bar.maxX, 0.0)
        assertEquals(bubble.maxX, result.card.maxX, 0.0)
    }

    @Test
    fun messagePartlyUnderTheHeaderSlidesDownIntoTheList() {
        val bubble = Rect(183.0, 100.0, 207.0, 97.0)
        val result = layout(bubble, isMine = true)
        assertEquals("slid down under the header", content.minY + 8, result.bubble.minY, 0.0)
        assertEquals(bubble.size, result.bubble.size)
        assertEquals(bubble.minX, result.bubble.minX, 0.0)
        assertTrue("nothing over the header", result.bar.minY >= content.minY)
        assertTrue("nothing over the composer", result.card.maxY <= content.maxY)
    }

    @Test
    fun messageAtTheVeryBottomPutsTheCardAboveNeverOverTheComposer() {
        val bubble = Rect(48.0, 670.0, 200.0, 60.0)
        val result = layout(bubble, isMine = false)
        assertEquals(bubble, result.bubble)
        assertEquals("the bar stays against the message", bubble.minY - 8, result.bar.maxY, 0.0)
        assertEquals("no room below: the card goes above the bar", result.bar.minY - 8, result.card.maxY, 0.0)
        assertTrue(maxOf(result.card.maxY, result.bubble.maxY) <= content.maxY)
    }

    @Test
    fun messagePartlyUnderTheComposerSlidesUp() {
        val bubble = Rect(48.0, 700.0, 200.0, 80.0)
        val result = layout(bubble, isMine = false)
        assertEquals("slid up above the composer", content.maxY - 8, result.bubble.maxY, 0.0)
        assertTrue(result.card.maxY <= content.maxY)
        assertTrue(minOf(result.card.minY, result.bar.minY) >= content.minY)
    }

    @Test
    fun wideBubblesKeepTheBarAndCardOnScreen() {
        val incoming = layout(Rect(76.0, 400.0, 290.0, 60.0), isMine = false)
        assertEquals("clamped to the trailing margin", 393.0 - 8, incoming.bar.maxX, 0.0)
        assertEquals("the card still fits at the leading edge", 76.0, incoming.card.minX, 0.0)
        val mine = layout(Rect(300.0, 400.0, 81.0, 40.0), isMine = true)
        assertEquals("trailing edge aligned", 300.0 + 81 - 334, mine.bar.minX, 0.0)
        val narrowMine = layout(Rect(12.0, 400.0, 40.0, 40.0), isMine = true)
        assertEquals("clamped to the leading margin", 8.0, narrowMine.bar.minX, 0.0)
        assertEquals(8.0, narrowMine.card.minX, 0.0)
    }

    @Test
    fun tallMessageIsTruncatedAndKeptInTheList() {
        val bubble = Rect(48.0, -300.0, 300.0, 1200.0)
        val result = layout(bubble, isMine = false)
        assertTrue(result.isTruncated)
        // 40 % of the screen (340.8) is more than the list leaves beside the bar and card (600 − 16 − 16 − 58 − 180).
        assertEquals(330.0, result.bubble.height, 0.001)
        assertEquals(300.0, result.bubble.width, 0.0)
        assertEquals("its top was off screen: slid to the top of the list", content.minY + 8, result.bubble.minY, 0.0)
        assertEquals("no room above: bar below", result.bubble.maxY + 8, result.bar.minY, 0.0)
        assertTrue(result.card.maxY <= content.maxY)
    }

    @Test
    fun truncationAlsoLeavesRoomForTheBarAndCard() {
        val small = Rect(0.0, 140.0, 393.0, 420.0)
        val result = ReactionOverlayLayout.layout(small, 852.0, Rect(48.0, 150.0, 300.0, 800.0), bar, card, isMine = false)
        assertTrue(result.isTruncated)
        assertTrue(result.bar.minY >= small.minY)
        assertTrue(result.card.minY >= small.minY)
        assertTrue(maxOf(result.card.maxY, result.bar.maxY, result.bubble.maxY) <= small.maxY)
    }

    /**
     * A list squeezed to ~300 pt (keyboard up, landscape-like): the card gets shorter (it scrolls)
     * rather than covering the composer or the header.
     */
    @Test
    fun tinyListShortensTheCardInsteadOfOverflowing() {
        val tiny = Rect(0.0, 140.0, 393.0, 300.0)
        val result = ReactionOverlayLayout.layout(tiny, 852.0, Rect(48.0, 300.0, 200.0, 120.0), bar, card, isMine = false)
        assertTrue(result.isTruncated)
        assertTrue("the card is shortened", result.card.height < card.height)
        assertTrue("at least one row stays visible", result.card.height >= 44)
        for (rect in listOf(result.bubble, result.bar, result.card)) {
            assertTrue("$rect under the header", rect.minY >= tiny.minY)
            assertTrue("$rect over the composer", rect.maxY <= tiny.maxY)
        }
        assertEquals(card.width, result.card.width, 0.0)
    }

    @Test
    fun nothingFitsAroundTheMessageSoTheGroupMovesLeast() {
        val tallCard = Size(250.0, 400.0)
        val result = layout(Rect(48.0, 250.0, 200.0, 100.0), isMine = false, card = tallCard)
        assertTrue(minOf(result.bar.minY, result.card.minY) >= content.minY)
        assertTrue(maxOf(result.card.maxY, result.bubble.maxY) <= content.maxY)
        assertTrue("card below the message: the smaller move", result.card.minY >= result.bubble.maxY)
        assertTrue("the message moves only as much as needed", abs(result.bubble.minY - 250) < 40)
    }

    /** The 6 emojis and « + » always fit side by side, never in a scroll. */
    @Test
    fun barFitsOnTheSmallestPhone() {
        val small = ReactionOverlayLayout.barMetrics(screenWidth = 320.0, itemCount = 7)
        assertTrue(small.size.width <= 320 - 2 * margin)
        assertTrue(small.itemSide < preferredSide)
        assertEquals("the emoji shrinks with its target", preferredEmoji / preferredSide, small.emojiSize / small.itemSide, 0.001)
        val regular = ReactionOverlayLayout.barMetrics(screenWidth = 393.0, itemCount = 7)
        assertEquals(preferredSide, regular.itemSide, 0.0)
        assertEquals(preferredEmoji, regular.emojiSize, 0.0)
        assertTrue(regular.size.width <= 393 - 2 * margin)
        assertTrue(regular.itemSide >= 44)
    }

    /**
     * A custom quick-reaction list (1 to 8 emojis, PR #30) and « + » always fit side by side,
     * from the smallest phone to a regular one, with the largest targets that fit.
     */
    @Test
    fun barFitsEveryQuickReactionListLength() {
        for (width in listOf(320.0, 393.0)) {
            for (emojis in listOf(1, 6, 8)) {
                val items = emojis + 1
                val metrics = ReactionOverlayLayout.barMetrics(screenWidth = width, itemCount = items)
                val label = "$emojis emojis at $width pt"
                assertTrue(label, metrics.size.width <= width - 2 * margin)
                assertEquals("every item drawn, no scroll: $label", metrics.itemSide * items + 2 * padding, metrics.size.width, 0.001)
                assertEquals(label, preferredEmoji / preferredSide, metrics.emojiSize / metrics.itemSide, 0.001)
                // As large as possible: one more point per item would overflow, unless already at the preferred size.
                if (metrics.itemSide < preferredSide) {
                    assertTrue(label, (metrics.itemSide + 1) * items + 2 * padding > width - 2 * margin)
                }
                assertTrue("still tappable: $label", metrics.itemSide >= 30)
            }
        }
        assertEquals("a short list keeps the full size", preferredSide, ReactionOverlayLayout.barMetrics(320.0, 2).itemSide, 0.0)
        assertEquals("the default 6 emojis keep the full size", preferredSide, ReactionOverlayLayout.barMetrics(393.0, 7).itemSide, 0.0)
    }
}
