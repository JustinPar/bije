package com.riento.bije.ui.settings

import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextInput
import com.riento.bije.kit.net.ApiError
import com.riento.bije.ui.theme.BijeTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class DeleteAccountScreenTest {
    @get:Rule val compose = createComposeRule()

    private val passwords = mutableListOf<String>()
    private val errors = mutableListOf<Throwable>()
    private var backs = 0

    private fun show(failure: Exception? = null) = compose.setContent {
        BijeTheme {
            DeleteAccountScreen(
                onBack = { backs += 1 },
                onDelete = { passwords += it; failure?.let { e -> throw e } },
                onError = { errors += it },
            )
        }
    }

    @Test
    fun explainsWhatGoesAndNeedsThePassword() {
        show()
        compose.onNodeWithText("Tu quittes tous tes groupes.", substring = true).assertIsDisplayed()
        compose.onNodeWithTag("deleteAccount.confirm").assertIsNotEnabled()
        compose.onNodeWithTag("deleteAccount.password").performTextInput("12345678")
        compose.onNodeWithTag("deleteAccount.confirm").assertIsEnabled().performClick()
        compose.waitUntil { passwords.isNotEmpty() }
        assertEquals(listOf("12345678"), passwords)
        assertTrue(errors.isEmpty())
    }

    @Test
    fun wrongPasswordStaysWithItsOwnMessage() {
        show(failure = ApiError.Http(401, "invalid_credentials", "invalid password"))
        compose.onNodeWithTag("deleteAccount.password").performTextInput("nope")
        compose.onNodeWithTag("deleteAccount.confirm").performClick()
        compose.waitUntil { compose.onAllNodesWithText("Mot de passe incorrect.").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("Mot de passe incorrect.").assertIsDisplayed()
        assertEquals(listOf("nope"), passwords)
        assertTrue(errors.isEmpty())
        assertEquals(0, backs)
    }

    @Test
    fun otherErrorsGoToTheUsualDisplay() {
        show(failure = ApiError.Transport("offline"))
        compose.onNodeWithTag("deleteAccount.password").performTextInput("12345678")
        compose.onNodeWithTag("deleteAccount.confirm").performClick()
        compose.waitUntil { errors.isNotEmpty() }
        assertEquals(ApiError.Transport("offline"), errors.single())
    }

    @Test
    fun cancelGoesBack() {
        show()
        compose.onNodeWithTag("deleteAccount.cancel").performClick()
        assertEquals(1, backs)
    }
}
