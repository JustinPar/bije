package com.riento.bije.kit.presentation

import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter

/**
 * « Enregistrer la photo » (#93, BijeKit `SavedPhoto`): the name of the saved file (which messages offer it:
 * [SavePhotos]). The bytes are those of `GET /media/{id}`, as stored.
 */
object SavedPhoto {
    private val format = DateTimeFormatter.ofPattern("yyyy-MM-dd-HHmmss")

    /** `Bije-2026-10-12-163005.jpg` (`.gif`, `.webp` for an animated image, #13; `.mp4` for a video, #358): the message's date in local time
     * (the moment of saving for a profile photo); the file is saved as served. */
    fun fileName(at: Instant, zone: ZoneId = ZoneId.systemDefault(), mime: String? = null): String {
        val ext = when (mime) {
            "image/gif" -> "gif"
            "image/webp" -> "webp"
            "video/mp4" -> "mp4"
            else -> "jpg"
        }
        return "Bije-${format.format(at.atZone(zone))}.$ext"
    }
}

/** Why a photo could not be saved (BijeKit `SavedPhotoError`). */
sealed class SavedPhotoError : Exception() {
    /** `GET /media/{id}` failed (no network, photo gone). */
    data object Download : SavedPhotoError()
    /** Android 9 and older: the storage permission was refused. */
    data object StorageDenied : SavedPhotoError()
}
