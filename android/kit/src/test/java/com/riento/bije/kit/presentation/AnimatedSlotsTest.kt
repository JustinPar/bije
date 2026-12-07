package com.riento.bije.kit.presentation

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** At most 3 animated bubbles play (#13), the newest on screen; their size comes from the image. */
class AnimatedSlotsTest {
    @Test
    fun theThreeNewestOnScreenPlay() {
        val visible = (1L..5L).associate { "m$it" to AnimatedSlots.order(it, 0) }
        assertEquals(setOf("m5", "m4", "m3"), AnimatedSlots.playing(visible))
        val scrolled = visible - "m5" + ("pending" to AnimatedSlots.order(null, 1))
        assertEquals(setOf("pending", "m4", "m3"), AnimatedSlots.playing(scrolled))
    }

    @Test
    fun aTieGoesToTheSmallerId() {
        val visible = mapOf("b" to 1L, "a" to 1L, "c" to 1L, "d" to 1L)
        assertEquals(setOf("a", "b", "c"), AnimatedSlots.playing(visible))
    }

    @Test
    fun theBubbleSizeComesFromTheImage() {
        assertEquals(220f to 124f, BubbleImageSize.fitted(220, 124))
        val (w, h) = BubbleImageSize.fitted(498, 280)!!
        assertEquals(240f, w, 0.001f)
        assertEquals(134.94f, h, 0.01f)
        assertEquals(120f to 320f, BubbleImageSize.fitted(1000, 4000))
        assertEquals(120f to 120f, BubbleImageSize.fitted(50, 50))
        assertNull(BubbleImageSize.fitted(0, 10))
    }
}
