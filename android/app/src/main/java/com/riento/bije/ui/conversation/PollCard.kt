package com.riento.bije.ui.conversation

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.Checkbox
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.riento.bije.kit.coroutines.suspendRunCatching
import com.riento.bije.kit.model.PollDto
import com.riento.bije.kit.presentation.PollRules
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.Spacing
import java.time.Instant
import kotlinx.coroutines.launch

/**
 * A poll in its bubble (docs/superpowers/specs/2026-10-17-polls-design.md): one row per answer with its bar
 * and count, my answers checked; touching an answer votes at once (online).
 */
@Composable
fun PollCard(poll: PollDto, textColor: Color, metaColor: Color, family: FontFamily?, actions: BubbleActions) {
    val closed = PollRules.isClosed(poll)
    val results = PollRules.results(poll.options.map { it.votes }, poll.closedAt != null)
    val scope = rememberCoroutineScope()
    // My answers as last touched, shown at once and kept until the stored poll catches up.
    var pendingVotes by remember { mutableStateOf<List<String>?>(null) }
    LaunchedEffect(poll.myVotes) { pendingVotes = null }
    // A vote on its way: the rows wait for it, since the server replaces all my answers and a second touch must
    // start from the first one's.
    var voting by remember { mutableStateOf(false) }
    val mine = pendingVotes ?: poll.myVotes.orEmpty()
    var adding by remember { mutableStateOf(false) }
    var newOption by remember { mutableStateOf("") }
    var shownVoters by remember { mutableStateOf<String?>(null) }
    val accent = Bije.palette.accent
    Column(Modifier.widthIn(min = 220.dp, max = 320.dp).testTag("poll.card"), verticalArrangement = Arrangement.spacedBy(Spacing.xs)) {
        val header = "📊 Sondage" + (if (poll.anonymous) " · anonyme" else "") + (if (poll.multiple) " · plusieurs choix" else "")
        Text(header, color = metaColor, fontSize = 12.sp, fontFamily = family)
        Text(poll.question, color = textColor, fontWeight = FontWeight.Bold, fontFamily = family)
        poll.options.forEachIndexed { index, option ->
            val chosen = option.id in mine
            val winner = index in results.winners
            Box(
                Modifier.fillMaxWidth().clip(RoundedCornerShape(6.dp)).border(1.dp, textColor.copy(alpha = 0.25f), RoundedCornerShape(6.dp))
                    .clickable(enabled = !closed && !voting) {
                        val votes = PollRules.toggled(mine, option.id, poll.multiple)
                        pendingVotes = votes
                        voting = true
                        scope.launch {
                            // A failure shows the stored answers again.
                            if (!actions.onVotePoll(votes)) pendingVotes = null
                            voting = false
                        }
                    }
                    .semantics { contentDescription = "${option.text}, ${option.votes} vote${if (option.votes > 1) "s" else ""}" },
            ) {
                Box(
                    Modifier.fillMaxWidth(results.widths[index].toFloat()).height(40.dp)
                        .background(if (chosen) accent.copy(alpha = 0.3f) else textColor.copy(alpha = 0.12f)),
                )
                Row(
                    Modifier.fillMaxWidth().height(40.dp).padding(horizontal = Spacing.s),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.s),
                ) {
                    if (poll.multiple) Checkbox(chosen, null, enabled = !closed) else RadioButton(chosen, null, enabled = !closed)
                    Text(
                        (if (winner) "🏆 " else "") + option.text, Modifier.weight(1f), color = textColor, fontFamily = family,
                        fontWeight = if (winner) FontWeight.Bold else FontWeight.Normal, maxLines = 2,
                    )
                    Text("${option.votes}", color = textColor, fontFamily = family)
                }
            }
            val voters = option.voters
            if (!voters.isNullOrEmpty()) {
                val all = shownVoters == option.id
                val shown = if (all) voters else voters.take(5)
                val rest = voters.size - shown.size
                Text(
                    shown.joinToString(", ") { actions.voterName(it) } + if (rest > 0) " +$rest" else "",
                    Modifier.padding(start = Spacing.l).clickable { shownVoters = if (all) null else option.id },
                    color = metaColor, fontSize = 12.sp, fontFamily = family,
                )
            }
        }
        if (poll.allowAdd && !closed) {
            if (adding) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.s)) {
                    OutlinedTextField(newOption, { newOption = it.take(PollRules.MAX_OPTION_CHARS) }, Modifier.weight(1f), singleLine = true,
                        placeholder = { Text("Nouvelle réponse") })
                    TextButton({
                        actions.onAddPollOption(newOption.trim())
                        newOption = ""
                        adding = false
                    }, enabled = PollRules.canAdd(newOption, poll)) { Text("Ajouter") }
                }
            } else {
                Text("+ Ajouter une réponse", Modifier.clickable { adding = true }, color = textColor, fontSize = 13.sp, fontFamily = family)
            }
        }
        val footer = PollRules.votersLabel(poll.voterCount) + when {
            closed -> " · Terminé"
            poll.closesAt != null -> " · " + PollRules.closesLabel(poll.closesAt!!)
            else -> ""
        }
        Text(footer, color = metaColor, fontSize = 12.sp, fontFamily = family)
    }
}

/** What « Envoyer » of the poll composer sends. */
data class NewPoll(
    val question: String, val options: List<String>, val multiple: Boolean, val anonymous: Boolean, val allowAdd: Boolean, val closesAt: Instant?,
)

/** « Sondage » of the « + » menu: question, 2 to 10 answers, the creator's choices and an optional closing date. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PollComposerSheet(onSend: suspend (NewPoll) -> Unit, onDismiss: () -> Unit, initialQuestion: String = "") {
    val scope = rememberCoroutineScope()
    // « /sondage On mange où ? » (#267) opens the sheet with its question written.
    var question by remember { mutableStateOf(initialQuestion) }
    val options = remember { mutableStateListOf("", "") }
    var multiple by remember { mutableStateOf(false) }
    var anonymous by remember { mutableStateOf(false) }
    var allowAdd by remember { mutableStateOf(false) }
    val presets = remember { PollRules.closePresets() }
    var closing by remember { mutableStateOf(0) }
    var sending by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val kept = PollRules.validate(question, options)
    ModalBottomSheet(onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
        Column(
            Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = Spacing.l, vertical = Spacing.s),
            verticalArrangement = Arrangement.spacedBy(Spacing.s),
        ) {
            Text("Sondage", fontWeight = FontWeight.Bold, fontSize = 18.sp)
            OutlinedTextField(question, { question = it.take(PollRules.MAX_QUESTION_CHARS) }, Modifier.fillMaxWidth().testTag("poll.question"),
                label = { Text("Question") })
            options.forEachIndexed { index, text ->
                Row(verticalAlignment = Alignment.CenterVertically) {
                    OutlinedTextField(text, { options[index] = it.take(PollRules.MAX_OPTION_CHARS) }, Modifier.weight(1f), singleLine = true,
                        label = { Text("Réponse ${index + 1}") })
                    if (options.size > 2) TextButton({ options.removeAt(index) }) { Text("✕") }
                }
            }
            if (options.size < PollRules.MAX_OPTIONS) TextButton({ options.add("") }) { Text("+ Ajouter une réponse") }
            SwitchRow("Plusieurs réponses possibles", multiple) { multiple = it }
            SwitchRow("Vote anonyme", anonymous) { anonymous = it }
            if (anonymous) Text("Personne ne verra qui a voté quoi, seulement les totaux.", fontSize = 13.sp, color = Bije.palette.secondaryText)
            SwitchRow("Les membres peuvent ajouter des réponses", allowAdd) { allowAdd = it }
            Text("Clôture", fontWeight = FontWeight.Bold)
            presets.forEachIndexed { index, preset ->
                Row(Modifier.fillMaxWidth().clickable { closing = index }, verticalAlignment = Alignment.CenterVertically) {
                    RadioButton(closing == index, { closing = index })
                    Text(preset.label)
                }
            }
            error?.let { Text(it, color = Color(0xFFC62828)) }
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                TextButton(onDismiss) { Text("Annuler") }
                Button(
                    {
                        val answers = kept ?: return@Button
                        sending = true
                        error = null
                        scope.launch {
                            suspendRunCatching {
                                // The presets are dated now, not when the sheet opened (« Dans 1 heure » stays an hour ahead).
                                val chosen = presets[closing]
                                val closesAt = (PollRules.closePresets().firstOrNull { it.label == chosen.label } ?: chosen).at
                                onSend(NewPoll(question.trim(), answers, multiple, anonymous, allowAdd, closesAt))
                            }.onSuccess { onDismiss() }.onFailure { error = "Envoi du sondage impossible" }
                            sending = false
                        }
                    },
                    Modifier.testTag("poll.send"),
                    enabled = kept != null && !sending,
                ) { Text("Envoyer") }
            }
        }
    }
}

@Composable
private fun SwitchRow(label: String, checked: Boolean, onChange: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Text(label, Modifier.weight(1f))
        Switch(checked, onChange)
    }
}
