package com.riento.bije.kit.presentation

import com.riento.bije.kit.store.UserRecord
import kotlin.math.abs

/** Texts of the leaderboard and of « Mes stats ». */
object ReactionStats {
    /** A member not in the local base yet still gets a row. */
    fun displayName(user: UserRecord?): String = user?.displayName ?: "Quelqu'un"

    /** « +4 vs période précédente », « −3 … », « = période précédente »; null without a previous period. */
    fun evolution(current: Int, previous: Int?): String? {
        if (previous == null) return null
        val delta = current - previous
        if (delta == 0) return "= période précédente"
        return "${if (delta > 0) "+" else "−"}${abs(delta)} vs période précédente"
    }

    /**
     * The star message as text: a photo shows « 📷 » and its caption, « 📷 Photo » without one; a file
     * « 📎 » and its caption (its name is not in the stats), « 📎 Fichier » without one; a video « 🎬 » and its
     * caption, « 🎬 Vidéo » without one.
     */
    fun starText(kind: String, body: String): String {
        if (kind == "voice") return Voice.preview(null)
        val caption = body.trim()
        if (kind == "file") return if (caption.isEmpty()) "📎 Fichier" else "📎 $caption"
        if (kind == "video") return if (caption.isEmpty()) "🎬 Vidéo" else "🎬 $caption"
        if (kind != "image") return body
        return if (caption.isEmpty()) "📷 Photo" else "📷 $caption"
    }
}
