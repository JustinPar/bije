package com.riento.bije.ui.conversation

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.media.MediaScannerConnection
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.webkit.MimeTypeMap
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.Composable
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.core.content.FileProvider
import com.riento.bije.BijeApplication
import com.riento.bije.kit.model.FileDto
import com.riento.bije.kit.presentation.FileAttachment
import com.riento.bije.ui.components.LocalMediaBaseUrl
import java.io.File
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** The files being downloaded to be opened, by media id: their bubbles show a spinner. */
val LocalOpeningFiles = compositionLocalOf { emptySet<String>() }

/** What [rememberFileOpener] gives the screen: the downloads under way and the action to open a file. */
class FileOpening(val loading: Set<String>, val open: (mediaId: String, file: FileDto?) -> Unit)

private const val OPEN_FAILED = "Impossible d'ouvrir le fichier."

/**
 * A tap on a file card: `GET /media/{id}` downloaded once into the cache (`files/<mediaId>/<name>`), then
 * handed to an app that can read it (the system's choice). With none, the file is saved in « Téléchargements »;
 * Android 9 and older need the storage permission for it.
 */
@Composable
fun rememberFileOpener(): FileOpening {
    val context = LocalContext.current
    val baseUrl = LocalMediaBaseUrl.current
    val scope = rememberCoroutineScope()
    var loading by remember { mutableStateOf(emptySet<String>()) }
    var waiting by remember { mutableStateOf<Pair<File, String>?>(null) }

    fun saveToDownloads(local: File, mime: String) {
        scope.launch {
            val message = try {
                withContext(Dispatchers.IO) { FileOpener.saveToDownloads(context, local, mime) }
                "Enregistré dans Téléchargements"
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                OPEN_FAILED
            }
            Toast.makeText(context, message, Toast.LENGTH_SHORT).show()
        }
    }

    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        val file = waiting
        waiting = null
        if (file == null) return@rememberLauncherForActivityResult
        if (granted) saveToDownloads(file.first, file.second) else Toast.makeText(context, OPEN_FAILED, Toast.LENGTH_LONG).show()
    }

    val open: (String, FileDto?) -> Unit = open@{ mediaId, file ->
        val base = baseUrl ?: return@open
        if (mediaId in loading) return@open
        loading = loading + mediaId
        scope.launch {
            try {
                val local = FileOpener.cachedFile(context, mediaId, file?.name)
                if (!local.exists() || (file != null && local.length() != file.size)) {
                    (context.applicationContext as BijeApplication).services.downloadMedia(base, mediaId, local)
                }
                val mime = FileOpener.viewType(file?.mime, local.name)
                if (!FileOpener.view(context, local, mime)) {
                    if (PhotoSaver.needsPermission(context)) {
                        waiting = local to mime
                        permission.launch(Manifest.permission.WRITE_EXTERNAL_STORAGE)
                    } else {
                        saveToDownloads(local, mime)
                    }
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                Toast.makeText(context, OPEN_FAILED, Toast.LENGTH_LONG).show()
            } finally {
                loading = loading - mediaId
            }
        }
    }
    return FileOpening(loading, open)
}

object FileOpener {
    /** The cached copy, under the FileProvider's `files/` cache path. */
    fun cachedFile(context: Context, mediaId: String, name: String?): File {
        val folder = mediaId.filter { it.isLetterOrDigit() || it == '-' }.ifEmpty { "media" }
        return File(cacheRoot(context), "$folder/${FileAttachment.localName(name ?: FileAttachment.DEFAULT_NAME)}")
    }

    /** The files opened by the signed-out account leave the phone with it (#147), as on the iPhone. */
    fun clearCache(context: Context) {
        cacheRoot(context).deleteRecursively()
    }

    private fun cacheRoot(context: Context) = File(context.cacheDir, "files")

    /** The type apps are offered: the sender's, or one guessed from the name when the sender's says nothing. */
    fun viewType(mime: String?, name: String): String {
        if (mime != null && mime != "application/octet-stream") return mime
        val extension = name.substringAfterLast('.', "").lowercase()
        return MimeTypeMap.getSingleton().getMimeTypeFromExtension(extension) ?: "application/octet-stream"
    }

    /** false when no app can open it. */
    fun view(context: Context, file: File, mime: String): Boolean {
        val uri = FileProvider.getUriForFile(context, "${context.packageName}.files", file)
        val intent = Intent(Intent.ACTION_VIEW).setDataAndType(uri, mime).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        return try {
            context.startActivity(intent)
            true
        } catch (_: ActivityNotFoundException) {
            false
        }
    }

    /** A copy in the shared « Download » folder, under its own name (the system adds « (1) » when it is taken). */
    fun saveToDownloads(context: Context, file: File, mime: String) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val resolver = context.contentResolver
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, file.name)
                put(MediaStore.Downloads.MIME_TYPE, mime)
                put(MediaStore.Downloads.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS)
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
            val uri = resolver.insert(MediaStore.Downloads.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY), values)
                ?: error("MediaStore refused the file")
            try {
                resolver.openOutputStream(uri)?.use { out -> file.inputStream().use { it.copyTo(out) } } ?: error("no output stream")
                resolver.update(uri, ContentValues().apply { put(MediaStore.Downloads.IS_PENDING, 0) }, null, null)
            } catch (e: Exception) {
                resolver.delete(uri, null, null)
                throw e
            }
        } else {
            @Suppress("DEPRECATION")
            val folder = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
            folder.mkdirs()
            val base = file.nameWithoutExtension
            val extension = file.extension.let { if (it.isEmpty()) "" else ".$it" }
            var target = File(folder, file.name)
            var n = 1
            while (target.exists()) target = File(folder, "$base (${n++})$extension")
            file.copyTo(target)
            MediaScannerConnection.scanFile(context, arrayOf(target.path), arrayOf(mime), null)
        }
    }
}
