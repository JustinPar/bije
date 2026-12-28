package com.riento.bije.ui.conversation

import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExposedDropdownMenuAnchorType
import androidx.compose.material3.ExposedDropdownMenuBox
import androidx.compose.material3.ExposedDropdownMenuDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusDirection
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.dp
import com.riento.bije.kit.coroutines.suspendRunCatching
import com.riento.bije.kit.presentation.PollDraft
import com.riento.bije.kit.presentation.PollRules
import com.riento.bije.kit.session.UserFacingError
import com.riento.bije.ui.components.SectionFooter
import com.riento.bije.ui.components.SectionHeader
import com.riento.bije.ui.theme.Sizes
import com.riento.bije.ui.theme.Spacing
import java.time.Instant
import kotlinx.coroutines.launch

/** What « Envoyer » of the poll form sends. */
data class NewPoll(
    val question: String, val options: List<String>, val multiple: Boolean, val anonymous: Boolean, val allowAdd: Boolean, val closesAt: Instant?,
)

/** Kept when the phone turns, like the rest of the form. */
private val draftSaver = listSaver<PollDraft, String>(save = { it.options }, restore = { PollDraft.of(it) })

/**
 * « Sondage » of the « + » menu, a screen like « Nouveau Bijou »: question, 2 to 10 answers, the creator's choices and an
 * optional closing date. « Suivant » on the keyboard goes from field to field, and an empty one is always there for the
 * next answer. [onSend] throws to keep the form open. [initialQuestion]: what followed « /sondage » (#267).
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PollFormScreen(initialQuestion: String = "", onSend: suspend (NewPoll) -> Unit, onDone: () -> Unit, onDismiss: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val focusManager = LocalFocusManager.current
    val questionFocus = remember { FocusRequester() }
    val answerFocus = remember { FocusRequester() }
    var question by rememberSaveable { mutableStateOf(PollRules.typedQuestion(initialQuestion, "").text) }
    var draft by rememberSaveable(stateSaver = draftSaver) { mutableStateOf(PollDraft.of()) }
    var multiple by rememberSaveable { mutableStateOf(false) }
    var anonymous by rememberSaveable { mutableStateOf(false) }
    var allowAdd by rememberSaveable { mutableStateOf(false) }
    val presets = remember { PollRules.closePresets() }
    var closing by rememberSaveable { mutableIntStateOf(0) }
    var sending by remember { mutableStateOf(false) }
    val kept = PollRules.validate(question, draft.options)

    fun send() {
        val answers = kept?.takeIf { !sending } ?: return
        // The presets are dated now, not when the form opened (« Dans 1 heure » stays an hour ahead).
        val chosen = presets.getOrNull(closing) ?: presets.first()
        val closesAt = (PollRules.closePresets().firstOrNull { it.label == chosen.label } ?: chosen).at
        sending = true
        scope.launch {
            suspendRunCatching { onSend(NewPoll(question.trim(), answers, multiple, anonymous, allowAdd, closesAt)) }
                .onSuccess { onDone() }
                .onFailure {
                    sending = false
                    Toast.makeText(context, UserFacingError.message(it), Toast.LENGTH_LONG).show()
                }
        }
    }

    // Leaving would drop the poll on its way.
    BackHandler(sending) {}
    // Once: not when the phone turns.
    var focused by rememberSaveable { mutableStateOf(false) }
    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Sondage", fontWeight = FontWeight.SemiBold) },
                navigationIcon = {
                    IconButton(onDismiss, Modifier.semantics { contentDescription = "Annuler" }, enabled = !sending) { Icon(Icons.Filled.Close, null) }
                },
                actions = {
                    TextButton(::send, Modifier.testTag("poll.send"), enabled = kept != null && !sending) {
                        if (sending) CircularProgressIndicator(Modifier.padding(end = Spacing.xs).size(16.dp), strokeWidth = 2.dp)
                        Text("Envoyer", fontWeight = FontWeight.SemiBold)
                    }
                },
            )
        },
    ) { padding ->
        Column(Modifier.padding(padding).fillMaxSize().imePadding().verticalScroll(rememberScrollState()).testTag("poll.form")) {
            // Here, not above: the scaffold lays its content out later, and a field not there yet takes no focus.
            LaunchedEffect(Unit) {
                if (!focused) (if (question.isEmpty()) questionFocus else answerFocus).requestFocus()
                focused = true
            }
            OutlinedTextField(
                question,
                { text ->
                    val typed = PollRules.typedQuestion(text, question)
                    question = typed.text
                    if (typed.done) answerFocus.requestFocus()
                },
                Modifier.fillMaxWidth().padding(horizontal = Spacing.l, vertical = Spacing.s).focusRequester(questionFocus).testTag("poll.question"),
                label = { Text("Question") }, maxLines = 5,
                keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences, imeAction = ImeAction.Next),
                keyboardActions = KeyboardActions(onNext = { answerFocus.requestFocus() }),
            )
            SectionHeader("Réponses")
            draft.answers.forEachIndexed { index, answer ->
                // By id: removing an answer must not move the focus to its neighbour.
                key(answer.id) {
                    val last = draft.isLast(answer.id)
                    OutlinedTextField(
                        answer.text, { draft = draft.edited(answer.id, it) },
                        Modifier.fillMaxWidth().padding(horizontal = Spacing.l, vertical = Spacing.xxs)
                            .then(if (index == 0) Modifier.focusRequester(answerFocus) else Modifier).testTag("poll.answer.${index + 1}"),
                        singleLine = true, label = { Text("Réponse ${index + 1}") },
                        trailingIcon = if (draft.canRemove(answer.id)) ({
                            IconButton({ draft = draft.removed(answer.id) }, Modifier.testTag("poll.remove.${index + 1}")) {
                                Icon(Icons.Filled.Close, "Retirer la réponse ${index + 1}")
                            }
                        }) else null,
                        keyboardOptions = KeyboardOptions(
                            capitalization = KeyboardCapitalization.Sentences, imeAction = if (last) ImeAction.Done else ImeAction.Next,
                        ),
                        keyboardActions = KeyboardActions(onNext = { focusManager.moveFocus(FocusDirection.Down) }, onDone = { focusManager.clearFocus() }),
                    )
                }
            }
            if (draft.hasDuplicates) {
                Text(
                    "Deux réponses sont identiques.", Modifier.padding(horizontal = Spacing.l, vertical = Spacing.xs),
                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error,
                )
            } else if (draft.isFull) {
                SectionFooter("${PollRules.MAX_OPTIONS} réponses au maximum.")
            }
            SectionHeader("Options")
            SwitchRow("Plusieurs réponses possibles", multiple) { multiple = it }
            SwitchRow("Vote anonyme", anonymous) { anonymous = it }
            if (anonymous) SectionFooter("Personne ne verra qui a voté quoi, seulement les totaux.")
            SwitchRow("Les membres peuvent ajouter des réponses", allowAdd) { allowAdd = it }
            ClosingMenu(presets.map { it.label }, closing) { closing = it }
            Spacer(Modifier.size(Spacing.xl))
        }
    }
}

/** « Se termine »: a closed menu showing the choice. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ClosingMenu(labels: List<String>, chosen: Int, onChoose: (Int) -> Unit) {
    var expanded by remember { mutableStateOf(false) }
    ExposedDropdownMenuBox(expanded, { expanded = it }, Modifier.padding(horizontal = Spacing.l, vertical = Spacing.s)) {
        OutlinedTextField(
            labels.getOrElse(chosen) { labels.first() }, {},
            Modifier.fillMaxWidth().menuAnchor(ExposedDropdownMenuAnchorType.PrimaryNotEditable).testTag("poll.closing"),
            readOnly = true, singleLine = true, label = { Text("Se termine") },
            trailingIcon = { ExposedDropdownMenuDefaults.TrailingIcon(expanded) },
        )
        ExposedDropdownMenu(expanded, { expanded = false }) {
            labels.forEachIndexed { index, label ->
                DropdownMenuItem({ Text(label) }, { onChoose(index); expanded = false }, contentPadding = ExposedDropdownMenuDefaults.ItemContentPadding)
            }
        }
    }
}

/** The whole row is the switch, for the finger and for TalkBack. */
@Composable
private fun SwitchRow(label: String, checked: Boolean, onChange: (Boolean) -> Unit) {
    Row(
        Modifier.fillMaxWidth().toggleable(checked, role = Role.Switch, onValueChange = onChange).heightIn(min = Sizes.minTapTarget)
            .padding(horizontal = Spacing.l),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(label, Modifier.weight(1f).padding(end = Spacing.m))
        Switch(checked, null)
    }
}
