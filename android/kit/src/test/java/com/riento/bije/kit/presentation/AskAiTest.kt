package com.riento.bije.kit.presentation

import com.riento.bije.kit.Make
import com.riento.bije.kit.presentation.AskAiState.Phase
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** « Demander à l'IA »: the question, the texts, and when the row or the card shows. */
class AskAiTest {
    private val source = MessageSearch.Hit(Make.message("m1", "g", 1, body = "On fait ça le 12 chez Tom"), "Tom", isMine = false)

    @Test
    fun theQueryIsTrimmedFromTwoCharactersToThreeHundred() {
        assertNull(AskAi.question(""))
        assertNull(AskAi.question("  a "))
        assertNull(AskAi.question("😀"))
        assertEquals("code du portail ?", AskAi.question("  code du portail ?  "))
        assertEquals("a".repeat(300), AskAi.question("a".repeat(320)))
        assertEquals("« code du portail ? »", AskAi.quoted("code du portail ?"))
    }

    @Test
    fun searchedListsTheSearchesMade() {
        assertEquals("Cherché : anniv · anniversaire Léa", AskAi.searched(listOf("anniv", "anniversaire Léa")))
        assertEquals("Cherché : portail", AskAi.searched(listOf("portail", " ")))
        assertNull(AskAi.searched(emptyList()))
        val answered = AskAiState("anniv de Léa").asking().answered(AskAi.Answer("Le 12.", listOf(source), listOf("anniv")))
        assertEquals("Cherché : anniv", answered.searched)
        assertNull(AskAiState("anniv de Léa").searched)
    }

    @Test
    fun eachFailureHasItsTextAndRetryButForRateLimitsAndOlderServers() {
        assertEquals("L'IA est indisponible pour le moment.", AskAi.Failure.UNAVAILABLE.text)
        assertEquals("L'IA met trop de temps, réessaie plus tard.", AskAi.Failure.TIMEOUT.text)
        assertEquals("Trop de questions à l'IA, réessaie plus tard.", AskAi.Failure.RATE_LIMITED.text)
        assertEquals("L'IA n'est pas disponible sur ce serveur.", AskAi.Failure.NOT_ON_SERVER.text)
        assertEquals("Impossible de joindre l'IA.", AskAi.Failure.FAILED.text)
        val asking = AskAiState("code").asking()
        assertTrue(asking.failed(AskAi.Failure.UNAVAILABLE).offersRetry)
        assertTrue(asking.failed(AskAi.Failure.TIMEOUT).offersRetry)
        assertTrue(asking.failed(AskAi.Failure.FAILED).offersRetry)
        assertFalse(asking.failed(AskAi.Failure.RATE_LIMITED).offersRetry)
        assertFalse(asking.failed(AskAi.Failure.NOT_ON_SERVER).offersRetry)
        assertFalse(asking.offersRetry)
    }

    @Test
    fun theRowShowsFromTwoCharactersUnlessTheServerLacksASearch() {
        val searching = MessageSearchResults.Phase.LOADING
        assertFalse(AskAiState().shows(searching))
        assertTrue(AskAiState("code").shows(searching))
        // Even when the words found nothing: that is where it helps most.
        assertTrue(AskAiState("code").shows(MessageSearchResults.Phase.EMPTY))
        assertFalse(AskAiState("code").shows(MessageSearchResults.Phase.UNAVAILABLE))
        // After a 404 of « Demander à l'IA »: its card still says so, then no row any more.
        val notOnServer = AskAiState("code").asking().failed(AskAi.Failure.NOT_ON_SERVER)
        assertFalse(notOnServer.available)
        assertEquals(Phase.FAILED, notOnServer.phase)
        assertTrue(notOnServer.shows(searching))
        assertFalse(AskAiState("autre", available = false).shows(searching))
    }

    @Test
    fun aNewAskForgetsTheLastAnswerOrFailure() {
        val failed = AskAiState("code").asking().failed(AskAi.Failure.FAILED)
        val again = failed.asking()
        assertEquals(Phase.ASKING, again.phase)
        assertNull(again.failure)
        val answered = again.answered(AskAi.Answer("1234", emptyList(), emptyList()))
        assertEquals("1234", answered.answer?.text)
        assertNull(answered.failure)
    }
}
