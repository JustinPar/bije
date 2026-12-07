package com.riento.bije.kit.presentation

import com.riento.bije.kit.model.MessageDto
import com.riento.bije.kit.model.SharedPage
import com.riento.bije.kit.model.SharedTab
import com.riento.bije.kit.model.webUrl
import java.net.URI
import java.time.Instant
import java.time.ZoneId

/**
 * « Médias, liens et fichiers » of a conversation (spec 2026-10-20-media-links-files-design.md): what each tab shows,
 * read from `GET /conversations/{id}/shared` (the apps keep only part of the history), and its texts.
 */
object SharedItems {
    const val TITLE = "Médias, liens et fichiers"
    const val PAGE_SIZE = 50
    const val SELECT = "Sélectionner"
    const val CANCEL = "Annuler"
    const val SAVE = "Enregistrer"
    const val COPY = "Copier"
    const val RETRY = "Réessayer"

    fun title(tab: SharedTab) = when (tab) {
        SharedTab.MEDIA -> "Médias"
        SharedTab.LINKS -> "Liens"
        SharedTab.FILES -> "Fichiers"
    }

    fun empty(tab: SharedTab) = when (tab) {
        SharedTab.MEDIA -> "Aucun média"
        SharedTab.LINKS -> "Aucun lien"
        SharedTab.FILES -> "Aucun fichier"
    }

    /** The link a row of « Liens » shows and opens: its preview card's, else the body's first link. */
    fun link(message: MessageDto): String? = message.linkPreview?.webUrl ?: MarkdownDocument.firstLink(message.body)

    /** The row's title: the card's title, else the site (the card's name for it, else the host without `www.`), else the address. */
    fun linkTitle(message: MessageDto, url: String): String {
        val card = message.linkPreview?.takeIf { it.webUrl != null }
        return card?.title?.takeIf { it.isNotBlank() } ?: card?.siteName?.takeIf { it.isNotBlank() } ?: host(url) ?: url
    }

    /** `https://www.exemple.fr/page` → `exemple.fr`; null when the address has no host. */
    fun host(url: String): String? =
        runCatching { URI(url).host }.getOrNull()?.removePrefix("www.")?.takeIf { it.isNotEmpty() }

    /** « Léa · Hier » under a link or a file (the date as the conversation list writes it). */
    fun byline(author: String, date: Instant, now: Instant = Instant.now(), zone: ZoneId = ZoneId.systemDefault()) =
        "$author · ${DateLabels.listTimestamp(date, now, zone)}"

    /** The selection bar: « 1 sélectionné », « 3 sélectionnés ». */
    fun selectionCount(count: Int) = if (count <= 1) "$count sélectionné" else "$count sélectionnés"

    /**
     * After « Enregistrer »: « 3 photos enregistrées », « 2 vidéos enregistrées », « 3 médias enregistrés » (a mix,
     * #357), « 1 fichier enregistré »; a partial failure says so (« 2 sur 3 enregistrées », « enregistrés » for a mix
     * or files), a complete one too (« Aucune photo enregistrée »). [videos]: how many of the [total] are videos
     * (cases `saved_texts` of `contract/cases/videos.json`).
     */
    fun savedFeedback(tab: SharedTab, saved: Int, total: Int, videos: Int = 0): String {
        val (noun, feminine) = when {
            tab != SharedTab.MEDIA -> "fichier" to false
            videos <= 0 -> "photo" to true
            videos >= total -> "vidéo" to true
            else -> "média" to false
        }
        val plural = if (saved > 1) "s" else ""
        val done = "enregistré${if (feminine) "e" else ""}"
        return when {
            saved <= 0 -> "${if (feminine) "Aucune" else "Aucun"} $noun $done"
            saved < total -> "$saved sur $total $done$plural"
            else -> "$saved $noun$plural $done$plural"
        }
    }

    /** « Copier » in « Liens »: the addresses of the selection, one per line. */
    fun copiedText(urls: List<String>) = urls.joinToString("\n")

    /** After « Copier », where the system does not confirm a copy itself (Android 12 and older). */
    fun copiedFeedback(count: Int) = if (count <= 1) "Lien copié" else "$count liens copiés"

    /** TalkBack label of a cell of « Médias ». */
    fun mediaLabel(message: MessageDto, author: String): String {
        val what = when {
            message.kind == "video" -> message.video?.let { "Vidéo (${VideoRules.duration(it.durationMs)})" } ?: "Vidéo"
            message.image?.animated == true -> GifText.BADGE
            else -> "Photo"
        }
        return "$what de $author, ${DateLabels.listTimestamp(message.createdAt)}"
    }
}

/**
 * One tab's list as it loads, newest first, page after page: the next page asks for what is older than the
 * oldest loaded message; a page shorter than the limit is the end.
 */
data class SharedList(
    val messages: List<MessageDto> = emptyList(),
    val loading: Boolean = false,
    val end: Boolean = false,
    /** The last attempt failed (offline, older server): its French text, until « Réessayer ». */
    val error: String? = null,
    /** The last page's `next_before`; null: the oldest seq loaded (null for the first page). */
    private val next: Long? = null,
    /** Pages arrived so far: the end of the list asks again after each, even an empty one. */
    val pages: Int = 0,
) {
    /** `before` of the next page: what the server said, else the oldest seq loaded; null for the first one. */
    val before: Long? get() = next ?: messages.lastOrNull()?.seq

    /** Shown alone, in place of the list: nothing loaded yet. */
    val isEmpty: Boolean get() = messages.isEmpty()

    /** Near the end of the list: ask for the next page, unless one is on its way, the end was reached, or it failed. */
    val canLoadMore: Boolean get() = !loading && !end && error == null

    fun started() = copy(loading = true, error = null)

    /**
     * A page arrived: appended (a message already listed stays once). It goes on from its `next_before` when it has
     * one, even short or empty (« Liens »); without, the end when it is shorter than [limit] (a full page without one
     * costs one more, empty, request).
     */
    fun appending(page: SharedPage, limit: Int = SharedItems.PAGE_SIZE): SharedList {
        val known = messages.mapTo(HashSet()) { it.id }
        return copy(
            messages = messages + page.messages.filter { it.id !in known },
            loading = false,
            end = page.nextBefore == null && page.messages.size < limit,
            error = null,
            next = page.nextBefore,
            pages = pages + 1,
        )
    }

    fun failed(message: String) = copy(loading = false, error = message)
}
