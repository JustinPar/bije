package com.riento.bije.ui.conversation

import android.net.Uri
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertTextEquals
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import com.riento.bije.kit.model.FileDto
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

/** Files: the « + » menu of the composer, the file waiting above the field, the card in the bubble. */
@RunWith(RobolectricTestRunner::class)
class FileMessageTest {
    @get:Rule val compose = createComposeRule()

    private val pdf = FileDto("rapport.pdf", 1_234_567, "application/pdf")

    private fun composer(
        onTakePhoto: (() -> Unit)? = null, onPickFile: () -> Unit = {}, pendingFile: PendingFile? = null,
        onRemoveFile: () -> Unit = {}, onSend: () -> Unit = {},
    ) = compose.setContent {
        BijeTheme {
            Composer(
                TextFieldState(), isEditing = false, enabled = true, focusRequest = 0, onTyping = {}, onSend = onSend, onPickPhoto = {},
                onTakePhoto = onTakePhoto, onPasteImage = {}, onPickFile = onPickFile, pendingFile = pendingFile,
                onRemoveFile = onRemoveFile, onStartVoice = {},
            )
        }
    }

    @Test
    fun plusOffersAPhotoOrAFile() {
        var picked = 0
        composer(onPickFile = { picked++ })
        compose.onNodeWithContentDescription("Joindre une photo, une vidéo ou un fichier").performClick()
        compose.onNodeWithText("Photos et vidéos").assertIsDisplayed()
        compose.onNodeWithText("Prendre une photo").assertDoesNotExist()
        compose.onNodeWithText("Choisir un fichier").performClick()
        assertEquals(1, picked)
    }

    @Test
    fun withACameraTheMenuAlsoTakesAPhoto() {
        var taken = 0
        composer(onTakePhoto = { taken++ })
        compose.onNodeWithTag("composer.photo").performClick()
        compose.onNodeWithText("Choisir un fichier").assertIsDisplayed()
        compose.onNodeWithText("Prendre une photo").performClick()
        assertEquals(1, taken)
    }

    @Test
    fun aChosenFileWaitsAboveTheFieldAndSends() {
        var removed = 0
        var sent = 0
        composer(
            pendingFile = PendingFile(Uri.parse("content://documents/1"), "rapport.pdf", 1_234_567, "application/pdf"),
            onRemoveFile = { removed++ }, onSend = { sent++ },
        )
        compose.onNodeWithText("rapport.pdf").assertIsDisplayed()
        compose.onNodeWithText("PDF · 1,2 Mo").assertIsDisplayed()
        compose.onNodeWithTag("composer.mic").assertDoesNotExist()
        compose.onNodeWithTag("composer.send").assertIsEnabled().performClick()
        assertEquals(1, sent)
        compose.onNodeWithContentDescription("Retirer le fichier").performClick()
        assertEquals(1, removed)
    }

    @Test
    fun cardShowsTheNameAndTypeAndOpens() {
        var opened = 0
        compose.setContent { BijeTheme { FileCard(pdf, Color.Black, null, false, { opened++ }, null) } }
        compose.onNodeWithTag("bubble.file.name", useUnmergedTree = true).assertTextEquals("rapport.pdf")
        compose.onNodeWithTag("bubble.file.details", useUnmergedTree = true).assertTextEquals("PDF · 1,2 Mo")
        compose.onNodeWithTag("bubble.file").performClick()
        assertEquals(1, opened)
    }

    @Test
    fun aDownloadShowsASpinnerAndIgnoresTaps() {
        var opened = 0
        compose.setContent { BijeTheme { FileCard(pdf, Color.Black, null, true, { opened++ }, null) } }
        compose.onNodeWithTag("bubble.file.loading", useUnmergedTree = true).assertExists()
        compose.onNodeWithTag("bubble.file").performClick()
        assertEquals(0, opened)
    }

    @Test
    fun bubbleShowsTheCardThenTheCaptionAndOpensTheMedia() {
        val opened = mutableListOf<Pair<String, FileDto?>>()
        val message = MessageRecord(
            "f1", "g", 1, "tom", "file", "Le compte rendu", "a1", null, null, Instant.now(), null, null, DeliveryStatus.SENT, 1, file = pdf,
        )
        val row = MessageRow(message, UserRecord("tom", "Tom", null, "human"), false, null, emptyList(), null, null)
        compose.setContent {
            BijeTheme {
                CompositionLocalProvider(LocalOpeningFiles provides emptySet()) {
                    MessageBubble(
                        row, BubblePosition(true, true, null), isGroup = false, me = "me", mentionNames = emptyList(), showOthersStyles = true,
                        actions = BubbleActions(onOpenFile = { id, file -> opened += id to file }),
                    )
                }
            }
        }
        compose.onNodeWithText("Le compte rendu", substring = true, useUnmergedTree = true).assertExists()
        compose.onNodeWithTag("bubble.file").performClick()
        assertEquals(listOf("a1" to pdf), opened)
    }
}
