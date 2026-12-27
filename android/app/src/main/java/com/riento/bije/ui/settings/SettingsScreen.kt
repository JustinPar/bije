package com.riento.bije.ui.settings

import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Logout
import androidx.compose.material.icons.filled.Alarm
import androidx.compose.material.icons.filled.BarChart
import androidx.compose.material.icons.filled.DeleteForever
import androidx.compose.material.icons.filled.EmojiEmotions
import androidx.compose.material.icons.filled.Palette
import androidx.compose.material.icons.filled.PersonAdd
import androidx.compose.material.icons.filled.PrivacyTip
import androidx.compose.material.icons.filled.SupportAgent
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.MaterialTheme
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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import com.riento.bije.kit.coroutines.suspendRunCatching
import com.riento.bije.kit.presentation.Blocking
import com.riento.bije.kit.presentation.Terms
import androidx.compose.material.icons.filled.Block
import androidx.compose.material.icons.filled.Gavel
import com.riento.bije.kit.media.ImagePreparer
import com.riento.bije.kit.model.DeviceDto
import com.riento.bije.kit.presentation.DateLabels
import com.riento.bije.kit.presentation.Invites
import com.riento.bije.kit.presentation.SavePhotos
import com.riento.bije.kit.session.AppConfig
import com.riento.bije.kit.session.LiveSession
import com.riento.bije.kit.session.OnboardingValidation
import com.riento.bije.kit.session.UserFacingError
import com.riento.bije.kit.store.MySettings
import com.riento.bije.kit.store.observeQuickReactionsSupported
import com.riento.bije.kit.store.observeSettings
import com.riento.bije.kit.store.observeUser
import com.riento.bije.ui.components.Avatar
import com.riento.bije.ui.components.BackBar
import com.riento.bije.ui.components.NavRow
import com.riento.bije.ui.components.SectionFooter
import com.riento.bije.ui.components.SectionHeader
import com.riento.bije.ui.conversation.rememberAutoSavePermission
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.Sizes
import com.riento.bije.ui.theme.Spacing
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** « Réglages » (iPhone `SettingsView`): profile, my messages, devices, server, help pages, logout, account deletion. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun SettingsScreen(
    live: LiveSession,
    /** null in the tab bar: no back arrow. */
    onBack: (() -> Unit)?,
    onMessageStyle: () -> Unit,
    onQuickReactions: () -> Unit,
    onMyStats: () -> Unit,
    onLogout: suspend () -> Unit,
    onDeleteAccount: () -> Unit,
    onCalendarFeed: () -> Unit = {},
    /** « Mes rappels » (#285): my pending reminders. */
    onReminders: () -> Unit = {},
    /** « Personnes bloquées » (#3). */
    onBlockedPeople: () -> Unit = {},
    /** « Inviter quelqu'un » (spec 2026-12-27-one-click-server-design.md). */
    onInvite: () -> Unit = {},
    /** Multi-server: the title (the server's name for one account among several). */
    title: String = "Réglages",
    /** « Se déconnecter », or « Se déconnecter de <nom> » with several accounts. */
    logoutLabel: String = "Se déconnecter",
    /** Under the « Serveur » section: « Mon serveur », « Sur cet appareil », « Ajouter un serveur »… */
    serverContent: @Composable androidx.compose.foundation.layout.ColumnScope.() -> Unit = {},
    /** « L'app » (rule 12): what lives only on this phone, for every server. */
    appContent: @Composable androidx.compose.foundation.layout.ColumnScope.() -> Unit = {},
) {
    val context = LocalContext.current
    val uriHandler = LocalUriHandler.current
    val scope = rememberCoroutineScope()
    val palette = Bije.palette
    val me by remember { live.store.observeUser(live.me) }.collectAsStateWithLifecycle(null)
    val quickSupported by remember { live.store.observeQuickReactionsSupported() }.collectAsStateWithLifecycle(false)
    val settings by remember { live.store.observeSettings() }.collectAsStateWithLifecycle(MySettings())
    val askStorage = rememberAutoSavePermission()
    var name by remember { mutableStateOf("") }
    var devices by remember { mutableStateOf<List<DeviceDto>>(emptyList()) }
    var confirmLogout by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }

    fun perform(block: suspend () -> Unit) {
        busy = true
        scope.launch {
            suspendRunCatching { block() }.onFailure { Toast.makeText(context, UserFacingError.message(it), Toast.LENGTH_LONG).show() }
            busy = false
        }
    }
    // Written at once by the session; a refused change comes back with an error.
    fun setAutoSave(on: Boolean) {
        if (on) askStorage()
        scope.launch {
            suspendRunCatching { live.updateSettings(autoSavePhotos = on) }
                .onFailure { Toast.makeText(context, UserFacingError.message(it), Toast.LENGTH_LONG).show() }
        }
    }
    // « Enregistrer aussi les vidéos (en Wi-Fi) » (#358), like the photos' switch.
    fun setAutoSaveVideos(on: Boolean) {
        if (on) askStorage()
        scope.launch {
            suspendRunCatching { live.updateSettings(autoSaveVideos = on) }
                .onFailure { Toast.makeText(context, UserFacingError.message(it), Toast.LENGTH_LONG).show() }
        }
    }
    LaunchedEffect(me?.displayName) { if (name.isEmpty()) name = me?.displayName ?: "" }
    LaunchedEffect(Unit) { devices = suspendRunCatching { live.devices() }.getOrDefault(emptyList()) }
    val avatarPicker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri != null) perform {
            val jpeg = withContext(Dispatchers.Default) {
                ImagePreparer.prepare(context.contentResolver.openInputStream(uri)!!.use { it.readBytes() }).jpeg
            }
            live.setAvatar(jpeg)
        }
    }
    fun saveName() {
        val trimmed = name.trim()
        OnboardingValidation.displayNameError(trimmed)?.let {
            Toast.makeText(context, it, Toast.LENGTH_LONG).show()
            return
        }
        perform { live.updateDisplayName(trimmed) }
    }

    Scaffold(topBar = { if (onBack != null) BackBar(title, onBack) else TabBar(title) }) { padding ->
        Column(Modifier.padding(padding).fillMaxSize().verticalScroll(rememberScrollState()).testTag("settings")) {
            SectionHeader("Profil")
            Row(Modifier.padding(horizontal = Spacing.l), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.l)) {
                Avatar(me, Sizes.profileAvatar)
                Column {
                    TextButton({ avatarPicker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)) }, enabled = !busy) {
                        Text("Changer la photo", color = palette.accent)
                    }
                    if (me?.avatarMediaId != null) TextButton({ perform { live.removeAvatar() } }, enabled = !busy) {
                        Text("Retirer la photo", color = palette.failure)
                    }
                }
            }
            OutlinedTextField(
                name, { name = it }, Modifier.fillMaxWidth().padding(horizontal = Spacing.l, vertical = Spacing.s).testTag("settings.name"),
                label = { Text("Ton nom") }, singleLine = true,
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done), keyboardActions = KeyboardActions(onDone = { saveName() }),
            )
            if (name.isNotEmpty() && name.trim() != (me?.displayName ?: "")) {
                TextButton(::saveName, Modifier.padding(horizontal = Spacing.s), enabled = !busy) { Text("Enregistrer le nom", color = palette.accent) }
            }

            SectionHeader("Mes messages")
            NavRow("Style de mes bulles", Icons.Filled.Palette, tag = "settings.messageStyle", onClick = onMessageStyle)
            if (quickSupported) NavRow("Mes réactions rapides", Icons.Filled.EmojiEmotions, tag = "settings.quickReactions", onClick = onQuickReactions)
            NavRow("Mes stats", Icons.Filled.BarChart, tag = "settings.myStats", onClick = onMyStats)
            NavRow("Mes rappels", Icons.Filled.Alarm, tag = "settings.reminders", onClick = onReminders)

            SectionHeader("Bijoux")
            CalendarFeedRow(onCalendarFeed)
            SectionFooter(CalendarFeedTexts.HELP)
            // The account's choice, off by default; each conversation can override it in its info. Phones only
            // (spec 2026-10-20-media-links-files-design.md); hidden until the server answered, and on an older one.
            if (settings.supported) {
                SectionHeader("Photos")
                Row(
                    Modifier.fillMaxWidth().toggleable(settings.values.autoSavePhotos, role = Role.Switch, onValueChange = ::setAutoSave)
                        .padding(horizontal = Spacing.l, vertical = Spacing.m).testTag("settings.autoSavePhotos"),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(SavePhotos.TITLE, Modifier.weight(1f))
                    Switch(settings.values.autoSavePhotos, onCheckedChange = null)
                }
                // Under the photos' (#358): where photos save themselves (account or conversation), videos too, on the Wi-Fi.
                Row(
                    Modifier.fillMaxWidth().toggleable(settings.values.autoSaveVideos, role = Role.Switch, onValueChange = ::setAutoSaveVideos)
                        .padding(horizontal = Spacing.l, vertical = Spacing.m).testTag("settings.autoSaveVideos"),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(SavePhotos.VIDEOS_TITLE, Modifier.weight(1f))
                    Switch(settings.values.autoSaveVideos, onCheckedChange = null)
                }
                SectionFooter(SavePhotos.HELP)
            }

            SectionHeader("Appareils")
            devices.forEach { device ->
                var menu by remember(device.id) { mutableStateOf(false) }
                Box {
                    Column(Modifier.fillMaxWidth().combinedClickable(onClick = {}, onLongClick = { menu = true }).padding(horizontal = Spacing.l, vertical = Spacing.s)) {
                        Row {
                            Text(device.name ?: "Appareil sans nom")
                            if (device.current) Text(" · cet appareil", color = palette.secondaryText)
                        }
                        Text(
                            "Vu ${DateLabels.listTimestamp(device.lastSeenAt)} · push ${if (device.hasPush) "activé" else "désactivé"}",
                            style = MaterialTheme.typography.bodySmall, color = palette.secondaryText,
                        )
                    }
                    DropdownMenu(menu, { menu = false }) {
                        DropdownMenuItem({ Text("Révoquer", color = palette.failure) }, {
                            menu = false
                            perform {
                                live.revoke(device)
                                devices = live.devices()
                            }
                        })
                    }
                }
            }
            SectionFooter("Appui long sur un appareil pour le déconnecter.")

            // #3: shown once the server answered, and knows blocks.
            if (Blocking.isAvailable(settings)) {
                SectionHeader("Sécurité")
                NavRow(
                    Blocking.BLOCKED_PEOPLE, Icons.Filled.Block, value = settings.values.blocked.size.takeIf { it > 0 }?.toString(),
                    tag = "settings.blockedPeople", onClick = onBlockedPeople,
                )
            }

            SectionHeader("Serveur")
            Text(live.serverUrl, Modifier.padding(horizontal = Spacing.l), color = palette.secondaryText)
            NavRow(Invites.TITLE, Icons.Filled.PersonAdd, tag = "settings.invite", onClick = onInvite)
            serverContent()

            // Pages the server publishes (#88), opened in the browser.
            SectionHeader("Aide")
            NavRow("Confidentialité", Icons.Filled.PrivacyTip, tag = "settings.privacy") {
                runCatching { uriHandler.openUri(AppConfig.privacyUrl(live.serverUrl)) }
            }
            NavRow(Terms.TITLE, Icons.Filled.Gavel, tag = "settings.terms") {
                runCatching { uriHandler.openUri(AppConfig.termsUrl(live.serverUrl)) }
            }
            NavRow("Assistance", Icons.Filled.SupportAgent, tag = "settings.support") {
                runCatching { uriHandler.openUri(AppConfig.supportUrl(live.serverUrl)) }
            }

            appContent()

            Spacer24()
            NavRow(logoutLabel, Icons.AutoMirrored.Filled.Logout, color = palette.failure, chevron = false, tag = "settings.logout") { confirmLogout = true }
            NavRow("Supprimer mon compte", Icons.Filled.DeleteForever, color = palette.failure, tag = "settings.deleteAccount", onClick = onDeleteAccount)
            Spacer24()
        }
    }
    if (confirmLogout) {
        AlertDialog(
            { confirmLogout = false },
            confirmButton = { TextButton({ confirmLogout = false; scope.launch { onLogout() } }) { Text("Se déconnecter", color = palette.failure) } },
            dismissButton = { TextButton({ confirmLogout = false }) { Text("Annuler") } },
            title = { Text(if (logoutLabel == "Se déconnecter") "Se déconnecter de Bije ?" else "$logoutLabel ?") },
            text = { Text("Les messages en cache sur ce téléphone seront effacés.") },
        )
    }
}

@Composable
private fun Spacer24() = Box(Modifier.padding(top = Spacing.xl))

/** The title bar of a tab (no back arrow). */
@OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
@Composable
private fun TabBar(title: String) = androidx.compose.material3.TopAppBar(
    title = { Text(title, fontWeight = androidx.compose.ui.text.font.FontWeight.Bold) },
)
