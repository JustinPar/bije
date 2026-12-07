import Foundation

/// The emoji row of the long-press menu, and which list a conversation shows.
///
/// Four levels, most specific first:
/// 1. my own list for this conversation,
/// 2. the list a group admin set for everyone in the group,
/// 3. my general list,
/// 4. the built-in emojis.
///
/// Each level is either set or absent. « Resetting » a level removes it, so the next one down the
/// list applies again; resetting several levels one after the other walks down to the built-in emojis.
public enum QuickReactions {
    /// What the menu showed before it could be customised.
    public static let builtIn = ["👍", "❤️", "😂", "😮", "😢", "🙏"]

    /// The server's cap: what the menu has room for next to its « + » button.
    public static let maxCount = 8

    /// Where the list in effect comes from.
    public enum Source: Equatable, Sendable {
        case mineInConversation
        case group
        case mine
        case builtIn
    }

    public struct Resolved: Equatable, Sendable {
        public var emojis: [String]
        public var source: Source

        public init(emojis: [String], source: Source) {
            self.emojis = emojis
            self.source = source
        }
    }

    /// The lists set at each level, nil where the level is absent. An empty list counts as absent
    /// (the server never stores one).
    public struct Levels: Equatable, Sendable {
        public var mineInConversation: [String]?
        public var group: [String]?
        public var mine: [String]?

        public init(mineInConversation: [String]? = nil, group: [String]? = nil, mine: [String]? = nil) {
            self.mineInConversation = mineInConversation
            self.group = group
            self.mine = mine
        }
    }

    /// The list in effect: the first level that is set.
    public static func resolve(_ levels: Levels) -> Resolved {
        if let emojis = present(levels.mineInConversation) { return Resolved(emojis: emojis, source: .mineInConversation) }
        if let emojis = present(levels.group) { return Resolved(emojis: emojis, source: .group) }
        if let emojis = present(levels.mine) { return Resolved(emojis: emojis, source: .mine) }
        return Resolved(emojis: builtIn, source: .builtIn)
    }

    private static func present(_ emojis: [String]?) -> [String]? {
        guard let emojis, !emojis.isEmpty else { return nil }
        return emojis
    }

    /// A list somebody can edit.
    public enum Scope: Equatable, Hashable, Sendable {
        /// My general list.
        case mine
        /// My own list for one conversation.
        case mineIn(conversationId: String)
        /// The list for everyone in a group (admins).
        case group(conversationId: String)
    }

    /// What an editing screen needs for one scope.
    public struct EditState: Equatable, Sendable {
        /// The list set at this level, nil when it has none.
        public var own: [String]?
        /// What the level shows now: its own list, or, while it has none, the list it would
        /// start from. Editing always starts from this.
        public var shown: Resolved
        /// What a reset gives back: the level below this one.
        public var fallback: Resolved

        public var canReset: Bool { own != nil }
    }

    /// For `.group` the fallback is the list each member would then see, seen from the admin's own
    /// general list: the group has no single list left, which the screen words accordingly.
    public static func editState(scope: Scope, levels: Levels) -> EditState {
        let own: [String]?
        var below = levels
        switch scope {
        case .mine:
            own = present(levels.mine)
            // The general list belongs to no conversation: only the built-in emojis are below it.
            below = Levels()
        case .mineIn:
            own = present(levels.mineInConversation)
            below.mineInConversation = nil
        case .group:
            own = present(levels.group)
            below.group = nil
            // Seen from the group, my own list for it is not what members get.
            below.mineInConversation = nil
        }
        let fallback = resolve(below)
        let shown = own.map { Resolved(emojis: $0, source: source(of: scope)) } ?? fallback
        return EditState(own: own, shown: shown, fallback: fallback)
    }

    private static func source(of scope: Scope) -> Source {
        switch scope {
        case .mine: .mine
        case .mineIn: .mineInConversation
        case .group: .group
        }
    }

    /// `list` with `emoji` added at the end. Unchanged when it is already there or the list is full.
    public static func adding(_ emoji: String, to list: [String]) -> [String] {
        guard !list.contains(emoji), list.count < maxCount else { return list }
        return list + [emoji]
    }

    /// A change to one level, ready to send.
    public enum Change: Equatable, Sendable {
        /// A sanitized, non-empty list.
        case set([String])
        /// Remove the level's list: the next level applies again.
        case reset

        /// What goes on the wire: the list, or nil for a reset.
        public var emojis: [String]? {
            if case .set(let list) = self { return list }
            return nil
        }
    }

    /// `emojis` (nil: reset) as a change to send, sanitized. nil when no valid emoji is left: an
    /// empty list is never sent (the screen keeps at least one emoji and offers a reset instead).
    public static func change(_ emojis: [String]?) -> Change? {
        guard let emojis else { return .reset }
        let list = sanitized(emojis)
        return list.isEmpty ? nil : .set(list)
    }

    /// A list ready to send: one emoji each (what the picker accepts), no repeat, at most `maxCount`.
    public static func sanitized(_ list: [String]) -> [String] {
        var out: [String] = []
        for emoji in list where !out.contains(emoji) {
            guard emoji.count == 1, let character = emoji.first, EmojiInput.isEmoji(character),
                  emoji.unicodeScalars.count <= EmojiInput.maxScalars else { continue }
            out.append(emoji)
        }
        return Array(out.prefix(maxCount))
    }
}
