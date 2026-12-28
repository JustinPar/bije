package com.riento.bije.ui.conversation

import androidx.compose.foundation.layout.Column
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.assertContentDescriptionEquals
import androidx.compose.ui.test.assertHeightIsAtLeast
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsFocused
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsNotSelected
import androidx.compose.ui.test.assertIsOff
import androidx.compose.ui.test.assertIsOn
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.assertTextContains
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.longClick
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performImeAction
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTextReplacement
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.unit.dp
import com.riento.bije.kit.model.PollDto
import com.riento.bije.kit.model.PollOptionDto
import com.riento.bije.kit.store.UserRecord
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.BijeTheme
import java.time.Instant
import kotlinx.coroutines.CompletableDeferred
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/**
 * Polls: the card (votes, menu), « Votes » and the form. Not « Ajouter une réponse »: under Robolectric a dialog with a
 * text field never gets idle; its rules are in the kit's `PollTest`.
 */
@RunWith(RobolectricTestRunner::class)
class PollViewsTest {
    @get:Rule val compose = createComposeRule()

    private val users = listOf("me" to "Justin", "lea" to "Léa", "tom" to "Tom").associate { (id, name) -> id to UserRecord(id, name, null, "human") }
    private val single = PollDto(
        "On dîne où samedi ?", allowAdd = true, voterCount = 2, myVotes = listOf("pizza"),
        options = listOf(PollOptionDto("pizza", "Pizza", 2, listOf("lea", "me")), PollOptionDto("sushis", "Sushis", 0, emptyList())),
    )
    private val calls = mutableListOf<String>()

    /** The card with [poll] as the stored one, votes answered by [answer]. */
    private fun show(poll: () -> PollDto, answer: suspend (List<String>) -> Boolean = { true }) = compose.setContent {
        BijeTheme {
            val palette = Bije.palette
            PollCard(
                poll(), PollColors(palette.secondaryText, palette.secondaryText, palette.accent, palette.bubbleIncoming), null,
                PollActions(
                    me = "me", vote = { calls += "vote:$it"; answer(it) }, addOption = { calls += "add" }, showVotes = { calls += "votes" },
                    user = users::get, name = { users[it]?.displayName ?: "Compte supprimé" },
                ),
                onLongPress = { calls += "menu" },
            )
        }
    }

    private fun option(index: Int) = compose.onNodeWithTag("poll.option.$index")

    @Test
    fun aTouchShowsBeforeTheServerAnswers() {
        val answered = CompletableDeferred<Boolean>()
        show({ single }) { answered.await() }
        option(0).assertIsSelected().assertContentDescriptionEquals("Pizza, 2 votes, Léa, toi").assertHeightIsAtLeast(48.dp)
        option(1).performClick()
        compose.waitForIdle()
        option(1).assertIsSelected().assertContentDescriptionEquals("Sushis, 1 vote, toi")
        option(0).assertIsNotSelected().assertContentDescriptionEquals("Pizza, 1 vote, Léa")
        // Refused: the stored answers again.
        answered.complete(false)
        compose.waitForIdle()
        option(0).assertIsSelected()
        assertEquals(listOf("vote:[sushis]"), calls)
    }

    @Test
    fun severalAnswersCanBeTickedInARow() {
        val poll = single.copy(multiple = true, myVotes = emptyList(), voterCount = 1, options = single.options.map { it.copy(votes = 0, voters = emptyList()) })
        var stored by mutableStateOf(poll)
        val first = CompletableDeferred<Boolean>()
        show({ stored }) { if (calls.size == 1) first.await() else true }
        option(0).assertIsOff().performClick()
        option(1).performClick()
        compose.waitForIdle()
        option(0).assertIsOn()
        option(1).assertIsOn()
        assertEquals("one request at a time", listOf("vote:[pizza]"), calls)
        first.complete(true)
        compose.waitUntil { calls.size == 2 }
        assertEquals("vote:[pizza, sushis]", calls.last())
        stored = poll.copy(myVotes = listOf("pizza", "sushis"), voterCount = 1)
        compose.waitForIdle()
        option(1).assertIsOn()
    }

    @Test
    fun aLongPressOpensTheMenuAndTheFooterTheVotes() {
        show({ single })
        option(0).performTouchInput { longClick() }
        compose.onNodeWithTag("poll.votes").assertTextContains("2 votants").performClick()
        compose.onNodeWithTag("poll.add").performClick()
        assertEquals(listOf("menu", "votes", "add"), calls)
    }

    @Test
    fun aClosedPollTakesNoVote() {
        show({ single.copy(closedAt = Instant.now()) })
        option(0).assertIsNotEnabled().assertContentDescriptionEquals("Pizza, 2 votes, Léa, toi, gagnant")
        compose.onNodeWithText("· Terminé").assertIsDisplayed()
        compose.onNodeWithTag("poll.add").assertDoesNotExist()
        compose.onNodeWithTag("poll.votes").performClick()
        assertEquals(listOf("votes"), calls)
    }

    @Test
    fun anAnonymousPollHasNoVotes() {
        show({ single.copy(anonymous = true, options = single.options.map { it.copy(voters = null) }) })
        compose.onNodeWithText("Sondage · anonyme").assertIsDisplayed()
        compose.onNodeWithText("2 votants").assertIsDisplayed()
        compose.onNodeWithTag("poll.votes").assertDoesNotExist()
    }

    @Test
    fun votesListsWhoChoseWhat() {
        compose.setContent { BijeTheme { PollVotesSheet(single, "me", users::get, { users[it]?.displayName ?: "?" }) {} } }
        compose.onNodeWithText("Pizza (2)").assertIsDisplayed()
        compose.onNodeWithText("Léa").assertIsDisplayed()
        compose.onNodeWithText("Toi").assertIsDisplayed()
        compose.onNodeWithText("Sushis (0)").assertDoesNotExist()
        compose.onAllNodesWithTag("poll.voter").fetchSemanticsNodes().let { assertEquals(2, it.size) }
    }

    @Test
    fun theFormGoesFromFieldToFieldAndSends() {
        var sent: NewPoll? = null
        var done = false
        compose.setContent { BijeTheme { Column { PollFormScreen(onSend = { sent = it }, onDone = { done = true }, onDismiss = {}) } } }
        compose.onNodeWithTag("poll.send").assertIsNotEnabled()
        compose.onNodeWithTag("poll.question").assertIsFocused().performTextInput("On part quand ?")
        compose.onNodeWithTag("poll.question").performImeAction()
        compose.onNodeWithTag("poll.answer.1").assertIsFocused().performTextInput("Vendredi")
        compose.onNodeWithTag("poll.answer.1").performImeAction()
        compose.onNodeWithTag("poll.answer.2").assertIsFocused().performTextInput("vendredi")
        compose.onNodeWithText("Deux réponses sont identiques.").assertExists()
        compose.onNodeWithTag("poll.send").assertIsNotEnabled()
        compose.onNodeWithTag("poll.answer.2").performTextReplacement("Samedi")
        compose.onNodeWithTag("poll.answer.2").performImeAction()
        compose.onNodeWithTag("poll.answer.3").assertIsFocused().performTextInput("Dimanche")
        compose.onNodeWithTag("poll.answer.4").assertExists()
        compose.onNodeWithTag("poll.remove.4").assertDoesNotExist()
        compose.onNodeWithTag("poll.remove.1").performScrollTo().performClick()
        compose.onNodeWithText("Vote anonyme").performScrollTo().performClick()
        compose.onNodeWithTag("poll.closing").performScrollTo().performClick()
        compose.onNodeWithText("Demain").performClick()
        compose.onNodeWithTag("poll.send").assertIsEnabled().performClick()
        compose.waitUntil { done }
        val poll = sent!!
        assertEquals("On part quand ?", poll.question)
        assertEquals(listOf("Samedi", "Dimanche"), poll.options)
        assertTrue(poll.anonymous && !poll.multiple && !poll.allowAdd)
        assertTrue(poll.closesAt!!.isAfter(Instant.now()))
    }

    /** « /sondage On mange où ? »: the question is written, the first answer waits. */
    @Test
    fun aWrittenQuestionStartsOnTheAnswers() {
        var sent: NewPoll? = null
        compose.setContent { BijeTheme { PollFormScreen("On mange où ?", onSend = { sent = it }, onDone = {}, onDismiss = {}) } }
        compose.onNodeWithTag("poll.question").assertTextContains("On mange où ?")
        compose.onNodeWithTag("poll.answer.1").assertIsFocused()
        assertNull(sent)
    }
}
