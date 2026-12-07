package com.riento.bije.kit.session

import com.riento.bije.kit.net.ApiError
import com.riento.bije.kit.presentation.AskAi
import com.riento.bije.kit.presentation.AskAiState
import com.riento.bije.kit.presentation.ServerFeature
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch

/**
 * « Demander à l'IA » in a search (spec docs/superpowers/specs/2026-11-06-ask-ai-search-design.md): the row follows the
 * field; touched, it asks [ask] and becomes the card. A new question (or none) drops the answer under way: an answer for
 * another question is never shown. A 404 hides the row for as long as [availability] lives: the app passes
 * [AskAi.SERVER], for the rest of the process. Call from one thread (the main one in the app).
 */
class AskAiController(
    private val scope: CoroutineScope,
    private val availability: ServerFeature = ServerFeature(),
    private val ask: suspend (question: String) -> AskAi.Answer,
) {
    private val _state = MutableStateFlow(AskAiState(available = availability.available, server = availability))
    val state: StateFlow<AskAiState> = _state

    private var job: Job? = null
    private var generation = 0

    /** The field changed: the row for its question; the same question (white space aside) keeps the card. */
    fun update(text: String) {
        val question = AskAi.question(text)
        if (question == _state.value.question) return
        stop()
        _state.value = AskAiState(question, available = availability.available, server = availability)
    }

    /** The row or « Réessayer » touched: asks, unless an answer is on its way. */
    fun ask() {
        val current = _state.value
        val question = current.question ?: return
        if (current.phase == AskAiState.Phase.ASKING || current.phase == AskAiState.Phase.ANSWERED) return
        // Read now: a 404 may have been learnt by another search since the row showed.
        if (!availability.available && current.phase == AskAiState.Phase.ROW) return
        stop()
        _state.value = current.asking()
        val mine = generation
        job = scope.launch {
            val result = try {
                Result.success(ask(question))
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                Result.failure(e)
            }
            if (mine != generation) return@launch
            _state.value = result.fold({ _state.value.answered(it) }, { error ->
                val failure = failure(error)
                if (failure == AskAi.Failure.NOT_ON_SERVER) availability.lost()
                _state.value.failed(failure)
            })
        }
    }

    /** The search closed or its field emptied: the card is forgotten. */
    fun clear() {
        stop()
        _state.value = AskAiState(available = availability.available, server = availability)
    }

    private fun stop() {
        job?.cancel()
        generation += 1
    }

    companion object {
        /** 404 (an older server, see [LiveSession.askAi]), 503, 504 (or the client's own timeout), 429, anything else. */
        fun failure(error: Throwable): AskAi.Failure = when {
            error is FeatureUnavailable.AskAi -> AskAi.Failure.NOT_ON_SERVER
            error !is ApiError -> AskAi.Failure.FAILED
            error.status == 404 -> AskAi.Failure.NOT_ON_SERVER
            error.code == "ai_unavailable" || error.status == 503 -> AskAi.Failure.UNAVAILABLE
            error.code == "ai_timeout" || error.status == 504 -> AskAi.Failure.TIMEOUT
            error.status == 429 -> AskAi.Failure.RATE_LIMITED
            // Nothing received within the client's wait (OkHttp's « timeout », a socket's « timed out »).
            error is ApiError.Transport && (error.reason.contains("timeout", ignoreCase = true) || error.reason.contains("timed out", ignoreCase = true)) ->
                AskAi.Failure.TIMEOUT
            else -> AskAi.Failure.FAILED
        }
    }
}
