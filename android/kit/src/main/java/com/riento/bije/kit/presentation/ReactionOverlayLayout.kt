package com.riento.bije.kit.presentation

import kotlin.math.abs
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min

/**
 * The long-press overlay of a message (WhatsApp style): the message drawn where it was (slid into the
 * visible list when partly hidden), a reaction bar against it (above, or below when the top has no
 * room) and the action card on the other side (below, or above the bar when the bottom has no room),
 * all inside the visible list. Screen coordinates, y downwards, in one unit (iOS points; pass dp on
 * Android so the constants keep their size).
 */
object ReactionOverlayLayout {
    /** Margin the message, the bar and the card keep from the content area's edges. */
    const val MARGIN = 8.0

    /** Space between the message, the bar and the card. */
    const val GAP = 8.0

    /** A taller message is drawn truncated to this fraction of the screen height. */
    const val MAX_BUBBLE_FRACTION = 0.4

    /** Reaction bar: hit target and emoji size when the screen is wide enough. */
    const val PREFERRED_ITEM_SIDE = 46.0
    const val PREFERRED_EMOJI_SIZE = 32.0

    /** Inner padding of the bar's capsule. */
    const val BAR_PADDING = 6.0

    data class Size(val width: Double, val height: Double)

    /** A rectangle by origin and size (CoreGraphics' `CGRect`, standardised: no negative sizes). */
    data class Rect(val x: Double, val y: Double, val width: Double, val height: Double) {
        val minX get() = x
        val minY get() = y
        val maxX get() = x + width
        val maxY get() = y + height
        val size get() = Size(width, height)

        fun offsetBy(dx: Double, dy: Double) = copy(x = x + dx, y = y + dy)
    }

    data class Result(
        /** Where the message copy goes; shorter than the original when [isTruncated]. */
        val bubble: Rect,
        val bar: Rect,
        /** Shorter than the card's own height when the list is squeezed: its rows then scroll. */
        val card: Rect,
        val isTruncated: Boolean,
    )

    data class BarMetrics(val itemSide: Double, val emojiSize: Double, val size: Size)

    /**
     * Every item of the bar side by side (never a scroll): the preferred size, or smaller in the
     * same proportions when [itemCount] of them would not fit between the margins.
     */
    fun barMetrics(screenWidth: Double, itemCount: Int): BarMetrics {
        val count = max(itemCount, 1).toDouble()
        val available = screenWidth - 2 * MARGIN - 2 * BAR_PADDING
        val side = min(PREFERRED_ITEM_SIDE, floor(available / count))
        val emoji = PREFERRED_EMOJI_SIZE * side / PREFERRED_ITEM_SIDE
        return BarMetrics(side, emoji, Size(side * count + 2 * BAR_PADDING, side + 2 * BAR_PADDING))
    }

    /**
     * Height the message copy is drawn at: its own, at most [MAX_BUBBLE_FRACTION] of the screen, and
     * short enough to leave the bar and the card room in the content area (never under 44).
     */
    fun displayedBubbleHeight(height: Double, screenHeight: Double, content: Rect, barHeight: Double, cardHeight: Double): Double {
        val room = content.height - 2 * MARGIN - 2 * GAP - barHeight - cardHeight
        return minOf(height, screenHeight * MAX_BUBBLE_FRACTION, max(room, 44.0))
    }

    /**
     * [content]: the visible message list (below the header and banners, above the composer), in
     * the same coordinates as [bubble]. A message partly outside it slides in; nothing is drawn over
     * the header or the composer.
     */
    fun layout(content: Rect, screenHeight: Double, bubble: Rect, barSize: Size, cardSize: Size, isMine: Boolean): Result {
        val top = content.minY + MARGIN
        val bottom = content.maxY - MARGIN
        val height = displayedBubbleHeight(bubble.height, screenHeight, content, barSize.height, cardSize.height)
        // Still too little room (a squeezed list): the card gets shorter and scrolls, at least one row.
        val cardHeight = min(cardSize.height, max(44.0, bottom - top - height - barSize.height - 2 * GAP))
        var shown = Rect(bubble.minX, bubble.minY, bubble.width, height)
        // Partly under the composer: slide up; partly under the header: slide down (the top wins).
        if (shown.maxY > bottom) shown = shown.copy(y = bottom - height)
        if (shown.minY < top) shown = shown.copy(y = top)

        val barBelow = shown.minY - GAP - barSize.height < top
        val barY = if (barBelow) shown.maxY + GAP else shown.minY - GAP - barSize.height
        val barRect = Rect(x(barSize.width, shown, isMine, content), barY, barSize.width, barSize.height)

        val cardX = x(cardSize.width, shown, isMine, content)
        val belowY = (if (barBelow) barRect.maxY else shown.maxY) + GAP
        val aboveY = (if (barBelow) shown.minY else barRect.minY) - GAP - cardHeight
        val cardBelow = Rect(cardX, belowY, cardSize.width, cardHeight)
        val cardAbove = Rect(cardX, aboveY, cardSize.width, cardHeight)

        // Below when it fits, else above when that fits, else the side that moves the group least.
        val shiftBelow = shift(listOf(shown, barRect, cardBelow), top, bottom)
        val shiftAbove = shift(listOf(shown, barRect, cardAbove), top, bottom)
        val useBelow = shiftBelow == 0.0 || (shiftAbove != 0.0 && abs(shiftBelow) <= abs(shiftAbove))
        val dy = if (useBelow) shiftBelow else shiftAbove
        val card = if (useBelow) cardBelow else cardAbove
        return Result(shown.offsetBy(0.0, dy), barRect.offsetBy(0.0, dy), card.offsetBy(0.0, dy), height < bubble.height)
    }

    /** Aligned with the message's leading edge (incoming) or trailing edge (mine), kept on screen. */
    private fun x(width: Double, bubble: Rect, isMine: Boolean, content: Rect): Double {
        val aligned = if (isMine) bubble.maxX - width else bubble.minX
        val maxX = content.maxX - MARGIN - width
        return max(content.minX + MARGIN, min(aligned, maxX))
    }

    /** Vertical move that brings the group between [top] and [bottom] (its top wins when it is too tall). */
    private fun shift(rects: List<Rect>, top: Double, bottom: Double): Double {
        val minY = rects.minOfOrNull { it.minY } ?: 0.0
        val maxY = rects.maxOfOrNull { it.maxY } ?: 0.0
        if (minY < top) return top - minY
        if (maxY > bottom) return max(bottom - maxY, top - minY)
        return 0.0
    }
}
