package com.riento.bije.kit.presentation

import com.riento.bije.kit.Make
import com.riento.bije.kit.model.ImageDto
import com.riento.bije.kit.model.MessageDto
import com.riento.bije.kit.model.PollDto
import com.riento.bije.kit.model.PollOptionDto
import com.riento.bije.kit.store.Queries
import com.riento.bije.kit.store.Store
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import java.time.Instant

@RunWith(RobolectricTestRunner::class)
class LocalAlertTest {
    private val now = Make.t0.plusSeconds(3600)
    private val group = LocalAlert.Conversation("group", "Famille", mutedUntil = null)
    private val direct = LocalAlert.Conversation("direct", null, mutedUntil = null)
    private val distantFuture = Instant.parse("4001-01-01T00:00:00Z")

    private fun message(body: String = "Salut", kind: String = "text", author: String = "tom", age: Long = 5): MessageDto =
        Make.message("m1", "g", seq = 1, author = author, body = body, createdAt = now.minusSeconds(age), kind = kind)

    private fun content(
        message: MessageDto, conversation: LocalAlert.Conversation, authorIsHuman: Boolean = true,
        names: List<String> = listOf("Tom", "Marie Claire"),
    ) = LocalAlert.content(message, Make.ME, myName = "Marie", memberNames = names, authorName = "Tom",
        authorIsHuman = authorIsHuman, conversation = conversation, now = now)

    @Test
    fun textLikeThePush() {
        assertEquals(LocalAlert.Content("m1", "g", "Tom dans Famille", "Salut"), content(message(), group))
        assertEquals("Tom", content(message(), direct)?.title)
        assertEquals("📷 Photo", content(message(kind = "image"), direct)?.body)
        val animated = message(body = "Légende ignorée", kind = "image").copy(image = ImageDto("image/gif", 10, 10, animated = true))
        assertEquals("GIF", content(animated, direct)?.body)
        val long = "a".repeat(200)
        assertEquals("a".repeat(180) + "…", content(message(body = long), direct)?.body)
    }

    @Test
    fun pollReadsByItsQuestion() {
        val fallback = "📊 Sondage : Où dîner ?\n• Pizza\n• Sushis\n(Mets Bije à jour pour voter.)"
        val poll = message(body = fallback, kind = "poll")
            .copy(poll = PollDto("Où dîner ?", options = listOf(PollOptionDto("o1", "Pizza"), PollOptionDto("o2", "Sushis"))))
        assertEquals("📊 Où dîner ?", content(poll, group)?.body)
        // Without its poll object (an older server): the question from the fallback body.
        assertEquals("📊 Où dîner ?", content(message(body = fallback, kind = "poll"), group)?.body)
    }

    @Test
    fun namesTheAuthorsAgentLikeThePush() {
        val sent = message().copy(viaAgent = true)
        assertEquals("Tom (via son IA) dans Famille", content(sent, group)?.title)
        assertEquals("Tom (via son IA)", content(sent, direct)?.title)
        assertEquals("Tom (via son IA) te mentionne dans Famille", content(sent.copy(body = "Coucou @Marie"), group)?.title)
    }

    @Test
    fun mineSystemAndOldMessagesNeverAlert() {
        assertNull(content(message(author = Make.ME), group))
        assertNull(content(message(kind = "system"), group))
        assertNull(content(message(age = LocalAlert.MAX_AGE_SECONDS + 1), group))
    }

    @Test
    fun muteSilencesUnlessIAmMentioned() {
        val muted = LocalAlert.Conversation("group", "Famille", mutedUntil = now.plusSeconds(60))
        assertNull(content(message(), muted))
        assertEquals("Tom te mentionne dans Famille", content(message(body = "@Marie tu viens ?"), muted)?.title)
        assertEquals("Tom te mentionne", content(message(body = "@marie."), direct)?.title)
        // A finished silence no longer silences.
        val past = LocalAlert.Conversation("group", "Famille", mutedUntil = now.minusSeconds(60))
        assertNotNull(content(message(), past))
    }

    @Test
    fun aLongerNameIsNotAMentionOfMine() {
        val muted = LocalAlert.Conversation("group", "Famille", mutedUntil = distantFuture)
        assertNull(content(message(body = "@Marie Claire tu viens ?"), muted))
    }

    /** #261: `@La Reine` typed by hand mentions me when it is my nickname in this group; the title names the author. */
    @Test
    fun myNicknameMentionsMeAndTheAuthorShowsTheirs() {
        val muted = LocalAlert.Conversation("group", "Famille", mutedUntil = distantFuture)
        val people = mapOf(Make.ME to memberName("Marie", "La Reine", null), "tom" to memberName("Tom", "Le Baron", null))
        val alert = LocalAlert.content(
            message("@la reine tu viens ?"), Make.ME, myName = "Marie", memberNames = emptyList(),
            authorName = "Le Baron @Tom", authorIsHuman = true, conversation = muted, now = now, people = people,
        )
        assertEquals("Le Baron @Tom te mentionne dans Famille", alert?.title)
    }

    /** #261: my nickname « Léa » and a real Léa in the group: « @Léa » is her, so a muted group stays silent for me. */
    @Test
    fun aRealNameWinsATieWithMyNickname() {
        val muted = LocalAlert.Conversation("group", "Famille", mutedUntil = distantFuture)
        val people = mapOf(
            Make.ME to memberName("Rob", "Léa", null), "lea" to memberName("Léa", null, null), "tom" to memberName("Tom", null, null),
        )
        assertNull(
            LocalAlert.content(
                message("@Léa tu viens ?"), Make.ME, myName = "Rob", memberNames = emptyList(),
                authorName = "Tom", authorIsHuman = true, conversation = muted, now = now, people = people,
            ),
        )
    }

    @Test
    fun theBotNeverMentions() {
        val muted = LocalAlert.Conversation("group", "Famille", mutedUntil = distantFuture)
        assertNull(content(message(body = "@Marie voilà"), muted, authorIsHuman = false))
    }

    @Test
    fun queryReadsNamesAndMuteFromTheStore() {
        val store = Store.inMemory()
        store.applySnapshot(Make.snapshot(), cursor = 1)
        val alerts = store.db.read { Queries.localAlerts(it, listOf(message()), me = Make.ME, now = now) }
        assertEquals(listOf("Tom dans Groupe"), alerts.map { it.title })
    }

    // SyncEngineIncomingTests (same Swift file) is a sync test: see sync/SyncEngineTest.incomingMessagesFromOthersAreReported.
}
