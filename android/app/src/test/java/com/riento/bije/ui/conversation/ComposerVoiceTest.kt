package com.riento.bije.ui.conversation

import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.foundation.text.input.setTextAndPlaceCursorAtEnd
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertTextEquals
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import com.riento.bije.ui.theme.BijeTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/** The composer's voice part (#14): the microphone stands where « Envoyer » is, then the recording bar. */
@RunWith(RobolectricTestRunner::class)
class ComposerVoiceTest {
    @get:Rule val compose = createComposeRule()

    private fun show(draft: TextFieldState, voice: VoiceTakeState = VoiceTakeState(), onStart: () -> Unit = {}, onSendVoice: () -> Unit = {}) =
        compose.setContent {
            BijeTheme {
                Composer(
                    draft, isEditing = false, enabled = true, focusRequest = 0, onTyping = {}, onSend = {}, onPickPhoto = {},
                    onTakePhoto = null, onPasteImage = {}, voice = voice, onStartVoice = onStart, onSendVoice = onSendVoice,
                )
            }
        }

    @Test
    fun microphoneWhileEmptyThenSend() {
        val draft = TextFieldState()
        var started = 0
        show(draft, onStart = { started++ })
        compose.onNodeWithTag("composer.mic").assertIsDisplayed().performClick()
        assertEquals(1, started)
        compose.onNodeWithTag("composer.send").assertDoesNotExist()
        draft.setTextAndPlaceCursorAtEnd("Salut")
        compose.waitForIdle()
        compose.onNodeWithTag("composer.send").assertIsDisplayed()
        compose.onNodeWithTag("composer.mic").assertDoesNotExist()
    }

    @Test
    fun recordingBarShowsTheTimeAndSends() {
        var sent = 0
        show(TextFieldState(), VoiceTakeState(VoiceTakeState.Phase.RECORDING, 42_000), onSendVoice = { sent++ })
        compose.onNodeWithTag("voice.elapsed").assertTextEquals("0:42")
        compose.onNodeWithTag("voice.pause").assertIsDisplayed()
        compose.onNodeWithTag("composer.text").assertDoesNotExist()
        compose.onNodeWithTag("voice.send").performClick()
        assertEquals(1, sent)
    }

    @Test
    fun pausedTakeCanBeListenedTo() {
        show(TextFieldState(), VoiceTakeState(VoiceTakeState.Phase.REVIEW, 5_000))
        compose.onNodeWithTag("voice.listen").assertIsDisplayed()
        compose.onNodeWithTag("voice.pause").assertDoesNotExist()
    }
}
