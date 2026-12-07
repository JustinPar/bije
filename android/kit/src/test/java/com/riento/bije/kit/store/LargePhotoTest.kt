package com.riento.bije.kit.store

import com.riento.bije.kit.Make
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import kotlin.random.Random

/** A prepared JPEG can exceed Android's 2 MB cursor window: it must still be read back whole. */
@RunWith(RobolectricTestRunner::class)
class LargePhotoTest {
    private val store = Store.inMemory().also { it.applySnapshot(Make.snapshot(), cursor = 1) }
    private val jpeg = Random(7).nextBytes(3 * 1024 * 1024 + 123)

    @Test
    fun aThreeMegabytePhotoIsReadBackFromTheOutbox() {
        val clientId = store.enqueueImage("g", jpeg, "", null, Make.ME)
        val item = store.nextPendingOutboxItem()!!
        assertEquals(clientId, item.clientId)
        assertArrayEquals(jpeg, item.imageData)
        assertArrayEquals(jpeg, store.pendingImageData(clientId))
    }

    @Test
    fun theMessagePageCarriesThePendingPhoto() {
        store.enqueueImage("g", jpeg, "", null, Make.ME)
        val rows = store.db.read { Queries.messagePage(it, "g", Make.ME, 50) }
        assertArrayEquals(jpeg, rows.first().pendingImage)
    }
}
