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
    fun aRefusalSaysCannotWriteAboveTheComposerUntilMyListChanges() {
        val tom = user("tom")
        assertEquals(Blocking.ComposerState.CannotWrite, Blocking.composer(isDirect = true, other = tom, blocked = emptySet(), refusedUnder = emptySet()))
        assertEquals("a group too", Blocking.ComposerState.CannotWrite, Blocking.composer(false, null, setOf("lea"), refusedUnder = setOf("lea")))
        assertEquals("my list changed since", Blocking.ComposerState.Open, Blocking.composer(true, tom, setOf("lea"), refusedUnder = emptySet()))
        assertEquals("no refusal", Blocking.ComposerState.Open, Blocking.composer(true, tom, emptySet(), refusedUnder = null))
        assertEquals(
            "the bar of a person I blocked says enough",
            Blocking.ComposerState.BlockedByMe("tom", "TOM"), Blocking.composer(true, tom, setOf("tom"), refusedUnder = setOf("tom")),
        )
        assertFalse("no quick reactions next to that bar", Blocking.offersQuickReactions(Blocking.ComposerState.BlockedByMe("tom", "TOM")))
        assertTrue(Blocking.offersQuickReactions(Blocking.ComposerState.CannotWrite))
        assertTrue(Blocking.offersQuickReactions(Blocking.ComposerState.Open))
    }

    @Test
    fun blockedPeopleAndTheConfirmation() {
        assertEquals("TOM", Blocking.blockedName(user("tom")))
        assertEquals("Personne inconnue", Blocking.blockedName(null))
        assertEquals("Bloquer Tom ?", Blocking.confirmTitle("Tom"))
        assertEquals(
            "Une personne bloquée ne peut plus t'écrire en privé ni t'ajouter à un groupe, et ses messages de groupe sont masqués. Elle n'est pas prévenue.",
            Blocking.BLOCKED_PEOPLE_HELP,
        )
    }

    @Test
    fun signalerAndBloquerWaitForAServerThatKnowsBlocks() {
        val ms = { dto: com.riento.bije.kit.model.SettingsDto -> com.riento.bije.kit.store.MySettings(dto, supported = true) }
        assertTrue(Blocking.isAvailable(ms(com.riento.bije.kit.model.SettingsDto(blockedUserIds = emptyList()))))
        assertFalse("settings without blocked_user_ids", Blocking.isAvailable(ms(com.riento.bije.kit.model.SettingsDto())))
        assertFalse("before the server answered", Blocking.isAvailable(com.riento.bije.kit.store.MySettings()))
    }

    @Test
    fun aRefusedSendSaysNeitherWhoBlockedWhom() {
        assertEquals(Blocking.CANNOT_WRITE, Blocking.refusal(ApiError.Http(403, "blocked", "blocked")))
        assertNull(Blocking.refusal(ApiError.Http(403, "not_member", "x")))
        assertNull(Blocking.refusal(ApiError.Transport("offline")))
        assertEquals("Tu ne peux pas écrire dans cette conversation.", Blocking.CANNOT_WRITE)
        assertEquals("Tu ne peux pas ajouter cette personne.", Blocking.addRefusal(ApiError.Http(403, "blocked", "blocked")))
        assertNull(Blocking.addRefusal(ApiError.Http(403, "not_admin", "x")))
    }

    @Test
    fun theReportSheet() {
        assertEquals("Bloquer aussi Tom", Blocking.alsoBlock("Tom"))
        assertEquals("Bloquer Tom", Blocking.blockAction("Tom"))
        assertEquals("Merci, le message a été signalé.", Blocking.REPORTED)
        assertEquals("Signaler ce message", Blocking.REPORT_TITLE)
        assertEquals("Le message est transmis à l'exploitant du serveur, qui l'examine sous 24 h.", Blocking.REPORT_INTRO)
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
        assertEquals("Lire les conditions d'utilisation", Terms.READ)
        assertEquals("Bienvenue sur Bije", Terms.WELCOME)
        assertEquals("Avant de commencer, trois règles pour que chacun s'y sente bien.", Terms.INTRO)
        assertEquals("J'accepte et je continue", Terms.ACCEPT)
        assertEquals(
            listOf(
                Terms.Rule("Respecte les autres", "Pas de haine, de harcèlement ni de menaces."),
                Terms.Rule("Rien d'illégal ni de choquant", "Aucun contenu sexuel non consenti, violent ou illégal."),
                Terms.Rule("Signale, bloque", "Un message signalé est examiné sous 24 h, et son auteur peut être exclu."),
            ),
            Terms.RULES,
        )
    }
}
