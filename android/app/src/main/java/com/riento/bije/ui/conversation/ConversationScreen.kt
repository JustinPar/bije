package com.riento.bije.ui.conversation

import android.content.ClipData
import android.content.ClipboardManager
import android.Manifest
import android.content.pm.PackageManager
import android.net.Uri
import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.scrollBy
import androidx.compose.foundation.interaction.DragInteraction
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.foundation.text.input.setTextAndPlaceCursorAtEnd
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.Cancel
import androidx.compose.material.icons.filled.DateRange
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.AssistChip
import androidx.compose.material3.AssistChipDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.compose.ui.unit.dp
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.riento.bije.kit.coroutines.launchReporting
import com.riento.bije.kit.coroutines.suspendRunCatching
import com.riento.bije.kit.media.AnimatedImageException
import com.riento.bije.kit.media.AnimatedImageSniffer
import com.riento.bije.kit.media.ImagePreparer
import com.riento.bije.kit.model.GifItem
import com.riento.bije.kit.model.ImageDto
import com.riento.bije.kit.model.TranslationLanguage
import com.riento.bije.kit.presentation.AnimatedSlots
import com.riento.bije.kit.presentation.AvatarViewer
import com.riento.bije.kit.presentation.EmojiComposer
import com.riento.bije.kit.presentation.SlashCommands
import com.riento.bije.kit.presentation.Reminders
import androidx.compose.ui.text.TextRange
import kotlinx.coroutines.withTimeoutOrNull
import com.riento.bije.kit.presentation.FileAttachment
import com.riento.bije.kit.presentation.MentionComposer
import com.riento.bije.kit.presentation.Mentions
import com.riento.bije.kit.presentation.AskAi
import com.riento.bije.kit.presentation.MessageLayout
import com.riento.bije.kit.presentation.MessageSearch
import com.riento.bije.kit.presentation.MessageSearchResults
import com.riento.bije.kit.presentation.MessageStyle
import com.riento.bije.kit.presentation.OpenedMark
import com.riento.bije.kit.presentation.PrivateTranslation
import com.riento.bije.kit.presentation.QuickReactions
import com.riento.bije.kit.presentation.ReadBy
import com.riento.bije.kit.presentation.SavePhotos
import com.riento.bije.kit.presentation.SharedPreferencesEmojiUsage
import com.riento.bije.kit.presentation.SummaryGate
import com.riento.bije.kit.presentation.UnreadDivider
import com.riento.bije.kit.presentation.UnreadLanding
import com.riento.bije.kit.presentation.Voice
import com.riento.bije.kit.presentation.VideoRules
import com.riento.bije.kit.presentation.acceptsReplies
import com.riento.bije.kit.model.BijouStatus
import com.riento.bije.kit.model.BijouSuggestionDto
import com.riento.bije.kit.model.BijouWhen
import com.riento.bije.kit.presentation.BijouRules
import com.riento.bije.kit.session.BijouError
import com.riento.bije.kit.session.LiveSession
import com.riento.bije.kit.session.AskAiController
import com.riento.bije.kit.session.MessageSearcher
import com.riento.bije.kit.store.observeBijoux
import com.riento.bije.kit.session.SummaryOutcome
import com.riento.bije.kit.session.UserFacingError
import com.riento.bije.kit.store.DeliveryStatus
import com.riento.bije.kit.store.MessageRow
import com.riento.bije.kit.store.MySettings
import com.riento.bije.kit.store.Queries
import com.riento.bije.kit.store.observeConversationDetails
import com.riento.bije.kit.store.observeConversationList
import com.riento.bije.kit.store.observeMessagePage
import com.riento.bije.kit.store.observeQuickReactions
import com.riento.bije.kit.store.observeSavedMedia
import com.riento.bije.kit.store.observeSettings
import com.riento.bije.kit.presentation.Blocking
import com.riento.bije.kit.store.UserRecord
import com.riento.bije.ui.safety.BlockedComposerBar
import com.riento.bije.ui.safety.CannotWriteNotice
import com.riento.bije.ui.safety.ConfirmBlockDialog
import com.riento.bije.ui.safety.HiddenMessageRow
import com.riento.bije.ui.safety.ReportSheet
import androidx.compose.material.icons.filled.Block
import androidx.compose.material.icons.filled.Flag
import com.riento.bije.ui.components.Avatar
import com.riento.bije.ui.components.AvatarKind
import com.riento.bije.ui.list.OfflineBanner
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.Sizes
import com.riento.bije.ui.theme.Spacing
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.flow.map
import java.time.Instant
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import kotlin.math.abs

private const val PAGE_SIZE = 50

/** How long « /bijou » waits for the server's draft (#319) before opening the form with the title alone. */
private const val BIJOU_DRAFT_TIMEOUT_MS = 3_000L

/** A bubble drawn alone (menu preview, or before its run is known). */
private val LONE_BUBBLE = com.riento.bije.kit.presentation.BubblePosition(startsRun = false, endsRun = true, daySeparator = null)

/**
 * What the screen keeps while it stays on the navigation stack (details opened on top, rotation):
 * the read hold, the unread position at open, the page size and where the list opened (#43).
 * Leaving for good (back to the list) is when it is cleared: the newest message shown is then
 * marked seen (F3).
 */
class ConversationModel(
    private val live: LiveSession,
    private val conversationId: String,
    focusMessageId: String? = null,
    /** [focusMessageId]'s seq when known (a search result, #31): loading older history stops at it. */
    val focusSeq: Long? = null,
) : ViewModel() {
    val gate = SummaryGate()

    /** My « non lu » mark when the screen opened: cleared by the first read, even with nothing new. */
    val openedMark = OpenedMark()
    var gateVersion by mutableIntStateOf(0)
    var limit by mutableIntStateOf(PAGE_SIZE)
    var lastReadAtOpen by mutableStateOf<Long?>(null)
    var lastSeqAtOpen by mutableStateOf<Long?>(null)
    var unreadAtOpen by mutableStateOf<Long?>(null)

    /**
     * A tapped notification's message (#50): the list opens on it, before and instead of the
     * « non lus » bar. Cleared when it is not in the cache: the list then opens as usual.
     */
    var focusMessageId by mutableStateOf(focusMessageId)

    /** Where the list opens, decided once all its inputs are known. */
    var landing by mutableStateOf<UnreadLanding.Decision>(UnreadLanding.Decision.Wait)

    /** The list is where [landing] said: from then on the newest message on screen is marked seen. */
    var landingSettled by mutableStateOf(false)

    /** The « non lus » bar is kept at the top while the content around it resizes, until the user scrolls. */
    var barHeld by mutableStateOf(false)

    /** The newest message came on screen after the landing: « ↓ » counts from the open again. */
    var reachedNewest by mutableStateOf(false)

    fun handle(event: SummaryGate.Event) {
        gate.handle(event)
        gateVersion++
    }

    override fun onCleared() {
        gate.handle(SummaryGate.Event.SCREEN_LEFT)
        gate.seqToMarkOnLeave?.let { live.markSeen(conversationId, it) }
    }
}

/** One read of the message page, with the size it was read with. */
private class Page(val limit: Int, val rows: List<MessageRow>)

/** One conversation (iPhone `ConversationView`): header, messages newest at the bottom, composer. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ConversationScreen(
    live: LiveSession,
    conversationId: String,
    onBack: () -> Unit,
    onOpenDetails: () -> Unit,
    focusMessageId: String? = null,
    /** [focusMessageId]'s seq when known (a result of the list's search, #31). */
    focusSeq: Long? = null,
    /** A Bijou's page: a card's « Ouvrir », and the title of a Bijou's discussion. */
    onOpenBijou: (String) -> Unit = {},
    /** A search result from one of this conversation's Bijoux: its discussion, on the message (conversation, message, seq). */
    onOpenMessage: (String, String, Long) -> Unit = { _, _, _ -> },
    /** The Bijou form from this conversation, filled from a suggestion when there is one. */
    onCreateBijou: (BijouSuggestionDto?) -> Unit = {},
    /** « /bijou » (#267, #319): the Bijou form from this conversation, its title and start (null: the default one) written. */
    onCreateBijouTitled: (String, Instant?) -> Unit = { _, _ -> onCreateBijou(null) },
    /** The poll form for this conversation, with the question written (« /sondage <question> », #267) or empty. */
    onCreatePoll: (String) -> Unit = {},
    /** With two accounts or more (multi-server): the server's badge and short name under the title. */
    server: com.riento.bije.kit.accounts.ServerBadge? = null,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val palette = Bije.palette
    val model = viewModel(key = conversationId) { ConversationModel(live, conversationId, focusMessageId, focusSeq) }
    val gate = model.gate
    val limit = model.limit
    val page by remember(limit) { live.store.observeMessagePage(conversationId, live.me, limit).map { Page(limit, it) } }.collectAsStateWithLifecycle(null)
    val rawRows = page?.rows ?: emptyList()
    val details by remember { live.store.observeConversationDetails(conversationId, live.me) }.collectAsStateWithLifecycle(null)
    val quick by remember { live.store.observeQuickReactions(conversationId) }.collectAsStateWithLifecycle(QuickReactions.Resolved(QuickReactions.BUILT_IN, QuickReactions.Source.BUILT_IN))
    val typing by live.realtime.typing.collectAsStateWithLifecycle()
    val online by live.realtime.online.collectAsStateWithLifecycle()
    val uploads by live.uploads.collectAsStateWithLifecycle()
    val offline by live.connectivity.isOffline.collectAsStateWithLifecycle()
    val settings by remember { live.store.observeSettings() }.collectAsStateWithLifecycle(MySettings())
    val suggestions by live.bijoux.suggestions.collectAsStateWithLifecycle()
    val suggestion = suggestions.firstOrNull { it.conversationId == conversationId }
    // The Bijoux I hold: who owns and organizes the one of a card (the « Non » of its answer button).
    val cachedBijoux by remember { live.store.observeBijoux(BijouWhen.UPCOMING) }.collectAsStateWithLifecycle(emptyList())
    val bijouById = remember(cachedBijoux) { cachedBijoux.associateBy { it.id } }
    // My choice for this conversation, else my general one (off until the server answered).
    val showOthers = settings.values.showOthersStyles(conversationId)
    // #3: the people I blocked; their reactions are not shown, and in a group their messages fold until tapped.
    val blocked = remember(settings) { settings.values.blocked }
    // Signaler and Bloquer only once the server knows them.
    val blocksAvailable = Blocking.isAvailable(settings)
    // « Bloquer <nom> ? » (#3): the person waiting for the confirmation.
    var confirmBlock by remember { mutableStateOf<UserRecord?>(null) }
    val rows = remember(rawRows, blocked) { rawRows.map { Blocking.row(it, blocked) } }
    var revealed by remember { mutableStateOf(emptySet<String>()) }
    // « Signaler » (#3): the message whose sheet is open.
    var reportRow by remember { mutableStateOf<MessageRow?>(null) }
    // « Déjà enregistrée » on this device: the bubbles' mark, the menu's entry and the left swipe follow it.
    val savedMedia by remember { live.store.observeSavedMedia() }.collectAsStateWithLifecycle(emptySet())

    val draft = rememberTextFieldState()
    var replyTo by remember { mutableStateOf<MessageRow?>(null) }
    var gifPicker by rememberSaveable { mutableStateOf(false) }
    // « Votes » or « Ajouter une réponse » of a poll.
    var pollSheet by remember { mutableStateOf<PollSheet?>(null) }
    // « Commande incomplète : … » (#267), from a server command refused by the server.
    var commandError by remember { mutableStateOf<String?>(null) }
    val commands by live.commands.collectAsStateWithLifecycle()
    // `/rappel` or `/rappelperso` on its way to the server (#285): a second « Envoyer » waits for the answer.
    var schedulingReminder by remember { mutableStateOf(false) }
    LaunchedEffect(conversationId) {
        live.commandErrors.collect { error ->
            if (error.conversationId != conversationId) return@collect
            // The text goes back in the field (unless something new was typed meanwhile) and its failed bubble goes.
            // The quoted message comes back too, when still in the loaded page: a `/traduire` in reply needs it.
            if (draft.text.isBlank()) {
                draft.setTextAndPlaceCursorAtEnd(error.text)
                error.replyToId?.let { id -> page?.rows?.firstOrNull { it.message.id == id } }?.let { replyTo = it }
                live.discard(error.clientId)
            }
            commandError = error.message
        }
    }
    // #3: a send or a reaction refused with `blocked`, kept by the session (also when it came while closed).
    val cannotWrite by live.cannotWrite.collectAsStateWithLifecycle()
    val lifecycleOwner = LocalLifecycleOwner.current
    var editing by remember { mutableStateOf<MessageRow?>(null) }
    var focusRequest by remember { mutableIntStateOf(0) }
    var menuRow by remember { mutableStateOf<MessageRow?>(null) }
    var emojiRow by remember { mutableStateOf<MessageRow?>(null) }
    var reactionsRow by remember { mutableStateOf<MessageRow?>(null) }
    var readByRow by remember { mutableStateOf<MessageRow?>(null) }
    // « Traduire en… » (2026-11-07): the message whose language list is open, and the list once read (kept by the session).
    var languageRow by remember { mutableStateOf<MessageRow?>(null) }
    var languages by remember { mutableStateOf<List<TranslationLanguage>?>(null) }
    val translating by live.translating.collectAsStateWithLifecycle()
    /** The photo open full screen and its message's date (null: an avatar). */
    var viewer by remember { mutableStateOf<Triple<String, Instant?, ImageDto?>?>(null) }
    /** The video playing full screen, by media id. */
    var videoViewer by remember { mutableStateOf<String?>(null) }
    val savePhoto = rememberPhotoSaver()
    var highlightedId by remember { mutableStateOf<String?>(null) }
    var summaryCount by remember { mutableStateOf<Long?>(null) }
    var summary by remember { mutableStateOf<SummaryOutcome?>(null) }
    val lastReadAtOpen = model.lastReadAtOpen
    val lastSeqAtOpen = model.lastSeqAtOpen
    var olderRequestedBefore by remember { mutableStateOf<Long?>(null) }
    // The server had nothing older than this seq (or could not be reached): the cache is all there is.
    var olderUnavailableBefore by remember { mutableStateOf<Long?>(null) }
    val listState = rememberLazyListState()
    // Message search (#31): the header becomes a field, the results cover the messages, and a result tapped is shown
    // in the conversation with « 3 sur 12 », ↑ and ↓ in place of the composer.
    // The field and its query survive a rotation; the results are searched again, their list shown.
    var searching by rememberSaveable { mutableStateOf(false) }
    var searchText by rememberSaveable { mutableStateOf("") }
    var searchListShown by remember { mutableStateOf(true) }
    /** The result shown in the conversation, an index of the results; -1: none yet. */
    var searchIndex by remember { mutableIntStateOf(-1) }
    // A 404 (an older server) is remembered for the rest of the process, by both. The discussions of its Bijoux are
    // searched too (spec 2026-11-20-conversation-bijoux-design.md); an older server ignores it.
    val searcher = remember(conversationId) {
        MessageSearcher(scope, availability = MessageSearch.SERVER) { q, before -> live.searchMessages(q, conversationId, before, includeBijoux = true) }
    }
    val searchState by searcher.state.collectAsStateWithLifecycle()
    // While searching: the titles of the conversations the app holds, for the results from a Bijou's discussion.
    val searchTitles by remember(searching) {
        if (searching) live.store.observeConversationList(live.me).map { items -> items.associate { it.id to it.title } } else flowOf(emptyMap<String, String>())
    }.collectAsStateWithLifecycle(emptyMap())
    // « Demander à l'IA » about this conversation, at the top of the results: the row follows the field.
    val asker = remember(conversationId) { AskAiController(scope, AskAi.SERVER) { q -> live.askAi(q, conversationId) } }
    val askState by asker.state.collectAsStateWithLifecycle()
    // Another conversation (the screen kept) or the screen gone: the question under way stops, its request too.
    DisposableEffect(asker) { onDispose { asker.clear() } }
    LaunchedEffect(searcher) { if (searching && searchText.isNotEmpty()) searcher.search(searchText) }
    // « Chargement du message… »: older history on its way to a message to show (#31).
    var loadingMessage by remember { mutableStateOf(false) }
    /** The latest [locate]: only its end hides the banner, not that of a jump it replaced. */
    var locating by remember { mutableIntStateOf(0) }
    var jumpJob by remember { mutableStateOf<Job?>(null) }
    val focusManager = LocalFocusManager.current

    // A voter who left the group keeps their vote: they come from the users table.
    fun voter(id: String): UserRecord? = details?.members?.firstOrNull { it.id == id }?.user ?: live.store.user(id)
    fun voterName(id: String): String =
        details?.members?.firstOrNull { it.id == id }?.name?.text ?: live.store.user(id)?.displayName ?: "Compte supprimé"
    fun report(e: Throwable) = Toast.makeText(context, UserFacingError.message(e), Toast.LENGTH_LONG).show()
    fun run(block: suspend () -> Unit) = scope.launchReporting(::report) { block() }

    // The conversation the screen shows: its reads are offered again on reconnect and foreground.
    DisposableEffect(conversationId) {
        live.openConversationId = conversationId
        onDispose { if (live.openConversationId == conversationId) live.openConversationId = null }
    }
    LaunchedEffect(details) {
        val d = details ?: return@LaunchedEffect
        if (model.lastReadAtOpen == null) {
            val lastRead = d.me?.lastReadSeq
            model.lastReadAtOpen = lastRead
            model.lastSeqAtOpen = d.conversation.lastSeq
            model.unreadAtOpen = d.unreadCount
            if (lastRead != null && d.unreadCount in 1..UnreadLanding.MAX_UNREAD) {
                // Load far enough back for the bar (like a jump to a quoted message).
                model.limit = UnreadLanding.pageLimit(d.conversation.lastSeq, lastRead, PAGE_SIZE, model.limit)
            }
        }
        gate.observed(d.unreadCount)
        model.openedMark.observed(d.me?.markedUnread ?: false)
        model.gateVersion++
    }

    // Real names, then nicknames (#261): `@Le Baron` typed by hand is a mention too.
    val memberNames = details?.members?.let { members -> Mentions.names(members.map { it.name }) } ?: emptyList()
    val isGroup = details?.isGroup == true
    val positions = remember(rows) { MessageLayout.positions(rows.map { MessageLayout.Item(it.message.authorId, it.message.createdAt, it.message.kind == "system") }) }
    val divider = remember(rows, lastReadAtOpen, lastSeqAtOpen) { UnreadDivider.placement(rows, lastReadAtOpen, lastSeqAtOpen) }

    /** Opened marked « non lu » with nothing new to read at [seq]: the read that clears the mark. */
    fun clearOpenedMark(seq: Long) {
        if (model.openedMark.sendsRead(seq, details?.me?.lastReadSeq)) live.clearUnreadMark(conversationId, seq)
    }

    fun markNewestSeen() {
        // Before the landing the list sits on the newest message only because it starts there.
        if (!model.landingSettled) return
        val newestSeq = rows.firstNotNullOfOrNull { it.message.seq }
        if (newestSeq == null) {
            // A conversation without messages has nothing to read, but opened marked its mark still goes.
            if (page?.rows?.isEmpty() == true && gate.allowsMarkingSeen) clearOpenedMark(0)
            return
        }
        if (listState.firstVisibleItemIndex != 0) return
        model.reachedNewest = true
        gate.newestShown(newestSeq)
        details?.unreadCount?.let { gate.observed(it) }
        if (gate.allowsMarkingSeen) {
            live.markSeen(conversationId, newestSeq)
            clearOpenedMark(newestSeq)
        }
    }

    fun release(event: SummaryGate.Event) {
        model.handle(event)
        markNewestSeen()
    }

    /** Asks the server once per oldest message for the page before it. */
    fun loadOlderOnce(oldest: Long) {
        if (olderRequestedBefore == oldest) return
        olderRequestedBefore = oldest
        scope.launch {
            val loaded = try {
                live.loadOlder(conversationId, oldest)
            } catch (e: Exception) {
                olderRequestedBefore = null // offered again on the next scroll to the top
                0
            }
            if (loaded > 0) model.limit += PAGE_SIZE else olderUnavailableBefore = oldest
        }
    }

    // Where the list opens (#43): decided on a page read with the current size, once the read
    // position, the unread count at open and a page reaching the read position are known.
    LaunchedEffect(page, lastReadAtOpen, model.unreadAtOpen, olderUnavailableBefore, model.focusMessageId) {
        if (model.landing != UnreadLanding.Decision.Wait || model.focusMessageId != null) return@LaunchedEffect
        val current = page ?: return@LaunchedEffect
        if (current.limit != model.limit) return@LaunchedEffect
        val lastRead = lastReadAtOpen
        val oldest = current.rows.mapNotNull { it.message.seq }.minOrNull()
        val cacheExhausted = current.rows.size < current.limit
        val wholeConversation = cacheExhausted && (oldest == null || oldest <= 1 || olderUnavailableBefore == oldest)
        val covers = wholeConversation || (lastRead != null && oldest != null && oldest <= lastRead + 1)
        val placement = UnreadDivider.placement(current.rows, lastRead, lastSeqAtOpen)
        val decision = UnreadLanding.decide(placement, lastRead, model.unreadAtOpen, covers)
        if (decision != UnreadLanding.Decision.Wait) {
            model.landing = decision
        } else if (lastRead != null && model.unreadAtOpen != null && oldest != null) {
            // The bar is older than the page: read more of the cache, then ask the server.
            if (cacheExhausted) loadOlderOnce(oldest) else model.limit += PAGE_SIZE
        }
    }
    val barMargin = with(LocalDensity.current) { Spacing.s.roundToPx() }

    /** Scrolls so the row holding the « non lus » bar starts just below the top of the list. */
    suspend fun pinBar(rowId: String) {
        val info = listState.layoutInfo
        val item = info.visibleItemsInfo.firstOrNull { it.key == rowId } ?: return
        // Reversed list: offsets count up from the bottom, and a forward scroll moves the content down.
        val delta = item.offset + item.size - (info.viewportEndOffset - barMargin)
        if (abs(delta) > 1) listState.scrollBy(delta.toFloat())
    }
    /** Scrolls so the row sits in the middle of the list (or as close as the list's ends allow). */
    suspend fun centerRow(rowId: String) {
        val info = listState.layoutInfo
        val item = info.visibleItemsInfo.firstOrNull { it.key == rowId } ?: return
        // Reversed list, as in pinBar: a forward scroll by d lowers every offset by d.
        val delta = item.offset + item.size / 2 - (info.viewportStartOffset + info.viewportEndOffset) / 2
        if (abs(delta) > 1) listState.scrollBy(delta.toFloat())
    }

    /** [messageId]'s position in the newest-first order of the page; null when it is not in the app. */
    suspend fun cachedIndex(messageId: String): Int? = withContext(Dispatchers.IO) {
        runCatching { live.store.db.read { Queries.newestFirstIndex(it, conversationId, messageId) } }.getOrNull()
    }

    /**
     * [messageId]'s position, once in the app: a message that is not has older history loaded up to it first (#31),
     * « Chargement du message… » meanwhile. Null past 30 pages or on a failure.
     */
    suspend fun locate(messageId: String, seq: Long?): Int? {
        cachedIndex(messageId)?.let { return it }
        locating += 1
        val mine = locating
        loadingMessage = true
        val found = try {
            live.loadUntil(conversationId, messageId, seq)
        } finally {
            if (locating == mine) loadingMessage = false
        }
        return if (found) cachedIndex(messageId) else null
    }

    /**
     * Reads the page down to [index] and waits for a read holding [messageId]: the rows captured by a recomposition
     * may be older than the page read since. Null when no such page came within 5 s.
     */
    suspend fun pageHolding(messageId: String, index: Int): Page? {
        val needed = (index / PAGE_SIZE + 1) * PAGE_SIZE
        if (needed > model.limit) model.limit = needed
        return withTimeoutOrNull(5_000) {
            snapshotFlow { page?.takeIf { p -> p.limit == model.limit && p.rows.any { it.message.id == messageId } } }.filterNotNull().first()
        }
    }

    /**
     * Brings [messageId] on screen and flashes it (a quote, a search result), older history loaded up to it when it is
     * not in the app; else « Ce message est trop ancien pour être affiché. ». A new jump replaces the one under way.
     */
    fun jumpTo(messageId: String, seq: Long? = null) {
        jumpJob?.cancel()
        jumpJob = scope.launch {
            val current = locate(messageId, seq)?.let { pageHolding(messageId, it) }
            val row = current?.rows?.firstOrNull { it.message.id == messageId }
            if (current == null || row == null) {
                Toast.makeText(context, MessageSearch.TOO_OLD, Toast.LENGTH_LONG).show()
                return@launch
            }
            model.barHeld = false
            listState.animateScrollToItem(current.rows.indexOf(row))
            centerRow(row.id)
            highlightedId = row.id
            delay(1500)
            if (highlightedId == row.id) highlightedId = null
        }
    }

    // A tapped notification's message (#50) or a result of the list's search (#31): load the cache down to it (like
    // a jump to a quoted message), older history first when it is not in the app, center it and flash it. That is the
    // landing: the « non lus » one is skipped. Not found: « trop ancien », and the list opens as usual.
    LaunchedEffect(model.focusMessageId) {
        val messageId = model.focusMessageId ?: return@LaunchedEffect
        if (model.landingSettled) return@LaunchedEffect // rotation: already landed
        val current = locate(messageId, model.focusSeq)?.let { pageHolding(messageId, it) }
        val row = current?.rows?.firstOrNull { it.message.id == messageId }
        if (current == null || row == null) {
            Toast.makeText(context, MessageSearch.TOO_OLD, Toast.LENGTH_LONG).show()
            model.focusMessageId = null
            return@LaunchedEffect
        }
        listState.scrollToItem(current.rows.indexOf(row))
        // Before the list's first layout the position is only recorded (see the landing below).
        snapshotFlow { listState.layoutInfo.visibleItemsInfo.any { it.key == row.id } || page?.rows?.none { it.id == row.id } == true }
            .first { it }
        centerRow(row.id)
        model.landingSettled = true
        model.landing = UnreadLanding.Decision.StayAtNewest // decided: nothing left for the « non lus » landing
        highlightedId = row.id
        delay(1500)
        if (highlightedId == row.id) highlightedId = null
    }
    LaunchedEffect(model.landing) {
        if (model.landingSettled) return@LaunchedEffect
        when (val landing = model.landing) {
            UnreadLanding.Decision.Wait -> return@LaunchedEffect
            // Rows that arrived meanwhile pushed the newest below the fold (the list keeps the item it showed).
            UnreadLanding.Decision.StayAtNewest -> listState.scrollToItem(0)
            is UnreadLanding.Decision.Land -> {
                val index = rows.indexOfFirst { it.id == landing.rowId }
                if (index >= 0) {
                    listState.scrollToItem(index)
                    // Before the list's first layout the position is only recorded: wait for the row to be
                    // placed (or gone, deleted meanwhile: pinBar then does nothing).
                    snapshotFlow { listState.layoutInfo.visibleItemsInfo.any { it.key == landing.rowId } || page?.rows?.none { it.id == landing.rowId } == true }
                        .first { it }
                    pinBar(landing.rowId)
                    // Everything since the bar fits on screen: the list is at the bottom, nothing to hold.
                    model.barHeld = listState.canScrollBackward
                }
            }
        }
        model.landingSettled = true
    }
    // Photos taking their size, new messages, the pill or the keyboard resizing the list: the bar
    // stays where it landed until the user scrolls.
    LaunchedEffect(model.barHeld) {
        val rowId = (model.landing as? UnreadLanding.Decision.Land)?.rowId ?: return@LaunchedEffect
        if (!model.barHeld) return@LaunchedEffect
        launch {
            listState.interactionSource.interactions.first { it is DragInteraction.Start }
            model.barHeld = false
        }
        snapshotFlow { listState.layoutInfo.let { info -> info.visibleItemsInfo.firstOrNull { it.key == rowId }?.let { it.offset + it.size } to info.viewportEndOffset } }
            .distinctUntilChanged()
            // Released or another scroll running (« ↓ », a quoted message): leave the list alone.
            .collect { if (model.barHeld && !listState.isScrollInProgress) pinBar(rowId) }
    }

    // Newest on screen (index 0 of the reversed list), app started: mark seen. Oldest on screen: page.
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(rows, model.gateVersion, model.landingSettled) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            snapshotFlow { listState.firstVisibleItemIndex }.distinctUntilChanged().collect { if (it == 0) markNewestSeen() }
        }
    }
    LaunchedEffect(rows) {
        snapshotFlow { listState.layoutInfo.visibleItemsInfo.lastOrNull()?.index ?: 0 }.distinctUntilChanged().collect { last ->
            if (rows.isEmpty() || last < rows.size - 3) return@collect
            if (rows.size >= limit) {
                model.limit += PAGE_SIZE
            } else {
                // Older than the cache: ask the server once per oldest message.
                val oldest = rows.lastOrNull { it.message.seq != null }?.message?.seq ?: return@collect
                if (oldest > 1) loadOlderOnce(oldest)
            }
        }
    }
    // A new message while the newest was on screen: follow it. The list keeps the item it showed
    // (the previous newest is now index 1), so without this the new message would stay below the fold.
    // Before the landing the list is only at the bottom because it starts there.
    LaunchedEffect(rows.firstOrNull()?.id) {
        if (model.landingSettled && listState.firstVisibleItemIndex <= 1) {
            model.barHeld = false
            listState.animateScrollToItem(0)
        }
    }
    // A conversation that disappears (left, removed) closes the screen.
    LaunchedEffect(details) {
        if (details == null) {
            delay(1500)
            if (details == null && live.store.conversation(conversationId) == null) onBack()
        }
    }

    // Photos: library, camera, paste. A chosen photo waits above the field (thumbnail, ✕) and is
    // sent with « Envoyer », the draft as caption (iPhone #97). A chosen file waits the same way, and
    // replaces the photo (one item at a time).
    var pendingPhoto by rememberSaveable { mutableStateOf<Uri?>(null) }
    var pendingFile by rememberSaveable(stateSaver = PendingFile.Saver) { mutableStateOf<PendingFile?>(null) }
    // Videos (2026-11-12): the chosen one's address survives a rotation; its probe, poster and compression follow it.
    var pendingVideoUri by rememberSaveable { mutableStateOf<Uri?>(null) }
    var pendingVideo by remember { mutableStateOf<PendingVideo?>(null) }
    fun stagePhoto(uri: Uri) {
        if (editing != null) {
            Toast.makeText(context, "Termine la modification du message avant d'envoyer une photo.", Toast.LENGTH_LONG).show()
            return
        }
        pendingPhoto = uri
        pendingFile = null
        pendingVideoUri = null
    }
    fun stageVideo(uri: Uri) {
        if (editing != null) {
            Toast.makeText(context, "Termine la modification du message avant d'envoyer une vidéo.", Toast.LENGTH_LONG).show()
            return
        }
        pendingPhoto = null
        pendingFile = null
        pendingVideoUri = uri
    }
    // Choosing a video reads it at once (refused when unreadable or too long), then compresses it; removing it, or
    // choosing something else, cancels the compression.
    LaunchedEffect(pendingVideoUri) {
        val uri = pendingVideoUri
        pendingVideo = null
        if (uri == null) return@LaunchedEffect
        fun refuse(text: String) {
            Toast.makeText(context, text, Toast.LENGTH_LONG).show()
            pendingVideoUri = null
        }
        val probe = try {
            withContext(Dispatchers.IO) { VideoPreparer.probe(context, uri) }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            return@LaunchedEffect refuse(VideoRules.UNREADABLE)
        }
        VideoRules.durationRefusal(probe.durationMs)?.let { return@LaunchedEffect refuse(it) }
        val poster = withContext(Dispatchers.IO) { runCatching { VideoPreparer.poster(context, uri, probe) }.getOrNull() }
        pendingVideo = PendingVideo(uri, probe, poster)
        val output = withContext(Dispatchers.IO) {
            // One video is prepared at a time: what an earlier one left goes.
            VideoPreparer.preparationDir(context).apply { deleteRecursively(); mkdirs() }.resolve("${System.currentTimeMillis()}.mp4")
        }
        try {
            VideoPreparer.compress(context, uri, probe, output)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            output.delete()
            return@LaunchedEffect refuse(VideoRules.PREPARATION_FAILED)
        }
        VideoRules.sizeRefusal(output.length())?.let {
            output.delete()
            return@LaunchedEffect refuse(it)
        }
        pendingVideo = PendingVideo(uri, probe, poster, output)
    }
    // Videos queued by an earlier run and no longer needed (sent or abandoned meanwhile) leave the app's storage.
    LaunchedEffect(Unit) { withContext(Dispatchers.IO) { runCatching { live.store.pruneOutboxVideos(VideoPreparer.outboxDir(context)) } } }
    /** « Photos et vidéos » answers with either: a video's type sends it as a video. */
    fun stageMedia(uri: Uri) {
        val type = runCatching { context.contentResolver.getType(uri) }.getOrNull()
        if (type?.startsWith("video/") == true) stageVideo(uri) else stagePhoto(uri)
    }
    // A pasted item is readable only while the paste lasts: copied to the cache first, then staged.
    fun stagePastedPhoto(uri: Uri) {
        if (editing != null) return stagePhoto(uri)
        run {
            val copy = withContext(Dispatchers.IO) {
                val bytes = context.contentResolver.openInputStream(uri)?.use { it.readBytes() } ?: error("unreadable")
                File(context.cacheDir, "paste/photo-${System.currentTimeMillis()}").apply {
                    parentFile?.mkdirs()
                    writeBytes(bytes)
                }
            }
            stagePhoto(Uri.fromFile(copy))
        }
    }
    fun sendPhoto(uri: Uri) {
        val caption = draft.text.toString()
        val replyRow = replyTo
        draft.setTextAndPlaceCursorAtEnd("")
        replyTo = null
        scope.launch {
            try {
                withContext(Dispatchers.IO) {
                    // A GIF or WebP past 15 Mo is refused on its size and its first bytes, before it is read into memory (#13).
                    val declared = context.contentResolver.query(uri, arrayOf(android.provider.OpenableColumns.SIZE), null, null, null)?.use { c ->
                        if (c.moveToFirst() && !c.isNull(0)) c.getLong(0) else null
                    }
                    if (declared != null && declared > AnimatedImageSniffer.MAX_BYTES) {
                        val head = context.contentResolver.openInputStream(uri)?.use { input -> ByteArray(12).also { h -> input.read(h) } }
                        val ascii = head?.let { String(it, Charsets.ISO_8859_1) }.orEmpty()
                        if (ascii.startsWith("GIF8") || (ascii.startsWith("RIFF") && ascii.substring(8).startsWith("WEBP"))) {
                            throw AnimatedImageException(tooLarge = true)
                        }
                    }
                    val bytes = context.contentResolver.openInputStream(uri)?.use { it.readBytes() } ?: error("unreadable")
                    val animated = AnimatedImageSniffer.sniff(bytes)
                    if (animated != null) {
                        // An own animated GIF or WebP leaves as is (#13), after the size checks.
                        AnimatedImageSniffer.check(bytes, animated)
                        live.sendAnimated(bytes, animated, caption, conversationId, replyRow?.message?.id)
                    } else {
                        live.sendPhoto(ImagePreparer.prepare(bytes).jpeg, caption, conversationId, replyRow?.message?.id)
                    }
                }
                release(SummaryGate.Event.MESSAGE_SENT)
            } catch (e: AnimatedImageException) {
                // Nothing left: the GIF waits again above the field, with its caption and its reply.
                pendingPhoto = uri
                draft.setTextAndPlaceCursorAtEnd(caption)
                replyTo = replyRow
                report(e)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                report(e)
            }
        }
    }

    /** A GIF touched in the picker leaves at once with the reply under way; the draft stays (#13). */
    fun sendGif(item: GifItem) {
        live.sendGif(item, conversationId, replyTo?.message?.id)
        replyTo = null
        gifPicker = false
        release(SummaryGate.Event.MESSAGE_SENT)
        scope.launch { listState.animateScrollToItem(0) }
    }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri -> uri?.let(::stageMedia) }
    /** The compressed video moves into the app's storage, then into the outbox; its poster shows in the pending bubble. */
    fun sendVideo(video: PendingVideo) {
        val prepared = video.prepared ?: return
        val caption = draft.text.toString()
        val reply = replyTo?.message?.id
        draft.setTextAndPlaceCursorAtEnd("")
        replyTo = null
        scope.launch {
            try {
                val kept = withContext(Dispatchers.IO) { VideoPreparer.keepForOutbox(context, prepared) }
                live.sendVideo(kept.absolutePath, video.poster, video.dto(kept), caption, conversationId, reply)
                release(SummaryGate.Event.MESSAGE_SENT)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                Toast.makeText(context, VideoRules.PREPARATION_FAILED, Toast.LENGTH_LONG).show()
            }
        }
    }
    // Any file, sent as is: refused at once past 25 Mo or when empty.
    fun stageFile(uri: Uri) {
        if (editing != null) {
            Toast.makeText(context, "Termine la modification du message avant d'envoyer un fichier.", Toast.LENGTH_LONG).show()
            return
        }
        scope.launch {
            val file = suspendRunCatching { withContext(Dispatchers.IO) { PendingFile.of(context.contentResolver, uri) } }.getOrNull()
            val refusal = if (file == null) "Impossible de lire ce fichier." else FileAttachment.refusal(file.size)
            if (refusal != null) {
                Toast.makeText(context, refusal, Toast.LENGTH_LONG).show()
                return@launch
            }
            pendingFile = file
            pendingPhoto = null
            pendingVideoUri = null
        }
    }
    /** The file's bytes are copied into the outbox now: the document may not stay readable. */
    fun sendFile(file: PendingFile) {
        val caption = draft.text.toString()
        val reply = replyTo?.message?.id
        draft.setTextAndPlaceCursorAtEnd("")
        replyTo = null
        scope.launch {
            val bytes = try {
                withContext(Dispatchers.IO) { PendingFile.read(context.contentResolver, file) }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                Toast.makeText(context, "Impossible de lire ce fichier.", Toast.LENGTH_LONG).show()
                return@launch
            }
            // Checked again: the document may have changed since it was chosen.
            FileAttachment.refusal(bytes?.size?.toLong() ?: Long.MAX_VALUE)?.let {
                Toast.makeText(context, it, Toast.LENGTH_LONG).show()
                return@launch
            }
            live.sendFile(bytes ?: return@launch, file.name, file.mime, caption, conversationId, reply)
            release(SummaryGate.Event.MESSAGE_SENT)
        }
    }
    val filePicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri -> uri?.let(::stageFile) }
    val fileOpener = rememberFileOpener()
    // Saveable: the camera app may outlive this activity (rotation, process reclaimed).
    var cameraUri by rememberSaveable { mutableStateOf<Uri?>(null) }
    val camera = rememberLauncherForActivityResult(ActivityResultContracts.TakePicture()) { ok -> if (ok) cameraUri?.let(::stagePhoto) }
    var videoCameraUri by rememberSaveable { mutableStateOf<Uri?>(null) }
    val videoCamera = rememberLauncherForActivityResult(ActivityResultContracts.CaptureVideo()) { ok -> if (ok) videoCameraUri?.let(::stageVideo) }
    val hasCamera = remember { context.packageManager.hasSystemFeature(android.content.pm.PackageManager.FEATURE_CAMERA_ANY) }

    fun send() {
        val text = draft.text.toString().trim()
        val edited = editing
        if (edited != null) {
            // A caption may be emptied; a text may not.
            if (text.isEmpty() && edited.message.kind !in setOf("image", "file", "video")) return
            editing = null
            draft.setTextAndPlaceCursorAtEnd("")
            run { live.edit(edited.message.id, text) }
            return
        }
        pendingPhoto?.let { photo ->
            pendingPhoto = null
            sendPhoto(photo)
            model.barHeld = false
            scope.launch { listState.animateScrollToItem(0) }
            return
        }
        pendingFile?.let { file ->
            pendingFile = null
            sendFile(file)
            model.barHeld = false
            scope.launch { listState.animateScrollToItem(0) }
            return
        }
        pendingVideo?.let { video ->
            // « Envoyer » is off while « Préparation… ».
            if (!video.isReady) return
            pendingVideo = null
            pendingVideoUri = null
            sendVideo(video)
            model.barHeld = false
            scope.launch { listState.animateScrollToItem(0) }
            return
        }
        if (text.isEmpty()) return
        val command = SlashCommands.parse(draft.text.toString(), commands)
        // « /sondage » and « /bijou » (#267, #319, anywhere in the text) send nothing: they open their form, the text
        // without the command written in. « /bijou » asks the server for the title and moment it reads in the text.
        if (command != null && command.first in SlashCommands.OPENS) {
            val (name, arg) = command
            draft.setTextAndPlaceCursorAtEnd("")
            if (name == SlashCommands.POLL) {
                onCreatePoll(arg)
            } else {
                scope.launch {
                    val drafted = try {
                        withTimeoutOrNull(BIJOU_DRAFT_TIMEOUT_MS) { live.bijouDraft(text) }
                    } catch (e: CancellationException) {
                        throw e
                    } catch (_: Exception) {
                        null // offline or an older server: the title alone
                    }
                    onCreateBijouTitled(drafted?.title ?: arg, drafted?.startsAt)
                }
            }
            return
        }
        // « /rappel » and « /rappelperso » (#285, at the very start) go to `POST …/reminders`, online only: nothing
        // in the conversation. The field empties once the server took it; refused or offline, the text stays.
        if (command != null && command.first in SlashCommands.HIDDEN_REMINDERS) {
            if (schedulingReminder) return
            schedulingReminder = true
            val quoted = replyTo
            scope.launch {
                try {
                    val reminder = live.scheduleReminder(conversationId, text, quoted?.message?.id)
                    if (draft.text.toString().trim() == text) draft.setTextAndPlaceCursorAtEnd("")
                    if (replyTo == quoted) replyTo = null
                    Toast.makeText(context, Reminders.scheduled(reminder.dueAt), Toast.LENGTH_SHORT).show()
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    commandError = Reminders.refusal(e, command.first, commands)
                } finally {
                    schedulingReminder = false
                }
            }
            return
        }
        live.sendText(text, conversationId, replyTo?.message?.id)
        draft.setTextAndPlaceCursorAtEnd("")
        replyTo = null
        release(SummaryGate.Event.MESSAGE_SENT)
        model.barHeld = false
        scope.launch { listState.animateScrollToItem(0) }
    }

    // Voice messages (#14): one take at a time, dropped when the conversation is left or the app goes to the background.
    val recorder = remember(conversationId) { VoiceRecorder(context) }
    val voice by recorder.state.collectAsStateWithLifecycle()
    var micDenied by remember { mutableStateOf(false) }
    /** The microphone permission was asked and not answered yet: a second tap does nothing. */
    var startingVoice by remember(conversationId) { mutableStateOf(false) }
    val voicePlayer = remember(conversationId) { VoicePlayer(context, live.serverUrl) { live.tokens.token() } }
    val playback by voicePlayer.state.collectAsStateWithLifecycle()
    DisposableEffect(recorder, voicePlayer, lifecycleOwner) {
        // In the background: the take is dropped and what plays stops (like the iPhone).
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_STOP) {
                recorder.discard()
                voicePlayer.stop()
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose {
            lifecycleOwner.lifecycle.removeObserver(observer)
            recorder.discard()
        }
    }
    LaunchedEffect(voice.phase) {
        while (voice.phase == VoiceTakeState.Phase.RECORDING) {
            recorder.tick()
            delay(200)
        }
    }
    // Recording takes the audio for itself: bubbles wait meanwhile.
    LaunchedEffect(voicePlayer, voice.phase) { voicePlayer.isBlocked = voice.phase == VoiceTakeState.Phase.RECORDING }
    // The message playing was deleted (here or elsewhere): its audio stops with it.
    var previousRows by remember(conversationId) { mutableStateOf(emptyList<MessageRow>()) }
    LaunchedEffect(rows) {
        val playing = voicePlayer.state.value.currentId
        if (playing != null && Voice.playbackLost(playing, previousRows.map { it.message }, rows.map { it.message })) voicePlayer.stop()
        previousRows = rows
    }
    // Leaving the conversation (or a rotation) releases the player and its audio focus.
    DisposableEffect(voicePlayer) { onDispose { voicePlayer.release() } }
    LaunchedEffect(playback.isPlaying) {
        while (isActive && voicePlayer.state.value.isPlaying) {
            voicePlayer.tick()
            delay(200)
        }
    }
    LaunchedEffect(voicePlayer) {
        voicePlayer.errors.collect { Toast.makeText(context, it, Toast.LENGTH_LONG).show() }
    }
    fun beginRecording() {
        voicePlayer.stop()
        runCatching { recorder.start() }.onFailure {
            recorder.discard()
            Toast.makeText(context, "Impossible de lancer l'enregistrement.", Toast.LENGTH_LONG).show()
        }
    }
    val micPermission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        startingVoice = false
        if (granted) beginRecording() else micDenied = true
    }
    fun startVoice() {
        // A double tap: the take already started (or the question is on screen) is kept as is.
        if (startingVoice || recorder.state.value.phase != VoiceTakeState.Phase.IDLE) return
        if (ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
            beginRecording()
        } else {
            startingVoice = true
            micPermission.launch(Manifest.permission.RECORD_AUDIO)
        }
    }
    /** « Envoyer » of the recording bar. Under a second the take is dropped without a word. */
    fun sendVoice() {
        val reply = replyTo?.message?.id
        scope.launch {
            val (audio, durationMs) = recorder.finish() ?: return@launch
            replyTo = null
            live.sendVoice(audio, durationMs, conversationId, reply)
            release(SummaryGate.Event.MESSAGE_SENT)
            model.barHeld = false
            listState.animateScrollToItem(0)
        }
    }

    fun reply(row: MessageRow) {
        replyTo = row
        editing = null
        focusRequest++
    }

    fun openSearch() {
        searching = true
        searchListShown = true
        searchIndex = -1
    }

    /** A new query: searched after the pause in typing; changing it opens the list again. */
    fun changeSearch(text: String) {
        searchText = text
        searcher.search(text)
        asker.update(text)
        searchListShown = true
        searchIndex = -1
    }

    /** « Fermer » (or back): the header and the composer come back, the conversation stays where it is. */
    fun closeSearch() {
        searching = false
        searchText = ""
        searcher.clear()
        asker.clear()
        searchListShown = true
        searchIndex = -1
        focusManager.clearFocus()
    }

    /**
     * A result tapped, or reached with ↑ ↓: the list hides (the field and the query stay), the conversation goes to it.
     * One from a Bijou's discussion closes the search and opens that discussion on it, as a result of the list's search.
     */
    fun showResult(index: Int) {
        val hit = searcher.state.value.hits.getOrNull(index) ?: return
        if (hit.message.conversationId != conversationId) {
            closeSearch()
            onOpenMessage(hit.message.conversationId, hit.message.id, hit.message.seq)
            return
        }
        searchIndex = index
        searchListShown = false
        focusManager.clearFocus()
        jumpTo(hit.message.id, hit.message.seq)
    }

    /**
     * ↑ « Plus ancien »: the next result of this conversation, its page loaded first when needed; ↑ and ↓ skip the
     * results from its Bijoux' discussions.
     */
    fun showOlderResult() {
        val index = searchIndex
        scope.launch {
            val next = searcher.olderIn(conversationId, index)
            if (next != null && searching && searchIndex == index) showResult(next)
        }
    }

    fun showNewerResult() {
        searcher.state.value.newerIndex(searchIndex, conversationId)?.let(::showResult)
    }

    /** A message « Demander à l'IA » cites: the search closes, the conversation goes to it and flashes it. */
    fun showSource(hit: MessageSearch.Hit) {
        closeSearch()
        jumpTo(hit.message.id, hit.message.seq)
    }

    BackHandler(searching) { closeSearch() }

    fun menuActions(row: MessageRow): List<MenuAction> {
        val message = row.message
        val clientId = message.clientId
        if (message.status == DeliveryStatus.FAILED && clientId != null) {
            return listOf(
                MenuAction("Réessayer", MenuIcons.retry) { live.retry(clientId) },
                MenuAction("Supprimer", MenuIcons.delete, destructive = true) { live.discard(clientId) },
            )
        }
        if (!row.acceptsReplies) return emptyList()
        return buildList {
            add(MenuAction("Répondre", MenuIcons.reply) { reply(row) })
            if (message.body.isNotEmpty() && (message.kind != "poll" || message.poll == null)) add(MenuAction("Copier", MenuIcons.copy) {
                context.getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText("Bije", message.body))
            })
            // « Traduire », for me alone (2026-11-07); once translated, « Masquer la traduction » instead.
            if (row.privateTranslation != null) {
                add(MenuAction(PrivateTranslation.HIDE, MenuIcons.translate) { run { live.hideTranslation(message.id) } })
            } else if (PrivateTranslation.offers(message) && message.id !in translating) {
                add(MenuAction(PrivateTranslation.TRANSLATE, MenuIcons.translate) { run { live.translate(message.id, null) } })
                add(MenuAction(PrivateTranslation.TRANSLATE_TO, MenuIcons.translate) { languageRow = row })
            }
            // Nobody else reads « Toi » (spec of the conversation with oneself).
            if (details?.isSelf != true) add(MenuAction("Qui a lu", MenuIcons.readBy) { readByRow = row })
            val mediaId = message.mediaId
            if (mediaId != null && SavePhotos.offersSave(SavePhotos.Facts.of(message, live.me), mediaId in savedMedia)) {
                add(MenuAction(SavePhotos.SAVE_ACTION, MenuIcons.save) { savePhoto(mediaId, message.createdAt, message.image?.mime) })
            }
            // « Terminer le sondage »: its author or an admin of the group (server rule).
            if (message.kind == "poll" && message.poll != null && message.poll?.closedAt == null &&
                (row.isMine || details?.canEditGroup == true)
            ) {
                add(MenuAction("Terminer le sondage", MenuIcons.closePoll) { run { live.closePoll(message.id) } })
            }
            // #3: anyone else's message can be reported; its author blocked, when a person.
            if (blocksAvailable && Blocking.canReport(row)) add(MenuAction(Blocking.REPORT, Icons.Filled.Flag, destructive = true) { reportRow = row })
            row.author?.takeIf { blocksAvailable && Blocking.canBlock(it, live.me) }?.let { author ->
                if (author.id in blocked) {
                    add(MenuAction("${Blocking.UNBLOCK} ${author.displayName}", Icons.Filled.Block) { run { live.unblock(author.id) } })
                } else {
                    add(MenuAction(Blocking.blockAction(author.displayName), Icons.Filled.Block, destructive = true) { confirmBlock = author })
                }
            }
            if (row.isMine) {
                // Not while a voice take exists: the recording bar and the edit bar share the composer.
                if (message.kind in setOf("text", "image", "file", "video") && voice.phase == VoiceTakeState.Phase.IDLE) add(MenuAction("Modifier", MenuIcons.edit) {
                    editing = row
                    replyTo = null
                    draft.setTextAndPlaceCursorAtEnd(message.body)
                    focusRequest++
                })
                add(MenuAction("Supprimer", MenuIcons.delete, destructive = true) { run { live.delete(message.id) } })
            }
        }
    }

    fun toggle(row: MessageRow, emoji: String) {
        val mine = row.reactions.any { it.emoji == emoji && it.includesMe }
        run { live.toggleReaction(row.message.id, emoji, mine) }
    }

    // #3: a direct conversation with someone I blocked has no composer, only « Débloquer »; after a refusal,
    // « Tu ne peux pas écrire… » above a composer that stays usable.
    val composerState = details?.let { d ->
        Blocking.composer(
            isDirect = !d.isGroup && !d.isSelf, other = d.members.firstOrNull { it.member.userId != live.me }?.user, blocked = blocked,
            refusedUnder = cannotWrite[conversationId],
        )
    } ?: Blocking.ComposerState.Open
    val quickReactions = Blocking.offersQuickReactions(composerState)
    val headerSubtitle = details?.let { d ->
        // « Toi »: nobody else, so no presence.
        if (d.isSelf) null
        else if (d.isGroup) d.members.map { it.displayName }.sorted().joinToString(", ")
        else d.members.firstOrNull { it.member.userId != live.me }?.member?.userId?.let { if (it in online) "en ligne" else null }
    }
    val typingText by remember(typing, details) {
        derivedStateOf {
            // « Toi »: no « en train d'écrire ».
            if (details?.isSelf == true) return@derivedStateOf null
            val ids = live.realtime.typingUsers(conversationId)
            val typers = ids.mapNotNull { id -> details?.members?.firstOrNull { it.member.userId == id } }
            val (bots, people) = typers.partition { it.user?.isBot == true }
            com.riento.bije.kit.presentation.MessageText.typingLine(people.map { it.name.text }, bots.map { it.displayName })
        }
    }
    val emojiUsage = remember { SharedPreferencesEmojiUsage(context) }
    var emojiUsageCounts by remember { mutableStateOf(emptyMap<String, Int>()) }
    LaunchedEffect(Unit) {
        emojiUsageCounts = withContext(Dispatchers.IO) {
            EmojiComposer.preload()
            emojiUsage.counts()
        }
    }
    val mentionQuery = if (isGroup && editing == null) MentionComposer.query(draft.text.toString()) else null
    val botNames = MentionComposer.botNames(details?.members.orEmpty())
    val mentionNicknames = MentionComposer.nicknames(details?.members.orEmpty())
    val mentionMenu = mentionQuery?.let {
        MentionComposer.menu(it, MentionComposer.candidates(Blocking.people(details?.members.orEmpty(), blocked) { it.id }, live.me), botNames, mentionNicknames)
    }?.takeIf { it.rows.isNotEmpty() || it.folded.isNotEmpty() }
    // The « @ » list wins should both be open (it cannot happen: a query holds no `:` nor `@`).
    // The « / » list (#267) opens on a field that starts with « / » and holds no white space yet: no other list then.
    // The « / » word at the cursor (#319), anywhere in the text; none while text is selected.
    val slashCursor = draft.selection.takeIf { it.collapsed }?.end ?: -1
    val slashMenu = if (editing == null) SlashCommands.menu(draft.text.toString(), commands, slashCursor) else emptyList()
    val emojiQuery = if (mentionMenu == null && slashMenu.isEmpty()) EmojiComposer.query(draft.text.toString()) else null
    val emojiSuggestions = remember(emojiQuery, emojiUsageCounts) {
        // A phone shows 3 rows, so the keyboard leaves the conversation in sight.
        emojiQuery?.let { EmojiComposer.search(it, emojiUsageCounts).take(3) }.orEmpty()
    }
    val myStyle = details?.members?.firstOrNull { it.member.userId == live.me }?.user?.let(MessageStyle::of)
    val bijouCardActions = remember(bijouById, details) {
        BijouCardActions(
            open = onOpenBijou,
            respond = { card, status ->
                // The card holds no owner: the answer goes through the Bijou itself, fetched when not cached.
                val bijou = bijouById[card.id] ?: live.bijoux.refresh(card.id) ?: throw BijouError.Unavailable
                live.bijoux.respond(bijou, status)
            },
            choices = { card, mine ->
                bijouById[card.id]?.let { BijouRules.responseChoices(it, live.me) }
                    // Not cached: a card I created is a Bijou I own, no « Non ».
                    ?: if (mine && card.header != "shared") listOf(BijouStatus.GOING, BijouStatus.MAYBE)
                    else listOf(BijouStatus.GOING, BijouStatus.MAYBE, BijouStatus.DECLINED)
            },
            declineNeedsConfirmation = { card -> bijouById[card.id]?.let { BijouRules.declineNeedsConfirmation(it, live.me) } ?: false },
            user = { id -> details?.members?.firstOrNull { it.id == id }?.user ?: live.store.user(id) },
            hiddenTap = { Toast.makeText(context, BijouRules.HIDDEN_CARD_HELP, Toast.LENGTH_SHORT).show() },
            error = ::report,
            now = live.bijoux.clock,
        )
    }

    Scaffold(
        topBar = {
            TopAppBar(
                navigationIcon = {
                    // Search mode: the field takes the header, « Fermer » (or back) leaves it.
                    if (!searching) IconButton(onBack, Modifier.semantics { contentDescription = "Retour" }) { Icon(Icons.AutoMirrored.Filled.ArrowBack, null) }
                },
                title = {
                    if (searching) {
                        ConversationSearchField(searchText, ::changeSearch)
                    } else {
                        // The title of a Bijou's discussion opens the Bijou (its settings are a row of the page).
                        val bijouId = details?.bijouId
                        Row(Modifier.clickable { if (bijouId != null) onOpenBijou(bijouId) else onOpenDetails() }.testTag("conversation.header"), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.s)) {
                            val d = details
                            val photo = d?.let {
                                // « Toi »: my own photo; otherwise the group's, or the other person's.
                                val person = if (it.isSelf) it.members.firstOrNull()?.user else it.members.firstOrNull { m -> m.member.userId != live.me }?.user
                                AvatarViewer.conversationMediaId(it.isGroup, it.avatarMediaId, person)
                            }
                            Avatar(if (isGroup) AvatarKind.Group else AvatarKind.Person(d?.title ?: ""), d?.avatarMediaId, Sizes.headerAvatar,
                                if (photo != null) Modifier.clickable { viewer = Triple(photo, null, null) } else Modifier, emoji = d?.avatarEmoji)
                            Column {
                                Row(verticalAlignment = Alignment.CenterVertically) {
                                    // A Bijou's discussion: the calendar of the conversation list, before its name.
                                    if (bijouId != null) Icon(Icons.Filled.DateRange, null, Modifier.size(16.dp).padding(end = 4.dp), tint = palette.secondaryText)
                                    Text(d?.title ?: "", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                }
                                headerSubtitle?.let { Text(it, style = MaterialTheme.typography.labelSmall, color = palette.secondaryText, maxLines = 1, overflow = TextOverflow.Ellipsis) }
                                server?.let { badge ->
                                    Row(Modifier.testTag("conversation.server"), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                                        com.riento.bije.ui.components.ServerBadgeView(badge, 14.dp)
                                        Text(badge.shortName, style = MaterialTheme.typography.labelSmall, color = palette.secondaryText, maxLines = 1)
                                    }
                                }
                            }
                        }
                    }
                },
                actions = {
                    if (searching) {
                        TextButton(::closeSearch, Modifier.testTag("conversation.search.close")) { Text(MessageSearch.CLOSE) }
                    } else {
                        // Not while a voice message records: search hides the composer and its recording controls.
                        IconButton(
                            ::openSearch, Modifier.testTag("conversation.search").semantics { contentDescription = MessageSearch.SEARCH_IN_CONVERSATION },
                            enabled = details != null && voice.phase == VoiceTakeState.Phase.IDLE,
                        ) {
                            Icon(Icons.Filled.Search, null)
                        }
                    }
                },
            )
        },
        bottomBar = {
            if (searching) {
                // A result shown: its place among the results, ↑ ↓ and « Résultats », in place of the composer.
                if (!searchListShown && searchIndex >= 0) {
                    ConversationSearchBar(searchState, searchIndex, ::showOlderResult, ::showNewerResult, { searchListShown = true }, conversationId = conversationId)
                }
            } else {
                Column(Modifier.navigationBarsPadding().imePadding()) {
                    HorizontalDivider()
                    typingText?.let { TypingIndicator(it) }
                    @Suppress("UNUSED_EXPRESSION") model.gateVersion
                    gate.pillUnreadCount?.let { unread ->
                        Row(Modifier.fillMaxWidth().padding(vertical = Spacing.xs), horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
                            AssistChip(
                                { summaryCount = unread; summary = null; scope.launch { summary = live.summarize(conversationId) } },
                                { Text("Résumer ce que j'ai raté") },
                                Modifier.testTag("conversation.summary"),
                                leadingIcon = { Icon(Icons.Filled.AutoAwesome, null, tint = palette.onBrand) },
                                colors = AssistChipDefaults.assistChipColors(containerColor = palette.primary, labelColor = palette.onBrand),
                            )
                            IconButton({ release(SummaryGate.Event.PILL_DISMISSED) }, Modifier.semantics { contentDescription = "Masquer le résumé" }) {
                                Icon(Icons.Filled.Cancel, null, tint = palette.primary)
                            }
                        }
                    }
                    (replyTo ?: editing)?.let { context ->
                        ComposerContextBar(
                            if (editing != null) "Modifier le message" else "Réponse à ${if (context.isMine) "toi" else context.authorText}",
                            Queries.previewText(
                                context.message.kind, context.message.body, context.message.isDeleted, context.message.voice?.durationMs,
                                context.message.file?.name, animated = context.message.image?.animated == true,
                                videoDurationMs = context.message.video?.durationMs,
                            ),
                        ) {
                            if (editing != null) draft.setTextAndPlaceCursorAtEnd("")
                            replyTo = null
                            editing = null
                        }
                    }
                    if (slashMenu.isNotEmpty()) SlashCommandSuggestions(slashMenu) { command ->
                        SlashCommands.complete(draft.text.toString(), slashCursor, command)?.let { done ->
                            draft.edit {
                                replace(0, length, done.text)
                                selection = TextRange(done.cursor)
                            }
                        }
                    }
                    if (mentionMenu != null) MentionSuggestions(mentionMenu, botNames.toSet(), mentionNicknames) { draft.setTextAndPlaceCursorAtEnd(MentionComposer.complete(draft.text.toString(), it)) }
                    if (emojiSuggestions.isNotEmpty()) EmojiSuggestions(emojiSuggestions) {
                        draft.setTextAndPlaceCursorAtEnd(EmojiComposer.complete(draft.text.toString(), it.emoji))
                        emojiUsage.record(it.emoji)
                        val key = EmojiComposer.usageKey(it.emoji)
                        emojiUsageCounts = emojiUsageCounts + (key to (emojiUsageCounts[key] ?: 0) + 1)
                    }
                    if (needsPreview(draft.text.toString())) ComposerPreviewBar(draft.text.toString(), myStyle, memberNames)
                    suggestion?.let { s ->
                        BijouSuggestionBar(
                            s, name = { id -> details?.members?.firstOrNull { it.id == id }?.name?.text ?: live.store.user(id)?.displayName ?: "Quelqu'un" },
                            onCreate = { onCreateBijou(s) }, onDismiss = { run { live.bijoux.dismissSuggestion(s) } },
                        )
                    }
                    if (composerState is Blocking.ComposerState.CannotWrite) CannotWriteNotice()
                    if (composerState is Blocking.ComposerState.BlockedByMe) {
                        BlockedComposerBar(composerState.text) { run { live.unblock(composerState.userId) } }
                    } else Composer(
                        draft, isEditing = editing != null, enabled = details != null, focusRequest = focusRequest,
                        onTyping = { if (details?.isSelf != true) live.userIsTyping(conversationId) }, onSend = ::send,
                        onPickPhoto = { picker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageAndVideo)) },
                        onRecordVideo = if (hasCamera) ({
                            val file = File(context.cacheDir, "camera/video-${System.currentTimeMillis()}.mp4").apply { parentFile?.mkdirs() }
                            val uri = FileProvider.getUriForFile(context, "${context.packageName}.files", file)
                            videoCameraUri = uri
                            videoCamera.launch(uri)
                        }) else null,
                        pendingVideo = if (editing == null) pendingVideo else null,
                        onRemoveVideo = {
                            pendingVideo?.prepared?.delete()
                            pendingVideoUri = null
                        },
                        onTakePhoto = if (hasCamera) ({
                            val file = File(context.cacheDir, "camera/photo-${System.currentTimeMillis()}.jpg").apply { parentFile?.mkdirs() }
                            val uri = FileProvider.getUriForFile(context, "${context.packageName}.files", file)
                            cameraUri = uri
                            camera.launch(uri)
                        }) else null,
                        onPasteImage = ::stagePastedPhoto,
                        pendingPhoto = if (editing == null) pendingPhoto else null,
                        onRemovePhoto = { pendingPhoto = null },
                        onPickFile = { filePicker.launch(arrayOf("*/*")) },
                        onPickGif = { gifPicker = true },
                        onCreatePoll = { onCreatePoll("") },
                        onCreateBijou = { onCreateBijou(null) },
                        pendingFile = if (editing == null) pendingFile else null,
                        onRemoveFile = { pendingFile = null },
                        voice = voice,
                        onStartVoice = if (editing == null) ({ startVoice() }) else null,
                        onDiscardVoice = recorder::discard,
                        onPauseVoice = recorder::pause,
                        onListenVoice = {
                            voicePlayer.stop()
                            recorder.toggleListening()
                        },
                        onSendVoice = ::sendVoice,
                    )
                }
            }
        },
    ) { padding ->
        Box(Modifier.padding(padding).fillMaxSize()) {
            // The animated bubbles on screen; the 3 newest play (#13).
            val byId = remember(rows) { rows.associateBy { it.id } }
            val playing by remember(rows) {
                derivedStateOf {
                    AnimatedSlots.playing(
                        listState.layoutInfo.visibleItemsInfo.mapNotNull { info ->
                            (info.key as? String)?.let { byId[it] }
                                ?.takeIf { it.message.image?.animated == true && !it.message.isDeleted }
                                ?.let { it.id to AnimatedSlots.order(it.message.seq, it.message.localOrder) }
                        }.toMap(),
                    )
                }
            }
            CompositionLocalProvider(LocalVoicePlayback provides playback, LocalOpeningFiles provides fileOpener.loading) {
            LazyColumn(Modifier.fillMaxSize().testTag("conversation.messages"), state = listState, reverseLayout = true) {
                itemsIndexed(rows, key = { _, row -> row.id }) { index, row ->
                    // The item list and the positions can come from two different emissions for one frame.
                    val position = positions.getOrNull(index) ?: LONE_BUBBLE
                    Column {
                        position.daySeparator?.let { DaySeparator(it) }
                        if (divider?.rowId == row.id) UnreadSeparator(divider.label)
                        if (row.message.kind == "system") {
                            SystemMessageRow(row.message.body)
                        } else if (Blocking.hidesMessage(row, isGroup, blocked, revealed)) {
                            HiddenMessageRow { revealed = revealed + row.id }
                        } else {
                            val clientId = row.message.clientId
                            val photoId = row.message.mediaId
                            val saved = photoId != null && photoId in savedMedia
                            val swipeSaves = photoId != null &&
                                SavePhotos.swipeLeft(SavePhotos.Facts.of(row.message, live.me), saved) == SavePhotos.SwipeLeft.SAVE
                            MessageBubble(
                                row, position, isGroup, live.me, memberNames, showOthers,
                                BubbleActions(
                                    onRetry = { clientId?.let(live::retry) },
                                    onReply = if (row.acceptsReplies) ({ reply(row) }) else null,
                                    onReadBy = if (row.acceptsReplies && details?.isSelf != true) ({ readByRow = row }) else null,
                                    onSavePhoto = if (swipeSaves) ({ savePhoto(photoId, row.message.createdAt, row.message.image?.mime) }) else null,
                                    onTapReply = row.reply?.let { r -> { jumpTo(r.messageId) } },
                                    onOpenImage = { viewer = Triple(it, row.message.createdAt, row.message.image) },
                                    onOpenVideo = { videoViewer = it },
                                    onOpenAvatar = { viewer = Triple(it, null, null) },
                                    onShowReactions = { reactionsRow = row },
                                    onToggleReaction = { emoji, removes -> run { live.toggleReaction(row.message.id, emoji, removes) } },
                                    onLongPress = { menuRow = row },
                                    onDoubleTap = QuickReactions.doubleTap(row, quick.emojis)?.takeIf { quickReactions }?.let { tap ->
                                        {
                                            toggle(row, tap.emoji)
                                            tap.emoji.takeUnless { tap.removes }
                                        }
                                    },
                                    onToggleVoice = { id ->
                                        recorder.stopListening()
                                        voicePlayer.toggle(id)
                                    },
                                    onSeekVoice = { id, fraction ->
                                        recorder.stopListening()
                                        voicePlayer.seek(id, fraction, row.message.voice?.durationMs ?: 0)
                                    },
                                    onOpenFile = fileOpener.open,
                                    poll = PollActions(
                                        me = live.me,
                                        vote = { ids -> suspendRunCatching { live.votePoll(row.message.id, ids) }.onFailure(::report).isSuccess },
                                        addOption = { pollSheet = PollSheet(row.message.id, PollSheet.Kind.ADD) },
                                        showVotes = { pollSheet = PollSheet(row.message.id, PollSheet.Kind.VOTES) },
                                        user = ::voter, name = ::voterName,
                                    ),
                                    bijou = bijouCardActions,
                                ),
                                isKing = isGroup && details?.conversation?.kingUserId == row.message.authorId,
                                upload = clientId?.let { uploads[it] },
                                isHighlighted = highlightedId == row.id,
                                isMenuTarget = menuRow?.id == row.id,
                                playsAnimation = row.id in playing,
                                isSaved = saved,
                                isTranslating = row.message.id in translating,
                            )
                        }
                    }
                }
            }
            }
            if (offline) Box(Modifier.align(Alignment.TopCenter)) { OfflineBanner() }
            val newestVisible by remember { derivedStateOf { listState.firstVisibleItemIndex == 0 } }
            if (!newestVisible && rows.isNotEmpty()) {
                // Landed on the « non lus » bar: counts the unread messages below it, like the bar.
                val newCount = if (model.landing is UnreadLanding.Decision.Land && !model.reachedNewest) {
                    rows.count { !it.isMine && (it.message.seq ?: 0) > (lastReadAtOpen ?: Long.MAX_VALUE) }
                } else {
                    rows.takeWhile { !it.isMine && (it.message.seq ?: 0) > (lastSeqAtOpen ?: Long.MAX_VALUE) }.size
                }
                JumpToLatestButton(newCount, { model.barHeld = false; scope.launch { listState.animateScrollToItem(0) } }, Modifier.align(Alignment.BottomEnd).padding(Spacing.l))
            }
            if (loadingMessage) LoadingMessageBanner(Modifier.align(Alignment.TopCenter))
            // The results cover the messages, from 2 characters, until one is tapped (#31).
            if (searching && searchListShown && searchState.phase != MessageSearchResults.Phase.IDLE) {
                ConversationSearchResults(
                    searchState, ::showResult, searcher::loadMore, searcher::retry, Modifier.matchParentSize(),
                    ask = askState, onAsk = asker::ask, onOpenSource = ::showSource,
                    conversationId = conversationId, titles = searchTitles,
                )
            }
        }
    }

    menuRow?.let { row ->
        // #3: no quick reactions next to the bar of a person I blocked.
        val accepts = row.acceptsReplies && row.message.status == DeliveryStatus.SENT && quickReactions
        MessageMenu(
            if (quickReactions) quick.emojis else emptyList(), row.reactions.filter { it.includesMe }.map { it.emoji }.toSet(), menuActions(row),
            onReact = if (accepts) ({ toggle(row, it) }) else null,
            onMoreEmoji = if (accepts) ({ menuRow = null; emojiRow = row }) else null,
            onDismiss = { menuRow = null },
        ) {
            MessageBubble(row, LONE_BUBBLE, false, live.me, memberNames, showOthers, BubbleActions(poll = PollActions(live.me, user = ::voter, name = ::voterName)), isSaved = row.message.mediaId in savedMedia)
        }
    }
    emojiRow?.let { row -> EmojiPickerSheet({ emojiRow = null; toggle(row, it) }) { emojiRow = null } }
    languageRow?.let { row ->
        // Read once per session; a failure closes the list with its message.
        LaunchedEffect(row.id) {
            if (languages == null) {
                suspendRunCatching { live.translationLanguages() }
                    .onSuccess { languages = it }
                    .onFailure { report(it); languageRow = null }
            }
        }
        TranslationLanguageSheet(
            languages,
            onPick = { language -> run { live.translate(row.message.id, language.code) } },
            onDismiss = { languageRow = null },
        )
    }
    reactionsRow?.let { row ->
        val current = rows.firstOrNull { it.id == row.id } ?: row
        ReactionsSheet(
            current.reactions, live.me, { emoji -> run { live.toggleReaction(current.message.id, emoji, true) } },
            names = details?.members?.associate { it.id to it.name }.orEmpty(),
        ) { reactionsRow = null }
    }
    readByRow?.let { row ->
        // Live: the page and the members are observed. Closes when the message is gone or deleted.
        val message = rows.firstOrNull { it.id == row.id }?.takeIf { it.acceptsReplies }?.message
        val seq = message?.seq
        if (message == null || seq == null) {
            LaunchedEffect(row.id) { readByRow = null }
        } else {
            details?.let { d ->
                val readBy = remember(d.members, message, live.me) { ReadBy.of(d.members, message.authorId, seq, message.createdAt, live.me) }
                ReadBySheet(readBy, live.me) { readByRow = null }
            }
        }
    }
    reportRow?.let { row ->
        val author = row.author
        ReportSheet(
            authorName = author?.displayName ?: row.authorText,
            canBlockAuthor = Blocking.canBlock(author, live.me) && author?.id !in blocked,
            onSubmit = { reason, alsoBlock -> live.report(row.message.id, reason, if (alsoBlock) author?.id else null) },
        ) { reportRow = null }
    }
    confirmBlock?.let { user ->
        ConfirmBlockDialog(user.displayName, onConfirm = { run { live.block(user.id) } }) { confirmBlock = null }
    }
    if (micDenied) MicrophoneDeniedDialog { micDenied = false }
    commandError?.let { message ->
        AlertDialog(
            onDismissRequest = { commandError = null },
            confirmButton = { TextButton({ commandError = null }) { Text("OK") } },
            text = { Text(message) },
            modifier = Modifier.testTag("conversation.commandError"),
        )
    }
    pollSheet?.let { sheet ->
        // Live, like « Qui a lu ». Closes when the message is gone or deleted.
        val poll = rows.firstOrNull { it.message.id == sheet.messageId }?.message?.takeIf { !it.isDeleted }?.poll
        when {
            poll == null -> LaunchedEffect(sheet) { pollSheet = null }
            sheet.kind == PollSheet.Kind.ADD ->
                PollAddOptionDialog(poll, onAdd = { live.addPollOption(sheet.messageId, it) }) { pollSheet = null }
            else -> PollVotesSheet(poll, live.me, ::voter, ::voterName) { pollSheet = null }
        }
    }
    if (gifPicker && editing == null) {
        GifPickerSheet(load = { q, p -> live.gifs(q, p) }, onPick = ::sendGif, onDismiss = { gifPicker = false })
    }
    viewer?.let { (mediaId, date, image) -> PhotoViewer(mediaId, date, image) { viewer = null } }
    videoViewer?.let { mediaId -> VideoPlayerDialog(mediaId) { videoViewer = null } }
    summaryCount?.let { count ->
        SummarySheet(count, summary, onRetry = { summary = null; scope.launch { summary = live.summarize(conversationId) } }) {
            summaryCount = null
            release(SummaryGate.Event.SUMMARY_CLOSED)
        }
    }
}
