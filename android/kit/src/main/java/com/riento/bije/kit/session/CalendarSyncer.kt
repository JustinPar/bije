package com.riento.bije.kit.session

import com.riento.bije.kit.model.BijouDto
import com.riento.bije.kit.model.BijouStatus
import com.riento.bije.kit.presentation.BijouRules
import com.riento.bije.kit.presentation.CalendarSync
import com.riento.bije.kit.store.CalendarLink
import com.riento.bije.kit.store.Store

/** The phone's calendar as the syncer needs it (the app's is on `CalendarContract`). Calls block: run them off the main thread. */
interface CalendarWriter {
    /** Read and write access now: it can be taken back in the system settings at any time. */
    fun hasAccess(): Boolean

    /** false once deleted (by hand, or with its calendar). */
    fun exists(eventId: Long): Boolean

    /** An event whose notes carry [url], the Bijou's link: a frozen copy from before, or another device's event. */
    fun find(url: String): Long?

    /** In the default calendar; null when the phone has no calendar it may write to. */
    fun create(event: BijouRules.CalendarEvent): Long?

    /** false when the event was gone. */
    fun update(eventId: Long, event: BijouRules.CalendarEvent): Boolean

    fun delete(eventId: Long)
}

/**
 * Keeps the events 📅 put in the calendar in step with their Bijoux (spec 2026-10-21-bijou-calendar-sync-design.md):
 * [add] and [remove] are 📅, [reconcile] runs whenever the cached Bijoux change and at start. The links live in the
 * store, on this device only. Without access nothing is written and the links stay. One call at a time.
 */
class CalendarSyncer(
    private val store: Store,
    private val writer: CalendarWriter,
    /** What 📅 writes for a Bijou (`BijouSession.calendarEvent`). */
    private val eventOf: (BijouDto) -> BijouRules.CalendarEvent,
) {
    enum class AddOutcome { ADDED, NO_ACCESS, NO_CALENDAR }

    /** 📅: attaches to an event already carrying the Bijou's link (rewritten with today's values), else creates one. */
    @Synchronized
    fun add(bijou: BijouDto): AddOutcome {
        if (!writer.hasAccess()) return AddOutcome.NO_ACCESS
        val generation = store.generation
        val event = eventOf(bijou)
        val linked = store.calendarLink(bijou.id)?.eventId?.takeIf(writer::exists)
        val found = linked ?: writer.find(event.url)
        val id = if (found != null && writer.update(found, event)) found else writer.create(event) ?: return AddOutcome.NO_CALENDAR
        store.saveCalendarLink(CalendarLink(bijou.id, id, CalendarSync.fingerprint(event)), generation)
        return AddOutcome.ADDED
    }

    /**
     * The page opens: an event with the Bijou's link already there (another device sharing this calendar) is taken
     * over, so 📅 shows « Dans mon agenda ». Never one the reconciler would delete at once; nothing is ever created.
     */
    @Synchronized
    fun attachIfPresent(bijou: BijouDto) {
        if (bijou.cancelledAt != null || bijou.myStatus == BijouStatus.DECLINED) return
        if (!writer.hasAccess() || store.calendarLink(bijou.id) != null) return
        val generation = store.generation
        val event = eventOf(bijou)
        val found = writer.find(event.url) ?: return
        if (writer.update(found, event)) store.saveCalendarLink(CalendarLink(bijou.id, found, CalendarSync.fingerprint(event)), generation)
    }

    /** « Retirer de mon agenda ». */
    @Synchronized
    fun remove(bijouId: String) {
        val link = store.calendarLink(bijouId) ?: return
        if (writer.hasAccess()) writer.delete(link.eventId)
        store.deleteCalendarLink(bijouId)
    }

    /**
     * Applies [CalendarSync.decide] to every link. [gone]: Bijoux the server hides from me now (404). A linked Bijou
     * neither cached nor gone is left alone (a first page replacing the list can drop it from the cache) and returned,
     * for the caller to refetch it. A link whose event fails to write stays for the next pass.
     */
    @Synchronized
    fun reconcile(gone: Set<String>): List<String> {
        if (!writer.hasAccess()) return emptyList()
        val unknown = mutableListOf<String>()
        for (link in store.calendarLinks()) {
            val bijou = store.bijou(link.bijouId)
            if (bijou == null && link.bijouId !in gone) {
                unknown += link.bijouId
                continue
            }
            runCatching { apply(link, bijou) }
        }
        return unknown
    }

    private fun apply(link: CalendarLink, bijou: BijouDto?) {
        val event = bijou?.let(eventOf)
        val state = event?.let { CalendarSync.state(bijou, it) }
        when (CalendarSync.decide(link.fingerprint, state, writer.exists(link.eventId))) {
            CalendarSync.Action.NONE -> Unit
            CalendarSync.Action.FORGET -> store.deleteCalendarLink(link.bijouId)
            CalendarSync.Action.DELETE -> {
                writer.delete(link.eventId)
                store.deleteCalendarLink(link.bijouId)
            }
            CalendarSync.Action.UPDATE -> {
                val generation = store.generation
                if (writer.update(link.eventId, event!!)) store.saveCalendarLink(link.copy(fingerprint = state!!.fingerprint), generation)
                else store.deleteCalendarLink(link.bijouId)
            }
        }
    }
}
