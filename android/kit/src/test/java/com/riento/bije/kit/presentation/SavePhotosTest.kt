package com.riento.bije.kit.presentation

import com.riento.bije.kit.Make
import com.riento.bije.kit.model.AutoSaveOverride
import com.riento.bije.kit.model.ImageDto
import com.riento.bije.kit.model.SettingsDto
import com.riento.bije.kit.store.MessageRecord
import java.io.File
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** Saving photos: the shared cases (`contract/cases/save_photos.json`), then what the session offers to save. */
class SavePhotosTest {
    private val cases: JsonObject by lazy {
        val fixtures = File(System.getProperty("bije.contractFixtures") ?: error("bije.contractFixtures not set"))
        Json.parseToJsonElement(fixtures.parentFile.resolve("cases/save_photos.json").readText()).jsonObject
    }

    private fun facts(o: JsonObject) = SavePhotos.Facts(
        kind = o.getValue("kind").jsonPrimitive.content,
        fromMe = o.getValue("from_me").jsonPrimitive.boolean,
        deleted = o.getValue("deleted").jsonPrimitive.boolean,
        hasMedia = o.getValue("media").jsonPrimitive.boolean,
        animated = o.getValue("animated").jsonPrimitive.boolean,
    )

    @Test
    fun autoSaveMatchesTheSharedCases() {
        val list = cases.getValue("auto_save").jsonArray
        assertTrue(list.isNotEmpty())
        for (case in list.map { it.jsonObject }) {
            val name = case.getValue("name").jsonPrimitive.content
            val got = SavePhotos.autoSave(
                account = case.getValue("account").jsonPrimitive.boolean,
                conversation = case.getValue("conversation").jsonPrimitive.booleanOrNull,
                message = facts(case.getValue("message").jsonObject),
                saved = case.getValue("saved").jsonPrimitive.boolean,
            )
            assertEquals(name, case.getValue("expect").jsonPrimitive.boolean, got)
        }
    }

    @Test
    fun saveOfferMatchesTheSharedCases() {
        val list = cases.getValue("save_offer").jsonArray
        assertTrue(list.isNotEmpty())
        for (case in list.map { it.jsonObject }) {
            val name = case.getValue("name").jsonPrimitive.content
            val message = facts(case.getValue("message").jsonObject)
            val saved = case.getValue("saved").jsonPrimitive.boolean
            val expect = case.getValue("expect").jsonObject
            assertEquals(name, expect.getValue("menu").jsonPrimitive.boolean, SavePhotos.offersSave(message, saved))
            val swipe = when (SavePhotos.swipeLeft(message, saved)) {
                SavePhotos.SwipeLeft.SAVE -> "save"
                SavePhotos.SwipeLeft.READERS -> "readers"
            }
            assertEquals(name, expect.getValue("swipe_left").jsonPrimitive.content, swipe)
        }
    }

    // Facts of the app's messages

    private fun photo(id: String, author: String = "tom", conversation: String = "g", animated: Boolean? = null) =
        Make.message(id, conversation, 1, author = author, body = "", kind = "image").copy(
            mediaId = "media-$id", image = animated?.let { ImageDto(if (it) "image/gif" else "image/jpeg", 10, 10, it) },
        )

    @Test
    fun factsReadAMessageOrAStoredRow() {
        assertEquals(SavePhotos.Facts("image", fromMe = false, deleted = false, hasMedia = true, animated = false), SavePhotos.Facts.of(photo("p1"), Make.ME))
        assertEquals(SavePhotos.Facts("image", fromMe = true, deleted = false, hasMedia = true, animated = true), SavePhotos.Facts.of(photo("p1", Make.ME, animated = true), Make.ME))
        val deleted = MessageRecord.of(photo("p1")).copy(deletedAt = Make.t0, mediaId = null)
        assertEquals(SavePhotos.Facts("image", fromMe = false, deleted = true, hasMedia = false, animated = false), SavePhotos.Facts.of(deleted, Make.ME))
    }

    // What a sync offers

    @Test
    fun anIncomingPhotoIsOfferedWhenTheAccountSaysYes() {
        val on = SettingsDto(autoSavePhotos = true)
        val got = SavePhotos.candidates(listOf(photo("p1")), Make.ME, on) { false }
        assertEquals(listOf(AutoSavePhoto("media-p1", "g", photo("p1").createdAt, "image/jpeg")), got)
        assertEquals("off by default", emptyList<AutoSavePhoto>(), SavePhotos.candidates(listOf(photo("p1")), Make.ME, SettingsDto()) { false })
    }

    @Test
    fun neitherMineNorAGifNorASavedOneNorATextIsOffered() {
        val on = SettingsDto(autoSavePhotos = true)
        val text = Make.message("t1", "g", 2)
        val incoming = listOf(photo("mine", Make.ME), photo("gif", animated = true), photo("saved"), text, photo("still", animated = false))
        assertEquals(listOf("media-still"), SavePhotos.candidates(incoming, Make.ME, on) { it == "media-saved" }.map { it.mediaId })
    }

    /** #3: nothing of a person I blocked goes to the gallery, whatever the choices. */
    @Test
    fun aBlockedPersonsMediaAreNeverSaved() {
        val on = SettingsDto(autoSavePhotos = true, autoSavePhotosOverrides = listOf(AutoSaveOverride("g", true)), blockedUserIds = listOf("tom"))
        val incoming = listOf(photo("a", author = "tom"), photo("b", author = "lea"))
        assertEquals(listOf("media-b"), SavePhotos.candidates(incoming, Make.ME, on) { false }.map { it.mediaId })
    }

    @Test
    fun theConversationsChoiceWinsOverTheAccounts() {
        val settings = SettingsDto(autoSavePhotos = true, autoSavePhotosOverrides = listOf(AutoSaveOverride("quiet", false), AutoSaveOverride("keep", true)))
        val incoming = listOf(photo("a", conversation = "g"), photo("b", conversation = "quiet"))
        assertEquals(listOf("media-a"), SavePhotos.candidates(incoming, Make.ME, settings) { false }.map { it.mediaId })
        val off = settings.copy(autoSavePhotos = false)
        assertEquals(listOf("media-c"), SavePhotos.candidates(listOf(photo("c", conversation = "keep"), photo("d")), Make.ME, off) { false }.map { it.mediaId })
    }

    @Test
    fun oneMediaIsOfferedOnceEvenIfTwoMessagesCarryIt() {
        val twice = listOf(photo("p1"), photo("p1").copy(id = "p1-again"))
        assertEquals(1, SavePhotos.candidates(twice, Make.ME, SettingsDto(autoSavePhotos = true)) { false }.size)
    }

    // The conversation's choice

    @Test
    fun anOverrideIsSetReplacedOrRemovedAndKeptInOrder() {
        val start = listOf(AutoSaveOverride("b", true))
        assertEquals(listOf(AutoSaveOverride("a", false), AutoSaveOverride("b", true)), SavePhotos.withOverride(start, "a", false))
        assertEquals(listOf(AutoSaveOverride("b", false)), SavePhotos.withOverride(start, "b", false))
        assertEquals(emptyList<AutoSaveOverride>(), SavePhotos.withOverride(start, "b", null))
        assertEquals(true, SavePhotos.conversationChoice(SettingsDto(autoSavePhotosOverrides = start), "b"))
        assertEquals(null, SavePhotos.conversationChoice(SettingsDto(autoSavePhotosOverrides = start), "a"))
    }

    @Test
    fun theChoiceSpeaksFrench() {
        assertEquals("Par défaut (Non)", SavePhotos.choiceLabel(null, account = false))
        assertEquals("Par défaut (Oui)", SavePhotos.choiceLabel(null, account = true))
        assertEquals("Toujours", SavePhotos.choiceLabel(true, account = false))
        assertEquals("Jamais", SavePhotos.choiceLabel(false, account = true))
    }
}
