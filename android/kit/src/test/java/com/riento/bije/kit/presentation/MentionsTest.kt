package com.riento.bije.kit.presentation

import com.riento.bije.kit.store.MemberRecord
import com.riento.bije.kit.store.MemberRow
import com.riento.bije.kit.store.UserRecord
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.time.Instant

class MentionsTest {
    private val names = listOf("Léa", "Marie", "Marie Claire", "Tom", "ia")

    private fun mentioned(text: String) = Mentions.ranges(text, names).map { text.substring(it) }

    /** Same cases as the server's `mentions::tests`. */
    @Test
    fun findsMentionsWithTheServerRules() {
        assertEquals(listOf("@Léa"), mentioned("@Léa tu viens ?"))
        assertEquals(listOf("@léa", "@TOM"), mentioned("salut @léa et @TOM!"))
        assertEquals(listOf("@ia"), mentioned("demande à @ia."))
        assertEquals(listOf("@Tom"), mentioned("(@Tom)"))
        assertEquals("the longest name wins", listOf("@Marie Claire", "@Marie"), mentioned("@Marie Claire et @Marie"))
        assertEquals(listOf("@Marie"), mentioned("@Marie Clairement"))
        assertEquals(listOf<String>(), mentioned("écris à bob@tom.fr"))
        assertEquals(listOf<String>(), mentioned("@Tommy"))
        assertEquals(listOf<String>(), mentioned("@ian"))
    }

    /** Ranges are UTF-16 indexes of the Kotlin string, so emoji before a mention do not shift it. */
    @Test
    fun rangesAreUtf16IndexesPastEmoji() {
        val text = "👨‍👩‍👧 @Tom 🙂"
        val ranges = Mentions.ranges(text, names)
        assertEquals(listOf("@Tom"), ranges.map { text.substring(it) })
        assertEquals(text.indexOf('@'), ranges[0].first)
    }

    @Test
    fun composerQuery() {
        assertEquals("", MentionComposer.query("Salut @"))
        assertEquals("Ma", MentionComposer.query("Salut @Ma"))
        assertEquals("Marie Cl", MentionComposer.query("@Marie Cl"))
        assertNull(MentionComposer.query("Salut"))
        assertNull("inside a word", MentionComposer.query("mail bob@tom"))
        assertNull(MentionComposer.query("@Léa\nça va"))
    }

    @Test
    fun suggestionsIgnoreCaseAndAccents() {
        assertEquals(listOf("ia", "Léa", "Marie", "Marie Claire", "Tom"), MentionComposer.suggestions("", names))
        assertEquals(listOf("Léa"), MentionComposer.suggestions("lea", names))
        assertEquals("a later word matches too", listOf("Marie Claire"), MentionComposer.suggestions("cla", names))
        assertEquals(listOf("Marie Claire"), MentionComposer.suggestions("Marie C", names))
        assertEquals("a completed mention closes the list", listOf<String>(), MentionComposer.suggestions("Léa ", names))
    }

    /** « ia » leads the list whenever it matches, and every match is listed (no cap: the list scrolls). */
    @Test
    fun botComesFirstWhenItMatches() {
        val crowd = listOf("Alice", "Bob", "Chloé", "Damien", "Eva", "Inès", "ia", "Zoé")
        assertEquals(listOf("ia", "Alice", "Bob", "Chloé", "Damien", "Eva", "Inès", "Zoé"), MentionComposer.suggestions("", crowd))
        assertEquals(listOf("ia", "Inès"), MentionComposer.suggestions("i", crowd))
        assertEquals(listOf("ia", "Inès"), MentionComposer.suggestions("I", listOf("Inès", "ia")))
        assertEquals("no « ia » when it does not match", listOf("Eva"), MentionComposer.suggestions("e", crowd))
    }

    /** The AI personas come right after « ia », before people (spec 2026-10-12-ai-personas-design.md). */
    @Test
    fun personasFollowIaBeforePeople() {
        val crowd = listOf("Alice", "iavener", "ia", "Inès", "iada")
        val bots = listOf("ia", "iavener", "iada")
        assertEquals(listOf("ia", "iada", "iavener", "Alice", "Inès"), MentionComposer.suggestions("", crowd, bots))
        assertEquals(listOf("iavener"), MentionComposer.suggestions("iav", crowd, bots))
        assertEquals(listOf("iada", "Inès"), MentionComposer.suggestions("i", listOf("Inès", "iada"), listOf("iada")))
    }

    /** #86: the « @ » list never offers a deleted account, nor me. */
    @Test
    fun candidatesLeaveOutMeAndDeletedAccounts() {
        fun row(id: String, name: String, deleted: Boolean = false) =
            MemberRow(MemberRecord("g", id, "member", Instant.EPOCH, 0, null), UserRecord(id, name, null, "human", deleted = deleted))
        val members = listOf(row("me", "Moi"), row("lea", "Léa"), row("old", "Compte supprimé", deleted = true), row("tom", "Tom"))
        assertEquals(listOf("Léa", "Tom"), MentionComposer.candidates(members, me = "me"))
    }

    @Test
    fun completionReplacesTheQuery() {
        assertEquals("Salut @Marie Claire ", MentionComposer.complete("Salut @ma", "Marie Claire"))
        assertEquals("Salut", MentionComposer.complete("Salut", "Tom"))
    }

    @Test
    fun menuPutsPeopleFirstAndFoldsTheAiUntilALetterIsTyped() {
        val names = listOf("Zoé", "venAIr", "Alice", "ia", "ratafarAI")
        val bots = listOf("venAIr", "ratafarAI")
        assertEquals(MentionComposer.Menu(listOf("Alice", "Zoé"), listOf("ia", "ratafarAI", "venAIr")), MentionComposer.menu("", names, bots))
        assertEquals(MentionComposer.Menu(listOf("venAIr"), emptyList()), MentionComposer.menu("ven", names, bots))
        assertEquals(MentionComposer.Menu(listOf("Alice", "Bob"), emptyList()), MentionComposer.menu("", listOf("Bob", "Alice")))
    }
}
