package com.riento.bije.kit.presentation

/**
 * Rules and texts of video messages (spec 2026-11-12-video-messages-design.md), as BijeKit's. Durations, previews,
 * target sizes and accepted durations follow `contract/cases/videos.json`.
 */
object VideoRules {
    /** 5 minutes, plus a rounding margin, as voice messages and the server. */
    const val MAX_VIDEO_MS = 305_000L

    /** 100 MB, decimal, as the server's limit. */
    const val MAX_VIDEO_BYTES = 100_000_000L

    /** Longest side of the compressed video and of its poster. */
    const val MAX_SIDE = 1280

    /** H.264 picture bit rate of the compression, in bit/s; the sound gets [AUDIO_BIT_RATE]. */
    const val VIDEO_BIT_RATE = 2_000_000
    const val AUDIO_BIT_RATE = 128_000

    /** The poster is the picture at 0.5 s, or the first one of a shorter video. */
    const val POSTER_AT_MS = 500L

    const val TOO_LONG = "Cette vidéo est trop longue : 5 minutes au plus."
    const val UNREADABLE = "Impossible de lire cette vidéo."
    const val TOO_HEAVY = "Cette vidéo est trop lourde : 100 Mo au plus."
    const val PREPARATION_FAILED = "Impossible de préparer cette vidéo."
    const val PLAYBACK_FAILED = "Impossible de lire la vidéo."
    const val PREPARING = "Préparation…"

    data class Size(val width: Int, val height: Int)

    /** « 0:42 », « 5:05 »: rounded to the nearest second, half up (the voice messages' rule). */
    fun duration(ms: Long): String = Voice.duration(ms)

    /** List, quote, search, local notification: « 🎬 Vidéo (0:42) », or « 🎬 » and the caption reduced like a photo's. */
    fun preview(body: String, durationMs: Long?): String {
        val plain = MarkdownDocument.cached(body).plainText.trim()
        if (plain.isNotEmpty()) return "🎬 $plain"
        return if (durationMs == null) "🎬 Vidéo" else "🎬 Vidéo (${duration(durationMs)})"
    }

    fun isAcceptedDuration(ms: Long) = ms <= MAX_VIDEO_MS

    /** Before the compression: too long, or null. */
    fun durationRefusal(ms: Long): String? = if (isAcceptedDuration(ms)) null else TOO_LONG

    /** After the compression: too heavy, or null. */
    fun sizeRefusal(bytes: Long): String? = if (bytes > MAX_VIDEO_BYTES) TOO_HEAVY else null

    /**
     * The compressed size: the longest side brought to at most [max], proportions kept, each side rounded down to
     * an even number (H.264), never enlarged, at least 2.
     */
    fun targetSize(width: Int, height: Int, max: Int = MAX_SIDE): Size {
        val longest = maxOf(width, height)
        fun side(x: Int): Int {
            val scaled = if (longest > max) (x.toLong() * max / longest).toInt() else x
            return maxOf(2, scaled - scaled % 2)
        }
        return Size(side(width), side(height))
    }

    /** The size as shown: a quarter turn (90° or 270°) swaps the sides. */
    fun displaySize(width: Int, height: Int, rotationDegrees: Int): Size {
        val quarter = ((rotationDegrees % 360) + 360) % 360
        return if (quarter == 90 || quarter == 270) Size(height, width) else Size(width, height)
    }

    /** Where the poster is taken, in microseconds: 0.5 s, or the first picture of a shorter (or unknown) video. */
    fun posterTimeUs(durationMs: Long?): Long = if (durationMs != null && durationMs >= POSTER_AT_MS) POSTER_AT_MS * 1000 else 0

    /** The bubble's proportions (width / height): 16:9 when the size is unknown. */
    fun aspect(width: Int, height: Int): Float = if (width <= 0 || height <= 0) 16f / 9f else width.toFloat() / height

    /**
     * The share of a video upload sent (#355), on its pending bubble: `floor(sent × 100 / total)`, 0 to 100, 0 while
     * the total is unknown (cases `upload_progress`).
     */
    fun uploadPercent(sent: Long, total: Long): Int {
        if (total <= 0) return 0
        return (sent.coerceIn(0, total) * 100 / total).toInt()
    }

    /** In the duration pill while the video is sent: « 42 % ». */
    fun uploadLabel(percent: Int) = "$percent %"

    /** A pull down of the full-screen player past this many dp closes it (#357), as on the iPhone. */
    const val PULL_TO_CLOSE_DP = 120f

    /** How far the player follows a drag of ([dx], [dy]): only down and mostly vertical, else 0. */
    fun pull(dx: Float, dy: Float): Float = if (dy > 0 && dy > kotlin.math.abs(dx)) dy else 0f

    /** On release: closes past [PULL_TO_CLOSE_DP] (in dp), else the player comes back. */
    fun closesOnPull(pullDp: Float): Boolean = pullDp > PULL_TO_CLOSE_DP

    /** TalkBack: « Vidéo, 0:42. Légende ». */
    fun spoken(durationMs: Long?, caption: String): String {
        val head = durationMs?.let { "Vidéo, ${duration(it)}" } ?: "Vidéo"
        val text = MarkdownDocument.cached(caption).plainText.trim()
        return if (text.isEmpty()) head else "$head. $text"
    }
}

/**
 * How much of an upload's body went out (#355): the bytes written so far and the body's length (0 when unknown).
 * Kept in memory while the outbox sends; never stored.
 */
data class UploadProgress(val sent: Long, val total: Long) {
    /** For the ring: 0 to 1. */
    val fraction: Double get() = if (total <= 0) 0.0 else (sent.toDouble() / total).coerceIn(0.0, 1.0)

    val percent: Int get() = VideoRules.uploadPercent(sent, total)

    /** Everything sent: the server's answer, then the message, are awaited (the activity indicator again). */
    val isComplete: Boolean get() = total > 0 && sent >= total
}
