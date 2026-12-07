package com.riento.bije.ui.details

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import com.riento.bije.kit.model.ConversationSettingsDto
import com.riento.bije.kit.model.SettingsDto
import com.riento.bije.ui.theme.BijeTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/** « Styles des autres » in a conversation's details: three choices, the first one back to my general setting. */
@RunWith(RobolectricTestRunner::class)
class OthersStylesRowTest {
    @get:Rule val compose = createComposeRule()

    private val chosen = mutableListOf<Boolean?>()

    @Test
    fun theRowRecallsTheGeneralSettingAndSetsAChoice() {
        compose.setContent { BijeTheme { OthersStylesRow(SettingsDto(showOthersStyles = false), "g") { chosen += it } } }
        compose.onNodeWithText("Comme dans Réglages (masqués)").assertIsDisplayed()
        compose.onNodeWithTag("details.othersStyles").performClick()
        compose.onNodeWithTag("details.othersStyles.shown").assertIsDisplayed()
        compose.onNodeWithTag("details.othersStyles.hidden").assertIsDisplayed()
        compose.onNodeWithTag("details.othersStyles.asSettings").performClick()
        assertEquals("the current choice sends nothing", emptyList<Boolean?>(), chosen)
        compose.onNodeWithTag("details.othersStyles").performClick()
        compose.onNodeWithTag("details.othersStyles.shown").performClick()
        assertEquals(listOf<Boolean?>(true), chosen)
    }

    @Test
    fun aChoiceShowsAndIsRemovedWithNull() {
        var settings by mutableStateOf(SettingsDto(showOthersStyles = true, conversations = listOf(ConversationSettingsDto("g", false))))
        compose.setContent { BijeTheme { OthersStylesRow(settings, "g") { chosen += it } } }
        compose.onNodeWithText("Masqués").assertIsDisplayed()
        compose.onNodeWithTag("details.othersStyles").performClick()
        compose.onNodeWithText("Comme dans Réglages (affichés)").assertIsDisplayed()
        compose.onNodeWithTag("details.othersStyles.asSettings").performClick()
        assertEquals(listOf<Boolean?>(null), chosen)
        settings = settings.withOthersStylesChoice("g", null)
        compose.onNodeWithText("Comme dans Réglages (affichés)").assertIsDisplayed()
    }
}
