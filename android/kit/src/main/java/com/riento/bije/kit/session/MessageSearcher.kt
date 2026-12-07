package com.riento.bije.kit.session

import com.riento.bije.kit.net.ApiError
import com.riento.bije.kit.presentation.MessageSearch
import com.riento.bije.kit.presentation.MessageSearchResults
import com.riento.bije.kit.presentation.MessageSearchResults.Phase
import com.riento.bije.kit.presentation.ServerFeature
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch

/**
 * Message search as the user types (#31): [debounceMs] after the last key, the first page of a query of 2 characters
 * or more; a new key drops the answer under way (an answer for another query is ignored); the next pages near the
 * end of the list, and for ↑ on the last result loaded. [load] gets the query and the `before` of the page (null for
 * the first one). After a 404 the server is not asked again for as long as [availability] lives (the app passes
 * [MessageSearch.SERVER]: the rest of the process): each query is at once [Phase.UNAVAILABLE], so « Demander à l'IA »
 * never shows then vanishes at each key. Call from one thread (the main one in the app).
 */
class MessageSearcher(
    private val scope: CoroutineScope,
    private val debounceMs: Long = MessageSearch.DEBOUNCE_MS,
    private val availability: ServerFeature = ServerFeature(),
    private val load: suspend (query: String, before: String?) -> MessageSearch.Page,
) {
    private val _state = MutableStateFlow(MessageSearchResults())
    val state: StateFlow<MessageSearchResults> = _state

    private var job: Job? = null
    private var moreJob: Job? = null
    private var generation = 0

    /** The field changed: nothing under 2 characters; the same query (white space aside) asks nothing again. */
    fun search(text: String) {
        val query = MessageSearch.query(text)
        if (query == null) {
            clear()
            return
        }
        if (query == _state.value.query) return
        restart(query, wait = true)
    }

    /** « Réessayer »: the first page at once, or the next page that failed. */
    fun retry() {
        val current = _state.value
        when {
            current.moreError != null -> {
                _state.value = current.copy(moreError = null)
                loadMore()
            }
            current.query.isNotEmpty() && (current.phase == Phase.FAILED || current.phase == Phase.RATE_LIMITED) ->
                restart(current.query, wait = false)
        }
    }

    /** Near the end of the list: the next page, unless one is on its way, the end was reached, or it failed. */
    fun loadMore() {
        val current = _state.value
        if (!current.canLoadMore) return
        val before = current.nextBefore ?: return
        val mine = generation
        _state.value = current.copy(loadingMore = true)
        moreJob = scope.launch {
            val result = attempt { load(current.query, before) }
            if (mine != generation) return@launch
            _state.value = result.fold({ _state.value.appending(it) }, { _state.value.moreFailed(text(it)) })
        }
    }

    /**
     * ↑ « Plus ancien » on the result at [index]: true once a result follows it, after the next page when [index] is
     * the last one loaded; false at the end, on a failure, or when the query changed meanwhile.
     */
    suspend fun older(index: Int): Boolean {
        if (index + 1 < _state.value.hits.size) return true
        val mine = generation
        if (_state.value.moreError != null) retry() else loadMore()
        moreJob?.join()
        return mine == generation && index + 1 < _state.value.hits.size
    }

    /**
     * ↑ « Plus ancien » in a conversation searched with its Bijoux (spec 2026-11-20-conversation-bijoux-design.md): the
     * index of the next result of [conversationId] after [index], the results of its Bijoux' discussions skipped and
     * the next pages loaded until one comes; null at the end, on a failure, or when the query changed meanwhile.
     */
    suspend fun olderIn(conversationId: String, index: Int): Int? {
        while (true) {
            val current = _state.value
            current.olderIndex(index, conversationId)?.let { return it }
            if (current.hits.isEmpty() || !older(current.hits.size - 1)) return null
        }
    }

    /** No query any more (the field emptied, the search closed): nothing under way, nothing shown. */
    fun clear() {
        stop()
        _state.value = MessageSearchResults()
    }

    private fun stop() {
        job?.cancel()
        moreJob?.cancel()
        generation += 1
    }

    private fun restart(query: String, wait: Boolean) {
        stop()
        if (!availability.available) {
            _state.value = MessageSearchResults(query = query, phase = Phase.UNAVAILABLE)
            return
        }
        _state.value = MessageSearchResults(query = query, phase = Phase.LOADING)
        val mine = generation
        job = scope.launch {
            if (wait) delay(debounceMs)
            val result = attempt { load(query, null) }
            if (mine != generation) return@launch
            _state.value = result.fold({ _state.value.appending(it) }, { error ->
                val failure = phase(error)
                if (failure == Phase.UNAVAILABLE) availability.lost()
                _state.value.failed(failure)
            })
        }
    }

    private suspend fun <T> attempt(block: suspend () -> T): Result<T> = try {
        Result.success(block())
    } catch (e: CancellationException) {
        throw e
    } catch (e: Exception) {
        Result.failure(e)
    }

    companion object {
        /** 404 (an older server, see [LiveSession.searchMessages]), 429, anything else (the network included). */
        fun phase(error: Throwable): Phase = when {
            error is FeatureUnavailable.MessageSearch -> Phase.UNAVAILABLE
            error is ApiError && error.status == 429 -> Phase.RATE_LIMITED
            else -> Phase.FAILED
        }

        fun text(error: Throwable): String =
            if (phase(error) == Phase.RATE_LIMITED) MessageSearch.RATE_LIMITED else MessageSearch.FAILED
    }
}
