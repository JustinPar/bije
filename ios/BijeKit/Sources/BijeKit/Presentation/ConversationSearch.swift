import Foundation

/// What the search of the conversation list needs besides the list itself, in one read.
public struct SearchContext: Equatable, Sendable {
    /// Names of the other human members, per conversation (the bot never matches).
    public var memberNames: [String: [String]]
    /// People I already have a direct conversation with.
    public var directPartners: Set<String>
    /// Everyone but me, by name.
    public var directory: [UserRecord]

    public init(memberNames: [String: [String]] = [:], directPartners: Set<String> = [], directory: [UserRecord] = []) {
        self.memberNames = memberNames
        self.directPartners = directPartners
        self.directory = directory
    }
}

/// The search field of the conversation list (#46): people first (my direct conversations, then the
/// people I have none with yet), then the groups whose name, or one of whose members' names, contains
/// the text. Shared cases: `contract/cases/list_search.json`.
public enum ConversationSearch {
    /// A group found, with the members whose name matched (« avec Martin D., Martin L. »).
    public struct GroupMatch: Equatable, Sendable, Identifiable {
        public var item: ConversationListItem
        /// By name; empty when only the group's name matched.
        public var members: [String]

        public var id: String { item.id }
    }

    public struct Results: Equatable, Sendable {
        /// My direct conversations with a matching person, most recent first.
        public var directs: [ConversationListItem]
        /// Matching people I have no direct conversation with yet, by name (a tap starts one).
        public var people: [UserRecord]
        /// Most recent first.
        public var groups: [GroupMatch]

        public var isEmpty: Bool { directs.isEmpty && people.isEmpty && groups.isEmpty }
        /// The conversations in the order they are shown.
        public var conversations: [ConversationListItem] { directs + groups.map(\.item) }
    }

    /// Case and accent insensitive (« lea » finds « Léa »).
    public static func matches(_ text: String, query: String) -> Bool {
        text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    /// Alphabetical, ignoring case and accents (« Éléa » before « Léa »).
    static func byName(_ a: String, _ b: String) -> Bool {
        a.compare(b, options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "fr")) == .orderedAscending
    }

    /// `items` are the list, most recent first. A blank query finds nothing.
    public static func results(for query: String, items: [ConversationListItem], context: SearchContext) -> Results {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return Results(directs: [], people: [], groups: []) }
        let directs = items.filter { !$0.isGroup && matches($0.title, query: query) }
        let people = context.directory
            .filter { $0.isHuman && !context.directPartners.contains($0.id) && matches($0.displayName, query: query) }
            .sorted { byName($0.displayName, $1.displayName) }
        let groups = items.filter(\.isGroup).compactMap { item -> GroupMatch? in
            let members = (context.memberNames[item.id] ?? []).filter { matches($0, query: query) }.sorted(by: byName)
            guard !members.isEmpty || matches(item.title, query: query) else { return nil }
            return GroupMatch(item: item, members: members)
        }
        return Results(directs: directs, people: people, groups: groups)
    }
}
