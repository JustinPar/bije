package com.riento.bije.kit.presentation

import com.riento.bije.kit.store.ConversationListItem
import com.riento.bije.kit.store.UserRecord

/** What the search of the conversation list needs besides the list itself, in one read. */
data class SearchContext(
    /** Names of the other human members, per conversation (the bot never matches). */
    val memberNames: Map<String, List<String>> = emptyMap(),
    /** People I already have a direct conversation with. */
    val directPartners: Set<String> = emptySet(),
    /** Everyone but me, by name. */
    val directory: List<UserRecord> = emptyList(),
)

/**
 * The search field of the conversation list (#46): people first (my direct conversations, then the
 * people I have none with yet), then the groups whose name, or one of whose members' names, contains
 * the text. Shared cases: `contract/cases/list_search.json`.
 */
object ConversationSearch {
    /** A group found, with the members whose name matched (« avec Martin D., Martin L. »), by name. */
    data class GroupMatch(val item: ConversationListItem, val members: List<String>)

    data class Results(
        /** My direct conversations with a matching person, most recent first. */
        val directs: List<ConversationListItem>,
        /** Matching people I have no direct conversation with yet, by name (a tap starts one). */
        val people: List<UserRecord>,
        /** Most recent first. */
        val groups: List<GroupMatch>,
    ) {
        val isEmpty: Boolean get() = directs.isEmpty() && people.isEmpty() && groups.isEmpty()
        /** The conversations in the order they are shown. */
        val conversations: List<ConversationListItem> get() = directs + groups.map { it.item }
    }

    /** Case and accent insensitive (« lea » finds « Léa »). */
    fun matches(text: String, query: String): Boolean = fold(text).contains(fold(query))

    /** Alphabetical, ignoring case and accents (« Éléa » before « Léa »). */
    private val byName: Comparator<String> = compareBy { fold(it) }

    /** [items] are the list, most recent first. A blank query finds nothing. */
    fun results(query: String, items: List<ConversationListItem>, context: SearchContext): Results {
        val trimmed = query.trim()
        if (trimmed.isEmpty()) return Results(emptyList(), emptyList(), emptyList())
        val directs = items.filter { !it.isGroup && matches(it.title, trimmed) }
        val people = context.directory
            .filter { !it.isBot && !it.isSystem && it.id !in context.directPartners && matches(it.displayName, trimmed) }
            .sortedWith(compareBy(byName) { it.displayName })
        val groups = items.filter { it.isGroup }.mapNotNull { item ->
            val members = context.memberNames[item.id].orEmpty().filter { matches(it, trimmed) }.sortedWith(byName)
            if (members.isEmpty() && !matches(item.title, trimmed)) null else GroupMatch(item, members)
        }
        return Results(directs, people, groups)
    }
}
