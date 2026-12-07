package com.riento.bije.ui.components

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.riento.bije.kit.presentation.MessageSearch
import com.riento.bije.kit.store.Queries
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.Spacing

/**
 * The line of a message search's result (#31): [prefix] (« Toi : », « Léa : »), the kind's pictogram, then the
 * excerpt with the words of [query] in bold. A message with nothing to quote (a source of « Demander à l'IA »: a photo
 * without caption, a voice message not transcribed yet) shows the conversation list's preview of its kind instead
 * (« 📷 Photo », « 🎤 Message vocal (0:42) »).
 */
fun searchExcerpt(hit: MessageSearch.Hit, query: String, prefix: String? = null): AnnotatedString {
    val message = hit.message
    val excerpt = MessageSearch.excerpt(message, query)
    return buildAnnotatedString {
        prefix?.let { append(it) }
        if (excerpt.text.isEmpty()) {
            append(
                Queries.previewText(
                    message.kind, message.body, message.deletedAt != null, message.voice?.durationMs, message.file?.name,
                    animated = message.image?.animated == true, videoDurationMs = message.video?.durationMs,
                ),
            )
        } else {
            MessageSearch.pictogram(message, excerpt.text)?.let { append("$it ") }
            val start = length
            append(excerpt.text)
            for (range in excerpt.highlights) addStyle(SpanStyle(fontWeight = FontWeight.Bold), start + range.first, start + range.last + 1)
        }
    }
}

/** What stands instead of the results (« Recherche dans les messages… », « Aucun message »…), with « Réessayer » when [onRetry] is set. */
@Composable
fun SearchStatus(text: String, onRetry: (() -> Unit)?, modifier: Modifier = Modifier) {
    Column(modifier.fillMaxWidth().padding(horizontal = Spacing.l, vertical = Spacing.s).testTag("search.status")) {
        Text(text, style = MaterialTheme.typography.bodyMedium, color = Bije.palette.secondaryText)
        if (onRetry != null) TextButton(onRetry, Modifier.testTag("search.retry")) { Text(MessageSearch.RETRY) }
    }
}

/** A next page of results on its way, after the rows. */
@Composable
fun SearchMoreProgress() {
    Box(Modifier.fillMaxWidth().padding(Spacing.s), contentAlignment = Alignment.Center) {
        CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
    }
}
