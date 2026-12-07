package com.riento.bije.kit.presentation

import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.sqrt

/**
 * Swipe a bubble sideways (WhatsApp style): to the right to reply (#25), to the left to see who read it
 * (« Qui a lu », spec 2026-10-14-read-by-design.md). The bubble follows the finger, then resists past the
 * threshold up to [MAX_OFFSET]; crossing the threshold arms the action (one haptic), releasing runs it.
 * The direction is decided once, over the first [DECISION_DISTANCE] points: a mostly vertical start (a
 * scroll) or a direction without an action on this bubble is rejected for the whole gesture, so scrolling
 * never moves a bubble. Translations in screen units (iOS points; pass dp on Android), x to the right.
 * Mutable, like BijeKit's `mutating` struct `BubbleSwipe`; [equals] compares the state.
 */
class BubbleSwipe {
    enum class Direction {
        /** « Répondre ». */
        RIGHT,

        /** « Qui a lu ». */
        LEFT,
    }

    sealed interface Phase {
        /** Not enough movement yet to tell a swipe from a scroll. */
        data object Undecided : Phase

        data class Swiping(val direction: Direction) : Phase

        /** A scroll, or a direction this bubble has no action for: ignored until the finger lifts. */
        data object Rejected : Phase
    }

    var phase: Phase = Phase.Undecided
        private set

    /** Horizontal offset of the bubble, negative to the left. */
    var offset: Double = 0.0
        private set

    /** Released now, the gesture would run its direction's action. */
    var isArmed: Boolean = false
        private set

    /** The direction being swiped, null while undecided or rejected. */
    val direction: Direction? get() = (phase as? Phase.Swiping)?.direction

    data class Translation(val dx: Double, val dy: Double)

    /**
     * Feeds the gesture's current translation; [allowed]: the directions with an action on this bubble.
     * Returns true when the threshold has just been crossed (time for the haptic).
     */
    fun update(dx: Double, dy: Double, allowed: Set<Direction>): Boolean {
        if (phase == Phase.Undecided) phase = decision(dx, dy, allowed) ?: return false
        val direction = direction ?: return false
        offset = offset(dx, direction)
        val wasArmed = isArmed
        isArmed = crossedThreshold(if (direction == Direction.RIGHT) dx else -dx)
        return isArmed && !wasArmed
    }

    /** The finger lifted: returns the direction whose action runs (null: none), and goes back to rest. */
    fun end(): Direction? {
        val done = if (isArmed) direction else null
        phase = Phase.Undecided
        offset = 0.0
        isArmed = false
        return done
    }

    override fun equals(other: Any?) =
        other is BubbleSwipe && other.phase == phase && other.offset == offset && other.isArmed == isArmed

    override fun hashCode() = (phase.hashCode() * 31 + offset.hashCode()) * 31 + isArmed.hashCode()

    companion object {
        /** Distance travelled before the direction is decided. */
        const val DECISION_DISTANCE = 12.0

        /** Release past this distance to run the action. */
        const val THRESHOLD = 50.0

        /** The bubble never moves further. */
        const val MAX_OFFSET = 70.0

        /** How fast the resistance past the threshold sets in. */
        private const val RESISTANCE = 40.0

        /**
         * null while undecided; then the phase the movement starts: swiping a mostly horizontal start in
         * an [allowed] direction, rejected otherwise.
         */
        fun decision(dx: Double, dy: Double, allowed: Set<Direction>): Phase? {
            if (sqrt(dx * dx + dy * dy) < DECISION_DISTANCE) return null
            val direction = horizontalDirection(dx, dy)
            return if (direction != null && direction in allowed) Phase.Swiping(direction) else Phase.Rejected
        }

        /**
         * The direction rule shared by [decision] and the platform pan: more horizontal than vertical, then
         * left or right; null otherwise. Works for a translation or a velocity.
         */
        fun horizontalDirection(dx: Double, dy: Double): Direction? {
            if (abs(dx) <= abs(dy)) return null
            return if (dx > 0) Direction.RIGHT else Direction.LEFT
        }

        /**
         * A drag gesture that only starts after [distance] reports the whole movement at once:
         * shortens the translation by that distance along its direction, so the bubble does not jump.
         */
        fun removingStartDistance(dx: Double, dy: Double, distance: Double): Translation {
            val length = sqrt(dx * dx + dy * dy)
            if (length <= distance) return Translation(0.0, 0.0)
            val scale = (length - distance) / length
            return Translation(dx * scale, dy * scale)
        }

        /**
         * The bubble's offset for a horizontal translation swiped in [direction]: the finger's up to the
         * threshold, then a rubber band approaching [MAX_OFFSET]. Never towards the other side.
         */
        fun offset(translation: Double, direction: Direction = Direction.RIGHT): Double {
            val distance = if (direction == Direction.RIGHT) translation else -translation
            if (distance <= 0) return 0.0
            val moved = if (distance <= THRESHOLD) distance else
                THRESHOLD + (MAX_OFFSET - THRESHOLD) * (1 - exp(-(distance - THRESHOLD) / RESISTANCE))
            return if (direction == Direction.RIGHT) moved else -moved
        }

        fun crossedThreshold(distance: Double): Boolean = distance >= THRESHOLD

        /** 0...1: how far the action's icon (reply arrow, eye) has faded and grown in. */
        fun iconProgress(offset: Double): Double = (abs(offset) / THRESHOLD).coerceIn(0.0, 1.0)
    }
}
