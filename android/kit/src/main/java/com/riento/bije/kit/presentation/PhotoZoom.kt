package com.riento.bije.kit.presentation

import kotlin.math.max
import kotlin.math.min

/**
 * The photo viewer's zoom (#151), as the Photos app does it: a pinch zooms around the point between the
 * fingers and stays when they lift, one finger pans the zoomed photo without leaving its edges, a double
 * tap zooms on that point or back to ×1. The photo is drawn fitted ([fitted]) in a [viewWidth] ×
 * [viewHeight] view, then scaled by [scale] around the view's center and moved by ([offsetX], [offsetY])
 * (a graphics layer with the default center origin). Points are relative to the view's top left.
 * [photoWidth] / [photoHeight]: the photo's own size, 0 (or NaN) while unknown (the photo then fills the view).
 * Immutable: every gesture returns the new zoom.
 */
data class PhotoZoom(
    val viewWidth: Double,
    val viewHeight: Double,
    val photoWidth: Double = 0.0,
    val photoHeight: Double = 0.0,
    val scale: Double = 1.0,
    val offsetX: Double = 0.0,
    val offsetY: Double = 0.0,
) {
    val isZoomed: Boolean get() = scale > 1.0

    /** The photo's size at ×1, fitted in the view. */
    val fitted: Pair<Double, Double>
        get() {
            // `!(x > 0)` also catches NaN (an image without intrinsic size).
            if (!(photoWidth > 0) || !(photoHeight > 0)) return viewWidth to viewHeight
            val ratio = min(viewWidth / photoWidth, viewHeight / photoHeight)
            return photoWidth * ratio to photoHeight * ratio
        }

    /** A pinch step: [zoom] around ([centroidX], [centroidY]), then the fingers' move ([panX], [panY]). */
    fun transformed(centroidX: Double, centroidY: Double, panX: Double, panY: Double, zoom: Double): PhotoZoom {
        val newScale = (scale * zoom).coerceIn(1.0, MAX_SCALE)
        val ratio = newScale / scale
        // The point under the fingers stays under them.
        val dx = centroidX - viewWidth / 2
        val dy = centroidY - viewHeight / 2
        return copy(
            scale = newScale,
            offsetX = dx * (1 - ratio) + offsetX * ratio + panX,
            offsetY = dy * (1 - ratio) + offsetY * ratio + panY,
        ).clamped()
    }

    /** Zoomed: back to ×1. At ×1: [DOUBLE_TAP_SCALE] around the tapped point. */
    fun doubleTapped(x: Double, y: Double): PhotoZoom =
        if (isZoomed) copy(scale = 1.0, offsetX = 0.0, offsetY = 0.0)
        else transformed(x, y, 0.0, 0.0, DOUBLE_TAP_SCALE / scale)

    /** A new view or photo size keeps the zoom, within the new edges. */
    fun resized(viewWidth: Double, viewHeight: Double, photoWidth: Double, photoHeight: Double): PhotoZoom =
        copy(viewWidth = viewWidth, viewHeight = viewHeight, photoWidth = photoWidth, photoHeight = photoHeight).clamped()

    /** No pan past the photo's edges; centered on an axis where it is smaller than the view. */
    private fun clamped(): PhotoZoom {
        val (width, height) = fitted
        val maxX = max(0.0, (width * scale - viewWidth) / 2)
        val maxY = max(0.0, (height * scale - viewHeight) / 2)
        return copy(offsetX = offsetX.coerceIn(-maxX, maxX), offsetY = offsetY.coerceIn(-maxY, maxY))
    }

    companion object {
        const val MAX_SCALE = 5.0
        const val DOUBLE_TAP_SCALE = 3.0
    }
}
