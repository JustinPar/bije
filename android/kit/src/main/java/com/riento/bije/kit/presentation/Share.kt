package com.riento.bije.kit.presentation

/**
 * Sharing to Bije from another app (spec `2026-10-16-share-to-bije-design.md`): the text the sheet starts
 * with, what each shared item is, and the messages a share sends. Shared cases: `contract/cases/share.json`.
 */
object ShareText {
    /**
     * The field's text: the texts (trimmed, blanks and exact repeats dropped), then the links not already given
     * nor contained in one of those texts, one per line.
     */
    fun initial(texts: List<String>, urls: List<String>): String {
        val kept = mutableListOf<String>()
        for (text in texts.map { it.trim() }) if (text.isNotEmpty() && text !in kept) kept += text
        val links = mutableListOf<String>()
        for (url in urls.map { it.trim() }) {
            if (url.isEmpty() || url in links || kept.any { it.contains(url) }) continue
            links += url
        }
        return (kept + links).joinToString("\n")
    }
}

/**
 * A photo follows the photo path (JPEG ≤ 2048 px, or an animation as is); an MP4, MOV or M4V video the composer's
 * (compressed, a `video` message, #356); anything else, another type of video included, leaves as a file.
 */
enum class ShareKind {
    PHOTO, VIDEO, FILE;

    companion object {
        private val photos = setOf("image/jpeg", "image/png", "image/gif", "image/webp", "image/heic", "image/heif")
        private val videos = setOf("video/mp4", "video/quicktime", "video/x-m4v")

        /** From the item's type, without its parameters and in lower case. */
        fun of(mime: String): ShareKind {
            val type = mime.substringBefore(';').trim().lowercase()
            return when {
                type in photos -> PHOTO
                type in videos -> VIDEO
                else -> FILE
            }
        }
    }
}

/** One shared photo, video or file, as the sheet knows it before sending. */
data class ShareAttachment(val name: String, val size: Long, val kind: ShareKind)

/** What a share sends, or why it cannot be sent. */
object SharePlan {
    const val MAX_ATTACHMENTS = 10
    /** The server's limit of a text or a caption, in Unicode characters (code points). */
    const val MAX_BODY_LENGTH = 4000

    sealed interface Message {
        data class Text(val body: String) : Message
        /** The [index]-th attachment, [caption] its text (the field's, on the first one only). */
        data class Attachment(val index: Int, val caption: String) : Message
    }

    /** Why « Envoyer » stays off: the first rule broken, in the spec's order; null when the share can leave. */
    fun refusal(text: String, attachments: List<ShareAttachment>): String? {
        if (attachments.size > MAX_ATTACHMENTS) return "$MAX_ATTACHMENTS photos, vidéos ou fichiers au plus."
        for (item in attachments) {
            // A photo is converted before it leaves, a video compressed (then checked, [videoRefusal]): their size here
            // says nothing.
            if (item.kind == ShareKind.PHOTO) continue
            if (item.kind == ShareKind.FILE && item.size > FileAttachment.MAX_FILE_BYTES) return tooLarge(item.name)
            if (item.size <= 0) return empty(item.name)
        }
        val body = text.trim()
        if (body.codePointCount(0, body.length) > MAX_BODY_LENGTH) return "Ce texte est trop long : 4 000 caractères au plus."
        return null
    }

    /** A file over 25 Mo (another type of video included), also when a photo that the photo path refused turns out to be one. */
    fun tooLarge(name: String) = "« $name » est trop gros : 25 Mo au plus."

    fun empty(name: String) = "« $name » est vide."

    /** Why a shared video was refused while it was prepared, in the sheet (#356). */
    enum class VideoProblem {
        /** Over 5 minutes ([VideoRules.MAX_VIDEO_MS]). */
        TOO_LONG,
        /** Over 100 Mo once compressed ([VideoRules.MAX_VIDEO_BYTES]). */
        TOO_HEAVY,
        /** Unreadable, or the compression failed (also for lack of space). */
        FAILED,
    }

    /** « « IMG_0042.MOV » est trop longue : 5 minutes au plus. », « Impossible de préparer « IMG_0042.MOV ». ». */
    fun videoRefusal(problem: VideoProblem, name: String) = when (problem) {
        VideoProblem.TOO_LONG -> "« $name » est trop longue : 5 minutes au plus."
        VideoProblem.TOO_HEAVY -> "« $name » est trop lourde : 100 Mo au plus."
        VideoProblem.FAILED -> "Impossible de préparer « $name »."
    }

    /** In order: one text, or one message per attachment with the text as the first one's caption. Empty: nothing to send. */
    fun messages(text: String, attachmentCount: Int): List<Message> {
        val body = text.trim()
        if (attachmentCount == 0) return if (body.isEmpty()) emptyList() else listOf(Message.Text(body))
        return (0 until attachmentCount).map { Message.Attachment(it, if (it == 0) body else "") }
    }
}
