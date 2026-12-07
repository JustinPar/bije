package com.riento.bije.ui.conversation

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertTextEquals
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import com.riento.bije.kit.model.MessageDto
import com.riento.bije.kit.model.VoiceDto
import com.riento.bije.kit.presentation.AskAi
import com.riento.bije.kit.presentation.AskAiState
import com.riento.bije.kit.presentation.MessageSearch
import com.riento.bije.kit.presentation.MessageSearchResults
import com.riento.bije.ui.theme.BijeTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import java.time.Instant

/** The search in a conversation (#31): the results over the messages and the bar that replaces the composer. */
@RunWith(RobolectricTestRunner::class)
class ConversationSearchViewsTest {
    @get:Rule val compose = createComposeRule()

    private val now = Instant.now()

    private fun hit(id: String, body: String, mine: Boolean = false, kind: String = "text", voice: VoiceDto? = null, conversationId: String = "g") =
        MessageSearch.Hit(MessageDto(id, conversationId, 1, if (mine) "me" else "tom", kind = kind, body = body, createdAt = now, voice = voice), "Le Baron @Tom", mine)

    private fun results(vararg hits: MessageSearch.Hit, next: String? = null) =
        MessageSearchResults(query = "gare", phase = MessageSearchResults.Phase.LOADING).appending(MessageSearch.Page(hits.toList(), next))

    @Test
    fun resultsShowTheAuthorThenTheExcerptAndOpenOnTap() {
        val opened = mutableListOf<Int>()
        val state = results(
            hit("m2", "On se retrouve à la gare ?"),
            hit("m1", "", mine = true, kind = "voice", voice = VoiceDto(3000, "done", transcript = "Je suis à la gare")),
        )
        compose.setContent { BijeTheme { ConversationSearchResults(state, { opened += it }, {}, {}) } }
        compose.onNodeWithText("Le Baron @Tom", substring = true).assertIsDisplayed()
        compose.onNodeWithText("On se retrouve à la gare ?", substring = true).assertIsDisplayed()
        // Mine: « Toi », and a voice message shows its transcript behind its pictogram.
        compose.onNodeWithText("🎤 Je suis à la gare", substring = true).assertIsDisplayed()
        compose.onNodeWithTag("conversation.search.result.m1").performClick()
        compose.waitForIdle()
        assertEquals(listOf(1), opened)
    }

    @Test
    fun statesInAConversation() {
        var retried = 0
        val failed = results().failed(MessageSearchResults.Phase.RATE_LIMITED)
        compose.setContent { BijeTheme { ConversationSearchResults(failed, {}, {}, { retried++ }) } }
        compose.onNodeWithText("Trop de recherches, réessaie dans un instant.").assertIsDisplayed()
        compose.onNodeWithText("Réessayer").performClick()
        compose.waitForIdle()
        assertEquals(1, retried)
    }

    @Test
    fun anOlderServerSaysSo() {
        compose.setContent { BijeTheme { ConversationSearchResults(results().failed(MessageSearchResults.Phase.UNAVAILABLE), {}, {}, {}) } }
        compose.onNodeWithText("La recherche n'est pas disponible sur ce serveur.").assertIsDisplayed()
        compose.onNodeWithText("Réessayer").assertDoesNotExist()
    }

    @Test
    fun theBarCountsAndGreysTheEnds() {
        val done = mutableListOf<String>()
        val state = results(hit("m3", "gare"), hit("m2", "gare"), next = "m2")
        compose.setContent {
            BijeTheme { ConversationSearchBar(state, 0, { done += "older" }, { done += "newer" }, { done += "list" }) }
        }
        compose.onNodeWithTag("conversation.search.position").assertTextEquals("1 sur 2+")
        compose.onNodeWithContentDescription("Plus récent").assertIsNotEnabled()
        compose.onNodeWithContentDescription("Plus ancien").assertIsEnabled().performClick()
        compose.onNodeWithText("Résultats").performClick()
        compose.waitForIdle()
        assertEquals(listOf("older", "list"), done)
    }

    /** « Demander à l'IA » about this conversation, first of the results; touched, it asks. */
    @Test
    fun theAskRowComesFirst() {
        var asked = 0
        compose.setContent {
            BijeTheme { ConversationSearchResults(results(hit("m2", "gare")), {}, {}, {}, ask = AskAiState("la gare"), onAsk = { asked++ }) }
        }
        compose.onNodeWithText("Demander à l'IA").assertIsDisplayed()
        compose.onNodeWithText("« la gare »").assertIsDisplayed()
        compose.onNodeWithTag("search.ask").performClick()
        compose.waitForIdle()
        assertEquals(1, asked)
    }

    @Test
    fun theCardWaitsThenAnswersWithItsSources() {
        val opened = mutableListOf<String>()
        var ask by mutableStateOf(AskAiState("le code ?").asking())
        compose.setContent {
            BijeTheme { ConversationSearchResults(results(), {}, {}, {}, ask = ask, onOpenSource = { opened += it.message.id }) }
        }
        compose.onNodeWithText("L'IA cherche dans tes messages…").assertIsDisplayed()
        val sources = listOf(
            hit("s1", "Le code est 1234"),
            // Nothing to quote: the conversation list's preview of its kind.
            hit("s2", "", kind = "image"),
            hit("s3", "", kind = "voice", voice = VoiceDto(42_000, "pending")),
        )
        ask = ask.answered(AskAi.Answer("C'est 1234.", sources, listOf("code")))
        compose.onNodeWithText("C'est 1234.").assertIsDisplayed()
        compose.onNodeWithText("Sources").assertIsDisplayed()
        compose.onNodeWithText("Cherché : code").assertIsDisplayed()
        compose.onNodeWithText("Réponse privée, d'après tes messages : l'IA peut se tromper.").assertIsDisplayed()
        // A source is a result row of the conversation: the author, then the excerpt, nothing in bold.
        compose.onNodeWithTag("conversation.search.ask.source.s1").assertIsDisplayed()
        compose.onNodeWithText("Le code est 1234", substring = true).assertIsDisplayed()
        compose.onNodeWithText("📷 Photo", substring = true).assertExists()
        compose.onNodeWithText("🎤 Message vocal (0:42)", substring = true).assertExists()
        compose.onNodeWithTag("conversation.search.ask.source.s1").performClick()
        compose.waitForIdle()
        assertEquals(listOf("s1"), opened)
    }

    @Test
    fun anAiErrorOffersToTryAgainExceptForTooManyQuestions() {
        var asked = 0
        var ask by mutableStateOf(AskAiState("le code ?").asking().failed(AskAi.Failure.TIMEOUT))
        compose.setContent { BijeTheme { ConversationSearchResults(results(), {}, {}, {}, ask = ask, onAsk = { asked++ }) } }
        compose.onNodeWithText("L'IA met trop de temps, réessaie plus tard.").assertIsDisplayed()
        compose.onNodeWithTag("search.ask.retry").performClick()
        compose.waitForIdle()
        assertEquals(1, asked)
        ask = ask.failed(AskAi.Failure.RATE_LIMITED)
        compose.onNodeWithText("Trop de questions à l'IA, réessaie plus tard.").assertIsDisplayed()
        compose.onNodeWithTag("search.ask.retry").assertDoesNotExist()
    }

    /** No row on a server without the search of messages. */
    @Test
    fun noAskRowWhenTheSearchIsMissing() {
        val missing = results().failed(MessageSearchResults.Phase.UNAVAILABLE)
        compose.setContent { BijeTheme { ConversationSearchResults(missing, {}, {}, {}, ask = AskAiState("la gare")) } }
        compose.onNodeWithText("La recherche n'est pas disponible sur ce serveur.").assertIsDisplayed()
        compose.onNodeWithTag("search.ask").assertDoesNotExist()
    }

    @Test
    fun theLastResultGreysOlder() {
        val state = results(hit("m3", "gare"), hit("m2", "gare"))
        compose.setContent { BijeTheme { ConversationSearchBar(state, 1, {}, {}, {}) } }
        compose.onNodeWithTag("conversation.search.position").assertTextEquals("2 sur 2")
        compose.onNodeWithContentDescription("Plus ancien").assertIsNotEnabled()
        compose.onNodeWithContentDescription("Plus récent").assertIsEnabled()
    }

    /** Spec 2026-11-20-conversation-bijoux-design.md: the results of the conversation's Bijoux, mixed with its own. */
    @Test
    fun aResultFromABijouSaysItsDiscussionAndAnUnknownOneIsLeftOut() {
        val opened = mutableListOf<Int>()
        val state = results(
            hit("b3", "Pique-nique à la gare", mine = true, conversationId = "pique"),
            hit("x2", "gare inconnue", conversationId = "unknown"),
            hit("m1", "On se retrouve à la gare ?"),
        )
        compose.setContent {
            BijeTheme {
                ConversationSearchResults(state, { opened += it }, {}, {}, conversationId = "g", titles = mapOf("pique" to "Pique-nique"))
            }
        }
        compose.onNodeWithText("💎 Pique-nique · Toi").assertIsDisplayed()
        compose.onNodeWithTag("conversation.search.result.x2").assertDoesNotExist()
        compose.onNodeWithTag("conversation.search.result.b3").performClick()
        compose.onNodeWithTag("conversation.search.result.m1").performClick()
        compose.waitForIdle()
        // Each row opens its index among the results.
        assertEquals(listOf(0, 2), opened)
    }

    @Test
    fun theBarSkipsTheBijouxResults() {
        val state = results(
            hit("m4", "gare"), hit("b3", "gare", conversationId = "pique"), hit("m2", "gare"), hit("b1", "gare", conversationId = "pique"),
        )
        compose.setContent { BijeTheme { ConversationSearchBar(state, 2, {}, {}, {}, conversationId = "g") } }
        compose.onNodeWithTag("conversation.search.position").assertTextEquals("2 sur 2")
        compose.onNodeWithContentDescription("Plus ancien").assertIsNotEnabled()
        compose.onNodeWithContentDescription("Plus récent").assertIsEnabled()
    }
}
