package com.riento.bije.ui.settings

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.widget.Toast
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Event
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.riento.bije.kit.coroutines.suspendRunCatching
import com.riento.bije.kit.model.CalendarFeedDto
import com.riento.bije.kit.presentation.BijouRules
import com.riento.bije.kit.session.LiveSession
import com.riento.bije.kit.session.UserFacingError
import com.riento.bije.ui.components.BackBar
import com.riento.bije.ui.components.NavRow
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.Spacing
import kotlinx.coroutines.launch

/** The texts of the Agenda Bije (plan « Textes fixés »). */
object CalendarFeedTexts {
    const val TITLE = "Agenda Bije"
    const val HELP = "Tes Bijoux où tu participes apparaissent tout seuls dans ton agenda."
    const val GOOGLE = "Ajouter à Google Agenda"
    const val COPY = "Copier le lien"
    const val COPIED = "Lien copié"
    const val RESET = "Changer de lien"
    const val RESET_CONFIRMATION = "L'ancien lien cessera de fonctionner. Il faudra te réabonner."
    const val GOOGLE_FALLBACK = "Dans Google Agenda sur ordinateur : Autres agendas › + › À partir de l'URL, puis colle le lien."
}

/** The « Agenda Bije » row of the settings. */
@Composable
fun CalendarFeedRow(onClick: () -> Unit) = NavRow(CalendarFeedTexts.TITLE, Icons.Filled.Event, tag = "settings.calendarFeed", onClick = onClick)

/** Copies the feed's `https://` address (pasted in Google Agenda on a computer, or anywhere else). */
private fun copy(context: Context, feed: CalendarFeedDto) {
    context.getSystemService(ClipboardManager::class.java)?.setPrimaryClip(ClipData.newPlainText(CalendarFeedTexts.TITLE, feed.httpsUrl))
    Toast.makeText(context, CalendarFeedTexts.COPIED, Toast.LENGTH_SHORT).show()
}

/** The two ways to subscribe, the same on the screen and in the offer. */
@Composable
private fun SubscribeButtons(feed: CalendarFeedDto) {
    val context = LocalContext.current
    val uriHandler = LocalUriHandler.current
    Button(
        { runCatching { uriHandler.openUri(BijouRules.googleSubscribeUrl(feed.url)) } },
        Modifier.fillMaxWidth().heightIn(min = 48.dp).testTag("calendarFeed.google"), shape = com.riento.bije.ui.bijoux.BUTTON_SHAPE,
        colors = ButtonDefaults.buttonColors(containerColor = Bije.palette.primary, contentColor = Bije.palette.onBrand),
    ) { Text(CalendarFeedTexts.GOOGLE, fontWeight = FontWeight.SemiBold) }
    FilledTonalButton({ copy(context, feed) }, Modifier.fillMaxWidth().heightIn(min = 48.dp).testTag("calendarFeed.copy"), shape = com.riento.bije.ui.bijoux.BUTTON_SHAPE) {
        Text(CalendarFeedTexts.COPY, fontWeight = FontWeight.SemiBold)
    }
}

/**
 * « Agenda Bije » (settings): the address of my calendar of Bijoux, to subscribe to in Google Agenda or copy, and a
 * new address that cuts the old one.
 */
@Composable
fun CalendarFeedScreen(live: LiveSession, onBack: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val feed by live.bijoux.calendarFeed.collectAsStateWithLifecycle()
    var failed by remember { mutableStateOf<String?>(null) }
    var confirmReset by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        suspendRunCatching { live.bijoux.loadCalendarFeed() }.onFailure { failed = UserFacingError.message(it) }
    }
    Scaffold(topBar = { BackBar(CalendarFeedTexts.TITLE, onBack) }) { padding ->
        Column(
            Modifier.padding(padding).fillMaxSize().verticalScroll(rememberScrollState()).padding(Spacing.l).testTag("calendarFeed"),
            verticalArrangement = Arrangement.spacedBy(Spacing.m),
        ) {
            Text(CalendarFeedTexts.HELP, style = MaterialTheme.typography.bodyLarge)
            val current = feed
            when {
                current != null -> {
                    SubscribeButtons(current)
                    Text(CalendarFeedTexts.GOOGLE_FALLBACK, style = MaterialTheme.typography.bodySmall, color = Bije.palette.secondaryText)
                    // Full width, red on grey like « Annuler le Bijou », aligned with the buttons above.
                    Button(
                        { confirmReset = true }, Modifier.fillMaxWidth().heightIn(min = 48.dp).testTag("calendarFeed.reset"), enabled = !busy,
                        shape = com.riento.bije.ui.bijoux.BUTTON_SHAPE,
                        colors = ButtonDefaults.buttonColors(containerColor = Bije.palette.placeholder, contentColor = Bije.palette.failure),
                    ) { Text(CalendarFeedTexts.RESET, fontWeight = FontWeight.SemiBold) }
                }
                failed != null -> Text(failed!!, color = Bije.palette.secondaryText)
                else -> CircularProgressIndicator(Modifier.align(Alignment.CenterHorizontally))
            }
        }
    }
    if (confirmReset) {
        AlertDialog(
            { confirmReset = false },
            confirmButton = {
                TextButton({
                    confirmReset = false
                    busy = true
                    scope.launch {
                        suspendRunCatching { live.bijoux.resetCalendarFeed() }
                            .onFailure { Toast.makeText(context, UserFacingError.message(it), Toast.LENGTH_LONG).show() }
                        busy = false
                    }
                }) { Text(CalendarFeedTexts.RESET, color = Bije.palette.failure) }
            },
            dismissButton = { TextButton({ confirmReset = false }) { Text("Annuler") } },
            text = { Text(CalendarFeedTexts.RESET_CONFIRMATION) },
        )
    }
}
