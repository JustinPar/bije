package com.riento.bije.kit.session

import com.riento.bije.kit.Make
import com.riento.bije.kit.net.ApiError
import com.riento.bije.kit.presentation.MessageSearch
import com.riento.bije.kit.presentation.MessageSearchResults.Phase
import com.riento.bije.kit.presentation.ServerFeature
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Message search as the user types (#31): 300 ms after the last key, an outdated answer dropped, pages after pages. */
@OptIn(ExperimentalCoroutinesApi::class)
class MessageSearcherTest {
    private fun hit(id: String) = MessageSearch.Hit(Make.message(id, "g", 1), "Tom", isMine = false)

    private fun page(vararg ids: String, next: String? = null) = MessageSearch.Page(ids.map(::hit), next)

    @Test
    fun oneSearchAfterThePauseFromTwoCharacters() = runTest {
        val calls = mutableListOf<String>()
        val search = MessageSearcher(backgroundScope) { q, before -> calls += "$q:$before"; page("m-$q") }
        search.search("g")
        runCurrent()
        assertEquals(Phase.IDLE, search.state.value.phase)
        search.search("ga")
        search.search("gar")
        search.search("  gare ")
        assertEquals(Phase.LOADING, search.state.value.phase)
        advanceTimeBy(299)
        runCurrent()
        assertEquals(emptyList<String>(), calls)
        advanceTimeBy(1)
        runCurrent()
        assertEquals(listOf("gare:null"), calls)
        assertEquals(listOf("m-gare"), search.state.value.hits.map { it.message.id })
        // The same query, white space aside, asks nothing again.
        search.search("gare  ")
        advanceTimeBy(500)
        runCurrent()
        assertEquals(1, calls.size)
        // Under two characters: nothing shown, nothing asked.
        search.search("g")
        advanceTimeBy(500)
        runCurrent()
        assertEquals(Phase.IDLE, search.state.value.phase)
        assertTrue(search.state.value.hits.isEmpty())
        assertEquals(1, calls.size)
    }

    @Test
    fun anOutdatedAnswerNeverWins() = runTest {
        val slow = CompletableDeferred<MessageSearch.Page>()
        val search = MessageSearcher(backgroundScope) { q, _ -> if (q == "lent") slow.await() else page("m-$q") }
        search.search("lent")
        advanceTimeBy(300)
        runCurrent()
        search.search("vite")
        advanceTimeBy(300)
        runCurrent()
        slow.complete(page("m-lent"))
        runCurrent()
        assertEquals(listOf("m-vite"), search.state.value.hits.map { it.message.id })
    }

    @Test
    fun nextPagesFollowNextBefore() = runTest {
        val calls = mutableListOf<String?>()
        val search = MessageSearcher(backgroundScope) { _, before ->
            calls += before
            when (before) {
                null -> page("m4", "m3", next = "m3")
                "m3" -> page("m2", "m1", next = "m1")
                else -> page()
            }
        }
        search.search("gare")
        advanceTimeBy(300)
        runCurrent()
        search.loadMore()
        search.loadMore() // one on its way: no second request
        runCurrent()
        assertEquals(listOf(null, "m3"), calls)
        assertEquals(listOf("m4", "m3", "m2", "m1"), search.state.value.hits.map { it.message.id })
        assertEquals("4 sur 4+", search.state.value.position(3))
        search.loadMore()
        runCurrent()
        assertEquals(listOf(null, "m3", "m1"), calls)
        assertFalse(search.state.value.hasMore)
        search.loadMore()
        runCurrent()
        assertEquals(3, calls.size)
    }

    @Test
    fun olderOnTheLastResultWaitsForTheNextPage() = runTest {
        val gate = CompletableDeferred<Unit>()
        val search = MessageSearcher(backgroundScope) { _, before ->
            if (before == null) page("m3", "m2", next = "m2") else { gate.await(); page("m1") }
        }
        search.search("gare")
        advanceTimeBy(300)
        runCurrent()
        assertTrue(search.older(0))
        val older = async { search.older(1) }
        runCurrent()
        assertFalse(older.isCompleted)
        gate.complete(Unit)
        runCurrent()
        assertTrue(older.await())
        assertEquals(listOf("m3", "m2", "m1"), search.state.value.hits.map { it.message.id })
        assertFalse(search.older(2))
    }

    @Test
    fun errorsAndRetry() = runTest {
        var fail: Exception? = ApiError.Transport("offline")
        val search = MessageSearcher(backgroundScope) { _, before ->
            fail?.let { throw it }
            if (before == null) page("m2", next = "m2") else page("m1")
        }
        search.search("gare")
        advanceTimeBy(300)
        runCurrent()
        assertEquals(Phase.FAILED, search.state.value.phase)
        assertTrue(search.state.value.offersRetry)
        fail = ApiError.Http(429, "rate_limited", "slow down")
        search.retry()
        runCurrent()
        assertEquals(Phase.RATE_LIMITED, search.state.value.phase)
        fail = null
        search.retry()
        runCurrent()
        assertEquals(listOf("m2"), search.state.value.hits.map { it.message.id })
        // A next page that fails keeps the rows, with its text, until « Réessayer ».
        fail = ApiError.Transport("offline")
        search.loadMore()
        runCurrent()
        assertEquals(MessageSearch.FAILED, search.state.value.moreError)
        assertEquals(listOf("m2"), search.state.value.hits.map { it.message.id })
        fail = null
        search.retry()
        runCurrent()
        assertEquals(listOf("m2", "m1"), search.state.value.hits.map { it.message.id })
        // A server older than the search.
        fail = FeatureUnavailable.MessageSearch
        search.search("autre")
        advanceTimeBy(300)
        runCurrent()
        assertEquals(Phase.UNAVAILABLE, search.state.value.phase)
        assertFalse(search.state.value.offersRetry)
    }

    /** After a 404 the server is not asked again: each query is at once « unavailable » (no row comes and goes). */
    @Test
    fun aMissingSearchIsNotAskedAgain() = runTest {
        val feature = ServerFeature()
        var calls = 0
        val search = MessageSearcher(backgroundScope, availability = feature) { _, _ -> calls++; throw FeatureUnavailable.MessageSearch }
        search.search("gare")
        advanceTimeBy(300)
        runCurrent()
        assertEquals(Phase.UNAVAILABLE, search.state.value.phase)
        assertFalse(feature.available)
        search.search("gare de Lyon")
        assertEquals(Phase.UNAVAILABLE, search.state.value.phase)
        assertEquals("gare de Lyon", search.state.value.query)
        advanceTimeBy(300)
        runCurrent()
        assertEquals(1, calls)
        // Another search of the same process too.
        val other = MessageSearcher(backgroundScope, availability = feature) { _, _ -> calls++; page() }
        other.search("gare")
        assertEquals(Phase.UNAVAILABLE, other.state.value.phase)
        advanceTimeBy(300)
        runCurrent()
        assertEquals(1, calls)
    }

    @Test
    fun clearDropsTheAnswerUnderWay() = runTest {
        val slow = CompletableDeferred<MessageSearch.Page>()
        val search = MessageSearcher(backgroundScope) { _, _ -> slow.await() }
        search.search("gare")
        advanceTimeBy(300)
        runCurrent()
        search.clear()
        slow.complete(page("m1"))
        runCurrent()
        assertEquals(Phase.IDLE, search.state.value.phase)
        assertTrue(search.state.value.hits.isEmpty())
    }

    /** Spec 2026-11-20-conversation-bijoux-design.md: ↑ skips the results of the conversation's Bijoux, page after page. */
    @Test
    fun olderInAConversationSkipsItsBijouxResultsAndLoadsTheNextPages() = runTest {
        fun hitIn(id: String, conversationId: String) = MessageSearch.Hit(Make.message(id, conversationId, 1), "Tom", isMine = false)
        val calls = mutableListOf<String?>()
        val search = MessageSearcher(backgroundScope) { _, before ->
            calls += before
            when (before) {
                null -> MessageSearch.Page(listOf(hitIn("m6", "g"), hitIn("b5", "pique")), "b5")
                "b5" -> MessageSearch.Page(listOf(hitIn("b4", "pique"), hitIn("b3", "pique")), "b3")
                "b3" -> MessageSearch.Page(listOf(hitIn("m2", "g"), hitIn("b1", "pique")), "b1")
                else -> MessageSearch.Page(listOf(hitIn("b0", "pique")), null)
            }
        }
        search.search("gare")
        advanceTimeBy(300)
        runCurrent()
        // Two pages of Bijoux' results only: both loaded, then the conversation's next one.
        val older = async { search.olderIn("g", 0) }
        runCurrent()
        assertEquals(4, older.await())
        assertEquals(listOf(null, "b5", "b3"), calls)
        assertEquals("2 sur 2+", search.state.value.position(4, "g"))
        // Nothing of the conversation after it: the last page loaded, then the end.
        val end = async { search.olderIn("g", 4) }
        runCurrent()
        assertEquals(null, end.await())
        assertEquals(listOf(null, "b5", "b3", "b1"), calls)
        assertEquals("2 sur 2", search.state.value.position(4, "g"))
    }
}
