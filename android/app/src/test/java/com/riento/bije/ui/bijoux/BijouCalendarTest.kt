package com.riento.bije.ui.bijoux

import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import com.riento.bije.kit.presentation.CalendarSync
import com.riento.bije.ui.theme.BijeTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/** Calendar access refused (#255): after « Ne plus demander » the settings are the way back, the frozen copy stays. */
@RunWith(RobolectricTestRunner::class)
class BijouCalendarTest {
    @get:Rule val compose = createComposeRule()

    private val taps = mutableListOf<String>()

    private fun show() = compose.setContent {
        BijeTheme {
            CalendarNoAccessDialog(onSettings = { taps += "settings" }, onAdd = { taps += "add" }, onDismiss = { taps += "cancel" })
        }
    }

    @Test
    fun saysWhyAndOffersTheSettings() {
        show()
        compose.onNodeWithText(CalendarSync.NO_ACCESS).assertIsDisplayed()
        compose.onNodeWithText("Ouvrir les Réglages").assertIsDisplayed().performClick()
        assertEquals(listOf("settings"), taps)
    }

    @Test
    fun addStillMakesTheFrozenCopy() {
        show()
        compose.onNodeWithTag("bijou.calendarFrozen").assertIsDisplayed().performClick()
        compose.onNodeWithText("Annuler").performClick()
        assertEquals(listOf("add", "cancel"), taps)
    }
}
