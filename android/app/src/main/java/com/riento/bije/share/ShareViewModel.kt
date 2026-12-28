package com.riento.bije.share

import android.app.Application
import android.content.Intent
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.pm.ShortcutManagerCompat
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import com.riento.bije.kit.presentation.FileAttachment
import com.riento.bije.kit.presentation.ShareKind
import com.riento.bije.kit.presentation.SharePlan
import com.riento.bije.kit.presentation.ShareSuggestions
import com.riento.bije.kit.presentation.ShareText
import com.riento.bije.kit.session.LiveSession
import com.riento.bije.kit.session.ShareRefusal
import com.riento.bije.kit.session.SharedMessage
import com.riento.bije.kit.session.UserFacingError
import com.riento.bije.kit.store.ConversationListItem
import com.riento.bije.kit.presentation.VideoRules
import com.riento.bije.ui.conversation.PendingFile
import com.riento.bije.ui.conversation.PendingVideo
import com.riento.bije.ui.conversation.VideoPreparer
import java.util.UUID
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * The sheet « Envoyer à… » (spec `2026-10-16-share-to-bije-design.md`). Kept across a rotation, with the send under
 * way: the shared `Uri`s stay readable while the activity lives.
 */
class ShareViewModel(application: Application) : AndroidViewModel(application) {
    /** Null while the share is read. */
    var content by mutableStateOf<SharedContent?>(null)
        private set
    var text by mutableStateOf("")
    var query by mutableStateOf("")
    var selected by mutableStateOf<String?>(null)
    /** The conversation tapped in the system's share sheet; null when Bije itself was. */
    var suggested by mutableStateOf<String?>(null)
        private set
    var sending by mutableStateOf(false)
        private set
    /** A shared video is being compressed (#356): « Préparation… » under the preview. */
    var preparing by mutableStateOf(false)
        private set
    /** Why the last send stopped; cleared by the next one. */
    var error by mutableStateOf<String?>(null)
        private set
    /** Set once everything is queued: the activity says so and closes. */
    var sentTo by mutableStateOf<String?>(null)
        private set
    /**
     * The messages of the plan already queued, for that conversation and that text: a send that stopped resumes
     * after them. Another conversation or another text starts the plan over.
     */
    private data class Progress(val conversationId: String, val text: String, val queued: Int)
    private var progress: Progress? = null
    private var loaded = false
    private var opened = false

    fun load(intent: Intent) {
        if (loaded) return
        loaded = true
        suggested = intent.getStringExtra(ShortcutManagerCompat.EXTRA_SHORTCUT_ID)
        viewModelScope.launch {
            val read = withContext(Dispatchers.IO) { ShareIntake.read(getApplication(), intent) }
            // Links arrive as text on Android (Chrome puts the page's address in EXTRA_TEXT).
            text = ShareText.initial(read.texts, emptyList())
            content = read
        }
    }

    /** The conversations are known: the one tapped in the system's share sheet is chosen, once. */
    fun open(conversations: List<ConversationListItem>) {
        if (opened) return
        opened = true
        selected = ShareSuggestions.opening(conversations, suggested).selected
    }

    /** The first rule the share breaks, or null (`SharePlan.refusal`). */
    val refusal: String? get() = content?.let { SharePlan.refusal(text, it.items.map(SharedItem::attachment)) }

    val hasSomethingToSend: Boolean get() = content?.let { SharePlan.messages(text, it.items.size).isNotEmpty() } == true

    fun canSend(signedIn: Boolean) = signedIn && !sending && selected != null && refusal == null && hasSomethingToSend

    fun toggle(conversationId: String) {
        selected = if (selected == conversationId) null else conversationId
    }

    /**
     * Reads, prepares and queues each message in order (one item in memory at a time), then sends the queue. What
     * was queued before a failure stays queued and leaves; « Envoyer » then resumes after it.
     */
    fun send(live: LiveSession, title: String) {
        val conversationId = selected ?: return
        if (content == null || sending) return
        sending = true
        viewModelScope.launch {
            var queuedAny = false
            try {
                val done = queueAll(conversationId) {
                    live.queueShared(it, conversationId)
                    queuedAny = true
                }
                if (done) sentTo = title
            } finally {
                if (queuedAny) live.sendQueued()
                sending = false
            }
        }
    }

    /**
     * Queues, through [enqueue], the plan's messages not queued yet for [conversationId] and the current text. True
     * once all are; on a failure, false with the reason in [error].
     */
    internal suspend fun queueAll(conversationId: String, enqueue: suspend (SharedMessage) -> Unit): Boolean {
        val shared = content ?: return false
        val body = text
        error = null
        val plan = SharePlan.messages(body, shared.items.size)
        var queued = progress?.takeIf { it.conversationId == conversationId && it.text == body }?.queued ?: 0
        return try {
            for (message in plan.drop(queued)) {
                val outgoing = outgoing(message, shared)
                enqueue(outgoing)
                queued += 1
                progress = Progress(conversationId, body, queued)
            }
            true
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            error = UserFacingError.message(e)
            false
        }
    }

    private suspend fun outgoing(message: SharePlan.Message, shared: SharedContent): SharedMessage = when (message) {
        is SharePlan.Message.Text -> SharedMessage.Text(message.body)
        is SharePlan.Message.Attachment -> {
            val item = shared.items[message.index]
            if (item.kind == ShareKind.VIDEO) {
                prepareVideo(item, message.caption)
            } else {
                withContext(Dispatchers.IO) { read(item, message.caption) }
            }
        }
    }

    /**
     * An MP4, MOV or M4V, prepared as in the composer (#356): read (5 minutes at most), its poster, compressed
     * (100 Mo at most), then moved into the app's storage for the outbox. A refusal names the video.
     */
    private suspend fun prepareVideo(item: SharedItem, caption: String): SharedMessage.Video {
        val context = getApplication<Application>()
        fun refusal(problem: SharePlan.VideoProblem) = ShareRefusal(SharePlan.videoRefusal(problem, item.name))
        preparing = true
        try {
            val probe = try {
                withContext(Dispatchers.IO) { VideoPreparer.probe(context, item.uri) }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                throw refusal(SharePlan.VideoProblem.FAILED)
            }
            if (VideoRules.durationRefusal(probe.durationMs) != null) throw refusal(SharePlan.VideoProblem.TOO_LONG)
            val poster = withContext(Dispatchers.IO) { runCatching { VideoPreparer.poster(context, item.uri, probe) }.getOrNull() }
            val output = withContext(Dispatchers.IO) {
                VideoPreparer.sharePreparationDir(context).apply { mkdirs() }.resolve("${UUID.randomUUID()}.mp4")
            }
            try {
                // Transformer runs on the thread that built it, a looper's: the main one.
                withContext(Dispatchers.Main) { VideoPreparer.compress(context, item.uri, probe, output) }
                if (VideoRules.sizeRefusal(output.length()) != null) throw refusal(SharePlan.VideoProblem.TOO_HEAVY)
                val kept = withContext(Dispatchers.IO) { VideoPreparer.keepForOutbox(context, output) }
                return SharedMessage.Video(kept.absolutePath, poster, PendingVideo(item.uri, probe, poster, kept).dto(kept), caption)
            } catch (e: CancellationException) {
                throw e
            } catch (e: ShareRefusal) {
                throw e
            } catch (e: Exception) {
                throw refusal(SharePlan.VideoProblem.FAILED)
            } finally {
                withContext(NonCancellable + Dispatchers.IO) { output.delete() }
            }
        } finally {
            preparing = false
        }
    }

    /** A photo or a file (another type of video included), read whole: off the main thread. */
    private fun read(item: SharedItem, caption: String): SharedMessage {
        val resolver = getApplication<Application>().contentResolver
        val file = PendingFile(item.uri, item.name, item.size, item.mime)
        // A photo is converted whatever its size, but it is read whole first: a bound keeps a huge one from
        // exhausting the memory. A file is read up to just past the limit.
        val photo = item.kind == ShareKind.PHOTO
        val limit = if (photo) MAX_PHOTO_BYTES else FileAttachment.MAX_FILE_BYTES
        val bytes = try {
            PendingFile.read(resolver, file, limit)
        } catch (e: Exception) {
            throw ShareRefusal("Impossible de lire « ${item.name} ».")
        } ?: throw ShareRefusal(if (photo) photoTooLarge(item.name) else SharePlan.tooLarge(item.name))
        return SharedMessage.attachment(bytes, item.name, item.mime, caption)
    }

    companion object {
        /**
         * The largest shared photo read before its conversion (a 50 MP camera JPEG or HEIC is well under it). The
         * server's limit (20 Mio, `MAX_UPLOAD_BYTES`) is on the prepared JPEG, not on the original.
         */
        const val MAX_PHOTO_BYTES = 50_000_000L

        fun photoTooLarge(name: String) = "« $name » est trop gros : 50 Mo au plus."
    }
}
