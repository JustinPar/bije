package com.riento.bije.kit.presentation

import com.riento.bije.kit.store.Queries
import java.io.File
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Video messages (spec 2026-11-12-video-messages-design.md): the shared cases of `contract/cases/videos.json`. */
class VideoRulesTest {
    private fun cases(key: String) =
        Json.parseToJsonElement(
            File(System.getProperty("bije.contractFixtures") ?: error("bije.contractFixtures not set"), "../cases/videos.json").readText(),
        ).jsonObject.getValue(key).jsonArray.map { it.jsonObject }

    @Test
    fun durationsMatchTheSharedCases() {
        val durations = cases("durations")
        assertTrue(durations.isNotEmpty())
        for (case in durations) {
            val ms = case.getValue("ms").jsonPrimitive.long
            assertEquals("$ms", case.getValue("label").jsonPrimitive.content, VideoRules.duration(ms))
        }
    }

    @Test
    fun previewsMatchTheSharedCases() {
        val previews = cases("previews")
        assertTrue(previews.isNotEmpty())
        for (case in previews) {
            val body = case.getValue("body").jsonPrimitive.content
            val ms = case.getValue("duration_ms").jsonPrimitive.long
            val label = case.getValue("label").jsonPrimitive.content
            assertEquals(body, label, VideoRules.preview(body, ms))
            // The list, the quote and the search show the same text.
            assertEquals(body, label, Queries.previewText("video", body, false, videoDurationMs = ms))
        }
    }

    @Test
    fun targetSizesMatchTheSharedCases() {
        val sizes = cases("target_sizes")
        assertTrue(sizes.isNotEmpty())
        for (case in sizes) {
            val width = case.getValue("width").jsonPrimitive.int
            val height = case.getValue("height").jsonPrimitive.int
            val target = case.getValue("target").jsonArray.map { it.jsonPrimitive.int }
            assertEquals("${width}x$height", VideoRules.Size(target[0], target[1]), VideoRules.targetSize(width, height))
        }
    }

    @Test
    fun acceptedDurationsMatchTheSharedCases() {
        val durations = cases("accepted_durations")
        assertTrue(durations.isNotEmpty())
        for (case in durations) {
            val ms = case.getValue("ms").jsonPrimitive.long
            assertEquals("$ms", case.getValue("accepted").jsonPrimitive.boolean, VideoRules.isAcceptedDuration(ms))
        }
    }

    @Test
    fun uploadProgressMatchesTheSharedCases() {
        val progress = cases("upload_progress")
        assertTrue(progress.isNotEmpty())
        for (case in progress) {
            val sent = case.getValue("sent").jsonPrimitive.long
            val total = case.getValue("total").jsonPrimitive.long
            assertEquals("$sent / $total", case.getValue("percent").jsonPrimitive.int, VideoRules.uploadPercent(sent, total))
            assertEquals("$sent / $total", case.getValue("percent").jsonPrimitive.int, UploadProgress(sent, total).percent)
        }
        assertEquals("in progress", "42 %", VideoRules.uploadLabel(42))
    }

    @Test
    fun autoSaveMatchesTheSharedCases() {
        val rules = cases("auto_save")
        assertTrue(rules.isNotEmpty())
        for (case in rules) {
            val message = case.getValue("message").jsonObject
            val facts = SavePhotos.Facts(
                "video", message.getValue("from_me").jsonPrimitive.boolean, message.getValue("deleted").jsonPrimitive.boolean,
                message.getValue("media").jsonPrimitive.boolean, animated = false,
            )
            val conversation = case.getValue("conversation").jsonPrimitive.booleanOrNull
            assertEquals(
                case.getValue("name").jsonPrimitive.content,
                case.getValue("expect").jsonPrimitive.boolean,
                SavePhotos.autoSaveVideo(
                    photos = case.getValue("photos").jsonPrimitive.boolean, videos = case.getValue("videos").jsonPrimitive.boolean,
                    conversation = conversation, unmetered = case.getValue("unmetered").jsonPrimitive.boolean,
                    message = facts, saved = case.getValue("saved").jsonPrimitive.boolean,
                ),
            )
        }
    }

    @Test
    fun savedTextsMatchTheSharedCases() {
        val texts = cases("saved_texts")
        assertTrue(texts.isNotEmpty())
        for (case in texts) {
            val photos = case.getValue("photos").jsonPrimitive.int
            val videos = case.getValue("videos").jsonPrimitive.int
            val saved = case.getValue("saved").jsonPrimitive.int
            assertEquals(
                "$photos + $videos, $saved", case.getValue("label").jsonPrimitive.content,
                SharedItems.savedFeedback(com.riento.bije.kit.model.SharedTab.MEDIA, saved, photos + videos, videos),
            )
        }
    }

    @Test
    fun aPullDownClosesThePlayer() {
        assertEquals(150f, VideoRules.pull(20f, 150f), 0f)
        assertEquals("sideways", 0f, VideoRules.pull(200f, 150f), 0f)
        assertEquals("up", 0f, VideoRules.pull(0f, -150f), 0f)
        assertTrue(VideoRules.closesOnPull(121f))
        assertTrue(!VideoRules.closesOnPull(120f))
    }

    @Test
    fun previewWithoutAKnownDurationAndMarkdownCaption() {
        assertEquals("🎬 Vidéo", VideoRules.preview("", null))
        assertEquals("🎬 Le gras", VideoRules.preview("Le **gras**", 1000))
        assertEquals("Message supprimé", Queries.previewText("video", "x", true, videoDurationMs = 1000))
    }

    @Test
    fun refusals() {
        assertEquals("Cette vidéo est trop longue : 5 minutes au plus.", VideoRules.durationRefusal(305_001))
        assertNull(VideoRules.durationRefusal(305_000))
        assertEquals("Cette vidéo est trop lourde : 100 Mo au plus.", VideoRules.sizeRefusal(100_000_001))
        assertNull(VideoRules.sizeRefusal(100_000_000))
    }

    @Test
    fun posterFrameAtHalfASecondOrTheFirst() {
        assertEquals(500_000L, VideoRules.posterTimeUs(42_000))
        assertEquals(500_000L, VideoRules.posterTimeUs(500))
        assertEquals(0L, VideoRules.posterTimeUs(499))
        assertEquals(0L, VideoRules.posterTimeUs(null))
    }

    @Test
    fun bubbleProportionsFallBackTo16By9() {
        assertEquals(16f / 9f, VideoRules.aspect(0, 0), 0.0001f)
        assertEquals(720f / 1280f, VideoRules.aspect(720, 1280), 0.0001f)
    }

    @Test
    fun displaySizeSwapsOnAQuarterTurn() {
        assertEquals(VideoRules.Size(1080, 1920), VideoRules.displaySize(1920, 1080, 90))
        assertEquals(VideoRules.Size(1920, 1080), VideoRules.displaySize(1920, 1080, 180))
        assertEquals(VideoRules.Size(1080, 1920), VideoRules.displaySize(1920, 1080, 270))
    }

    @Test
    fun spokenLabelAndStarText() {
        assertEquals("Vidéo, 0:42", VideoRules.spoken(42_000, ""))
        assertEquals("Vidéo, 0:42. Jules", VideoRules.spoken(42_000, "Jules"))
        assertEquals("🎬 Vidéo", ReactionStats.starText("video", " "))
        assertEquals("🎬 Jules", ReactionStats.starText("video", "Jules"))
    }
}
