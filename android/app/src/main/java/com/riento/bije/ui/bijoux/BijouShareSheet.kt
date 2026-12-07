package com.riento.bije.ui.bijoux

import android.widget.Toast
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.riento.bije.kit.coroutines.suspendRunCatching
import com.riento.bije.kit.model.BijouDto
import com.riento.bije.kit.presentation.BijouRules
import com.riento.bije.kit.presentation.InviteGroups
import com.riento.bije.kit.session.LiveSession
import com.riento.bije.kit.session.UserFacingError
import com.riento.bije.kit.store.ConversationListItem
import com.riento.bije.kit.store.observeConversationList
import com.riento.bije.kit.store.observeDirectory
import com.riento.bije.kit.store.observeGroupMembers
import com.riento.bije.ui.common.MemberPicker
import com.riento.bije.ui.common.PickerSectionTitle
import com.riento.bije.ui.common.groupPicker
import com.riento.bije.ui.common.memberPicker
import com.riento.bije.ui.components.Avatar
import com.riento.bije.ui.components.AvatarKind
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.Spacing
import kotlinx.coroutines.launch

/**
 * « Partager dans… »: my conversations (not the Bijou's own discussion), then « Inviter tous les membres de … »
 * (on for an organizer, off for a guest who may invite, absent for a public Bijou) and « Partager ». The card goes
 * into the conversation, which then opens ([onShared]).
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun BijouShareSheet(live: LiveSession, bijou: BijouDto, onShared: (String) -> Unit, onDismiss: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val conversations by remember { live.store.observeConversationList(live.me) }.collectAsStateWithLifecycle(emptyList())
    val choices = conversations.filter { it.id != bijou.conversationId }
    val inviteDefault = BijouRules.inviteAllDefault(bijou, live.me, live.bijoux.clock())
    var chosen by remember { mutableStateOf<ConversationListItem?>(null) }
    var inviteMembers by remember { mutableStateOf(inviteDefault ?: false) }
    var sending by remember { mutableStateOf(false) }
    val clientId = remember(bijou.id) { live.bijoux.newClientId() }

    ModalBottomSheet(onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
        Column(Modifier.fillMaxWidth().navigationBarsPadding().testTag("bijou.shareSheet")) {
            Text(
                "Partager dans…", Modifier.padding(horizontal = Spacing.l, vertical = Spacing.s),
                style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold,
            )
            LazyColumn(Modifier.weight(1f, fill = false)) {
                if (choices.isEmpty()) {
                    item("none") {
                        Text(
                            "Crée d'abord une conversation pour y partager ce Bijou.", Modifier.padding(Spacing.l),
                            color = Bije.palette.secondaryText,
                        )
                    }
                }
                items(choices, key = { it.id }) { item ->
                    val isChosen = chosen?.id == item.id
                    Row(
                        Modifier.fillMaxWidth().clickable { chosen = item }.heightIn(min = 56.dp).padding(horizontal = Spacing.l, vertical = Spacing.xs)
                            .semantics { selected = isChosen }.testTag("bijou.share.${item.title}"),
                        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.m),
                    ) {
                        Avatar(if (item.isGroup) AvatarKind.Group else AvatarKind.Person(item.title), item.avatarMediaId, 40.dp, emoji = item.avatarEmoji)
                        Text(item.title, Modifier.weight(1f), maxLines = 1, overflow = TextOverflow.Ellipsis)
                        if (isChosen) Icon(Icons.Filled.CheckCircle, "choisie", tint = Bije.palette.primary)
                    }
                }
            }
            chosen?.let { target ->
                HorizontalDivider()
                if (inviteDefault != null) {
                    Row(
                        Modifier.fillMaxWidth().heightIn(min = 56.dp).padding(horizontal = Spacing.l),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text("Inviter tous les membres de ${target.title}", Modifier.weight(1f))
                        Switch(inviteMembers, { inviteMembers = it }, Modifier.testTag("bijou.share.inviteMembers"))
                    }
                }
                Button(
                    {
                        sending = true
                        scope.launch {
                            suspendRunCatching { live.bijoux.share(bijou.id, target.id, if (inviteDefault != null) inviteMembers else null, clientId) }
                                .onSuccess { onShared(target.id) }
                                .onFailure { Toast.makeText(context, UserFacingError.message(it), Toast.LENGTH_LONG).show() }
                            sending = false
                        }
                    },
                    Modifier.fillMaxWidth().padding(Spacing.l).heightIn(min = 48.dp).testTag("bijou.share.send"), enabled = !sending, shape = BUTTON_SHAPE,
                    colors = ButtonDefaults.buttonColors(containerColor = Bije.palette.primary, contentColor = Bije.palette.onBrand),
                ) {
                    if (sending) CircularProgressIndicator(Modifier.size(16.dp).padding(end = Spacing.xs), strokeWidth = 2.dp, color = Bije.palette.onBrand)
                    Text("Partager", fontWeight = FontWeight.SemiBold)
                }
            }
        }
    }
}

/**
 * « Inviter au Bijou »: the people who have no answer yet (« Non » included are left alone, like the server), humans
 * only, with my groups above them (#248, not the Bijou's own discussion): a tap checks all their members who have no
 * answer yet. They get an invitation and answer when they want.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun BijouInviteSheet(live: LiveSession, bijou: BijouDto, onDismiss: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val directory by remember { live.store.observeDirectory(live.me) }.collectAsStateWithLifecycle(emptyList())
    LaunchedEffect(Unit) { suspendRunCatching { live.refreshDirectory() } }
    val answered = bijou.responses.map { it.userId }.toSet()
    val people = MemberPicker.order(directory, excluded = answered + live.me, humansOnly = true)
    val conversations by remember { live.store.observeConversationList(live.me) }.collectAsStateWithLifecycle(emptyList())
    val groupMembers by remember { live.store.observeGroupMembers(live.me) }.collectAsStateWithLifecycle(emptyMap())
    val groups = InviteGroups.groups(conversations, groupMembers, directory, live.me, setOf(bijou.conversationId), excludedPeople = answered)
    var selected by remember { mutableStateOf(setOf<String>()) }
    var sending by remember { mutableStateOf(false) }

    ModalBottomSheet(onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
        Column(Modifier.fillMaxWidth().navigationBarsPadding().testTag("bijou.inviteSheet")) {
            Text(
                "Inviter au Bijou", Modifier.padding(horizontal = Spacing.l, vertical = Spacing.s),
                style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold,
            )
            Text(
                "Ils reçoivent une invitation et répondent quand ils veulent.", Modifier.padding(horizontal = Spacing.l),
                style = MaterialTheme.typography.bodyMedium, color = Bije.palette.secondaryText,
            )
            LazyColumn(Modifier.weight(1f, fill = false).padding(top = Spacing.s)) {
                if (people.isEmpty()) item("none") { Text("Tout le monde est déjà invité.", Modifier.padding(Spacing.l), color = Bije.palette.secondaryText) }
                if (groups.isNotEmpty()) {
                    item("groups-title") { PickerSectionTitle("Conversations") }
                    groupPicker(groups, selected, enabled = !sending, tagPrefix = "bijou.invite.group.") { group -> selected = InviteGroups.toggle(group, selected) }
                    item("people-title") { PickerSectionTitle("Personnes") }
                }
                memberPicker(people, selected, enabled = !sending, tagPrefix = "bijou.invite.") { id ->
                    selected = if (id in selected) selected - id else selected + id
                }
            }
            Box(Modifier.fillMaxWidth().padding(Spacing.l)) {
                Button(
                    {
                        sending = true
                        scope.launch {
                            suspendRunCatching { live.bijoux.invite(bijou.id, selected.toList()) }
                                .onSuccess { onDismiss() }
                                .onFailure { Toast.makeText(context, UserFacingError.message(it), Toast.LENGTH_LONG).show() }
                            sending = false
                        }
                    },
                    Modifier.fillMaxWidth().heightIn(min = 48.dp).testTag("bijou.invite.send"), enabled = selected.isNotEmpty() && !sending, shape = BUTTON_SHAPE,
                    colors = ButtonDefaults.buttonColors(containerColor = Bije.palette.primary, contentColor = Bije.palette.onBrand),
                ) { Text(if (selected.isEmpty()) "Inviter" else "Inviter (${selected.size})", fontWeight = FontWeight.SemiBold) }
            }
        }
    }
}
