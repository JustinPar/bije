package com.riento.bije.calendar

import android.Manifest
import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.content.pm.PackageManager
import android.provider.CalendarContract.Calendars
import android.provider.CalendarContract.Events
import androidx.core.content.ContextCompat
import com.riento.bije.kit.presentation.BijouRules
import com.riento.bije.kit.session.CalendarWriter
import java.time.ZoneId

/**
 * The phone's calendar through `CalendarContract` (#255), with READ_CALENDAR and WRITE_CALENDAR. New events go to the
 * Google account's primary visible calendar, else the first visible one this app may write to. An event deleted in
 * the calendar app stays as a `DELETED` row until its account syncs: it counts as gone.
 */
class ContractCalendar(context: Context) : CalendarWriter {
    private val context = context.applicationContext
    private val resolver = this.context.contentResolver

    /** A calendar 📅 may write to. */
    data class Candidate(val id: Long, val accountType: String?, val primary: Boolean)

    override fun hasAccess(): Boolean = PERMISSIONS.all { ContextCompat.checkSelfPermission(context, it) == PackageManager.PERMISSION_GRANTED }

    override fun exists(eventId: Long): Boolean =
        resolver.query(ContentUris.withAppendedId(Events.CONTENT_URI, eventId), arrayOf(Events.DELETED), null, null, null)
            ?.use { it.moveToFirst() && it.getInt(0) == 0 } ?: false

    override fun find(url: String): Long? = resolver.query(
        Events.CONTENT_URI, arrayOf(Events._ID, Events.DESCRIPTION),
        "${Events.DESCRIPTION} LIKE ? AND ${Events.DELETED} = 0 AND ${Events.CALENDAR_ACCESS_LEVEL} >= ${Calendars.CAL_ACCESS_CONTRIBUTOR}",
        arrayOf("%$url%"), "${Events._ID} ASC",
    )?.use { c ->
        // LIKE reads `_` and `%` as wildcards: the link must really be there.
        while (c.moveToNext()) if (c.getString(1)?.contains(url) == true) return@use c.getLong(0)
        null
    }

    override fun create(event: BijouRules.CalendarEvent): Long? {
        val calendar = choose(candidates()) ?: return null
        val values = values(event, ZoneId.systemDefault().id).apply { put(Events.CALENDAR_ID, calendar) }
        return resolver.insert(Events.CONTENT_URI, values)?.let(ContentUris::parseId)?.takeIf { it >= 0 }
    }

    override fun update(eventId: Long, event: BijouRules.CalendarEvent): Boolean =
        exists(eventId) && resolver.update(ContentUris.withAppendedId(Events.CONTENT_URI, eventId), values(event, ZoneId.systemDefault().id), null, null) > 0

    override fun delete(eventId: Long) {
        resolver.delete(ContentUris.withAppendedId(Events.CONTENT_URI, eventId), null, null)
    }

    private fun candidates(): List<Candidate> = resolver.query(
        Calendars.CONTENT_URI, arrayOf(Calendars._ID, Calendars.ACCOUNT_TYPE, Calendars.IS_PRIMARY),
        "${Calendars.VISIBLE} = 1 AND ${Calendars.CALENDAR_ACCESS_LEVEL} >= ${Calendars.CAL_ACCESS_CONTRIBUTOR}", null, "${Calendars._ID} ASC",
    )?.use { c -> buildList { while (c.moveToNext()) add(Candidate(c.getLong(0), c.getString(1), !c.isNull(2) && c.getInt(2) == 1)) } }.orEmpty()

    companion object {
        val PERMISSIONS = arrayOf(Manifest.permission.READ_CALENDAR, Manifest.permission.WRITE_CALENDAR)

        private const val GOOGLE = "com.google"

        /** The Google account's primary calendar, else the first one. */
        fun choose(calendars: List<Candidate>): Long? =
            (calendars.firstOrNull { it.accountType == GOOGLE && it.primary } ?: calendars.firstOrNull())?.id

        /** The fields 📅 writes, the same as the « new event » screen got before; a place removed is cleared. */
        fun values(event: BijouRules.CalendarEvent, timeZone: String) = ContentValues().apply {
            put(Events.TITLE, event.title)
            put(Events.DTSTART, event.start.toEpochMilli())
            put(Events.DTEND, event.end.toEpochMilli())
            put(Events.EVENT_TIMEZONE, timeZone)
            put(Events.DESCRIPTION, event.notes)
            if (event.location != null) put(Events.EVENT_LOCATION, event.location) else putNull(Events.EVENT_LOCATION)
        }
    }
}
