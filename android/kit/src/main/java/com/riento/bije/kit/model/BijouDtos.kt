@file:UseSerializers(InstantSerializer::class)

package com.riento.bije.kit.model

import kotlinx.serialization.Serializable
import kotlinx.serialization.UseSerializers
import java.time.Instant

/*
 * Bijoux: events with their own discussion (docs/superpowers/specs/2026-10-20-bijoux-design.md, contract: section
 * « Bijoux »; BijeKit `BijouDTOs.swift`). Statuses and visibilities stay strings, as the other enums of the wire: a
 * value this app does not know never fails a payload (an unknown status reads as no answer, an unknown visibility as
 * private).
 */

/** My answer to a Bijou. [INVITED] is never sent, only read. */
object BijouStatus {
    const val INVITED = "invited"
    const val GOING = "going"
    const val MAYBE = "maybe"
    const val DECLINED = "declined"

    /** The answers this app knows; anything else is no answer. */
    fun known(status: String?): String? = status?.takeIf { it == INVITED || it == GOING || it == MAYBE || it == DECLINED }
}

/** `GET /bijoux?when=`. */
object BijouWhen {
    const val UPCOMING = "upcoming"
    const val PAST = "past"
}

@Serializable
data class BijouCounts(val going: Int = 0, val maybe: Int = 0, val invited: Int = 0)

/** The stored full image of a banner (`GET /media/{id}`, thumbnail `/thumb`). */
@Serializable
data class BannerDto(val id: String, val width: Int? = null, val height: Int? = null)

@Serializable
data class BijouResponseDto(val userId: String, val status: String, val invitedBy: String? = null)

@Serializable
data class BijouDto(
    val id: String,
    /** Its discussion (a group). */
    val conversationId: String,
    /** The conversation it was made from; null once that one is gone. */
    val originConversationId: String? = null,
    val ownerId: String,
    /** The human admins of the discussion, the owner first. */
    val organizerIds: List<String> = emptyList(),
    val title: String,
    val description: String? = null,
    val location: String? = null,
    val startsAt: Instant,
    val endsAt: Instant? = null,
    val banner: BannerDto? = null,
    val visibility: String = Visibility.PRIVATE,
    val guestsCanInvite: Boolean = false,
    val cancelledAt: Instant? = null,
    val counts: BijouCounts = BijouCounts(),
    /** Ordered like `going_preview`: by last change, then user id (« Non » included). */
    val responses: List<BijouResponseDto> = emptyList(),
    /** null without an answer row (a public Bijou I never answered). */
    val myStatus: String? = null,
    val createdAt: Instant,
    val updatedAt: Instant,
) {
    val isPublic: Boolean get() = visibility == Visibility.PUBLIC

    /** My answer, when this app knows it. */
    val status: String? get() = BijouStatus.known(myStatus)

    /** Over once its end has passed, or 6 hours after its start when it has no end (`contract/cases/bijoux.json`, `past`). */
    fun isOver(now: Instant): Boolean = !now.isBefore(endsAt ?: startsAt.plusSeconds(6 * 3600))
}

/** `my_status` was not in the card: the shared events leave it out, which is not the same as an explicit null. */
const val MY_STATUS_ABSENT = "absent"

/**
 * The card of a `bijou` message (`MessageDto.bijou`). `visible = false` is the reduced card of a private Bijou
 * (« 🔒 Sur invitation »): only id, title, start, banner, visibility, `cancelled` and header are filled.
 */
@Serializable
data class BijouCardDto(
    val id: String,
    val title: String,
    val startsAt: Instant,
    val endsAt: Instant? = null,
    val location: String? = null,
    val banner: BannerDto? = null,
    val visibility: String? = null,
    val cancelled: Boolean = false,
    val counts: BijouCounts? = null,
    /** The first people who go, three at most. */
    val goingPreview: List<String> = emptyList(),
    /** "created" | "shared". */
    val header: String? = null,
    val visible: Boolean = true,
    /**
     * The reader's answer, present only in answers made for a reader (history, snapshot, share); [MY_STATUS_ABSENT]
     * when the key was missing (events), null for an explicit null (no answer).
     */
    val myStatus: String? = MY_STATUS_ABSENT,
) {
    /** The `my_status` key was there, even as null. */
    val hasMyStatus: Boolean get() = myStatus != MY_STATUS_ABSENT

    /** My answer, when this app knows it (absent: none). */
    val status: String? get() = BijouStatus.known(myStatus)
}

/** « Qui est chaud ? »: an outing the AI read in a short yes, offered to its proposer only. */
@Serializable
data class BijouSuggestionDto(
    val id: String,
    val conversationId: String,
    val sourceMessageId: String,
    val title: String,
    val startsAt: Instant? = null,
    val location: String? = null,
    /** Who said yes, never the proposer. */
    val yesUserIds: List<String> = emptyList(),
    val createdAt: Instant,
)

/** `GET /bijoux/suggestions`. */
@Serializable
data class BijouSuggestionsResponse(val suggestions: List<BijouSuggestionDto> = emptyList())

/** `GET /me/calendar-feed`: the Agenda Bije address (`webcal://` to subscribe, `https://` to copy). */
@Serializable
data class CalendarFeedDto(
    val url: String,
    val httpsUrl: String,
    /** The « subscribe » sheet was already shown. */
    val offered: Boolean = false,
)

/** One page of `GET /bijoux`, 50 at most; [next] goes back as `before`. */
@Serializable
data class BijouPage(val bijoux: List<BijouDto> = emptyList(), val next: String? = null)

/**
 * `GET /conversations/{id}/bijoux` (spec 2026-11-20-conversation-bijoux-design.md): the Bijoux born in a conversation
 * that I see, the upcoming ones first (soonest first), then the past ones (latest first); 200 at most, no pages.
 */
@Serializable
data class ConversationBijouxResponse(val bijoux: List<BijouDto> = emptyList())
