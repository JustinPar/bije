package com.riento.bije.ui.list

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.material3.FilterChip
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.key
import com.riento.bije.kit.accounts.ListFilter
import com.riento.bije.kit.accounts.ServerBadge
import com.riento.bije.ui.components.CornerBadge
import com.riento.bije.ui.components.LocalMediaBaseUrl
import com.riento.bije.ui.components.ServerBadgeView
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Chat
import androidx.compose.material.icons.filled.Create
import androidx.compose.material.icons.filled.DateRange
import androidx.compose.material.icons.filled.Groups
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.MarkChatRead
import androidx.compose.material.icons.filled.MarkChatUnread
import androidx.compose.material.icons.filled.NotificationsOff
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.PlainTooltip
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TooltipAnchorPosition
import androidx.compose.material3.TooltipBox
import androidx.compose.material3.TooltipDefaults
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.rememberTooltipState
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.riento.bije.kit.coroutines.launchReporting
import com.riento.bije.kit.model.BotUser
import com.riento.bije.kit.presentation.AskAiState
import com.riento.bije.kit.presentation.ConversationKind
import com.riento.bije.kit.presentation.ConversationSearch
import com.riento.bije.kit.presentation.DateLabels
import com.riento.bije.kit.presentation.MarkUnread
import com.riento.bije.kit.presentation.MessageSearch
import com.riento.bije.kit.presentation.MessageSearchResults
import com.riento.bije.kit.presentation.MessageText
import com.riento.bije.kit.presentation.PublicGroups
import com.riento.bije.kit.presentation.SearchContext
import com.riento.bije.kit.presentation.BubbleSwipe
import com.riento.bije.kit.session.AskAiController
import com.riento.bije.kit.session.MessageSearcher
import com.riento.bije.kit.store.ConversationListItem
import com.riento.bije.kit.store.UserRecord
import com.riento.bije.ui.components.AskAiItem
import com.riento.bije.ui.components.Avatar
import com.riento.bije.ui.components.AvatarKind
import com.riento.bije.ui.components.SearchMoreProgress
import com.riento.bije.ui.components.SearchStatus
import com.riento.bije.ui.components.searchExcerpt
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.Sizes
import com.riento.bije.ui.theme.Spacing
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import kotlin.math.roundToInt

/** What the list shows, in one value. */
data class ListContent(
    val items: List<ConversationListItem> = emptyList(),
    val search: SearchContext = SearchContext(),
    val loaded: Boolean = false,
    /** With two accounts or more (multi-server): each conversation's server badge, by conversation id. */
    val badges: Map<String, ServerBadge> = emptyMap(),
    /** Each conversation's server address, for its photos (`GET /media/…` of its own server). */
    val mediaBases: Map<String, String> = emptyMap(),
    /** « Tous » then one per server; empty with a single account. */
    val filters: List<ListFilter> = emptyList(),
    /** Each server's badge, by account id, for the filters. */
    val serverBadges: Map<String, ServerBadge> = emptyMap(),
    /** The chosen filter's account; null for « Tous ». */
    val selectedFilter: String? = null,
    /** With « Tous » and two accounts or more: the search's results, grouped by server. */
    val searchGroups: List<SearchGroup> = emptyList(),
)

/** One server's part of a search on « Tous » (multi-server): its conversations, its search context, its messages. */
data class SearchGroup(
    val accountId: String,
    val badge: ServerBadge,
    val items: List<ConversationListItem>,
    val search: SearchContext,
    val messageSearch: MessageSearcher? = null,
)

/** What the list asks for; [com.riento.bije.ui.MainScreen] wires it to the live session. */
interface ListActions {
    fun open(conversationId: String)
    /** A result of the search of messages (#31): the conversation, opened on the message ([seq] stops the loading). */
    fun openMessage(conversationId: String, messageId: String, seq: Long) = open(conversationId)
    fun newConversation()
    /** « Groupes publics », next to the pencil. */
    fun publicGroups()
    suspend fun refresh()
    suspend fun setMuted(conversationId: String, muted: Boolean)
    /** « Non lu » ([unread]) or « Lu », from the swipe or the long-press menu. */
    suspend fun setUnread(conversationId: String, unread: Boolean)
    suspend fun startDirect(userId: String): String

    /** A filter chosen (multi-server): an account, or null for « Tous ». */
    fun selectFilter(accountId: String?) {}
}

/**
 * The iPhone's `ConversationListView`: most recent first, search, mute on long press,
 * « Non lu » / « Lu » on a swipe to the right (and on long press). [hasNewPublicGroups]: the dot on
 * « Groupes publics », next to the pencil. [messageSearch]: the search's « Messages » section (#31), none without it;
 * [askAi]: « Demander à l'IA » at the top of the search's results, none without it.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ConversationListScreen(
    content: ListContent, isOffline: Boolean, actions: ListActions, hasNewPublicGroups: Boolean = false,
    messageSearch: MessageSearcher? = null, askAi: AskAiController? = null, onError: (Throwable) -> Unit,
) {
    var query by rememberSaveable { mutableStateOf("") }
    var refreshing by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val trimmed = query.trim()
    fun run(block: suspend () -> Unit) = scope.launchReporting(onError) { block() }
    // The messages holding every word (#31): from 2 characters, after the pause in typing; kept by the caller while a
    // conversation is open, so the same query asks nothing again on the way back.
    val noMessageSearch = remember { MutableStateFlow(MessageSearchResults()) }
    val messages by (messageSearch?.state ?: noMessageSearch).collectAsStateWithLifecycle()
    LaunchedEffect(query, messageSearch) { messageSearch?.search(query) }
    // « Demander à l'IA » about all my conversations: the row follows the field, a new question brings it back, an
    // emptied field forgets the card; kept by the caller like the search of messages.
    val noAskAi = remember { MutableStateFlow(AskAiState()) }
    val ask by (askAi?.state ?: noAskAi).collectAsStateWithLifecycle()
    LaunchedEffect(query, askAi) { askAi?.update(query) }
    // A result of a conversation this device does not hold (yet) is left out, as on the web: it would open on nothing.
    val known = content.items.associateBy { it.id }
    val visibleHits = messages.hits.filter { it.message.conversationId in known }
    // Pages of results all left out: nothing to show, the search over, as for no result at all.
    val noVisibleHits = messages.phase == MessageSearchResults.Phase.RESULTS && visibleHits.isEmpty() && !messages.hasMore
    val noMessages = messages.foundNothing || noVisibleHits
    // No row to scroll near the bottom of: the next page at once, until one shows or the end.
    val needsNextPage = trimmed.isNotEmpty() && visibleHits.isEmpty() && messages.canLoadMore
    LaunchedEffect(needsNextPage, messages.nextBefore) { if (needsNextPage) messageSearch?.loadMore() }
    // Multi-server, « Tous »: each server's search of messages, its results under its own heading.
    val groups = content.searchGroups
    val groupMessages = groups.map { g -> key(g.accountId) { (g.messageSearch?.state ?: noMessageSearch).collectAsStateWithLifecycle().value } }
    LaunchedEffect(query, groups.map { it.accountId }) { groups.forEach { it.messageSearch?.search(query) } }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Bije", fontWeight = FontWeight.Bold) },
                actions = {
                    PublicGroupsButton(hasNewPublicGroups, actions::publicGroups)
                    IconButton(actions::newConversation, Modifier.testTag("list.new").semantics { contentDescription = "Nouvelle conversation" }) {
                        Icon(Icons.Filled.Create, null)
                    }
                },
            )
        },
    ) { padding ->
        PullToRefreshBox(
            refreshing, { refreshing = true; scope.launch { actions.refresh(); refreshing = false } },
            Modifier.padding(padding).fillMaxSize(),
        ) {
            LazyColumn(Modifier.fillMaxSize().testTag("list")) {
                if (isOffline) item("offline") { OfflineBanner() }
                item("search") {
                    OutlinedTextField(
                        query, { query = it },
                        Modifier.fillMaxWidth().padding(horizontal = Spacing.l, vertical = Spacing.xs).testTag("list.search"),
                        placeholder = { Text("Rechercher") }, singleLine = true,
                        leadingIcon = { Icon(Icons.Filled.Search, null) },
                        shape = RoundedCornerShape(24.dp),
                    )
                }
                if (content.filters.isNotEmpty()) {
                    item("filters") { FilterRow(content, actions::selectFilter) }
                }
                if (trimmed.isNotEmpty() && groups.isNotEmpty()) {
                    groupedResults(trimmed, groups, groupMessages, content, actions, ::run) { query = "" }
                } else if (trimmed.isNotEmpty()) {
                    val results = ConversationSearch.results(trimmed, content.items, content.search)
                    fun openMessage(hit: MessageSearch.Hit) = actions.openMessage(hit.message.conversationId, hit.message.id, hit.message.seq)
                    // First of all, even when the words find nothing: that is where it helps most.
                    if (askAi != null && ask.shows(messages.phase)) {
                        item("ask") {
                            AskAiItem(ask, askAi::ask, shown = { known.containsKey(it.message.conversationId) }) { source ->
                                known[source.message.conversationId]?.let { item ->
                                    MessageResultRow(source, "", item, tag = "search.ask.source.${source.message.id}") { openMessage(source) }
                                }
                            }
                        }
                    }
                    // Only once the three sections are empty and the search of messages is over.
                    val nothingFound = results.isEmpty && noMessages
                    if (nothingFound) item("none") { Hint("Aucun résultat pour « $trimmed »") }
                    // People first (my direct conversations, then the others), then groups with the members found (#46).
                    if (results.directs.isNotEmpty() || results.people.isNotEmpty()) {
                        item("h-people") { SectionTitle("Personnes") }
                        items(results.directs, key = { "c" + it.id }) { Row(it, actions, ::run, badge = content.badges[it.id], mediaBase = content.mediaBases[it.id]) }
                        items(results.people, key = { "p" + it.id }) { user ->
                            PersonRow(user) {
                                run {
                                    val id = actions.startDirect(user.id)
                                    query = ""
                                    actions.open(id)
                                }
                            }
                        }
                    }
                    if (results.groups.isNotEmpty()) {
                        item("h-groups") { SectionTitle("Groupes") }
                        items(results.groups, key = { "c" + it.item.id }) {
                            Row(it.item, actions, ::run, it.members, badge = content.badges[it.item.id], mediaBase = content.mediaBases[it.item.id])
                        }
                    }
                    // « Aucun résultat » stands alone: no empty « Messages » under it.
                    if (messageSearch != null && messages.showsSection && !nothingFound) {
                        item("h-messages") { SectionTitle(MessageSearch.SECTION) }
                        (messages.status(inConversation = false) ?: MessageSearch.NO_MESSAGES.takeIf { noVisibleHits })?.let { status ->
                            item("messages-status") { SearchStatus(status, if (messages.offersRetry) messageSearch::retry else null) }
                        }
                        itemsIndexed(visibleHits, key = { _, hit -> "m" + hit.message.id }) { index, hit ->
                            // Near the bottom: the next page.
                            if (index >= visibleHits.size - 3) LaunchedEffect(hit.message.id, messages.hits.size) { messageSearch.loadMore() }
                            val item = known[hit.message.conversationId]
                            if (item != null) {
                                MessageResultRow(hit, messages.query, item) { openMessage(hit) }
                            }
                        }
                        messages.moreError?.let { error -> item("messages-more-error") { SearchStatus(error, messageSearch::retry) } }
                        if (messages.loadingMore) item("messages-more") { SearchMoreProgress() }
                    }
                } else {
                    items(content.items, key = { it.id }) { Row(it, actions, ::run, badge = content.badges[it.id], mediaBase = content.mediaBases[it.id]) }
                }
            }
            if (content.loaded && content.items.isEmpty() && trimmed.isEmpty()) {
                EmptyState("Pas encore de conversation", "Touche le crayon pour écrire à quelqu'un.")
            }
        }
    }
}

@Composable
private fun Row(
    item: ConversationListItem, actions: ListActions, run: (suspend () -> Unit) -> Any, members: List<String> = emptyList(),
    badge: ServerBadge? = null, mediaBase: String? = null,
) {
    if (mediaBase != null && mediaBase != LocalMediaBaseUrl.current) {
        CompositionLocalProvider(LocalMediaBaseUrl provides mediaBase) { Row(item, actions, run, members, badge, null) }
        return
    }
    var menu by remember { mutableStateOf(false) }
    val mark = MarkUnread.action(item.unreadCount, item.markedUnread)
    val toggleMark = { run { actions.setUnread(item.id, mark == MarkUnread.Action.MARK_UNREAD) }; Unit }
    Box {
        SwipeToMark(mark, toggleMark) { swipe ->
            ConversationRow(
                item, onClick = { actions.open(item.id) }, onLongClick = { menu = true }, members = members, badge = badge,
                // TalkBack cannot swipe: the same action, on the row.
                modifier = swipe.semantics { customActions = listOf(CustomAccessibilityAction(mark.menuLabel) { toggleMark(); true }) },
            )
        }
        DropdownMenu(menu, { menu = false }) {
            DropdownMenuItem({ Text(mark.menuLabel) }, { menu = false; toggleMark() })
            DropdownMenuItem(
                { Text(if (item.isMuted) "Réactiver" else "Sourdine") },
                { menu = false; run { actions.setMuted(item.id, !item.isMuted) } },
            )
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
/** [members]: found by a search in this group, « avec Martin Dupont, Martin Leroy » under the title. */
fun ConversationRow(
    item: ConversationListItem, onClick: () -> Unit, modifier: Modifier = Modifier, onLongClick: () -> Unit = {},
    members: List<String> = emptyList(),
    /** Multi-server: the server's badge on the corner of the avatar. */
    badge: ServerBadge? = null,
) {
    val palette = Bije.palette
    Row(
        modifier.fillMaxWidth().combinedClickable(onClick = onClick, onLongClick = onLongClick)
            .padding(horizontal = Spacing.l, vertical = Spacing.s).testTag("row-${item.id}"),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(Spacing.m),
    ) {
        Box {
            Avatar(if (item.isGroup) AvatarKind.Group else AvatarKind.Person(item.title), item.avatarMediaId, Sizes.listAvatar, emoji = item.avatarEmoji)
            CornerBadge(badge, Sizes.listAvatar)
        }
        Column(Modifier.weight(1f)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                if (item.kind.hasIcon) {
                    ConversationKindIcon(item.kind)
                    Spacer(Modifier.width(Spacing.xs))
                }
                // Only a private group and a Bijou's discussion have an icon: TalkBack still says what the others are.
                val spokenKind = if (!item.kind.hasIcon) Modifier.semantics { contentDescription = "${item.kind.spoken}, ${item.title}" } else Modifier
                Text(item.title, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false).then(spokenKind))
                if (item.isMuted) {
                    Spacer(Modifier.width(Spacing.xs))
                    Icon(Icons.Filled.NotificationsOff, "en sourdine", Modifier.size(14.dp), tint = palette.secondaryText)
                }
                Spacer(Modifier.weight(1f).widthIn(min = Spacing.s))
                item.lastMessage?.let {
                    Text(
                        DateLabels.listTimestamp(it.date), style = MaterialTheme.typography.labelMedium,
                        color = if (MarkUnread.looksUnread(item.unreadCount, item.markedUnread)) palette.primary else palette.secondaryText,
                    )
                }
            }
            if (members.isNotEmpty()) {
                Text(
                    "avec ${members.joinToString(", ")}", style = MaterialTheme.typography.bodyMedium,
                    fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis,
                )
            }
            Row(verticalAlignment = Alignment.Top) {
                Text(
                    item.lastMessage?.let { MessageText.listPreview(it, item.isGroup) } ?: "Aucun message",
                    style = MaterialTheme.typography.bodyMedium, color = palette.secondaryText, maxLines = if (members.isEmpty()) 2 else 1,
                    overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f),
                )
                if (item.unreadCount > 0) {
                    Spacer(Modifier.width(Spacing.s))
                    UnreadBadge(item.unreadCount)
                } else if (MarkUnread.showsDot(item.unreadCount, item.markedUnread)) {
                    Spacer(Modifier.width(Spacing.s))
                    MarkedUnreadDot()
                }
            }
        }
    }
}

/**
 * « Groupes publics » (docs/superpowers/specs/2026-10-20-public-groups-discovery-design.md): opens the list of
 * public groups, with a red dot, without a number, while a group is new to me. Long press: its tooltip.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun PublicGroupsButton(hasNewGroups: Boolean, onClick: () -> Unit) {
    TooltipBox(
        TooltipDefaults.rememberTooltipPositionProvider(TooltipAnchorPosition.Below),
        tooltip = { PlainTooltip { Text(PublicGroups.TITLE) } },
        state = rememberTooltipState(),
    ) {
        IconButton(onClick, Modifier.testTag("list.publicGroups").semantics { contentDescription = PublicGroups.buttonLabel(hasNewGroups) }) {
            Box {
                Icon(Icons.Filled.Groups, null)
                if (hasNewGroups) NewGroupsDot(Modifier.align(Alignment.TopEnd).offset(x = 4.dp, y = (-4).dp))
            }
        }
    }
}

/** A 9 dp red dot in a 2 dp ring of the bar's colour, so it reads on top of the icon. */
@Composable
private fun NewGroupsDot(modifier: Modifier) = Box(
    // The top bar is drawn on the surface colour.
    modifier.size(13.dp).background(MaterialTheme.colorScheme.surface, CircleShape).padding(2.dp)
        .background(Bije.palette.notificationDot, CircleShape).testTag("list.publicGroups.dot"),
)

/** A lock before a private group's name (#15), a calendar before a Bijou's discussion; nothing for a public group or a direct message. */
@Composable
fun ConversationKindIcon(kind: ConversationKind, modifier: Modifier = Modifier) {
    val icon = when (kind) {
        ConversationKind.PrivateGroup -> Icons.Filled.Lock
        ConversationKind.Bijou -> Icons.Filled.DateRange
        ConversationKind.PublicGroup, ConversationKind.Direct -> return
    }
    Icon(icon, kind.spoken, modifier.size(16.dp), tint = Bije.palette.secondaryText)
}

@Composable
fun UnreadBadge(count: Long) {
    Box(
        Modifier.widthIn(min = 22.dp).background(Bije.palette.primary, CircleShape).padding(horizontal = 6.dp, vertical = 2.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(if (count > 99) "99+" else count.toString(), color = Bije.palette.onBrand, style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.Bold)
    }
}

/** « Marquer comme non lu » with nothing unread: the badge's colour and place, without a number. */
@Composable
private fun MarkedUnreadDot() = Box(
    Modifier.padding(top = 3.dp).size(14.dp).background(Bije.palette.primary, CircleShape)
        .semantics { contentDescription = MarkUnread.DOT_DESCRIPTION },
)

/**
 * A row swiped to the right offers [action] (« Non lu » / « Lu »), like WhatsApp: the row follows the
 * finger, resists past the threshold and comes back on release; released past it, [onSwipe] runs. The
 * row is never dismissed. Same gesture rule as swipe-to-reply ([BubbleSwipe]): a vertical scroll or a
 * leftward drag never moves it. [content] gets the modifier that moves the row and reads the gesture.
 */
/** A conversation row has a single action, swiped to the right. */
private val ONLY_RIGHT = setOf(BubbleSwipe.Direction.RIGHT)

@Composable
private fun SwipeToMark(action: MarkUnread.Action, onSwipe: () -> Unit, content: @Composable (Modifier) -> Unit) {
    val palette = Bije.palette
    val haptics = LocalHapticFeedback.current
    val swipe = remember { BubbleSwipe() }
    var offset by remember { mutableFloatStateOf(0f) }
    var armed by remember { mutableStateOf(false) }
    val shown by animateFloatAsState(offset, label = "markSwipe")
    val currentOnSwipe by rememberUpdatedState(onSwipe)
    Box {
        if (shown > 0.5f) {
            Box(
                Modifier.matchParentSize().background(palette.primary.copy(alpha = if (armed) 1f else 0.6f)),
                contentAlignment = Alignment.CenterStart,
            ) {
                Column(Modifier.width(BubbleSwipe.MAX_OFFSET.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                    Icon(if (action == MarkUnread.Action.MARK_UNREAD) Icons.Filled.MarkChatUnread else Icons.Filled.MarkChatRead, null, tint = palette.onBrand)
                    Text(action.swipeLabel, color = palette.onBrand, style = MaterialTheme.typography.labelSmall, fontWeight = FontWeight.SemiBold)
                }
            }
        }
        content(
            Modifier.offset { IntOffset(shown.roundToInt(), 0) }
                .background(MaterialTheme.colorScheme.background)
                .pointerInput(Unit) {
                    var dx = 0f
                    fun rest() {
                        offset = 0f
                        armed = false
                    }
                    detectHorizontalDragGestures(
                        onDragStart = { dx = 0f },
                        onDragEnd = {
                            if (swipe.end() != null) currentOnSwipe()
                            rest()
                        },
                        onDragCancel = { swipe.end(); rest() },
                    ) { change, amount ->
                        dx += amount
                        if (swipe.update(dx.toDp().value.toDouble(), 0.0, ONLY_RIGHT)) haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                        offset = swipe.offset.dp.toPx()
                        armed = swipe.isArmed
                        if (swipe.direction != null) change.consume()
                    }
                },
        )
    }
}

@Composable
private fun PersonRow(user: UserRecord, onClick: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().combinedClickable(onClick = onClick).padding(horizontal = Spacing.l, vertical = Spacing.s)
            .testTag("search.person.${user.id}"),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.m),
    ) {
        Avatar(user, Sizes.listAvatar)
        Text(user.displayName, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
        Icon(Icons.Filled.Create, "Démarrer une conversation", tint = Bije.palette.secondaryText)
    }
}

/**
 * A message found (#31), or cited by « Demander à l'IA » (an empty [query]: nothing in bold): the conversation's photo,
 * title and date; under them the excerpt, the words of [query] in bold, after « Toi : » for mine and the author's name
 * in a group. [item]: its conversation in the list.
 */
@Composable
private fun MessageResultRow(
    hit: MessageSearch.Hit, query: String, item: ConversationListItem, tag: String = "search.message.${hit.message.id}", onClick: () -> Unit,
) {
    val palette = Bije.palette
    val isGroup = item.isGroup
    val title = item.title
    Row(
        Modifier.fillMaxWidth().clickable(onClick = onClick).padding(horizontal = Spacing.l, vertical = Spacing.s)
            .testTag(tag),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(Spacing.m),
    ) {
        Avatar(if (isGroup) AvatarKind.Group else AvatarKind.Person(title), item.avatarMediaId, Sizes.listAvatar, emoji = item.avatarEmoji)
        Column(Modifier.weight(1f)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    title, Modifier.weight(1f), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold,
                    maxLines = 1, overflow = TextOverflow.Ellipsis,
                )
                Spacer(Modifier.width(Spacing.s))
                Text(DateLabels.listTimestamp(hit.message.createdAt), style = MaterialTheme.typography.labelMedium, color = palette.secondaryText)
            }
            Text(
                searchExcerpt(hit, query, MessageSearch.listPrefix(hit, isGroup)), style = MaterialTheme.typography.bodyMedium,
                color = palette.secondaryText, maxLines = 2, overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

@Composable
private fun SectionTitle(text: String) = Text(
    text, Modifier.padding(start = Spacing.l, top = Spacing.m, bottom = Spacing.xs),
    style = MaterialTheme.typography.titleSmall, color = Bije.palette.secondaryText,
)

@Composable
private fun Hint(text: String) = Text(
    text, Modifier.padding(horizontal = Spacing.l, vertical = Spacing.s),
    style = MaterialTheme.typography.bodyMedium, color = Bije.palette.secondaryText,
)

@Composable
fun OfflineBanner() = Text(
    "Hors ligne : les messages partiront dès le retour du réseau", Modifier.fillMaxWidth().background(Bije.palette.secondaryText).padding(Spacing.xs).testTag("offline"),
    color = Bije.palette.onBrand, style = MaterialTheme.typography.labelMedium,
    textAlign = androidx.compose.ui.text.style.TextAlign.Center,
)

@Composable
fun EmptyState(title: String, message: String, icon: androidx.compose.ui.graphics.vector.ImageVector = Icons.AutoMirrored.Filled.Chat) {
    Column(Modifier.fillMaxSize().padding(Spacing.xl), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
        Icon(icon, null, Modifier.size(48.dp), tint = Bije.palette.secondaryText)
        Spacer(Modifier.size(Spacing.m))
        Text(title, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
        Text(message, style = MaterialTheme.typography.bodyMedium, color = Bije.palette.secondaryText, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
    }
}

/** « Tous » then one chip per server, with its badge and its unread conversations (multi-server). */
@Composable
private fun FilterRow(content: ListContent, onSelect: (String?) -> Unit) {
    LazyRow(
        Modifier.fillMaxWidth().testTag("list.filters"), contentPadding = PaddingValues(horizontal = Spacing.l),
        horizontalArrangement = Arrangement.spacedBy(Spacing.s),
    ) {
        items(content.filters, key = { it.accountId ?: "all" }) { filter ->
            val badge = filter.accountId?.let { content.serverBadges[it] }
            FilterChip(
                selected = filter.accountId == content.selectedFilter, onClick = { onSelect(filter.accountId) },
                label = { Text(if (filter.unread > 0) "${filter.label} ${filter.unread}" else filter.label) },
                leadingIcon = badge?.let { b -> { ServerBadgeView(b, 18.dp) } },
                modifier = Modifier.testTag("list.filter.${filter.accountId ?: "all"}")
                    .semantics { contentDescription = filter.label + if (filter.unread > 0) ", ${filter.unread} non lues" else "" },
            )
        }
    }
}

/** A server's heading in the grouped search: its badge and its name. */
@Composable
private fun ServerHeading(badge: ServerBadge) = Row(
    Modifier.fillMaxWidth().padding(start = Spacing.l, top = Spacing.l, bottom = Spacing.xs).testTag("search.server.${badge.accountId}"),
    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.s),
) {
    ServerBadgeView(badge, 20.dp)
    Text(badge.name, style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.Bold)
}

/** The search on « Tous » with two servers or more: each server's people, groups and messages under its heading. */
private fun LazyListScope.groupedResults(
    query: String, groups: List<SearchGroup>, messages: List<MessageSearchResults>, content: ListContent, actions: ListActions,
    run: (suspend () -> Unit) -> Any, clearQuery: () -> Unit,
) {
    var any = false
    var searching = false
    // « Demander à l'IA » asks one server (rule 14): choosing it puts its filter on, where the question waits.
    item("ask-pick") {
        Column(Modifier.fillMaxWidth().padding(horizontal = Spacing.l, vertical = Spacing.s).testTag("search.askPick")) {
            Text(com.riento.bije.ui.accounts.AccountTexts.ASK_AI_PICK, style = MaterialTheme.typography.bodyMedium, color = Bije.palette.secondaryText)
            Row(Modifier.horizontalScroll(rememberScrollState()).padding(top = Spacing.xs), horizontalArrangement = Arrangement.spacedBy(Spacing.s)) {
                groups.forEach { group ->
                    androidx.compose.material3.AssistChip(
                        onClick = { actions.selectFilter(group.accountId) },
                        label = { Text(group.badge.shortName) },
                        leadingIcon = { ServerBadgeView(group.badge, 18.dp) },
                        modifier = Modifier.testTag("search.askPick.${group.accountId}"),
                    )
                }
            }
        }
    }
    groups.forEachIndexed { index, group ->
        val results = ConversationSearch.results(query, group.items, group.search)
        val found = messages.getOrNull(index) ?: MessageSearchResults()
        val known = group.items.associateBy { it.id }
        val hits = found.hits.filter { it.message.conversationId in known }
        if (found.phase == MessageSearchResults.Phase.LOADING || found.loadingMore) searching = true
        if (results.isEmpty && hits.isEmpty()) return@forEachIndexed
        any = true
        val a = group.accountId
        val base = content.mediaBases.entries.firstOrNull { it.key in known }?.value
        item("g-$a") { ServerHeading(group.badge) }
        if (results.directs.isNotEmpty() || results.people.isNotEmpty()) {
            item("$a-h-people") { SectionTitle("Personnes") }
            items(results.directs, key = { "$a-c" + it.id }) { Row(it, actions, run, badge = group.badge, mediaBase = content.mediaBases[it.id]) }
            items(results.people, key = { "$a-p" + it.id }) { user ->
                CompositionLocalProvider(LocalMediaBaseUrl provides (base ?: LocalMediaBaseUrl.current)) {
                    PersonRow(user) {
                        run {
                            val id = actions.startDirect(user.id)
                            clearQuery()
                            actions.open(id)
                        }
                    }
                }
            }
        }
        if (results.groups.isNotEmpty()) {
            item("$a-h-groups") { SectionTitle("Groupes") }
            items(results.groups, key = { "$a-c" + it.item.id }) {
                Row(it.item, actions, run, it.members, badge = group.badge, mediaBase = content.mediaBases[it.item.id])
            }
        }
        if (hits.isNotEmpty()) {
            item("$a-h-messages") { SectionTitle(MessageSearch.SECTION) }
            itemsIndexed(hits, key = { _, hit -> "$a-m" + hit.message.id }) { i, hit ->
                if (i >= hits.size - 3) LaunchedEffect(hit.message.id, found.hits.size) { group.messageSearch?.loadMore() }
                known[hit.message.conversationId]?.let { item ->
                    CompositionLocalProvider(LocalMediaBaseUrl provides (content.mediaBases[item.id] ?: LocalMediaBaseUrl.current)) {
                        MessageResultRow(hit, found.query, item) { actions.openMessage(hit.message.conversationId, hit.message.id, hit.message.seq) }
                    }
                }
            }
            if (found.loadingMore) item("$a-more") { SearchMoreProgress() }
        }
    }
    if (!any && !searching) item("none") { Hint("Aucun résultat pour « $query »") }
}

@Suppress("unused")
private val botId = BotUser.ID
