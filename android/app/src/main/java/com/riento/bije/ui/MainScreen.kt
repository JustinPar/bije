package com.riento.bije.ui

import android.Manifest
import androidx.activity.result.PickVisualMediaRequest
import androidx.compose.foundation.selection.toggleable
import androidx.compose.material.icons.filled.Dns
import androidx.compose.material3.Switch
import androidx.compose.runtime.State
import androidx.compose.runtime.key
import androidx.compose.ui.semantics.Role
import androidx.navigation.NamedNavArgument
import androidx.navigation.NavBackStackEntry
import androidx.navigation.NavGraphBuilder
import androidx.navigation.NavHostController
import com.riento.bije.kit.accounts.Account
import com.riento.bije.kit.accounts.Accounts
import com.riento.bije.kit.accounts.LocalAppearance
import com.riento.bije.kit.accounts.UnifiedList
import com.riento.bije.kit.coroutines.suspendRunCatching
import com.riento.bije.kit.media.ImagePreparer
import com.riento.bije.kit.model.ServerInfoDto
import com.riento.bije.kit.presentation.SearchContext
import com.riento.bije.kit.session.InviteLink
import com.riento.bije.ui.accounts.AccountTexts
import com.riento.bije.ui.accounts.AccountsSettingsScreen
import com.riento.bije.ui.accounts.AddServerRow
import com.riento.bije.ui.accounts.AddServerScaffold
import com.riento.bije.ui.accounts.JoinServerSheet
import com.riento.bije.ui.accounts.MyServerScreen
import com.riento.bije.ui.accounts.OnThisDeviceSection
import com.riento.bije.ui.accounts.ServerPickerSheet
import com.riento.bije.ui.components.NavRow
import com.riento.bije.ui.components.ServerImages
import com.riento.bije.ui.list.SearchGroup
import com.riento.bije.ui.onboarding.OnboardingActions
import com.riento.bije.ui.onboarding.OnboardingScreen
import com.riento.bije.ui.theme.Spacing
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.launch
import android.content.Context
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Chat
import androidx.compose.material.icons.automirrored.outlined.Chat
import androidx.compose.material.icons.filled.Diamond
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.outlined.Diamond
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material3.Badge
import androidx.compose.material3.BadgedBox
import androidx.compose.material3.Icon
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.core.content.ContextCompat
import androidx.navigation.NavGraph.Companion.findStartDestination
import androidx.navigation.compose.currentBackStackEntryAsState
import androidx.navigation.NavType
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.rememberNavController
import androidx.navigation.navArgument
import com.riento.bije.AppServices
import com.riento.bije.kit.model.LeaderboardResponse
import com.riento.bije.push.MessageNotifications
import com.riento.bije.kit.store.readPositions
import com.riento.bije.kit.session.LiveSession
import com.riento.bije.kit.presentation.AskAi
import com.riento.bije.kit.presentation.MessageSearch
import com.riento.bije.kit.session.AskAiController
import com.riento.bije.kit.session.MessageSearcher
import com.riento.bije.kit.session.UserFacingError
import com.riento.bije.kit.store.observeConversationList
import com.riento.bije.kit.store.observeSearchContext
import com.riento.bije.ui.components.LocalMediaBaseUrl
import com.riento.bije.ui.conversation.ConversationScreen
import com.riento.bije.ui.conversation.PollFormScreen
import com.riento.bije.kit.presentation.QuickReactions
import com.riento.bije.ui.settings.DeleteAccountScreen
import com.riento.bije.ui.settings.MessageStyleScreen
import com.riento.bije.ui.settings.MyStatsScreen
import com.riento.bije.ui.settings.QuickReactionsScreen
import com.riento.bije.ui.settings.SettingsScreen
import com.riento.bije.ui.settings.CalendarFeedScreen
import com.riento.bije.ui.settings.RemindersScreen
import com.riento.bije.ui.settings.InvitesScreen
import com.riento.bije.ui.bijoux.BijouComposer
import com.riento.bije.ui.bijoux.BijouComposerMode
import com.riento.bije.ui.bijoux.BijouInviteSheet
import com.riento.bije.ui.bijoux.BijouScreen
import com.riento.bije.ui.bijoux.BijouShareSheet
import com.riento.bije.kit.model.BijouDto
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.riento.bije.ui.bijoux.BijouxScreen
import com.riento.bije.ui.details.AiMemoryScreen
import com.riento.bije.ui.details.ConversationBijouxScreen
import com.riento.bije.ui.details.ConversationDetailsScreen
import com.riento.bije.ui.details.SharedMediaScreen
import com.riento.bije.ui.details.LeaderboardScreen
import com.riento.bije.ui.details.QuickReactionsHubScreen
import com.riento.bije.ui.newconversation.NewConversationScreen
import com.riento.bije.ui.publicgroups.PublicGroupsScreen
import com.riento.bije.kit.presentation.Terms
import com.riento.bije.kit.store.MySettings
import com.riento.bije.kit.store.observeSettings
import com.riento.bije.ui.safety.BlockedPeopleScreen
import com.riento.bije.ui.safety.TermsDialog
import com.riento.bije.ui.list.ConversationListScreen
import com.riento.bije.ui.list.ListActions
import com.riento.bije.ui.list.ListContent
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.withContext
import java.time.Instant

/** The three tabs of the navigation bar (« Discussions », « Bijoux », « Réglages »), by route. */
private val TABS = listOf("list", "bijoux", "settings")

/** An account's screen: `a/<account>/<path>` (multi-server). */
private fun route(account: String, path: String) = "a/$account/$path"

/**
 * Logged in, with one account or several (multi-server): the navigation bar on its three tabs, the unified list and
 * Bijoux, and the screens of one account (`a/<account>/…`). [openConversation]: a tapped notification's conversation
 * (opened over the list, on its message when it has one, #50) or Bijou, in its account, then [onConversationOpened].
 * [invite]: an invitation link opened meanwhile: « Rejoindre » for a new server, its filter for a known one.
 */
@Composable
fun MainScreen(
    services: AppServices,
    openConversation: MessageNotifications.Target? = null,
    onConversationOpened: () -> Unit = {},
    invite: String? = null,
    onInviteHandled: () -> Unit = {},
) {
    val nav = rememberNavController()
    val context = LocalContext.current
    NotificationPermissionRequest()
    val onError: (Throwable) -> Unit = { Toast.makeText(context, UserFacingError.message(it), Toast.LENGTH_LONG).show() }
    val manager = services.accounts
    val livesState = manager.lives.collectAsStateWithLifecycle()
    val lives = livesState.value
    val allAccounts by services.registry.accounts.collectAsStateWithLifecycle()
    val accounts = allAccounts.filter { it.id in lives }
    val badges by services.badges.collectAsStateWithLifecycle()
    val multi = lives.size >= 2
    val rawFilter by services.registry.filter.collectAsStateWithLifecycle()
    val filter = UnifiedList.validFilter(rawFilter, accounts)
    val scopeAccount = filter ?: lives.keys.singleOrNull()
    fun badgeOf(account: String) = if (multi) badges[account] else null
    // A session coroutine that failed (#288), such as a photo that could not be queued: a toast, not a crash.
    for ((id, live) in lives) key(id) { LaunchedEffect(live) { live.failures.collect { onError(it) } } }

    val perAccount by remember(lives) {
        if (lives.isEmpty()) flowOf(emptyMap())
        else combine(
            lives.map { (id, live) ->
                combine(live.store.observeConversationList(live.me), live.store.observeSearchContext(live.me)) { items, search -> id to (items to search) }
            },
        ) { it.toMap() }
    }.collectAsStateWithLifecycle(null)
    val offline by remember(lives) {
        if (lives.isEmpty()) flowOf(false) else combine(lives.values.map { it.connectivity.isOffline }) { s -> s.any { it } }
    }.collectAsStateWithLifecycle(false)
    val newPublicGroups by remember(lives) {
        if (lives.isEmpty()) flowOf(false) else combine(lives.values.map { it.hasNewPublicGroups }) { s -> s.any { it } }
    }.collectAsStateWithLifecycle(false)
    val bijouBadge by remember(lives) {
        if (lives.isEmpty()) flowOf(0) else combine(lives.values.map { it.bijoux.badge }) { s -> s.sum() }
    }.collectAsStateWithLifecycle(0)
    // The leaderboard loaded by Infos (to know whether to offer « Classement »), shown by its page without asking again.
    val boards = remember { mutableStateMapOf<String, LeaderboardResponse>() }
    // The Bijoux born in a conversation, as Infos had them: « Voir les N Bijoux » opens on them at once.
    val bornBijoux = remember { mutableStateMapOf<String, List<BijouDto>>() }
    // The list's search of messages (#31) outlives a visit to a conversation: back on the list, it is as it was. One
    // per account; a 404 (an older server) is remembered for the rest of the process.
    val listScope = rememberCoroutineScope()
    val searchers = remember(lives) {
        lives.mapValues { (_, live) -> MessageSearcher(listScope, availability = MessageSearch.SERVER) { q, before -> live.searchMessages(q, null, before) } }
    }
    // « Demander à l'IA » about all my conversations of one server, kept the same way.
    val askAis = remember(lives) { lives.mapValues { (_, live) -> AskAiController(listScope, AskAi.SERVER) { q -> live.askAi(q, null) } } }
    val merged = remember(perAccount, lives) {
        UnifiedList.merge(perAccount.orEmpty().mapValues { it.value.first }, lives.keys.toList())
    }
    val accountOf = remember(merged) { merged.associate { it.item.id to it.accountId } }
    val list = remember(perAccount, merged, filter, badges, multi) {
        val visible = UnifiedList.filter(merged, filter)
        val searchOf = scopeAccount?.let { perAccount?.get(it)?.second } ?: SearchContext()
        ListContent(
            items = visible.map { it.item }, search = searchOf, loaded = perAccount != null,
            badges = if (multi) visible.mapNotNull { c -> badges[c.accountId]?.let { c.item.id to it } }.toMap() else emptyMap(),
            mediaBases = merged.mapNotNull { c -> lives[c.accountId]?.let { c.item.id to it.serverUrl } }.toMap(),
            filters = UnifiedList.filters(merged, accounts, badges),
            serverBadges = if (multi) badges else emptyMap(),
            selectedFilter = filter,
            searchGroups = if (multi && filter == null) accounts.mapNotNull { a ->
                val (items, search) = perAccount?.get(a.id) ?: return@mapNotNull null
                SearchGroup(a.id, badges[a.id] ?: return@mapNotNull null, items, search, searchers[a.id])
            } else emptyList(),
        )
    }
    // The people a « Personnes » result starts a conversation with, by the account whose directory has them.
    val userAccount = remember(perAccount) {
        perAccount.orEmpty().flatMap { (account, value) -> value.second.directory.map { it.id to account } }.toMap()
    }
    val route = nav.currentBackStackEntryAsState().value?.destination?.route
    // « Sur quel serveur ? »: what to do once an account is chosen.
    var picking by remember { mutableStateOf<((String) -> Unit)?>(null) }
    fun withAccount(action: (String) -> Unit) {
        val target = Accounts.implicitTarget(accounts, filter)
        if (target != null) action(target.id) else picking = action
    }
    fun go(account: String, path: String, builder: androidx.navigation.NavOptionsBuilder.() -> Unit = {}) = nav.navigate(route(account, path), builder)
    // Opens a conversation of a known account; [list]: back returns to the list.
    fun openConversation(account: String, id: String, message: String? = null, seq: Long? = null, list: Boolean = false) {
        val path = "conversation/$id" + (message?.let { "?message=${Uri.encode(it)}" + (seq?.let { s -> "&seq=$s" } ?: "") } ?: "")
        go(account, path) { if (list) popUpTo("list") }
    }

    Scaffold(
        bottomBar = {
            if (route in TABS) {
                BijeTabBar(route, bijouBadge) { tab ->
                    nav.navigate(tab) {
                        popUpTo(nav.graph.findStartDestination().id) { saveState = true }
                        launchSingleTop = true
                        restoreState = true
                    }
                }
            }
        },
        // Each screen keeps its own insets; only the bar's height is taken here.
        contentWindowInsets = WindowInsets(0),
    ) { tabPadding ->
        NavHost(nav, startDestination = "list", modifier = Modifier.padding(tabPadding).consumeWindowInsets(tabPadding)) {
            composable("list") {
                val scoped = scopeAccount
                CompositionLocalProvider(LocalMediaBaseUrl provides scoped?.let { lives[it]?.serverUrl }) {
                    ConversationListScreen(
                        list, offline,
                        object : ListActions {
                            override fun open(conversationId: String) {
                                accountOf[conversationId]?.let { openConversation(it, conversationId) }
                            }
                            override fun openMessage(conversationId: String, messageId: String, seq: Long) {
                                accountOf[conversationId]?.let { openConversation(it, conversationId, messageId, seq) }
                            }
                            override fun newConversation() = withAccount { go(it, "new") }
                            override fun publicGroups() = withAccount { go(it, "public") }
                            override suspend fun refresh() {
                                coroutineScope { lives.filterKeys { filter == null || it == filter }.values.forEach { launch { it.syncNow() } } }
                            }
                            override suspend fun setMuted(conversationId: String, muted: Boolean) {
                                lives[accountOf[conversationId]]?.mute(conversationId, if (muted) MUTE_FOREVER else null)
                            }
                            override suspend fun setUnread(conversationId: String, unread: Boolean) {
                                val live = lives[accountOf[conversationId]] ?: return
                                if (unread) live.markUnread(conversationId) else live.markRead(conversationId)
                            }
                            override suspend fun startDirect(userId: String): String {
                                val live = lives[userAccount[userId] ?: scoped] ?: error("no account for $userId")
                                return live.createConversation("direct", null, listOf(userId))
                            }
                            override fun selectFilter(accountId: String?) = services.registry.setFilter(accountId)
                        },
                        hasNewPublicGroups = newPublicGroups,
                        messageSearch = scoped?.let { searchers[it] },
                        askAi = scoped?.let { askAis[it] },
                        onError = onError,
                    )
                }
            }
            // `message`: a tapped notification's message, the list opens on it (#50); `seq`: its seq when known (a
            // result of the list's search, #31), where loading older history stops.
            scoped(
                "conversation/{id}?message={message}&seq={seq}", livesState, nav,
                listOf(
                    navArgument("message") { type = NavType.StringType; nullable = true; defaultValue = null },
                    navArgument("seq") { type = NavType.StringType; nullable = true; defaultValue = null },
                ),
            ) { acct, live, entry ->
                val id = entry.arguments?.getString("id") ?: return@scoped
                ConversationScreen(
                    live, id, onBack = { nav.popBackStack() }, onOpenDetails = { go(acct, "details/$id") },
                    focusMessageId = entry.arguments?.getString("message"),
                    focusSeq = entry.arguments?.getString("seq")?.toLongOrNull(),
                    onOpenBijou = { go(acct, "bijou/$it") },
                    // A result of the search from one of its Bijoux' discussions: there, on the message.
                    onOpenMessage = { conversation, message, seq -> openConversation(acct, conversation, message, seq) },
                    onCreateBijou = { suggestion ->
                        go(acct, "bijoux/new?origin=$id" + (suggestion?.let { "&suggestion=${it.id}" } ?: ""))
                    },
                    onCreateBijouTitled = { title, startsAt ->
                        go(acct, "bijoux/new?origin=$id&title=${Uri.encode(title)}" + (startsAt?.let { "&starts=${it.toEpochMilli()}" } ?: ""))
                    },
                    onCreatePoll = { question -> go(acct, "poll/new/$id?question=${Uri.encode(question)}") },
                    server = badgeOf(acct),
                )
            }
            // « Sondage » of the « + » menu and « /sondage <question> » (#267): sent, the form closes back to the conversation.
            scoped(
                "poll/new/{id}?question={question}", livesState, nav,
                listOf(navArgument("question") { type = NavType.StringType; defaultValue = "" }),
            ) { _, live, entry ->
                val id = entry.arguments?.getString("id") ?: return@scoped
                PollFormScreen(
                    entry.arguments?.getString("question").orEmpty(),
                    onSend = { p -> live.sendPoll(id, p.question, p.options, p.multiple, p.anonymous, p.allowAdd, p.closesAt) },
                    onDone = { nav.popBackStack() }, onDismiss = { nav.popBackStack() },
                )
            }
            scoped("details/{id}", livesState, nav) { acct, live, entry ->
                val id = entry.arguments?.getString("id") ?: return@scoped
                ConversationDetailsScreen(
                    live, id, onBack = { nav.popBackStack() },
                    onQuickReactions = { go(acct, "quick/$id") },
                    onLeaderboard = { go(acct, "leaderboard/$id") },
                    onLeaderboardLoaded = { boards[id] = it },
                    onAiMemory = { go(acct, "memory/$id") },
                    onSharedMedia = { go(acct, "shared/$id") },
                    onLeft = { nav.popBackStack("list", inclusive = false) },
                    onOpenBijou = { go(acct, "bijou/$it") },
                    onAllBijoux = { bornBijoux[id] = it; go(acct, "details/$id/bijoux") },
                )
            }
            scoped("details/{id}/bijoux", livesState, nav) { acct, live, entry ->
                val id = entry.arguments?.getString("id") ?: return@scoped
                ConversationBijouxScreen(live, id, bornBijoux[id], onOpenBijou = { go(acct, "bijou/$it") }) { nav.popBackStack() }
            }
            scoped("shared/{id}", livesState, nav) { _, live, entry ->
                val id = entry.arguments?.getString("id") ?: return@scoped
                SharedMediaScreen(live, id) { nav.popBackStack() }
            }
            scoped("leaderboard/{id}", livesState, nav) { _, live, entry ->
                val id = entry.arguments?.getString("id") ?: return@scoped
                LeaderboardScreen(live, id, boards[id]) { nav.popBackStack() }
            }
            scoped("quick/{id}", livesState, nav) { acct, live, entry ->
                val id = entry.arguments?.getString("id") ?: return@scoped
                QuickReactionsHubScreen(live, id, onOpen = { scope ->
                    go(acct, if (scope is QuickReactions.Scope.Group) "quick/group/$id" else "quick/mine/$id")
                }) { nav.popBackStack() }
            }
            scoped("memory/{id}", livesState, nav) { _, live, entry ->
                val id = entry.arguments?.getString("id") ?: return@scoped
                AiMemoryScreen(live, id) { nav.popBackStack() }
            }
            scoped("quick/mine/{id}", livesState, nav) { _, live, entry ->
                QuickReactionsScreen(live, QuickReactions.Scope.MineIn(entry.arguments?.getString("id")!!)) { nav.popBackStack() }
            }
            scoped("quick/group/{id}", livesState, nav) { _, live, entry ->
                QuickReactionsScreen(live, QuickReactions.Scope.Group(entry.arguments?.getString("id")!!)) { nav.popBackStack() }
            }
            composable("bijoux") {
                BijouxScreen(
                    lives, if (multi) badges else emptyMap(),
                    onOpen = { acct, id -> go(acct, "bijou/$id") },
                    onCreate = { withAccount { go(it, "bijoux/new") } },
                )
            }
            scoped("bijou/{id}", livesState, nav) { acct, live, entry ->
                val id = entry.arguments?.getString("id") ?: return@scoped
                var sharing by remember { mutableStateOf<BijouDto?>(null) }
                var inviting by remember { mutableStateOf<BijouDto?>(null) }
                BijouScreen(
                    live, id,
                    onOpenConversation = { openConversation(acct, it) },
                    onOpenDetails = { go(acct, "details/$it") },
                    onEdit = { go(acct, "bijou/$id/edit") }, onShare = { sharing = it }, onInvite = { inviting = it },
                    onBack = { nav.popBackStack() }, calendar = services.calendar,
                )
                sharing?.let { b ->
                    BijouShareSheet(live, b, onShared = { conversation -> sharing = null; openConversation(acct, conversation) }) { sharing = null }
                }
                inviting?.let { b -> BijouInviteSheet(live, b) { inviting = null } }
            }
            // A new Bijou: from a conversation (its card goes there, the form closes back to it), a suggestion, or the tab.
            scoped(
                "bijoux/new?origin={origin}&suggestion={suggestion}&title={title}&starts={starts}", livesState, nav,
                listOf(
                    navArgument("origin") { type = NavType.StringType; nullable = true; defaultValue = null },
                    navArgument("suggestion") { type = NavType.StringType; nullable = true; defaultValue = null },
                    navArgument("title") { type = NavType.StringType; nullable = true; defaultValue = null },
                    // « /bijou » (#319): the moment read in its text, in epoch milliseconds.
                    navArgument("starts") { type = NavType.StringType; nullable = true; defaultValue = null },
                ),
            ) { acct, live, entry ->
                val origin = entry.arguments?.getString("origin")
                val suggestionId = entry.arguments?.getString("suggestion")
                val suggestion = remember(suggestionId) { live.bijoux.suggestions.value.firstOrNull { it.id == suggestionId } }
                BijouComposer(
                    live,
                    BijouComposerMode.Create(
                        origin, suggestion, entry.arguments?.getString("title"),
                        startsAt = entry.arguments?.getString("starts")?.toLongOrNull()?.let(Instant::ofEpochMilli),
                    ),
                    onDone = { created ->
                        manager.markUsed(acct)
                        if (origin != null) nav.popBackStack() else go(acct, "bijou/${created.id}") { popUpTo("bijoux") }
                    },
                    onDismiss = { nav.popBackStack() },
                )
            }
            scoped("bijou/{id}/edit", livesState, nav) { acct, live, entry ->
                val id = entry.arguments?.getString("id") ?: return@scoped
                val bijou = remember(id) { live.store.bijou(id) }
                if (bijou == null) LaunchedEffect(id) { nav.popBackStack() }
                else BijouComposer(
                    live, BijouComposerMode.Edit(bijou), onDone = { nav.popBackStack() }, onDismiss = { nav.popBackStack() },
                    onManageOrganizers = { go(acct, "details/${it.conversationId}") },
                )
            }
            scoped("settings/calendar", livesState, nav) { _, live, _ -> CalendarFeedScreen(live) { nav.popBackStack() } }
            scoped("settings/reminders", livesState, nav) { _, live, _ -> RemindersScreen(live) { nav.popBackStack() } }
            scoped("settings/invite", livesState, nav) { _, live, _ -> InvitesScreen(live) { nav.popBackStack() } }
            composable("settings") {
                val single = lives.entries.singleOrNull()
                if (single == null) {
                    AccountsSettingsScreen(
                        accounts, badges,
                        unread = UnifiedList.filters(merged, accounts, badges).mapNotNull { f -> f.accountId?.let { it to f.unread } }.toMap(),
                        onOpen = { go(it, "settings") }, onAdd = { nav.navigate("addServer") },
                    )
                } else {
                    CompositionLocalProvider(LocalMediaBaseUrl provides single.value.serverUrl) {
                        AccountSettings(services, nav, single.key, single.value, multi = false, onBack = null)
                    }
                }
            }
            scoped("settings", livesState, nav) { acct, live, _ ->
                AccountSettings(services, nav, acct, live, multi = multi, onBack = { nav.popBackStack() })
            }
            scoped("myserver", livesState, nav) { acct, _, _ -> MyServer(services, acct) { nav.popBackStack() } }
            scoped("settings/blocked", livesState, nav) { _, live, _ -> BlockedPeopleScreen(live) { nav.popBackStack() } }
            // Success ends this account's session: the app shows the others, or goes back to onboarding.
            scoped("settings/delete", livesState, nav) { acct, _, _ ->
                DeleteAccountScreen(
                    onBack = { nav.popBackStack() }, onDelete = { manager.deleteAccount(acct, it) },
                    onError = { Toast.makeText(context, UserFacingError.deleteAccountMessage(it), Toast.LENGTH_LONG).show() },
                )
            }
            scoped("settings/style", livesState, nav) { _, live, _ -> MessageStyleScreen(live) { nav.popBackStack() } }
            scoped("settings/quick", livesState, nav) { _, live, _ -> QuickReactionsScreen(live, QuickReactions.Scope.Mine) { nav.popBackStack() } }
            scoped("settings/stats", livesState, nav) { _, live, _ -> MyStatsScreen(live) { nav.popBackStack() } }
            scoped("new", livesState, nav) { acct, live, _ ->
                NewConversationScreen(live, onBack = { nav.popBackStack() }, onJoinPublic = { go(acct, "public") }) { id ->
                    manager.markUsed(acct)
                    openConversation(acct, id, list = true)
                }
            }
            // Joined or opened: back from the conversation returns to the list.
            scoped("public", livesState, nav) { acct, live, _ ->
                PublicGroupsScreen(live, onBack = { nav.popBackStack() }) { id -> openConversation(acct, id, list = true) }
            }
            // « Comptes » › « Ajouter un serveur »: the welcome form; the new account's filter once signed in.
            composable("addServer") {
                AddServerScaffold({ nav.popBackStack() }) {
                    OnboardingScreen(
                        object : OnboardingActions {
                            override val serverUrl: String? get() = null
                            override suspend fun register(serverUrl: String?, invite: String, displayName: String, password: String) {
                                knownServer(services, nav, context) {
                                    added(services, nav, manager.register(serverUrl, invite, displayName, password, services.deviceName))
                                }
                            }
                            override suspend fun login(serverUrl: String?, displayName: String, password: String) {
                                knownServer(services, nav, context) {
                                    added(services, nav, manager.login(serverUrl, displayName, password, services.deviceName))
                                }
                            }
                        },
                    )
                }
            }
        }
    }
    picking?.let { action ->
        ServerPickerSheet(accounts, badges, onPick = { id -> picking = null; manager.markUsed(id); action(id) }) { picking = null }
    }
    // « Conditions d'utilisation » (#3): over everything until accepted, once per account.
    for ((id, live) in lives) key(id) {
        val settings by remember(live) { live.store.observeSettings() }.collectAsStateWithLifecycle(MySettings())
        if (Terms.mustAccept(settings)) TermsDialog(live.serverUrl, serverName = if (multi) badges[id]?.name else null) { live.acceptTerms() }
    }
    // An invitation link: « Rejoindre » for a server I have no account on, its filter for a known one.
    var joining by remember { mutableStateOf<Pair<String, ServerInfoDto?>?>(null) }
    var joinLink by remember { mutableStateOf<String?>(null) }
    var inviter by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(invite) {
        val link = invite ?: return@LaunchedEffect
        // Cleared once handled (clearing it restarts this effect): a rotation does not open it again.
        val parsed = InviteLink.parse(link)
        val server = parsed?.server ?: return@LaunchedEffect onInviteHandled()
        val known = manager.accountFor(server)
        if (known != null) {
            Toast.makeText(context, AccountTexts.alreadyThere(badges[known.id]?.name ?: known.serverName), Toast.LENGTH_LONG).show()
            if (multi) services.registry.setFilter(known.id)
            nav.navigate("list") { popUpTo("list") }
        } else if (allAccounts.size >= Accounts.LIMIT) {
            Toast.makeText(context, UserFacingError.message(com.riento.bije.kit.accounts.AccountLimitException()), Toast.LENGTH_LONG).show()
        } else {
            // Who invites (rule 11); an older server without the route says nothing, its address stands in.
            val check = services.inviteInfo(server, parsed.code)
            if (check?.valid == false) {
                Toast.makeText(context, com.riento.bije.kit.accounts.InvalidInviteException.TEXT, Toast.LENGTH_LONG).show()
            } else {
                joinLink = link
                inviter = check?.inviterName
                joining = server to services.serverInfo(server)
            }
        }
        onInviteHandled()
    }
    joining?.let { (server, info) ->
        JoinServerSheet(server, info, inviter = inviter, onJoin = { name, password ->
            val account = manager.register(server, joinLink ?: server, name, password, services.deviceName)
            joining = null
            services.registry.setFilter(account.id)
        }) { joining = null }
    }
    // After the NavHost, so its graph is set. Back from the conversation returns to the list.
    // MainActivity is exported (launcher, invite and Bijou links): an intent from another app could name any
    // id, so only a conversation of one of my accounts is opened. Already open, it opens again (a new
    // entry), so the jump to the message happens there too.
    LaunchedEffect(openConversation) {
        val target = openConversation ?: return@LaunchedEffect
        if (target is MessageNotifications.Target.Bijou) {
            // The page asks the server itself: a Bijou I may not see closes with its message.
            val acct = target.accountId?.takeIf { it in lives } ?: lives.keys.singleOrNull()
            if (acct != null) go(acct, "bijou/${Uri.encode(target.bijouId)}") { popUpTo("list") }
            onConversationOpened()
            return@LaunchedEffect
        }
        target as MessageNotifications.Target.Conversation
        val id = target.conversationId
        val acct = withContext(Dispatchers.IO) {
            target.accountId?.takeIf { a ->
                val live = lives[a] ?: return@takeIf false
                runCatching { live.store.readPositions(live.me).containsKey(id) }.getOrDefault(false)
            } ?: services.accountOfConversation(id)
        }
        if (acct != null) openConversation(acct, id, target.messageId, list = true)
        onConversationOpened()
    }
}

/**
 * « Ajouter un serveur » on a server I already have an account on (rule 1): « Tu as déjà un compte sur <nom> », and
 * the list filtered on it.
 */
private suspend fun knownServer(services: AppServices, nav: NavHostController, context: android.content.Context, block: suspend () -> Unit) {
    try {
        block()
    } catch (e: com.riento.bije.kit.accounts.AlreadyAddedException) {
        val name = services.badges.value[e.account.id]?.name ?: e.account.serverName
        Toast.makeText(context, AccountTexts.alreadyThere(name), Toast.LENGTH_LONG).show()
        added(services, nav, e.account)
    }
}

/** A new account (« Ajouter un serveur »): the list, filtered on it. */
private fun added(services: AppServices, nav: NavHostController, account: Account) {
    services.registry.setFilter(account.id)
    nav.navigate("list") { popUpTo("list") }
}

/**
 * Registers an account's screen as `a/{acct}/<path>`: its session, with its server's photos. A screen whose account
 * is gone (logged out meanwhile) goes back to the list.
 */
private fun NavGraphBuilder.scoped(
    path: String,
    lives: State<Map<String, LiveSession>>,
    nav: NavHostController,
    arguments: List<NamedNavArgument> = emptyList(),
    content: @Composable (account: String, live: LiveSession, entry: NavBackStackEntry) -> Unit,
) {
    composable("a/{acct}/$path", arguments = arguments) { entry ->
        val account = entry.arguments?.getString("acct") ?: return@composable
        val live = lives.value[account]
        if (live == null) {
            LaunchedEffect(Unit) { nav.popBackStack("list", inclusive = false) }
            return@composable
        }
        CompositionLocalProvider(LocalMediaBaseUrl provides live.serverUrl) { content(account, live, entry) }
    }
}

/**
 * One account's settings: the single account's tab as before (with « Ajouter un serveur »), or, with several, the
 * screen of one of them: its title, « Se déconnecter de <nom> », « Sur cet appareil ». « Mon serveur » for its
 * administrator.
 */
@Composable
private fun AccountSettings(services: AppServices, nav: NavHostController, acct: String, live: LiveSession, multi: Boolean, onBack: (() -> Unit)?) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val accounts by services.registry.accounts.collectAsStateWithLifecycle()
    val badges by services.badges.collectAsStateWithLifecycle()
    val account = accounts.firstOrNull { it.id == acct } ?: return
    val badge = badges[acct] ?: return
    fun go(path: String) = nav.navigate(route(acct, path))
    val imagePicker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri != null) scope.launch {
            suspendRunCatching {
                val jpeg = withContext(Dispatchers.Default) {
                    ImagePreparer.prepare(context.contentResolver.openInputStream(uri)!!.use { it.readBytes() }).jpeg
                }
                val path = withContext(Dispatchers.IO) { ServerImages.save(context, acct, jpeg) }
                services.accounts.setLocalAppearance(acct) { it.copy(imagePath = path) }
            }.onFailure { Toast.makeText(context, UserFacingError.message(it), Toast.LENGTH_LONG).show() }
        }
    }
    SettingsScreen(
        live, onBack = onBack,
        onCalendarFeed = { go("settings/calendar") },
        onReminders = { go("settings/reminders") },
        onMessageStyle = { go("settings/style") },
        onQuickReactions = { go("settings/quick") },
        onMyStats = { go("settings/stats") },
        onLogout = { services.accounts.logout(acct) },
        onDeleteAccount = { go("settings/delete") },
        onBlockedPeople = { go("settings/blocked") },
        onInvite = { go("settings/invite") },
        title = if (multi) badge.name else "Réglages",
        logoutLabel = if (multi) AccountTexts.logout(badge.name) else "Se déconnecter",
        serverContent = {
            if (account.serverAdmin) NavRow(AccountTexts.MY_SERVER, Icons.Filled.Dns, tag = "settings.myServer") { go("myserver") }
            NotificationsRow(account.notifications) { on -> scope.launch { services.accounts.setNotifications(acct, on) } }
            if (multi) {
                OnThisDeviceSection(
                    account, badge,
                    onShortName = { name -> services.accounts.setLocalAppearance(acct) { it.copy(shortName = name) } },
                    onColor = { color -> services.accounts.setLocalAppearance(acct) { it.copy(color = color) } },
                    onPickImage = { imagePicker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)) },
                    onRemoveImage = {
                        ServerImages.remove(context, acct)
                        services.accounts.setLocalAppearance(acct) { it.copy(imagePath = null) }
                    },
                    onReset = {
                        ServerImages.remove(context, acct)
                        services.accounts.setLocalAppearance(acct) { LocalAppearance() }
                    },
                )
            } else {
                AddServerRow { nav.navigate("addServer") }
            }
        },
        // One account: the phone's own settings at the end of the same screen; with several, under « Comptes ».
        appContent = { if (!multi) com.riento.bije.ui.accounts.AppSection() },
    )
}

/** « Notifications de ce serveur »: off, nothing of this server is shown on this phone. */
@Composable
private fun NotificationsRow(on: Boolean, onChange: (Boolean) -> Unit) {
    androidx.compose.foundation.layout.Row(
        Modifier.fillMaxWidth().toggleable(on, role = Role.Switch, onValueChange = onChange)
            .padding(horizontal = Spacing.l, vertical = Spacing.m).testTag("settings.serverNotifications"),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text("Notifications de ce serveur", Modifier.weight(1f))
        Switch(on, onCheckedChange = null)
    }
}

/** « Mon serveur » of an account whose server I administer. */
@Composable
private fun MyServer(services: AppServices, acct: String, onBack: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val accounts by services.registry.accounts.collectAsStateWithLifecycle()
    val account = accounts.firstOrNull { it.id == acct } ?: return
    val logoPicker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri != null) scope.launch {
            suspendRunCatching {
                val jpeg = withContext(Dispatchers.Default) {
                    ImagePreparer.prepare(context.contentResolver.openInputStream(uri)!!.use { it.readBytes() }).jpeg
                }
                services.accounts.setServerLogo(acct, jpeg)
            }.onFailure { Toast.makeText(context, UserFacingError.message(it), Toast.LENGTH_LONG).show() }
        }
    }
    MyServerScreen(
        account.serverUrl, account.server, onBack,
        onPickLogo = { logoPicker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)) },
        onRemoveLogo = { services.accounts.removeServerLogo(acct) },
        onSave = { name, short, color ->
            services.accounts.updateServerInfo(acct, name, short, color)
            onBack()
        },
    )
}

/** The navigation bar; [onSelect] goes back to a tab's own first screen, its state kept. The Bijoux tab counts my unanswered invitations. */
@Composable
internal fun BijeTabBar(route: String?, bijouBadge: Int, onSelect: (String) -> Unit) {
    NavigationBar {
        TABS.forEach { tab ->
            val selected = route == tab
            NavigationBarItem(
                selected, { onSelect(tab) },
                icon = {
                    val icon = when (tab) {
                        "list" -> if (selected) Icons.AutoMirrored.Filled.Chat else Icons.AutoMirrored.Outlined.Chat
                        "bijoux" -> if (selected) Icons.Filled.Diamond else Icons.Outlined.Diamond
                        else -> if (selected) Icons.Filled.Settings else Icons.Outlined.Settings
                    }
                    if (tab == "bijoux" && bijouBadge > 0) {
                        BadgedBox(badge = {
                            Badge(
                                Modifier.testTag("tab.bijoux.badge").semantics { contentDescription = "$bijouBadge à répondre" },
                                // White on the app's red in both modes (the dark scheme's own badge text is dark red).
                                containerColor = com.riento.bije.ui.theme.Bije.palette.failure, contentColor = androidx.compose.ui.graphics.Color.White,
                            ) { Text("$bijouBadge") }
                        }) { Icon(icon, null) }
                    } else {
                        Icon(icon, null)
                    }
                },
                label = { Text(TAB_LABELS.getValue(tab)) },
                modifier = Modifier.testTag("tab.$tab"),
            )
        }
    }
}

private val TAB_LABELS = mapOf("list" to "Discussions", "bijoux" to "Bijoux", "settings" to "Réglages")

/**
 * Android 13+: notifications need the user's consent, asked once after sign-in (the iPhone asks
 * at the same moment). Refused, the server still pushes and the app just shows nothing; the user
 * can turn them on later in the system settings.
 */
@Composable
private fun NotificationPermissionRequest() {
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
    val context = LocalContext.current
    val launcher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {}
    LaunchedEffect(Unit) {
        val prefs = context.getSharedPreferences("bije.prefs", Context.MODE_PRIVATE)
        val granted = ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
        if (granted || prefs.getBoolean(NOTIFICATIONS_ASKED_KEY, false)) return@LaunchedEffect
        prefs.edit().putBoolean(NOTIFICATIONS_ASKED_KEY, true).apply()
        launcher.launch(Manifest.permission.POST_NOTIFICATIONS)
    }
}

private const val NOTIFICATIONS_ASKED_KEY = "notifications.asked"
