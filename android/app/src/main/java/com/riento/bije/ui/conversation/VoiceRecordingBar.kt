package com.riento.bije.ui.conversation

import android.content.Intent
import android.net.Uri
import android.provider.Settings
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Send
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.riento.bije.kit.presentation.Voice
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.Spacing

/** The composer while a voice message is recorded (#14): « Supprimer », a red dot, the time, « ⏸ » or « ▶︎ », « Envoyer ». */
@Composable
fun VoiceRecordingBar(state: VoiceTakeState, onDiscard: () -> Unit, onPause: () -> Unit, onListen: () -> Unit, onSend: () -> Unit) {
    val palette = Bije.palette
    val recording = state.phase == VoiceTakeState.Phase.RECORDING
    Row(
        Modifier.fillMaxWidth().heightIn(min = 56.dp).padding(horizontal = Spacing.xs).testTag("voice.recording"),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        IconButton(onDiscard, Modifier.testTag("voice.discard").semantics { contentDescription = "Supprimer" }) {
            Icon(Icons.Filled.Delete, null, tint = palette.failure)
        }
        Box(Modifier.size(10.dp).background(if (recording) Color(0xFFE0245E) else palette.secondaryText, CircleShape))
        Text(Voice.duration(state.elapsedMs), Modifier.padding(start = Spacing.s).testTag("voice.elapsed"), style = MaterialTheme.typography.bodyLarge)
        Spacer(Modifier.weight(1f))
        if (recording) {
            IconButton(onPause, Modifier.testTag("voice.pause").semantics { contentDescription = "Pause" }) {
                Icon(Icons.Filled.Pause, null, tint = palette.accent)
            }
        } else {
            IconButton(onListen, Modifier.testTag("voice.listen").semantics { contentDescription = if (state.isListening) "Pause" else "Écouter" }) {
                Icon(if (state.isListening) Icons.Filled.Pause else Icons.Filled.PlayArrow, null, tint = palette.accent)
            }
        }
        IconButton(onSend, Modifier.testTag("voice.send").semantics { contentDescription = "Envoyer" }) {
            Box(Modifier.size(34.dp).background(palette.primary, RoundedCornerShape(17.dp)), contentAlignment = Alignment.Center) {
                Icon(Icons.AutoMirrored.Filled.Send, null, Modifier.size(18.dp), tint = palette.onBrand)
            }
        }
    }
}

/** « Accès au micro refusé »: how to allow it, with a button to the app's settings. */
@Composable
fun MicrophoneDeniedDialog(onDismiss: () -> Unit) {
    val context = LocalContext.current
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Accès au micro refusé") },
        text = { Text("Pour enregistrer un vocal, autorise Bije à utiliser le micro dans Paramètres > Applications > Bije > Autorisations.") },
        confirmButton = {
            TextButton({
                onDismiss()
                context.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", context.packageName, null)))
            }) { Text("Ouvrir les paramètres") }
        },
        dismissButton = { TextButton(onDismiss) { Text("Annuler") } },
    )
}
