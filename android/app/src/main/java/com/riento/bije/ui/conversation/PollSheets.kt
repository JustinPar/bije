package com.riento.bije.ui.conversation

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.dp
import com.riento.bije.kit.coroutines.suspendRunCatching
import com.riento.bije.kit.model.PollDto
import com.riento.bije.kit.presentation.PollRules
import com.riento.bije.kit.session.UserFacingError
import com.riento.bije.kit.store.UserRecord
import com.riento.bije.ui.components.Avatar
import com.riento.bije.ui.components.SectionHeader
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.Spacing
import kotlinx.coroutines.launch

/** What a poll's card opened, over the conversation: a card in the list may scroll away. */
data class PollSheet(val messageId: String, val kind: Kind) {
    enum class Kind { VOTES, ADD }
}

/**
 * « Votes »: who chose each answer of a poll that is not anonymous, avatar and name each. Same look as [ReadBySheet]; the
 * caller passes the poll kept live.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PollVotesSheet(poll: PollDto, me: String, user: (String) -> UserRecord?, name: (String) -> String, onDismiss: () -> Unit) {
    ModalBottomSheet(onDismiss) {
        Column(Modifier.fillMaxWidth().padding(bottom = Spacing.xl).testTag("poll.votes.sheet")) {
            Text("Votes", Modifier.padding(horizontal = Spacing.l), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
            if (poll.voterCount == 0) {
                Text("Personne n'a encore voté.", Modifier.padding(horizontal = Spacing.l, vertical = Spacing.m), color = Bije.palette.secondaryText)
            }
            LazyColumn {
                poll.options.forEach { option ->
                    val voters = option.voters.orEmpty()
                    if (voters.isEmpty()) return@forEach
                    item(key = "option:${option.id}") { SectionHeader("${option.text} (${voters.size})") }
                    items(voters, key = { "${option.id}:$it" }) { id ->
                        Row(
                            Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}.padding(horizontal = Spacing.l, vertical = Spacing.s)
                                .testTag("poll.voter"),
                            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.m),
                        ) {
                            Avatar(remember(id) { user(id) }, 36.dp)
                            Text(if (id == me) "Toi" else remember(id) { name(id) })
                        }
                    }
                }
            }
        }
    }
}

/** « Ajouter une réponse » to a poll that allows it. [onAdd] throws to keep the dialog open with an error. */
@Composable
fun PollAddOptionDialog(poll: PollDto, onAdd: suspend (String) -> Unit, onDismiss: () -> Unit) {
    val scope = rememberCoroutineScope()
    val focus = remember { FocusRequester() }
    var text by rememberSaveable { mutableStateOf("") }
    var sending by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val closed = PollRules.isClosed(poll)
    // Why « Ajouter » stays grey, or why the server refused.
    val problem = error ?: when {
        closed -> "Le sondage est terminé."
        text.isBlank() -> null
        else -> PollRules.addProblem(text, poll)
    }
    val ready = !sending && !closed && PollRules.canAdd(text, poll)
    fun add() {
        if (!ready) return
        sending = true
        scope.launch {
            suspendRunCatching { onAdd(text.trim()) }.onSuccess { onDismiss() }.onFailure { error = UserFacingError.message(it) }
            sending = false
        }
    }
    AlertDialog(
        onDismissRequest = { if (!sending) onDismiss() },
        title = { Text("Ajouter une réponse") },
        text = {
            OutlinedTextField(
                text, { text = PollRules.typedOption(it); error = null }, Modifier.fillMaxWidth().focusRequester(focus).testTag("poll.add.text"),
                singleLine = true, label = { Text("Nouvelle réponse") }, isError = problem != null,
                supportingText = { Text(problem ?: "Tout le monde pourra la choisir.") },
                keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences, imeAction = ImeAction.Done),
                keyboardActions = KeyboardActions(onDone = { add() }),
            )
            LaunchedEffect(Unit) { focus.requestFocus() }
        },
        confirmButton = { TextButton(::add, Modifier.testTag("poll.add.send"), enabled = ready) { Text("Ajouter") } },
        dismissButton = { TextButton(onDismiss, enabled = !sending) { Text("Annuler") } },
    )
}
