import Foundation

/// The list's filter: « Tous », or one server's account. Kept until the next change.
public enum AccountFilter: Hashable, Sendable {
    case all
    case account(String)

    /// For `UserDefaults`: "" for « Tous ».
    public var storageValue: String {
        switch self {
        case .all: ""
        case .account(let id): id
        }
    }

    public init(storageValue: String?) {
        if let value = storageValue, !value.isEmpty { self = .account(value) } else { self = .all }
    }

    public var accountId: String? {
        if case .account(let id) = self { return id }
        return nil
    }
}

/// A row of the unified list: a conversation and the account it belongs to.
public struct AccountConversation: Identifiable, Equatable, Sendable {
    public var accountId: String
    public var item: ConversationListItem

    public init(accountId: String, item: ConversationListItem) {
        self.accountId = accountId
        self.item = item
    }

    /// Account and conversation: the same conversation id could be on two servers.
    public var id: String { accountId + "\u{1F}" + item.id }
}

/// One list for every account (spec « La liste des conversations »): « on pense en conversations, pas en serveurs ».
public enum UnifiedList {
    /// Every account's conversations in one list, by activity (most recent first) like a single account's; equal
    /// times keep the accounts' order, then each account's own order.
    public static func merge(_ lists: [(accountId: String, items: [ConversationListItem])]) -> [AccountConversation] {
        var rows: [(order: Int, index: Int, row: AccountConversation)] = []
        for (order, list) in lists.enumerated() {
            for (index, item) in list.items.enumerated() {
                rows.append((order, index, AccountConversation(accountId: list.accountId, item: item)))
            }
        }
        return rows.sorted { lhs, rhs in
            if lhs.row.item.lastActivity != rhs.row.item.lastActivity {
                return lhs.row.item.lastActivity > rhs.row.item.lastActivity
            }
            if lhs.order != rhs.order { return lhs.order < rhs.order }
            return lhs.index < rhs.index
        }.map(\.row)
    }

    public static func filtered(_ rows: [AccountConversation], by filter: AccountFilter) -> [AccountConversation] {
        guard let id = filter.accountId else { return rows }
        return rows.filter { $0.accountId == id }
    }

    /// Each filter's number: the conversations with something unread (or marked « non lu ») of that account.
    public static func unreadConversations(_ rows: [AccountConversation]) -> [String: Int] {
        var counts: [String: Int] = [:]
        for row in rows where row.item.isUnread { counts[row.accountId, default: 0] += 1 }
        return counts
    }

    /// The filter as it may show: an account that is gone, or a single account left, is « Tous ».
    public static func effective(_ filter: AccountFilter, accountIds: [String]) -> AccountFilter {
        guard accountIds.count >= 2, let id = filter.accountId, accountIds.contains(id) else { return .all }
        return filter
    }

    /// Rows grouped by account, in the accounts' order, for the search's sections (one intertitle per server).
    public static func grouped<Row>(_ rows: [Row], accountIds: [String],
                                    accountOf: (Row) -> String) -> [(accountId: String, rows: [Row])] {
        accountIds.compactMap { id in
            let matching = rows.filter { accountOf($0) == id }
            return matching.isEmpty ? nil : (id, matching)
        }
    }

    /// The account to create a conversation, a group or a Bijou on: the filter's, else nil (« Sur quel serveur ? »
    /// asks), except with a single account.
    public static func creationAccount(filter: AccountFilter, accountIds: [String]) -> String? {
        if accountIds.count == 1 { return accountIds[0] }
        return effective(filter, accountIds: accountIds).accountId
    }
}
