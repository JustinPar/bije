package com.riento.bije.kit.sync

import com.riento.bije.kit.model.Requests
import com.riento.bije.kit.net.ApiClient
import com.riento.bije.kit.net.ApiError
import com.riento.bije.kit.net.MediaPurpose
import com.riento.bije.kit.presentation.SlashCommands
import com.riento.bije.kit.presentation.UploadProgress
import com.riento.bije.kit.store.OutboxRecord
import com.riento.bije.kit.store.Store
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import java.io.File

/**
 * Sends the outbox in order (BijeKit `Outbox`). A transient failure (network, 5xx, 401, 408, 429)
 * stops the drain and leaves the queue as is, for the next [flush] (after a sync, a reconnect, a
 * new send). A definitive 4xx marks that message failed and moves on to the next one. No timer.
 */
class Outbox(
    private val api: ApiClient,
    private val store: Store,
    /** The bytes of the upload sent so far, then null when the send of the photo, voice message, file or video is over. */
    private val onProgress: (clientId: String, progress: UploadProgress?) -> Unit = { _, _ -> },
    /** A message just marked failed by a definitive error (a « / » command's 400, #267). */
    private val onFailed: (item: OutboxRecord, error: ApiError) -> Unit = { _, _ -> },
    /** A message the server accepted (#3: its conversation's « Tu ne peux pas écrire… » goes). */
    private val onSent: (item: OutboxRecord) -> Unit = {},
    /** The device's language, sent with each message for `/traduire` in reply (2026-11-04). */
    private val locale: () -> String = { java.util.Locale.getDefault().toLanguageTag() },
) {
    private val lock = Mutex()
    private var draining = false
    private var again = false

    /**
     * Returns when the queue is empty or blocked by a transient failure. A call made while a drain
     * is running only asks for one more pass and returns at once.
     */
    suspend fun flush() {
        lock.withLock {
            if (draining) {
                again = true
                return
            }
            draining = true
        }
        try {
            while (true) {
                lock.withLock { again = false }
                drain()
                lock.withLock {
                    if (!again) {
                        draining = false
                        return
                    }
                }
            }
        } catch (e: Throwable) {
            lock.withLock { draining = false }
            throw e
        }
    }

    private suspend fun drain() {
        while (true) {
            val item: OutboxRecord = try {
                store.nextPendingOutboxItem() ?: return
            } catch (_: Exception) {
                return // unreadable store: stop rather than spin
            }
            try {
                var mediaId = item.mediaId
                // Once the upload succeeded the media id is stored: a retry never uploads again...
                if (item.hasUpload && mediaId == null) {
                    mediaId = upload(item)
                    if (mediaId == null) {
                        store.failOutbox(item.clientId)
                        continue
                    }
                }
                val message = try {
                    api.sendMessage(item.conversationId, Requests.sendMessage(item.clientId, item.kind, item.body, mediaId, item.replyToId, locale()))
                } catch (e: ApiError) {
                    // ...unless the server purged it meanwhile (media attached to nothing, after 24 h): upload once more.
                    if (!(item.hasUpload && item.mediaId != null && isMediaGone(e))) throw e
                    mediaId = upload(item) ?: throw e
                    api.sendMessage(item.conversationId, Requests.sendMessage(item.clientId, item.kind, item.body, mediaId, item.replyToId, locale()))
                }
                store.completeOutbox(item.clientId, message)
                if (item.hasUpload) onProgress(item.clientId, null)
                onSent(item)
            } catch (e: ApiError) {
                if (item.hasUpload) onProgress(item.clientId, null)
                // Klipy down (503 gifs_unavailable) on a picker GIF: definitive for that item, so the queue moves on.
                val gifGone = item.gifId != null && e is ApiError.Http && e.status == 503 && e.code == "gifs_unavailable"
                if (!e.isDefinitive && !gifGone && !isTranslationRefused(item, e)) return
                // If the row cannot be marked failed it stays pending: stop, never resend in a loop.
                try {
                    store.failOutbox(item.clientId)
                } catch (_: Exception) {
                    return
                }
                onFailed(item, e)
            } catch (e: kotlinx.coroutines.CancellationException) {
                throw e
            } catch (_: Exception) {
                if (item.hasUpload) onProgress(item.clientId, null)
                return
            }
        }
    }

    /** Uploads the item's photo, voice message, file, video or picker GIF and stores the media id; null without bytes (or without the video's file). */
    private suspend fun upload(item: OutboxRecord): String? {
        val upload = if (item.gifId != null) {
            // A GIF of the picker (#13): the server fetches it from Klipy by id.
            api.uploadGif(item.gifId)
        } else if (item.kind == "video") {
            // A video (2026-11-12): streamed from its copy in the app's storage, with its poster (`imageData`).
            val file = item.videoPath?.let(::File)?.takeIf { it.isFile } ?: return null
            api.uploadVideo(file, item.imageData) { onProgress(item.clientId, it) }
        } else {
            val bytes = item.imageData ?: return null
            val purpose = when (item.kind) {
                "voice" -> MediaPurpose.VOICE
                "file" -> MediaPurpose.FILE
                else -> MediaPurpose.MESSAGE
            }
            api.uploadMedia(bytes, purpose, item.file) { onProgress(item.clientId, it) }
        }
        store.setOutboxMedia(item.clientId, upload.id)
        return upload.id
    }

    companion object {
        /**
         * `/traduire` or `/reecrire` and the AI could not translate (503 `ai_unavailable`, any 504): nothing
         * was stored, and the same text would fail the same way, so the message fails (« Réessayer ») instead of
         * blocking the queue.
         */
        fun isTranslationRefused(item: OutboxRecord, error: ApiError): Boolean =
            item.kind == "text" && SlashCommands.isAiFailure(error) && item.body?.let { SlashCommands.isTranslation(it) } == true

        /**
         * The send's media is not (or no longer) one of ours: 400 `bad_request` from `require_own_media`
         * (`server/src/authz.rs`), as when the server purged an upload attached to nothing (`media/retention.rs`).
         */
        fun isMediaGone(error: ApiError): Boolean =
            error is ApiError.Http && error.status == 400 && error.code == "bad_request" &&
                error.serverMessage == "media must be one you uploaded"
    }
}
