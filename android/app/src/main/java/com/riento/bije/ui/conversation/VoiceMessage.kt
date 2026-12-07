package com.riento.bije.ui.conversation

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.riento.bije.kit.presentation.Voice
import com.riento.bije.kit.presentation.VoiceTranscript
import com.riento.bije.kit.store.MessageRecord
import com.riento.bije.ui.theme.Spacing

/**
 * A voice message inside its bubble (#14): ▶︎, a bar to tap, the length (the position while playing),
 * then the transcript, or the summary past a minute with « Voir la transcription ». Expired audio:
 * « Audio expiré » instead of the player, and the whole transcript.
 */
@Composable
fun VoiceMessage(
    message: MessageRecord, playback: VoicePlayback, textColor: Color, metaColor: Color,
    onToggle: (String) -> Unit, onSeek: (String, Double) -> Unit,
) {
    val mediaId = message.mediaId
    val voice = message.voice
    val expired = voice?.audioExpired == true || (mediaId != null && mediaId in playback.expired)
    val current = mediaId != null && playback.currentId == mediaId
    val playing = current && playback.isPlaying
    val durationMs = voice?.durationMs ?: 0L
    var showsFull by rememberSaveable(message.id) { mutableStateOf(false) }
    val small = MaterialTheme.typography.bodyMedium
    Column(Modifier.widthIn(min = 200.dp).testTag("bubble.voice"), verticalArrangement = Arrangement.spacedBy(Spacing.xs)) {
        if (expired) {
            Text("Audio expiré", Modifier.testTag("bubble.voice.expired"), color = metaColor, style = small)
        } else {
            Row(verticalAlignment = Alignment.CenterVertically) {
                IconButton(
                    { mediaId?.let(onToggle) },
                    Modifier.size(40.dp).testTag("bubble.voice.play").semantics { contentDescription = if (playing) "Pause" else "Écouter le vocal" },
                    enabled = mediaId != null && !playback.blocked,
                ) {
                    Icon(if (playing) Icons.Filled.Pause else Icons.Filled.PlayArrow, null, tint = textColor)
                }
                val progress = if (current && durationMs > 0) (playback.positionMs.toFloat() / durationMs).coerceIn(0f, 1f) else 0f
                Box(
                    Modifier.weight(1f).height(28.dp).pointerInput(mediaId) {
                        detectTapGestures { offset -> mediaId?.let { onSeek(it, (offset.x / size.width).toDouble()) } }
                    },
                    contentAlignment = Alignment.CenterStart,
                ) {
                    Box(Modifier.fillMaxWidth().height(4.dp).background(textColor.copy(alpha = 0.3f), CircleShape))
                    Box(Modifier.fillMaxWidth(progress).height(4.dp).background(textColor, CircleShape))
                }
                Text(
                    Voice.duration(if (current) playback.positionMs else durationMs),
                    Modifier.padding(start = Spacing.s), color = metaColor, style = MaterialTheme.typography.labelSmall,
                )
            }
        }
        when (val t = Voice.transcript(voice, expired)) {
            is VoiceTranscript.Summary -> {
                Text(t.line, Modifier.testTag("bubble.voice.transcript"), color = textColor, style = small)
                if (showsFull) Text(t.full, Modifier.testTag("bubble.voice.full"), color = textColor, style = small)
                Text(
                    if (showsFull) "Masquer la transcription" else "Voir la transcription",
                    Modifier.clickable { showsFull = !showsFull }.testTag("bubble.voice.more"),
                    color = metaColor, fontWeight = FontWeight.SemiBold, style = MaterialTheme.typography.labelMedium,
                )
            }
            is VoiceTranscript.Text -> Text(t.line, Modifier.testTag("bubble.voice.transcript"), color = textColor, style = small)
            else -> Text(t.line, Modifier.testTag("bubble.voice.transcript"), color = metaColor, fontStyle = FontStyle.Italic, style = small)
        }
    }
}
