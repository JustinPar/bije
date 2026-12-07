package com.riento.bije.kit.store

import com.riento.bije.kit.Make
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/** « Déjà enregistrée »: this device's marks, for this account (spec 2026-10-20-media-links-files-design.md). */
@RunWith(RobolectricTestRunner::class)
class SavedMediaTest {
    private val store = Store.inMemory().also { it.applySnapshot(Make.snapshot(), cursor = 5) }

    @Test
    fun aSavedMediaIsMarkedOnceAndObserved() = runBlocking {
        assertFalse(store.isSaved("media1"))
        assertEquals(emptySet<String>(), store.observeSavedMedia().first())
        store.markSaved("media1")
        store.markSaved("media1")
        store.markSaved("media2")
        assertTrue(store.isSaved("media1"))
        assertEquals(setOf("media1", "media2"), store.observeSavedMedia().first())
    }

    @Test
    fun aResyncKeepsTheMarksAndALogoutForgetsThem() {
        store.markSaved("media1")
        store.purgeMirror()
        assertTrue("sync_reset: the photo is still in the gallery", store.isSaved("media1"))
        store.wipeAll()
        assertFalse("the next account starts without marks", store.isSaved("media1"))
    }

    @Test
    fun aSaveFinishingAfterTheLogoutMarksNothing() {
        val generation = store.generation
        store.wipeAll()
        try {
            store.markSaved("media1", generation = generation)
            fail("expected StoreWipedException")
        } catch (_: StoreWipedException) {
        }
        assertFalse(store.isSaved("media1"))
    }
}
