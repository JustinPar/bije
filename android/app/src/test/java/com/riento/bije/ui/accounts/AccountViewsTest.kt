package com.riento.bije.ui.accounts

import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextInput
import com.riento.bije.kit.accounts.Account
import com.riento.bije.kit.accounts.ServerBadges
import com.riento.bije.kit.model.ServerInfoDto
import com.riento.bije.ui.theme.BijeTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class AccountViewsTest {
    @get:Rule val compose = createComposeRule()

    private val famille = Account("a", "https://famille.example", "u1", 1, server = ServerInfoDto("Famille Martin", "Famille"), myName = "Léa")
    private val asso = Account("b", "https://asso.example", "u2", 2, server = ServerInfoDto("Asso du quartier", "Asso"), lastUsedAt = 10, myName = "Léa M.")

    @Test
    fun thePickerPutsTheLastUsedFirst() {
        val picked = mutableListOf<String>()
        compose.setContent { BijeTheme { ServerPickerSheet(listOf(famille, asso), ServerBadges.resolve(listOf(famille, asso)), { picked += it }) {} } }
        compose.onNodeWithText(AccountTexts.PICKER_TITLE).assertIsDisplayed()
        compose.onNodeWithText(AccountTexts.LAST_USED).assertIsDisplayed()
        compose.onNodeWithText(AccountTexts.PICKER_FOOTER).assertIsDisplayed()
        compose.onNodeWithTag("serverPicker.b").performClick()
        assertEquals(listOf("b"), picked)
    }

    @Test
    fun joinWaitsForTheTermsOfThisServer() {
        val joined = mutableListOf<String>()
        compose.setContent {
            BijeTheme { JoinServerSheet("https://asso.example", ServerInfoDto("Asso du quartier", "Asso"), null, { name, _ -> joined += name }) {} }
        }
        compose.onNodeWithText("Rejoindre Asso du quartier").assertIsDisplayed()
        compose.onNodeWithText("asso.example").assertIsDisplayed()
        compose.onNodeWithText(AccountTexts.OTHERS_STAY).assertIsDisplayed()
        compose.onNodeWithTag("join.name").performTextInput("Léa")
        compose.onNodeWithTag("join.password").performTextInput("un mot de passe")
        compose.onNodeWithTag("join.submit").assertIsNotEnabled()
        compose.onNodeWithTag("join.terms").performClick()
        compose.onNodeWithTag("join.submit").assertIsEnabled().performClick()
        compose.waitUntil(5_000) { joined.isNotEmpty() }
        assertEquals(listOf("Léa"), joined)
    }

    @Test
    fun accountsListShowsMeAndTheAddRow() {
        compose.setContent {
            BijeTheme { AccountsSettingsScreen(listOf(famille, asso), ServerBadges.resolve(listOf(famille, asso)), mapOf("a" to 3), {}, {}) }
        }
        compose.onNodeWithText("Famille Martin").assertIsDisplayed()
        compose.onNodeWithText("Moi : Léa · famille.example").assertIsDisplayed()
        compose.onNodeWithText("3").assertIsDisplayed()
        compose.onNodeWithText(AccountTexts.ADD_SERVER).assertIsDisplayed()
    }

    @Test
    fun joinNamesWhoInvites() {
        compose.setContent { BijeTheme { JoinServerSheet("https://asso.example", null, "Léa", { _, _ -> }) {} } }
        compose.onNodeWithText("Léa t'invite sur ce serveur Bije.").assertIsDisplayed()
    }

    /** Rule 9: each colour is named for screen readers; « Mon serveur » also offers « Aucune ». */
    @Test
    fun paletteNamesItsColoursAndOffersNone() {
        val picked = mutableListOf<String?>()
        compose.setContent { BijeTheme { PaletteRow("#0f9f6e", noneColor = "#2450ff") { picked += it } } }
        compose.onNodeWithContentDescription("Vert, choisie").assertIsDisplayed()
        compose.onNodeWithContentDescription("Moutarde").assertIsDisplayed()
        compose.onNodeWithContentDescription("Aucune").performClick()
        assertEquals(listOf<String?>(null), picked)
    }

    @Test
    fun accountsSettingsEndWithTheAppSection() {
        compose.setContent {
            BijeTheme { AccountsSettingsScreen(listOf(famille, asso), ServerBadges.resolve(listOf(famille, asso)), emptyMap(), {}, {}) }
        }
        compose.onNodeWithText(AccountTexts.APP).assertExists()
        compose.onNodeWithTag("settings.app.notifications").assertExists()
    }
}
