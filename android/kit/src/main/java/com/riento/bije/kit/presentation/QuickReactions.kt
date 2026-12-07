package com.riento.bije.kit.presentation

import com.riento.bije.kit.session.graphemeCount
import com.riento.bije.kit.store.MessageRow

/**
 * The emoji row of the long-press menu, and which list a conversation shows.
 *
 * Four levels, most specific first:
 * 1. my own list for this conversation,
 * 2. the list a group admin set for everyone in the group,
 * 3. my general list,
 * 4. the built-in emojis.
 *
 * Each level is either set or absent. « Resetting » a level removes it, so the next one down the
 * list applies again; resetting several levels one after the other walks down to the built-in emojis.
 */
object QuickReactions {
    /** What the menu showed before it could be customised. */
    val BUILT_IN = listOf("👍", "❤️", "😂", "😮", "😢", "🙏")

    /** The server's cap: what the menu has room for next to its « + » button. */
    const val MAX_COUNT = 8

    /** Where the list in effect comes from. */
    enum class Source { MINE_IN_CONVERSATION, GROUP, MINE, BUILT_IN }

    data class Resolved(val emojis: List<String>, val source: Source)

    /**
     * The lists set at each level, null where the level is absent. An empty list counts as absent
     * (the server never stores one).
     */
    data class Levels(
        val mineInConversation: List<String>? = null,
        val group: List<String>? = null,
        val mine: List<String>? = null,
    )

    /** The list in effect: the first level that is set. */
    fun resolve(levels: Levels): Resolved {
        present(levels.mineInConversation)?.let { return Resolved(it, Source.MINE_IN_CONVERSATION) }
        present(levels.group)?.let { return Resolved(it, Source.GROUP) }
        present(levels.mine)?.let { return Resolved(it, Source.MINE) }
        return Resolved(BUILT_IN, Source.BUILT_IN)
    }

    private fun present(emojis: List<String>?): List<String>? = emojis?.takeIf { it.isNotEmpty() }

    /** A list somebody can edit. */
    sealed interface Scope {
        /** My general list. */
        data object Mine : Scope

        /** My own list for one conversation. */
        data class MineIn(val conversationId: String) : Scope

        /** The list for everyone in a group (admins). */
        data class Group(val conversationId: String) : Scope
    }

    /** What an editing screen needs for one scope. */
    data class EditState(
        /** The list set at this level, null when it has none. */
        val own: List<String>?,
        /**
         * What the level shows now: its own list, or, while it has none, the list it would
         * start from. Editing always starts from this.
         */
        val shown: Resolved,
        /** What a reset gives back: the level below this one. */
        val fallback: Resolved,
    ) {
        val canReset: Boolean get() = own != null
    }

    /**
     * For [Scope.Group] the fallback is the list each member would then see, seen from the admin's own
     * general list: the group has no single list left, which the screen words accordingly.
     */
    fun editState(scope: Scope, levels: Levels): EditState {
        val own: List<String>?
        val below: Levels
        when (scope) {
            Scope.Mine -> {
                own = present(levels.mine)
                // The general list belongs to no conversation: only the built-in emojis are below it.
                below = Levels()
            }
            is Scope.MineIn -> {
                own = present(levels.mineInConversation)
                below = levels.copy(mineInConversation = null)
            }
            // Seen from the group, my own list for it is not what members get.
            is Scope.Group -> {
                own = present(levels.group)
                below = levels.copy(group = null, mineInConversation = null)
            }
        }
        val fallback = resolve(below)
        val shown = own?.let { Resolved(it, source(scope)) } ?: fallback
        return EditState(own, shown, fallback)
    }

    private fun source(scope: Scope) = when (scope) {
        Scope.Mine -> Source.MINE
        is Scope.MineIn -> Source.MINE_IN_CONVERSATION
        is Scope.Group -> Source.GROUP
    }

    /** [list] with [emoji] added at the end. Unchanged when it is already there or the list is full. */
    fun adding(emoji: String, list: List<String>): List<String> =
        if (emoji in list || list.size >= MAX_COUNT) list else list + emoji

    /** A change to one level, ready to send. */
    sealed interface Change {
        /** A sanitized, non-empty list. */
        data class Set(val list: List<String>) : Change

        /** Remove the level's list: the next level applies again. */
        data object Reset : Change

        /** What goes on the wire: the list, or null for a reset. */
        val emojis: List<String>? get() = (this as? Set)?.list
    }

    /**
     * [emojis] (null: reset) as a change to send, sanitized. null when no valid emoji is left: an
     * empty list is never sent (the screen keeps at least one emoji and offers a reset instead).
     */
    fun change(emojis: List<String>?): Change? {
        if (emojis == null) return Change.Reset
        val list = sanitized(emojis)
        return if (list.isEmpty()) null else Change.Set(list)
    }

    /** A list ready to send: one emoji each (what the picker accepts), no repeat, at most [MAX_COUNT]. */
    fun sanitized(list: List<String>): List<String> {
        val out = mutableListOf<String>()
        for (emoji in list) {
            if (emoji in out) continue
            if (emoji.graphemeCount() != 1 || !EmojiInput.isEmoji(emoji) ||
                emoji.codePointCount(0, emoji.length) > EmojiInput.MAX_SCALARS
            ) continue
            out += emoji
        }
        return out.take(MAX_COUNT)
    }

    /** What a double tap on a bubble does (#131): the first quick reaction in effect, put on or taken off. */
    data class DoubleTap(
        val emoji: String,
        /** The reaction is already mine: the double tap takes it off, like a touch on my own capsule. */
        val removes: Boolean,
    )

    /**
     * The double tap on [row], with [quick] the list in effect for its conversation. Null where a message
     * takes no reaction: deleted, system lines, sends not acknowledged yet ([acceptsReplies]).
     * Cases shared with the iPhone: `contract/cases/double_tap.json`.
     */
    fun doubleTap(row: MessageRow, quick: List<String>): DoubleTap? {
        if (!row.acceptsReplies) return null
        val emoji = quick.firstOrNull() ?: BUILT_IN.first()
        return DoubleTap(emoji, row.reactions.any { it.emoji == emoji && it.includesMe })
    }
}
