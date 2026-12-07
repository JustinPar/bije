package com.riento.bije.kit.presentation

import com.riento.bije.kit.store.MessageRow
import com.riento.bije.kit.store.ReactionRecord
import com.riento.bije.kit.store.UserRecord
import java.time.Instant

/** One person who reacted with a given emoji. */
data class Reactor(
    val userId: String,
    val reactedAt: Instant,
    /**
     * From the users table (like a message's author), so someone who left the group keeps their
     * name and photo; null only if the user is unknown.
     */
    val user: UserRecord? = null,
)

/** The reactions of one message with one emoji, drawn as a capsule under the bubble. */
data class ReactionSummary(
    val emoji: String,
    /** Me first if I reacted, then by reaction time. */
    val reactors: List<Reactor>,
    val includesMe: Boolean,
) {
    val id: String get() = emoji
    val count: Int get() = reactors.size
    val showsAvatars: Boolean get() = count <= AVATAR_LIMIT

    /**
     * A tap on this capsule under [row] (Telegram style): my reaction with the same emoji, put on, or taken
     * off when it is already mine. Returns whether the tap removes it; null where the message takes no
     * reaction (deleted, sends not acknowledged yet: [acceptsReplies]), and the tap opens « Réactions »
     * instead. A long press always opens « Réactions ». Cases shared with the iPhone and the web:
     * `contract/cases/reaction_capsule_tap.json`.
     */
    fun tapRemoves(row: MessageRow): Boolean? = if (row.acceptsReplies) includesMe else null

    /** The capsules drawn under a bubble: the first ones, then a « +N » capsule for the [hidden] rest. */
    data class Capsules(val shown: List<ReactionSummary>, val hidden: Int)

    companion object {
        /** Up to this many reactors, the capsule shows their mini avatars; above, the count (Telegram style). */
        const val AVATAR_LIMIT = 3

        /**
         * Groups a message's reactions per emoji: most reactors first, then the earliest first reaction.
         * [users] resolves each reactor.
         */
        fun group(reactions: List<ReactionRecord>, me: String, users: Map<String, UserRecord> = emptyMap()): List<ReactionSummary> {
            val byEmoji = LinkedHashMap<String, MutableList<ReactionRecord>>()
            for (reaction in reactions) byEmoji.getOrPut(reaction.emoji) { mutableListOf() } += reaction
            val summaries = byEmoji.map { (emoji, records) ->
                val sorted = records.sortedWith(compareBy({ if (it.userId == me) 0 else 1 }, { it.createdAt }))
                val summary = ReactionSummary(
                    emoji,
                    sorted.map { Reactor(it.userId, it.createdAt, users[it.userId]) },
                    records.any { it.userId == me },
                )
                summary to (records.minOfOrNull { it.createdAt } ?: Instant.MIN)
            }
            // Stable sort: equal counts and first reactions keep their order of appearance.
            return summaries
                .sortedWith(compareByDescending<Pair<ReactionSummary, Instant>> { it.first.count }.thenBy { it.second })
                .map { it.first }
        }

        fun capsules(summaries: List<ReactionSummary>, limit: Int): Capsules {
            val shown = summaries.take(maxOf(limit, 0))
            return Capsules(shown, summaries.size - shown.size)
        }
    }
}

/** The « Réactions » sheet: who reacted with what, filterable per emoji. */
object ReactionDetails {
    data class Filter(
        /** null: « Toutes ». */
        val emoji: String?,
        val count: Int,
    ) {
        val id: String get() = emoji ?: ""
        val label: String get() = "${emoji ?: "Toutes"} $count"
    }

    data class Entry(val userId: String, val emoji: String, val isMine: Boolean, val reactedAt: Instant, val user: UserRecord?) {
        val id: String get() = "$userId|$emoji"
    }

    /** « Toutes » (every reaction), then one filter per emoji in the capsules' order. */
    fun filters(summaries: List<ReactionSummary>): List<Filter> =
        listOf(Filter(null, summaries.sumOf { it.count })) + summaries.map { Filter(it.emoji, it.count) }

    /** My reactions first, then everyone's by reaction time; [emoji] null for all of them. */
    fun entries(summaries: List<ReactionSummary>, me: String, emoji: String?): List<Entry> =
        summaries
            .filter { emoji == null || it.emoji == emoji }
            .flatMap { summary -> summary.reactors.map { Entry(it.userId, summary.emoji, it.userId == me, it.reactedAt, it.user) } }
            .sortedWith(compareBy({ if (it.isMine) 0 else 1 }, { it.reactedAt }))

    /**
     * TalkBack label of the capsules, e.g. « 👍 Léa et Tom, ❤️ 1 personne »: names while the capsule
     * shows avatars and every name is known (me = « toi »), else the count.
     */
    fun accessibilityLabel(summaries: List<ReactionSummary>, me: String): String =
        summaries.joinToString(", ") { summary ->
            val names = summary.reactors.map { if (it.userId == me) "toi" else it.user?.displayName }
            if (summary.showsAvatars && names.isNotEmpty() && names.all { it != null }) {
                "${summary.emoji} ${frenchList(names.filterNotNull())}"
            } else {
                "${summary.emoji} ${summary.count} ${if (summary.count == 1) "personne" else "personnes"}"
            }
        }

    /** « A », « A et B », « A, B et C ». */
    internal fun frenchList(items: List<String>): String {
        if (items.size <= 1) return items.firstOrNull() ?: ""
        return items.dropLast(1).joinToString(", ") + " et " + items.last()
    }
}
