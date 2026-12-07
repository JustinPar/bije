package com.riento.bije.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.riento.bije.kit.presentation.AskAi
import com.riento.bije.kit.presentation.AskAiState
import com.riento.bije.kit.presentation.MessageSearch
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.Spacing

/**
 * « Demander à l'IA » at the top of a search's results (spec docs/superpowers/specs/2026-11-06-ask-ai-search-design.md):
 * the row « ✨ Demander à l'IA » with the question in quotes; touched, the card in its place, which waits, answers or
 * fails. [source] draws a message the answer cites, as a result row of that place, without bold.
 */
@Composable
fun AskAiItem(
    state: AskAiState, onAsk: () -> Unit, shown: (MessageSearch.Hit) -> Boolean = { true }, source: @Composable (MessageSearch.Hit) -> Unit,
) {
    val question = state.question ?: return
    if (state.phase == AskAiState.Phase.ROW) AskAiRow(question, onAsk) else AskAiCard(state, question, onAsk, shown, source)
}

@Composable
private fun AskAiRow(question: String, onAsk: () -> Unit) {
    val palette = Bije.palette
    Row(
        Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = onAsk).padding(horizontal = Spacing.l, vertical = Spacing.s).testTag("search.ask"),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(Spacing.m),
    ) {
        Icon(Icons.Filled.AutoAwesome, null, tint = palette.accent)
        Column(Modifier.weight(1f)) {
            Text(AskAi.TITLE, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, color = palette.accent)
            Text(
                AskAi.quoted(question), style = MaterialTheme.typography.bodyMedium, color = palette.secondaryText,
                maxLines = 2, overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

/** The question asked, then « L'IA cherche dans tes messages… », the answer with its sources, or what went wrong. */
@Composable
private fun AskAiCard(
    state: AskAiState, question: String, onRetry: () -> Unit, shown: (MessageSearch.Hit) -> Boolean,
    source: @Composable (MessageSearch.Hit) -> Unit,
) {
    val palette = Bije.palette
    val inset = Modifier.padding(horizontal = Spacing.l, vertical = Spacing.xs)
    // The wait, the answer and the failure are read out as they come (TalkBack), without taking the focus.
    val announced = Modifier.semantics { liveRegion = LiveRegionMode.Polite }
    Column(
        Modifier.fillMaxWidth().padding(vertical = Spacing.xs).background(palette.primary.copy(alpha = 0.08f))
            .padding(vertical = Spacing.s).testTag("search.ask.card"),
    ) {
        Row(inset, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.s)) {
            Icon(Icons.Filled.AutoAwesome, null, Modifier.size(18.dp), tint = palette.accent)
            Text(
                AskAi.quoted(question), Modifier.weight(1f), style = MaterialTheme.typography.labelLarge, color = palette.secondaryText,
                maxLines = 2, overflow = TextOverflow.Ellipsis,
            )
        }
        when (state.phase) {
            AskAiState.Phase.ASKING -> Row(
                inset.then(announced).testTag("search.ask.thinking"), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(Spacing.s),
            ) {
                CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
                Text(AskAi.THINKING, style = MaterialTheme.typography.bodyMedium)
            }
            AskAiState.Phase.ANSWERED -> state.answer?.let { answer ->
                Text(answer.text, inset.then(announced).testTag("search.ask.answer"), style = MaterialTheme.typography.bodyLarge)
                // « Sources » only above a row the place can draw (the list: a conversation this device holds).
                val sources = answer.sources.filter(shown)
                if (sources.isNotEmpty()) {
                    Text(
                        AskAi.SOURCES, Modifier.padding(start = Spacing.l, end = Spacing.l, top = Spacing.s),
                        style = MaterialTheme.typography.titleSmall, color = palette.secondaryText,
                    )
                    sources.forEach { source(it) }
                }
                state.searched?.let { Text(it, inset, style = MaterialTheme.typography.labelSmall, color = palette.secondaryText) }
                Text(AskAi.NOTICE, inset, style = MaterialTheme.typography.labelSmall, color = palette.secondaryText)
            }
            AskAiState.Phase.FAILED -> {
                Text(state.failure?.text ?: AskAi.Failure.FAILED.text, inset.then(announced), style = MaterialTheme.typography.bodyMedium)
                if (state.offersRetry) {
                    TextButton(onRetry, Modifier.padding(horizontal = Spacing.s).testTag("search.ask.retry")) { Text(AskAi.RETRY) }
                }
            }
            AskAiState.Phase.ROW -> Unit
        }
    }
}
