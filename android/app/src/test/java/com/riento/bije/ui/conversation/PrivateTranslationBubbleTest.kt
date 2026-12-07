package com.riento.bije.ui.conversation

import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import com.riento.bije.kit.model.PrivateTranslationDto
import com.riento.bije.kit.presentation.BubblePosition
import com.riento.bije.kit.store.DeliveryStatus
import com.riento.bije.kit.store.MessageRecord
import com.riento.bije.kit.store.MessageRow
import com.riento.bije.kit.store.UserRecord
import com.riento.bije.ui.theme.BijeTheme
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import java.time.Instant

/** « Traduire » (2026-11-07): the bubble shows my translation, the original a tap away, and the request on its way. */
@RunWith(RobolectricTestRunner::class)
class PrivateTranslationBubbleTest {
    @get:Rule val compose = createComposeRule()

    private val translation = PrivateTranslationDto("m1", "fr", "en", "🌐 Traduit de l'anglais", "On se voit samedi ?")

    private fun show(translated: Boolean = true, translating: Boolean = false) {
        val message = MessageRecord(
            "m1", "g", 1, "tom", "text", "See you Saturday?", null, null, null, Instant.now(), null, null, DeliveryStatus.SENT, 1,
        )
        val row = MessageRow(
            message, UserRecord("tom", "Tom", null, "human"), false, null, emptyList(), null, null,
            privateTranslation = translation.takeIf { translated },
        )
        compose.setContent {
            BijeTheme {
                MessageBubble(
                    row, BubblePosition(true, true, null), isGroup = true, me = "me", mentionNames = emptyList(), showOthersStyles = true,
                    actions = BubbleActions(), isTranslating = translating,
                )
            }
        }
    }

    @Test
    fun theTranslationTakesThePlaceOfTheTextAndTheOriginalIsATapAway() {
        show()
        compose.onNodeWithText("On se voit samedi ?", substring = true, useUnmergedTree = true).assertExists()
        compose.onNodeWithText("See you Saturday?", substring = true, useUnmergedTree = true).assertDoesNotExist()
        compose.onNodeWithText("🌐 Traduit de l'anglais · Voir l'original", useUnmergedTree = true).assertExists()
        compose.onNodeWithTag("privateTranslation-toggle", useUnmergedTree = true).performClick()
        compose.onNodeWithText("See you Saturday?", substring = true, useUnmergedTree = true).assertExists()
        compose.onNodeWithText("🌐 Traduit de l'anglais · Voir la traduction", useUnmergedTree = true).assertExists()
    }

    @Test
    fun untranslatedBubbleHasNoMark() {
        show(translated = false)
        compose.onNodeWithText("See you Saturday?", substring = true, useUnmergedTree = true).assertExists()
        compose.onNodeWithTag("privateTranslation-toggle", useUnmergedTree = true).assertDoesNotExist()
    }

    @Test
    fun aRequestOnItsWayShowsUnderTheBubble() {
        show(translated = false, translating = true)
        compose.onNodeWithTag("bubble.translating", useUnmergedTree = true).assertIsDisplayed()
        compose.onNodeWithText("🌐 Traduction…", useUnmergedTree = true).assertExists()
    }
}
