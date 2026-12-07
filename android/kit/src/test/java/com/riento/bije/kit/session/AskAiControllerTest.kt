package com.riento.bije.kit.session

import com.riento.bije.kit.Make
import com.riento.bije.kit.net.ApiError
import com.riento.bije.kit.presentation.AskAi
import com.riento.bije.kit.presentation.AskAiState.Phase
import com.riento.bije.kit.presentation.MessageSearch
import com.riento.bije.kit.presentation.MessageSearchResults
import com.riento.bije.kit.presentation.ServerFeature
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** « Demander à l'IA »: the row follows the field, the card waits, answers or fails; an old answer never wins. */
@OptIn(ExperimentalCoroutinesApi::class)
class AskAiControllerTest {
    private val source = MessageSearch.Hit(Make.message("m1", "g", 13, body = "On fait ça le 12 chez Tom"), "Tom", isMine = false)

    private fun answer(text: String) = AskAi.Answer(text, listOf(source), listOf("anniv", "anniversaire Léa"))

    @Test
    fun theRowThenTheWaitThenTheAnswer() = runTest {
        val asked = mutableListOf<String>()
        val gate = CompletableDeferred<Unit>()
        val ai = AskAiController(backgroundScope, ServerFeature()) { q -> asked += q; gate.await(); answer("Le 12 novembre, chez Tom.") }
        ai.update("a")
        assertNull(ai.state.value.question)
        ai.update("  anniv de Léa ? ")
        assertEquals("anniv de Léa ?", ai.state.value.question)
        assertEquals(Phase.ROW, ai.state.value.phase)
        ai.ask()
        runCurrent()
        assertEquals(Phase.ASKING, ai.state.value.phase)
        ai.ask() // one question at a time
        gate.complete(Unit)
        runCurrent()
        assertEquals(listOf("anniv de Léa ?"), asked)
        val state = ai.state.value
        assertEquals(Phase.ANSWERED, state.phase)
        assertEquals("Le 12 novembre, chez Tom.", state.answer?.text)
        assertEquals(listOf("m1"), state.answer?.sources?.map { it.message.id })
        assertEquals("Cherché : anniv · anniversaire Léa", state.searched)
        // The same question, white space aside, keeps the card.
        ai.update("anniv de Léa ?  ")
        assertEquals(Phase.ANSWERED, ai.state.value.phase)
    }

    @Test
    fun aNewQuestionBringsTheRowBackAndTheOldAnswerIsIgnored() = runTest {
        val slow = CompletableDeferred<AskAi.Answer>()
        val ai = AskAiController(backgroundScope, ServerFeature()) { q -> if (q == "ancienne") slow.await() else answer(q) }
        ai.update("ancienne")
        ai.ask()
        runCurrent()
        ai.update("nouvelle")
        assertEquals(Phase.ROW, ai.state.value.phase)
        slow.complete(answer("trop tard"))
        runCurrent()
        assertEquals(Phase.ROW, ai.state.value.phase)
        assertNull(ai.state.value.answer)
        ai.ask()
        runCurrent()
        assertEquals("nouvelle", ai.state.value.answer?.text)
        // Emptying the field (or closing the search) forgets the card.
        ai.update("")
        assertNull(ai.state.value.question)
        assertNull(ai.state.value.answer)
        ai.update("nouvelle")
        assertEquals(Phase.ROW, ai.state.value.phase)
        ai.ask()
        runCurrent()
        ai.clear()
        assertNull(ai.state.value.question)
        assertEquals(Phase.ROW, ai.state.value.phase)
    }

    @Test
    fun eachErrorSaysWhatWentWrongAndRetryAsksAgain() = runTest {
        var error: Exception? = ApiError.Http(503, "ai_unavailable", "down")
        var calls = 0
        val ai = AskAiController(backgroundScope, ServerFeature()) { q -> calls++; error?.let { throw it }; answer(q) }
        ai.update("code du portail")
        ai.ask()
        runCurrent()
        assertEquals(AskAi.Failure.UNAVAILABLE, ai.state.value.failure)
        assertTrue(ai.state.value.offersRetry)
        error = ApiError.Http(504, "ai_timeout", "slow")
        ai.ask()
        runCurrent()
        assertEquals(AskAi.Failure.TIMEOUT, ai.state.value.failure)
        error = ApiError.Transport("offline")
        ai.ask()
        runCurrent()
        assertEquals(AskAi.Failure.FAILED, ai.state.value.failure)
        error = ApiError.Http(429, "rate_limited", "later")
        ai.ask()
        runCurrent()
        assertEquals(AskAi.Failure.RATE_LIMITED, ai.state.value.failure)
        assertFalse(ai.state.value.offersRetry)
        error = null
        ai.ask()
        runCurrent()
        assertEquals("code du portail", ai.state.value.answer?.text)
        assertEquals(5, calls)
    }

    @Test
    fun errorsAreClassified() {
        assertEquals(AskAi.Failure.UNAVAILABLE, AskAiController.failure(ApiError.Http(503, "ai_unavailable", "")))
        assertEquals(AskAi.Failure.TIMEOUT, AskAiController.failure(ApiError.Http(504, "ai_timeout", "")))
        assertEquals(AskAi.Failure.TIMEOUT, AskAiController.failure(ApiError.Transport("timeout")))
        assertEquals(AskAi.Failure.TIMEOUT, AskAiController.failure(ApiError.Transport("Read timed out")))
        assertEquals(AskAi.Failure.RATE_LIMITED, AskAiController.failure(ApiError.Http(429, "rate_limited", "")))
        assertEquals(AskAi.Failure.NOT_ON_SERVER, AskAiController.failure(FeatureUnavailable.AskAi))
        assertEquals(AskAi.Failure.NOT_ON_SERVER, AskAiController.failure(ApiError.Http(404, "not_found", "")))
        assertEquals(AskAi.Failure.FAILED, AskAiController.failure(ApiError.Http(403, "not_member", "")))
        assertEquals(AskAi.Failure.FAILED, AskAiController.failure(ApiError.Transport("offline")))
        assertEquals(AskAi.Failure.FAILED, AskAiController.failure(IllegalStateException()))
    }

    @Test
    fun anOlderServerHidesTheRowForTheRestOfTheProcess() = runTest {
        val availability = ServerFeature()
        val ai = AskAiController(backgroundScope, availability) { throw FeatureUnavailable.AskAi }
        ai.update("code du portail")
        ai.ask()
        runCurrent()
        assertEquals(AskAi.Failure.NOT_ON_SERVER, ai.state.value.failure)
        assertFalse(ai.state.value.offersRetry)
        // The card still says so…
        assertTrue(ai.state.value.shows(MessageSearchResults.Phase.EMPTY))
        assertFalse(availability.available)
        // …then no row, here nor in another search of the same process.
        ai.update("autre question")
        assertFalse(ai.state.value.shows(MessageSearchResults.Phase.EMPTY))
        ai.ask()
        runCurrent()
        assertEquals(Phase.ROW, ai.state.value.phase)
        val elsewhere = AskAiController(backgroundScope, availability) { answer(it) }
        elsewhere.update("encore une")
        assertFalse(elsewhere.state.value.shows(MessageSearchResults.Phase.LOADING))
    }

    @Test
    fun aNotFoundLearntElsewhereHidesARowAlreadyShown() = runTest {
        val availability = ServerFeature()
        val asked = mutableListOf<String>()
        val ai = AskAiController(backgroundScope, availability) { q -> asked += q; answer(q) }
        ai.update("code du portail")
        assertTrue(ai.state.value.shows(MessageSearchResults.Phase.EMPTY))
        // Another search (the list's, say) meets the 404 while this row stands.
        availability.lost()
        assertFalse(ai.state.value.shows(MessageSearchResults.Phase.EMPTY))
        ai.ask()
        runCurrent()
        assertEquals(Phase.ROW, ai.state.value.phase)
        assertEquals(emptyList<String>(), asked)
    }
}
