package com.riento.bije.kit.presentation

/**
 * An upright message list sticks to its bottom: when its content grows (a photo takes its size
 * once loaded, a message arrives) while the bottom was on screen, it scrolls back there.
 * Someone reading older messages is never pulled down. Sizes in the caller's unit (points, dp).
 */
object BottomFollow {
    /** How close to the bottom still counts as « at the bottom » (a few points of padding or rounding). */
    const val TOLERANCE = 40.0

    fun followsGrowth(oldContentHeight: Double, newContentHeight: Double, oldDistanceFromBottom: Double): Boolean =
        newContentHeight > oldContentHeight && oldDistanceFromBottom <= TOLERANCE
}
