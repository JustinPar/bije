package com.riento.bije.ui.conversation

import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeLeft
import com.riento.bije.kit.model.ImageDto
import com.riento.bije.kit.presentation.BubblePosition
import com.riento.bije.kit.store.DeliveryStatus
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

/** A received photo (spec 2026-10-20-media-links-files-design.md): swiping it left saves it, its mark once saved. */
@RunWith(RobolectricTestRunner::class)
class SavePhotoSwipeTest {
    @get:Rule val compose = createComposeRule()

    private val done = mutableListOf<String>()

    private fun showPhoto(saves: Boolean, isSaved: Boolean = false, animated: Boolean = false) {
        val message = MessageRecord(
            "m1", "g", 1, "tom", "image", "", "media1", null, null, Instant.now(), null, null, DeliveryStatus.SENT, 1,
            image = ImageDto(if (animated) "image/gif" else "image/jpeg", 300, 200, animated),
        )
        val row = MessageRow(message, UserRecord("tom", "Tom", null, "human"), false, null, emptyList(), null, null)
        val actions = BubbleActions(
            onReply = { done += "reply" }, onReadBy = { done += "readBy" }, onSavePhoto = if (saves) ({ done += "save" }) else null,
        )
        compose.setContent {
            BijeTheme {
                MessageBubble(
                    row, BubblePosition(true, true, null), isGroup = true, me = "me", mentionNames = emptyList(), showOthersStyles = true,
                    actions = actions, isSaved = isSaved,
                )
            }
        }
    }

    @Test
    fun swipingLeftAReceivedPhotoSavesItInsteadOfWhoRead() {
        showPhoto(saves = true)
        compose.onNodeWithTag("bubble-sent").performTouchInput { swipeLeft(startX = centerX, endX = centerX - 300f) }
        compose.waitForIdle()
        assertEquals(listOf("save"), done)
    }

    @Test
    fun anAlreadySavedPhotoShowsItsMarkAndSwipesToWhoRead() {
        showPhoto(saves = false, isSaved = true)
        compose.onNodeWithContentDescription("Déjà enregistrée", useUnmergedTree = true).assertExists()
        compose.onNodeWithTag("bubble-sent").performTouchInput { swipeLeft(startX = centerX, endX = centerX - 300f) }
        compose.waitForIdle()
        assertEquals(listOf("readBy"), done)
    }

    @Test
    fun aSavedGifShowsTheMarkToo() {
        showPhoto(saves = false, isSaved = true, animated = true)
        compose.onNodeWithContentDescription("Déjà enregistrée", useUnmergedTree = true).assertExists()
    }

    @Test
    fun noMarkBeforeItIsSaved() {
        showPhoto(saves = true)
        compose.onNodeWithTag("savedBadge", useUnmergedTree = true).assertDoesNotExist()
    }

    @Test
    fun talkBackOffersToSaveThePhoto() {
        showPhoto(saves = true)
        val labels = SemanticsMatcher("has « Enregistrer la photo »") { node ->
            node.config.getOrElseNullable(SemanticsActions.CustomActions) { null }.orEmpty().any { it.label == "Enregistrer la photo" }
        }
        compose.onNodeWithTag("bubble-sent").assert(labels)
    }
}
