package com.riento.bije.kit.session

import com.riento.bije.kit.FakeApiClient
import com.riento.bije.kit.FakeSocketClient
import com.riento.bije.kit.Fixture
import com.riento.bije.kit.Make
import com.riento.bije.kit.model.BijouDto
import com.riento.bije.kit.model.BijouForm
import com.riento.bije.kit.model.BijouPage
import com.riento.bije.kit.model.BijouStatus
import com.riento.bije.kit.model.BijouSuggestionDto
import com.riento.bije.kit.model.BijouSuggestionsResponse
import com.riento.bije.kit.model.BijouWhen
import com.riento.bije.kit.model.CalendarFeedDto
import com.riento.bije.kit.model.EventPayload
import com.riento.bije.kit.model.MessageDto
import com.riento.bije.kit.model.Snapshot
import com.riento.bije.kit.model.SyncResponse
import com.riento.bije.kit.model.UploadResponse
import com.riento.bije.kit.net.ApiError
import com.riento.bije.kit.net.MediaPurpose
import com.riento.bije.kit.store.Store
import com.riento.bije.kit.waitUntil
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.jsonPrimitive
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import java.time.Instant

/** The Bijou actions of a session (BijeKit `BijouSessionTests`). */
@RunWith(RobolectricTestRunner::class)
class BijouSessionTest {
    private val now = Instant.parse("2026-10-20T10:00:00Z")
    private val store = Store.inMemory()
    private val api = FakeApiClient()
    private val socket = FakeSocketClient()
    private val live = LiveSession(Make.ME, "https://bije.pariente.org", store, api, InMemoryTokenStore("tok"), socket, clock = { now })
    private val bijoux get() = live.bijoux

    private val invited: BijouDto = Fixture.decode<BijouDto>("bijou").copy(id = "b1", myStatus = BijouStatus.INVITED, visibility = "private")
    private val feed = CalendarFeedDto("webcal://bije.pariente.org/agenda/t.ics", "https://bije.pariente.org/agenda/t.ics", offered = false)
    private val form = BijouForm(title = "Bière", startsAt = now.plusSeconds(86400))

    @After
    fun tearDown() = live.stop()

    private fun card(id: String, conversationId: String = "g"): MessageDto = Fixture.decode<MessageDto>("bijou_message").let {
        it.copy(id = id, conversationId = conversationId, seq = 1, bijou = it.bijou!!.copy(id = "b1", myStatus = BijouStatus.INVITED))
    }

    private fun withCard() = store.applySnapshot(
        Make.snapshot().let { Snapshot(it.users, it.conversations, it.members, listOf(card("m1"))) }, cursor = 1,
    )

    private fun http(status: Int, code: String) = ApiError.Http(status, code, "")

    /** Spec 2026-11-20-conversation-bijoux-design.md: the « Bijoux » of a conversation's « Infos ». */
    @Test
    fun theBijouxOfAConversationAreFetchedEachTimeAndTheirChangesTold() = runBlocking<Unit> {
        api.conversationBijouxHandler = { listOf(invited) }
        assertEquals(listOf("b1"), bijoux.ofConversation("g").map { it.id })
        assertEquals("conversationBijoux:g", api.calls.last())
        assertNull(store.bijou("b1"))
        // A server older than the route: the error reaches the screen, which hides the section.
        api.conversationBijouxHandler = { throw http(404, "not_found") }
        try {
            bijoux.ofConversation("g")
            fail("expected ApiError")
        } catch (e: ApiError) {
            assertEquals(404, e.status)
        }
        // A `bijou.changed`, once the Bijou is refetched, is told to the lists the store does not hold.
        val told = async(start = CoroutineStart.UNDISPATCHED) { bijoux.changes.first() }
        api.bijouHandler = { invited }
        bijoux.refresh(listOf("b1"))
        assertEquals("b1", told.await())
    }

    @Test
    fun aGoingNeverTouchesTheAgendaBije() = runBlocking<Unit> {
        // No Agenda Bije offer after « Je participe » (#253): the answer never reads nor marks the feed.
        api.bijouAction = { _, _ -> invited.copy(myStatus = BijouStatus.GOING) }
        api.calendarFeedResult = Result.success(feed)
        bijoux.respond(invited, BijouStatus.GOING)
        assertEquals(0, api.calls.count { it.startsWith("calendarFeed") })
    }

    @Test
    fun anAnswerPatchesTheCardsAndTheBadge() = runBlocking<Unit> {
        withCard()
        store.saveBijoux(listOf(invited))
        bijoux.refreshBadge()
        assertEquals(1, bijoux.badge.value)
        api.bijouAction = { _, _ -> invited.copy(myStatus = BijouStatus.MAYBE) }
        bijoux.respond(invited, BijouStatus.MAYBE)
        assertEquals(BijouStatus.MAYBE, store.message("m1")!!.bijou!!.myStatus)
        assertEquals(BijouStatus.MAYBE, store.bijou("b1")!!.myStatus)
        assertEquals(0, bijoux.badge.value)
    }

    @Test
    fun bijouChangedRefetchesAndA404DropsIt() {
        withCard()
        store.saveBijoux(listOf(invited))
        // The list no longer has it either (a list that still had it would make it visible again).
        api.bijouxHandler = { _, _ -> BijouPage() }
        api.suggestionsResult = Result.success(emptyList())
        api.bijouHandler = { throw http(404, "not_found") }
        api.syncResults += Result.success(SyncResponse(events = listOf(Make.event(9, EventPayload.BijouChanged("b1"), null)), cursor = 9))
        live.start()
        waitUntil("dropped") { "b1" in bijoux.unavailable.value }
        assertNull(store.bijou("b1"))
        assertEquals(false, store.message("m1")!!.bijou!!.visible)
        waitUntil("badge recomputed") { bijoux.badge.value == 0 }
        assertTrue(api.calls.contains("bijou:get:b1"))
    }

    @Test
    fun aReducedCardFromAnEventIsRefetchedAndFilled() {
        val hidden = Fixture.decode<MessageDto>("bijou_message_hidden").copy(conversationId = "g", seq = 2)
        store.applySnapshot(Make.snapshot(), cursor = 1)
        val visible = invited.copy(id = hidden.bijou!!.id, title = "Surprise pour Rob", location = "Chez Zoé")
        api.bijouHandler = { visible }
        api.bijouxHandler = { _, _ -> BijouPage() }
        api.syncResults += Result.success(SyncResponse(events = listOf(Make.event(9, EventPayload.MessageNew(hidden), "g")), cursor = 9))
        live.start()
        waitUntil("filled") { store.message(hidden.id)?.bijou?.visible == true }
        assertEquals("Chez Zoé", store.message(hidden.id)!!.bijou!!.location)
        assertEquals(BijouStatus.INVITED, store.message(hidden.id)!!.bijou!!.myStatus)
    }

    @Test
    fun theSuggestionEventReloadsThem() {
        val suggestion = Fixture.decode<BijouSuggestionsResponse>("bijou_suggestion").suggestions.single()
        api.bijouxHandler = { _, _ -> BijouPage() }
        api.suggestionsResult = Result.success(emptyList())
        store.applySnapshot(Make.snapshot(), cursor = 1)
        live.start()
        waitUntil("first load") { api.calls.contains("suggestions") }
        api.suggestionsResult = Result.success(listOf(suggestion))
        api.syncResults += Result.success(SyncResponse(events = listOf(Make.event(9, EventPayload.BijouSuggestionChanged("g"), null)), cursor = 9))
        socket.emit(com.riento.bije.kit.net.SocketEvent.Poke)
        waitUntil("reloaded") { bijoux.suggestions.value == listOf(suggestion) }
    }

    @Test
    fun theSessionLoadsTheUpcomingBijouxWhenItStarts() {
        api.bijouxHandler = { whenParam, _ -> BijouPage(if (whenParam == BijouWhen.UPCOMING) listOf(invited) else emptyList()) }
        api.suggestionsResult = Result.success(emptyList())
        live.start()
        waitUntil("badge") { bijoux.badge.value == 1 }
        assertEquals(listOf("b1"), store.bijoux(BijouWhen.UPCOMING, now).map { it.id })
    }

    @Test
    fun aCreationUploadsTheBannerFirstAndOnlyOncePerForm() = runBlocking<Unit> {
        api.uploadHandler = { _, purpose -> UploadResponse("media-1", 1600, 900, 10).also { assertEquals(MediaPurpose.BANNER, purpose) } }
        var attempts = 0
        api.bijouAction = { _, _ -> if (++attempts == 1) throw ApiError.Transport("offline") else invited.copy(myStatus = BijouStatus.GOING) }
        val clientId = bijoux.newClientId()
        val jpeg = byteArrayOf(1, 2, 3)
        try {
            bijoux.create(form, clientId, jpeg, originConversationId = "g", inviteOriginMembers = true)
            fail()
        } catch (_: ApiError.Transport) {
        }
        bijoux.create(form, clientId, jpeg, originConversationId = "g", inviteOriginMembers = true)
        assertEquals(listOf("upload:banner", "bijou:create", "bijou:create"), api.calls.filter { it.startsWith("upload") || it.startsWith("bijou:") })
        val bodies = api.bijouBodies.map { it.second }
        assertEquals("media-1", bodies.last()["banner_media_id"]?.jsonPrimitive?.content)
        assertEquals("the same form is the same Bijou", bodies[0]["client_id"], bodies[1]["client_id"])
        assertEquals("true", bodies.last()["invite_origin_members"]?.jsonPrimitive?.content)
        assertNotNull(store.bijou("b1"))
    }

    @Test
    fun aCreationFromASuggestionTakesItAway() = runBlocking<Unit> {
        val suggestion = Fixture.decode<BijouSuggestionsResponse>("bijou_suggestion").suggestions.single()
        api.suggestionsResult = Result.success(listOf(suggestion))
        bijoux.reloadSuggestions()
        api.bijouAction = { _, _ -> invited }
        bijoux.create(form, bijoux.newClientId(), suggestionId = suggestion.id)
        assertEquals(emptyList<BijouSuggestionDto>(), bijoux.suggestions.value)
        assertEquals(suggestion.id, api.bijouBodies.single().second["suggestion_id"]?.jsonPrimitive?.content)
    }

    @Test
    fun closedAndUnavailableAreTyped() = runBlocking<Unit> {
        store.saveBijoux(listOf(invited))
        api.bijouAction = { _, _ -> throw http(409, "bijou_closed") }
        try {
            bijoux.respond(invited, BijouStatus.GOING); fail()
        } catch (e: BijouError) {
            assertEquals(BijouError.Closed, e)
        }
        api.bijouAction = { _, _ -> throw http(404, "not_found") }
        try {
            bijoux.cancel("b1"); fail()
        } catch (e: BijouError) {
            assertEquals(BijouError.Unavailable, e)
        }
        assertNull(store.bijou("b1"))
        assertTrue("b1" in bijoux.unavailable.value)
        assertEquals("Ce Bijou n'accepte plus de réponses.", UserFacingError.message(BijouError.Closed))
    }

    @Test
    fun everyOtherActionOnAClosedBijouIsEnded() = runBlocking<Unit> {
        store.saveBijoux(listOf(invited))
        api.bijouAction = { _, _ -> throw http(409, "bijou_closed") }
        suspend fun ended(call: suspend () -> Unit) = try {
            call(); fail()
        } catch (e: BijouError) {
            assertEquals(BijouError.Ended, e)
        }
        ended { bijoux.invite("b1", listOf("zoe")) }
        ended { bijoux.uninvite("b1", "zoe") }
        ended { bijoux.cancel("b1") }
        ended { bijoux.update(invited, form.copy(title = "Autre titre")) }
        api.shareResult = Result.failure(http(409, "bijou_closed"))
        ended { bijoux.share("b1", "g", inviteMembers = null, clientId = "c2") }
        assertEquals("Ce Bijou est terminé ou annulé.", UserFacingError.message(BijouError.Ended))
    }

    @Test
    fun anOlderServerHasNoBijoux() = runBlocking<Unit> {
        api.bijouxHandler = { _, _ -> throw http(404, "not_found") }
        try {
            bijoux.load(BijouWhen.UPCOMING); fail()
        } catch (e: BijouError) {
            assertEquals(BijouError.Unsupported, e)
        }
        assertEquals("Le serveur ne gère pas encore les Bijoux.", UserFacingError.message(BijouError.Unsupported))
    }

    @Test
    fun theNextPageGoesWithTheCursorAndAFreshFirstPageReplacesTheCache() = runBlocking<Unit> {
        val past = invited.copy(id = "p1", startsAt = now.minusSeconds(86400), endsAt = null)
        api.bijouxHandler = { _, before -> if (before == null) BijouPage(listOf(past), next = "c1") else BijouPage(listOf(past.copy(id = "p2"))) }
        assertTrue(bijoux.load(BijouWhen.PAST))
        assertTrue(BijouWhen.PAST in bijoux.hasMore.value)
        assertEquals(false, bijoux.load(BijouWhen.PAST, more = true))
        assertTrue(api.calls.contains("bijoux:past:c1"))
        assertEquals(listOf("p1", "p2"), store.bijoux(BijouWhen.PAST, now).map { it.id }.sorted())
        assertEquals(false, bijoux.load(BijouWhen.PAST, more = true))
        api.bijouxHandler = { _, _ -> BijouPage(listOf(past)) }
        bijoux.load(BijouWhen.PAST)
        assertEquals(listOf("p1"), store.bijoux(BijouWhen.PAST, now).map { it.id })
    }

    @Test
    fun anUninvitationKeepsTheBijouTheServerReturns() = runBlocking<Unit> {
        store.saveBijoux(listOf(invited))
        val after = invited.copy(responses = invited.responses.take(1), counts = invited.counts.copy(invited = 0))
        api.bijouAction = { _, _ -> after }
        assertEquals(after, bijoux.uninvite("b1", "zoe"))
        assertTrue(api.calls.contains("bijou:uninvite:zoe:b1"))
        assertEquals(after, store.bijou("b1"))
    }

    @Test
    fun anUninvite404RereadsTheBijouInsteadOfDroppingIt() = runBlocking<Unit> {
        val after = invited.copy(responses = invited.responses.take(1), counts = invited.counts.copy(invited = 0))
        api.bijouAction = { _, _ -> throw http(404, "not_found") }
        api.bijouHandler = { after }
        assertEquals(after, bijoux.uninvite("b1", "zoe"))
        assertEquals(after, store.bijou("b1"))
    }

    @Test
    fun invitationsGoByTwoHundred() = runBlocking<Unit> {
        api.bijouAction = { _, _ -> invited }
        bijoux.invite("b1", (1..250).map { "u$it" })
        assertEquals(listOf(200, 50), api.bijouBodies.filter { it.first == "invite" }.map { it.second["count"]!!.jsonPrimitive.content.toInt() })
    }

    @Test
    fun aCreationSendsTwoHundredGuestsAndInvitesTheRest() = runBlocking<Unit> {
        api.bijouAction = { _, _ -> invited }
        bijoux.create(form, bijoux.newClientId(), inviteUserIds = (1..450).map { "u$it" })
        val created = api.bijouBodies.first { it.first == "create" }.second
        assertEquals(200, (created["invite_user_ids"] as kotlinx.serialization.json.JsonArray).size)
        assertEquals(listOf(200, 50), api.bijouBodies.filter { it.first == "invite" }.map { it.second["count"]!!.jsonPrimitive.content.toInt() })
    }

    @Test
    fun aShareStoresTheCardAtOnce() = runBlocking<Unit> {
        store.applySnapshot(Make.snapshot(), cursor = 1)
        api.shareResult = Result.success(card("m9"))
        bijoux.share("b1", "g", inviteMembers = true, clientId = "c1")
        assertNotNull(store.message("m9")?.bijou)
        assertTrue(api.calls.contains("bijou:share:b1:g:c1:true"))
    }

    @Test
    fun aDismissedSuggestionComesBackWhenTheServerCannotBeReached() = runBlocking<Unit> {
        val suggestion = Fixture.decode<BijouSuggestionsResponse>("bijou_suggestion").suggestions.single()
        api.suggestionsResult = Result.success(listOf(suggestion))
        bijoux.reloadSuggestions()
        api.dismissSuggestionResult = Result.failure(ApiError.Transport("offline"))
        try {
            bijoux.dismissSuggestion(suggestion); fail()
        } catch (_: ApiError.Transport) {
        }
        assertEquals(listOf(suggestion), bijoux.suggestions.value)
        api.dismissSuggestionResult = Result.success(Unit)
        bijoux.dismissSuggestion(suggestion)
        assertEquals(emptyList<BijouSuggestionDto>(), bijoux.suggestions.value)
    }

    @Test
    fun anEditSendsOnlyWhatChangedAndNothingWhenNothingDid() = runBlocking<Unit> {
        val same = BijouForm(invited.title, invited.startsAt, invited.endsAt, invited.location, invited.description, invited.visibility, invited.guestsCanInvite)
        bijoux.update(invited, same)
        assertTrue("no call", api.calls.none { it.startsWith("bijou:update") })
        api.bijouAction = { _, _ -> invited.copy(location = null) }
        bijoux.update(invited, same.copy(location = ""), BannerChange.Remove)
        val body = api.bijouBodies.single().second
        assertEquals(setOf("location", "banner_media_id"), body.keys)
    }
}
