package com.riento.bije.kit.presentation

import com.riento.bije.kit.session.UserFacingError
import java.time.Instant
import java.time.ZoneId
import org.junit.Assert.assertEquals
import org.junit.Test

class SavedPhotoTest {
    private val paris = ZoneId.of("Europe/Paris")

    @Test fun namesTheFileAfterTheLocalDate() {
        assertEquals("Bije-2026-10-12-163005.jpg", SavedPhoto.fileName(Instant.parse("2026-10-12T14:30:05Z"), paris))
    }

    @Test fun padsMonthDayAndTime() {
        assertEquals("Bije-2026-01-02-030304.jpg", SavedPhoto.fileName(Instant.parse("2026-01-02T02:03:04Z"), paris))
    }

    @Test fun failuresSpeakFrench() {
        assertEquals("Impossible de récupérer la photo. Vérifie ta connexion.", UserFacingError.message(SavedPhotoError.Download))
        assertEquals("Autorise Bije à enregistrer des photos dans les réglages, puis réessaie.", UserFacingError.message(SavedPhotoError.StorageDenied))
    }

    @Test
    fun aGifKeepsItsExtension() {
        val at = Instant.parse("2026-10-12T14:30:05Z")
        val paris = ZoneId.of("Europe/Paris")
        assertEquals("Bije-2026-10-12-163005.gif", SavedPhoto.fileName(at, paris, "image/gif"))
        assertEquals("Bije-2026-10-12-163005.webp", SavedPhoto.fileName(at, paris, "image/webp"))
        assertEquals("a received video (#358)", "Bije-2026-10-12-163005.mp4", SavedPhoto.fileName(at, paris, "video/mp4"))
        assertEquals("Bije-2026-10-12-163005.jpg", SavedPhoto.fileName(at, paris, null))
    }
}
