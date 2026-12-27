package com.riento.bije.kit.presentation

import com.riento.bije.kit.model.InviteDto
import com.riento.bije.kit.net.ApiError
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter

/**
 * « Inviter quelqu'un » (Réglages, spec 2026-12-27-one-click-server-design.md): the texts, the same on every client,
 * and the rules of the screen.
 */
object Invites {
    const val TITLE = "Inviter quelqu'un"
    const val HELP = "Le lien est valable 7 jours. Toute personne qui l'a peut créer un compte sur ce serveur."
    const val CREATE = "Créer le lien"
    const val CURRENT = "Invitations en cours"
    const val EMPTY = "Aucune invitation en cours."
    const val COPY = "Copier"
    const val REVOKE = "Retirer"
    const val COPIED = "Lien copié"
    const val TOO_MANY = "Tu as déjà 20 invitations en cours. Retires-en une."
    const val UNSUPPORTED = "Ton serveur ne propose pas encore les invitations."

    /** « Une personne » (1 sign-up) or « Plusieurs personnes » (10); the server's 7 days either way. */
    enum class Choice(val label: String, val uses: Int) {
        ONE("Une personne", 1),
        SEVERAL("Plusieurs personnes", 10),
    }

    /** What the system's share sheet sends. */
    fun shareText(link: String) = "Rejoins-moi sur Bije : $link"

    /** « 10 inscriptions restantes · jusqu'au 3 janvier » (with the year when it is not this one's), at the device's time. */
    fun row(invite: InviteDto, now: Instant = Instant.now(), zone: ZoneId = ZoneId.systemDefault()): String {
        val n = invite.usesLeft
        val left = if (n > 1) "$n inscriptions restantes" else "$n inscription restante"
        val day = invite.expiresAt.atZone(zone)
        val pattern = if (day.year == now.atZone(zone).year) "d MMMM" else "d MMMM yyyy"
        return "$left · jusqu'au ${DateTimeFormatter.ofPattern(pattern, DateLabels.locale).format(day)}"
    }

    /** A server older than the invitations: the route does not exist. */
    fun isUnsupported(error: Throwable): Boolean = (error as? ApiError.Http)?.status in setOf(404, 405)

    /**
     * Why a call failed. The app only asks for 1 or 10 sign-ups, so a 400 on `POST /invites` means 20 invitations
     * already; anything else gets the usual message ([fallback]).
     */
    fun failure(error: Throwable, fallback: (Throwable) -> String = { com.riento.bije.kit.session.UserFacingError.message(it) }): String = when {
        isUnsupported(error) -> UNSUPPORTED
        (error as? ApiError.Http)?.status == 400 -> TOO_MANY
        else -> fallback(error)
    }
}
