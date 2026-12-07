import CoreGraphics

/// The long-press overlay of a message (WhatsApp style): the message drawn where it was (slid into the
/// visible list when partly hidden), a reaction bar
/// against it (above, or below when the top has no room) and the action card on the other side (below,
/// or above the bar when the bottom has no room), all inside the visible list. Screen coordinates.
public enum ReactionOverlayLayout {
    /// Margin the message, the bar and the card keep from the content area's edges.
    public static let margin: CGFloat = 8
    /// Space between the message, the bar and the card.
    public static let gap: CGFloat = 8
    /// A taller message is drawn truncated to this fraction of the screen height.
    public static let maxBubbleFraction: CGFloat = 0.4
    /// Reaction bar: hit target and emoji size when the screen is wide enough.
    public static let preferredItemSide: CGFloat = 46
    public static let preferredEmojiSize: CGFloat = 32
    /// Inner padding of the bar's capsule.
    public static let barPadding: CGFloat = 6

    public struct Result: Equatable, Sendable {
        /// Where the message copy goes; shorter than the original when `isTruncated`.
        public var bubble: CGRect
        public var bar: CGRect
        /// Shorter than the card's own height when the list is squeezed: its rows then scroll.
        public var card: CGRect
        public var isTruncated: Bool
    }

    public struct BarMetrics: Equatable, Sendable {
        public var itemSide: CGFloat
        public var emojiSize: CGFloat
        public var size: CGSize
    }

    /// Every item of the bar side by side (never a scroll): the preferred size, or smaller in the
    /// same proportions when `itemCount` of them would not fit between the margins.
    public static func barMetrics(screenWidth: CGFloat, itemCount: Int) -> BarMetrics {
        let count = CGFloat(max(itemCount, 1))
        let available = screenWidth - 2 * margin - 2 * barPadding
        let side = min(preferredItemSide, (available / count).rounded(.down))
        let emoji = preferredEmojiSize * side / preferredItemSide
        return BarMetrics(itemSide: side, emojiSize: emoji,
                          size: CGSize(width: side * count + 2 * barPadding, height: side + 2 * barPadding))
    }

    /// Height the message copy is drawn at: its own, at most `maxBubbleFraction` of the screen, and
    /// short enough to leave the bar and the card room in the content area (never under 44 pt).
    public static func displayedBubbleHeight(_ height: CGFloat, screenHeight: CGFloat, content: CGRect,
                                             barHeight: CGFloat, cardHeight: CGFloat) -> CGFloat {
        let room = content.height - 2 * margin - 2 * gap - barHeight - cardHeight
        return min(height, screenHeight * maxBubbleFraction, max(room, 44))
    }

    /// `content`: the visible message list (below the header and banners, above the composer), in
    /// the same coordinates as `bubble`. A message partly outside it slides in; nothing is drawn over
    /// the header or the composer.
    public static func layout(content: CGRect, screenHeight: CGFloat, bubble: CGRect,
                              barSize: CGSize, cardSize: CGSize, isMine: Bool) -> Result {
        let top = content.minY + margin
        let bottom = content.maxY - margin
        let height = displayedBubbleHeight(bubble.height, screenHeight: screenHeight, content: content,
                                           barHeight: barSize.height, cardHeight: cardSize.height)
        // Still too little room (a squeezed list): the card gets shorter and scrolls, at least one row.
        let cardHeight = min(cardSize.height, max(44, bottom - top - height - barSize.height - 2 * gap))
        var shown = CGRect(x: bubble.minX, y: bubble.minY, width: bubble.width, height: height)
        // Partly under the composer: slide up; partly under the header: slide down (the top wins).
        if shown.maxY > bottom { shown.origin.y = bottom - height }
        if shown.minY < top { shown.origin.y = top }

        let barBelow = shown.minY - gap - barSize.height < top
        let barY = barBelow ? shown.maxY + gap : shown.minY - gap - barSize.height
        let barRect = CGRect(x: x(for: barSize.width, bubble: shown, isMine: isMine, content: content),
                             y: barY, width: barSize.width, height: barSize.height)

        let cardX = x(for: cardSize.width, bubble: shown, isMine: isMine, content: content)
        let belowY = (barBelow ? barRect.maxY : shown.maxY) + gap
        let aboveY = (barBelow ? shown.minY : barRect.minY) - gap - cardHeight
        let cardBelow = CGRect(x: cardX, y: belowY, width: cardSize.width, height: cardHeight)
        let cardAbove = CGRect(x: cardX, y: aboveY, width: cardSize.width, height: cardHeight)

        // Below when it fits, else above when that fits, else the side that moves the group least.
        let shiftBelow = shift(for: [shown, barRect, cardBelow], top: top, bottom: bottom)
        let shiftAbove = shift(for: [shown, barRect, cardAbove], top: top, bottom: bottom)
        let useBelow = shiftBelow == 0 || (shiftAbove != 0 && abs(shiftBelow) <= abs(shiftAbove))
        let dy = useBelow ? shiftBelow : shiftAbove
        let card = useBelow ? cardBelow : cardAbove
        return Result(bubble: shown.offsetBy(dx: 0, dy: dy), bar: barRect.offsetBy(dx: 0, dy: dy),
                      card: card.offsetBy(dx: 0, dy: dy), isTruncated: height < bubble.height)
    }

    /// Aligned with the message's leading edge (incoming) or trailing edge (mine), kept on screen.
    private static func x(for width: CGFloat, bubble: CGRect, isMine: Bool, content: CGRect) -> CGFloat {
        let aligned = isMine ? bubble.maxX - width : bubble.minX
        let maxX = content.maxX - margin - width
        return max(content.minX + margin, min(aligned, maxX))
    }

    /// Vertical move that brings the group between `top` and `bottom` (its top wins when it is too tall).
    private static func shift(for rects: [CGRect], top: CGFloat, bottom: CGFloat) -> CGFloat {
        let minY = rects.map(\.minY).min() ?? 0
        let maxY = rects.map(\.maxY).max() ?? 0
        if minY < top { return top - minY }
        if maxY > bottom { return max(bottom - maxY, top - minY) }
        return 0
    }
}
