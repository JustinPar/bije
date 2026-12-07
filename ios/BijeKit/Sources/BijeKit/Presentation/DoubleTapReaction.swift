import Foundation

extension QuickReactions {
    /// What a double tap on a bubble does (#131): the first quick reaction in effect, put on or taken off.
    public struct DoubleTap: Equatable, Sendable {
        public var emoji: String
        /// The reaction is already mine: the double tap takes it off, like a touch on my own capsule.
        public var removes: Bool

        public init(emoji: String, removes: Bool) {
            self.emoji = emoji
            self.removes = removes
        }
    }

    /// The double tap on `row`, with `quick` the list in effect for its conversation. nil where a
    /// message takes no reaction: deleted, system lines, sends not acknowledged yet (`acceptsReplies`).
    /// Cases shared with Android: `contract/cases/double_tap.json`. iPhone only: on the Mac the bubble
    /// text is selectable (#197/#199), a double click selects a word.
    public static func bubbleReaction(on row: MessageRow, quick: [String]) -> DoubleTap? {
        guard row.acceptsReplies else { return nil }
        let emoji = quick.first ?? builtIn[0]
        return DoubleTap(emoji: emoji, removes: row.reactions.contains { $0.emoji == emoji && $0.includesMe })
    }
}
