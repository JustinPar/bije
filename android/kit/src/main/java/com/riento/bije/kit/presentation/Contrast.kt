package com.riento.bije.kit.presentation

import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt

/** An sRGB colour, components in 0...1, for WCAG 2.x contrast checks. */
data class RGB(val red: Double, val green: Double, val blue: Double) {
    val relativeLuminance: Double
        get() {
            fun linear(c: Double) = if (c <= 0.04045) c / 12.92 else ((c + 0.055) / 1.055).pow(2.4)
            return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        }

    /** This colour drawn at [alpha] over [background] (what the screen actually shows). */
    fun blended(alpha: Double, over: RGB) = RGB(
        red * alpha + over.red * (1 - alpha),
        green * alpha + over.green * (1 - alpha),
        blue * alpha + over.blue * (1 - alpha),
    )

    /** "#1F4FFF", the server's format (components clamped to 0...1). */
    val hex: String get() = "#%02X%02X%02X".format(byte(red), byte(green), byte(blue))

    /** Opaque ARGB, for `Color(argb)` on Android. */
    val argb: Int get() = (0xFF shl 24) or (byte(red) shl 16) or (byte(green) shl 8) or byte(blue)

    /** This colour as the server stores it (rounded through [hex]). */
    internal val stored: RGB get() = fromHex(hex) ?: this

    companion object {
        val WHITE = RGB(1.0, 1.0, 1.0)
        val BLACK = RGB(0.0, 0.0, 0.0)

        private val HEX = Regex("[0-9A-Fa-f]{6}")

        /** "#1F4FFF" or "1F4FFF"; null when malformed. */
        fun fromHex(hex: String): RGB? {
            val digits = hex.removePrefix("#")
            if (!HEX.matches(digits)) return null
            val value = digits.toInt(16)
            return RGB(((value shr 16) and 0xFF) / 255.0, ((value shr 8) and 0xFF) / 255.0, (value and 0xFF) / 255.0)
        }

        private fun byte(component: Double) = (min(max(component, 0.0), 1.0) * 255).roundToInt()
    }
}

object Contrast {
    fun ratio(a: RGB, b: RGB): Double {
        val l1 = a.relativeLuminance
        val l2 = b.relativeLuminance
        return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }

    /** WCAG AA for normal-size text. */
    const val AA_TEXT = 4.5
}
