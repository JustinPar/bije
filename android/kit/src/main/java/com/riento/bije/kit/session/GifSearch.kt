package com.riento.bije.kit.session

import com.riento.bije.kit.model.GifItem
import com.riento.bije.kit.model.GifPage
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch

/**
 * The GIF picker's search (#13): the trends without text; a search [debounceMs] after the last key; any newer
 * request cancels the one under way and an outdated answer is dropped; pages follow near the grid's end,
 * never while a new query's first page is pending.
 * Call from one thread (the main one in the app).
 */
class GifSearch(
    private val scope: CoroutineScope,
    private val debounceMs: Long = DEBOUNCE_MS,
    private val load: suspend (query: String, page: Int) -> GifPage,
) {
    enum class Phase { LOADING, RESULTS, EMPTY, UNAVAILABLE }

    data class State(
        val query: String = "",
        val items: List<GifItem> = emptyList(),
        val phase: Phase = Phase.LOADING,
        val hasNext: Boolean = false,
    )

    private val _state = MutableStateFlow(State())
    val state: StateFlow<State> = _state

    private var job: Job? = null
    private var moreJob: Job? = null
    private var generation = 0
    private var page = 0
    private var loadingMore = false

    /** The trends, at once (the sheet just opened). */
    fun start() = restart("", wait = false)

    fun search(text: String) {
        val query = normalize(text)
        if (query == _state.value.query) return
        restart(query, wait = true)
    }

    fun loadMore(item: GifItem) {
        val current = _state.value
        val index = current.items.indexOfFirst { it.id == item.id }
        // Only on settled results: while a first page is pending, the items on screen are the previous query's.
        if (current.phase != Phase.RESULTS || !current.hasNext || loadingMore || page >= LAST_PAGE || index < current.items.size - PREFETCH) return
        loadingMore = true
        val mine = generation
        val next = page + 1
        moreJob = scope.launch {
            val result = try {
                Result.success(load(current.query, next))
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                Result.failure(e)
            }
            if (mine != generation) return@launch
            loadingMore = false
            result.onSuccess { more ->
                page = next
                val known = _state.value.items.map { it.id }.toSet()
                _state.value = _state.value.copy(items = _state.value.items + more.items.filter { it.id !in known }.distinctBy { it.id }, hasNext = more.hasNext)
            }.onFailure { _state.value = _state.value.copy(hasNext = false) }
        }
    }

    private fun restart(query: String, wait: Boolean) {
        job?.cancel()
        moreJob?.cancel()
        generation += 1
        loadingMore = false
        _state.value = _state.value.copy(query = query, phase = Phase.LOADING)
        val mine = generation
        job = scope.launch {
            if (wait) delay(debounceMs)
            val result = try {
                Result.success(load(query, 1))
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                Result.failure(e)
            }
            if (mine != generation) return@launch
            result.onSuccess { first ->
                page = 1
                _state.value = _state.value.copy(
                    items = first.items.distinctBy { it.id }, hasNext = first.hasNext, phase = if (first.items.isEmpty()) Phase.EMPTY else Phase.RESULTS,
                )
            }.onFailure { _state.value = _state.value.copy(items = emptyList(), hasNext = false, phase = Phase.UNAVAILABLE) }
        }
    }

    companion object {
        const val DEBOUNCE_MS = 400L
        const val LAST_PAGE = 20
        const val PREFETCH = 6
        const val QUERY_MAX = 100

        /** Trimmed, at most 100 characters counted as code points (the server's limit). */
        fun normalize(text: String): String {
            val trimmed = text.trim()
            val points = trimmed.codePoints().limit(QUERY_MAX.toLong()).toArray()
            return String(points, 0, points.size)
        }
    }
}
