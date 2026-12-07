package com.riento.bije.kit.presentation

/**
 * Colour of an author's name in group conversations: stable per user (derived from the id, the same
 * on every device), one of 8 pairs readable as text on the screen background (light: on white,
 * dark: on black, WCAG AA, checked by AuthorColorTest).
 */
object AuthorColor {
    data class Pair(val light: RGB, val dark: RGB)

    val palette: List<Pair> = listOf(
        pair("#C62828", "#FF8A80"), // red
        pair("#B45309", "#FFB74D"), // orange
        pair("#2E7D32", "#81C784"), // green
        pair("#00796B", "#4DB6AC"), // teal
        pair("#1565C0", "#64B5F6"), // blue
        pair("#4527A0", "#9FA8DA"), // indigo
        pair("#8E24AA", "#CE93D8"), // purple
        pair("#AD1457", "#F48FB1"), // pink
    )

    /** FNV-1a 32-bit hash of the lowercased id, modulo the palette size. Not `hashCode`, which is not pinned. */
    fun index(userId: String): Int {
        var hash = 2_166_136_261u
        for (byte in userId.lowercase().toByteArray(Charsets.UTF_8)) {
            hash = hash xor byte.toUByte().toUInt()
            hash *= 16_777_619u
        }
        return (hash % palette.size.toUInt()).toInt()
    }

    fun pair(userId: String): Pair = palette[index(userId)]

    private fun pair(light: String, dark: String) = Pair(RGB.fromHex(light)!!, RGB.fromHex(dark)!!)
}
