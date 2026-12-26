package com.riento.bije.ui.onboarding

import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.platform.UriHandler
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

    private class Fake(var failure: Exception? = null, override val serverUrl: String? = "https://bije.example.org") : OnboardingActions {
        val calls = mutableListOf<String>()
        override suspend fun register(serverUrl: String?, invite: String, displayName: String, password: String) {
            calls += "register:$serverUrl:$invite:$displayName"
            failure?.let { throw it }
        }
        override suspend fun login(serverUrl: String?, displayName: String, password: String) {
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
        assertEquals(listOf("register:https://bije.example.org:9f86d081884c7d65:Léa"), fake.calls)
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

    /** #88, #5: discreet links to the showcase site's pages, before any account exists. */
    @Test
    fun showcaseLinksAreOffered() {
        show(Fake())
        compose.onNodeWithText("Confidentialité").performScrollTo().assertIsDisplayed()
        compose.onNodeWithText("Assistance").performScrollTo().assertIsDisplayed()
        compose.onNodeWithText("Conditions d'utilisation").performScrollTo().assertIsDisplayed()
    }

    /** #5: a full invite link names its server; the address field stays hidden. */
    @Test
    fun anInviteLinkNeedsNoServerField() {
        val fake = Fake(serverUrl = null)
        show(fake, invite = "https://bije.example.org/invite/9f86d081884c7d65")
        compose.onNodeWithTag("onboarding.server").assertDoesNotExist()
        compose.onNodeWithTag("onboarding.name").performTextInput("Léa")
        compose.onNodeWithTag("onboarding.password").performTextInput("12345678")
        compose.onNodeWithTag("onboarding.terms").performScrollTo().performClick()
        compose.onNodeWithTag("onboarding.submit").performScrollTo().performClick()
        compose.waitUntil { fake.calls.isNotEmpty() }
        assertEquals(listOf("register:null:https://bije.example.org/invite/9f86d081884c7d65:Léa"), fake.calls)
    }

    /** #5: the terms beside the box are those of the invite link's server; the showcase site's for a bare code. */
    @Test
    fun termsLinkFollowsTheInviteLinksServer() {
        val opened = mutableListOf<String>()
        val handler = object : UriHandler { override fun openUri(uri: String) { opened += uri } }
        var invite by mutableStateOf("https://bije.example.org/invite/9f86d081884c7d65")
        compose.setContent {
            BijeTheme { CompositionLocalProvider(LocalUriHandler provides handler) { OnboardingScreen(Fake(serverUrl = null), invite) } }
        }
        compose.onNodeWithTag("onboarding.termsLink").performScrollTo().performClick()
        invite = "9f86d081884c7d65"
        compose.waitForIdle()
        compose.onNodeWithTag("onboarding.termsLink").performScrollTo().performClick()
        compose.onNodeWithTag("onboarding.terms.link").performScrollTo().performClick()
        assertEquals(
            listOf(
                "https://bije.example.org/conditions.html",
                "https://justinpar.github.io/bije/conditions.html",
                "https://justinpar.github.io/bije/conditions.html",
            ),
            opened,
        )
    }

    /** #5: a bare code asks for the server. */
    @Test
    fun aBareCodeShowsTheServerField() {
        show(Fake(serverUrl = null), invite = "9f86d081884c7d65")
        compose.onNodeWithTag("onboarding.server").performScrollTo().assertIsDisplayed()
        compose.onNodeWithText("Par exemple bije.exemple.fr").assertExists()
    }

    /** #5: signing in needs « Adresse du serveur », visible, empty on a fresh install. */
    @Test
    fun loginRequiresTheServerAddress() {
        val fake = Fake(serverUrl = null)
        show(fake)
        compose.onNodeWithText("J'ai déjà un compte").performClick()
        compose.onNodeWithText("Adresse du serveur").performScrollTo().assertIsDisplayed()
        compose.onNodeWithTag("onboarding.name").performTextInput("Léa")
        compose.onNodeWithTag("onboarding.password").performTextInput("12345678")
        compose.onNodeWithTag("onboarding.submit").performScrollTo().performClick()
        compose.onNodeWithText("Indique l'adresse du serveur.").assertIsDisplayed()
        assertEquals(emptyList<String>(), fake.calls)
        compose.onNodeWithTag("onboarding.server").performTextInput(" bije.example.org ")
        compose.onNodeWithTag("onboarding.submit").performScrollTo().performClick()
        compose.waitUntil { fake.calls.isNotEmpty() }
        assertEquals(listOf("login:bije.example.org:Léa"), fake.calls)
    }

    /** #5: after a logout, the last address is offered again. */
    @Test
    fun loginOffersTheLastAddress() {
        show(Fake())
        compose.onNodeWithText("J'ai déjà un compte").performClick()
        compose.onNodeWithText("https://bije.example.org").performScrollTo().assertIsDisplayed()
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
