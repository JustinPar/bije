package com.riento.bije.kit.session

import com.riento.bije.kit.FakeApiClient
import com.riento.bije.kit.FakeSocketClient
import com.riento.bije.kit.Make
import com.riento.bije.kit.model.AskAnswer
import com.riento.bije.kit.model.MessagesPage
import com.riento.bije.kit.model.SearchPage
import com.riento.bije.kit.net.ApiError
import com.riento.bije.kit.presentation.AskAi
import com.riento.bije.kit.presentation.MessageSearch
import com.riento.bije.kit.store.Store
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/**
 * Message search (#31) in the session: the results' authors, an older server, and the jump to an old message; and
 * « Demander à l'IA », whose sources come as results.
 */
@RunWith(RobolectricTestRunner::class)
class MessageSearchSessionTest {
    /** The app holds messages 201 to 250 of « g »; Tom is « Le Baron » there. */
    private val store = Store.inMemory().also { s ->
        val base = Make.snapshot((201L..250L).map { Make.message("m$it", "g", it) }, lastSeq = 250)
        s.applySnapshot(base.copy(members = base.members.map { if (it.userId == "tom") it.copy(nickname = "Le Baron") else it }), cursor = 5)
    }
    private val api = FakeApiClient()
    private val live = LiveSession(Make.ME, "http://localhost:8080", store, api, InMemoryTokenStore("tok"), FakeSocketClient())

    /** The server's history: [limit] messages before [before], ascending, ids `m<seq>`. */
    private fun history(conversationId: String, before: Long, limit: Int) =
        MessagesPage(((before - limit).coerceAtLeast(1) until before).map { Make.message("m$it", conversationId, it) })

    @After
    fun tearDown() = live.stop()

    @Test
    fun resultsComeWithTheirAuthorsNameAsTheConversationShowsIt() = runBlocking<Unit> {
        api.searchHandler = { _, _, _ ->
            SearchPage(
                listOf(Make.message("s3", "g", 3, author = "tom"), Make.message("s2", "g", 2, author = Make.ME), Make.message("s1", "g", 1, author = "ghost")),
                nextBefore = "s1",
            )
        }
        val page = live.searchMessages("gare", "g", null)
        assertEquals(listOf("search:gare:g:newest:30"), api.calls.filter { it.startsWith("search:") })
        assertEquals(listOf("Le Baron @Tom", "Moi", MessageSearch.SOMEONE), page.hits.map { it.authorName })
        assertEquals(listOf("Le Baron @Tom", "Toi", MessageSearch.SOMEONE), page.hits.map { it.author })
        assertEquals(listOf(false, true, false), page.hits.map { it.isMine })
        assertEquals("s1", page.nextBefore)
        live.searchMessages("gare", null, "s1")
        assertEquals("search:gare:all:s1:30", api.calls.last())
        // A conversation's search takes in its Bijoux' discussions (spec 2026-11-20-conversation-bijoux-design.md).
        live.searchMessages("gare", "g", "s1", includeBijoux = true)
        assertEquals("search:gare:g:s1:30:bijoux", api.calls.last())
    }

    @Test
    fun anOlderServerHidesTheSearchAndOtherErrorsPassThrough() = runBlocking<Unit> {
        api.searchHandler = { _, _, _ -> throw ApiError.Http(404, "not_found", "no route") }
        try {
            live.searchMessages("gare", null, null)
            fail("expected FeatureUnavailable")
        } catch (e: FeatureUnavailable) {
            assertEquals(FeatureUnavailable.MessageSearch, e)
        }
        api.searchHandler = { _, _, _ -> throw ApiError.Http(429, "rate_limited", "slow down") }
        try {
            live.searchMessages("gare", null, null)
            fail("expected ApiError")
        } catch (e: ApiError) {
            assertEquals(429, e.status)
        }
        assertEquals(MessageSearch.UNAVAILABLE, UserFacingError.message(FeatureUnavailable.MessageSearch))
    }

    @Test
    fun theAiAnswersWithItsSourcesAsResults() = runBlocking<Unit> {
        api.askHandler = { _, _ ->
            AskAnswer("Le 12, chez Tom.", listOf(Make.message("s13", "g", 13, author = "tom")), listOf("anniv", "anniversaire Léa"), "gemma")
        }
        val answer = live.askAi("anniv de Léa ?", "g")
        assertEquals("ask:anniv de Léa ?:g", api.calls.last())
        assertEquals("Le 12, chez Tom.", answer.text)
        assertEquals(listOf("Le Baron @Tom"), answer.sources.map { it.author })
        assertEquals(listOf("anniv", "anniversaire Léa"), answer.queries)
        live.askAi("anniv de Léa ?", null)
        assertEquals("ask:anniv de Léa ?:all", api.calls.last())
    }

    @Test
    fun anOlderServerHidesAskingTheAiAndOtherErrorsPassThrough() = runBlocking<Unit> {
        api.askHandler = { _, _ -> throw ApiError.Http(404, "not_found", "no route") }
        try {
            live.askAi("anniv de Léa ?", null)
            fail("expected FeatureUnavailable")
        } catch (e: FeatureUnavailable) {
            assertEquals(FeatureUnavailable.AskAi, e)
        }
        api.askHandler = { _, _ -> throw ApiError.Http(503, "ai_unavailable", "down") }
        try {
            live.askAi("anniv de Léa ?", null)
            fail("expected ApiError")
        } catch (e: ApiError) {
            assertEquals("ai_unavailable", e.code)
        }
        assertEquals(AskAi.Failure.NOT_ON_SERVER.text, UserFacingError.message(FeatureUnavailable.AskAi))
    }

    @Test
    fun aMessageAlreadyHereLoadsNothing() = runBlocking<Unit> {
        assertTrue(live.loadUntil("g", "m210", 210))
        assertTrue(api.historyCalls.isEmpty())
        assertTrue(api.syncSinces.isEmpty())
    }

    @Test
    fun olderPagesOfAHundredUntilTheMessageIsHere() = runBlocking<Unit> {
        val limits = mutableListOf<Int>()
        api.historyHandler = { c, before, limit -> limits += limit; history(c, before, limit) }
        assertTrue(live.loadUntil("g", "m120", 120))
        assertEquals(listOf("g" to 201L), api.historyCalls)
        assertEquals(listOf(LiveSession.JUMP_PAGE_SIZE), limits)
        assertEquals(120L, store.message("m120")?.seq)
        // Its seq is older than the app's newest message: no sync first.
        assertTrue(api.syncSinces.isEmpty())
    }

    @Test
    fun aKnownSeqStopsOnceTheOldestMessageReachesIt() = runBlocking<Unit> {
        api.historyHandler = { c, before, limit -> history(c, before, limit) }
        assertFalse(live.loadUntil("g", "gone", 150))
        assertEquals(listOf("g" to 201L), api.historyCalls)
    }

    @Test
    fun anUnknownSeqSyncsFirstThenStopsAfterThirtyPages() = runBlocking<Unit> {
        // One message per page: never at the beginning of the conversation within 30 pages.
        api.historyHandler = { c, before, _ -> MessagesPage(listOf(Make.message("h${before - 1}", c, before - 1))) }
        assertFalse(live.loadUntil("g", "gone"))
        assertEquals(1, api.syncSinces.size)
        assertEquals(LiveSession.JUMP_MAX_PAGES, api.historyCalls.size)
        assertEquals((0 until LiveSession.JUMP_MAX_PAGES).map { "g" to 201L - it }, api.historyCalls)
    }

    @Test
    fun aFailureOrTheBeginningOfTheConversationGivesUp() = runBlocking<Unit> {
        // historyResult is unscripted: the server fails.
        assertFalse(live.loadUntil("g", "m120", 120))
        assertEquals(1, api.historyCalls.size)
        api.historyHandler = { c, before, limit -> history(c, before, limit) }
        assertFalse(live.loadUntil("g", "gone", 0))
        // 201 → 101 → 1: nothing older than the first message.
        assertEquals(listOf(201L, 201L, 101L), api.historyCalls.map { it.second })
    }
}
