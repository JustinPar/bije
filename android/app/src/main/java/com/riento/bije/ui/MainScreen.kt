package com.riento.bije.ui

import android.Manifest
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

/**
 * Logged in: the navigation bar on its three tabs, and the navigation between the list, a conversation, the Bijoux
 * and the settings. [openConversation]: a tapped notification's conversation (opened over the list, on its message
 * when it has one, #50) or Bijou, then [onConversationOpened].
 */
@Composable
fun MainScreen(
    live: LiveSession,
    services: AppServices,
    openConversation: MessageNotifications.Target? = null,
    onConversationOpened: () -> Unit = {},
) {
    val nav = rememberNavController()
    val context = LocalContext.current
    NotificationPermissionRequest()
    val onError: (Throwable) -> Unit = { Toast.makeText(context, UserFacingError.message(it), Toast.LENGTH_LONG).show() }
    // A session coroutine that failed (#288), such as a photo that could not be queued: a toast, not a crash.
    LaunchedEffect(live) { live.failures.collect { onError(it) } }
    val listFlow = remember(live) {
        combine(
            live.store.observeConversationList(live.me), live.store.observeSearchContext(live.me),
        ) { items, search -> ListContent(items, search, loaded = true) }
    }
    val list by listFlow.collectAsStateWithLifecycle(ListContent())
    val offline by live.connectivity.isOffline.collectAsStateWithLifecycle()
    val newPublicGroups by live.hasNewPublicGroups.collectAsStateWithLifecycle()
    // The leaderboard loaded by Infos (to know whether to offer « Classement »), shown by its page without asking again.
    val boards = remember(live) { mutableStateMapOf<String, LeaderboardResponse>() }
    // The Bijoux born in a conversation, as Infos had them: « Voir les N Bijoux » opens on them at once.
    val bornBijoux = remember(live) { mutableStateMapOf<String, List<BijouDto>>() }
    val bijouBadge by live.bijoux.badge.collectAsStateWithLifecycle()
    // The list's search of messages (#31) outlives a visit to a conversation: back on the list, it is as it was.
    val listScope = rememberCoroutineScope()
    // A 404 (an older server) is remembered for the rest of the process, by both.
    val messageSearch = remember(live) {
        MessageSearcher(listScope, availability = MessageSearch.SERVER) { q, before -> live.searchMessages(q, null, before) }
    }
    // « Demander à l'IA » about all my conversations, kept the same way: back from a source, the card is still there.
    val askAi = remember(live) { AskAiController(listScope, AskAi.SERVER) { q -> live.askAi(q, null) } }
    val route = nav.currentBackStackEntryAsState().value?.destination?.route

    CompositionLocalProvider(LocalMediaBaseUrl provides live.serverUrl) {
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
                    ConversationListScreen(
                        list, offline,
                        object : ListActions {
                            override fun open(conversationId: String) = nav.navigate("conversation/$conversationId")
                            override fun openMessage(conversationId: String, messageId: String, seq: Long) =
                                nav.navigate("conversation/$conversationId?message=${Uri.encode(messageId)}&seq=$seq")
                            override fun newConversation() = nav.navigate("new")
                            override fun publicGroups() = nav.navigate("public")
                            override suspend fun refresh() { live.syncNow() }
                            override suspend fun setMuted(conversationId: String, muted: Boolean) =
                                live.mute(conversationId, if (muted) MUTE_FOREVER else null)
                            override suspend fun setUnread(conversationId: String, unread: Boolean) =
                                if (unread) live.markUnread(conversationId) else live.markRead(conversationId)
                            override suspend fun startDirect(userId: String) = live.createConversation("direct", null, listOf(userId))
                        },
                        hasNewPublicGroups = newPublicGroups,
                        messageSearch = messageSearch,
                        askAi = askAi,
                        onError = onError,
                    )
                }
                // `message`: a tapped notification's message, the list opens on it (#50); `seq`: its seq when known (a
                // result of the list's search, #31), where loading older history stops.
                composable(
                    "conversation/{id}?message={message}&seq={seq}",
                    arguments = listOf(
                        navArgument("message") { type = NavType.StringType; nullable = true; defaultValue = null },
                        navArgument("seq") { type = NavType.StringType; nullable = true; defaultValue = null },
                    ),
                ) { entry ->
                    val id = entry.arguments?.getString("id") ?: return@composable
                    ConversationScreen(
                        live, id, onBack = { nav.popBackStack() }, onOpenDetails = { nav.navigate("details/$id") },
                        focusMessageId = entry.arguments?.getString("message"),
                        focusSeq = entry.arguments?.getString("seq")?.toLongOrNull(),
                        onOpenBijou = { nav.navigate("bijou/$it") },
                        // A result of the search from one of its Bijoux' discussions: there, on the message.
                        onOpenMessage = { conversation, message, seq ->
                            nav.navigate("conversation/$conversation?message=${Uri.encode(message)}&seq=$seq")
                        },
                        onCreateBijou = { suggestion ->
                            nav.navigate("bijoux/new?origin=$id" + (suggestion?.let { "&suggestion=${it.id}" } ?: ""))
                        },
                        onCreateBijouTitled = { title, startsAt ->
                            nav.navigate("bijoux/new?origin=$id&title=${Uri.encode(title)}" + (startsAt?.let { "&starts=${it.toEpochMilli()}" } ?: ""))
                        },
                        onCreatePoll = { question -> nav.navigate("poll/new/$id?question=${Uri.encode(question)}") },
                    )
                }
                // « Sondage » of the « + » menu and « /sondage <question> » (#267): sent, the form closes back to the conversation.
                composable(
                    "poll/new/{id}?question={question}",
                    arguments = listOf(navArgument("question") { type = NavType.StringType; defaultValue = "" }),
                ) { entry ->
                    val id = entry.arguments?.getString("id") ?: return@composable
                    PollFormScreen(
                        entry.arguments?.getString("question").orEmpty(),
                        onSend = { p -> live.sendPoll(id, p.question, p.options, p.multiple, p.anonymous, p.allowAdd, p.closesAt) },
                        onDone = { nav.popBackStack() }, onDismiss = { nav.popBackStack() },
                    )
                }
                composable("details/{id}") { entry ->
                    val id = entry.arguments?.getString("id") ?: return@composable
                    ConversationDetailsScreen(
                        live, id, onBack = { nav.popBackStack() },
                        onQuickReactions = { nav.navigate("quick/$id") },
                        onLeaderboard = { nav.navigate("leaderboard/$id") },
                        onLeaderboardLoaded = { boards[id] = it },
                        onAiMemory = { nav.navigate("memory/$id") },
                        onSharedMedia = { nav.navigate("shared/$id") },
                        onLeft = { nav.popBackStack("list", inclusive = false) },
                        onOpenBijou = { nav.navigate("bijou/$it") },
                        onAllBijoux = { bornBijoux[id] = it; nav.navigate("details/$id/bijoux") },
                    )
                }
                composable("details/{id}/bijoux") { entry ->
                    val id = entry.arguments?.getString("id") ?: return@composable
                    ConversationBijouxScreen(live, id, bornBijoux[id], onOpenBijou = { nav.navigate("bijou/$it") }) { nav.popBackStack() }
                }
                composable("shared/{id}") { entry ->
                    val id = entry.arguments?.getString("id") ?: return@composable
                    SharedMediaScreen(live, id) { nav.popBackStack() }
                }
                composable("leaderboard/{id}") { entry ->
                    val id = entry.arguments?.getString("id") ?: return@composable
                    LeaderboardScreen(live, id, boards[id]) { nav.popBackStack() }
                }
                composable("quick/{id}") { entry ->
                    val id = entry.arguments?.getString("id") ?: return@composable
                    QuickReactionsHubScreen(live, id, onOpen = { scope ->
                        nav.navigate(if (scope is QuickReactions.Scope.Group) "quick/group/$id" else "quick/mine/$id")
                    }) { nav.popBackStack() }
                }
                composable("memory/{id}") { entry ->
                    val id = entry.arguments?.getString("id") ?: return@composable
                    AiMemoryScreen(live, id) { nav.popBackStack() }
                }
                composable("quick/mine/{id}") { entry ->
                    QuickReactionsScreen(live, QuickReactions.Scope.MineIn(entry.arguments?.getString("id")!!)) { nav.popBackStack() }
                }
                composable("quick/group/{id}") { entry ->
                    QuickReactionsScreen(live, QuickReactions.Scope.Group(entry.arguments?.getString("id")!!)) { nav.popBackStack() }
                }
                composable("bijoux") {
                    BijouxScreen(live, onOpen = { nav.navigate("bijou/$it") }, onCreate = { nav.navigate("bijoux/new") })
                }
                composable("bijou/{id}") { entry ->
                    val id = entry.arguments?.getString("id") ?: return@composable
                    var sharing by remember { mutableStateOf<BijouDto?>(null) }
                    var inviting by remember { mutableStateOf<BijouDto?>(null) }
                    BijouScreen(
                        live, id,
                        onOpenConversation = { nav.navigate("conversation/$it") },
                        onOpenDetails = { nav.navigate("details/$it") },
                        onEdit = { nav.navigate("bijou/$id/edit") }, onShare = { sharing = it }, onInvite = { inviting = it },
                        onBack = { nav.popBackStack() }, calendar = services.calendar,
                    )
                    sharing?.let { b ->
                        BijouShareSheet(live, b, onShared = { conversation -> sharing = null; nav.navigate("conversation/$conversation") }) { sharing = null }
                    }
                    inviting?.let { b -> BijouInviteSheet(live, b) { inviting = null } }
                }
                // A new Bijou: from a conversation (its card goes there, the form closes back to it), a suggestion, or the tab.
                composable(
                    "bijoux/new?origin={origin}&suggestion={suggestion}&title={title}&starts={starts}",
                    arguments = listOf(
                        navArgument("origin") { type = NavType.StringType; nullable = true; defaultValue = null },
                        navArgument("suggestion") { type = NavType.StringType; nullable = true; defaultValue = null },
                        navArgument("title") { type = NavType.StringType; nullable = true; defaultValue = null },
                        // « /bijou » (#319): the moment read in its text, in epoch milliseconds.
                        navArgument("starts") { type = NavType.StringType; nullable = true; defaultValue = null },
                    ),
                ) { entry ->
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
                            if (origin != null) nav.popBackStack() else nav.navigate("bijou/${created.id}") { popUpTo("bijoux") }
                        },
                        onDismiss = { nav.popBackStack() },
                    )
                }
                composable("bijou/{id}/edit") { entry ->
                    val id = entry.arguments?.getString("id") ?: return@composable
                    val bijou = remember(id) { live.store.bijou(id) }
                    if (bijou == null) LaunchedEffect(id) { nav.popBackStack() }
                    else BijouComposer(
                        live, BijouComposerMode.Edit(bijou), onDone = { nav.popBackStack() }, onDismiss = { nav.popBackStack() },
                        onManageOrganizers = { nav.navigate("details/${it.conversationId}") },
                    )
                }
                composable("settings/calendar") { CalendarFeedScreen(live) { nav.popBackStack() } }
                composable("settings/reminders") { RemindersScreen(live) { nav.popBackStack() } }
                composable("settings/invite") { InvitesScreen(live) { nav.popBackStack() } }
                composable("settings") {
                    SettingsScreen(
                        live, onBack = null,
                        onCalendarFeed = { nav.navigate("settings/calendar") },
                        onReminders = { nav.navigate("settings/reminders") },
                        onMessageStyle = { nav.navigate("settings/style") },
                        onQuickReactions = { nav.navigate("settings/quick") },
                        onMyStats = { nav.navigate("settings/stats") },
                        onLogout = { services.session.logout() },
                        onDeleteAccount = { nav.navigate("settings/delete") },
                        onBlockedPeople = { nav.navigate("settings/blocked") },
                        onInvite = { nav.navigate("settings/invite") },
                    )
                }
                composable("settings/blocked") { BlockedPeopleScreen(live) { nav.popBackStack() } }
                // Success ends the session: the app goes back to onboarding on its own.
                composable("settings/delete") {
                    DeleteAccountScreen(
                        onBack = { nav.popBackStack() }, onDelete = { services.session.deleteAccount(it) },
                        onError = { Toast.makeText(context, UserFacingError.deleteAccountMessage(it), Toast.LENGTH_LONG).show() },
                    )
                }
                composable("settings/style") { MessageStyleScreen(live) { nav.popBackStack() } }
                composable("settings/quick") { QuickReactionsScreen(live, QuickReactions.Scope.Mine) { nav.popBackStack() } }
                composable("settings/stats") { MyStatsScreen(live) { nav.popBackStack() } }
                composable("new") {
                    NewConversationScreen(live, onBack = { nav.popBackStack() }, onJoinPublic = { nav.navigate("public") }) { id ->
                        nav.navigate("conversation/$id") { popUpTo("list") }
                    }
                }
                // Joined or opened: back from the conversation returns to the list.
                composable("public") {
                    PublicGroupsScreen(live, onBack = { nav.popBackStack() }) { id ->
                        nav.navigate("conversation/$id") { popUpTo("list") }
                    }
                }
            }
        }
    }
    // « Conditions d'utilisation » (#3): over everything until accepted, once per account.
    val settings by remember(live) { live.store.observeSettings() }.collectAsStateWithLifecycle(MySettings())
    if (Terms.mustAccept(settings)) TermsDialog(live.serverUrl) { live.acceptTerms() }
    // After the NavHost, so its graph is set. Back from the conversation returns to the list.
    // MainActivity is exported (launcher, invite and Bijou links): an intent from another app could name any
    // id, so only a conversation of this account is opened. Already open, it opens again (a new
    // entry), so the jump to the message happens there too.
    LaunchedEffect(openConversation) {
        val target = openConversation ?: return@LaunchedEffect
        if (target is MessageNotifications.Target.Bijou) {
            // The page asks the server itself: a Bijou I may not see closes with its message.
            nav.navigate("bijou/${Uri.encode(target.bijouId)}") { popUpTo("list") }
            onConversationOpened()
            return@LaunchedEffect
        }
        target as MessageNotifications.Target.Conversation
        val id = target.conversationId
        val known = withContext(Dispatchers.IO) {
            runCatching { live.store.readPositions(live.me).containsKey(id) }.getOrDefault(false)
        }
        val route = target.messageId?.let { "conversation/$id?message=${Uri.encode(it)}" } ?: "conversation/$id"
        if (known) nav.navigate(route) { popUpTo("list") }
        onConversationOpened()
    }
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
