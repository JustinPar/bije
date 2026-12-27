package com.riento.bije.kit.session

import com.riento.bije.kit.net.ApiError
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

class SessionRulesTest {
    @Test
    fun deleteAccountWrongPasswordHasItsOwnText() {
        assertEquals("Mot de passe incorrect.", UserFacingError.deleteAccountMessage(ApiError.Http(401, "invalid_credentials", "")))
        assertEquals("Pas de connexion au serveur.", UserFacingError.deleteAccountMessage(ApiError.Transport("offline")))
        assertEquals(
            "Ton serveur ne permet pas encore de supprimer un compte. Réessaie après sa mise à jour.",
            UserFacingError.deleteAccountMessage(ApiError.Http(405, "http_405", "")),
        )
    }

    @Test
    fun normalizationAddsHttpsAndDropsTrailingSlash() {
        assertEquals("https://bije.example.org", AppConfig.normalizedServerUrl(" bije.example.org/ "))
        assertEquals("http://localhost:8080", AppConfig.normalizedServerUrl("http://localhost:8080/"))
        assertEquals("http://10.0.2.2:8080", AppConfig.normalizedServerUrl("http://10.0.2.2:8080"))
        assertNull(AppConfig.normalizedServerUrl(""))
        assertNull(AppConfig.normalizedServerUrl("ftp://example.com"))
        assertNull(AppConfig.normalizedServerUrl("$(BIJE_SERVER_URL)"))
    }

    /** #5: one canonical `scheme://host[:port]`, nothing that could hide another server. */
    @Test
    fun normalizationIsCanonicalAndRefusesHiddenServers() {
        assertEquals("https://bije.exemple.fr", AppConfig.normalizedServerUrl("HTTPS://Bije.Exemple.FR/"))
        assertEquals("https://bije.exemple.fr:8443", AppConfig.normalizedServerUrl("bije.exemple.fr:8443"))
        assertEquals("https://bije.exemple.fr", AppConfig.normalizedServerUrl("https://bije.exemple.fr:443"))
        assertEquals("http://[::1]:8080", AppConfig.normalizedServerUrl("http://[::1]:8080/"))
        assertEquals("already canonical: stored addresses are unchanged", "https://bije.example.org", AppConfig.normalizedServerUrl("https://bije.example.org"))
        for (refused in listOf(
            "https://a.b@evil.example/",
            "https://a.b@evil.example/invite",
            "https://user:pass@bije.exemple.fr",
            "user@bije.exemple.fr",
            "https://evil.example/https://bije.exemple.fr",
            "https://bije.exemple.fr/bije",
            "https://bije.exemple.fr//",
            "https://bije.exemple.fr/?a=1",
            "https://bije.exemple.fr?",
            "https://bije.exemple.fr/#x",
            "https://bije exemple.fr",
        )) {
            assertNull(refused, AppConfig.normalizedServerUrl(refused))
        }
    }

    @Test
    fun webSocketUrl() {
        assertEquals("wss://bije.example.org/ws", AppConfig.webSocketUrl("https://bije.example.org"))
        assertEquals("ws://localhost:8080/ws", AppConfig.webSocketUrl("http://localhost:8080"))
    }

    /** #88: the pages of the server in use; the showcase site before any server is known (#5). */
    @Test
    fun privacyAndSupportPages() {
        assertEquals("https://bije.example.org/confidentialite.html", AppConfig.privacyUrl("https://bije.example.org"))
        assertEquals("http://localhost:8080/confidentialite.html", AppConfig.privacyUrl(" http://localhost:8080/ "))
        assertEquals("https://bije.example.org/support.html", AppConfig.supportUrl("bije.example.org"))
        assertEquals("https://bije.example.org/conditions.html", AppConfig.termsUrl("bije.example.org"))
        assertEquals("https://justinpar.github.io/bije/confidentialite.html", AppConfig.privacyUrl(null))
        assertEquals("https://justinpar.github.io/bije/support.html", AppConfig.supportUrl(null))
        assertEquals("https://justinpar.github.io/bije/conditions.html", AppConfig.termsUrl(null))
        assertEquals("https://justinpar.github.io/bije/confidentialite.html", AppConfig.privacyUrl("ftp://x"))
    }

    /** #5: the invite link names its server; a bare code leaves the server to the user. */
    @Test
    fun inviteLinkGivesTheServerAndTheCode() {
        val code = "9f86d081884c7d65"
        assertEquals(InviteLink(code, "https://bije.example.org"), InviteLink.parse("https://bije.example.org/invite/$code"))
        assertEquals(InviteLink(code, "https://bije.example.org"), InviteLink.parse("bije.example.org/invite/$code"))
        assertEquals(InviteLink(code, "https://bije.example.org:8443"), InviteLink.parse("bije.example.org:8443/invite/$code"))
        assertEquals(InviteLink(code, "http://localhost:8080"), InviteLink.parse("  http://localhost:8080/invite/9F86D081884C7D65/\n"))
        assertEquals(InviteLink(code, "https://bije.example.org"), InviteLink.parse("https://bije.example.org/invite/$code/"))
        assertEquals(InviteLink(code, null), InviteLink.parse("ftp://bije.example.org/invite/$code"))
        assertEquals(InviteLink(code, "https://bije.example.org"), InviteLink.parse("https://bije.example.org/invite/$code?ref=sms#x"))
        assertEquals(InviteLink(code, "https://bije.example.org"), InviteLink.parse("Rejoins-moi : https://bije.example.org/invite/$code !"))
        assertEquals(InviteLink(code, "https://bije.example.org"), InviteLink.parse("(https://bije.example.org/invite/$code)"))
        assertEquals(InviteLink(code, "https://bije.example.org"), InviteLink.parse("« https://bije.example.org/invite/$code »"))
        assertEquals(InviteLink(code, "https://bije.example.org"), InviteLink.parse("Rejoins-moi:https://bije.example.org/invite/$code"))
        assertEquals(InviteLink(code, "https://bije.example.org"), InviteLink.parse("Rejoins-moi:HTTPS://Bije.Example.org/invite/$code"))
        assertEquals(InviteLink(code, "https://bije.example.org"), InviteLink.parse("Vu https://autre.example.org, puis https://bije.example.org/invite/$code"))
        assertEquals(InviteLink(code, "https://bije.example.org"), InviteLink.parse("(bije.example.org/invite/$code)"))
        assertEquals(InviteLink(code, "https://bije.example.org"), InviteLink.parse("lien;bije.example.org/invite/$code"))
        assertEquals(InviteLink(code, null), InviteLink.parse(" $code "))
        assertEquals(InviteLink(code, null), InviteLink.parse("/invite/$code"))
        // A trapped link names no server: the field is not filled.
        assertEquals(InviteLink(code, null), InviteLink.parse("https://a.b@evil.example/invite/$code"))
        assertEquals(InviteLink(code, null), InviteLink.parse("https://evil.example/https://bije.example.org/invite/$code"))
        assertEquals(InviteLink(code, null), InviteLink.parse("Rejoins-moi : https://evil.example/https://bije.example.org/invite/$code"))
        assertNull(InviteLink.parse("https://bije.example.org/invite/9f86d081884c7d6"))
        assertNull(InviteLink.parse(""))
    }

    @Test
    fun inviteAcceptsLinkOrBareCode() {
        assertEquals("9f86d081884c7d65", InviteCode.parse("https://bije.example.org/invite/9f86d081884c7d65"))
        assertEquals("9f86d081884c7d65", InviteCode.parse("  http://localhost:8080/invite/9F86D081884C7D65/\n"))
        assertEquals("9f86d081884c7d65", InviteCode.parse("https://bije.example.org/invite/9f86d081884c7d65?ref=sms#x"))
        assertEquals("9f86d081884c7d65", InviteCode.parse("9f86d081884c7d65"))
        assertEquals("9f86d081884c7d65", InviteCode.parse("Rejoins-moi : https://bije.example.org/invite/9f86d081884c7d65"))
        assertEquals("9f86d081884c7d65", InviteCode.parse("https://bije.example.org/invite/9f86d081884c7d65 à ce soir"))
    }

    @Test
    fun inviteAcceptsLinkFollowedByPunctuation() {
        val link = "https://bije.example.org/invite/9f86d081884c7d65"
        for (suffix in listOf(".", "!", ")", " »", "»", ",", "\n")) {
            assertEquals("suffix $suffix", "9f86d081884c7d65", InviteCode.parse("Rejoins-nous : $link$suffix Bises"))
        }
        assertEquals("9f86d081884c7d65", InviteCode.parse("($link)"))
        assertEquals("9f86d081884c7d65", InviteCode.parse("« $link »"))
        assertEquals("9f86d081884c7d65", InviteCode.parse("9f86d081884c7d65."))
    }

    @Test
    fun inviteRejectsAnythingElse() {
        assertNull(InviteCode.parse("https://bije.example.org/invite/9f86d081884c7d65a"))
        assertNull(InviteCode.parse("https://bije.example.org/invite/9f86d081884c7d6."))
        assertNull(InviteCode.parse("9f86d081884c7d65a"))
        assertNull(InviteCode.parse(""))
        assertNull(InviteCode.parse("9f86d081884c7d6"))
        assertNull(InviteCode.parse("9f86d081884c7d6z"))
        assertNull(InviteCode.parse("https://bije.example.org/"))
    }

    @Test
    fun displayNameAndPasswordRules() {
        assertNull(OnboardingValidation.displayNameError("Léa"))
        assertNotNull(OnboardingValidation.displayNameError("   "))
        assertNotNull(OnboardingValidation.displayNameError("lea@home"))
        assertNotNull(OnboardingValidation.displayNameError("é".repeat(41)))
        assertNull(OnboardingValidation.displayNameError("é".repeat(40)))
        assertNull("graphemes, not UTF-16 units", OnboardingValidation.displayNameError("👨‍👩‍👧".repeat(40)))
        assertNotNull(OnboardingValidation.passwordError("1234567"))
        assertNull(OnboardingValidation.passwordError("12345678"))
    }

    @Test
    fun frenchErrorMessages() {
        assertEquals("Ce code d'invitation n'est pas valide ou a expiré.", UserFacingError.message(ApiError.Http(400, "invalid_invite", "x")))
        assertEquals("Pas de connexion au serveur.", UserFacingError.message(ApiError.Transport("offline")))
        assertEquals("Ce nom est déjà pris. Choisis-en un autre.", UserFacingError.registrationMessage(ApiError.Http(400, "bad_request", "")))
        assertEquals("Photo trop lourde (20 Mo maximum).", UserFacingError.message(ApiError.Http(413, "media_too_large", "")))
        assertEquals("Adresse du serveur invalide.", UserFacingError.message(OnboardingError.InvalidServerUrl))
        assertEquals("Le serveur a un problème. Réessaie plus tard.", UserFacingError.message(ApiError.Http(502, "bad_gateway", "")))
        assertEquals("Tu n'as pas le droit de faire ça.", UserFacingError.message(ApiError.Http(403, "forbidden", "")))
        assertEquals(
            "Le serveur ne gère pas encore ce réglage. Réessaie après sa mise à jour.",
            UserFacingError.message(FeatureUnavailable.GroupRoles),
        )
    }
}
