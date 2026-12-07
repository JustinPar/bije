package com.riento.bije.ui.bijoux

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Row
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.core.content.edit
import com.riento.bije.calendar.CalendarFollower
import com.riento.bije.calendar.ContractCalendar
import com.riento.bije.kit.model.BijouDto
import com.riento.bije.kit.presentation.CalendarSync
import com.riento.bije.kit.session.CalendarSyncer
import com.riento.bije.kit.session.LiveSession
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** 📅 of a Bijou page: add (asking for the calendar the first time) and « Retirer de mon agenda ». */
class BijouCalendarActions(val add: () -> Unit, val remove: () -> Unit)

/**
 * 📅 (spec 2026-10-21-bijou-calendar-sync-design.md). With calendar access the app writes the event itself, and it
 * then follows the Bijou. The first time, one sentence says why before the system asks. Refused (or no calendar the
 * app may write to): the « new event » screen of the calendar app as before, a frozen copy. When it is the access that
 * is missing, a dialog says so first and offers the app's settings too: after « Ne plus demander » the system answers
 * « refused » at once, and the settings are the only way back.
 */
@Composable
fun rememberBijouCalendar(live: LiveSession, follower: CalendarFollower, bijou: BijouDto?): BijouCalendarActions {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val current by rememberUpdatedState(bijou)
    var explaining by remember { mutableStateOf(false) }
    var refused by remember { mutableStateOf(false) }

    fun frozenCopy() {
        val b = current ?: return
        CalendarIntents.add(context, live.bijoux.calendarEvent(b))
    }

    fun write() {
        val b = current ?: return
        scope.launch {
            // Access taken back between the check and the write: as if refused.
            val outcome = withContext(Dispatchers.IO) { runCatching { follower.syncer(live).add(b) }.getOrDefault(CalendarSyncer.AddOutcome.NO_ACCESS) }
            when (outcome) {
                CalendarSyncer.AddOutcome.ADDED -> Toast.makeText(context, CalendarSync.ADDED, Toast.LENGTH_SHORT).show()
                CalendarSyncer.AddOutcome.NO_ACCESS -> refused = true
                CalendarSyncer.AddOutcome.NO_CALENDAR -> frozenCopy()
            }
        }
    }

    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
        if (follower.writer.hasAccess()) {
            // Links kept while access was off catch up too.
            follower.wake()
            write()
        } else {
            refused = true
        }
    }

    if (refused) {
        CalendarNoAccessDialog(
            onSettings = {
                refused = false
                context.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", context.packageName, null)))
            },
            onAdd = {
                refused = false
                frozenCopy()
            },
            onDismiss = { refused = false },
        )
    }

    if (explaining) {
        AlertDialog(
            onDismissRequest = { explaining = false },
            title = { Text(CalendarSync.ADD) },
            text = { Text(CalendarSync.WHY_ACCESS) },
            confirmButton = {
                TextButton({
                    explaining = false
                    markAsked(context)
                    ask.launch(ContractCalendar.PERMISSIONS)
                }) { Text("Continuer") }
            },
            dismissButton = { TextButton({ explaining = false }) { Text("Annuler") } },
            modifier = Modifier.testTag("bijou.calendarWhy"),
        )
    }

    return remember(live, follower) {
        BijouCalendarActions(
            add = {
                when {
                    follower.writer.hasAccess() -> write()
                    !wasAsked(context) -> explaining = true
                    // Asked before (refused, or taken back since): the system decides whether it asks again.
                    else -> ask.launch(ContractCalendar.PERMISSIONS)
                }
            },
            remove = {
                val id = current?.id
                if (id != null) scope.launch { withContext(Dispatchers.IO) { runCatching { follower.syncer(live).remove(id) } } }
            },
        )
    }
}

/** Calendar access refused: the app's settings (the way back after « Ne plus demander »), the frozen copy, or nothing. */
@Composable
fun CalendarNoAccessDialog(onSettings: () -> Unit, onAdd: () -> Unit, onDismiss: () -> Unit) {
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(CalendarSync.ADD) },
        text = { Text(CalendarSync.NO_ACCESS) },
        confirmButton = { TextButton(onSettings, Modifier.testTag("bijou.calendarSettings")) { Text("Ouvrir les Réglages") } },
        dismissButton = {
            Row {
                TextButton(onDismiss) { Text("Annuler") }
                TextButton(onAdd, Modifier.testTag("bijou.calendarFrozen")) { Text("Ajouter") }
            }
        },
        modifier = Modifier.testTag("bijou.calendarRefused"),
    )
}

private const val PREFS = "bije.calendar"
private const val ASKED = "asked"

private fun wasAsked(context: Context) = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getBoolean(ASKED, false)

private fun markAsked(context: Context) = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit { putBoolean(ASKED, true) }
