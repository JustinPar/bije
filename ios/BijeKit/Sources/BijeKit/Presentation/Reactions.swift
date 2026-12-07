import Foundation

/// One person who reacted with a given emoji.
public struct Reactor: Equatable, Sendable {
    public var userId: String
    public var reactedAt: Date
    /// From the users table (like a message's author), so someone who left the group keeps their
    /// name and photo; nil only if the user is unknown.
    public var user: UserRecord?
    /// The name in this conversation (#261): `Le Baron @Rob` for a member with a nickname; nil when unknown.
    public var name: String?

    public init(userId: String, reactedAt: Date, user: UserRecord? = nil, name: String? = nil) {
        self.userId = userId
        self.reactedAt = reactedAt
        self.user = user
        self.name = name ?? user?.displayName
    }
}

/// The reactions of one message with one emoji, drawn as a capsule under the bubble.
public struct ReactionSummary: Identifiable, Equatable, Sendable {
    /// Up to this many reactors, the capsule shows their mini avatars; above, the count (Telegram style).
    public static let avatarLimit = 3

    public var emoji: String
    /// Me first if I reacted, then by reaction time.
    public var reactors: [Reactor]
    public var includesMe: Bool
    public var id: String { emoji }
    public var count: Int { reactors.count }
    public var showsAvatars: Bool { count <= Self.avatarLimit }

    public init(emoji: String, reactors: [Reactor], includesMe: Bool) {
        self.emoji = emoji
        self.reactors = reactors
        self.includesMe = includesMe
    }

    /// Groups a message's reactions per emoji: most reactors first, then the earliest first reaction.
    /// `users` resolves each reactor.
    public static func group(_ reactions: [ReactionRecord], me: String,
                             users: [String: UserRecord] = [:], names: ConversationNames? = nil) -> [ReactionSummary] {
        var order: [String] = []
        var byEmoji: [String: [ReactionRecord]] = [:]
        for reaction in reactions {
            if byEmoji[reaction.emoji] == nil { order.append(reaction.emoji) }
            byEmoji[reaction.emoji, default: []].append(reaction)
        }
        let summaries = order.map { emoji -> (summary: ReactionSummary, first: Date) in
            let records = byEmoji[emoji] ?? []
            let sorted = records.sorted { ($0.userId == me ? 0 : 1, $0.createdAt) < ($1.userId == me ? 0 : 1, $1.createdAt) }
            let summary = ReactionSummary(emoji: emoji,
                                          reactors: sorted.map { record in
                                              Reactor(userId: record.userId, reactedAt: record.createdAt, user: users[record.userId],
                                                      name: names?.name(record.userId, user: users[record.userId]).text)
                                          },
                                          includesMe: records.contains { $0.userId == me })
            return (summary, records.map(\.createdAt).min() ?? .distantPast)
        }
        return summaries
            .enumerated()
            .sorted { lhs, rhs in
                let (l, r) = (lhs.element, rhs.element)
                if l.summary.count != r.summary.count { return l.summary.count > r.summary.count }
                if l.first != r.first { return l.first < r.first }
                return lhs.offset < rhs.offset
            }
            .map(\.element.summary)
    }

    /// The capsules drawn under a bubble: the first `limit`, then a « +N » capsule for the `hidden` rest.
    public static func capsules(_ summaries: [ReactionSummary], limit: Int) -> (shown: [ReactionSummary], hidden: Int) {
        let shown = Array(summaries.prefix(max(limit, 0)))
        return (shown, summaries.count - shown.count)
    }

    /// A tap on this capsule under `row` (Telegram style): my reaction with the same emoji, put on, or
    /// taken off when it is already mine. Returns whether the tap removes it; nil where the message takes
    /// no reaction (deleted, sends not acknowledged yet: `acceptsReplies`), and the tap opens « Réactions »
    /// instead. A long press always opens « Réactions ». Cases shared with Android and the web:
    /// `contract/cases/reaction_capsule_tap.json`.
    public func tapRemoves(on row: MessageRow) -> Bool? {
        row.acceptsReplies ? includesMe : nil
    }
}

/// The « Réactions » sheet: who reacted with what, filterable per emoji.
public enum ReactionDetails {
    public struct Filter: Identifiable, Equatable, Sendable {
        /// nil: « Toutes ».
        public var emoji: String?
        public var count: Int
        public var id: String { emoji ?? "" }
        public var label: String { "\(emoji ?? "Toutes") \(count)" }
    }

    public struct Entry: Identifiable, Equatable, Sendable {
        public var userId: String
        public var emoji: String
        public var isMine: Bool
        public var reactedAt: Date
        public var user: UserRecord?
        /// The name in this conversation (`Reactor.name`).
        public var name: String? = nil
        public var id: String { "\(userId)|\(emoji)" }
    }

    /// « Toutes » (every reaction), then one filter per emoji in the capsules' order.
    public static func filters(_ summaries: [ReactionSummary]) -> [Filter] {
        [Filter(emoji: nil, count: summaries.reduce(0) { $0 + $1.count })]
            + summaries.map { Filter(emoji: $0.emoji, count: $0.count) }
    }

    /// My reactions first, then everyone's by reaction time; `emoji` nil for all of them.
    public static func entries(_ summaries: [ReactionSummary], me: String, emoji: String?) -> [Entry] {
        summaries
            .filter { emoji == nil || $0.emoji == emoji }
            .flatMap { summary in
                summary.reactors.map { Entry(userId: $0.userId, emoji: summary.emoji, isMine: $0.userId == me,
                                             reactedAt: $0.reactedAt, user: $0.user, name: $0.name) }
            }
            .sorted { ($0.isMine ? 0 : 1, $0.reactedAt) < ($1.isMine ? 0 : 1, $1.reactedAt) }
    }

    /// VoiceOver label of the capsules, e.g. « 👍 Léa et Tom, ❤️ 1 personne »: names while the capsule
    /// shows avatars and every name is known (me = « toi »), else the count.
    public static func accessibilityLabel(_ summaries: [ReactionSummary], me: String) -> String {
        summaries.map { summary in
            let names = summary.reactors.map { $0.userId == me ? "toi" : $0.name }
            if summary.showsAvatars, !names.isEmpty, names.allSatisfy({ $0 != nil }) {
                return "\(summary.emoji) \(frenchList(names.compactMap { $0 }))"
            }
            return "\(summary.emoji) \(summary.count) \(summary.count == 1 ? "personne" : "personnes")"
        }
        .joined(separator: ", ")
    }

    /// « A », « A et B », « A, B et C ».
    static func frenchList(_ items: [String]) -> String {
        guard let last = items.last, items.count > 1 else { return items.first ?? "" }
        return items.dropLast().joined(separator: ", ") + " et " + last
    }
}
