package com.riento.bije.ui.details

import android.net.Uri
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AdminPanelSettings
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.DateRange
import androidx.compose.material.icons.filled.Download
import androidx.compose.material.icons.filled.EmojiEvents
import androidx.compose.material.icons.filled.Extension
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.EmojiEmotions
import androidx.compose.material.icons.filled.Notifications
import androidx.compose.material.icons.filled.NotificationsOff
import androidx.compose.material.icons.filled.PhotoCamera
import androidx.compose.material.icons.filled.Psychology
import androidx.compose.material.icons.filled.Palette
import androidx.compose.material.icons.filled.PermMedia
import androidx.compose.material.icons.filled.PersonAdd
import androidx.compose.material.icons.filled.Tag
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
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
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.core.content.FileProvider
import com.riento.bije.kit.coroutines.launchReporting
import com.riento.bije.kit.coroutines.suspendRunCatching
import com.riento.bije.kit.media.ImagePreparer
import com.riento.bije.kit.model.LeaderboardResponse
import com.riento.bije.kit.model.SettingsDto
import com.riento.bije.kit.model.Visibility
import com.riento.bije.kit.presentation.AiMemoryText
import com.riento.bije.kit.presentation.AvatarViewer
import com.riento.bije.kit.presentation.ConversationKind
import com.riento.bije.kit.presentation.DateLabels
import com.riento.bije.kit.presentation.MessageText
import com.riento.bije.kit.presentation.OthersStyles
import com.riento.bije.kit.presentation.SavePhotos
import com.riento.bije.kit.presentation.SharedItems
import com.riento.bije.kit.session.FeatureUnavailable
import com.riento.bije.kit.session.GroupAbout
import com.riento.bije.kit.session.LiveSession
import com.riento.bije.kit.session.UserFacingError
import com.riento.bije.kit.store.AgentsState
import com.riento.bije.kit.store.ConversationDetails
import com.riento.bije.kit.store.MemberRow
import com.riento.bije.kit.model.BijouDto
import com.riento.bije.kit.model.BijouStatus
import com.riento.bije.kit.presentation.BijouRules
import com.riento.bije.kit.store.observeBijou
import com.riento.bije.kit.store.MySettings
import com.riento.bije.kit.store.observeConversationDetails
import com.riento.bije.ui.bijoux.BijouInviteSheet
import com.riento.bije.kit.store.observeDirectory
import com.riento.bije.kit.store.observeQuickReactionsSupported
import com.riento.bije.kit.store.observeSettings
import com.riento.bije.kit.presentation.Blocking
import com.riento.bije.kit.store.UserRecord
import com.riento.bije.ui.safety.ConfirmBlockDialog
import androidx.compose.material.icons.filled.Block
import com.riento.bije.ui.MUTE_FOREVER
import com.riento.bije.ui.components.Avatar
import com.riento.bije.ui.components.AvatarKind
import com.riento.bije.ui.components.BackBar
import com.riento.bije.ui.components.NavRow
import com.riento.bije.ui.components.SectionFooter
import com.riento.bije.ui.components.SectionHeader
import com.riento.bije.ui.conversation.UserTag
import com.riento.bije.ui.conversation.EmojiPickerSheet
import com.riento.bije.ui.conversation.PhotoViewer
import com.riento.bije.ui.conversation.rememberAutoSavePermission
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.Sizes
import com.riento.bije.ui.theme.Spacing
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.time.Duration
import java.time.Instant

private fun muteLabel(details: ConversationDetails): String {
    val until = details.me?.mutedUntil
    if (!details.isMuted() || until == null) return "Non"
    if (until > Instant.now().plus(Duration.ofDays(365))) return "Toujours"
    return DateLabels.mutedUntil(until)
}

/** « Infos » of a conversation (iPhone `ConversationDetailsView`, spec 2026-10-20-conversation-settings-redesign-design.md):
 *  the header edited in place, the Silence · Classement · Ajouter tiles, the AI zone, the group zone, the members. */
@OptIn(ExperimentalFoundationApi::class, ExperimentalMaterial3Api::class)
@Composable
fun ConversationDetailsScreen(live: LiveSession, conversationId: String, onBack: () -> Unit, onQuickReactions: () -> Unit, onLeaderboard: () -> Unit,
                              onAiMemory: () -> Unit, onSharedMedia: () -> Unit, onLeft: () -> Unit,
                              onLeaderboardLoaded: (LeaderboardResponse) -> Unit = {}, onOpenBijou: (String) -> Unit = {},
                              onAllBijoux: (List<BijouDto>) -> Unit = {}) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val palette = Bije.palette
    val details by remember { live.store.observeConversationDetails(conversationId, live.me) }.collectAsStateWithLifecycle(null)
    val quickSupported by remember { live.store.observeQuickReactionsSupported() }.collectAsStateWithLifecycle(false)
    val settings by remember { live.store.observeSettings() }.collectAsStateWithLifecycle(MySettings())
    // #3: the people I blocked.
    val blocked = settings.values.blocked
    // Signaler and Bloquer only once the server knows them.
    val blocksAvailable = Blocking.isAvailable(settings)
    // « Bloquer <nom> ? »: the person waiting for the confirmation.
    var confirmBlock by remember { mutableStateOf<UserRecord?>(null) }
    val askStorage = rememberAutoSavePermission()
    var renaming by remember { mutableStateOf(false) }
    var editingNickname by remember { mutableStateOf(false) }
    var newTitle by remember { mutableStateOf("") }
    /** "description" or "aiInstructions": the group text being edited, one at a time. */
    var editingText by remember { mutableStateOf<String?>(null) }
    /** The agents switch just asked for (true = allowed), shown until the server's answer is synced. */
    var requestedAgents by remember { mutableStateOf<Boolean?>(null) }
    var savingAbout by remember { mutableStateOf(false) }
    var aboutDescription by remember { mutableStateOf("") }
    var aboutInstructions by remember { mutableStateOf("") }
    // What the editor opened with: only a field that changed is saved.
    var aboutWas by remember { mutableStateOf<Pair<String?, String?>>(null to null) }
    var confirmLeave by remember { mutableStateOf(false) }
    // The owner leaving while others remain picks the next owner first, then confirms.
    var choosingOwner by remember { mutableStateOf(false) }
    var leavingTo by remember { mutableStateOf<MemberRow?>(null) }
    var namingOwner by remember { mutableStateOf<MemberRow?>(null) }
    var confirmStepDown by remember { mutableStateOf(false) }
    var addingMember by remember { mutableStateOf(false) }
    var muteMenu by remember { mutableStateOf(false) }
    var autoSaveMenu by remember { mutableStateOf(false) }
    var roleMenu by remember { mutableStateOf(false) }
    var photoMenu by remember { mutableStateOf(false) }
    var pickingEmoji by remember { mutableStateOf(false) }
    var uploading by remember { mutableStateOf(false) }
    var savingVisibility by remember { mutableStateOf(false) }
    var askingBackfill by remember { mutableStateOf(false) }
    var confirmingMemoryOff by remember { mutableStateOf(false) }
    var savingMemory by remember { mutableStateOf(false) }
    var viewerMediaId by remember { mutableStateOf<String?>(null) }
    /** The server has no leaderboard: no « Classement » tile. */
    var leaderboardUnavailable by remember { mutableStateOf(false) }
    var seen by remember { mutableStateOf(false) }
    // The discussion of a Bijou (spec 2026-10-20-bijoux-design.md): its name, description, photo, visibility and new
    // members' role come from the Bijou; adding someone is inviting them to the Bijou, leaving is answering « Non »
    // (never for the owner), and the AI stays.
    val bijouId = details?.bijouId
    val bijou by remember(bijouId) { bijouId?.let { live.store.observeBijou(it) } ?: kotlinx.coroutines.flow.flowOf(null) }.collectAsStateWithLifecycle(null)
    LaunchedEffect(bijouId) { bijouId?.let { suspendRunCatching { live.bijoux.refresh(it) } } }
    var invitingToBijou by remember { mutableStateOf(false) }
    // The Bijoux born here (spec 2026-11-20-conversation-bijoux-design.md), any kind of conversation: hidden until some came.
    val bornBijoux = rememberConversationBijoux(live, conversationId)

    fun run(block: suspend () -> Unit) = scope.launchReporting({ Toast.makeText(context, UserFacingError.message(it), Toast.LENGTH_LONG).show() }) { block() }
    fun setGroupPhoto(uri: Uri) {
        uploading = true
        run {
            try {
                val jpeg = withContext(Dispatchers.Default) {
                    ImagePreparer.prepare(context.contentResolver.openInputStream(uri)!!.use { it.readBytes() }).jpeg
                }
                live.setGroupPhoto(conversationId, jpeg)
            } finally {
                uploading = false
            }
        }
    }
    fun setGroupEmoji(emoji: String) {
        uploading = true
        run {
            try {
                live.setGroupEmoji(conversationId, emoji)
            } finally {
                uploading = false
            }
        }
    }
    fun edit(d: ConversationDetails, field: String) {
        aboutDescription = d.conversation.description.orEmpty()
        aboutInstructions = d.conversation.aiInstructions.orEmpty()
        aboutWas = d.conversation.description to d.conversation.aiInstructions
        editingText = field
    }
    fun setPublic(isPublic: Boolean) {
        savingVisibility = true
        run {
            try {
                live.setVisibility(conversationId, if (isPublic) Visibility.PUBLIC else Visibility.PRIVATE)
            } finally {
                savingVisibility = false
            }
        }
    }
    fun setAiMemory(on: Boolean, backfill: Boolean) {
        savingMemory = true
        run {
            try {
                live.setAiMemory(conversationId, on, backfill)
            } finally {
                savingMemory = false
            }
        }
    }
    val library = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { it?.let(::setGroupPhoto) }
    var cameraUri by remember { mutableStateOf<Uri?>(null) }
    val camera = rememberLauncherForActivityResult(ActivityResultContracts.TakePicture()) { ok -> if (ok) cameraUri?.let(::setGroupPhoto) }

    // Left or removed: the conversation is gone, back to the list.
    LaunchedEffect(details) {
        if (details != null) seen = true else if (seen) onLeft()
    }
    LaunchedEffect(details?.isGroup) {
        if (details?.isGroup != true) return@LaunchedEffect
        try {
            onLeaderboardLoaded(live.leaderboard(conversationId))
        } catch (e: FeatureUnavailable) {
            leaderboardUnavailable = true
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: Exception) {
            // Offline: the tile stays, its page says so.
        }
    }

    Scaffold(topBar = { BackBar("Infos", onBack) }) { padding ->
        val d = details ?: return@Scaffold
        Column(Modifier.padding(padding).fillMaxSize().verticalScroll(rememberScrollState()).testTag("details")) {
            Column(Modifier.fillMaxWidth().padding(Spacing.l), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(Spacing.s)) {
                // « Toi »: my own photo.
                val person = if (d.isSelf) d.members.firstOrNull()?.user else d.members.firstOrNull { it.member.userId != live.me }?.user
                val photo = AvatarViewer.conversationMediaId(d.isGroup, d.avatarMediaId, person)
                Box(contentAlignment = Alignment.Center) {
                    // A group's admin gets the photo menu (see, take, choose, emoji, remove); anyone else opens the photo
                    // (an emoji opens nothing).
                    val tap = when {
                        d.canEditGroup -> Modifier.clickable { if (!uploading) photoMenu = true }.testTag("groupInfo.changePhoto")
                            .semantics { contentDescription = "Photo du groupe" }
                        photo != null -> Modifier.clickable { viewerMediaId = photo }
                        else -> Modifier
                    }
                    Box(tap) {
                        Avatar(if (d.isGroup) AvatarKind.Group else AvatarKind.Person(d.title), d.avatarMediaId, Sizes.profileAvatar, emoji = d.avatarEmoji)
                        if (d.canEditGroup) {
                            Box(
                                Modifier.align(Alignment.BottomEnd).size(26.dp).clip(CircleShape).background(palette.accent),
                                contentAlignment = Alignment.Center,
                            ) { Icon(Icons.Filled.PhotoCamera, null, Modifier.size(15.dp), tint = Color.White) }
                        }
                    }
                    if (uploading) CircularProgressIndicator()
                    DropdownMenu(photoMenu, { photoMenu = false }) {
                        if (photo != null) DropdownMenuItem({ Text("Voir la photo") }, { photoMenu = false; viewerMediaId = photo })
                        DropdownMenuItem({ Text("Prendre une photo") }, {
                            photoMenu = false
                            val file = File(context.cacheDir, "camera/group-${System.currentTimeMillis()}.jpg").apply { parentFile?.mkdirs() }
                            val uri = FileProvider.getUriForFile(context, "${context.packageName}.files", file)
                            cameraUri = uri
                            camera.launch(uri)
                        })
                        DropdownMenuItem({ Text("Choisir dans la photothèque") }, {
                            photoMenu = false
                            library.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
                        })
                        DropdownMenuItem({ Text("Choisir un emoji") }, { photoMenu = false; pickingEmoji = true }, Modifier.testTag("groupInfo.chooseEmoji"))
                        // Photo and emoji exclude each other: removing clears whichever the group has.
                        if (d.avatarMediaId != null || d.avatarEmoji != null) {
                            DropdownMenuItem({ Text(if (d.avatarEmoji != null) "Retirer l'emoji" else "Retirer la photo", color = palette.failure) }, {
                                photoMenu = false
                                run { live.removeGroupPicture(conversationId) }
                            }, Modifier.testTag("groupInfo.removePhoto"))
                        }
                    }
                    if (pickingEmoji) EmojiPickerSheet({ pickingEmoji = false; setGroupEmoji(it) }) { pickingEmoji = false }
                }
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(d.title, style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
                    if (d.canEditGroup) IconButton({ newTitle = d.title; renaming = true }, Modifier.testTag("groupInfo.rename").semantics { contentDescription = "Renommer le groupe" }) {
                        Icon(Icons.Filled.Edit, null, tint = palette.accent)
                    }
                }
                if (d.isGroup) {
                    Text("${d.kind.label} · ${MessageText.memberCount(d.members.size)}", color = palette.secondaryText)
                    val description = d.conversation.description
                    if (description != null) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text(description, Modifier.weight(1f, fill = false).testTag("groupInfo.description"), textAlign = TextAlign.Center)
                            if (d.canEditGroup) IconButton({ edit(d, "description") }, Modifier.testTag("info.editDescription").semantics { contentDescription = "Modifier la description" }) {
                                Icon(Icons.Filled.Edit, null, Modifier.size(18.dp), tint = palette.accent)
                            }
                        }
                    } else if (d.canEditGroup) {
                        TextButton({ edit(d, "description") }, Modifier.testTag("info.editDescription")) { Text("Ajouter une description") }
                    }
                }
                if (d.bijouId != null) {
                    Text(
                        "Le nom, la description et la photo viennent du Bijou.", style = MaterialTheme.typography.bodySmall,
                        color = palette.secondaryText, textAlign = TextAlign.Center, modifier = Modifier.testTag("groupInfo.bijouManaged"),
                    )
                }
                Row(Modifier.widthIn(max = 380.dp).fillMaxWidth().padding(top = Spacing.s), horizontalArrangement = Arrangement.spacedBy(Spacing.s)) {
                    Box(Modifier.weight(1f)) {
                        ActionTile(if (d.isMuted()) "En silence" else "Silence", if (d.isMuted()) Icons.Filled.NotificationsOff else Icons.Filled.Notifications,
                            "info.action.mute") { muteMenu = true }
                        DropdownMenu(muteMenu, { muteMenu = false }) {
                            fun mute(until: Instant?) { muteMenu = false; run { live.mute(conversationId, until) } }
                            DropdownMenuItem({ Text("Activées") }, { mute(null) })
                            DropdownMenuItem({ Text("Silence pendant 8 heures") }, { mute(Instant.now().plus(Duration.ofHours(8))) })
                            DropdownMenuItem({ Text("Silence pendant 1 semaine") }, { mute(Instant.now().plus(Duration.ofDays(7))) })
                            DropdownMenuItem({ Text("Toujours en silence") }, { mute(MUTE_FOREVER) })
                        }
                    }
                    if (d.isGroup && !leaderboardUnavailable) {
                        Box(Modifier.weight(1f)) { ActionTile("Classement", Icons.Filled.EmojiEvents, "info.action.leaderboard", onLeaderboard) }
                    }
                    // In a Bijou's discussion, « Inviter » follows the Bijou's invite rights (never a closed Bijou).
                    val current = bijou
                    if (d.bijouId != null) {
                        if (current != null && BijouRules.canInvite(current, live.me, live.bijoux.clock())) {
                            Box(Modifier.weight(1f)) { ActionTile("Inviter", Icons.Filled.PersonAdd, "info.action.add") { invitingToBijou = true } }
                        }
                    } else if (d.isGroup && d.amAdmin) {
                        Box(Modifier.weight(1f)) { ActionTile("Ajouter", Icons.Filled.PersonAdd, "info.action.add") { addingMember = true } }
                    }
                }
                if (d.isMuted()) Text("En silence : ${muteLabel(d)}", style = MaterialTheme.typography.bodySmall, color = palette.secondaryText)
            }
            d.bijouId?.let { id ->
                NavRow("Voir le Bijou", Icons.Filled.DateRange, tag = "details.openBijou") { onOpenBijou(id) }
            }

            SectionHeader("Médias")
            NavRow(SharedItems.TITLE, Icons.Filled.PermMedia, tag = "details.shared", onClick = onSharedMedia)
            // My own choice here, over the account's (private: the others never learn it). Hidden until the server
            // answered, and on a server older than settings.
            if (settings.supported) {
                val account = settings.values.autoSavePhotos
                val choice = SavePhotos.conversationChoice(settings.values, conversationId)
                Box {
                    NavRow(
                        SavePhotos.TITLE, Icons.Filled.Download, value = SavePhotos.choiceLabel(choice, account), chevron = false,
                        tag = "details.autoSave",
                    ) { autoSaveMenu = true }
                    DropdownMenu(autoSaveMenu, { autoSaveMenu = false }) {
                        fun pick(value: Boolean?) {
                            autoSaveMenu = false
                            if (value ?: account) askStorage()
                            if (value != choice) run { live.setConversationAutoSave(conversationId, value) }
                        }
                        DropdownMenuItem({ Text(SavePhotos.defaultLabel(account)) }, { pick(null) }, Modifier.testTag("details.autoSave.default"))
                        DropdownMenuItem({ Text(SavePhotos.ALWAYS) }, { pick(true) }, Modifier.testTag("details.autoSave.always"))
                        DropdownMenuItem({ Text(SavePhotos.NEVER) }, { pick(false) }, Modifier.testTag("details.autoSave.never"))
                    }
                }
            }

            ConversationBijouxSection(bornBijoux, live.bijoux.clock(), onOpenBijou) { bornBijoux?.let(onAllBijoux) }

            // IA: instructions, memory, external agents; hidden when there is nothing to show.
            // In a Bijou's discussion too: its organizers keep the AI instructions and memory ([ConversationDetails.canEditAi]).
            val instructions = d.isGroup && (d.conversation.aiInstructions != null || d.canEditAi)
            val memoryOn = d.conversation.aiMemoryEnabled
            val memory = d.isGroup && memoryOn != null && (d.canEditAi || memoryOn)
            val agents = d.agentsState
            if (instructions || memory || agents != null) {
                SectionHeader("IA")
                if (instructions) {
                    val text = d.conversation.aiInstructions
                    if (text != null) {
                        Row(Modifier.fillMaxWidth().padding(start = Spacing.l, end = Spacing.xs, top = Spacing.xs), verticalAlignment = Alignment.Top) {
                            Column(Modifier.weight(1f)) {
                                Text("Consigne de @ia", style = MaterialTheme.typography.labelMedium, color = palette.secondaryText)
                                Text(text, Modifier.testTag("groupInfo.aiInstructions"))
                            }
                            if (d.canEditAi) IconButton({ edit(d, "aiInstructions") }, Modifier.testTag("info.editAiInstructions").semantics { contentDescription = "Modifier la consigne" }) {
                                Icon(Icons.Filled.Edit, null, Modifier.size(18.dp), tint = palette.accent)
                            }
                        }
                    } else {
                        NavRow("Ajouter une consigne", Icons.Filled.AutoAwesome, color = palette.accent, chevron = false, tag = "info.editAiInstructions") { edit(d, "aiInstructions") }
                    }
                }
                if (memory) {
                    if (d.canEditAi) {
                        SwitchRow(AiMemoryText.TITLE, Icons.Filled.Psychology, memoryOn == true, "groupInfo.aiMemory", enabled = !savingMemory) { on ->
                            if (on) askingBackfill = true else confirmingMemoryOff = true
                        }
                    }
                    if (memoryOn == true) NavRow(AiMemoryText.ROW, tag = "groupInfo.aiMemory.open", onClick = onAiMemory)
                    if (d.canEditAi) SectionFooter(AiMemoryText.HELP)
                }
                if (agents != null) {
                    if (d.canSwitchAgents) {
                        SwitchRow(AgentsText.TITLE, Icons.Filled.Extension, requestedAgents ?: AgentsText.switchIsOn(agents), "info.agents", enabled = requestedAgents == null) { allowed ->
                            requestedAgents = allowed
                            run { try { live.setAgentsBlocked(conversationId, !allowed) } finally { requestedAgents = null } }
                        }
                    } else {
                        NavRow(AgentsText.TITLE, Icons.Filled.Extension, value = if (agents == AgentsState.Allowed) "Autorisés" else "Bloqués",
                            chevron = false, tag = "info.agents", enabled = false) {}
                    }
                    AgentsText.footer(agents, d.isGroup, d.canSwitchAgents, d.title, d.isSelf)?.let { SectionFooter(it) }
                }
            }

            // Groupe (or Conversation): public (owner), role of new members (admins), quick reactions, my
            // « Styles des autres » here (hidden until the server answered, and on a server older than it). A Bijou's
            // discussion keeps the styles row: it is my choice, not the group's.
            val newMemberRole = if (d.isGroup && d.amAdmin && d.bijouId == null) d.conversation.newMemberRole else null
            val styles = settings.takeIf { it.supported && it.values.supportsConversationChoices }?.values
            if (d.canChangeVisibility || newMemberRole != null || quickSupported || styles != null) {
                SectionHeader(if (d.isGroup) "Groupe" else "Conversation")
                if (d.canChangeVisibility) {
                    val isPublic = d.kind == ConversationKind.PublicGroup
                    SwitchRow("Groupe public", Icons.Filled.Tag, isPublic, "groupInfo.public", enabled = !savingVisibility) { setPublic(it) }
                    SectionFooter(ConversationKind.visibilityHelp(isPublic))
                }
                if (newMemberRole != null) {
                    Box {
                        NavRow(
                            "Rôle des nouveaux membres", Icons.Filled.AdminPanelSettings, value = if (newMemberRole == "admin") "Admin" else "Membre",
                            chevron = false, tag = "groupInfo.newMemberRole",
                        ) { roleMenu = true }
                        DropdownMenu(roleMenu, { roleMenu = false }) {
                            fun pick(role: String) {
                                roleMenu = false
                                if (role != newMemberRole) run { live.setNewMemberRole(conversationId, role) }
                            }
                            DropdownMenuItem({ Text("Admin") }, { pick("admin") }, Modifier.testTag("groupInfo.newMemberRole.admin"))
                            DropdownMenuItem({ Text("Membre") }, { pick("member") }, Modifier.testTag("groupInfo.newMemberRole.member"))
                        }
                    }
                    SectionFooter("Rôle donné aux personnes ajoutées au groupe. Les IA restent membres.")
                }
                if (quickSupported) NavRow("Réactions rapides", Icons.Filled.EmojiEmotions, tag = "info.quickReactions", onClick = onQuickReactions)
                if (styles != null) {
                    OthersStylesRow(styles, conversationId) { show -> run { live.setOthersStyles(conversationId, show) } }
                    SectionFooter(OthersStyles.FOOTER)
                }
            }

            // #3: the other person of a direct conversation can be blocked, and unblocked, here.
            if (blocksAvailable && !d.isGroup && !d.isSelf) d.members.firstOrNull { it.member.userId != live.me }?.user?.takeIf { Blocking.canBlock(it, live.me) }?.let { other ->
                Box(Modifier.padding(top = Spacing.xl))
                if (other.id in blocked) {
                    NavRow("${Blocking.UNBLOCK} ${other.displayName}", Icons.Filled.Block, color = palette.accent, chevron = false, tag = "details.unblock") {
                        run { live.unblock(other.id) }
                    }
                } else {
                    NavRow(Blocking.blockAction(other.displayName), Icons.Filled.Block, color = palette.failure, chevron = false, tag = "details.block") {
                        confirmBlock = other
                    }
                }
            }

            if (d.isGroup) {
                SectionHeader(MessageText.memberCount(d.members.size))
                // My own row first (#261): a tap edits my nickname and title in this group.
                d.members.sortedBy { if (it.id == live.me) 0 else 1 }.forEach { member ->
                    var menu by remember(member.id) { mutableStateOf(false) }
                    val userId = member.member.userId
                    val isMe = userId == live.me
                    val isOwner = d.isOwner(userId)
                    val isBot = member.user?.isBot == true
                    // Admins manage everyone but the owner; on their own row, they can only step down.
                    // The AI of a Bijou's discussion has nothing to offer: it can be neither promoted nor removed.
                    val adminMenu = d.amAdmin && !isOwner && !(isBot && d.bijouId != null)
                    // #3: anyone can block (or unblock) another person of the group.
                    val canBlockMember = blocksAvailable && Blocking.canBlock(member.user, live.me)
                    val hasMenu = adminMenu || canBlockMember
                    Box {
                        Row(
                            Modifier.fillMaxWidth().heightIn(min = Sizes.minTapTarget)
                                .combinedClickable(onClick = { if (isMe) editingNickname = true }, onLongClick = { if (hasMenu) menu = true })
                                .padding(horizontal = Spacing.l, vertical = Spacing.xs)
                                .testTag("groupInfo.member.$userId"),
                            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.m),
                        ) {
                            val photo = AvatarViewer.mediaId(member.user)
                            Box(if (photo != null) Modifier.clickable { viewerMediaId = photo } else Modifier) {
                                Avatar(member.user, 36.dp)
                                if (d.conversation.kingUserId == userId) Text("👑", Modifier.align(Alignment.TopCenter).padding(bottom = 26.dp), style = MaterialTheme.typography.labelSmall)
                            }
                            // Nickname first, `@real name · title` under it (#261); my row keeps my name. Wraps, never truncated.
                            val name = member.name
                            Column(Modifier.weight(1f)) {
                                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.xs)) {
                                    Text(if (isMe) "${member.displayName} (toi)" else name.primary, Modifier.weight(1f, fill = false))
                                    UserTag(member.user)
                                }
                                val subtitle = if (isMe) listOfNotNull(name.primary.takeIf { name.real != null }, name.title).joinToString(" · ").ifEmpty { null }
                                else name.memberSubtitle
                                when {
                                    subtitle != null -> Text(subtitle, style = MaterialTheme.typography.bodySmall, color = palette.secondaryText)
                                    isMe -> Text("Ajouter un surnom ou un titre", style = MaterialTheme.typography.bodySmall, color = palette.accent)
                                }
                            }
                            val role = when {
                                isOwner -> "Propriétaire"
                                member.member.isAdmin -> "Admin"
                                else -> null
                            }
                            if (role != null) Text(role, style = MaterialTheme.typography.labelMedium, color = palette.secondaryText)
                        }
                        DropdownMenu(menu, { menu = false }) {
                            fun act(block: suspend () -> Unit) { menu = false; run(block) }
                            if (canBlockMember) {
                                if (userId in blocked) {
                                    DropdownMenuItem({ Text("${Blocking.UNBLOCK} ${member.displayName}") }, { act { live.unblock(userId) } }, Modifier.testTag("groupInfo.unblock"))
                                } else {
                                    DropdownMenuItem({ Text(Blocking.blockAction(member.displayName), color = palette.failure) }, { menu = false; confirmBlock = member.user }, Modifier.testTag("groupInfo.block"))
                                }
                            }
                            if (!adminMenu) {
                                // Nothing more for a member who is not admin.
                            } else if (isMe) {
                                DropdownMenuItem({ Text("Ne plus être admin") }, { menu = false; confirmStepDown = true }, Modifier.testTag("groupInfo.stepDown"))
                            } else {
                                // The AI always stays a member.
                                if (!isBot) {
                                    if (member.member.isAdmin) {
                                        DropdownMenuItem({ Text("Retirer le rôle d'admin") }, { act { live.setMemberRole(conversationId, userId, "member") } }, Modifier.testTag("groupInfo.removeAdmin"))
                                    } else {
                                        DropdownMenuItem({ Text("Nommer admin") }, { act { live.setMemberRole(conversationId, userId, "admin") } }, Modifier.testTag("groupInfo.makeAdmin"))
                                    }
                                    if (d.amOwner && member.isPerson) {
                                        DropdownMenuItem({ Text("Nommer propriétaire") }, { menu = false; namingOwner = member }, Modifier.testTag("groupInfo.makeOwner"))
                                    }
                                }
                                // The AI stays in a Bijou's discussion (the server refuses: it could not be added back).
                                if (d.bijouId == null || !isBot) DropdownMenuItem(
                                    { Text(if (d.bijouId == null) "Retirer du groupe" else "Retirer du Bijou", color = palette.failure) },
                                    { act { live.removeMember(conversationId, userId) } },
                                    Modifier.testTag("groupInfo.removeMember"),
                                )
                            }
                        }
                    }
                }
                if (d.amAdmin) SectionFooter(if (blocksAvailable) "Appui long sur un membre pour changer son rôle, le retirer ou le bloquer." else "Appui long sur un membre pour changer son rôle ou le retirer.")
                else if (blocksAvailable) SectionFooter("Appui long sur un membre pour le bloquer.")
                if (d.bijouId != null) {
                    // Leaving is answering « Non »; the owner cannot leave.
                    if (bijou?.ownerId != live.me && d.conversation.ownerUserId != live.me) {
                        Box(Modifier.padding(top = Spacing.xl))
                        NavRow("Quitter la discussion", color = palette.failure, chevron = false, tag = "details.leave") { confirmLeave = true }
                    }
                } else {
                    Box(Modifier.padding(top = Spacing.xl))
                    NavRow("Quitter le groupe", color = palette.failure, chevron = false, tag = "details.leave") {
                        if (d.mustNameOwnerToLeave) choosingOwner = true else confirmLeave = true
                    }
                }
            }
            Box(Modifier.padding(bottom = Spacing.xl))
        }
    }

    if (editingNickname) details?.let { d ->
        NicknameDialog(
            d.title, d.me?.nickname, d.me?.title,
            onSave = { nickname, title -> live.setNickname(conversationId, nickname, title) },
        ) { editingNickname = false }
    }
    if (renaming) {
        AlertDialog(
            { renaming = false },
            confirmButton = {
                TextButton({
                    renaming = false
                    val title = newTitle.trim()
                    if (title.isNotEmpty()) run { live.rename(conversationId, title) }
                }) { Text("Renommer") }
            },
            dismissButton = { TextButton({ renaming = false }) { Text("Annuler") } },
            title = { Text("Renommer le groupe") },
            text = { OutlinedTextField(newTitle, { newTitle = it }, label = { Text("Nom du groupe") }, singleLine = true) },
        )
    }
    editingText?.let { field ->
        val isDescription = field == "description"
        val tooLong = if (isDescription) GroupAbout.length(aboutDescription) > GroupAbout.MAX_DESCRIPTION
        else GroupAbout.length(aboutInstructions) > GroupAbout.MAX_AI_INSTRUCTIONS
        AlertDialog(
            { editingText = null },
            confirmButton = {
                TextButton({
                    savingAbout = true
                    scope.launch {
                        suspendRunCatching { live.setGroupAbout(conversationId, aboutDescription, aboutInstructions, aboutWas.first, aboutWas.second) }
                            .onSuccess { editingText = null }
                            .onFailure { Toast.makeText(context, UserFacingError.message(it), Toast.LENGTH_LONG).show() }
                        savingAbout = false
                    }
                }, enabled = !tooLong && !savingAbout) { Text("Enregistrer") }
            },
            dismissButton = { TextButton({ editingText = null }) { Text("Annuler") } },
            title = { Text(if (isDescription) "Description" else "Consigne de @ia") },
            text = {
                Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(Spacing.s)) {
                    if (isDescription) {
                        AboutField(aboutDescription, { aboutDescription = it }, "Description", GroupAbout.MAX_DESCRIPTION, minLines = 3)
                        Text("À quoi sert ce groupe ? Tous les membres la voient, @ia aussi.",
                            style = MaterialTheme.typography.bodySmall, color = palette.secondaryText)
                    } else {
                        AboutField(aboutInstructions, { aboutInstructions = it }, "Consigne de @ia", GroupAbout.MAX_AI_INSTRUCTIONS, minLines = 5)
                        Text("@ia la lit avant chaque réponse dans ce groupe. Tous les membres la voient.",
                            style = MaterialTheme.typography.bodySmall, color = palette.secondaryText)
                    }
                }
            },
        )
    }
    if (askingBackfill) {
        AlertDialog(
            { askingBackfill = false },
            confirmButton = {
                TextButton({ askingBackfill = false; setAiMemory(true, true) }, Modifier.testTag("aiMemory.readHistory")) { Text(AiMemoryText.READ_HISTORY) }
            },
            dismissButton = {
                Row {
                    TextButton({ askingBackfill = false }) { Text(AiMemoryText.CANCEL) }
                    TextButton({ askingBackfill = false; setAiMemory(true, false) }, Modifier.testTag("aiMemory.startNow")) { Text(AiMemoryText.START_NOW) }
                }
            },
            title = { Text(AiMemoryText.BACKFILL_QUESTION) },
        )
    }
    if (confirmingMemoryOff) {
        AlertDialog(
            { confirmingMemoryOff = false },
            confirmButton = {
                TextButton({ confirmingMemoryOff = false; setAiMemory(false, false) }) { Text(AiMemoryText.DISABLE_CONFIRM, color = palette.failure) }
            },
            dismissButton = { TextButton({ confirmingMemoryOff = false }) { Text(AiMemoryText.CANCEL) } },
            title = { Text(AiMemoryText.DISABLE_MESSAGE) },
        )
    }
    if (confirmLeave) {
        val current = bijou
        val inBijou = details?.bijouId != null
        // An open Bijou: leaving answers « Non ». A closed (past or cancelled) one only lets the membership go: an
        // ordinary leave confirmation, no answer is mentioned.
        val answersNo = current != null && BijouRules.canRespond(current, live.bijoux.clock())
        AlertDialog(
            { confirmLeave = false },
            confirmButton = {
                TextButton({
                    confirmLeave = false
                    run {
                        if (answersNo && current != null) {
                            live.bijoux.respond(current, BijouStatus.DECLINED)
                            live.syncNow()
                        } else {
                            live.leave(conversationId)
                        }
                    }
                }) { Text(if (inBijou && answersNo) BijouRules.DECLINE_CONFIRM_BUTTON else "Quitter", color = palette.failure) }
            },
            dismissButton = { TextButton({ confirmLeave = false }) { Text("Annuler") } },
            title = { Text(if (inBijou) "Quitter la discussion ?" else "Quitter ce groupe ?") },
            text = if (inBijou && answersNo && current != null) ({
                Text(
                    if (BijouRules.declineNeedsConfirmation(current, live.me)) BijouRules.DECLINE_CONFIRMATION
                    else "Tu réponds « Non » au Bijou.",
                )
            }) else null,
        )
    }
    if (invitingToBijou) bijou?.let { b -> BijouInviteSheet(live, b) { invitingToBijou = false } }
    if (choosingOwner) {
        val candidates = details?.ownerCandidates.orEmpty()
        ModalBottomSheet({ choosingOwner = false }, Modifier.testTag("groupInfo.newOwner")) {
            Text("Nouveau propriétaire", Modifier.padding(horizontal = Spacing.l), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
            Text(
                "Avant de quitter le groupe, choisis qui en devient propriétaire.",
                Modifier.padding(horizontal = Spacing.l, vertical = Spacing.xs), color = palette.secondaryText,
            )
            Column(Modifier.verticalScroll(rememberScrollState()).padding(bottom = Spacing.xl)) {
                candidates.forEach { member ->
                    Row(
                        Modifier.fillMaxWidth().heightIn(min = Sizes.minTapTarget).clickable {
                            choosingOwner = false
                            leavingTo = member
                        }.padding(horizontal = Spacing.l, vertical = Spacing.xs).testTag("groupInfo.newOwner.${member.id}"),
                        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.m),
                    ) {
                        Avatar(member.user, 36.dp)
                        Text(member.displayName)
                    }
                }
            }
        }
    }
    leavingTo?.let { next ->
        AlertDialog(
            { leavingTo = null },
            confirmButton = {
                TextButton({ leavingTo = null; run { live.leaveAsOwner(conversationId, next.id) } }) { Text("Quitter", color = palette.failure) }
            },
            dismissButton = { TextButton({ leavingTo = null }) { Text("Annuler") } },
            title = { Text("Quitter le groupe ?") },
            text = { Text("${next.displayName} deviendra propriétaire du groupe.") },
        )
    }
    namingOwner?.let { next ->
        AlertDialog(
            { namingOwner = null },
            confirmButton = {
                TextButton({ namingOwner = null; run { live.transferOwner(conversationId, next.id) } }) { Text("Nommer propriétaire") }
            },
            dismissButton = { TextButton({ namingOwner = null }) { Text("Annuler") } },
            title = { Text("Nommer ${next.displayName} propriétaire ?") },
            text = { Text("${next.displayName} deviendra propriétaire du groupe. Tu resteras admin.") },
        )
    }
    confirmBlock?.let { user ->
        ConfirmBlockDialog(user.displayName, onConfirm = { run { live.block(user.id) } }) { confirmBlock = null }
    }
    if (confirmStepDown) {
        AlertDialog(
            { confirmStepDown = false },
            confirmButton = {
                TextButton({ confirmStepDown = false; run { live.setMemberRole(conversationId, live.me, "member") } }) { Text("Ne plus être admin") }
            },
            dismissButton = { TextButton({ confirmStepDown = false }) { Text("Annuler") } },
            title = { Text("Ne plus être admin ?") },
            text = { Text("Un autre admin pourra te nommer à nouveau.") },
        )
    }
    if (addingMember) {
        val directory by remember { live.store.observeDirectory(live.me) }.collectAsStateWithLifecycle(emptyList())
        LaunchedEffect(Unit) { suspendRunCatching { live.refreshDirectory() } }
        val memberIds = details?.members?.map { it.member.userId }?.toSet().orEmpty()
        ModalBottomSheet({ addingMember = false }) {
            Text("Ajouter un membre", Modifier.padding(horizontal = Spacing.l), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
            Column(Modifier.verticalScroll(rememberScrollState()).padding(bottom = Spacing.xl)) {
                directory.filter { it.id !in memberIds }.forEach { user ->
                    Row(
                        Modifier.fillMaxWidth().heightIn(min = Sizes.minTapTarget).clickable {
                            addingMember = false
                            scope.launch {
                                suspendRunCatching { live.addMember(conversationId, user.id) }.onFailure {
                                    Toast.makeText(context, Blocking.addRefusal(it) ?: UserFacingError.message(it), Toast.LENGTH_LONG).show()
                                }
                            }
                        }.padding(horizontal = Spacing.l, vertical = Spacing.xs),
                        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.m),
                    ) {
                        Avatar(user, 36.dp)
                        Text(user.displayName)
                        UserTag(user)
                    }
                }
            }
        }
    }
    viewerMediaId?.let { PhotoViewer(it, date = null) { viewerMediaId = null } }
}

/** « Styles des autres » here: the current choice under the title, a menu of the three ([onChoose] gets null for the first). */
@Composable
internal fun OthersStylesRow(settings: SettingsDto, conversationId: String, onChoose: (Boolean?) -> Unit) {
    var menu by remember { mutableStateOf(false) }
    val general = settings.showOthersStyles
    val current = OthersStyles.choice(settings, conversationId)
    Box {
        NavRow(
            OthersStyles.ROW, Icons.Filled.Palette, chevron = false, tag = "details.othersStyles",
            subtitle = OthersStyles.label(current, general),
        ) { menu = true }
        DropdownMenu(menu, { menu = false }) {
            OthersStyles.Choice.entries.forEach { choice ->
                DropdownMenuItem(
                    { Text(OthersStyles.label(choice, general)) },
                    {
                        menu = false
                        if (choice != current) onChoose(choice.show)
                    },
                    Modifier.testTag("details.othersStyles.${choice.tag}"),
                    trailingIcon = if (choice == current) ({ Icon(Icons.Filled.Check, null) }) else null,
                )
            }
        }
    }
}

/** One of the Silence · Classement · Ajouter tiles under the header. */
@Composable
private fun ActionTile(label: String, icon: ImageVector, tag: String, onClick: () -> Unit) = Column(
    Modifier.fillMaxWidth().heightIn(min = 58.dp).clip(RoundedCornerShape(12.dp)).background(MaterialTheme.colorScheme.surfaceVariant)
        .clickable(onClick = onClick).padding(vertical = Spacing.s).testTag(tag),
    horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(Spacing.xs, Alignment.CenterVertically),
) {
    Icon(icon, null, tint = Bije.palette.accent)
    Text(label, style = MaterialTheme.typography.labelMedium, color = Bije.palette.accent)
}

/** A row with an icon, a title and a switch. */
@Composable
private fun SwitchRow(title: String, icon: ImageVector, checked: Boolean, tag: String, enabled: Boolean = true, onChange: (Boolean) -> Unit) = Row(
    Modifier.fillMaxWidth().heightIn(min = Sizes.minTapTarget).padding(horizontal = Spacing.l),
    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.m),
) {
    Icon(icon, null, tint = Bije.palette.accent)
    Text(title, Modifier.weight(1f))
    Switch(checked, onChange, Modifier.testTag(tag), enabled = enabled)
}

@Composable
private fun AboutField(value: String, onChange: (String) -> Unit, label: String, max: Int, minLines: Int) {
    val n = GroupAbout.length(value)
    OutlinedTextField(
        value, onChange, Modifier.fillMaxWidth(), label = { Text(label) }, minLines = minLines, isError = n > max,
        supportingText = { Text("%,d/%,d".format(java.util.Locale.FRANCE, n, max), Modifier.fillMaxWidth(), textAlign = TextAlign.End) },
    )
}
