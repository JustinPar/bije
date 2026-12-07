package com.riento.bije.ui.bijoux

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.provider.CalendarContract
import android.widget.Toast
import androidx.core.net.toUri
import com.riento.bije.kit.presentation.BijouRules

/**
 * The place of a Bijou opens in Google Maps or whatever handles its link. 📅 without calendar access (refused, or no
 * calendar the app may write to, #255): the phone's calendar app opens its own « new event » screen, filled in, and
 * the user saves a frozen copy there.
 */
object CalendarIntents {
    /** `ACTION_INSERT` on the calendar's events: « 💎 title », start, end (start + 2 h without one), place, notes and link. */
    fun insertIntent(event: BijouRules.CalendarEvent): Intent = Intent(Intent.ACTION_INSERT)
        .setData(CalendarContract.Events.CONTENT_URI)
        .putExtra(CalendarContract.EXTRA_EVENT_BEGIN_TIME, event.start.toEpochMilli())
        .putExtra(CalendarContract.EXTRA_EVENT_END_TIME, event.end.toEpochMilli())
        .putExtra(CalendarContract.Events.TITLE, event.title)
        .putExtra(CalendarContract.Events.DESCRIPTION, event.notes)
        .apply { event.location?.let { putExtra(CalendarContract.Events.EVENT_LOCATION, it) } }

    /** Returns false (and says so) when no app takes calendar events. */
    fun add(context: Context, event: BijouRules.CalendarEvent): Boolean = start(context, insertIntent(event)).also { opened ->
        if (!opened) Toast.makeText(context, BijouRules.NO_CALENDAR_APP, Toast.LENGTH_LONG).show()
    }

    fun mapIntent(location: String): Intent = Intent(Intent.ACTION_VIEW, BijouRules.mapsUrl(location).toUri())

    fun openMap(context: Context, location: String): Boolean = start(context, mapIntent(location))

    private fun start(context: Context, intent: Intent): Boolean = try {
        if (context !is android.app.Activity) intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        context.startActivity(intent)
        true
    } catch (_: ActivityNotFoundException) {
        false
    } catch (_: SecurityException) {
        false
    }
}
