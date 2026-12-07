package com.riento.bije.kit.presentation

import com.riento.bije.kit.presentation.BubbleSwipe.Direction.LEFT
import com.riento.bije.kit.presentation.BubbleSwipe.Direction.RIGHT
import com.riento.bije.kit.presentation.BubbleSwipe.Phase
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class BubbleSwipeTest {
    private val both = setOf(RIGHT, LEFT)

    @Test
    fun directionIsUndecidedUntilTheFingerMovedEnough() {
        assertNull(BubbleSwipe.decision(dx = 8.0, dy = 0.0, allowed = both))
        assertNull(BubbleSwipe.decision(dx = -8.0, dy = 0.0, allowed = both))
        assertNull(BubbleSwipe.decision(dx = 0.0, dy = -9.0, allowed = both))
    }

    @Test
    fun onlyAMostlyHorizontalStartInAnAllowedDirectionBegins() {
        assertEquals(Phase.Swiping(RIGHT), BubbleSwipe.decision(dx = 14.0, dy = 3.0, allowed = both))
        assertEquals(Phase.Swiping(RIGHT), BubbleSwipe.decision(dx = 14.0, dy = -6.0, allowed = both))
        assertEquals(Phase.Swiping(LEFT), BubbleSwipe.decision(dx = -14.0, dy = 3.0, allowed = both))
        assertEquals("vertical scroll", Phase.Rejected, BubbleSwipe.decision(dx = 3.0, dy = 14.0, allowed = both))
        assertEquals("diagonal is not horizontal enough", Phase.Rejected, BubbleSwipe.decision(dx = 10.0, dy = -10.0, allowed = both))
        assertEquals("diagonal is not horizontal enough", Phase.Rejected, BubbleSwipe.decision(dx = -10.0, dy = 10.0, allowed = both))
        assertEquals("no action to the left", Phase.Rejected, BubbleSwipe.decision(dx = -14.0, dy = 0.0, allowed = setOf(RIGHT)))
        assertEquals("no action to the right", Phase.Rejected, BubbleSwipe.decision(dx = 14.0, dy = 0.0, allowed = setOf(LEFT)))
        assertEquals(Phase.Rejected, BubbleSwipe.decision(dx = 14.0, dy = 0.0, allowed = emptySet()))
    }

    @Test
    fun horizontalDirectionRuleSharedWithThePlatformPan() {
        assertEquals(RIGHT, BubbleSwipe.horizontalDirection(dx = 5.0, dy = 1.0))
        assertEquals("a velocity counts the same", RIGHT, BubbleSwipe.horizontalDirection(dx = 300.0, dy = -200.0))
        assertEquals(LEFT, BubbleSwipe.horizontalDirection(dx = -5.0, dy = 1.0))
        assertEquals(LEFT, BubbleSwipe.horizontalDirection(dx = -300.0, dy = 200.0))
        assertNull("diagonal", BubbleSwipe.horizontalDirection(dx = 4.0, dy = 4.0))
        assertNull("diagonal", BubbleSwipe.horizontalDirection(dx = -4.0, dy = -4.0))
        assertNull(BubbleSwipe.horizontalDirection(dx = 0.0, dy = 0.0))
    }

    @Test
    fun startDistanceIsRemovedAlongTheMovement() {
        val still = BubbleSwipe.removingStartDistance(dx = 24.0, dy = 0.0, distance = 24.0)
        assertEquals("no jump when the drag gesture starts", 0.0, still.dx, 0.001)
        assertEquals(0.0, still.dy, 0.001)
        val moved = BubbleSwipe.removingStartDistance(dx = 30.0, dy = 40.0, distance = 25.0)
        assertEquals("direction kept, length 50 -> 25", 15.0, moved.dx, 0.001)
        assertEquals(20.0, moved.dy, 0.001)
        val left = BubbleSwipe.removingStartDistance(dx = -30.0, dy = 40.0, distance = 25.0)
        assertEquals(-15.0, left.dx, 0.001)
        val short = BubbleSwipe.removingStartDistance(dx = 3.0, dy = 0.0, distance = 24.0)
        assertEquals(0.0, short.dx, 0.0)
        assertEquals(0.0, short.dy, 0.0)
    }

    @Test
    fun offsetFollowsTheFingerThenResistsUpToTheMaximum() {
        assertEquals(0.0, BubbleSwipe.offset(-30.0), 0.0)
        assertEquals(0.0, BubbleSwipe.offset(0.0), 0.0)
        assertEquals(30.0, BubbleSwipe.offset(30.0), 0.0)
        assertEquals(BubbleSwipe.THRESHOLD, BubbleSwipe.offset(BubbleSwipe.THRESHOLD), 0.0)
        val beyond = BubbleSwipe.offset(90.0)
        assertTrue(beyond > BubbleSwipe.THRESHOLD)
        assertTrue("rubber band past the threshold", beyond < 90)
        assertTrue(BubbleSwipe.offset(2_000.0) <= BubbleSwipe.MAX_OFFSET)
        assertTrue(BubbleSwipe.offset(2_000.0) > BubbleSwipe.MAX_OFFSET - 1)
        assertTrue("keeps moving with the finger", BubbleSwipe.offset(120.0) > BubbleSwipe.offset(100.0))
    }

    @Test
    fun leftwardOffsetMirrorsTheRightwardOne() {
        assertEquals("never towards the other side", 0.0, BubbleSwipe.offset(30.0, LEFT), 0.0)
        assertEquals(0.0, BubbleSwipe.offset(0.0, LEFT), 0.0)
        assertEquals(-30.0, BubbleSwipe.offset(-30.0, LEFT), 0.0)
        for (translation in listOf(10.0, 50.0, 90.0, 2_000.0)) {
            assertEquals(-BubbleSwipe.offset(translation, RIGHT), BubbleSwipe.offset(-translation, LEFT), 0.001)
        }
        assertTrue(BubbleSwipe.offset(-2_000.0, LEFT) >= -BubbleSwipe.MAX_OFFSET)
    }

    @Test
    fun threshold() {
        assertFalse(BubbleSwipe.crossedThreshold(BubbleSwipe.THRESHOLD - 1))
        assertTrue(BubbleSwipe.crossedThreshold(BubbleSwipe.THRESHOLD))
    }

    @Test
    fun iconProgressGrowsWithTheOffsetEitherWay() {
        assertEquals(0.0, BubbleSwipe.iconProgress(0.0), 0.0)
        assertEquals(0.5, BubbleSwipe.iconProgress(BubbleSwipe.THRESHOLD / 2), 0.001)
        assertEquals(0.5, BubbleSwipe.iconProgress(-BubbleSwipe.THRESHOLD / 2), 0.001)
        assertEquals(1.0, BubbleSwipe.iconProgress(BubbleSwipe.THRESHOLD), 0.0)
        assertEquals(1.0, BubbleSwipe.iconProgress(BubbleSwipe.MAX_OFFSET), 0.0)
        assertEquals(1.0, BubbleSwipe.iconProgress(-BubbleSwipe.MAX_OFFSET), 0.0)
    }

    @Test
    fun aHorizontalSwipeRightPastTheThresholdReplies() {
        val swipe = BubbleSwipe()
        assertFalse(swipe.update(dx = 6.0, dy = 1.0, allowed = both))
        assertEquals("undecided: the bubble does not move yet", 0.0, swipe.offset, 0.0)
        assertFalse(swipe.update(dx = 20.0, dy = 2.0, allowed = both))
        assertEquals(20.0, swipe.offset, 0.0)
        assertEquals(RIGHT, swipe.direction)
        assertTrue("crossing the threshold asks for the haptic", swipe.update(dx = 55.0, dy = 4.0, allowed = both))
        assertFalse("only once", swipe.update(dx = 70.0, dy = 4.0, allowed = both))
        assertTrue(swipe.isArmed)
        assertEquals(RIGHT, swipe.end())
        assertEquals("back to rest", BubbleSwipe(), swipe)
    }

    @Test
    fun aReplyOnlyBubbleRepliesAsBefore() {
        val swipe = BubbleSwipe()
        swipe.update(dx = 20.0, dy = 0.0, allowed = setOf(RIGHT))
        assertTrue(swipe.update(dx = 60.0, dy = 0.0, allowed = setOf(RIGHT)))
        assertEquals(RIGHT, swipe.end())
    }

    @Test
    fun aHorizontalSwipeLeftPastTheThresholdShowsWhoRead() {
        val swipe = BubbleSwipe()
        assertFalse(swipe.update(dx = -6.0, dy = 1.0, allowed = both))
        assertEquals(0.0, swipe.offset, 0.0)
        assertFalse(swipe.update(dx = -20.0, dy = 2.0, allowed = both))
        assertEquals("the bubble moves left", -20.0, swipe.offset, 0.0)
        assertEquals(LEFT, swipe.direction)
        assertTrue("crossing the threshold asks for the haptic", swipe.update(dx = -55.0, dy = 4.0, allowed = both))
        assertFalse("only once", swipe.update(dx = -70.0, dy = 4.0, allowed = both))
        assertTrue(swipe.isArmed)
        assertTrue("rubber band to the left too", swipe.offset > -BubbleSwipe.MAX_OFFSET && swipe.offset < -BubbleSwipe.THRESHOLD)
        assertEquals(LEFT, swipe.end())
        assertEquals("back to rest", BubbleSwipe(), swipe)
    }

    @Test
    fun comingBackBelowTheThresholdCancelsAndCanArmAgain() {
        val swipe = BubbleSwipe()
        swipe.update(dx = 20.0, dy = 0.0, allowed = both)
        assertTrue(swipe.update(dx = 60.0, dy = 0.0, allowed = both))
        assertFalse(swipe.update(dx = 30.0, dy = 0.0, allowed = both))
        assertFalse(swipe.isArmed)
        assertTrue("crossing again gives the haptic again", swipe.update(dx = 52.0, dy = 0.0, allowed = both))
        swipe.update(dx = 40.0, dy = 0.0, allowed = both)
        assertNull("released before the threshold: nothing runs", swipe.end())
    }

    @Test
    fun aLeftSwipeReleasedBeforeTheThresholdDoesNothing() {
        val swipe = BubbleSwipe()
        swipe.update(dx = -20.0, dy = 0.0, allowed = both)
        assertTrue(swipe.update(dx = -60.0, dy = 0.0, allowed = both))
        assertFalse(swipe.update(dx = -30.0, dy = 0.0, allowed = both))
        assertFalse(swipe.isArmed)
        assertNull(swipe.end())
    }

    @Test
    fun crossingBackPastTheStartNeverRunsTheOtherAction() {
        val swipe = BubbleSwipe()
        swipe.update(dx = -20.0, dy = 0.0, allowed = both)
        assertTrue(swipe.update(dx = -60.0, dy = 0.0, allowed = both))
        assertFalse("the direction stays decided", swipe.update(dx = 80.0, dy = 0.0, allowed = both))
        assertEquals(LEFT, swipe.direction)
        assertEquals("the bubble stops at its place", 0.0, swipe.offset, 0.0)
        assertFalse(swipe.isArmed)
        assertNull(swipe.end())
    }

    @Test
    fun aVerticalScrollNeverMovesTheBubble() {
        val swipe = BubbleSwipe()
        assertFalse(swipe.update(dx = 2.0, dy = 15.0, allowed = both))
        assertEquals(Phase.Rejected, swipe.phase)
        assertFalse("rejected for the whole gesture", swipe.update(dx = 80.0, dy = 40.0, allowed = both))
        assertFalse(swipe.update(dx = -80.0, dy = 40.0, allowed = both))
        assertEquals(0.0, swipe.offset, 0.0)
        assertNull(swipe.end())
    }

    @Test
    fun aLeftSwipeIsIgnoredWithoutReadBy() {
        val swipe = BubbleSwipe()
        assertFalse(swipe.update(dx = -20.0, dy = 0.0, allowed = setOf(RIGHT)))
        assertFalse("rejected for the whole gesture", swipe.update(dx = -60.0, dy = 0.0, allowed = setOf(RIGHT)))
        assertFalse(swipe.update(dx = 60.0, dy = 0.0, allowed = setOf(RIGHT)))
        assertEquals(0.0, swipe.offset, 0.0)
        assertFalse(swipe.isArmed)
        assertNull(swipe.end())
    }

    @Test
    fun aRightSwipeIsIgnoredWithoutReply() {
        val swipe = BubbleSwipe()
        assertFalse(swipe.update(dx = 20.0, dy = 0.0, allowed = setOf(LEFT)))
        assertFalse(swipe.update(dx = 60.0, dy = 0.0, allowed = setOf(LEFT)))
        assertEquals(0.0, swipe.offset, 0.0)
        assertNull(swipe.end())
    }
}
