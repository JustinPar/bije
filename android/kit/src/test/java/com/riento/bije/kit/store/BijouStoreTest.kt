package com.riento.bije.kit.store

import com.riento.bije.kit.Fixture
import com.riento.bije.kit.Make
import com.riento.bije.kit.model.BijeJson
import com.riento.bije.kit.model.BijouCounts
import com.riento.bije.kit.model.BijouDto
import com.riento.bije.kit.model.BijouPage
import com.riento.bije.kit.model.BijouStatus
import com.riento.bije.kit.model.BijouSuggestionsResponse
import com.riento.bije.kit.model.BijouWhen
import com.riento.bije.kit.model.CalendarFeedDto
import com.riento.bije.kit.model.EventPayload
import com.riento.bije.kit.model.MY_STATUS_ABSENT
import com.riento.bije.kit.model.MessageDto
import com.riento.bije.kit.model.Snapshot
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import java.time.Instant

/** Bijoux in the local cache: cards of messages, the cached Bijoux of the tab (BijeKit `BijouStoreTests`). */
@RunWith(RobolectricTestRunner::class)
class BijouStoreTest {
    private val store = Store.inMemory()

    /** The fixture card, in conversation [conversationId] at [seq]. */
    private fun card(id: String = "card-1", conversationId: String = "g", seq: Long = 1): MessageDto =
        Fixture.decode<MessageDto>("bijou_message").copy(id = id, conversationId = conversationId, seq = seq)

    private fun bijou(): BijouDto = Fixture.decode("bijou")

    private fun twoGroups(messages: List<MessageDto>) = Make.snapshot().let {
        Snapshot(
            users = it.users,
            conversations = listOf(Make.conversation("g", lastSeq = 5), Make.conversation("h", lastSeq = 5)),
            members = listOf(Make.member("g", Make.ME), Make.member("h", Make.ME)),
            messages = messages,
        )
    }

    private fun updated(message: MessageDto, id: Long = 10) =
        store.applyEvents(listOf(Make.event(id, EventPayload.MessageUpdated(message), message.conversationId)), id, Make.ME)

    @Test
    fun fixturesDecode() {
        val b = bijou()
        assertEquals("Les 30 ans de Rob", b.title)
        assertEquals(BijouCounts(going = 1, maybe = 0, invited = 1), b.counts)
        assertEquals(BijouStatus.GOING, b.myStatus)
        assertTrue(b.isPublic)
        assertEquals(1600, b.banner?.width)
        val m = card()
        assertEquals("bijou", m.kind)
        assertEquals(true, m.bijou?.visible)
        assertTrue(m.bijou!!.hasMyStatus)
        assertEquals(BijouStatus.GOING, m.bijou!!.status)
        val h = Fixture.decode<MessageDto>("bijou_message_hidden")
        assertEquals(false, h.bijou?.visible)
        assertNull(h.bijou?.location)
        assertNull(h.bijou?.counts)
        assertTrue("an explicit null is a key", h.bijou!!.hasMyStatus)
        assertNull(h.bijou!!.myStatus)
        val s = Fixture.decode<BijouSuggestionsResponse>("bijou_suggestion").suggestions.single()
        assertFalse(s.yesUserIds.isEmpty())
        assertEquals("Bière", s.title)
        val f = Fixture.decode<CalendarFeedDto>("calendar_feed")
        assertTrue(f.url.startsWith("webcal://"))
        assertTrue(f.httpsUrl.startsWith("https://"))
        assertFalse(f.offered)
        val page = Fixture.decode<BijouPage>("bijoux_page")
        assertEquals(1, page.bijoux.size)
        assertNotNull(page.next)
    }

    @Test
    fun aCardWithoutMyStatusKeyReadsAbsentAndAnUnknownStatusReadsNoAnswer() {
        val json = Fixture.text("bijou_message").replace(""","my_status":"going"""", "")
        val event = BijeJson.decodeFromString(MessageDto.serializer(), json)
        assertEquals(MY_STATUS_ABSENT, event.bijou!!.myStatus)
        assertFalse(event.bijou!!.hasMyStatus)
        assertNull(event.bijou!!.status)
        val odd = BijeJson.decodeFromString(BijouDto.serializer(), Fixture.text("bijou").replace(""""my_status":"going"""", """"my_status":"later"""").replace(""""visibility":"public"""", """"visibility":"secret""""))
        assertNull(odd.status)
        assertFalse(odd.isPublic)
    }

    @Test
    fun aSharedUpdateKeepsMyStatus() {
        store.applySnapshot(twoGroups(listOf(card())), cursor = 1)
        val event = BijeJson.decodeFromString(MessageDto.serializer(), Fixture.text("bijou_message").replace(""","my_status":"going"""", ""))
            .let { it.copy(id = "card-1", conversationId = "g", seq = 1, bijou = it.bijou!!.copy(counts = BijouCounts(2, 0, 0))) }
        updated(event)
        val stored = store.message("card-1")!!.bijou!!
        assertEquals(BijouStatus.GOING, stored.myStatus)
        assertEquals(2, stored.counts?.going)
    }

    @Test
    fun aNewCardWithoutMyStatusTakesItFromTheCachedBijou() {
        store.applySnapshot(twoGroups(emptyList()), cursor = 1)
        store.saveBijoux(listOf(bijou()))
        val event = BijeJson.decodeFromString(MessageDto.serializer(), Fixture.text("bijou_message").replace(""","my_status":"going"""", ""))
            .copy(id = "card-new", conversationId = "g", seq = 2)
        assertFalse(event.bijou!!.hasMyStatus)
        store.applyEvents(listOf(Make.event(10, EventPayload.MessageNew(event), "g")), 10, Make.ME)
        assertEquals(BijouStatus.GOING, store.message("card-new")!!.bijou!!.myStatus)
    }

    @Test
    fun anExplicitNullMyStatusClears() {
        store.applySnapshot(twoGroups(listOf(card())), cursor = 1)
        updated(card().let { it.copy(bijou = it.bijou!!.copy(myStatus = null)) })
        val stored = store.message("card-1")!!.bijou!!
        assertNull(stored.myStatus)
        assertTrue("the null survives the JSON column", stored.hasMyStatus)
    }

    @Test
    fun aReducedCardNeverReplacesAFullOne() {
        store.applySnapshot(twoGroups(listOf(card())), cursor = 1)
        val reduced = card().let { it.copy(bijou = it.bijou!!.copy(visible = false, location = null, counts = null, goingPreview = emptyList(), myStatus = MY_STATUS_ABSENT)) }
        updated(reduced)
        val stored = store.message("card-1")!!.bijou!!
        assertTrue(stored.visible)
        assertEquals("Le Perchoir", stored.location)
        assertEquals(BijouStatus.GOING, stored.myStatus)
    }

    @Test
    fun applyMyBijouStatusPatchesEveryCardAndTheCachedBijou() {
        store.applySnapshot(twoGroups(listOf(card("c1", "g"), card("c2", "h"))), cursor = 1)
        store.saveBijoux(listOf(bijou()))
        store.applyMyBijouStatus(bijou().id, BijouStatus.MAYBE)
        assertEquals(BijouStatus.MAYBE, store.message("c1")!!.bijou!!.myStatus)
        assertEquals(BijouStatus.MAYBE, store.message("c2")!!.bijou!!.myStatus)
        assertEquals(BijouStatus.MAYBE, store.bijou(bijou().id)!!.myStatus)
    }

    @Test
    fun aBijouMessageWithoutItsCardDecodesAndShowsItsTitle() {
        val json = Fixture.text("bijou_message").substringBefore(""","bijou":{""") + "}"
        val message = BijeJson.decodeFromString(MessageDto.serializer(), json).copy(conversationId = "g", seq = 1)
        assertNull(message.bijou)
        assertTrue(message.body.startsWith("💎 Bijou : Les 30 ans de Rob"))
        store.applySnapshot(twoGroups(listOf(message)), cursor = 1)
        assertNull(store.message(message.id)!!.bijou)
        val row = store.db.read { Queries.conversationList(it, Make.ME) }.single { it.id == "g" }
        assertEquals("💎 Les 30 ans de Rob", row.lastMessage?.text)
    }

    @Test
    fun theListPreviewOfACard() {
        store.applySnapshot(twoGroups(listOf(card())), cursor = 1)
        val row = store.db.read { Queries.conversationList(it, Make.ME) }.single { it.id == "g" }
        assertEquals("💎 Les 30 ans de Rob", row.lastMessage?.text)
    }

    @Test
    fun upcomingAndPastQueries() {
        val now = Instant.parse("2026-10-20T10:00:00Z")
        val base = bijou()
        val endedByEnd = base.copy(id = "a", startsAt = now.minusSeconds(3600), endsAt = now.minusSeconds(60))
        val endedBySixHours = base.copy(id = "b", startsAt = now.minusSeconds(7 * 3600), endsAt = null)
        val upcoming = base.copy(id = "c", startsAt = now.plusSeconds(3600), endsAt = null)
        val later = base.copy(id = "d", startsAt = now.plusSeconds(7200), endsAt = null)
        store.saveBijoux(listOf(later, endedByEnd, upcoming, endedBySixHours))
        assertEquals(listOf("c", "d"), store.bijoux(BijouWhen.UPCOMING, now).map { it.id })
        assertEquals("latest start first", listOf("a", "b"), store.bijoux(BijouWhen.PAST, now).map { it.id })
    }

    @Test
    fun aFreshFirstPageReplacesTheCachedListAndFillsReducedCards() {
        val now = Instant.parse("2026-10-20T10:00:00Z")
        val hidden = Fixture.decode<MessageDto>("bijou_message_hidden").copy(conversationId = "g", seq = 2)
        store.applySnapshot(twoGroups(listOf(card(), hidden)), cursor = 1)
        val gone = bijou().copy(id = "gone", startsAt = now.plusSeconds(3600))
        store.saveBijoux(listOf(gone), now = now)
        val surprise = bijou().copy(id = hidden.bijou!!.id, title = "Surprise pour Rob", visibility = "private", location = "Chez Zoé", myStatus = BijouStatus.INVITED)
        store.saveBijoux(listOf(surprise), replacing = BijouWhen.UPCOMING, now = now)
        assertNull(store.bijou("gone"))
        val filled = store.message(hidden.id)!!.bijou!!
        assertTrue(filled.visible)
        assertEquals("Chez Zoé", filled.location)
        assertEquals(BijouStatus.INVITED, filled.myStatus)
    }

    @Test
    fun deletingABijouHidesItsCards() {
        store.applySnapshot(twoGroups(listOf(card())), cursor = 1)
        store.saveBijoux(listOf(bijou()))
        store.deleteBijou(bijou().id)
        assertNull(store.bijou(bijou().id))
        val stored = store.message("card-1")!!.bijou!!
        assertFalse(stored.visible)
        assertNull(stored.location)
        assertNull(stored.counts)
        assertEquals("Les 30 ans de Rob", stored.title)
    }

    /** In a Bijou's discussion the name, photo and description are the Bijou's; its organizers keep the AI settings. */
    @Test
    fun aBijouDiscussionKeepsOnlyTheAiSettingsForItsOrganizers() {
        store.applySnapshot(
            Snapshot(
                users = Make.snapshot().users, conversations = listOf(Make.conversation("d").copy(bijouId = "b1")),
                members = listOf(Make.member("d", Make.ME, role = "admin")),
            ),
            cursor = 1,
        )
        val details = store.db.read { Queries.conversationDetails(it, "d", Make.ME) }!!
        assertEquals("b1", details.bijouId)
        assertFalse(details.canEditGroup)
        assertFalse(details.canChangeVisibility)
        assertTrue(details.canEditAi)
        assertEquals(com.riento.bije.kit.presentation.ConversationKind.Bijou, details.kind)
    }

    @Test
    fun bijouEventsStoreNothing() {
        store.applySnapshot(twoGroups(emptyList()), cursor = 1)
        val events = listOf(
            Make.event(2, EventPayload.BijouChanged("b1"), null),
            Make.event(3, EventPayload.BijouSuggestionChanged("g"), null),
        )
        assertEquals(ApplyOutcome.APPLIED, store.applyEvents(events, 3, Make.ME))
        assertEquals(3L, store.cursor())
        assertTrue(store.bijoux(BijouWhen.UPCOMING).isEmpty())
    }

    @Test
    fun aSyncResetAndALogoutForgetTheCachedBijoux() {
        store.saveBijoux(listOf(bijou()))
        store.purgeMirror()
        assertNull(store.bijou(bijou().id))
        store.saveBijoux(listOf(bijou()))
        store.wipeAll()
        assertNull(store.bijou(bijou().id))
    }
}
