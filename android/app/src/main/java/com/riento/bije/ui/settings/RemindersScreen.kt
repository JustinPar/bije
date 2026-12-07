package com.riento.bije.ui.settings

import android.widget.Toast
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import com.riento.bije.kit.model.ReminderDto
import com.riento.bije.kit.presentation.Reminders
import com.riento.bije.kit.session.LiveSession
import com.riento.bije.kit.session.UserFacingError
import com.riento.bije.kit.store.Queries
import com.riento.bije.ui.components.BackBar
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.Spacing
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** « Mes rappels » (#285): my pending reminders of the three kinds, read each time the page opens; each can be cancelled. */
@Composable
fun RemindersScreen(live: LiveSession, onBack: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var reminders by remember { mutableStateOf<List<ReminderDto>?>(null) }
    var titles by remember { mutableStateOf<Map<String, String>>(emptyMap()) }
    var failure by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(Unit) {
        try {
            val list = live.myReminders()
            titles = withContext(Dispatchers.IO) {
                live.store.db.read { db ->
                    list.map { it.conversationId }.distinct().mapNotNull { id -> Queries.conversationDetails(db, id, live.me)?.let { id to it.title } }.toMap()
                }
            }
            reminders = list
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: Exception) {
            failure = UserFacingError.message(e)
        }
    }
    val palette = Bije.palette
    Scaffold(topBar = { BackBar("Mes rappels", onBack) }) { padding ->
        val list = reminders
        Box(Modifier.padding(padding).fillMaxSize().testTag("reminders")) {
            when {
                failure != null -> Text(failure!!, Modifier.padding(Spacing.l), color = palette.secondaryText)
                list == null -> Box(Modifier.fillMaxWidth().padding(Spacing.xl), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
                list.isEmpty() -> Text(Reminders.EMPTY, Modifier.padding(Spacing.l).testTag("reminders.empty"), color = palette.secondaryText)
                else -> LazyColumn(Modifier.fillMaxSize()) {
                    items(list, key = { it.id }) { reminder ->
                        ReminderRow(reminder, titles[reminder.conversationId] ?: "Conversation") {
                            scope.launch {
                                try {
                                    live.deleteReminder(reminder.id)
                                    reminders = reminders?.filter { it.id != reminder.id }
                                } catch (e: kotlinx.coroutines.CancellationException) {
                                    throw e
                                } catch (e: Exception) {
                                    Toast.makeText(context, UserFacingError.message(e), Toast.LENGTH_LONG).show()
                                }
                            }
                        }
                        HorizontalDivider()
                    }
                }
            }
        }
    }
}

/** One reminder: its text, the conversation, when, and who it is for; the bin cancels it. */
@Composable
private fun ReminderRow(reminder: ReminderDto, conversation: String, onDelete: () -> Unit) {
    val palette = Bije.palette
    Row(
        Modifier.fillMaxWidth().padding(start = Spacing.l, top = Spacing.s, bottom = Spacing.s).testTag("reminders.row.${reminder.id}"),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.m),
    ) {
        Column(Modifier.weight(1f)) {
            Text(reminder.text, style = MaterialTheme.typography.bodyLarge, maxLines = 3, overflow = TextOverflow.Ellipsis)
            Text(
                "$conversation · ${Reminders.due(reminder.dueAt)}", style = MaterialTheme.typography.bodySmall, color = palette.secondaryText,
                maxLines = 1, overflow = TextOverflow.Ellipsis,
            )
            Text(Reminders.kindLabel(reminder.kind), style = MaterialTheme.typography.bodySmall, color = palette.secondaryText)
        }
        IconButton(onDelete, Modifier.testTag("reminders.delete.${reminder.id}").semantics { contentDescription = "Supprimer le rappel" }) {
            Icon(Icons.Filled.Delete, null, tint = palette.failure)
        }
    }
}
