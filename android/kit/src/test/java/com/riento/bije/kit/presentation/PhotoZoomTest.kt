package com.riento.bije.kit.presentation

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PhotoZoomTest {
    /** A 2:1 screenshot on a 400 × 800 phone: fitted 400 × 200. */
    private val start = PhotoZoom(viewWidth = 400.0, viewHeight = 800.0, photoWidth = 2000.0, photoHeight = 1000.0)

    @Test
    fun theFittedPhotoKeepsItsAspectRatio() {
        assertEquals(400.0 to 200.0, start.fitted)
        assertEquals("unknown size: the whole view", 400.0 to 800.0, start.copy(photoWidth = 0.0).fitted)
    }

    @Test
    fun aPinchKeepsThePointUnderTheFingers() {
        // Fingers at (100, 400), on the photo's point 100 px from its left edge.
        val zoom = start.transformed(100.0, 400.0, 0.0, 0.0, zoom = 2.0)
        assertEquals(2.0, zoom.scale, 1e-9)
        // Screen x = center + (x - center) * scale + offset: the point is still at 100.
        assertEquals(100.0, 200 + (100 - 200) * zoom.scale + zoom.offsetX, 1e-9)
        assertEquals("the photo (400 high at ×2) stays centered vertically", 0.0, zoom.offsetY, 1e-9)
    }

    @Test
    fun theZoomStaysAndPansWithinTheEdges() {
        val zoom = start.transformed(200.0, 400.0, 0.0, 0.0, zoom = 3.0)
        assertTrue(zoom.isZoomed)
        assertEquals("pan", -50.0, zoom.transformed(0.0, 0.0, -50.0, 0.0, zoom = 1.0).offsetX, 1e-9)
        // 1200 wide in a 400 view: at most 400 either way.
        assertEquals(-400.0, zoom.transformed(0.0, 0.0, -5000.0, 0.0, zoom = 1.0).offsetX, 1e-9)
        assertEquals(400.0, zoom.transformed(0.0, 0.0, 5000.0, 0.0, zoom = 1.0).offsetX, 1e-9)
        // 600 high in an 800 view: no vertical pan yet.
        assertEquals(0.0, zoom.transformed(0.0, 0.0, 0.0, 300.0, zoom = 1.0).offsetY, 1e-9)
    }

    @Test
    fun theScaleStaysBetweenOneAndTheMaximum() {
        assertEquals(1.0, start.transformed(200.0, 400.0, 0.0, 0.0, zoom = 0.2).scale, 1e-9)
        assertEquals(PhotoZoom.MAX_SCALE, start.transformed(200.0, 400.0, 0.0, 0.0, zoom = 50.0).scale, 1e-9)
        val atOne = start.transformed(200.0, 400.0, 30.0, 30.0, zoom = 1.0)
        assertEquals("no pan at ×1", 0.0 to 0.0, atOne.offsetX to atOne.offsetY)
    }

    @Test
    fun aDoubleTapZoomsOnThePointThenBack() {
        val zoom = start.doubleTapped(40.0, 400.0)
        assertEquals(PhotoZoom.DOUBLE_TAP_SCALE, zoom.scale, 1e-9)
        // The tapped point stays under the finger: 200 + (40 - 200) * 3 + offset = 40.
        assertEquals(320.0, zoom.offsetX, 1e-9)
        val back = zoom.doubleTapped(200.0, 400.0)
        assertFalse(back.isZoomed)
        assertEquals(0.0 to 0.0, back.offsetX to back.offsetY)
    }

    @Test
    fun aResizeKeepsTheZoomWithinTheNewEdges() {
        val zoom = start.transformed(0.0, 400.0, 0.0, 0.0, zoom = 3.0).resized(800.0, 400.0, 2000.0, 1000.0)
        assertEquals(3.0, zoom.scale, 1e-9)
        // Fitted 800 × 400, 2400 wide at ×3: at most 800.
        assertTrue(zoom.offsetX <= 800.0)
    }
}
