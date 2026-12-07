package com.riento.bije.ui.conversation

import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import com.riento.bije.kit.model.SlashCommand
import com.riento.bije.ui.theme.BijeTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/** The « / » list of the composer (#267): name, usage and description per row; a tap picks the command. */
@RunWith(RobolectricTestRunner::class)
class SlashCommandSuggestionsTest {
    @get:Rule val compose = createComposeRule()

    @Test
    fun rowsShowNameUsageAndDescription() {
        val commands = listOf(
            SlashCommand("qui", "[question]", "Tire quelqu'un au sort dans la conversation", "server"),
            SlashCommand("rappel", "<délai> <texte>", "Fait revenir ce message dans la conversation plus tard", "server"),
        )
        val picked = mutableListOf<String>()
        compose.setContent { BijeTheme { SlashCommandSuggestions(commands) { picked += it.name } } }
        compose.onNodeWithText("/qui").assertIsDisplayed()
        compose.onNodeWithText("<délai> <texte>").assertIsDisplayed()
        compose.onNodeWithText("Fait revenir ce message dans la conversation plus tard").assertIsDisplayed()
        compose.onNodeWithTag("composer.slash.rappel").performClick()
        assertEquals(listOf("rappel"), picked)
    }
}
