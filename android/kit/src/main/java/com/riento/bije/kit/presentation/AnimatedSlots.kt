package com.riento.bije.kit.presentation

/** Which animated bubbles play (#13): at most [LIMIT], among those on screen, the newest first. */
object AnimatedSlots {
    const val LIMIT = 3

    /** Newer is larger: the server's `seq`, and above every `seq` a send under way, in its local order. */
    fun order(seq: Long?, localOrder: Long): Long = seq ?: (Long.MAX_VALUE / 2 + localOrder)

    /** [visible]: the animated bubbles on screen, id → [order]; a tie goes to the smaller id. */
    fun playing(visible: Map<String, Long>, limit: Int = LIMIT): Set<String> =
        visible.entries.sortedWith(compareByDescending<Map.Entry<String, Long>> { it.value }.thenBy { it.key }).take(limit).map { it.key }.toSet()
}

/** The bubble of an image whose size the server gave (#13): fitted in 240 × 320 dp, never narrower than 120. */
object BubbleImageSize {
    fun fitted(width: Int, height: Int, maxWidth: Float = 240f, maxHeight: Float = 320f, minWidth: Float = 120f): Pair<Float, Float>? {
        if (width <= 0 || height <= 0) return null
        val scale = minOf(1f, maxWidth / width, maxHeight / height)
        val w = width * scale
        val h = height * scale
        return if (w < minWidth) minWidth to minOf(maxHeight, h * minWidth / w) else w to h
    }
}
