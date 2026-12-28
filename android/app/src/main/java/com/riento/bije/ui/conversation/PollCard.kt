package com.riento.bije.ui.conversation

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.BarChart
import androidx.compose.material.icons.filled.EmojiEvents
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CheckboxDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.RadioButton
import androidx.compose.material3.RadioButtonDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.ripple
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.toggleableState
import androidx.compose.ui.state.ToggleableState
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.riento.bije.kit.model.PollDto
import com.riento.bije.kit.model.PollOptionDto
import com.riento.bije.kit.presentation.PollRules
import com.riento.bije.kit.presentation.PollVoting
import com.riento.bije.kit.store.UserRecord
import com.riento.bije.ui.components.Avatar
import com.riento.bije.ui.theme.Sizes
import com.riento.bije.ui.theme.Spacing
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** What a poll card can do, given by the conversation; [vote] null in previews (an inert card). */
class PollActions(
    val me: String = "",
    /** Replaces my answers; false when it failed (the error is shown). */
    val vote: (suspend (List<String>) -> Boolean)? = null,
    /** Opens « Ajouter une réponse ». */
    val addOption: () -> Unit = {},
    /** Opens « Votes »: who chose what. */
    val showVotes: () -> Unit = {},
    /** A voter, members who left included. */
    val user: (String) -> UserRecord? = { null },
    /** Their name in this conversation (« Compte supprimé » when unknown). */
    val name: (String) -> String = { "Compte supprimé" },
)

/** A poll's colours in its bubble. */
@Immutable
data class PollColors(
    val text: Color,
    val meta: Color,
    /** My answers and the buttons: white on my bubble, whose blue is the accent itself in light mode. */
    val tint: Color,
    /** The check mark over [tint]: the bubble's own colour. */
    val onTint: Color,
)

private const val MAX_FACES = 3
private val rowShape = RoundedCornerShape(8.dp)

/**
 * A poll in its bubble (docs/superpowers/specs/2026-10-17-polls-design.md): one row per answer with its bar, the voters'
 * faces and the count, my answers checked. Touching a row votes at once (online); a long press opens the message's menu.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun PollCard(poll: PollDto, colors: PollColors, family: FontFamily?, actions: PollActions, onLongPress: (() -> Unit)?) {
    val scope = rememberCoroutineScope()
    val haptics = LocalHapticFeedback.current
    var voting by remember { mutableStateOf(PollVoting()) }
    // The whole poll, not my answers alone: another change must not leave my last touch on screen.
    LaunchedEffect(poll) { voting = voting.stored(poll.myVotes) }
    val shown = voting.shown(poll, actions.me)
    val closed = PollRules.isClosed(poll)
    val canVote = !closed && actions.vote != null
    val results = PollRules.results(shown.options.map { it.votes }, shown.closedAt != null)

    fun vote(optionId: String) {
        val send = actions.vote ?: return
        haptics.performHapticFeedback(HapticFeedbackType.ContextClick)
        val step = voting.touched(optionId, poll)
        voting = step.voting
        // Null: a request is on its way, its loop sends this touch after it.
        val first = step.send ?: return
        scope.launch {
            // The card may scroll away before the answer: the vote still goes.
            withContext(NonCancellable) {
                var next: List<String>? = first
                while (next != null) {
                    // Read after the answer: I may have touched more meanwhile.
                    val ok = send(next)
                    val done = voting.finished(ok)
                    voting = done.voting
                    next = done.send
                }
            }
        }
    }

    Column(Modifier.widthIn(min = 220.dp, max = maxCardWidth).testTag("poll.card")) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.xs)) {
            Icon(Icons.Filled.BarChart, null, Modifier.size(16.dp), tint = colors.meta)
            val header = "Sondage" + (if (poll.anonymous) " · anonyme" else "") + (if (poll.multiple) " · plusieurs choix" else "")
            Text(header, style = MaterialTheme.typography.labelMedium, color = colors.meta, fontFamily = family)
        }
        Text(
            shown.question, Modifier.padding(top = Spacing.xxs, bottom = Spacing.xs),
            style = MaterialTheme.typography.titleMedium, color = colors.text, fontFamily = family,
        )
        shown.options.forEachIndexed { index, option ->
            AnswerRow(
                option, shown.multiple, chosen = option.id in shown.myVotes.orEmpty(), winner = index in results.winners,
                width = results.widths[index].toFloat(), canVote, colors, family, actions, onLongPress, Modifier.testTag("poll.option.$index"),
            ) { vote(option.id) }
        }
        if (shown.allowAdd && !closed && shown.options.size < PollRules.MAX_TOTAL_OPTIONS) {
            Row(
                Modifier.fillMaxWidth().clip(rowShape).pollClickable(canVote, Role.Button, colors.text, onLongPress, onClick = actions.addOption)
                    .heightIn(min = Sizes.minTapTarget).testTag("poll.add"),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.m),
            ) {
                Icon(Icons.Filled.Add, null, Modifier.size(24.dp), tint = colors.tint)
                Text("Ajouter une réponse", style = MaterialTheme.typography.labelLarge, color = colors.tint, fontFamily = family)
            }
        }
        FlowRow(itemVerticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.xs)) {
            val meta = MaterialTheme.typography.labelMedium.copy(color = colors.meta, fontFamily = family)
            if (shown.voterCount > 0 && !shown.anonymous) {
                Row(
                    Modifier.clip(rowShape)
                        .pollClickable(actions.vote != null, Role.Button, colors.text, onLongPress, "Voir qui a voté quoi", actions.showVotes)
                        .heightIn(min = Sizes.minTapTarget).testTag("poll.votes"),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(PollRules.votersLabel(shown.voterCount), style = meta, color = colors.tint, fontWeight = FontWeight.Bold)
                    Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, Modifier.size(18.dp), tint = colors.tint)
                }
            } else {
                Text(PollRules.votersLabel(shown.voterCount), Modifier.padding(vertical = Spacing.s), style = meta)
            }
            when {
                closed -> Text("· Terminé", style = meta)
                shown.closesAt != null -> Text("· " + PollRules.closesLabel(shown.closesAt!!), style = meta)
            }
        }
    }
}

@Composable
private fun AnswerRow(
    option: PollOptionDto, multiple: Boolean, chosen: Boolean, winner: Boolean, width: Float, canVote: Boolean, colors: PollColors,
    family: FontFamily?, actions: PollActions, onLongPress: (() -> Unit)?, modifier: Modifier, onVote: () -> Unit,
) {
    val share by animateFloatAsState(width, label = "poll.share")
    val bar by animateColorAsState(if (chosen) colors.tint else colors.text.copy(alpha = 0.45f), label = "poll.bar")
    // « Pizza, 2 votes, Léa, toi, gagnant »; checked or not is said by the row's own state.
    val spoken = remember(option, winner, actions.me) {
        buildList {
            add(option.text)
            add(PollRules.votesLabel(option.votes))
            option.voters?.forEach { add(if (it == actions.me) "toi" else actions.name(it)) }
            if (winner) add("gagnant")
        }.joinToString(", ")
    }
    Row(
        Modifier.fillMaxWidth().clip(rowShape)
            .pollClickable(canVote, if (multiple) Role.Checkbox else Role.RadioButton, colors.text, onLongPress, onClick = onVote)
            .then(modifier)
            .semantics(mergeDescendants = true) {
                contentDescription = spoken
                if (multiple) toggleableState = ToggleableState(chosen) else selected = chosen
            }
            .heightIn(min = Sizes.minTapTarget).padding(vertical = Spacing.xs + Spacing.xxs),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.m),
    ) {
        // The colours of an enabled box even when it takes no touch: a closed poll stays readable.
        if (multiple) {
            Checkbox(
                chosen, null, Modifier.clearAndSetSemantics {},
                colors = CheckboxDefaults.colors(checkedColor = colors.tint, uncheckedColor = colors.meta, checkmarkColor = colors.onTint),
            )
        } else {
            RadioButton(
                chosen, null, Modifier.clearAndSetSemantics {},
                colors = RadioButtonDefaults.colors(selectedColor = colors.tint, unselectedColor = colors.meta),
            )
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(Spacing.xs)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.s)) {
                val weight = if (winner) FontWeight.Bold else FontWeight.Normal
                Text(option.text, Modifier.weight(1f), color = colors.text, fontFamily = family, fontWeight = weight)
                if (winner) Icon(Icons.Filled.EmojiEvents, null, Modifier.size(18.dp), tint = colors.tint)
                option.voters?.takeIf { it.isNotEmpty() }?.let { Faces(it, actions) }
                Text("${option.votes}", color = colors.text, fontFamily = family, fontWeight = weight)
            }
            LinearProgressIndicator(
                { share }, Modifier.fillMaxWidth().height(6.dp).clearAndSetSemantics {},
                color = bar, trackColor = colors.text.copy(alpha = 0.14f), gapSize = 0.dp, drawStopIndicator = {},
            )
        }
    }
}

/** The first voters, overlapping; all of them in « Votes ». */
@Composable
private fun Faces(voters: List<String>, actions: PollActions) {
    val people = remember(voters) { voters.take(MAX_FACES).map(actions.user) }
    Row(horizontalArrangement = Arrangement.spacedBy((-6).dp)) {
        // Opaque under the face: initials sit on a translucent tint, unreadable on a coloured bubble.
        people.forEach { Avatar(it, 20.dp, Modifier.background(MaterialTheme.colorScheme.surface, CircleShape).padding(1.dp)) }
    }
}

/** A touch with the bubble's text colour as ripple, the long press left to the message's menu. */
@Composable
private fun Modifier.pollClickable(
    enabled: Boolean, role: Role, color: Color, onLongPress: (() -> Unit)?, label: String? = null, onClick: () -> Unit,
): Modifier = combinedClickable(
    interactionSource = null, indication = ripple(color = color), enabled = enabled, role = role, onClickLabel = label,
    onLongClick = onLongPress, onClick = onClick,
)
