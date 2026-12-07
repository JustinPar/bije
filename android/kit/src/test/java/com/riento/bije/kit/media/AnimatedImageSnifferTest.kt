package com.riento.bije.kit.media

import com.riento.bije.kit.model.BijeJson
import com.riento.bije.kit.presentation.GifText
import com.riento.bije.kit.session.UserFacingError
import kotlinx.serialization.Serializable
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test
import java.io.File
import java.util.Base64

/** Own GIFs and WebPs (#13): an animated one leaves as is, a still one becomes a JPEG. */
class AnimatedImageSnifferTest {
    @Serializable
    private data class Info(val mime: String, val width: Int, val height: Int)

    @Serializable
    private data class Case(val name: String, val base64: String, val animated: Info? = null)

    @Serializable
    private data class Cases(val cases: List<Case>)

    /** Shared cases (`contract/cases/animated_images.json`, read by every client). */
    @Test
    fun sharedCases() {
        val text = File(System.getProperty("bije.contractFixtures") ?: error("bije.contractFixtures not set"), "../cases/animated_images.json").readText()
        val cases = BijeJson.decodeFromString(Cases.serializer(), text).cases
        assertEquals(9, cases.size)
        for (case in cases) {
            val expected = case.animated?.let { AnimatedImageInfo(it.mime, it.width, it.height) }
            assertEquals(case.name, expected, AnimatedImageSniffer.sniff(Base64.getDecoder().decode(case.base64)))
        }
    }

    /** Truncated or mangled input never throws: every prefix of every case is read. */
    @Test
    fun everyPrefixIsReadWithoutThrowing() {
        val text = File(System.getProperty("bije.contractFixtures") ?: error("bije.contractFixtures not set"), "../cases/animated_images.json").readText()
        for (case in BijeJson.decodeFromString(Cases.serializer(), text).cases) {
            val bytes = Base64.getDecoder().decode(case.base64)
            for (n in 0..bytes.size) AnimatedImageSniffer.sniff(bytes.copyOf(n))
        }
    }

    @Test
    fun limitsAreCheckedBeforeSending() {
        val info = AnimatedImageInfo("image/gif", 1024, 300)
        AnimatedImageSniffer.check(ByteArray(15_000_000), info)
        val heavy = assertThrows(AnimatedImageException::class.java) { AnimatedImageSniffer.check(ByteArray(15_000_001), info) }
        assertEquals(GifText.TOO_LARGE, UserFacingError.message(heavy))
        val wide = assertThrows(AnimatedImageException::class.java) {
            AnimatedImageSniffer.check(ByteArray(10), AnimatedImageInfo("image/webp", 300, 1025))
        }
        assertEquals(GifText.TOO_WIDE, UserFacingError.message(wide))
    }
}
