package com.riento.bije.kit.presentation

import com.riento.bije.kit.model.AutoSaveOverride
import com.riento.bije.kit.model.MessageDto
import com.riento.bije.kit.model.SettingsDto
import com.riento.bije.kit.store.MessageRecord
import java.time.Instant

/**
 * A received photo the auto-save rule accepted: the app saves it like « Enregistrer la photo », then marks it saved. A
 * video ([isVideo], #358) goes to `Movies/Bije`.
 */
data class AutoSavePhoto(val mediaId: String, val conversationId: String, val createdAt: Instant, val mime: String, val isVideo: Boolean = false)

/**
 * Saving photos (spec 2026-10-20-media-links-files-design.md, cases `contract/cases/save_photos.json`): which
 * received photos save themselves, and where « Enregistrer la photo » is offered. « Saved » is this device's
 * own mark ([com.riento.bije.kit.store.Store.markSaved]), set when a save succeeded.
 */
object SavePhotos {
    /** What the rules read of one message. [animated]: a GIF or an animated WebP (`image` absent: a photo). */
    data class Facts(val kind: String, val fromMe: Boolean, val deleted: Boolean, val hasMedia: Boolean, val animated: Boolean) {
        companion object {
            fun of(message: MessageDto, me: String) = Facts(
                message.kind, message.authorId == me, message.deletedAt != null, message.mediaId != null, message.image?.animated == true,
            )

            fun of(message: MessageRecord, me: String) = Facts(
                message.kind, message.authorId == me, message.isDeleted, message.mediaId != null, message.image?.animated == true,
            )
        }
    }

    /** What swiping a bubble to the left does. */
    enum class SwipeLeft {
        /** Saves the photo (a received one, not saved yet). */
        SAVE,

        /** « Qui a lu », on a message that accepts it. */
        READERS,
    }

    /** My own choice for [conversationId], null when it follows my account. */
    fun conversationChoice(settings: SettingsDto, conversationId: String): Boolean? =
        settings.autoSavePhotosOverrides.firstOrNull { it.conversationId == conversationId }?.autoSavePhotos

    /** `auto_save`: the conversation's choice, else the account's; then a photo from someone else, there, not saved yet. */
    fun autoSave(account: Boolean, conversation: Boolean?, message: Facts, saved: Boolean): Boolean =
        (conversation ?: account) && message.kind == "image" && !message.deleted && message.hasMedia && !message.animated &&
            !message.fromMe && !saved

    /**
     * `auto_save` of `contract/cases/videos.json` (#358): the conversation's choice, else the account's for photos, says
     * yes; the account's video switch is on; the phone is on an unmetered network (Wi-Fi) as the video arrives; then
     * a video from someone else, there, not saved yet. A video refused for the network is not kept for later.
     */
    fun autoSaveVideo(photos: Boolean, videos: Boolean, conversation: Boolean?, unmetered: Boolean, message: Facts, saved: Boolean): Boolean =
        (conversation ?: photos) && videos && unmetered && !message.deleted && message.hasMedia && !message.fromMe && !saved

    /** `save_offer.menu`: « Enregistrer la photo » in the message's menu (photos and GIFs, mine too). */
    fun offersSave(message: Facts, saved: Boolean): Boolean =
        message.kind == "image" && !message.deleted && message.hasMedia && !saved

    /** `save_offer.swipe_left`: saving a received photo not saved yet; « Qui a lu » otherwise (my photo shows who saw it). */
    fun swipeLeft(message: Facts, saved: Boolean): SwipeLeft =
        if (offersSave(message, saved) && !message.fromMe) SwipeLeft.SAVE else SwipeLeft.READERS

    /**
     * Others' new messages, as the sync received them (never a snapshot nor older history): the photos to save
     * now under [settings], and the videos when [unmetered] (#358), each media once. [isSaved] reads this device's marks.
     * Never those of a person I blocked (#3).
     */
    fun candidates(
        incoming: List<MessageDto>, me: String, settings: SettingsDto, unmetered: Boolean = false, isSaved: (String) -> Boolean,
    ): List<AutoSavePhoto> =
        incoming.mapNotNull { message ->
            val mediaId = message.mediaId ?: return@mapNotNull null
            if (settings.blockedUserIds?.contains(message.authorId) == true) return@mapNotNull null
            val conversation = conversationChoice(settings, message.conversationId)
            val facts = Facts.of(message, me)
            if (message.kind == "video") {
                val accepted = autoSaveVideo(settings.autoSavePhotos, settings.autoSaveVideos, conversation, unmetered, facts, isSaved(mediaId))
                return@mapNotNull if (accepted) {
                    AutoSavePhoto(mediaId, message.conversationId, message.createdAt, message.video?.mime ?: "video/mp4", isVideo = true)
                } else {
                    null
                }
            }
            val accepted = autoSave(settings.autoSavePhotos, conversation, facts, isSaved(mediaId))
            if (accepted) AutoSavePhoto(mediaId, message.conversationId, message.createdAt, message.image?.mime ?: "image/jpeg") else null
        }.distinctBy { it.mediaId }

    /** [overrides] with [conversationId]'s choice set (null removes it), by conversation id like the server's. */
    fun withOverride(overrides: List<AutoSaveOverride>, conversationId: String, value: Boolean?): List<AutoSaveOverride> =
        (overrides.filterNot { it.conversationId == conversationId } + listOfNotNull(value?.let { AutoSaveOverride(conversationId, it) }))
            .sortedBy { it.conversationId }

    // Texts, the same in the settings, the conversation's info and the bubbles.

    const val TITLE = "Enregistrer les photos reçues"

    /** Under the account's switch (the iPhone says « dans Photos »). */
    const val HELP = "Les photos que les autres t'envoient vont dans la galerie dès qu'elles arrivent. Pas les GIF. " +
        "Chaque conversation peut faire autrement, dans ses infos."

    /** The switch under « Enregistrer les photos reçues » (#358). */
    const val VIDEOS_TITLE = "Enregistrer aussi les vidéos (en Wi-Fi)"

    const val ALWAYS = "Toujours"
    const val NEVER = "Jamais"

    /** The conversation's choice as its info shows it and its menu lists it. */
    fun choiceLabel(conversation: Boolean?, account: Boolean): String = when (conversation) {
        true -> ALWAYS
        false -> NEVER
        null -> defaultLabel(account)
    }

    /** « Par défaut (Oui) »: following the account. */
    fun defaultLabel(account: Boolean) = if (account) "Par défaut (Oui)" else "Par défaut (Non)"

    /** The menu entry, the bubble's accessibility action and the viewer's button. */
    const val SAVE_ACTION = "Enregistrer la photo"

    /** The mark's accessibility label on a photo, and on a file. */
    const val SAVED_LABEL = "Déjà enregistrée"
    const val SAVED_FILE_LABEL = "Déjà enregistré"

    /** Android 9 and older, when the storage permission was refused while switching auto-save on: the setting stays. */
    const val STORAGE_NEEDED = "Autorise Bije à enregistrer des photos dans les réglages."
}
