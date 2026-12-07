package com.riento.bije.kit.session

import com.riento.bije.kit.model.GifItem
import com.riento.bije.kit.model.GifPage
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The picker's search (#13): 400 ms after the last key, the request under way cancelled by the next one. */
@OptIn(ExperimentalCoroutinesApi::class)
class GifSearchTest {
    private fun page(ids: List<String>, hasNext: Boolean = false) = GifPage(ids.map { GifItem(it, it) }, hasNext)

    @Test
    fun trendsAtOnceThenOneSearchAfterThePause() = runTest {
        val calls = mutableListOf<String>()
        val search = GifSearch(backgroundScope) { q, p -> calls += "$q:$p"; page(listOf(q.ifEmpty { "trend" })) }
        search.start()
        runCurrent()
        assertEquals(listOf("trend"), search.state.value.items.map { it.id })
        search.search("c")
        search.search("ch")
        search.search("  chat ")
        assertEquals(GifSearch.Phase.LOADING, search.state.value.phase)
        advanceTimeBy(399)
        runCurrent()
        assertEquals(listOf(":1"), calls)
        advanceTimeBy(1)
        runCurrent()
        assertEquals(listOf(":1", "chat:1"), calls)
        assertEquals(listOf("chat"), search.state.value.items.map { it.id })
        search.search("chat ")
        advanceTimeBy(500)
        runCurrent()
        assertEquals(2, calls.size)
        search.search("")
        advanceTimeBy(400)
        runCurrent()
        assertEquals(listOf("trend"), search.state.value.items.map { it.id })
    }

    @Test
    fun anOutdatedAnswerNeverWins() = runTest {
        val slow = CompletableDeferred<GifPage>()
        val search = GifSearch(backgroundScope) { q, _ -> if (q == "lent") slow.await() else page(listOf(q)) }
        search.search("lent")
        advanceTimeBy(400)
        runCurrent()
        search.search("vite")
        advanceTimeBy(400)
        runCurrent()
        slow.complete(page(listOf("lent")))
        runCurrent()
        assertEquals(listOf("vite"), search.state.value.items.map { it.id })
    }

    @Test
    fun emptyAndUnavailable() = runTest {
        val search = GifSearch(backgroundScope) { q, _ -> if (q == "panne") error("503") else page(emptyList()) }
        search.search("rien")
        advanceTimeBy(400)
        runCurrent()
        assertEquals(GifSearch.Phase.EMPTY, search.state.value.phase)
        search.search("panne")
        advanceTimeBy(400)
        runCurrent()
        assertEquals(GifSearch.Phase.UNAVAILABLE, search.state.value.phase)
        assertTrue(search.state.value.items.isEmpty())
    }

    @Test
    fun neverLoadsMoreWhileANewQueryIsPending() = runTest {
        val calls = mutableListOf<String>()
        val search = GifSearch(backgroundScope) { q, p ->
            calls += "$q:$p"
            page((0 until 24).map { "$q$p-$it" }, hasNext = true)
        }
        search.start()
        runCurrent()
        val old = search.state.value.items
        search.search("chat")
        search.loadMore(old[23])
        advanceTimeBy(400)
        runCurrent()
        assertEquals(listOf(":1", "chat:1"), calls)
        assertEquals("chat1-0", search.state.value.items.first().id)
        search.loadMore(search.state.value.items[23])
        runCurrent()
        assertEquals(listOf(":1", "chat:1", "chat:2"), calls)
    }

    @Test
    fun pagesFollowNearTheEndOneAtATime() = runTest {
        val calls = mutableListOf<Int>()
        val search = GifSearch(backgroundScope) { _, p ->
            calls += p
            if (p == 3) error("offline")
            page((0 until 24).map { "p$p-$it" }, hasNext = true)
        }
        search.start()
        runCurrent()
        val first = search.state.value.items
        search.loadMore(first[10])
        search.loadMore(first[20])
        search.loadMore(first[21])
        runCurrent()
        assertEquals(listOf(1, 2), calls)
        assertEquals(48, search.state.value.items.size)
        search.loadMore(search.state.value.items[47])
        runCurrent()
        assertEquals(48, search.state.value.items.size)
        assertFalse(search.state.value.hasNext)
        assertEquals(GifSearch.Phase.RESULTS, search.state.value.phase)
        assertEquals("é".repeat(100), GifSearch.normalize("é".repeat(120)))
    }

    @Test
    fun duplicateIdsAreDroppedInsideAndAcrossPages() = runTest {
        val search = GifSearch(backgroundScope) { _, p ->
            if (p == 1) page(listOf("a", "b", "a", "c", "b", "d", "e", "f", "g", "h"), hasNext = true)
            else page(listOf("h", "i", "i", "a", "j"), hasNext = false)
        }
        search.start()
        runCurrent()
        assertEquals(listOf("a", "b", "c", "d", "e", "f", "g", "h"), search.state.value.items.map { it.id })
        search.loadMore(search.state.value.items.last())
        runCurrent()
        assertEquals(listOf("a", "b", "c", "d", "e", "f", "g", "h", "i", "j"), search.state.value.items.map { it.id })
    }
}
