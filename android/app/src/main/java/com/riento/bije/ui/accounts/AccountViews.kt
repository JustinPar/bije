package com.riento.bije.ui.accounts

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Notifications
import androidx.compose.material3.Button
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.riento.bije.kit.accounts.Account
import com.riento.bije.kit.accounts.Accounts
import com.riento.bije.kit.accounts.ServerBadge
import com.riento.bije.kit.accounts.ServerBadges
import com.riento.bije.kit.accounts.ServerPalette
import com.riento.bije.kit.coroutines.suspendRunCatching
import com.riento.bije.kit.model.ServerInfoDto
import com.riento.bije.kit.presentation.Terms
import com.riento.bije.kit.session.AppConfig
import com.riento.bije.kit.session.OnboardingValidation
import com.riento.bije.kit.session.UserFacingError
import com.riento.bije.ui.components.NavRow
import com.riento.bije.ui.components.SectionFooter
import com.riento.bije.ui.components.SectionHeader
import com.riento.bije.ui.components.ServerBadgeView
import com.riento.bije.ui.components.badgeColor
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.Spacing
import kotlinx.coroutines.launch

/** Texts of the multi-server screens (spec 2026-12-27-multi-server-design.md). */
object AccountTexts {
    const val PICKER_TITLE = "Sur quel serveur ?"
    const val PICKER_FOOTER = "Le groupe et ses messages resteront sur ce serveur."
    const val LAST_USED = "DERNIER UTILISÉ"
    const val ACCOUNTS = "Comptes"
    const val ADD_SERVER = "Ajouter un serveur"
    const val ON_THIS_DEVICE = "Sur cet appareil"
    const val RESET_APPEARANCE = "Rétablir l'apparence du serveur"
    const val MY_SERVER = "Mon serveur"
    const val MY_SERVER_FOOTER = "Ces réglages sont visibles par tous ses membres."
    const val JOIN = "Rejoindre"
    const val OTHERS_STAY = "Tes autres serveurs restent connectés."
    const val NO_COLOR = "Aucune"
    const val APP = "L'app"
    const val PHONE_NOTIFICATIONS = "Notifications du téléphone"
    const val APP_FOOTER = "Ces réglages valent pour tous tes serveurs, sur ce téléphone seulement."
    const val ASK_AI_PICK = "Pour demander à l'IA, choisis un serveur :"

    fun me(account: Account): String = "Moi : ${account.myName ?: "?"} · ${account.host}"
    fun joinTitle(name: String) = "Rejoindre $name"
    fun invitedBy(name: String?, host: String) = if (!name.isNullOrBlank()) "$name t'invite sur ce serveur Bije." else host
    fun termsOn(name: String) = "Sur $name"
    fun alreadyThere(name: String) = "Tu as déjà un compte sur $name"
    fun logout(name: String) = "Se déconnecter de $name"
}

/**
 * « Sur quel serveur ? » (multi-server): a new conversation, group or Bijou with the « Tous » filter. The last used
 * account first, marked « DERNIER UTILISÉ ».
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ServerPickerSheet(accounts: List<Account>, badges: Map<String, ServerBadge>, onPick: (String) -> Unit, onDismiss: () -> Unit) {
    ModalBottomSheet(onDismiss, Modifier.testTag("serverPicker")) {
        Column(Modifier.navigationBarsPadding().padding(bottom = Spacing.l)) {
            Text(AccountTexts.PICKER_TITLE, Modifier.padding(horizontal = Spacing.l, vertical = Spacing.s), style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
            Accounts.pickerOrder(accounts).forEachIndexed { index, account ->
                val badge = badges[account.id] ?: return@forEachIndexed
                Row(
                    Modifier.fillMaxWidth().clickable { onPick(account.id) }.padding(horizontal = Spacing.l, vertical = Spacing.m)
                        .testTag("serverPicker.${account.id}"),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.m),
                ) {
                    ServerBadgeView(badge, 36.dp)
                    Column(Modifier.weight(1f)) {
                        Text(badge.name, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Text(account.host, style = MaterialTheme.typography.bodySmall, color = Bije.palette.secondaryText)
                    }
                    if (index == 0 && account.lastUsedAt > 0) {
                        Text(AccountTexts.LAST_USED, style = MaterialTheme.typography.labelSmall, color = Bije.palette.primary, fontWeight = FontWeight.Bold)
                    }
                }
            }
            SectionFooter(AccountTexts.PICKER_FOOTER)
        }
    }
}

/**
 * « Rejoindre <nom> » (multi-server): an invitation of a server I have no account on yet. Its badge and name, who
 * invites (or its address), name, password, the terms of THIS server, « Rejoindre ».
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun JoinServerSheet(
    server: String, info: ServerInfoDto?, inviter: String?, onJoin: suspend (name: String, password: String) -> Unit, onDismiss: () -> Unit,
) {
    val uriHandler = LocalUriHandler.current
    val scope = rememberCoroutineScope()
    val badge = ServerBadges.resolve(listOf(Account("join", server, "", 0, server = info))).getValue("join")
    var name by rememberSaveable { mutableStateOf("") }
    var password by rememberSaveable { mutableStateOf("") }
    var accepted by rememberSaveable { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val valid = accepted && name.isNotBlank() && OnboardingValidation.passwordError(password) == null
    ModalBottomSheet(onDismiss, Modifier.testTag("join")) {
        Column(Modifier.navigationBarsPadding().verticalScroll(rememberScrollState()).padding(Spacing.l), verticalArrangement = Arrangement.spacedBy(Spacing.s)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.m)) {
                ServerBadgeView(badge, 48.dp)
                Column {
                    Text(AccountTexts.joinTitle(badge.name), style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold, modifier = Modifier.testTag("join.title"))
                    Text(AccountTexts.invitedBy(inviter, Accounts.host(server)), color = Bije.palette.secondaryText, modifier = Modifier.testTag("join.inviter"))
                }
            }
            OutlinedTextField(name, { name = it }, Modifier.fillMaxWidth().testTag("join.name"), label = { Text("Ton nom") }, singleLine = true)
            OutlinedTextField(
                password, { password = it }, Modifier.fillMaxWidth().testTag("join.password"), label = { Text("Mot de passe") }, singleLine = true,
                visualTransformation = PasswordVisualTransformation(), keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password),
            )
            Row(verticalAlignment = Alignment.CenterVertically) {
                Checkbox(accepted, { accepted = it }, Modifier.testTag("join.terms"))
                Text("J'accepte les ", Modifier.clickable { accepted = !accepted })
                Text(
                    Terms.TITLE.lowercase(), color = Bije.palette.accent,
                    modifier = Modifier.clickable { runCatching { uriHandler.openUri(AppConfig.termsUrl(server)) } },
                )
            }
            error?.let { Text(it, color = Bije.palette.failure, modifier = Modifier.testTag("join.error")) }
            Button(
                {
                    busy = true
                    error = null
                    scope.launch {
                        suspendRunCatching { onJoin(name.trim(), password) }.onFailure { error = UserFacingError.message(it) }
                        busy = false
                    }
                },
                Modifier.fillMaxWidth().testTag("join.submit"), enabled = valid && !busy,
            ) {
                if (busy) CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp) else Text(AccountTexts.JOIN)
            }
            Text(AccountTexts.OTHERS_STAY, style = MaterialTheme.typography.bodySmall, color = Bije.palette.secondaryText)
        }
    }
}

/** A row of « Comptes »: badge, server name, « Moi : <nom> · <adresse> », unread conversations. */
@Composable
fun AccountRow(account: Account, badge: ServerBadge, unread: Int, onClick: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().clickable(onClick = onClick).padding(horizontal = Spacing.l, vertical = Spacing.s).testTag("account.${account.id}"),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.m),
    ) {
        ServerBadgeView(badge, 40.dp)
        Column(Modifier.weight(1f)) {
            Text(badge.name, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(AccountTexts.me(account), style = MaterialTheme.typography.bodySmall, color = Bije.palette.secondaryText, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        if (unread > 0) com.riento.bije.ui.list.UnreadBadge(unread.toLong())
    }
}

/** The Settings tab with two accounts or more: « Comptes », then « Ajouter un serveur ». */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AccountsSettingsScreen(
    accounts: List<Account>, badges: Map<String, ServerBadge>, unread: Map<String, Int>, onOpen: (String) -> Unit, onAdd: () -> Unit,
) {
    Scaffold(topBar = { TopAppBar(title = { Text("Réglages", fontWeight = FontWeight.Bold) }) }) { padding ->
        Column(Modifier.padding(padding).fillMaxSize().verticalScroll(rememberScrollState()).testTag("settings.accounts")) {
            SectionHeader(AccountTexts.ACCOUNTS)
            accounts.forEach { account ->
                badges[account.id]?.let { AccountRow(account, it, unread[account.id] ?: 0) { onOpen(account.id) } }
            }
            AddServerRow(onAdd)
            if (accounts.size >= Accounts.LIMIT) SectionFooter("${Accounts.LIMIT} serveurs au plus.")
            AppSection()
        }
    }
}

@Composable
fun AddServerRow(onAdd: () -> Unit) = NavRow(AccountTexts.ADD_SERVER, Icons.Filled.Add, tag = "settings.addServer", onClick = onAdd)

/**
 * The 8 colours of the palette, the chosen one checked, each named for screen readers (« Bleu »…, rule 9). [noneColor]:
 * « Aucune » first (« Mon serveur »: no colour, the one drawn from the address applies), drawn in that colour.
 */
@OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
@Composable
fun PaletteRow(selected: String?, noneColor: String? = null, onSelect: (String?) -> Unit) {
    androidx.compose.foundation.layout.FlowRow(
        Modifier.fillMaxWidth().padding(horizontal = Spacing.l, vertical = Spacing.s),
        horizontalArrangement = Arrangement.spacedBy(Spacing.s), verticalArrangement = Arrangement.spacedBy(Spacing.s),
    ) {
        if (noneColor != null) {
            val isSelected = selected == null
            androidx.compose.foundation.layout.Box(
                Modifier.size(32.dp).background(badgeColor(noneColor).copy(alpha = 0.35f), CircleShape).clickable { onSelect(null) }
                    .semantics { contentDescription = AccountTexts.NO_COLOR + if (isSelected) ", choisie" else "" }.testTag("palette.none"),
                contentAlignment = Alignment.Center,
            ) {
                if (isSelected) Icon(Icons.Filled.Check, null, tint = androidx.compose.ui.graphics.Color.White)
                else Text("–", color = androidx.compose.ui.graphics.Color.White, fontWeight = FontWeight.Bold)
            }
        }
        ServerPalette.COLORS.forEach { color ->
            val isSelected = selected?.lowercase() == color
            val name = ServerPalette.name(color) ?: color
            androidx.compose.foundation.layout.Box(
                Modifier.size(32.dp).background(badgeColor(color), CircleShape).clickable { onSelect(color) }
                    .semantics { contentDescription = name + if (isSelected) ", choisie" else "" }.testTag("palette.$color"),
                contentAlignment = Alignment.Center,
            ) {
                if (isSelected) Icon(Icons.Filled.Check, null, tint = androidx.compose.ui.graphics.Color.White)
            }
        }
    }
}

/**
 * « L'app » (rule 12): what lives only on this phone, the same for every server: the phone's notification settings.
 * The settings saved on a server stay in each account's settings.
 */
@Composable
fun AppSection() {
    val context = androidx.compose.ui.platform.LocalContext.current
    SectionHeader(AccountTexts.APP)
    NavRow(AccountTexts.PHONE_NOTIFICATIONS, Icons.Filled.Notifications, tag = "settings.app.notifications") {
        val intent = android.content.Intent(android.provider.Settings.ACTION_APP_NOTIFICATION_SETTINGS)
            .putExtra(android.provider.Settings.EXTRA_APP_PACKAGE, context.packageName)
        runCatching { context.startActivity(intent) }
    }
    SectionFooter(AccountTexts.APP_FOOTER)
}

/**
 * « Sur cet appareil » of an account's settings: my short name, colour and image for this server, never sent.
 * « Rétablir l'apparence du serveur » forgets them.
 */
@Composable
fun ColumnScope.OnThisDeviceSection(
    account: Account, badge: ServerBadge, onShortName: (String?) -> Unit, onColor: (String?) -> Unit,
    onPickImage: () -> Unit, onRemoveImage: () -> Unit, onReset: () -> Unit,
) {
    SectionHeader(AccountTexts.ON_THIS_DEVICE)
    Row(Modifier.padding(horizontal = Spacing.l), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.m)) {
        ServerBadgeView(badge, 48.dp)
        Column {
            TextButton(onPickImage, Modifier.testTag("device.image")) { Text("Choisir une image", color = Bije.palette.accent) }
            if (account.local.imagePath != null) TextButton(onRemoveImage) { Text("Retirer l'image", color = Bije.palette.failure) }
        }
    }
    var short by remember(account.id, account.local.shortName) { mutableStateOf(account.local.shortName ?: "") }
    OutlinedTextField(
        short, { if (it.length <= 12) short = it },
        Modifier.fillMaxWidth().padding(horizontal = Spacing.l, vertical = Spacing.xs).testTag("device.shortName"),
        label = { Text("Nom court") }, placeholder = { Text(account.server?.shortName ?: badge.shortName) }, singleLine = true,
    )
    if (short.trim() != (account.local.shortName ?: "")) {
        TextButton({ onShortName(short.trim().ifEmpty { null }) }, Modifier.padding(horizontal = Spacing.s)) { Text("Enregistrer le nom court", color = Bije.palette.accent) }
    }
    PaletteRow(account.local.color ?: badge.color, onSelect = onColor)
    if (!account.local.isEmpty) NavRow(AccountTexts.RESET_APPEARANCE, tag = "device.reset", chevron = false, onClick = onReset)
    SectionFooter("Seulement sur ce téléphone : rien n'est envoyé au serveur.")
}

/**
 * « Mon serveur » (the server's administrator): logo, name, short name, colour among the 8, and how its members see
 * the badge. Saved by `PATCH /server/info`, the logo by `POST /media` then `PUT /server/icon`.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun MyServerScreen(
    serverUrl: String, info: ServerInfoDto?, onBack: () -> Unit, onPickLogo: () -> Unit, onRemoveLogo: suspend () -> Unit,
    onSave: suspend (name: String, shortName: String, color: String?) -> Unit,
) {
    val scope = rememberCoroutineScope()
    var name by remember(info?.name) { mutableStateOf(info?.name ?: "") }
    var short by remember(info?.shortName) { mutableStateOf(info?.shortName ?: "") }
    var color by remember(info?.color) { mutableStateOf(info?.color) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val preview = ServerBadges.resolve(listOf(Account("preview", serverUrl, "", 0, server = ServerInfoDto(name.ifBlank { "?" }, short.ifBlank { "?" }, color, info?.iconUrl)))).getValue("preview")
    val nameError = name.trim().let { it.isEmpty() || it.length > 60 }
    val shortError = short.trim().let { it.isEmpty() || it.length > 12 }
    fun perform(block: suspend () -> Unit) {
        busy = true
        error = null
        scope.launch {
            suspendRunCatching { block() }.onFailure { error = UserFacingError.message(it) }
            busy = false
        }
    }
    Scaffold(topBar = { com.riento.bije.ui.components.BackBar(AccountTexts.MY_SERVER, onBack) }) { padding ->
        Column(Modifier.padding(padding).fillMaxSize().verticalScroll(rememberScrollState()).testTag("myServer")) {
            SectionHeader("Logo")
            Row(Modifier.padding(horizontal = Spacing.l), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.m)) {
                ServerBadgeView(preview, 56.dp)
                Column {
                    TextButton(onPickLogo, enabled = !busy, modifier = Modifier.testTag("myServer.pickLogo")) { Text("Choisir une photo", color = Bije.palette.accent) }
                    if (info?.iconUrl != null) TextButton({ perform(onRemoveLogo) }, enabled = !busy) { Text("Retirer", color = Bije.palette.failure) }
                }
            }
            SectionHeader("Nom")
            OutlinedTextField(
                name, { name = it }, Modifier.fillMaxWidth().padding(horizontal = Spacing.l).testTag("myServer.name"),
                label = { Text("Nom du serveur") }, singleLine = true, isError = nameError,
            )
            OutlinedTextField(
                short, { if (it.length <= 12) short = it }, Modifier.fillMaxWidth().padding(horizontal = Spacing.l, vertical = Spacing.xs).testTag("myServer.shortName"),
                label = { Text("Nom court (12 caractères)") }, singleLine = true, isError = shortError,
            )
            SectionHeader("Couleur")
            PaletteRow(color, noneColor = ServerPalette.derived(serverUrl)) { color = it }
            SectionHeader("Aperçu chez les membres")
            Row(Modifier.padding(horizontal = Spacing.l), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.s)) {
                ServerBadgeView(preview, 24.dp)
                Text(preview.shortName, fontWeight = FontWeight.SemiBold)
                Spacer(Modifier.size(Spacing.s))
                Text(preview.name, color = Bije.palette.secondaryText, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            SectionFooter(AccountTexts.MY_SERVER_FOOTER)
            error?.let { Text(it, Modifier.padding(horizontal = Spacing.l), color = Bije.palette.failure) }
            Button(
                { perform { onSave(name.trim(), short.trim(), color) } },
                Modifier.fillMaxWidth().padding(Spacing.l).testTag("myServer.save"), enabled = !busy && !nameError && !shortError,
            ) { Text("Enregistrer") }
        }
    }
}

/** The title bar of the « Ajouter un serveur » screen, over the welcome form. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AddServerScaffold(onBack: () -> Unit, content: @Composable () -> Unit) {
    Scaffold(topBar = { com.riento.bije.ui.components.BackBar(AccountTexts.ADD_SERVER, onBack) }) { padding ->
        androidx.compose.foundation.layout.Box(Modifier.padding(padding).fillMaxSize()) { content() }
    }
}
