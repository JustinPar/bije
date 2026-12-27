package com.riento.bije.kit.accounts

import com.riento.bije.kit.store.ConversationListItem

/** A conversation of the unified list, with the account it belongs to. */
data class AccountConversation(val accountId: String, val item: ConversationListItem)

/** A filter of the list: « Tous » (null [accountId]) or one server, with its unread conversations. */
data class ListFilter(val accountId: String?, val label: String, val unread: Int)

/**
 * The unified list (« on pense en conversations, pas en serveurs ») : every account's conversations together, most
 * recent first as before, filtered on one server or none.
 */
object UnifiedList {
    const val ALL = "Tous"

    /**
     * Merges each account's list (already most recent first), in [order] of the accounts. Equal activity keeps the
     * accounts' order, then each list's own order.
     */
    fun merge(lists: Map<String, List<ConversationListItem>>, order: List<String>): List<AccountConversation> {
        val rank = order.withIndex().associate { it.value to it.index }
        return lists.entries
            .sortedBy { rank[it.key] ?: Int.MAX_VALUE }
            .flatMap { (account, items) -> items.map { AccountConversation(account, it) } }
            .sortedByDescending { it.item.lastActivity } // stable: ties keep the order above
    }

    /** The conversations a filter shows: all of them with « Tous » (null), else one account's. */
    fun filter(items: List<AccountConversation>, accountId: String?): List<AccountConversation> =
        if (accountId == null) items else items.filter { it.accountId == accountId }

    /** A conversation counts as unread with unread messages, or marked « non lu »; a muted one does not count. */
    fun isUnread(item: ConversationListItem): Boolean = !item.isMuted && (item.unreadCount > 0 || item.markedUnread)

    /**
     * The filters' row: « Tous » then one per account in [accounts]' order, each with its unread conversations. Empty
     * with fewer than two accounts: the list then looks as before.
     */
    fun filters(items: List<AccountConversation>, accounts: List<Account>, badges: Map<String, ServerBadge>): List<ListFilter> {
        if (accounts.size < 2) return emptyList()
        val unread = items.filter { isUnread(it.item) }.groupingBy { it.accountId }.eachCount()
        return listOf(ListFilter(null, ALL, unread.values.sum())) + accounts.map { account ->
            ListFilter(account.id, badges[account.id]?.shortName ?: ServerBadges.shortName(account), unread[account.id] ?: 0)
        }
    }

    /** A filter on an account that is gone falls back to « Tous ». */
    fun validFilter(filter: String?, accounts: List<Account>): String? =
        filter?.takeIf { id -> accounts.size >= 2 && accounts.any { it.id == id } }

    /** The app icon's badge: unread messages of every account, notifications turned off or not. */
    fun badgeCount(items: List<AccountConversation>): Long = items.filter { !it.item.isMuted }.sumOf { it.item.unreadCount }
}
