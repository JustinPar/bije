package com.riento.bije.kit.media

/** An animated GIF or WebP as read from its bytes: type and size in pixels. */
data class AnimatedImageInfo(val mime: String, val width: Int, val height: Int)

/** Over 15 Mo ([tooLarge]) or a side over 1 024 px: the server would refuse it. */
class AnimatedImageException(val tooLarge: Boolean) : Exception(if (tooLarge) "animated image too large" else "animated image too wide")

/**
 * Tells an animated GIF or WebP (at least 2 complete frames) from anything else, without decoding it (#13).
 * The same walk as BijeKit and the web, pinned by `contract/cases/animated_images.json`. Every read is
 * bounds-checked: truncated or mangled input gives null, never an exception.
 */
object AnimatedImageSniffer {
    const val MAX_BYTES = 15_000_000
    const val MAX_SIDE = 1024

    fun sniff(data: ByteArray): AnimatedImageInfo? = gif(data) ?: webp(data)

    fun check(data: ByteArray, info: AnimatedImageInfo) {
        if (data.size > MAX_BYTES) throw AnimatedImageException(tooLarge = true)
        if (maxOf(info.width, info.height) > MAX_SIDE) throw AnimatedImageException(tooLarge = false)
    }

    private fun ByteArray.u(i: Int) = this[i].toInt() and 0xFF

    private fun ByteArray.ascii(from: Int, text: String) = text.indices.all { from + it < size && u(from + it) == text[it].code }

    private fun gif(b: ByteArray): AnimatedImageInfo? {
        if (b.size < 13 || !(b.ascii(0, "GIF87a") || b.ascii(0, "GIF89a"))) return null
        val width = b.u(6) or (b.u(7) shl 8)
        val height = b.u(8) or (b.u(9) shl 8)
        var p = 13
        if (b.u(10) and 0x80 != 0) p += 3 shl ((b.u(10) and 7) + 1)
        var frames = 0
        /** Skips data sub-blocks from `p`; false when the file ends first. */
        fun skipSubBlocks(): Boolean {
            while (p < b.size) {
                val n = b.u(p)
                p += 1
                if (n == 0) return true
                p += n
            }
            return false
        }
        while (p < b.size) {
            when (b.u(p)) {
                0x3B -> return null
                0x21 -> {
                    p += 2
                    if (!skipSubBlocks()) return null
                }
                0x2C -> {
                    if (p + 10 > b.size) return null
                    val packed = b.u(p + 9)
                    p += 10
                    if (packed and 0x80 != 0) p += 3 shl ((packed and 7) + 1)
                    p += 1
                    if (!skipSubBlocks()) return null
                    frames += 1
                    if (frames >= 2) return AnimatedImageInfo("image/gif", width, height)
                }
                else -> return null
            }
        }
        return null
    }

    private fun webp(b: ByteArray): AnimatedImageInfo? {
        if (b.size < 12 || !b.ascii(0, "RIFF") || !b.ascii(8, "WEBP")) return null
        fun u24(i: Int) = b.u(i) or (b.u(i + 1) shl 8) or (b.u(i + 2) shl 16)
        fun u32(i: Int) = u24(i).toLong() or (b.u(i + 3).toLong() shl 24)
        var p = 12
        var size: Pair<Int, Int>? = null
        var frames = 0
        while (p + 8 <= b.size) {
            val fourcc = String(b, p, 4, Charsets.US_ASCII)
            val length = u32(p + 4)
            val start = p + 8
            if (start + length > b.size) break
            val n = length.toInt()
            if (fourcc == "VP8X" && n >= 10) size = (1 + u24(start + 4)) to (1 + u24(start + 7))
            if (fourcc == "ANMF") frames += 1
            p = start + n + (n and 1)
        }
        val canvas = size ?: return null
        return if (frames >= 2) AnimatedImageInfo("image/webp", canvas.first, canvas.second) else null
    }
}
