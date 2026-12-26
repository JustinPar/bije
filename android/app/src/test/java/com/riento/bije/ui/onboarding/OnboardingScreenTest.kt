package com.riento.bije.ui.onboarding

import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import com.riento.bije.kit.net.ApiError
import com.riento.bije.ui.theme.BijeTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class OnboardingScreenTest {
    @get:Rule val compose = createComposeRule()

    private class Fake(var failure: Exception? = null) : OnboardingActions {
        val calls = mutableListOf<String>()
        override val serverUrl = "https://bije.pariente.org"
        override suspend fun register(serverUrl: String, invite: String, displayName: String, password: String) {
            calls += "register:$serverUrl:$invite:$displayName"
            failure?.let { throw it }
        }
        override suspend fun login(serverUrl: String, displayName: String, password: String) {
            calls += "login:$serverUrl:$displayName"
            failure?.let { throw it }
        }
    }

    private fun show(fake: Fake, invite: String? = null) = compose.setContent { BijeTheme { OnboardingScreen(fake, invite) } }

    @Test
    fun shortPasswordIsRefusedBeforeAnyRequest() {
        val fake = Fake()
        show(fake)
        compose.onNodeWithTag("onboarding.name").performTextInput("Léa")
        compose.onNodeWithTag("onboarding.password").performTextInput("1234")
        compose.onNodeWithTag("onboarding.terms").performScrollTo().performClick()
        compose.onNodeWithTag("onboarding.submit").performScrollTo().performClick()
        compose.onNodeWithText("8 caractères minimum pour le mot de passe.").assertIsDisplayed()
        assertEquals(emptyList<String>(), fake.calls)
    }

    @Test
    fun registerSendsTheFieldsAndAnInviteFromALink() {
        val fake = Fake()
        show(fake, invite = "9f86d081884c7d65")
        compose.onNodeWithTag("onboarding.name").performTextInput("Léa")
        compose.onNodeWithTag("onboarding.password").performTextInput("12345678")
        compose.onNodeWithTag("onboarding.terms").performScrollTo().performClick()
        compose.onNodeWithTag("onboarding.submit").performScrollTo().performClick()
        compose.waitUntil { fake.calls.isNotEmpty() }
        assertEquals(listOf("register:https://bije.pariente.org:9f86d081884c7d65:Léa"), fake.calls)
    }

    /** #3: no sign-up before « J'accepte les conditions d'utilisation » is ticked; signing in needs none. */
    @Test
    fun signUpWaitsForTheTerms() {
        show(Fake(), invite = "9f86d081884c7d65")
        compose.onNodeWithTag("onboarding.name").performTextInput("Léa")
        compose.onNodeWithTag("onboarding.password").performTextInput("12345678")
        compose.onNodeWithTag("onboarding.submit").performScrollTo().assertIsNotEnabled()
        compose.onNodeWithText("Lire les conditions d'utilisation").performScrollTo().assertIsDisplayed()
        compose.onNodeWithText("J'accepte les conditions d'utilisation").performScrollTo().performClick()
        compose.onNodeWithTag("onboarding.submit").performScrollTo().assertIsEnabled()
        compose.onNodeWithText("J'ai déjà un compte").performScrollTo().performClick()
        compose.onNodeWithTag("onboarding.terms").assertDoesNotExist()
    }

    /** #88: a discreet link to the privacy page, before any account exists. */
    @Test
    fun privacyLinkIsOffered() {
        show(Fake())
        compose.onNodeWithText("Confidentialité").performScrollTo().assertIsDisplayed()
    }

    @Test
    fun loginShowsTheServerErrorInFrench() {
        val fake = Fake(failure = ApiError.Http(401, "invalid_credentials", ""))
        show(fake)
        compose.onNodeWithText("J'ai déjà un compte").performClick()
        compose.onNodeWithText("Content de te revoir.").assertIsDisplayed()
        compose.onNodeWithTag("onboarding.name").performTextInput("Léa")
        compose.onNodeWithTag("onboarding.password").performTextInput("12345678")
        compose.onNodeWithText("Se connecter").performClick()
        compose.waitUntil { fake.calls.isNotEmpty() }
        compose.onNodeWithText("Nom ou mot de passe incorrect.").assertIsDisplayed()
    }
}
