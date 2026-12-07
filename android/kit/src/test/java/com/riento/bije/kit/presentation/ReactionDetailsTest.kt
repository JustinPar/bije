package com.riento.bije.kit.presentation

import com.riento.bije.kit.model.UserDto
import com.riento.bije.kit.store.ReactionRecord
import com.riento.bije.kit.store.UserRecord
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.Instant

class ReactionDetailsTest {
    private val t0 = Instant.ofEpochSecond(1_000_000)

    private fun reaction(user: String, emoji: String, at: Long) = ReactionRecord("m", user, emoji, t0.plusSeconds(at))

    @Test
    fun groupingOrdersByReactorsThenFirstReactionAndPutsMeFirst() {
        val summaries = ReactionSummary.group(
            listOf(
                reaction("lea", "😂", 0), reaction("tom", "❤️", 1), reaction("lea", "❤️", 2),
                reaction("me", "❤️", 3), reaction("max", "👍", 4), reaction("me", "👍", 5),
            ),
            me = "me",
        )
        assertEquals("most reactors first", listOf("❤️", "👍", "😂"), summaries.map { it.emoji })
        assertEquals(listOf(3, 2, 1), summaries.map { it.count })
        assertEquals(listOf(true, true, false), summaries.map { it.includesMe })
        assertEquals("me first, then by reaction time", listOf("me", "tom", "lea"), summaries[0].reactors.map { it.userId })
        assertEquals(listOf("me", "max"), summaries[1].reactors.map { it.userId })
        assertEquals(t0.plusSeconds(1), summaries[0].reactors[1].reactedAt)
    }

    @Test
    fun sameNumberOfReactorsKeepsTheEarliestFirstReactionFirst() {
        val summaries = ReactionSummary.group(listOf(reaction("max", "👍", 4), reaction("lea", "😂", 0), reaction("tom", "🎉", 2)), me = "me")
        assertEquals(listOf("😂", "🎉", "👍"), summaries.map { it.emoji })
    }

    @Test
    fun groupingOfNothing() {
        assertEquals(emptyList<ReactionSummary>(), ReactionSummary.group(emptyList(), me = "me"))
    }

    @Test
    fun avatarsUpToThreeReactorsThenTheCount() {
        val three = ReactionSummary.group(listOf("a", "b", "c").mapIndexed { i, u -> reaction(u, "👍", i.toLong()) }, me = "me")[0]
        assertTrue(three.showsAvatars)
        val four = ReactionSummary.group(listOf("a", "b", "c", "d").mapIndexed { i, u -> reaction(u, "👍", i.toLong()) }, me = "me")[0]
        assertFalse(four.showsAvatars)
        assertEquals(3, ReactionSummary.AVATAR_LIMIT)
    }

    @Test
    fun filtersCountEveryReactionThenEachEmoji() {
        val summaries = ReactionSummary.group(
            listOf(
                reaction("lea", "👍", 0), reaction("tom", "👍", 1), reaction("me", "👍", 2),
                reaction("lea", "❤️", 3), reaction("max", "❤️", 4),
            ),
            me = "me",
        )
        val filters = ReactionDetails.filters(summaries)
        assertEquals(listOf(null, "👍", "❤️"), filters.map { it.emoji })
        assertEquals(listOf(5, 3, 2), filters.map { it.count })
        assertEquals(listOf("Toutes 5", "👍 3", "❤️ 2"), filters.map { it.label })
    }

    @Test
    fun entriesPutMyReactionsFirstThenByTimeAndFilter() {
        val summaries = ReactionSummary.group(
            listOf(
                reaction("lea", "👍", 0), reaction("tom", "❤️", 1), reaction("me", "❤️", 2),
                reaction("max", "👍", 3), reaction("me", "👍", 4),
            ),
            me = "me",
        )
        val all = ReactionDetails.entries(summaries, me = "me", emoji = null)
        assertEquals(listOf("me", "me", "lea", "tom", "max"), all.map { it.userId })
        assertEquals("mine by time too", listOf("❤️", "👍", "👍", "❤️", "👍"), all.map { it.emoji })
        assertEquals(listOf(true, true, false, false, false), all.map { it.isMine })
        val hearts = ReactionDetails.entries(summaries, me = "me", emoji = "❤️")
        assertEquals(listOf("me", "tom"), hearts.map { it.userId })
        assertEquals(emptyList<ReactionDetails.Entry>(), ReactionDetails.entries(summaries, me = "me", emoji = "🎉"))
    }

    private fun user(id: String, name: String) = UserRecord.of(UserDto(id = id, displayName = name))

    @Test
    fun reactorsCarryTheirUserEvenAfterLeavingTheGroup() {
        val lea = user("lea", "Léa")
        val summaries = ReactionSummary.group(listOf(reaction("lea", "👍", 0), reaction("ghost", "👍", 1)), me = "me", users = mapOf("lea" to lea))
        assertEquals("resolved from the users table, null if unknown", listOf(lea, null), summaries[0].reactors.map { it.user })
        val entries = ReactionDetails.entries(summaries, me = "me", emoji = null)
        assertEquals(listOf(lea, null), entries.map { it.user })
    }

    @Test
    fun accessibilityLabelNamesUpToThreeReactorsElseCounts() {
        val users = mapOf("lea" to "Léa", "tom" to "Tom", "a" to "A", "b" to "B", "c" to "C", "d" to "D").mapValues { user(it.key, it.value) }
        val summaries = ReactionSummary.group(
            listOf(
                reaction("lea", "👍", 0), reaction("tom", "👍", 1),
                reaction("ghost", "❤️", 2),
                reaction("a", "😂", 3), reaction("b", "😂", 4), reaction("c", "😂", 5), reaction("d", "😂", 6),
            ),
            me = "me", users = users,
        )
        assertEquals(
            "an unknown reactor falls back to the count",
            "😂 4 personnes, 👍 Léa et Tom, ❤️ 1 personne", ReactionDetails.accessibilityLabel(summaries, me = "me"),
        )
        val mine = ReactionSummary.group(listOf(reaction("lea", "👍", 0), reaction("me", "👍", 1), reaction("tom", "👍", 2)), me = "me", users = users)
        assertEquals("👍 toi, Léa et Tom", ReactionDetails.accessibilityLabel(mine, me = "me"))
    }

    @Test
    fun capsulesBeyondTheLimitBecomeAPlusCapsule() {
        val summaries = ReactionSummary.group(
            listOf("👍", "❤️", "😂", "🎉", "🙏", "🔥").mapIndexed { i, e -> reaction("u$i", e, i.toLong()) }, me = "me",
        )
        val split = ReactionSummary.capsules(summaries, limit = 4)
        assertEquals(listOf("👍", "❤️", "😂", "🎉"), split.shown.map { it.emoji })
        assertEquals("« +2 »: two more emojis", 2, split.hidden)
        val few = ReactionSummary.capsules(summaries.take(4), limit = 4)
        assertEquals(4, few.shown.size)
        assertEquals("no « + » capsule when everything fits", 0, few.hidden)
        assertEquals(5, ReactionSummary.capsules(summaries, limit = 1).hidden)
    }
}
