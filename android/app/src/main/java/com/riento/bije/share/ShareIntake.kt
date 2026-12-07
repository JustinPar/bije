package com.riento.bije.share

import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.core.content.IntentCompat
import com.riento.bije.kit.presentation.ShareAttachment
import com.riento.bije.kit.presentation.ShareKind
import com.riento.bije.ui.conversation.PendingFile

/** A photo, video or file shared to Bije: where to read it, and its name, size and type as the sheet shows them. */
data class SharedItem(val uri: Uri, val name: String, val size: Long, val mime: String) {
    val kind: ShareKind get() = ShareKind.of(mime)
    val attachment: ShareAttachment get() = ShareAttachment(name, size, kind)
}

/**
 * What another app shared (spec `2026-10-16-share-to-bije-design.md`): the texts and the readable items; [skipped]
 * items could not be read (refused `Uri`, provider error) and do not leave.
 */
data class SharedContent(val texts: List<String>, val items: List<SharedItem>, val skipped: Int = 0)

/**
 * Reads `ACTION_SEND` and `ACTION_SEND_MULTIPLE`. Only another app's `content://` items are read: a `file://` item,
 * or one served by a provider of Bije itself, could otherwise make Bije send its own private files.
 */
object ShareIntake {
    fun isShare(intent: Intent?) = intent?.action == Intent.ACTION_SEND || intent?.action == Intent.ACTION_SEND_MULTIPLE

    /** `EXTRA_TEXT`, a single text or (from some apps, with `ACTION_SEND_MULTIPLE`) a list. The subject is ignored. */
    fun texts(intent: Intent): List<String> {
        intent.getCharSequenceArrayListExtra(Intent.EXTRA_TEXT)?.let { list -> return list.mapNotNull { it?.toString() } }
        return listOfNotNull(intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString())
    }

    /** `EXTRA_STREAM` (one `Uri`, or a list), else the clip's `Uri`s; repeats dropped, order kept. */
    fun uris(intent: Intent): List<Uri> {
        val streams = if (intent.action == Intent.ACTION_SEND_MULTIPLE) {
            IntentCompat.getParcelableArrayListExtra(intent, Intent.EXTRA_STREAM, Uri::class.java).orEmpty()
        } else {
            listOfNotNull(IntentCompat.getParcelableExtra(intent, Intent.EXTRA_STREAM, Uri::class.java))
        }
        val found = streams.ifEmpty {
            val clip = intent.clipData ?: return@ifEmpty emptyList()
            (0 until clip.itemCount).mapNotNull { clip.getItemAt(it).uri }
        }
        return found.distinct()
    }

    /**
     * Another app's content: never `file://`, never a provider of this app. An authority with a user
     * (`content://0@com.riento.bije.files/…`) is refused: `resolveContentProvider` does not know it, but the
     * resolver drops the `0@` and would open this app's own provider.
     */
    fun isForeign(context: Context, uri: Uri): Boolean {
        if (uri.scheme != ContentResolver.SCHEME_CONTENT) return false
        val authority = uri.authority?.takeIf { it.isNotEmpty() } ?: return false
        if ('@' in authority) return false
        val owner = context.packageManager.resolveContentProvider(authority, 0)?.packageName
        return owner != context.packageName
    }

    /** The whole share, items described by their provider (sizes counted when it has none). Off the main thread. */
    fun read(context: Context, intent: Intent): SharedContent {
        val fallbackType = intent.type?.takeIf { '*' !in it }
        val uris = uris(intent)
        val items = uris.filter { isForeign(context, it) }.mapNotNull { uri ->
            runCatching { PendingFile.of(context.contentResolver, uri) }.getOrNull()?.let { file ->
                val mime = if (file.mime == DEFAULT_MIME && fallbackType != null) fallbackType else file.mime
                SharedItem(uri, file.name, file.size, mime)
            }
        }
        return SharedContent(texts(intent), items, skipped = uris.size - items.size)
    }

    /** Under the preview when some items could not be read. */
    fun skippedNote(count: Int): String? = when {
        count <= 0 -> null
        count == 1 -> "Un élément n'a pas pu être lu : il ne part pas."
        else -> "$count éléments n'ont pas pu être lus : ils ne partent pas."
    }

    private const val DEFAULT_MIME = "application/octet-stream"
}
