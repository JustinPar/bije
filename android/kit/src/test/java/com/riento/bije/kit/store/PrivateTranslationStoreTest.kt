package com.riento.bije.kit.store

import com.riento.bije.kit.Make
import com.riento.bije.kit.model.EventPayload
import com.riento.bije.kit.model.PrivateTranslationDto
import com.riento.bije.kit.model.VoiceDto
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/** « Traduire » (2026-11-07): my translations, kept on this device by message id, forgotten when the message changes. */
@RunWith(RobolectricTestRunner::class)
class PrivateTranslationStoreTest {
    private val store = Store.inMemory().also {
        it.applySnapshot(Make.snapshot(listOf(Make.message("m1", "g", 1, body = "See you Saturday?"), Make.message("m2", "g", 2))), cursor = 5)
    }
    private val translation = PrivateTranslationDto("m1", "fr", "en", "🌐 Traduit de l'anglais", "On se voit samedi ?")

    private fun madeFrom() = store.message("m1")!!
    private fun event(id: Long, payload: EventPayload) = store.applyEvents(listOf(Make.event(id, payload, "g")), cursor = id, me = Make.ME)

    @Test
    fun aTranslationIsKeptAndShownOnItsMessageOnly() = runBlocking {
        assertTrue(store.savePrivateTranslation(translation, madeFrom()))
        assertEquals(translation, store.privateTranslation("m1"))
        val rows = store.observeMessagePage("g", Make.ME, 50).first()
        assertEquals(translation, rows.single { it.message.id == "m1" }.privateTranslation)
        assertNull(rows.single { it.message.id == "m2" }.privateTranslation)
    }

    @Test
    fun hidingItForgetsIt() {
        store.savePrivateTranslation(translation, madeFrom())
        store.deletePrivateTranslation("m1")
        assertNull(store.privateTranslation("m1"))
    }

    @Test
    fun anUpdateThatChangesNothingKeepsIt() {
        store.savePrivateTranslation(translation, madeFrom())
        // A reaction count, a link card: the text is the same.
        event(6, EventPayload.MessageUpdated(Make.message("m1", "g", 1, body = "See you Saturday?")))
        assertEquals(translation, store.privateTranslation("m1"))
    }

    @Test
    fun anEditOrADeletionForgetsIt() {
        store.savePrivateTranslation(translation, madeFrom())
        val edited = Make.message("m1", "g", 1, body = "See you Sunday?").copy(editedAt = Make.t0.plusSeconds(600))
        event(6, EventPayload.MessageUpdated(edited))
        assertNull("edited", store.privateTranslation("m1"))

        store.savePrivateTranslation(translation, madeFrom())
        assertEquals(translation, store.privateTranslation("m1"))
        event(7, EventPayload.MessageUpdated(edited.copy(body = "", deletedAt = Make.t0.plusSeconds(700))))
        assertNull("deleted", store.privateTranslation("m1"))
    }

    @Test
    fun anEditWithTheSameTextForgetsItToo() {
        store.savePrivateTranslation(translation, madeFrom())
        event(6, EventPayload.MessageUpdated(Make.message("m1", "g", 1, body = "See you Saturday?").copy(editedAt = Make.t0.plusSeconds(600))))
        assertNull(store.privateTranslation("m1"))
    }

    @Test
    fun aTranslationOfATextEditedMeanwhileIsDropped() {
        val before = madeFrom()
        store.saveMessage(Make.message("m1", "g", 1, body = "See you Sunday?").copy(editedAt = Make.t0.plusSeconds(600)))
        assertFalse(store.savePrivateTranslation(translation, before))
        assertNull(store.privateTranslation("m1"))
    }

    @Test
    fun aVoiceTranscriptCanBeTranslated() {
        store.applyEvents(
            listOf(Make.event(6, EventPayload.MessageNew(Make.message("v1", "g", 3, kind = "voice", body = "").copy(voice = VoiceDto(2_000, "done", "Hello"))), "g")),
            cursor = 6, me = Make.ME,
        )
        val voice = translation.copy(messageId = "v1", text = "Bonjour")
        assertTrue(store.savePrivateTranslation(voice, store.message("v1")!!))
        assertEquals(voice, store.privateTranslation("v1"))
    }

    @Test
    fun aResyncKeepsItAndALogoutForgetsIt() {
        store.savePrivateTranslation(translation, madeFrom())
        store.purgeMirror()
        store.applySnapshot(Make.snapshot(listOf(Make.message("m1", "g", 1, body = "See you Saturday?"))), cursor = 9)
        assertEquals("sync_reset: the same message comes back", translation, store.privateTranslation("m1"))
        store.wipeAll()
        assertNull("the next account starts without them", store.privateTranslation("m1"))
    }

    @Test
    fun aResyncWithTheMessageEditedForgetsIt() {
        store.savePrivateTranslation(translation, madeFrom())
        store.purgeMirror()
        store.applySnapshot(
            Make.snapshot(listOf(Make.message("m1", "g", 1, body = "See you Sunday?").copy(editedAt = Make.t0.plusSeconds(600)))), cursor = 9,
        )
        assertNull(store.privateTranslation("m1"))
    }

    @Test
    fun leavingTheConversationForgetsIt() {
        store.savePrivateTranslation(translation, madeFrom())
        store.applySnapshot(Make.snapshot().copy(conversations = emptyList(), members = emptyList()), cursor = 9)
        assertNull(store.privateTranslation("m1"))
    }

    @Test
    fun aTranslationFinishingAfterTheLogoutKeepsNothing() {
        val before = madeFrom()
        val generation = store.generation
        store.wipeAll()
        try {
            store.savePrivateTranslation(translation, before, generation)
            fail("expected StoreWipedException")
        } catch (_: StoreWipedException) {
        }
        assertNull(store.privateTranslation("m1"))
    }
}
