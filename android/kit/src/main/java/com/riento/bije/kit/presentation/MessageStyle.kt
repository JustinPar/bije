package com.riento.bije.kit.presentation

import com.riento.bije.kit.store.UserRecord

/**
 * A user's own bubble style (Réglages > Style de mes bulles), seen by everyone in that user's
 * bubbles. Colours are absolute (the same in light and dark mode), so the only readability rule is
 * the contrast between the two: WCAG AA (4.5:1), checked here and by the server.
 */
data class MessageStyle(val bubble: RGB, val text: RGB, val typeface: Typeface = Typeface.STANDARD) {
    /** [wire] values are the server's `font` keys. */
    enum class Typeface(val wire: String, val label: String) {
        STANDARD("default", "Standard"),
        ROUNDED("rounded", "Arrondie"),
        SERIF("serif", "Serif"),
        MONOSPACED("monospaced", "Machine à écrire");

        companion object {
            fun of(wire: String?): Typeface? = entries.firstOrNull { it.wire == wire }
        }
    }

    /**
     * Computed on the colours as they are stored (#RRGGBB, rounded to the byte), like the server:
     * a picker value just above 4.5:1 can round to a stored pair under it.
     */
    val contrast: Double get() = Contrast.ratio(bubble.stored, text.stored)
    val isReadable: Boolean get() = contrast >= Contrast.AA_TEXT

    companion object {
        /**
         * The user's style, null when they have none, or when the stored pair is malformed or unreadable
         * (then the default bubble is drawn).
         */
        fun of(user: UserRecord): MessageStyle? {
            val bubble = user.bubbleColor?.let(RGB::fromHex) ?: return null
            val text = user.textColor?.let(RGB::fromHex) ?: return null
            val style = MessageStyle(bubble, text, Typeface.of(user.font) ?: Typeface.STANDARD)
            return if (style.isReadable) style else null
        }

        /**
         * The style a bubble is drawn with: the author's, except someone else's while « Afficher les
         * styles des autres » is off (then null, the default bubble). My own bubble always keeps my style.
         */
        fun displayed(authorStyle: MessageStyle?, isMine: Boolean, showOthers: Boolean): MessageStyle? =
            if (isMine || showOthers) authorStyle else null

        /** Ready-made styles offered first in the settings (all AA, checked by MessageStyleTest). */
        val presets: List<MessageStyle> = listOf(
            preset("#1F4FFF", "#FFFFFF", Typeface.STANDARD),
            preset("#FFD60A", "#1C1C1E", Typeface.ROUNDED),
            preset("#34C759", "#000000", Typeface.STANDARD),
            preset("#1C1C1E", "#FFFFFF", Typeface.SERIF),
            preset("#FF6B6B", "#000000", Typeface.ROUNDED),
            preset("#6E3AFF", "#FFFFFF", Typeface.STANDARD),
            preset("#E8F0FE", "#0B3D91", Typeface.MONOSPACED),
        )

        private fun preset(bubble: String, text: String, typeface: Typeface) =
            MessageStyle(RGB.fromHex(bubble)!!, RGB.fromHex(text)!!, typeface)
    }
}
