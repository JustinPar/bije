package com.riento.bije.ui.newconversation

import android.widget.Toast
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Tag
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import com.riento.bije.kit.coroutines.suspendRunCatching
import com.riento.bije.kit.model.Visibility
import com.riento.bije.kit.presentation.ConversationKind
import com.riento.bije.kit.presentation.ConversationSearch
import com.riento.bije.kit.session.LiveSession
import com.riento.bije.kit.session.UserFacingError
import com.riento.bije.kit.store.observeDirectory
import com.riento.bije.ui.common.MemberPickerRow
import com.riento.bije.ui.common.memberPicker
import com.riento.bije.ui.components.BackBar
import com.riento.bije.ui.components.NavRow
import com.riento.bije.ui.components.SectionFooter
import com.riento.bije.ui.components.SectionHeader
import com.riento.bije.ui.list.EmptyState
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.Sizes
import com.riento.bije.ui.theme.Spacing
import androidx.compose.foundation.clickable
import androidx.compose.material3.MaterialTheme
import androidx.compose.ui.unit.dp
import com.riento.bije.kit.presentation.SelfConversation
import com.riento.bije.kit.store.UserRecord
import com.riento.bije.kit.store.observeUser
import com.riento.bije.kit.store.MySettings
import com.riento.bije.kit.store.observeSettings
import com.riento.bije.kit.presentation.Blocking
import com.riento.bije.ui.components.Avatar
import com.riento.bije.ui.components.AvatarKind
import kotlinx.coroutines.launch

/**
 * « Nouvelle conversation » (iPhone `NewConversationView`): a direct message on tap, or a group, private or
 * public (#15). [onJoinPublic] opens the public groups to join one instead. The search has the focus on opening, to
 * type a name at once (#277); the group's name takes it in « Groupe ».
 */
@Composable
fun NewConversationScreen(live: LiveSession, onBack: () -> Unit, onJoinPublic: () -> Unit, onCreated: (String) -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val users by remember { live.store.observeDirectory(live.me) }.collectAsStateWithLifecycle(emptyList())
    var group by rememberSaveable { mutableStateOf(false) }
    var title by rememberSaveable { mutableStateOf("") }
    var isPublic by rememberSaveable { mutableStateOf(false) }
    var selected by remember { mutableStateOf(setOf<String>()) }
    var busy by remember { mutableStateOf(false) }
    var query by rememberSaveable { mutableStateOf("") }
    val searchFocus = remember { FocusRequester() }
    val titleFocus = remember { FocusRequester() }
    LaunchedEffect(Unit) { suspendRunCatching { live.refreshDirectory() } }
    LaunchedEffect(group) { (if (group) titleFocus else searchFocus).requestFocus() }
    val trimmed = query.trim()
    // #3: never the people I blocked.
    val settings by remember { live.store.observeSettings() }.collectAsStateWithLifecycle(MySettings())
    val shown = Blocking.people(if (group) users else users.filter { !it.isBot }, settings.values.blockedUserIds.toSet()) { it.id }
        .filter { trimmed.isEmpty() || ConversationSearch.matches(it.displayName, trimmed) }
    val myself by remember { live.store.observeUser(live.me) }.collectAsStateWithLifecycle(null)
    // « Toi » heads the people of a direct message: it opens the conversation with myself, created if needed.
    val showsSelf = !group && (trimmed.isEmpty() || ConversationSearch.matches(SelfConversation.TITLE, trimmed))

    fun create(kind: String, title: String?, members: List<String>, visibility: String = Visibility.PRIVATE) {
        busy = true
        scope.launch {
            try {
                val (id, skipped) = live.createConversationReporting(kind, title, members, visibility)
                // #3: those who blocked me are not added; the group exists without them.
                if (skipped.isNotEmpty()) {
                    val names = skipped.map { skippedId -> users.firstOrNull { it.id == skippedId }?.displayName ?: "?" }
                    Toast.makeText(context, Blocking.skippedMembers(names), Toast.LENGTH_LONG).show()
                }
                onCreated(id)
            } catch (e: Exception) {
                Toast.makeText(context, UserFacingError.message(e), Toast.LENGTH_LONG).show()
            }
            busy = false
        }
    }

    Scaffold(topBar = {
        BackBar("Nouvelle conversation", onBack) {
            // A public group may start alone: the others will join it.
            if (group) TextButton(
                { create("group", title.trim(), selected.toList(), if (isPublic) Visibility.PUBLIC else Visibility.PRIVATE) },
                Modifier.testTag("new.create"),
                enabled = !busy && title.isNotBlank() && (selected.isNotEmpty() || isPublic),
            ) { Text("Créer") }
        }
    }) { padding ->
        Column(Modifier.padding(padding).fillMaxSize()) {
            SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth().padding(horizontal = Spacing.l, vertical = Spacing.s).testTag("new.kind")) {
                SegmentedButton(!group, { group = false }, SegmentedButtonDefaults.itemShape(0, 2)) { Text("Message direct") }
                SegmentedButton(group, { group = true }, SegmentedButtonDefaults.itemShape(1, 2)) { Text("Groupe") }
            }
            NavRow("Rejoindre un groupe public", Icons.Filled.Tag, tag = "new.joinPublic", onClick = onJoinPublic)
            if (group) {
                OutlinedTextField(
                    title, { title = it }, Modifier.fillMaxWidth().padding(horizontal = Spacing.l).focusRequester(titleFocus).testTag("new.title"),
                    label = { Text("Nom du groupe") }, singleLine = true,
                )
                Row(
                    Modifier.fillMaxWidth().heightIn(min = Sizes.minTapTarget).padding(horizontal = Spacing.l),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text("Groupe public", Modifier.weight(1f))
                    Switch(isPublic, { isPublic = it }, Modifier.testTag("new.public"), enabled = !busy)
                }
                SectionFooter(ConversationKind.visibilityHelp(isPublic))
            }
            SectionHeader(if (group) "Membres" else "Écrire à")
            OutlinedTextField(
                query, { query = it }, Modifier.fillMaxWidth().padding(start = Spacing.l, end = Spacing.l, bottom = Spacing.s).focusRequester(searchFocus).testTag("new.search"),
                placeholder = { Text("Rechercher une personne") }, leadingIcon = { Icon(Icons.Filled.Search, null) }, singleLine = true,
            )
            if (shown.isEmpty() && !showsSelf && trimmed.isNotEmpty()) {
                Text("Personne ne s'appelle « $trimmed ».", Modifier.padding(horizontal = Spacing.l, vertical = Spacing.m), color = Bije.palette.secondaryText)
            } else if (shown.isEmpty() && !showsSelf) {
                EmptyState("Personne pour l'instant", "Invite quelqu'un avec la commande du serveur.")
            } else {
                LazyColumn {
                    if (group) {
                        memberPicker(shown, selected, enabled = !busy, tagPrefix = "new.user.") { id ->
                            selected = if (id in selected) selected - id else selected + id
                        }
                    } else {
                        if (showsSelf) item(key = "self") {
                            SelfRow(myself, enabled = !busy) { create("direct", null, listOf(live.me)) }
                        }
                        items(shown, key = { it.id }) { user ->
                            MemberPickerRow(user, isSelected = false, enabled = !busy, tagPrefix = "new.user.") { create("direct", null, listOf(user.id)) }
                        }
                    }
                }
            }
        }
    }
}

/** The « Toi » row: my avatar, « Toi » and « Notes et rappels perso ». */
@Composable
private fun SelfRow(me: UserRecord?, enabled: Boolean, onClick: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().heightIn(min = Sizes.minTapTarget).clickable(enabled = enabled, onClick = onClick)
            .padding(horizontal = Spacing.l, vertical = Spacing.xs).testTag("new.self"),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.m),
    ) {
        Avatar(AvatarKind.Person(me?.displayName ?: SelfConversation.TITLE), me?.avatarMediaId, 36.dp)
        Column {
            Text(SelfConversation.TITLE)
            Text(SelfConversation.NEW_CONVERSATION_SUBTITLE, style = MaterialTheme.typography.bodySmall, color = Bije.palette.secondaryText)
        }
    }
}
