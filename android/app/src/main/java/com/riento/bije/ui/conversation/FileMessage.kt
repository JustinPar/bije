package com.riento.bije.ui.conversation

import android.content.ContentResolver
import android.net.Uri
import android.provider.OpenableColumns
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Description
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.saveable.Saver
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.riento.bije.kit.model.FileDto
import com.riento.bije.kit.presentation.FileAttachment
import com.riento.bije.ui.theme.Bije
import com.riento.bije.ui.theme.Radius
import com.riento.bije.ui.theme.Spacing
import java.io.ByteArrayOutputStream
import java.io.InputStream

/** A file chosen with « Choisir un fichier », waiting above the field until « Envoyer ». */
data class PendingFile(val uri: Uri, val name: String, val size: Long, val mime: String) {
    val details get() = FileAttachment.details(FileDto(name, size, mime))

    companion object {
        /** Kept across a rotation; the document stays readable for as long as the app runs. */
        val Saver = Saver<PendingFile?, List<Any>>(
            save = { it?.let { f -> listOf(f.uri, f.name, f.size, f.mime) } },
            restore = { PendingFile(it[0] as Uri, it[1] as String, it[2] as Long, it[3] as String) },
        )

        /**
         * The document's name, size and type as its provider gives them. A provider that does not know the size
         * gets it counted, up to just past the limit. Off the main thread.
         */
        fun of(resolver: ContentResolver, uri: Uri): PendingFile {
            var name: String? = null
            var size: Long? = null
            resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use { c ->
                if (c.moveToFirst()) {
                    if (!c.isNull(0)) name = c.getString(0)
                    if (!c.isNull(1)) size = c.getLong(1)
                }
            }
            val measured = size ?: (resolver.openInputStream(uri) ?: error("unreadable")).use { countAtMost(it, FileAttachment.MAX_FILE_BYTES) }
            val mime = resolver.getType(uri) ?: "application/octet-stream"
            return PendingFile(uri, name?.takeIf { it.isNotBlank() } ?: FileAttachment.DEFAULT_NAME, measured, mime)
        }

        /** The document's bytes, copied before it enters the outbox; null past [limit]. Off the main thread. */
        fun read(resolver: ContentResolver, file: PendingFile, limit: Long = FileAttachment.MAX_FILE_BYTES): ByteArray? {
            val input = resolver.openInputStream(file.uri) ?: error("unreadable")
            return input.use { readAtMost(it, limit, file.size) }
        }

        /** The stream's length, or a number past [limit] as soon as it goes beyond. */
        private fun countAtMost(input: InputStream, limit: Long): Long {
            val buffer = ByteArray(64 * 1024)
            var count = 0L
            while (count <= limit) {
                val read = input.read(buffer)
                if (read < 0) break
                count += read
            }
            return count
        }

        private fun readAtMost(input: InputStream, limit: Long, expected: Long = 0): ByteArray? {
            val out = ByteArrayOutputStream(expected.coerceIn(0, limit).toInt())
            val buffer = ByteArray(64 * 1024)
            while (true) {
                val read = input.read(buffer)
                if (read < 0) return out.toByteArray()
                if (out.size() + read > limit) return null
                out.write(buffer, 0, read)
            }
        }
    }
}

/** The file chosen but not sent yet, above the field: its icon, name, « PDF · 1,2 Mo » and a ✕ to drop it. */
@Composable
fun PendingFileBar(file: PendingFile, onRemove: () -> Unit) {
    val palette = Bije.palette
    Row(
        Modifier.fillMaxWidth().padding(start = Spacing.l, end = Spacing.xs, top = Spacing.s).testTag("composer.pendingFile"),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Spacing.m),
    ) {
        Box(Modifier.size(44.dp).background(palette.bubbleIncoming, RoundedCornerShape(Radius.thumbnail)), contentAlignment = Alignment.Center) {
            Icon(Icons.Filled.Description, null, tint = palette.accent)
        }
        Column(Modifier.weight(1f)) {
            Text(
                FileAttachment.shownName(file.name), style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold,
                maxLines = 1, overflow = TextOverflow.Ellipsis,
            )
            Text(file.details, style = MaterialTheme.typography.bodySmall, color = palette.secondaryText)
        }
        IconButton(onRemove, Modifier.testTag("composer.pendingFile.remove").semantics { contentDescription = "Retirer le fichier" }) {
            Icon(Icons.Filled.Close, null, tint = palette.secondaryText)
        }
    }
}

/**
 * A file inside its bubble: icon, name (two lines at most, cut in the middle), « PDF · 1,2 Mo ». A tap opens it
 * ([onOpen], null while it is not uploaded yet); a spinner stands in for the icon while it downloads. [tint] is
 * the bubble's text color; [surface], set by the bubble, is the card's background.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun FileCard(
    file: FileDto?, tint: Color, family: FontFamily?, isLoading: Boolean, onOpen: (() -> Unit)?, onLongPress: (() -> Unit)?,
    surface: Color = tint.copy(alpha = 0.1f),
) {
    val name = file?.name ?: FileAttachment.DEFAULT_NAME
    Row(
        Modifier.widthIn(min = 200.dp, max = maxCardWidth).clip(RoundedCornerShape(12.dp)).background(surface)
            .combinedClickable(
                enabled = onOpen != null && !isLoading, onClickLabel = "Ouvrir",
                onClick = { onOpen?.invoke() }, onLongClick = onLongPress,
            )
            .padding(10.dp)
            .testTag("bubble.file"),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Box(Modifier.size(36.dp), contentAlignment = Alignment.Center) {
            if (isLoading) {
                CircularProgressIndicator(Modifier.size(24.dp).testTag("bubble.file.loading"), color = tint, strokeWidth = 2.dp)
            } else {
                Icon(Icons.Filled.Description, null, Modifier.size(32.dp), tint = tint)
            }
        }
        Column(Modifier.weight(1f, fill = false), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(
                FileAttachment.shownName(name), Modifier.testTag("bubble.file.name"), style = MaterialTheme.typography.bodyMedium,
                fontWeight = FontWeight.SemiBold, color = tint, fontFamily = family, maxLines = 2, overflow = TextOverflow.Ellipsis,
            )
            file?.let {
                Text(
                    FileAttachment.details(it), Modifier.testTag("bubble.file.details"), style = MaterialTheme.typography.bodySmall,
                    color = tint.copy(alpha = 0.72f), fontFamily = family,
                )
            }
        }
    }
}
