import Foundation

/// `@Name` mentions, same rule as the server (`server/src/mentions.rs`): `@` at the start or after a
/// non-word character, a member's display name (case-insensitive), then the end, a non-word character
/// or a sentence-ending `.`; the longest name wins where several match at one `@`.
public enum Mentions {
    /// A name that mentions someone: a member's display name or nickname (#261), with whose it is.
    public struct Name: Equatable, Sendable {
        public let text: String
        public let userId: String

        public init(_ text: String, userId: String) {
            self.text = text
            self.userId = userId
        }
    }

    /// The names that mention the members of one conversation: every display name first, then the nicknames,
    /// so that a display name wins a tie with a nickname of the same length.
    public static func names(of members: [(userId: String, displayName: String, nickname: String?)]) -> [Name] {
        members.map { Name($0.displayName, userId: $0.userId) }
            + members.compactMap { member in member.nickname.map { Name($0, userId: member.userId) } }
    }

    public static func names(of members: [MemberRow]) -> [Name] {
        names(of: members.map { (userId: $0.id, displayName: $0.displayName, nickname: $0.member.nickname) })
    }

    /// Ranges of the mentions of `names` in `text`, `@` included.
    public static func ranges(in text: String, names: [String]) -> [Range<String.Index>] {
        matches(in: text, names: names.map { Name($0, userId: $0) }).map(\.range)
    }

    /// Who `text` mentions among `names`, each person once, in order of first mention.
    public static func mentioned(in text: String, names: [Name]) -> [String] {
        var seen = Set<String>()
        return matches(in: text, names: names).map(\.userId).filter { seen.insert($0).inserted }
    }

    /// Each mention's range (`@` included) and whose name it is. The longest name wins at one `@`; at equal
    /// length, the earlier in `names` (explicit: Swift's `sorted` is not stable).
    public static func matches(in text: String, names: [Name]) -> [(range: Range<String.Index>, userId: String)] {
        let candidates = names.enumerated()
            .filter { !$0.element.text.isEmpty }
            .sorted { ($0.element.text.count, -$0.offset) > ($1.element.text.count, -$1.offset) }
            .map(\.element)
        var result: [(range: Range<String.Index>, userId: String)] = []
        var searchFrom = text.startIndex
        while let at = text[searchFrom...].firstIndex(of: "@") {
            searchFrom = text.index(after: at)
            if at > text.startIndex, isWordChar(text[text.index(before: at)]) { continue }
            for name in candidates {
                guard let match = text.range(of: name.text, options: [.caseInsensitive, .anchored],
                                             range: searchFrom..<text.endIndex),
                      endsAtBoundary(text[match.upperBound...]) else { continue }
                result.append((at..<match.upperBound, name.userId))
                searchFrom = match.upperBound
                break
            }
        }
        return result
    }

    static func isWordChar(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "_"
    }

    private static func endsAtBoundary(_ after: Substring) -> Bool {
        guard let next = after.first else { return true }
        if next == "." { return after.dropFirst().first.map { !isWordChar($0) } ?? true }
        return !isWordChar(next)
    }
}

/// The « @ » list of the composer. The caret is assumed at the end of the text (SwiftUI's TextField
/// does not expose it), which is where one types a mention.
public enum MentionComposer {
    /// Rows the « @ » list shows before it scrolls; every matching name is listed.
    public static let visibleSuggestions = 5

    /// What follows the last `@` that can start a mention (not inside a word such as an e-mail
    /// address, no line break, at most 40 characters); nil when no mention is being typed.
    public static func query(in text: String) -> String? {
        guard let at = text.lastIndex(of: "@") else { return nil }
        if at > text.startIndex, Mentions.isWordChar(text[text.index(before: at)]) { return nil }
        let query = String(text[text.index(after: at)...])
        guard !query.contains(where: \.isNewline), query.count <= 40 else { return nil }
        return query
    }

    /// Names that start with `query`, or have a later word that does (case and accents ignored),
    /// sorted: « ia » first whenever it matches, then the other AI personas (`botNames`), then people;
    /// every match (the list scrolls past `visibleSuggestions` rows). `nicknames` (real name → nickname, #261):
    /// a member is found by either and listed by the nickname; the real name is still what is written.
    public static func suggestions(for query: String, names: [String], botNames: [String] = [],
                                   nicknames: [String: String] = [:]) -> [String] {
        let wanted = fold(query)
        let bot = fold(BotUser.displayName)
        let bots = Set(botNames.map(fold))
        func rank(_ name: String) -> Int {
            let folded = fold(name)
            return folded == bot ? 0 : bots.contains(folded) ? 1 : 2
        }
        func matches(_ name: String) -> Bool {
            let folded = fold(name)
            return wanted.isEmpty || folded.hasPrefix(wanted)
                || folded.split(separator: " ").contains { $0.hasPrefix(wanted) }
        }
        return names
            .filter { name in matches(name) || nicknames[name].map(matches) == true }
            .sorted { lhs, rhs in
                let (lhsRank, rhsRank) = (rank(lhs), rank(rhs))
                if lhsRank != rhsRank { return lhsRank < rhsRank }
                return (nicknames[lhs] ?? lhs).localizedStandardCompare(nicknames[rhs] ?? rhs) == .orderedAscending
            }
    }

    /// What the « @ » list shows: `rows` first, then `folded` under one « IA (n) » row the user unfolds.
    public struct Menu: Equatable, Sendable {
        public let rows: [String]
        public let folded: [String]

        public init(rows: [String], folded: [String]) {
            self.rows = rows
            self.folded = folded
        }
    }

    /// With no letter typed: people first, the AI personas folded under one row (« ia » first among them).
    /// With a letter: every match flat, in `suggestions` order, nothing folded.
    public static func menu(for query: String, names: [String], botNames: [String] = [],
                            nicknames: [String: String] = [:]) -> Menu {
        let all = suggestions(for: query, names: names, botNames: botNames, nicknames: nicknames)
        guard query.isEmpty else { return Menu(rows: all, folded: []) }
        let bots = Set(([BotUser.displayName] + botNames).map(fold))
        return Menu(rows: all.filter { !bots.contains(fold($0)) }, folded: all.filter { bots.contains(fold($0)) })
    }

    /// A row of the « @ » list: a name to mention, or the « IA (n) » row that folds the AI personas.
    public enum Row: Equatable, Sendable {
        case name(String, ai: Bool)
        case fold(count: Int, unfolded: Bool)

        /// The row's id for the keyboard selection: no name can be the fold row's (a name's id starts with `@`).
        public var id: String {
            switch self {
            case let .name(name, _): "@" + name
            case .fold: "ia-fold"
            }
        }
    }

    /// The rows shown for `menu`: people, then the « IA (n) » row, then the AI personas once unfolded.
    public static func rows(_ menu: Menu, unfolded: Bool) -> [Row] {
        var rows = menu.rows.map { Row.name($0, ai: false) }
        guard !menu.folded.isEmpty else { return rows }
        rows.append(.fold(count: menu.folded.count, unfolded: unfolded))
        if unfolded { rows += menu.folded.map { Row.name($0, ai: true) } }
        return rows
    }

    /// Replaces the mention being typed with `@<name> `.
    public static func complete(_ text: String, with name: String) -> String {
        guard query(in: text) != nil, let at = text.lastIndex(of: "@") else { return text }
        return String(text[..<at]) + "@" + name + " "
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "fr_FR"))
    }
}
