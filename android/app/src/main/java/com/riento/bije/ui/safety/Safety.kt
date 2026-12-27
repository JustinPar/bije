package com.riento.bije.ui.safety

import android.widget.Toast
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Block
import androidx.compose.material.icons.filled.Flag
import androidx.compose.material.icons.filled.Group
import androidx.compose.material.icons.filled.PanTool
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.riento.bije.kit.coroutines.suspendRunCatching
import com.riento.bije.kit.presentation.Blocking
import com.riento.bije.kit.presentation.Terms
import com.riento.bije.kit.session.AppConfig
import com.riento.bije.kit.session.LiveSession
import com.riento.bije.kit.session.UserFacingError
import com.riento.bije.kit.store.MySettings
import com.riento.bije.kit.store.observeSettings
import com.riento.bije.kit.store.observeUsers
import com.riento.bije.ui.accounts.AccountTexts
import com.riento.bije.ui.components.Avatar
import com.riento.bije.ui.components.BackBar
import com.riento.bije.ui.components.SectionFooter
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.Sizes
import com.riento.bije.ui.theme.Spacing
import kotlinx.coroutines.launch

/**
 * « Conditions d'utilisation » (#3), over everything until accepted: a full-screen welcome with the three rules, a link
 * to the server's page and « J'accepte et je continue ». Neither back nor a tap outside closes it.
 */
@Composable
fun TermsDialog(serverUrl: String, serverName: String? = null, onAccept: suspend () -> Unit) {
    val context = LocalContext.current
    val uriHandler = LocalUriHandler.current
    val scope = rememberCoroutineScope()
    var busy by remember { mutableStateOf(false) }
    val colors = MaterialTheme.colorScheme
    Dialog(
        onDismissRequest = {},
        properties = DialogProperties(dismissOnBackPress = false, dismissOnClickOutside = false, usePlatformDefaultWidth = false),
    ) {
        Surface(Modifier.fillMaxSize().testTag("terms.dialog"), color = colors.background) {
            Column(Modifier.fillMaxSize().safeDrawingPadding(), horizontalAlignment = Alignment.CenterHorizontally) {
                Column(
                    Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = Spacing.xl),
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    Column(
                        Modifier.widthIn(max = TermsMaxWidth).fillMaxWidth().padding(vertical = Spacing.xl),
                        horizontalAlignment = Alignment.CenterHorizontally,
                    ) {
                        TermsBadge(Icons.Filled.PanTool, size = 88.dp, iconSize = 44.dp)
                        Spacer(Modifier.height(Spacing.xl))
                        Text(
                            Terms.WELCOME, Modifier.semantics { heading() },
                            style = MaterialTheme.typography.headlineMedium, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center,
                        )
                        Spacer(Modifier.height(Spacing.s))
                        Text(Terms.INTRO, style = MaterialTheme.typography.bodyLarge, color = colors.onSurfaceVariant, textAlign = TextAlign.Center)
                        // With two accounts or more, which server asks (rule 15): « Sur <nom du serveur> ».
                        serverName?.let {
                            Spacer(Modifier.height(Spacing.xs))
                            Text(
                                AccountTexts.termsOn(it), Modifier.testTag("terms.server"),
                                style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant, textAlign = TextAlign.Center,
                            )
                        }
                        Spacer(Modifier.height(Spacing.xl + Spacing.s))
                        Column(verticalArrangement = Arrangement.spacedBy(Spacing.xl)) {
                            Terms.RULES.zip(TermsRuleIcons).forEachIndexed { index, (rule, icon) ->
                                TermsRuleRow(rule, icon, Modifier.testTag("terms.rule.$index"))
                            }
                        }
                    }
                }
                Column(
                    Modifier.widthIn(max = TermsMaxWidth).fillMaxWidth().padding(horizontal = Spacing.xl).padding(bottom = Spacing.l),
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    TextButton({ runCatching { uriHandler.openUri(AppConfig.termsUrl(serverUrl)) } }, Modifier.testTag("terms.read")) {
                        Text(Terms.READ, style = MaterialTheme.typography.bodyMedium, color = colors.primary)
                    }
                    Spacer(Modifier.height(Spacing.s))
                    Button(
                        {
                            busy = true
                            scope.launch {
                                suspendRunCatching { onAccept() }.onFailure { Toast.makeText(context, UserFacingError.message(it), Toast.LENGTH_LONG).show() }
                                busy = false
                            }
                        },
                        Modifier.fillMaxWidth().heightIn(min = 52.dp).testTag("terms.accept"), enabled = !busy,
                        shape = RoundedCornerShape(16.dp),
                        colors = ButtonDefaults.buttonColors(containerColor = colors.primary, contentColor = colors.onPrimary),
                    ) {
                        if (busy) {
                            CircularProgressIndicator(Modifier.size(20.dp), color = colors.onPrimary, strokeWidth = 2.dp)
                        } else {
                            Text(Terms.ACCEPT, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
                        }
                    }
                }
            }
        }
    }
}

private val TermsMaxWidth = 420.dp

/** Same order as [Terms.RULES]: respect, nothing illegal, report and block. */
private val TermsRuleIcons = listOf(Icons.Filled.Group, Icons.Filled.Block, Icons.Filled.Flag)

/** The brand's round badge: the accent on a tinted disc; decorative, so hidden from screen readers. */
@Composable
private fun TermsBadge(icon: ImageVector, size: Dp, iconSize: Dp) {
    val accent = MaterialTheme.colorScheme.primary
    Box(Modifier.size(size).clip(CircleShape).background(accent.copy(alpha = 0.15f)), contentAlignment = Alignment.Center) {
        Icon(icon, contentDescription = null, Modifier.size(iconSize), tint = accent)
    }
}

/** One rule: its icon in a tinted badge, the title in bold (a heading) and one grey line. */
@Composable
private fun TermsRuleRow(rule: Terms.Rule, icon: ImageVector, modifier: Modifier = Modifier) {
    Row(modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(Spacing.l), verticalAlignment = Alignment.Top) {
        TermsBadge(icon, size = 40.dp, iconSize = 22.dp)
        Column(Modifier.weight(1f).semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(rule.title, Modifier.semantics { heading() }, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold)
            Text(rule.detail, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

/** The sign-up's « J'accepte les conditions d'utilisation » (#3), with the link to the page. */
@Composable
fun TermsCheckbox(checked: Boolean, onChange: (Boolean) -> Unit, termsUrl: () -> String) {
    val uriHandler = LocalUriHandler.current
    Column(Modifier.fillMaxWidth()) {
        Row(
            Modifier.fillMaxWidth().toggleable(checked, role = Role.Checkbox, onValueChange = onChange).testTag("onboarding.terms"),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Checkbox(checked, onCheckedChange = null, Modifier.padding(end = Spacing.s))
            Text(Terms.CHECKBOX)
        }
        TextButton({ runCatching { uriHandler.openUri(termsUrl()) } }, Modifier.testTag("onboarding.termsLink")) {
            Text(Terms.READ, style = MaterialTheme.typography.bodySmall, color = Bije.palette.accent)
        }
    }
}

/**
 * « Signaler ce message » (#3): an optional reason (500 characters at most) and, for a person's message, « Bloquer aussi
 * <nom> » (unticked). [onSubmit] gets the reason and the box; the sheet closes once it succeeded.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ReportSheet(authorName: String, canBlockAuthor: Boolean, onSubmit: suspend (reason: String, block: Boolean) -> Unit, onDismiss: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var reason by rememberSaveable { mutableStateOf("") }
    var block by rememberSaveable { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    ModalBottomSheet(onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true), modifier = Modifier.testTag("report.sheet")) {
        Column(
            Modifier.fillMaxWidth().imePadding().padding(horizontal = Spacing.l).padding(bottom = Spacing.xl),
            verticalArrangement = Arrangement.spacedBy(Spacing.m),
        ) {
            Text(Blocking.REPORT_TITLE, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
            Text(Blocking.REPORT_INTRO, style = MaterialTheme.typography.bodyMedium, color = Bije.palette.secondaryText)
            OutlinedTextField(
                reason, { reason = Blocking.reason(it) }, Modifier.fillMaxWidth().testTag("report.reason"),
                label = { Text(Blocking.REASON_LABEL) }, minLines = 3,
                supportingText = { Text("${reason.length}/${Blocking.REASON_LIMIT}", Modifier.fillMaxWidth(), textAlign = TextAlign.End) },
            )
            if (canBlockAuthor) {
                Row(
                    Modifier.fillMaxWidth().toggleable(block, role = Role.Checkbox, onValueChange = { block = it }).testTag("report.block"),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Checkbox(block, onCheckedChange = null, Modifier.padding(end = Spacing.s))
                    Text(Blocking.alsoBlock(authorName))
                }
            }
            Button(
                {
                    busy = true
                    scope.launch {
                        suspendRunCatching { onSubmit(reason, canBlockAuthor && block) }
                            .onSuccess {
                                Toast.makeText(context, Blocking.REPORTED, Toast.LENGTH_LONG).show()
                                onDismiss()
                            }
                            .onFailure { Toast.makeText(context, UserFacingError.message(it), Toast.LENGTH_LONG).show() }
                        busy = false
                    }
                },
                Modifier.fillMaxWidth().heightIn(min = Sizes.minTapTarget).testTag("report.submit"), enabled = !busy,
                colors = ButtonDefaults.buttonColors(containerColor = Bije.palette.failure),
            ) { Text(Blocking.REPORT, fontWeight = FontWeight.SemiBold) }
        }
    }
}

/** In a group, a message of someone I blocked (#3): one grey line; a tap shows it, once. */
@Composable
fun HiddenMessageRow(onReveal: () -> Unit) = Text(
    Blocking.HIDDEN_MESSAGE,
    Modifier.fillMaxWidth().clickable(onClick = onReveal).padding(horizontal = Spacing.xl, vertical = Spacing.s).testTag("conversation.hidden"),
    style = MaterialTheme.typography.labelMedium, color = Bije.palette.secondaryText, fontStyle = FontStyle.Italic, textAlign = TextAlign.Center,
)

/** A direct conversation with someone I blocked (#3): « Tu as bloqué <nom>. » and « Débloquer », in place of the composer. */
@Composable
fun BlockedComposerBar(text: String, onUnblock: () -> Unit) {
    Column {
        HorizontalDivider()
        Row(
            Modifier.fillMaxWidth().padding(horizontal = Spacing.l, vertical = Spacing.s).testTag("conversation.blocked"),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(text, Modifier.weight(1f), color = Bije.palette.secondaryText)
            TextButton(onUnblock, Modifier.testTag("conversation.unblock")) { Text(Blocking.UNBLOCK, color = Bije.palette.accent) }
        }
    }
}

/**
 * A send or a reaction refused with `blocked` (#3): one line above the composer, which stays usable. Never says who
 * blocked whom.
 */
@Composable
fun CannotWriteNotice() = Text(
    Blocking.CANNOT_WRITE,
    Modifier.fillMaxWidth().padding(horizontal = Spacing.l, vertical = Spacing.xs).testTag("conversation.cannotWrite"),
    style = MaterialTheme.typography.labelMedium, color = Bije.palette.secondaryText, textAlign = TextAlign.Center,
)

/** « Bloquer <nom> ? » (#3), before blocking from a message's menu or the info; unblocking needs none. */
@Composable
fun ConfirmBlockDialog(name: String, onConfirm: () -> Unit, onDismiss: () -> Unit) = AlertDialog(
    onDismissRequest = onDismiss,
    modifier = Modifier.testTag("block.confirm"),
    title = { Text(Blocking.confirmTitle(name)) },
    text = { Text(Blocking.BLOCKED_PEOPLE_HELP) },
    confirmButton = {
        TextButton({ onDismiss(); onConfirm() }, Modifier.testTag("block.confirm.block")) { Text(Blocking.BLOCK, color = Bije.palette.failure) }
    },
    dismissButton = { TextButton(onDismiss) { Text(Blocking.CANCEL) } },
)

/** Réglages → « Personnes bloquées » (#3): each with « Débloquer », then what a block does and the terms. */
@Composable
fun BlockedPeopleScreen(live: LiveSession, onBack: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val settings by remember { live.store.observeSettings() }.collectAsStateWithLifecycle(MySettings())
    val users by remember { live.store.observeUsers() }.collectAsStateWithLifecycle(emptyMap())
    val blocked = settings.values.blockedUserIds.orEmpty()
    val uriHandler = LocalUriHandler.current
    Scaffold(topBar = { BackBar(Blocking.BLOCKED_PEOPLE, onBack) }) { padding ->
        LazyColumn(Modifier.padding(padding).fillMaxSize().testTag("blockedPeople")) {
            if (blocked.isEmpty()) item { SectionFooter(Blocking.NOBODY_BLOCKED) }
            items(blocked, key = { it }) { id ->
                val user = users[id]
                Row(
                    Modifier.fillMaxWidth().padding(horizontal = Spacing.l, vertical = Spacing.s).testTag("blockedPeople.$id"),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.m),
                ) {
                    Avatar(user, Sizes.headerAvatar)
                    Text(Blocking.blockedName(user), Modifier.weight(1f))
                    TextButton({
                        scope.launch {
                            suspendRunCatching { live.unblock(id) }.onFailure { Toast.makeText(context, UserFacingError.message(it), Toast.LENGTH_LONG).show() }
                        }
                    }) { Text(Blocking.UNBLOCK, color = Bije.palette.accent) }
                }
            }
            item {
                SectionFooter(Blocking.BLOCKED_PEOPLE_HELP)
                TextButton({ runCatching { uriHandler.openUri(AppConfig.termsUrl(live.serverUrl)) } }, Modifier.padding(horizontal = Spacing.s).testTag("blockedPeople.terms")) {
                    Text(Terms.TITLE, color = Bije.palette.accent)
                }
            }
        }
    }
}
