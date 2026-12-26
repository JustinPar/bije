package com.riento.bije.ui.safety

import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextInput
import com.riento.bije.ui.theme.BijeTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/** #3: the report sheet, the line of a blocked person's message, the blocked composer. */
@RunWith(RobolectricTestRunner::class)
class SafetyViewsTest {
    @get:Rule val compose = createComposeRule()

    @Test
    fun theReportSheetSendsTheReasonAndTheBox() {
        val sent = mutableListOf<Pair<String, Boolean>>()
        var closed = false
        compose.setContent { BijeTheme { ReportSheet("Tom", canBlockAuthor = true, onSubmit = { r, b -> sent += r to b }) { closed = true } } }
        compose.onNodeWithTag("report.reason").performTextInput("Insultes")
        compose.onNodeWithText("Bloquer aussi Tom").performClick()
        compose.onNodeWithTag("report.submit").performClick()
        compose.waitUntil { closed }
        assertEquals(listOf("Insultes" to true), sent)
    }

    @Test
    fun anAiMessageOffersNoBlock() {
        compose.setContent { BijeTheme { ReportSheet("ia", canBlockAuthor = false, onSubmit = { _, _ -> }) {} } }
        compose.onNodeWithText("Signaler le message").assertIsDisplayed()
        compose.onNodeWithTag("report.block").assertDoesNotExist()
    }

    @Test
    fun aBlockedPersonsMessageShowsOnTap() {
        var revealed = false
        compose.setContent { BijeTheme { HiddenMessageRow { revealed = true } } }
        compose.onNodeWithText("Message d'une personne bloquée").performClick()
        assertTrue(revealed)
    }

    @Test
    fun theBlockedComposerOffersToUnblock() {
        var unblocked = false
        compose.setContent { BijeTheme { BlockedComposerBar("Tu as bloqué Tom.") { unblocked = true } } }
        compose.onNodeWithText("Tu as bloqué Tom.").assertIsDisplayed()
        compose.onNodeWithText("Débloquer").performClick()
        assertTrue(unblocked)
    }
}
