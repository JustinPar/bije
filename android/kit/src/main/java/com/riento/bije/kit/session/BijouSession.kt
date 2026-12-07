package com.riento.bije.kit.session

import com.riento.bije.kit.coroutines.suspendRunCatching
import com.riento.bije.kit.model.BijouDto
import com.riento.bije.kit.model.BijouForm
import com.riento.bije.kit.model.BijouStatus
import com.riento.bije.kit.model.BijouSuggestionDto
import com.riento.bije.kit.model.BijouWhen
import com.riento.bije.kit.model.CalendarFeedDto
import com.riento.bije.kit.model.Change
import com.riento.bije.kit.model.MessageDto
import com.riento.bije.kit.model.Requests
import com.riento.bije.kit.net.ApiClient
import com.riento.bije.kit.net.ApiError
import com.riento.bije.kit.net.MediaPurpose
import com.riento.bije.kit.presentation.BijouRules
import com.riento.bije.kit.store.Store
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.withContext
import java.time.Instant
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap

/** What a Bijou route says that the app tells apart. */
sealed class BijouError(message: String) : Exception(message) {
    /** 409 `bijou_closed` on an answer: over or cancelled, « Ce Bijou n'accepte plus de réponses. ». */
    data object Closed : BijouError("bijou closed")

    /** 409 `bijou_closed` on any other action (invite, share, edit, cancel): « Ce Bijou est terminé ou annulé. ». */
    data object Ended : BijouError("bijou ended")

    /** 404: the Bijou does not exist or I may not see it any more (the cache dropped it). */
    data object Unavailable : BijouError("bijou unavailable")

    /** 404 on the list: a server older than the Bijoux. */
    data object Unsupported : BijouError("bijoux unsupported")
}

/** What an edit does to the banner; [Set] carries a prepared JPEG. */
sealed interface BannerChange {
    data object Keep : BannerChange
    data object Remove : BannerChange
    class Set(val jpeg: ByteArray) : BannerChange
}

/**
 * The Bijoux of a session (BijeKit `LiveSession+Bijoux.swift`): the tab's lists in the store, the badge, the
 * suggestions, the Agenda Bije address, and every action of the detail page, the form and the card. Not in the
 * snapshot: the session loads the upcoming ones when it opens and at every reconnection, and refetches a Bijou at each
 * `bijou.changed` and for every reduced card an event brings. No offline queue: errors reach the screen.
 */
class BijouSession internal constructor(
    private val api: ApiClient,
    private val store: Store,
    val me: String,
    private val serverUrl: String,
    /** The clock of the Bijoux (what is over, the badge, the list's headings). */
    val clock: () -> Instant,
    private val isStopped: () -> Boolean,
    /** Asks the session for a sync (a new card, a discussion joined or left). */
    private val requestSync: () -> Unit,
) {
    private val _suggestions = MutableStateFlow<List<BijouSuggestionDto>>(emptyList())

    /** My « Qui est chaud ? » suggestions, newest first. */
    val suggestions: StateFlow<List<BijouSuggestionDto>> = _suggestions

    private val _badge = MutableStateFlow(0)

    /** The tab badge: invitations I have not answered. */
    val badge: StateFlow<Int> = _badge

    private val _calendarFeed = MutableStateFlow<CalendarFeedDto?>(null)

    /** The Agenda Bije address, once loaded. */
    val calendarFeed: StateFlow<CalendarFeedDto?> = _calendarFeed

    private val _unavailable = MutableStateFlow<Set<String>>(emptySet())

    /** Bijoux the server hides from me now (404): an open detail page closes. */
    val unavailable: StateFlow<Set<String>> = _unavailable

    private val _hasMore = MutableStateFlow<Set<String>>(emptySet())

    /** The lists with a next page ([load] with `more`). */
    val hasMore: StateFlow<Set<String>> = _hasMore

    private val _changes = MutableSharedFlow<String>(extraBufferCapacity = 64)

    /**
     * The Bijoux a `bijou.changed` (or a reduced card) named, once refetched: a list the store does not hold (the
     * Bijoux of a conversation's « Infos ») loads again when one of its Bijoux is here.
     */
    val changes: SharedFlow<String> = _changes

    private val cursors = ConcurrentHashMap<String, String>()

    /** Banners uploaded for a creation not yet confirmed, by form `client_id`: a retry does not upload twice. */
    private val bannerUploads = ConcurrentHashMap<String, Pair<ByteArray, String>>()

    private suspend fun <T> io(block: suspend () -> T): T = withContext(Dispatchers.IO) { block() }

    // Loading

    /**
     * The first page of a list (it replaces the cached list) or the next one. Returns whether more pages follow. A
     * server older than the Bijoux throws [BijouError.Unsupported].
     */
    suspend fun load(whenParam: String, more: Boolean = false): Boolean = io {
        val cursor = if (more) cursors[whenParam] ?: return@io false else null
        val page = try {
            api.bijoux(whenParam, cursor)
        } catch (e: ApiError) {
            if (e.status == 404) throw BijouError.Unsupported else throw e
        }
        if (isStopped()) return@io false
        store.saveBijoux(page.bijoux, replacing = if (more) null else whenParam, now = clock())
        page.next?.let { cursors[whenParam] = it } ?: cursors.remove(whenParam)
        _hasMore.update { if (page.next != null) it + whenParam else it - whenParam }
        _unavailable.update { it - page.bijoux.map { b -> b.id }.toSet() }
        refreshBadge()
        page.next != null
    }

    /** Opening a session and every reconnection: the upcoming Bijoux (badge) and the suggestions. Errors are ignored. */
    internal suspend fun loadInBackground() {
        suspendRunCatching { load(BijouWhen.UPCOMING) }
        reloadSuggestions()
    }

    /** One Bijou from the server. 404: it is gone for me, the cached copy goes and its cards are reduced. */
    suspend fun refresh(id: String): BijouDto? = io {
        try {
            val bijou = api.bijou(id)
            if (!isStopped()) keep(bijou)
            bijou
        } catch (e: ApiError) {
            if (e.status != 404) throw e
            if (!isStopped()) drop(id)
            null
        }
    }

    /** The events: Bijoux that changed, and cards that came reduced. Errors are ignored (the next event retries). */
    internal suspend fun refresh(ids: List<String>) {
        for (id in ids.distinct()) {
            suspendRunCatching { refresh(id) }
            _changes.tryEmit(id)
        }
    }

    /**
     * `GET /conversations/{id}/bijoux` (spec 2026-11-20-conversation-bijoux-design.md): the Bijoux born in
     * [conversationId] that I see, in the server's order, fetched each time (never stored). Any error passes through,
     * a 404 from a server older than the route included: the « Infos » section stays hidden.
     */
    suspend fun ofConversation(conversationId: String): List<BijouDto> = io { api.conversationBijoux(conversationId) }

    /** The badge from the cached upcoming Bijoux. */
    fun refreshBadge() {
        val now = clock()
        _badge.value = runCatching { BijouRules.badgeCount(store.bijoux(BijouWhen.UPCOMING, now), now) }.getOrDefault(_badge.value)
    }

    private fun drop(id: String) {
        store.deleteBijou(id)
        _unavailable.update { it + id }
        refreshBadge()
    }

    private fun keep(bijou: BijouDto) {
        store.saveBijoux(listOf(bijou), now = clock())
        _unavailable.update { it - bijou.id }
        refreshBadge()
    }

    /**
     * Closed and invisible, for the routes of one Bijou. A closed one is [BijouError.Closed] for an answer
     * ([answering]), [BijouError.Ended] for every other action.
     */
    private suspend fun <T> route(id: String, answering: Boolean = false, call: suspend () -> T): T = try {
        call()
    } catch (e: ApiError) {
        when {
            e.status == 409 && e.code == "bijou_closed" -> throw if (answering) BijouError.Closed else BijouError.Ended
            e.status == 404 -> {
                drop(id)
                throw BijouError.Unavailable
            }
            else -> throw e
        }
    }

    // Create, edit

    /** A new `client_id` for a form: kept while the form is open, so a double tap or a retry makes one Bijou. */
    fun newClientId(): String = UUID.randomUUID().toString().lowercase()

    /**
     * The banner (a prepared JPEG) goes up first (`purpose=banner`), once per [clientId], then the Bijou. The card
     * appears in [originConversationId] with the next sync.
     */
    suspend fun create(
        form: BijouForm,
        clientId: String,
        banner: ByteArray? = null,
        originConversationId: String? = null,
        inviteUserIds: List<String> = emptyList(),
        inviteOriginMembers: Boolean = false,
        suggestionId: String? = null,
    ): BijouDto = io {
        val bannerId = banner?.let { jpeg ->
            bannerUploads[clientId]?.takeIf { it.first.contentEquals(jpeg) }?.second
                ?: api.uploadMedia(jpeg, MediaPurpose.BANNER).id.also { bannerUploads[clientId] = jpeg to it }
        }
        // At most 200 ids per call: the first ones with the creation, the rest as invitations.
        val guests = inviteUserIds.distinct().chunked(INVITE_CHUNK)
        var bijou = api.createBijou(
            Requests.createBijou(clientId, form, bannerId, originConversationId, guests.firstOrNull().orEmpty(), inviteOriginMembers, suggestionId),
        )
        bannerUploads.remove(clientId)
        keep(bijou)
        for (chunk in guests.drop(1)) bijou = route(bijou.id) { api.inviteToBijou(bijou.id, chunk) }.also(::keep)
        if (suggestionId != null) _suggestions.update { list -> list.filterNot { it.id == suggestionId } }
        requestSync()
        bijou
    }

    /** Only what differs from [original] is sent. */
    suspend fun update(original: BijouDto, form: BijouForm, banner: BannerChange = BannerChange.Keep): BijouDto = io {
        val change: Change<String> = when (banner) {
            BannerChange.Keep -> Change.Unchanged
            BannerChange.Remove -> if (original.banner != null) Change.Remove else Change.Unchanged
            is BannerChange.Set -> Change.Set(api.uploadMedia(banner.jpeg, MediaPurpose.BANNER).id)
        }
        val body = Requests.updateBijou(original, form, change)
        val bijou = if (body.isEmpty()) original else route(original.id) { api.updateBijou(original.id, body) }
        keep(bijou)
        bijou
    }

    // Answer, invite, share, cancel

    /**
     * Records my answer everywhere (the Bijou, its cards, the badge). No Agenda Bije offer follows (#253): the Bijou
     * only offers to add itself to the calendar, the subscription lives in the settings.
     */
    suspend fun respond(bijou: BijouDto, status: String): Unit = io {
        val answered = route(bijou.id, answering = true) { api.respondBijou(bijou.id, status) }
        keep(answered)
        store.applyMyBijouStatus(bijou.id, answered.myStatus ?: status)
        refreshBadge()
        // Joined or left the discussion.
        requestSync()
    }

    /** At most 200 ids per call, as many calls as needed. */
    suspend fun invite(bijouId: String, userIds: List<String>): BijouDto? = io {
        var last: BijouDto? = null
        for (chunk in userIds.distinct().chunked(INVITE_CHUNK)) {
            last = route(bijouId) { api.inviteToBijou(bijouId, chunk) }.also(::keep)
        }
        last
    }

    /** An organizer takes [userId] off the Bijou (#271); the returned Bijou replaces the stored one. */
    suspend fun uninvite(bijouId: String, userId: String): BijouDto = io {
        // A 404 here can be the person (already uninvited) as well as the Bijou: the Bijou is read again.
        val bijou = route(bijouId) {
            try {
                api.uninviteFromBijou(bijouId, userId)
            } catch (e: ApiError) {
                if (e.status != 404) throw e
                null
            }
        }
        bijou?.also(::keep) ?: refresh(bijouId) ?: throw BijouError.Unavailable
    }

    /**
     * Posts the card in a conversation; the rendered message is stored at once (the event follows). [clientId]
     * makes a repeated call the same share. A 404 here can be the conversation as well as the Bijou: only « ended »
     * is told apart.
     */
    suspend fun share(bijouId: String, conversationId: String, inviteMembers: Boolean?, clientId: String = newClientId()): MessageDto = io {
        val message = try {
            api.shareBijou(bijouId, conversationId, clientId, inviteMembers)
        } catch (e: ApiError) {
            if (e.status == 409 && e.code == "bijou_closed") throw BijouError.Ended else throw e
        }
        store.insertMessage(message)
        message
    }

    suspend fun cancel(id: String): BijouDto = io {
        route(id) { api.cancelBijou(id) }.also(::keep)
    }

    // Suggestions

    /** Errors keep what is shown (an older server has no suggestions). */
    suspend fun reloadSuggestions() {
        val fresh = suspendRunCatching { io { api.bijouSuggestions() } }.getOrNull() ?: return
        if (!isStopped()) _suggestions.value = fresh
    }

    /** Gone at once; back if the server could not be reached. */
    suspend fun dismissSuggestion(suggestion: BijouSuggestionDto) {
        val before = _suggestions.value
        if (before.none { it.id == suggestion.id }) return
        _suggestions.value = before.filterNot { it.id == suggestion.id }
        try {
            io { api.dismissBijouSuggestion(suggestion.id) }
        } catch (e: Exception) {
            if (e is ApiError && e.status == 404) return
            _suggestions.update { now -> if (now.any { it.id == suggestion.id }) now else (now + suggestion).sortedByDescending { it.createdAt } }
            throw e
        }
    }

    // Agenda Bije

    suspend fun loadCalendarFeed(): CalendarFeedDto = io { api.calendarFeed() }.also { _calendarFeed.value = it }

    /** A new address; the old one stops working. */
    suspend fun resetCalendarFeed(): CalendarFeedDto = io { api.resetCalendarFeed() }.also { _calendarFeed.value = it }

    /** What 📅 hands to the calendar app, with the link on this session's server. */
    fun calendarEvent(bijou: BijouDto): BijouRules.CalendarEvent = BijouRules.calendarEvent(bijou, serverUrl)

    private companion object {
        const val INVITE_CHUNK = 200
    }
}
