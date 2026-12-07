package com.riento.bije.kit.presentation

import com.riento.bije.kit.model.BijouDto
import com.riento.bije.kit.model.BijouStatus
import java.security.MessageDigest

/**
 * The event 📅 put in the phone's calendar follows its Bijou (spec 2026-10-21-bijou-calendar-sync-design.md, shared
 * cases `contract/cases/calendar_sync.json`): what to do with a linked event, and the fingerprint of the fields the
 * calendar keeps. The fingerprint is local to this device: it is never compared with another client's.
 */
object CalendarSync {
    /** 📅 texts (plan « Global Constraints »). */
    const val ADD = "Ajouter à mon agenda"
    const val ADDED = "Ajouté à ton agenda"
    const val IN_CALENDAR = "Dans mon agenda"
    const val REMOVE = "Retirer de mon agenda"
    const val WHY_ACCESS = "Pour mettre l'événement à jour tout seul si le Bijou change"
    const val NO_ACCESS = "Sans accès à l'agenda, l'événement ne suivra pas les changements du Bijou."

    enum class Action(val wire: String) { NONE("none"), UPDATE("update"), DELETE("delete"), FORGET("forget") }

    /** What [decide] reads of a cached Bijou. */
    data class BijouState(val cancelled: Boolean, val myStatus: String?, val fingerprint: String)

    fun state(bijou: BijouDto, event: BijouRules.CalendarEvent) = BijouState(bijou.cancelledAt != null, bijou.myStatus, fingerprint(event))

    /**
     * [linkFingerprint]: the fingerprint written with the linked event (null: never added on this device). [bijou]:
     * null when it is gone for me (uninvited, 404). An event deleted by hand is forgotten, never recreated, whatever
     * the Bijou became; cancelled or « Non » deletes it; « Peut-être » keeps it.
     */
    fun decide(linkFingerprint: String?, bijou: BijouState?, eventExists: Boolean): Action = when {
        linkFingerprint == null -> Action.NONE
        !eventExists -> Action.FORGET
        bijou == null || bijou.cancelled || bijou.myStatus == BijouStatus.DECLINED -> Action.DELETE
        bijou.fingerprint != linkFingerprint -> Action.UPDATE
        else -> Action.NONE
    }

    /** SHA-256 of the tracked fields, each one length-prefixed so two fields never run into each other. */
    fun fingerprint(e: BijouRules.CalendarEvent): String {
        val fields = listOf(e.title, e.start.toEpochMilli().toString(), e.end.toEpochMilli().toString(), e.location ?: "\u0000", e.notes, e.url)
        val text = fields.joinToString("") { "${it.length}:$it" }
        return MessageDigest.getInstance("SHA-256").digest(text.toByteArray()).joinToString("") { "%02x".format(it) }
    }
}
