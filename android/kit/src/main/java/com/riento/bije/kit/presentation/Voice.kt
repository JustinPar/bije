package com.riento.bije.kit.presentation

import com.riento.bije.kit.model.VoiceDto
import com.riento.bije.kit.store.MessageRecord

/** Rules and texts of voice messages (#14), as BijeKit `Voice`. */
object Voice {
    /** The recording stops by itself at 5:00. */
    const val MAX_MS = 300_000L
    /** Shorter takes are not sent. */
    const val MIN_MS = 1_000L

    fun isSendable(durationMs: Long) = durationMs >= MIN_MS

    /** « 0:42 », « 5:00 »: rounded to the nearest second. */
    fun duration(ms: Long): String {
        val seconds = maxOf(0L, (ms + 500) / 1000)
        return "${seconds / 60}:${(seconds % 60).toString().padStart(2, '0')}"
    }

    /** List preview, quote, notification. */
    fun preview(durationMs: Long?) = if (durationMs == null) "🎤 Message vocal" else "🎤 Message vocal (${duration(durationMs)})"

    /** [expired]: the app learnt from a 410 that the audio is gone (then never the summary). */
    fun transcript(voice: VoiceDto?, expired: Boolean = false): VoiceTranscript {
        if (voice == null) return VoiceTranscript.Pending
        return when (voice.status) {
            "failed" -> VoiceTranscript.Unavailable
            "done" -> {
                val text = voice.transcript.orEmpty().trim()
                val summary = voice.summary.orEmpty().trim()
                when {
                    text.isEmpty() -> VoiceTranscript.NoSpeech
                    summary.isEmpty() || expired || voice.audioExpired -> VoiceTranscript.Text(text)
                    else -> VoiceTranscript.Summary(summary, text)
                }
            }
            else -> VoiceTranscript.Pending
        }
    }

    /**
     * The message whose audio is playing ([mediaId]) became deleted, or stopped being a voice message,
     * between two reads of the conversation: playback stops. A message that merely left the loaded
     * page (older rows dropping out) is no reason to stop.
     */
    fun playbackLost(mediaId: String, before: List<MessageRecord>, after: List<MessageRecord>): Boolean {
        val playing = before.firstOrNull { it.mediaId == mediaId && !it.isDeleted } ?: return false
        val now = after.firstOrNull { it.stableId == playing.stableId } ?: return false
        return now.isDeleted || now.voice == null || now.mediaId != mediaId
    }

    /** TalkBack: « Message vocal, 0:42. Transcription : … ». */
    fun spoken(voice: VoiceDto?, expired: Boolean = false): String {
        var head = voice?.let { "Message vocal, ${duration(it.durationMs)}" } ?: "Message vocal"
        if (expired || voice?.audioExpired == true) head += ", audio expiré"
        return when (val t = transcript(voice, expired)) {
            is VoiceTranscript.Text -> "$head. Transcription : ${t.text}"
            is VoiceTranscript.Summary -> "$head. Résumé : ${t.summary}"
            else -> "$head. ${t.line}"
        }
    }
}

/** The transcript line of a voice bubble. */
sealed interface VoiceTranscript {
    val line: String

    data object Pending : VoiceTranscript { override val line = "Transcription…" }
    data object Unavailable : VoiceTranscript { override val line = "Transcription indisponible" }
    data object NoSpeech : VoiceTranscript { override val line = "(aucune parole détectée)" }
    data class Text(val text: String) : VoiceTranscript { override val line get() = text }
    /** Past a minute: the summary first, the whole text behind « Voir la transcription ». */
    data class Summary(val summary: String, val full: String) : VoiceTranscript { override val line get() = "✨ Résumé : $summary" }
}
