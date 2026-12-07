package com.riento.bije.kit.presentation

import com.riento.bije.kit.model.FileDto

/**
 * Rules and texts of file messages (spec 2026-10-14-file-attachments-design.md). Sizes and types follow
 * `contract/cases/files.json`, in integers only, so that every client shows the same text.
 */
object FileAttachment {
    /** 25 MB, decimal, as the server's limit. */
    const val MAX_FILE_BYTES = 25_000_000L

    /** The server's name for a file sent without one. */
    const val DEFAULT_NAME = "fichier"

    /** Longest name drawn in a bubble, in characters; a longer one is cut in the middle (its type stays visible). */
    const val SHOWN_NAME_MAX = 60

    /** Why a chosen file cannot be sent, null when it can. */
    fun refusal(size: Long): String? = when {
        size > MAX_FILE_BYTES -> "Ce fichier est trop gros : 25 Mo au plus."
        size <= 0 -> "Ce fichier est vide."
        else -> null
    }

    /** « 820 o », « 12 Ko », « 1,2 Mo », « 25 Mo »: decimal units, rounded half up. */
    fun size(bytes: Long): String {
        if (bytes < 1000) return "$bytes o"
        val ko = (bytes + 500) / 1000
        if (ko < 1000) return "$ko Ko"
        val tenths = (bytes + 50_000) / 100_000
        if (tenths < 100) return "${tenths / 10},${tenths % 10} Mo"
        return "${(bytes + 500_000) / 1_000_000} Mo"
    }

    /** « PDF » for `rapport.pdf`: 1 to 5 ASCII letters or digits after a dot that is neither first nor last; else « Fichier ». */
    fun type(name: String): String {
        val dot = name.lastIndexOf('.')
        if (dot <= 0 || dot == name.lastIndex) return "Fichier"
        val extension = name.substring(dot + 1)
        if (extension.length > 5 || !extension.all { it in 'a'..'z' || it in 'A'..'Z' || it in '0'..'9' }) return "Fichier"
        return extension.uppercase()
    }

    /** The bubble's second line: « PDF · 1,2 Mo ». */
    fun details(file: FileDto) = "${type(file.name)} · ${size(file.size)}"

    /** List preview, quote, notification: « 📎 rapport.pdf ». */
    fun preview(name: String?) = "📎 ${name ?: DEFAULT_NAME}"

    /** The name as the bubble draws it: past [max] characters, its start, « … » and its end. */
    fun shownName(name: String, max: Int = SHOWN_NAME_MAX): String {
        val characters = graphemes(name)
        if (characters.size <= max) return name
        val tail = (max - 1) / 3
        return characters.take(max - 1 - tail).joinToString("") + "…" + characters.takeLast(tail).joinToString("")
    }

    /**
     * The name of the copy kept on this device: no path separator or control character, never `.` or `..`, at
     * most [maxBytes] in UTF-8 (file systems allow 255), cut before its type so that apps still recognise it.
     */
    fun localName(name: String, maxBytes: Int = 120): String {
        val cleaned = name.map { if (it == '/' || it == '\\' || it.isISOControl()) '_' else it }.joinToString("").trim()
        if (cleaned.isEmpty() || cleaned == "." || cleaned == "..") return DEFAULT_NAME
        if (cleaned.toByteArray().size <= maxBytes) return cleaned
        val dot = cleaned.lastIndexOf('.')
        val extension = if (dot > 0 && cleaned.length - dot <= 16) cleaned.substring(dot) else ""
        val room = maxBytes - extension.toByteArray().size
        val kept = StringBuilder()
        for (character in graphemes(if (extension.isEmpty()) cleaned else cleaned.substring(0, dot))) {
            if (kept.toString().toByteArray().size + character.toByteArray().size > room) break
            kept.append(character)
        }
        return kept.ifEmpty { DEFAULT_NAME }.toString() + extension
    }

    /** TalkBack: « Fichier rapport.pdf, PDF, 1,2 Mo. Légende ». */
    fun spoken(file: FileDto?, caption: String): String {
        val head = file?.let { "Fichier ${it.name}, ${type(it.name)}, ${size(it.size)}" } ?: "Fichier"
        val text = MarkdownDocument.cached(caption).plainText
        return if (text.isEmpty()) head else "$head. $text"
    }
}
