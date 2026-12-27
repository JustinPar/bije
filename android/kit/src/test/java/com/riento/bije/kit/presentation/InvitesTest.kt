package com.riento.bije.kit.presentation

import com.riento.bije.kit.Fixture
import com.riento.bije.kit.model.InvitesResponse
import com.riento.bije.kit.net.ApiError
import com.riento.bije.kit.session.AppConfig
import java.time.Instant
import java.time.ZoneId
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** « Inviter quelqu'un » (spec 2026-12-27-one-click-server-design.md): texts the same on every client. */
class InvitesTest {
    private val paris = ZoneId.of("Europe/Paris")
    private val now = Instant.parse("2026-12-27T10:00:00Z")
    private val invites by lazy { Fixture.decode<InvitesResponse>("invite_list").invites }

    @Test
    fun choicesAskOneOrTenSignUps() {
        assertEquals(listOf("Une personne", "Plusieurs personnes"), Invites.Choice.entries.map { it.label })
        assertEquals(listOf(1, 10), Invites.Choice.entries.map { it.uses })
    }

    @Test
    fun shareTextCarriesTheLink() {
        assertEquals("Rejoins-moi sur Bije : https://b.example/invite/abc", Invites.shareText("https://b.example/invite/abc"))
    }

    @Test
    fun rowSaysWhatIsLeftAndUntilWhen() {
        assertEquals("10 inscriptions restantes · jusqu'au 3 janvier 2027", Invites.row(invites[0], now, paris))
        assertEquals("1 inscription restante · jusqu'au 2 janvier 2027", Invites.row(invites[1], now, paris))
        val sameYear = invites[1].copy(expiresAt = Instant.parse("2026-12-30T23:30:00Z"))
        assertEquals("1 inscription restante · jusqu'au 31 décembre", Invites.row(sameYear, now, paris))
    }

    @Test
    fun failures() {
        assertEquals(
            "Tu as déjà 20 invitations en cours. Retires-en une.",
            Invites.failure(ApiError.Http(400, "bad_request", "too many active invitations (at most 20)")),
        )
        assertEquals("Ton serveur ne propose pas encore les invitations.", Invites.failure(ApiError.Http(404, "not_found", "no route")))
        assertTrue(Invites.isUnsupported(ApiError.Http(404, "not_found", "")))
        assertTrue(Invites.isUnsupported(ApiError.Http(405, "method_not_allowed", "")))
        assertFalse(Invites.isUnsupported(ApiError.Http(500, "internal", "")))
        assertFalse(Invites.isUnsupported(ApiError.Transport("offline")))
    }

    @Test
    fun texts() {
        assertEquals("Inviter quelqu'un", Invites.TITLE)
        assertEquals("Le lien est valable 7 jours. Toute personne qui l'a peut créer un compte sur ce serveur.", Invites.HELP)
        assertEquals("Créer le lien", Invites.CREATE)
        assertEquals("Invitations en cours", Invites.CURRENT)
        assertEquals("Aucune invitation en cours.", Invites.EMPTY)
        assertEquals("Copier", Invites.COPY)
        assertEquals("Retirer", Invites.REVOKE)
    }

    @Test
    fun hostingLink() {
        assertEquals("Pas encore de serveur ? Héberger le tien", AppConfig.HOSTING_PROMPT)
        assertEquals("https://justinpar.github.io/bije/heberger.html", AppConfig.HOSTING_URL)
    }
}
