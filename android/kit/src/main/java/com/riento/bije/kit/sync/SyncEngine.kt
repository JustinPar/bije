package com.riento.bije.kit.sync

import com.riento.bije.kit.model.EventPayload
import com.riento.bije.kit.model.MessageDto
import com.riento.bije.kit.model.SettingsDto
import com.riento.bije.kit.model.SyncResponse
import com.riento.bije.kit.net.ApiClient
import com.riento.bije.kit.net.ApiError
import com.riento.bije.kit.store.ApplyOutcome
import com.riento.bije.kit.store.Store
import com.riento.bije.kit.store.StoreWipedException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

class SyncException(val reason: Reason) : Exception(reason.name) {
    enum class Reason {
        /** The server kept asking for a full resync (reset or unknown conversation) within one call. */
        RESYNC_LOOP,

        /** The server said `has_more` without moving the cursor: pulling again would loop forever. */
        CURSOR_DID_NOT_ADVANCE,
    }
}

/**
 * Pulls `/sync` from the stored cursor until `has_more` is false, then flushes the outbox
 * (BijeKit `SyncEngine`). Handles `sync_reset` (purge, `since=0`) and unknown conversations
 * (`since=0` without purge). Concurrent [sync] calls coalesce: callers share the running pass plus
 * at most one rerun. A failure is thrown to every waiting caller and never retried here.
 */
class SyncEngine(
    private val api: ApiClient,
    private val store: Store,
    private val me: String,
    /** The app's single outbox. */
    private val outbox: Outbox,
    private val scope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.IO),
) {
    private val lock = Mutex()
    private var running: CompletableDeferred<Unit>? = null
    private var rerun = false

    /** `GET /quick-reactions` is due: at start, after a snapshot, after `quick_reactions.changed`, after a failed fetch. */
    private var quickReactionsStale = true

    /** Same for `GET /settings`, after `settings.changed`. */
    private var settingsStale = true

    /** Others' new messages from incremental events (never from a snapshot), once stored. */
    @Volatile
    var onIncoming: ((List<MessageDto>) -> Unit)? = null

    /** Each answer of `GET /settings`, once stored (never after a 404). */
    @Volatile
    var onSettings: ((SettingsDto) -> Unit)? = null

    /** Groups whose AI memory changed, from incremental events (never from a snapshot). */
    @Volatile
    var onAiMemoryChanged: ((List<String>) -> Unit)? = null

    /**
     * Bijoux to refetch, from incremental events (never from a snapshot): those of `bijou.changed`, and those whose
     * card came reduced (`visible = false`, what shared events always carry for a private Bijou).
     */
    @Volatile
    var onBijouChanged: ((List<String>) -> Unit)? = null

    /** Conversations whose « Qui est chaud ? » suggestions changed (private events). */
    @Volatile
    var onBijouSuggestionsChanged: ((List<String>) -> Unit)? = null

    /** `public_groups.changed` came, or a snapshot (which skips events): the dot of « Groupes publics » is to be read again. */
    @Volatile
    var onPublicGroupsChanged: (() -> Unit)? = null

    /** `server.updated` came (multi-server): the server's name, colour or logo changed, `/server/info` is to be read again. */
    @Volatile
    var onServerUpdated: (() -> Unit)? = null

    suspend fun sync() {
        val (pass, start) = lock.withLock {
            running?.let {
                rerun = true
                it to false
            } ?: run {
                rerun = false
                CompletableDeferred<Unit>().also { running = it } to true
            }
        }
        if (start) scope.launch { runPasses(pass) }
        pass.await()
    }

    private suspend fun runPasses(pass: CompletableDeferred<Unit>) {
        // A logout wipe while this pass is in flight makes every later write of the pass throw.
        val generation = store.generation
        try {
            while (true) {
                pullAll(generation)
                refreshQuickReactionsIfStale(generation)
                refreshSettingsIfStale(generation)
                outbox.flush()
                // A sync() that arrives before this pass's first turn sets `rerun` too: it is cleared only
                // here, once a pass has run, never at the start of one (BijeKit `takeRerun`). `running` is
                // cleared under the same lock as this check: no request slips in between.
                val done = lock.withLock {
                    val again = rerun
                    rerun = false
                    if (!again) running = null
                    !again
                }
                if (done) break
            }
            pass.complete(Unit)
        } catch (e: Throwable) {
            lock.withLock { running = null }
            pass.completeExceptionally(e)
        }
    }

    private suspend fun pullAll(generation: Int) {
        var cursor = store.cursor()
        var fullResyncs = 0
        while (true) {
            val response: SyncResponse = try {
                api.sync(cursor)
            } catch (e: ApiError) {
                if (e.code != "sync_reset") throw e
                fullResyncs += 1
                if (fullResyncs > 2) throw SyncException(SyncException.Reason.RESYNC_LOOP)
                store.purgeMirror(generation)
                cursor = 0
                continue
            }
            if (response.snapshot != null || response.events.any { it.payload == EventPayload.QuickReactionsChanged }) quickReactionsStale = true
            if (response.snapshot != null || response.events.any { it.payload == EventPayload.SettingsChanged }) settingsStale = true
            if (response.snapshot != null || response.events.any { it.payload == EventPayload.PublicGroupsChanged }) onPublicGroupsChanged?.invoke()
            if (response.events.any { it.payload == EventPayload.ServerUpdated }) onServerUpdated?.invoke()
            val snapshot = response.snapshot
            if (snapshot != null) {
                store.applySnapshot(snapshot, response.cursor, generation)
            } else if (store.applyEvents(response.events, response.cursor, me, generation) == ApplyOutcome.NEEDS_FULL_RESYNC) {
                fullResyncs += 1
                if (fullResyncs > 2) throw SyncException(SyncException.Reason.RESYNC_LOOP)
                cursor = 0
                continue
            } else {
                val incoming = response.events.mapNotNull { (it.payload as? EventPayload.MessageNew)?.message?.takeIf { m -> m.authorId != me } }
                if (incoming.isNotEmpty()) onIncoming?.invoke(incoming)
                val memory = response.events.mapNotNull { (it.payload as? EventPayload.AiMemoryChanged)?.conversationId }
                if (memory.isNotEmpty()) onAiMemoryChanged?.invoke(memory)
                val bijoux = response.events.flatMap { event ->
                    when (val p = event.payload) {
                        is EventPayload.BijouChanged -> listOf(p.bijouId)
                        is EventPayload.MessageNew -> listOfNotNull(p.message.bijou?.takeIf { !it.visible }?.id)
                        is EventPayload.MessageUpdated -> listOfNotNull(p.message.bijou?.takeIf { !it.visible }?.id)
                        is EventPayload.ConversationUpdated -> p.bundle.messages.orEmpty().mapNotNull { it.bijou?.takeIf { c -> !c.visible }?.id }
                        else -> emptyList()
                    }
                }.distinct()
                if (bijoux.isNotEmpty()) onBijouChanged?.invoke(bijoux)
                val suggestions = response.events.mapNotNull { (it.payload as? EventPayload.BijouSuggestionChanged)?.conversationId }
                if (suggestions.isNotEmpty()) onBijouSuggestionsChanged?.invoke(suggestions)
            }
            if (!response.hasMore) return
            if (response.cursor <= cursor) throw SyncException(SyncException.Reason.CURSOR_DID_NOT_ADVANCE)
            cursor = response.cursor
        }
    }

    private suspend fun refreshQuickReactionsIfStale(generation: Int) {
        if (!quickReactionsStale) return
        try {
            store.replaceQuickReactionPrefs(api.quickReactions(), generation)
            quickReactionsStale = false
        } catch (e: ApiError) {
            when {
                e.status == 404 -> {
                    store.markQuickReactionsUnsupported(generation); quickReactionsStale = false
                }
                e.isUnauthorized -> throw e
                else -> Unit
            }
        }
    }

    private suspend fun refreshSettingsIfStale(generation: Int) {
        if (!settingsStale) return
        try {
            val settings = api.settings()
            store.replaceSettings(settings, generation)
            settingsStale = false
            onSettings?.invoke(settings)
        } catch (e: ApiError) {
            when {
                // The defaults apply; the next session asks again.
                e.status == 404 -> {
                    store.markSettingsUnsupported(generation); settingsStale = false
                }
                e.isUnauthorized -> throw e
                else -> Unit
            }
        }
    }
}
