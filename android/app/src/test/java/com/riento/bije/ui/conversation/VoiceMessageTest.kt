package com.riento.bije.ui.conversation

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertTextEquals
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import com.riento.bije.kit.model.VoiceDto
import com.riento.bije.kit.store.DeliveryStatus
import com.riento.bije.kit.store.MessageRecord
import com.riento.bije.ui.theme.BijeTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import java.time.Instant

/** A voice message in its bubble (#14): player, transcript, summary, expired audio. */
@RunWith(RobolectricTestRunner::class)
class VoiceMessageTest {
    @get:Rule val compose = createComposeRule()

    private fun message(voice: VoiceDto?, mediaId: String? = "a1") = MessageRecord(
        "v1", "g", 1, "tom", "voice", "", mediaId, null, null, Instant.EPOCH, null, null, DeliveryStatus.SENT, 0, voice,
    )

    private fun show(message: MessageRecord, playback: VoicePlayback = VoicePlayback(), onToggle: (String) -> Unit = {}) =
        compose.setContent { BijeTheme { VoiceMessage(message, playback, Color.Black, Color.Gray, onToggle) { _, _ -> } } }

    @Test
    fun pendingShowsTheLengthAndWaitsForTheTranscript() {
        var toggled: String? = null
        show(message(VoiceDto(42_000)), onToggle = { toggled = it })
        compose.onNodeWithText("0:42").assertIsDisplayed()
        compose.onNodeWithTag("bubble.voice.transcript").assertTextEquals("Transcription…")
        compose.onNodeWithTag("bubble.voice.play").performClick()
        assertEquals("a1", toggled)
    }

    @Test
    fun noPlayWhileATakeIsRecorded() {
        var toggled: String? = null
        show(message(VoiceDto(42_000)), VoicePlayback(blocked = true), onToggle = { toggled = it })
        compose.onNodeWithTag("bubble.voice.play").assertIsNotEnabled().performClick()
        assertEquals(null, toggled)
    }

    @Test
    fun summaryThenTheWholeTranscript() {
        show(message(VoiceDto(95_000, "done", "Tout le texte", "En bref")))
        compose.onNodeWithTag("bubble.voice.transcript").assertTextEquals("✨ Résumé : En bref")
        compose.onNodeWithTag("bubble.voice.full").assertDoesNotExist()
        compose.onNodeWithText("Voir la transcription").performClick()
        compose.onNodeWithTag("bubble.voice.full").assertTextEquals("Tout le texte")
        compose.onNodeWithText("Masquer la transcription").assertIsDisplayed()
    }

    @Test
    fun expiredShowsTheWholeTranscript() {
        show(message(VoiceDto(95_000, "done", "Tout le texte", "En bref")), VoicePlayback(expired = setOf("a1")))
        compose.onNodeWithTag("bubble.voice.expired").assertTextEquals("Audio expiré")
        compose.onNodeWithTag("bubble.voice.play").assertDoesNotExist()
        compose.onNodeWithTag("bubble.voice.transcript").assertTextEquals("Tout le texte")
    }

    @Test
    fun failedAndSilent() {
        show(message(VoiceDto(3_000, "failed")))
        compose.onNodeWithTag("bubble.voice.transcript").assertTextEquals("Transcription indisponible")
    }

    @Test
    fun playingShowsThePosition() {
        show(message(VoiceDto(42_000, "done", "")), VoicePlayback(currentId = "a1", isPlaying = true, positionMs = 12_000))
        compose.onNodeWithText("0:12").assertIsDisplayed()
        compose.onNodeWithTag("bubble.voice.transcript").assertTextEquals("(aucune parole détectée)")
    }
}
