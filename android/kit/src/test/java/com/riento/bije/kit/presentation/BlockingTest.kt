package com.riento.bije.kit.presentation

import com.riento.bije.kit.Make
import com.riento.bije.kit.net.ApiError
import com.riento.bije.kit.store.ReactionRecord
import com.riento.bije.kit.store.UserRecord
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.Instant

/** Reporting a message, blocking a person (#3, `docs/superpowers/specs/2026-12-26-report-block-design.md`). */
class BlockingTest {
    private fun user(id: String, kind: String = "human", deleted: Boolean = false) = UserRecord(id, id.uppercase(), null, kind, deleted = deleted)

    @Test
    fun onlyAnotherLivingPersonCanBeBlocked() {
        assertTrue(Blocking.canBlock(user("tom"), Make.ME))
        assertFalse("not me", Blocking.canBlock(user(Make.ME), Make.ME))
        assertFalse("not the AI nor its personas", Blocking.canBlock(user("ia", kind = "bot"), Make.ME))
        assertFalse("not bije_app", Blocking.canBlock(user("app", kind = "system"), Make.ME))
        assertFalse("not a deleted account", Blocking.canBlock(user("old", deleted = true), Make.ME))
        assertFalse("not an unknown user", Blocking.canBlock(null, Make.ME))
    }

    @Test
    fun anyoneElsesSentMessageCanBeReportedButSystemLines() {
        assertTrue(Blocking.canReport(row(3)))
        assertFalse("mine", Blocking.canReport(row(3, mine = true)))
        assertFalse("a system line", Blocking.canReport(row(3, kind = "system")))
        assertFalse("not acknowledged", Blocking.canReport(row(null)))
        val deleted = row(3).let { it.copy(message = it.message.copy(deletedAt = Instant.EPOCH)) }
        assertFalse("nothing left to report", Blocking.canReport(deleted))
        assertTrue("the AI's too", Blocking.canReport(row(3).copy(author = user("ia", kind = "bot"))))
    }

    @Test
    fun aBlockedPersonsMessagesAreHiddenInGroupsUntilTapped() {
        val blocked = setOf("tom")
        val theirs = row(3)
        assertTrue(Blocking.hidesMessage(theirs, isGroup = true, blocked = blocked, revealed = emptySet()))
        assertFalse("tapped once", Blocking.hidesMessage(theirs, isGroup = true, blocked = blocked, revealed = setOf(theirs.id)))
        assertFalse("nobody blocked", Blocking.hidesMessage(theirs, isGroup = true, blocked = emptySet(), revealed = emptySet()))
        assertFalse("a direct conversation keeps its history", Blocking.hidesMessage(theirs, isGroup = false, blocked = blocked, revealed = emptySet()))
        assertFalse("mine", Blocking.hidesMessage(row(4, mine = true), isGroup = true, blocked = setOf(Make.ME), revealed = emptySet()))
        assertFalse("a system line", Blocking.hidesMessage(row(5, kind = "system"), isGroup = true, blocked = blocked, revealed = emptySet()))
    }

    @Test
    fun aBlockedPersonsReactionsAreNotShown() {
        val t0 = Instant.ofEpochSecond(1_000)
        val summaries = ReactionSummary.group(
            listOf(
                ReactionRecord("m", "tom", "👍", t0), ReactionRecord("m", "lea", "👍", t0.plusSeconds(1)),
                ReactionRecord("m", "tom", "😂", t0.plusSeconds(2)),
            ),
            me = Make.ME,
        )
        val shown = Blocking.reactions(summaries, setOf("tom"))
        assertEquals("an emoji only they used goes", listOf("👍"), shown.map { it.emoji })
        assertEquals(listOf("lea"), shown.single().reactors.map { it.userId })
        assertEquals(summaries, Blocking.reactions(summaries, emptySet()))
        val r = row(3).copy(reactions = summaries)
        assertEquals(listOf("👍"), Blocking.row(r, setOf("tom")).reactions.map { it.emoji })
        assertTrue("same row when nobody is blocked", Blocking.row(r, emptySet()) === r)
    }

    @Test
    fun aBlockedPersonLeavesTheListsOfPeople() {
        assertEquals(listOf("lea"), Blocking.people(listOf(user("tom"), user("lea")), setOf("tom"), id = { it.id }).map { it.id })
    }

    @Test
    fun theComposerOfADirectConversationWithSomeoneIBlocked() {
        val tom = user("tom")
        assertEquals(Blocking.ComposerState.BlockedByMe("tom", "TOM"), Blocking.composer(isDirect = true, other = tom, blocked = setOf("tom")))
        assertEquals("Tu as bloqué TOM.", (Blocking.composer(true, tom, setOf("tom")) as Blocking.ComposerState.BlockedByMe).text)
        assertEquals(Blocking.ComposerState.Open, Blocking.composer(isDirect = true, other = tom, blocked = emptySet()))
        assertEquals("a group keeps its composer", Blocking.ComposerState.Open, Blocking.composer(isDirect = false, other = tom, blocked = setOf("tom")))
        assertEquals(Blocking.ComposerState.Open, Blocking.composer(isDirect = true, other = null, blocked = setOf("tom")))
    }

    @Test
    fun aRefusedSendSaysNeitherWhoBlockedWhom() {
        assertEquals(Blocking.CANNOT_WRITE, Blocking.refusal(ApiError.Http(403, "blocked", "blocked")))
        assertNull(Blocking.refusal(ApiError.Http(403, "not_member", "x")))
        assertNull(Blocking.refusal(ApiError.Transport("offline")))
        assertEquals("Tu ne peux pas écrire dans cette conversation.", Blocking.CANNOT_WRITE)
        assertEquals("Tu as bloqué Tom. Débloque-le pour lui écrire.", Blocking.blockedByMeRefusal("Tom"))
        assertEquals("Tu ne peux pas ajouter cette personne.", Blocking.addRefusal(ApiError.Http(403, "blocked", "blocked")))
        assertNull(Blocking.addRefusal(ApiError.Http(403, "not_admin", "x")))
        assertEquals("Tom n'a pas pu être ajouté au groupe.", Blocking.skippedMembers(listOf("Tom")))
        assertEquals("Tom, Léa n'ont pas pu être ajoutés au groupe.", Blocking.skippedMembers(listOf("Tom", "Léa")))
    }

    @Test
    fun theReportSheet() {
        assertEquals("Bloquer aussi Tom", Blocking.alsoBlock("Tom"))
        assertEquals("Bloquer Tom", Blocking.blockAction("Tom"))
        assertEquals("Merci, le message a été signalé.", Blocking.REPORTED)
        assertEquals("a reason up to 500 characters", "x".repeat(500), Blocking.reason("x".repeat(600)))
        assertEquals("Insultes", Blocking.reason("Insultes"))
    }

    @Test
    fun termsToAcceptOnlyWhenTheServerSaysSo() {
        val settings = com.riento.bije.kit.model.SettingsDto(termsAccepted = false)
        assertTrue(Terms.mustAccept(com.riento.bije.kit.store.MySettings(settings, supported = true)))
        assertFalse(Terms.mustAccept(com.riento.bije.kit.store.MySettings(settings.copy(termsAccepted = true), supported = true)))
        assertFalse("before the server answered", Terms.mustAccept(com.riento.bije.kit.store.MySettings()))
        assertEquals("https://bije.exemple/conditions.html", com.riento.bije.kit.session.AppConfig.termsUrl("https://bije.exemple/"))
    }
}
