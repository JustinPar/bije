package com.riento.bije.kit.presentation

import com.riento.bije.kit.Make
import com.riento.bije.kit.model.GifItem
import com.riento.bije.kit.model.ImageDto
import com.riento.bije.kit.store.DeliveryStatus
import com.riento.bije.kit.store.MessageRecord
import com.riento.bije.kit.store.Queries
import com.riento.bije.kit.store.Store
import com.riento.bije.kit.store.all
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import java.time.ZoneId

/** GIF texts (#13): previews, the picker, the bubble; the image is stored. */
@RunWith(RobolectricTestRunner::class)
class GifTextTest {
    @Test
    fun previewsSayGifAndIgnoreTheCaption() {
        assertEquals("GIF", Queries.previewText("image", "Trop drôle", false, animated = true))
        assertEquals("📷 Photo", Queries.previewText("image", "", false))
        assertEquals("📷 La plage", Queries.previewText("image", "La plage", false))
        assertEquals("Message supprimé", Queries.previewText("image", "", true, animated = true))
        val label = MessageText.accessibilityLabel(
            "Tom", false, Make.t0, "image", "", false, DeliveryStatus.SENT, zone = ZoneId.of("Europe/Paris"), animated = true,
        )
        assertTrue(label, label.endsWith(" : GIF"))
    }

    @Test
    fun textsOfThePicker() {
        assertEquals("Rechercher sur KLIPY", GifText.SEARCH_PLACEHOLDER)
        assertEquals("Propulsé par KLIPY", GifText.ATTRIBUTION)
        assertEquals("Recherche de GIF indisponible pour le moment", GifText.UNAVAILABLE)
        assertEquals("Aucun GIF trouvé", GifText.NO_RESULTS)
        assertEquals("Ce GIF est trop lourd (15 Mo au plus)", GifText.TOO_LARGE)
        assertEquals("Ce GIF est trop grand (1\u202F024 px de côté au plus)", GifText.TOO_WIDE)
        assertEquals("GIF, toucher pour agrandir", GifText.BUBBLE_LABEL)
        assertEquals("GIF", GifText.cellLabel(GifItem("a", " ")))
        assertEquals("Bravo", GifText.cellLabel(GifItem("a", "Bravo")))
    }

    @Test
    fun theImageIsStored() {
        val store = Store.inMemory()
        val image = ImageDto("image/webp", 498, 280, animated = true)
        val gif = Make.message("m1", "g", seq = 1, body = "", kind = "image").copy(mediaId = "media1", image = image)
        store.applySnapshot(Make.snapshot(listOf(gif)), cursor = 1)
        val stored = store.db.read { it.all("SELECT * FROM messages WHERE id = 'm1'", map = MessageRecord::from) }.single()
        assertEquals(image, stored.image)
    }
}
