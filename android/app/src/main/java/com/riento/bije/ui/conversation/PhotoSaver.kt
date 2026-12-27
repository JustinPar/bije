package com.riento.bije.ui.conversation

import android.Manifest
import android.content.ContentValues
import android.content.Context
import android.content.pm.PackageManager
import android.media.MediaScannerConnection
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import com.riento.bije.BijeApplication
import com.riento.bije.kit.presentation.SavePhotos
import com.riento.bije.kit.presentation.SavedPhoto
import com.riento.bije.kit.presentation.SavedPhotoError
import com.riento.bije.kit.session.UserFacingError
import com.riento.bije.ui.components.LocalMediaBaseUrl
import java.io.File
import java.time.Instant
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * « Enregistrer la photo » (#93, iPhone `PhotoSaver`): the photo's bytes (`GET /media/{id}`, a JPEG as
 * sent) go to the gallery, in `Pictures/Bije`. Android 9 and older need the storage permission first.
 * Returns the action to call with the photo and its message's date (null: a profile photo, named
 * after the moment of saving); it reports the outcome in a toast. A saved photo is marked « déjà
 * enregistrée » on this device (menu, viewer, swipe; spec 2026-10-20-media-links-files-design.md).
 */
@Composable
fun rememberPhotoSaver(): (mediaId: String, date: Instant?, mime: String?) -> Unit {
    val context = LocalContext.current
    val baseUrl = LocalMediaBaseUrl.current
    val scope = rememberCoroutineScope()
    var waiting by remember { mutableStateOf<Triple<String, Instant?, String?>?>(null) }

    fun save(mediaId: String, date: Instant?, mime: String?) {
        val base = baseUrl ?: return
        scope.launch {
            val message = try {
                val services = (context.applicationContext as BijeApplication).services
                val store = services.liveFor(base)?.store ?: return@launch
                val generation = store.generation
                val bytes = services.mediaBytes(base, mediaId)
                withContext(Dispatchers.IO) {
                    PhotoSaver.insert(context, bytes, SavedPhoto.fileName(date ?: Instant.now(), mime = mime), mime ?: "image/jpeg")
                    // The account that asked may have signed out meanwhile: its marks are gone, the next one gets none.
                    runCatching { store.markSaved(mediaId, generation = generation) }
                }
                "Photo enregistrée"
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (e is SavedPhotoError) UserFacingError.message(e) else "Impossible d'enregistrer la photo."
            }
            Toast.makeText(context, message, Toast.LENGTH_SHORT).show()
        }
    }

    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        val photo = waiting
        waiting = null
        if (photo == null) return@rememberLauncherForActivityResult
        if (granted) {
            save(photo.first, photo.second, photo.third)
        } else {
            Toast.makeText(context, UserFacingError.message(SavedPhotoError.StorageDenied), Toast.LENGTH_LONG).show()
        }
    }

    return { mediaId, date, mime ->
        if (PhotoSaver.needsPermission(context)) {
            waiting = Triple(mediaId, date, mime)
            permission.launch(Manifest.permission.WRITE_EXTERNAL_STORAGE)
        } else {
            save(mediaId, date, mime)
        }
    }
}

/**
 * Switching « Enregistrer les photos reçues » on (the account's switch, or a conversation's choice that saves):
 * Android 9 and older ask for the storage permission now, since saving on arrival never asks. Refused, the
 * setting stays (it is the account's, another phone follows it) and a toast says where to allow it.
 */
@Composable
fun rememberAutoSavePermission(): () -> Unit {
    val context = LocalContext.current
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (!granted) Toast.makeText(context, SavePhotos.STORAGE_NEEDED, Toast.LENGTH_LONG).show()
    }
    return { if (PhotoSaver.needsPermission(context)) permission.launch(Manifest.permission.WRITE_EXTERNAL_STORAGE) }
}

/**
 * « Déjà enregistrée »: a small white download arrow on a dark translucent disc, at the top right of a saved
 * photo (bubble, « Médias » grid) or at the end of a saved file's row. Never on the viewer.
 */
@Composable
fun SavedBadge(modifier: Modifier = Modifier, label: String = SavePhotos.SAVED_LABEL) {
    Box(
        modifier.size(22.dp).background(Color.Black.copy(alpha = 0.55f), CircleShape)
            .semantics { contentDescription = label }.testTag("savedBadge"),
        contentAlignment = Alignment.Center,
    ) {
        Icon(MenuIcons.save, null, Modifier.size(14.dp), tint = Color.White)
    }
}

object PhotoSaver {
    /**
     * A received video saved on arrival (#358): copied from [file] into `Movies/Bije`, under [fileName]. Android 9 and
     * older need the storage permission (checked before: [needsPermission]).
     */
    fun insertVideo(context: Context, file: File, fileName: String, mime: String = "video/mp4") {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val resolver = context.contentResolver
            val values = ContentValues().apply {
                put(MediaStore.Video.Media.DISPLAY_NAME, fileName)
                put(MediaStore.Video.Media.MIME_TYPE, mime)
                put(MediaStore.Video.Media.RELATIVE_PATH, "${Environment.DIRECTORY_MOVIES}/Bije")
                put(MediaStore.Video.Media.IS_PENDING, 1)
            }
            val uri = resolver.insert(MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY), values)
                ?: error("MediaStore refused the video")
            try {
                resolver.openOutputStream(uri)?.use { out -> file.inputStream().use { it.copyTo(out) } } ?: error("no output stream")
                resolver.update(uri, ContentValues().apply { put(MediaStore.Video.Media.IS_PENDING, 0) }, null, null)
            } catch (e: Exception) {
                resolver.delete(uri, null, null)
                throw e
            }
        } else {
            @Suppress("DEPRECATION")
            val folder = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_MOVIES), "Bije")
            folder.mkdirs()
            var target = File(folder, fileName)
            var n = 2
            while (target.exists()) target = File(folder, "${fileName.substringBeforeLast('.')}-${n++}.${fileName.substringAfterLast('.')}")
            file.copyTo(target)
            MediaScannerConnection.scanFile(context, arrayOf(target.path), arrayOf(mime), null)
        }
    }

    /** Android 10 and later add to the gallery without any permission. */
    fun needsPermission(context: Context): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.Q &&
            ContextCompat.checkSelfPermission(context, Manifest.permission.WRITE_EXTERNAL_STORAGE) != PackageManager.PERMISSION_GRANTED

    fun insert(context: Context, jpeg: ByteArray, fileName: String, mime: String = "image/jpeg") {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val resolver = context.contentResolver
            val values = ContentValues().apply {
                put(MediaStore.Images.Media.DISPLAY_NAME, fileName)
                put(MediaStore.Images.Media.MIME_TYPE, mime)
                put(MediaStore.Images.Media.RELATIVE_PATH, "${Environment.DIRECTORY_PICTURES}/Bije")
                put(MediaStore.Images.Media.IS_PENDING, 1)
            }
            val uri = resolver.insert(MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY), values)
                ?: error("MediaStore refused the photo")
            try {
                resolver.openOutputStream(uri)?.use { it.write(jpeg) } ?: error("no output stream")
                resolver.update(uri, ContentValues().apply { put(MediaStore.Images.Media.IS_PENDING, 0) }, null, null)
            } catch (e: Exception) {
                resolver.delete(uri, null, null)
                throw e
            }
        } else {
            @Suppress("DEPRECATION")
            val folder = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES), "Bije")
            folder.mkdirs()
            // Two photos of the same second (a selection saved at once) keep both: `-2`, `-3`… as on the Mac.
            var file = File(folder, fileName)
            var n = 2
            while (file.exists()) file = File(folder, "${fileName.substringBeforeLast('.')}-${n++}.${fileName.substringAfterLast('.')}")
            file.writeBytes(jpeg)
            MediaScannerConnection.scanFile(context, arrayOf(file.path), arrayOf(mime), null)
        }
    }
}
