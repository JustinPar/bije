package com.riento.bije.ui.bijoux

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.CompositionLocalProvider
import com.riento.bije.kit.accounts.ServerBadge
import com.riento.bije.ui.components.CornerBadge
import com.riento.bije.ui.components.LocalMediaBaseUrl
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.flow.map
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.DateRange
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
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
import androidx.compose.ui.unit.dp
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import com.riento.bije.kit.coroutines.suspendRunCatching
import com.riento.bije.kit.model.BijouDto
import com.riento.bije.kit.model.BijouWhen
import com.riento.bije.kit.presentation.BijouRules
import com.riento.bije.kit.session.LiveSession
import com.riento.bije.kit.session.UserFacingError
import com.riento.bije.kit.store.observeBijoux
import com.riento.bije.ui.list.EmptyState
import com.riento.bije.ui.list.OfflineBanner
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.Spacing
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.time.Instant

/** What the Bijoux tab shows, in one value. */
data class BijouxContent(
    /** [BijouWhen.UPCOMING] or [BijouWhen.PAST]. */
    val segment: String = BijouWhen.UPCOMING,
    val bijoux: List<BijouDto> = emptyList(),
    val now: Instant = Instant.now(),
    /** The first page is on its way and nothing is cached. */
    val loading: Boolean = false,
    /** Why the list could not be loaded (offline, an older server); null when it was. */
    val error: String? = null,
    val hasMore: Boolean = false,
    /** Multi-server: each Bijou's server badge, by Bijou id (empty with one account). */
    val badges: Map<String, ServerBadge> = emptyMap(),
    /** Each Bijou's server address, for its banner. */
    val mediaBases: Map<String, String> = emptyMap(),
)

interface BijouxActions {
    fun select(segment: String)
    fun open(bijouId: String)
    fun create()
    suspend fun refresh()
    fun loadMore()
}

/**
 * The Bijoux tab (iPhone `BijouxListView`): « À venir » (by day, week and month) and « Passés » (latest first),
 * the next page loading at the end of the list, « + » to create one. Multi-server: one agenda for every account of
 * [sessions], each Bijou with its server's badge when [badges] has them (two accounts or more).
 */
@Composable
fun BijouxScreen(
    sessions: Map<String, LiveSession>, badges: Map<String, ServerBadge> = emptyMap(),
    onOpen: (accountId: String, bijouId: String) -> Unit, onCreate: () -> Unit,
) {
    val scope = rememberCoroutineScope()
    val lives = sessions.entries.toList()
    var segment by rememberSaveable { mutableStateOf(BijouWhen.UPCOMING) }
    val clock = lives.firstOrNull()?.value?.bijoux?.clock ?: Instant::now
    var now by remember { mutableStateOf(clock()) }
    fun observe(which: String): Flow<List<Pair<String, BijouDto>>?> =
        if (lives.isEmpty()) flowOf(emptyList())
        else combine(lives.map { (id, live) -> live.store.observeBijoux(which) { live.bijoux.clock() }.map { list -> list.map { id to it } } }) { parts ->
            parts.toList().flatten()
        }
    val upcoming by remember(sessions) { observe(BijouWhen.UPCOMING) }.collectAsStateWithLifecycle(null)
    val past by remember(sessions) { observe(BijouWhen.PAST) }.collectAsStateWithLifecycle(null)
    val hasMore by remember(sessions) {
        if (lives.isEmpty()) flowOf(emptyMap()) else combine(lives.map { (id, live) -> live.bijoux.hasMore.map { id to it } }) { it.toMap() }
    }.collectAsStateWithLifecycle(emptyMap())
    val offline by remember(sessions) {
        if (lives.isEmpty()) flowOf(false) else combine(lives.map { it.value.connectivity.isOffline }) { states -> states.any { it } }
    }.collectAsStateWithLifecycle(false)
    var errors by remember { mutableStateOf<Map<String, String>>(emptyMap()) }
    var loadingMore by remember { mutableStateOf(false) }

    // Each account loads its own; the tab shows an error only when none could.
    suspend fun load(which: String, more: Boolean = false) {
        val targets = lives.filter { !more || which in hasMore[it.key].orEmpty() }
        val failures = targets.map { (_, live) -> scope.async { suspendRunCatching { live.bijoux.load(which, more) }.exceptionOrNull() } }.awaitAll()
        val firstFailure = failures.filterNotNull().firstOrNull()
        errors = if (firstFailure != null && failures.all { it != null }) errors + (which to UserFacingError.message(firstFailure)) else errors - which
    }
    LaunchedEffect(segment, sessions.keys) { load(segment) }
    // What is over moves to « Passés » and the headings follow the day, without a change in the store.
    LaunchedEffect(Unit) {
        while (true) {
            delay(60_000)
            now = clock()
        }
    }
    val shown = if (segment == BijouWhen.PAST) past else upcoming
    val pairs = shown.orEmpty()
        .filter { (_, b) -> if (segment == BijouWhen.PAST) b.isOver(now) else !b.isOver(now) }
        .let { list -> if (segment == BijouWhen.PAST) list.sortedByDescending { it.second.startsAt } else list.sortedBy { it.second.startsAt } }
    val accountOf = pairs.associate { (account, b) -> b.id to account }
    val choose: (String) -> Unit = { segment = it }
    val current = segment
    BijouxList(
        BijouxContent(
            segment, pairs.map { it.second }, now, loading = shown == null, error = errors[segment],
            hasMore = hasMore.values.any { segment in it },
            badges = if (badges.isEmpty()) emptyMap() else accountOf.mapNotNull { (bijou, account) -> badges[account]?.let { bijou to it } }.toMap(),
            mediaBases = accountOf.mapNotNull { (bijou, account) -> sessions[account]?.let { bijou to it.serverUrl } }.toMap(),
        ),
        offline,
        object : BijouxActions {
            override fun select(segment: String) = choose(segment)
            override fun open(bijouId: String) { accountOf[bijouId]?.let { onOpen(it, bijouId) } }
            override fun create() = onCreate()
            override suspend fun refresh() = load(current)
            override fun loadMore() {
                if (loadingMore) return
                loadingMore = true
                scope.launch { load(current, more = true); loadingMore = false }
            }
        },
    )
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun BijouxList(content: BijouxContent, offline: Boolean, actions: BijouxActions) {
    val scope = rememberCoroutineScope()
    var refreshing by remember { mutableStateOf(false) }
    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Bijoux", fontWeight = FontWeight.Bold) },
                actions = {
                    IconButton(actions::create, Modifier.testTag("bijoux.new").semantics { contentDescription = "Nouveau Bijou" }) {
                        Icon(Icons.Filled.Add, null)
                    }
                },
            )
        },
    ) { padding ->
        Column(Modifier.padding(padding).fillMaxSize()) {
            if (offline) OfflineBanner()
            SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth().padding(horizontal = Spacing.l, vertical = Spacing.s)) {
                listOf(BijouWhen.UPCOMING to "À venir", BijouWhen.PAST to "Passés").forEachIndexed { index, (value, label) ->
                    SegmentedButton(
                        selected = content.segment == value, onClick = { actions.select(value) },
                        shape = SegmentedButtonDefaults.itemShape(index, 2), modifier = Modifier.testTag("bijoux.segment.$value"),
                        icon = {},
                    ) { Text(label) }
                }
            }
            PullToRefreshBox(
                refreshing, { refreshing = true; scope.launch { actions.refresh(); refreshing = false } }, Modifier.fillMaxSize(),
            ) {
                val upcoming = content.segment == BijouWhen.UPCOMING
                LazyColumn(Modifier.fillMaxSize().testTag("bijoux.list")) {
                    if (upcoming) {
                        BijouRules.listSections(content.bijoux, content.now).forEach { section ->
                            item("h-${section.title}") { SectionTitle(section.title) }
                            items(section.bijoux, key = { it.id }) { AccountBijouRow(it, content, actions::open) }
                        }
                    } else {
                        items(content.bijoux, key = { it.id }) { AccountBijouRow(it, content, actions::open) }
                    }
                    if (content.hasMore) {
                        item("more") {
                            LaunchedEffect(content.bijoux.size) { actions.loadMore() }
                            Box(Modifier.fillMaxWidth().padding(Spacing.l), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
                        }
                    }
                }
                when {
                    content.bijoux.isNotEmpty() -> Unit
                    content.error != null -> ErrorState(content.error) { scope.launch { actions.refresh() } }
                    content.loading -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
                    upcoming -> EmptyState("Aucun Bijou à venir", "Touche + pour en créer un, ou attends une invitation.", Icons.Filled.DateRange)
                    else -> EmptyState("Aucun Bijou passé", "Les Bijoux terminés arrivent ici.", Icons.Filled.DateRange)
                }
            }
        }
    }
}

@Composable
private fun SectionTitle(text: String) = Text(
    text, Modifier.padding(start = Spacing.l, top = Spacing.m, bottom = Spacing.xs),
    style = MaterialTheme.typography.titleSmall, color = Bije.palette.secondaryText, fontWeight = FontWeight.SemiBold,
)

@Composable
private fun ErrorState(message: String, onRetry: () -> Unit) {
    Column(Modifier.fillMaxSize().padding(Spacing.xl), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
        Text(message, style = MaterialTheme.typography.bodyLarge, color = Bije.palette.secondaryText, modifier = Modifier.testTag("bijoux.error"))
        TextButton(onRetry) { Text("Réessayer") }
    }
}

/**
 * A row: the tile with its date tag, the name, « Samedi, 21 h · 8 participent », and my tag. The tab's lists, and the
 * « Bijoux » of a conversation's « Infos » (spec 2026-11-20-conversation-bijoux-design.md); [onOpen] gets its id.
 */
/** A row of the tab: with its server's photos, and its badge (multi-server). */
@Composable
private fun AccountBijouRow(bijou: BijouDto, content: BijouxContent, onOpen: (String) -> Unit) {
    val base = content.mediaBases[bijou.id] ?: LocalMediaBaseUrl.current
    CompositionLocalProvider(LocalMediaBaseUrl provides base) { BijouRow(bijou, content.now, onOpen, content.badges[bijou.id]) }
}

@Composable
internal fun BijouRow(bijou: BijouDto, now: Instant, onOpen: (String) -> Unit, badge: ServerBadge? = null) {
    val cancelled = bijou.cancelledAt != null
    val tag = BijouRules.tag(bijou.status, cancelled, bijou.isOver(now))
    Row(
        Modifier.fillMaxWidth().clickable { onOpen(bijou.id) }.padding(horizontal = Spacing.l, vertical = Spacing.s).testTag("bijou-row-${bijou.id}"),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.m),
    ) {
        Box {
            BijouTile(bijou.banner, bijou.startsAt, bijou.id)
            CornerBadge(badge, 56.dp)
        }
        Column(Modifier.weight(1f)) {
            Text(bijou.title, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(
                BijouRules.rowLabel(bijou.startsAt, bijou.counts.going, now), style = MaterialTheme.typography.bodyMedium,
                color = Bije.palette.secondaryText, maxLines = 1, overflow = TextOverflow.Ellipsis,
            )
        }
        tag?.let { BijouTag(it, BijouRules.TagTone.of(bijou.status, cancelled), struck = cancelled) }
    }
}
