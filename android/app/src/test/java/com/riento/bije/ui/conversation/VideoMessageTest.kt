package com.riento.bije.ui.conversation

import android.net.Uri
import org.junit.Assert.assertTrue
import androidx.compose.ui.unit.dp
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.swipeRight
import androidx.compose.ui.test.swipeDown
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import com.riento.bije.kit.model.VideoDto
import com.riento.bije.kit.presentation.BubblePosition
import com.riento.bije.kit.presentation.UploadProgress
import com.riento.bije.kit.store.DeliveryStatus
import com.riento.bije.kit.store.MessageRecord
import com.riento.bije.kit.store.MessageRow
import com.riento.bije.kit.store.UserRecord
import com.riento.bije.ui.theme.BijeTheme
import java.io.File
import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/** Videos (spec 2026-11-12): the « + » menu, the video waiting above the field while prepared, the bubble. */
@RunWith(RobolectricTestRunner::class)
class VideoMessageTest {
    @get:Rule val compose = createComposeRule()

    private val video = VideoDto(65_000, 720, 1280, 8_421_337, "video/mp4", poster = false)
    private val probe = VideoProbe(42_000, 720, 1280)

    private fun composer(
        onRecordVideo: (() -> Unit)? = null, onPickPhoto: () -> Unit = {}, pendingVideo: PendingVideo? = null,
        onRemoveVideo: () -> Unit = {}, onSend: () -> Unit = {},
    ) = compose.setContent {
        BijeTheme {
            Composer(
                TextFieldState(), isEditing = false, enabled = true, focusRequest = 0, onTyping = {}, onSend = onSend,
                onPickPhoto = onPickPhoto, onTakePhoto = {}, onPasteImage = {}, onRecordVideo = onRecordVideo,
                pendingVideo = pendingVideo, onRemoveVideo = onRemoveVideo, onStartVoice = {},
            )
        }
    }

    @Test
    fun plusOffersToFilmAVideoAndPhotosAndVideos() {
        var filmed = 0
        var picked = 0
        composer(onRecordVideo = { filmed++ }, onPickPhoto = { picked++ })
        compose.onNodeWithContentDescription("Joindre une photo, une vidéo ou un fichier").performClick()
        compose.onNodeWithText("Prendre une photo").assertIsDisplayed()
        compose.onNodeWithText("Filmer une vidéo").performClick()
        assertEquals(1, filmed)
        compose.onNodeWithTag("composer.photo").performClick()
        compose.onNodeWithText("Photos et vidéos").performClick()
        assertEquals(1, picked)
    }

    @Test
    fun withoutACameraNoFilming() {
        composer(onRecordVideo = null)
        compose.onNodeWithTag("composer.photo").performClick()
        compose.onNodeWithText("Filmer une vidéo").assertDoesNotExist()
        compose.onNodeWithText("Photos et vidéos").assertIsDisplayed()
    }

    @Test
    fun aPreparingVideoCannotBeSentYet() {
        var removed = 0
        composer(pendingVideo = PendingVideo(Uri.parse("content://media/1"), probe, null), onRemoveVideo = { removed++ })
        compose.onNodeWithTag("composer.pendingVideo").assertIsDisplayed()
        compose.onNodeWithText("Préparation…").assertIsDisplayed()
        compose.onNodeWithContentDescription("Vidéo à envoyer, 0:42", useUnmergedTree = true).assertExists()
        compose.onNodeWithTag("composer.mic").assertDoesNotExist()
        compose.onNodeWithTag("composer.send").assertIsNotEnabled()
        compose.onNodeWithContentDescription("Retirer la vidéo").performClick()
        assertEquals(1, removed)
    }

    @Test
    fun aPreparedVideoSends() {
        var sent = 0
        val prepared = File.createTempFile("video", ".mp4")
        composer(pendingVideo = PendingVideo(Uri.parse("content://media/1"), probe, null, prepared), onSend = { sent++ })
        compose.onNodeWithText("Préparation…").assertDoesNotExist()
        compose.onNodeWithTag("composer.send").assertIsEnabled().performClick()
        assertEquals(1, sent)
        prepared.delete()
    }

    private fun bubble(
        status: DeliveryStatus, mediaId: String?, opened: MutableList<String>, upload: UploadProgress? = null, isSaved: Boolean = false,
    ) {
        val message = MessageRecord(
            "v1", "g", if (status == DeliveryStatus.SENT) 1 else null, "tom", "video", "Le premier pas", mediaId, null, null, Instant.now(),
            null, null, status, 1, video = video,
        )
        val row = MessageRow(message, UserRecord("tom", "Tom", null, "human"), false, null, emptyList(), null, null)
        compose.setContent {
            BijeTheme {
                MessageBubble(
                    row, BubblePosition(true, true, null), isGroup = false, me = "me", mentionNames = emptyList(), showOthersStyles = true,
                    actions = BubbleActions(onOpenVideo = { opened += it }), upload = upload, isSaved = isSaved,
                )
            }
        }
    }

    @Test
    fun bubbleShowsTheLengthAndCaptionAndPlays() {
        val opened = mutableListOf<String>()
        bubble(DeliveryStatus.SENT, "a1", opened)
        compose.onNodeWithContentDescription("Vidéo, 1:05, toucher pour lire", useUnmergedTree = true).assertExists()
        compose.onNodeWithText("Le premier pas", substring = true, useUnmergedTree = true).assertExists()
        compose.onNodeWithTag("bubble.video.sending", useUnmergedTree = true).assertDoesNotExist()
        compose.onNodeWithTag("bubble.video", useUnmergedTree = true).performClick()
        assertEquals(listOf("a1"), opened)
    }

    @Test
    fun aVideoBeingSentShowsASpinnerAndDoesNotPlay() {
        val opened = mutableListOf<String>()
        bubble(DeliveryStatus.PENDING, null, opened)
        compose.onNodeWithTag("bubble.video.sending", useUnmergedTree = true).assertExists()
        compose.onNodeWithTag("bubble.video", useUnmergedTree = true).performClick()
        assertEquals(emptyList<String>(), opened)
    }

    @Test
    fun aVideoBeingUploadedShowsItsPercentThenTheSpinnerOnceAllIsSent() {
        val opened = mutableListOf<String>()
        bubble(DeliveryStatus.PENDING, null, opened, upload = UploadProgress(3_360_000, 8_000_000))
        compose.onNodeWithTag("bubble.video.progress", useUnmergedTree = true).assertExists()
        compose.onNodeWithTag("bubble.video.sending", useUnmergedTree = true).assertDoesNotExist()
        compose.onNodeWithContentDescription("Vidéo, 1:05, envoi 42 %", useUnmergedTree = true).assertExists()
    }

    @Test
    fun anUploadDoneWaitsWithTheSpinnerAndTheLength() {
        bubble(DeliveryStatus.PENDING, null, mutableListOf(), upload = UploadProgress(8_000_000, 8_000_000))
        compose.onNodeWithTag("bubble.video.progress", useUnmergedTree = true).assertDoesNotExist()
        compose.onNodeWithTag("bubble.video.sending", useUnmergedTree = true).assertExists()
        compose.onNodeWithContentDescription("Vidéo, 1:05", useUnmergedTree = true).assertExists()
    }

    @Test
    fun aSavedVideoSaysSo() {
        bubble(DeliveryStatus.SENT, "a1", mutableListOf(), isSaved = true)
        compose.onNodeWithContentDescription("Déjà enregistrée", useUnmergedTree = true).assertExists()
    }

    private fun pullArea(released: MutableList<Float>) = compose.setContent {
        androidx.compose.foundation.layout.Box(
            androidx.compose.ui.Modifier.size(400.dp, 800.dp).testTag("pull")
                .pointerInput(Unit) { pullToClose(onPull = {}, onRelease = { released += it / density }) },
        )
    }

    @Test
    fun aPullDownIsSeenAndAPullSidewaysIsNot() {
        val released = mutableListOf<Float>()
        pullArea(released)
        compose.onNodeWithTag("pull").performTouchInput { swipeDown(startY = 100f, endY = 700f) }
        compose.onNodeWithTag("pull").performTouchInput { swipeRight(startX = 10f, endX = 390f) }
        assertEquals(1, released.size)
        assertTrue(com.riento.bije.kit.presentation.VideoRules.closesOnPull(released.single()))
    }

    @Test
    fun thePlayersControlsKeepTheirTouches() {
        val released = mutableListOf<Float>()
        pullArea(released)
        compose.onNodeWithTag("pull").performTouchInput { swipeDown(startY = bottom - 10f, endY = bottom) }
        assertEquals(emptyList<Float>(), released)
    }
}
