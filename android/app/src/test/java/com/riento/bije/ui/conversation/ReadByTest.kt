package com.riento.bije.ui.conversation

import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeLeft
import androidx.compose.ui.test.swipeRight
import androidx.compose.ui.test.swipeUp
import com.riento.bije.kit.presentation.BubblePosition
import com.riento.bije.kit.presentation.ReadBy
import com.riento.bije.kit.store.DeliveryStatus
import com.riento.bije.kit.store.MemberRecord
import com.riento.bije.kit.store.MemberRow
import com.riento.bije.kit.store.MessageRecord
import com.riento.bije.kit.store.MessageRow
import com.riento.bije.kit.store.UserRecord
import com.riento.bije.ui.theme.BijeTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import java.time.Instant

/** « Qui a lu »: the bubble's swipe (left; right stays « Répondre ») and the sheet. */
@RunWith(RobolectricTestRunner::class)
class ReadByTest {
    @get:Rule val compose = createComposeRule()

    private val done = mutableListOf<String>()

    private fun showBubble(readBy: Boolean = true) {
        val message = MessageRecord("m1", "g", 1, "tom", "text", "Salut tout le monde", null, null, null, Instant.now(), null, null, DeliveryStatus.SENT, 1)
        val row = MessageRow(message, UserRecord("tom", "Tom", null, "human"), false, null, emptyList(), null, null)
        val actions = BubbleActions(onReply = { done += "reply" }, onReadBy = if (readBy) ({ done += "readBy" }) else null)
        compose.setContent {
            BijeTheme {
                MessageBubble(row, BubblePosition(true, true, null), isGroup = true, me = "me", mentionNames = emptyList(), showOthersStyles = true, actions = actions)
            }
        }
    }

    @Test
    fun swipeLeftOpensWhoReadAndSwipeRightStillReplies() {
        showBubble()
        compose.onNodeWithTag("bubble-sent").performTouchInput { swipeLeft(startX = centerX, endX = centerX - 300f) }
        compose.waitForIdle()
        assertEquals(listOf("readBy"), done)
        compose.onNodeWithTag("bubble-sent").performTouchInput { swipeRight(startX = centerX, endX = centerX + 300f) }
        compose.waitForIdle()
        assertEquals(listOf("readBy", "reply"), done)
    }

    @Test
    fun aShortSwipeOrAVerticalDragDoesNothing() {
        showBubble()
        compose.onNodeWithTag("bubble-sent").performTouchInput { swipeLeft(startX = centerX, endX = centerX - 60f) }
        compose.onNodeWithTag("bubble-sent").performTouchInput { swipeUp(startY = centerY + 150f, endY = centerY - 150f) }
        compose.waitForIdle()
        assertEquals(emptyList<String>(), done)
    }

    @Test
    fun aLeftSwipeIsIgnoredWithoutReadBy() {
        showBubble(readBy = false)
        compose.onNodeWithTag("bubble-sent").performTouchInput { swipeLeft(startX = centerX, endX = centerX - 300f) }
        compose.waitForIdle()
        assertEquals(emptyList<String>(), done)
    }

    private fun member(id: String, name: String) =
        MemberRow(MemberRecord("g", id, "member", Instant.EPOCH, 0, null), UserRecord(id, name, null, "human"))

    @Test
    fun sheetListsWhoReadThenWhoHasNot() {
        val readBy = ReadBy(read = listOf(member("me", "Zoé"), member("ana", "Ana")), unread = listOf(member("bob", "Bob")))
        compose.setContent { BijeTheme { ReadBySheet(readBy, me = "me") {} } }
        compose.onNodeWithText("Qui a lu").assertIsDisplayed()
        compose.onNodeWithText("Lu (2)").assertIsDisplayed()
        compose.onNodeWithText("Toi").assertIsDisplayed()
        compose.onNodeWithText("Ana").assertIsDisplayed()
        compose.onNodeWithText("Pas encore lu (1)").assertIsDisplayed()
        compose.onNodeWithText("Bob").assertIsDisplayed()
    }

    @Test
    fun sheetHidesAnEmptySectionAndExplainsAnEmptyAudience() {
        compose.setContent { BijeTheme { ReadBySheet(ReadBy(read = emptyList(), unread = listOf(member("bob", "Bob"))), me = "me") {} } }
        compose.onNodeWithText("Pas encore lu (1)").assertIsDisplayed()
        compose.onNodeWithText("Lu (0)").assertDoesNotExist()
        compose.onNodeWithText("Personne d'autre", substring = true).assertDoesNotExist()
    }

    @Test
    fun sheetOfAMessageNobodyElseCouldRead() {
        compose.setContent { BijeTheme { ReadBySheet(ReadBy(read = emptyList(), unread = emptyList()), me = "me") {} } }
        compose.onNodeWithText("Personne d'autre n'était dans la conversation quand ce message a été envoyé.").assertIsDisplayed()
        compose.onNodeWithText("Pas encore lu", substring = true).assertDoesNotExist()
    }
}
