package com.riento.bije.kit.presentation

import com.riento.bije.kit.model.FileDto
import com.riento.bije.kit.model.TranslationDto
import com.riento.bije.kit.model.VideoDto
import com.riento.bije.kit.model.VoiceDto
import com.riento.bije.kit.store.DeliveryStatus
import com.riento.bije.kit.store.MessagePreview
import com.riento.bije.kit.store.Queries
import com.riento.bije.kit.store.ReadReceipt
import java.time.Instant
import java.time.ZoneId

/** Text shown or spoken for messages. */
object MessageText {
    /** Conversation list line: "Toi : …" for mine, "Léa : …" for others in a group, bare text in a direct. */
    fun listPreview(preview: MessagePreview, isGroup: Boolean): String {
        if (preview.isMine) return "Toi : ${preview.text}"
        if (isGroup && preview.authorName != null) return "${preview.authorName} : ${preview.text}"
        return preview.text
    }

    /** TalkBack label of a bubble: "Message de Léa, 14 h 05 : À quelle heure ?". */
    fun accessibilityLabel(
        authorName: String?,
        isMine: Boolean,
        date: Instant,
        kind: String,
        body: String,
        deleted: Boolean,
        status: DeliveryStatus,
        receipt: ReadReceipt? = null,
        voice: VoiceDto? = null,
        zone: ZoneId = ZoneId.systemDefault(),
        file: FileDto? = null,
        animated: Boolean = false,
        video: VideoDto? = null,
    ): String {
        val who = if (isMine) "Ton message" else "Message de ${authorName ?: "quelqu'un"}"
        val content = when {
            deleted -> Queries.previewText(kind, body, true)
            kind == "voice" -> Voice.spoken(voice)
            kind == "file" -> FileAttachment.spoken(file, body)
            kind == "video" -> VideoRules.spoken(video?.durationMs, body)
            else -> Queries.previewText(kind, body, false, animated = animated)
        }
        var label = "$who, ${DateLabels.spokenTime(date, zone)} : $content"
        when (status) {
            DeliveryStatus.PENDING -> label += ". En cours d'envoi"
            DeliveryStatus.FAILED -> label += ". Échec de l'envoi"
            // Same rule as the bubble's delivery mark: « Lu » by everyone, « Lu par n » by some.
            DeliveryStatus.SENT -> if (isMine && receipt != null) {
                if (receipt.readByAll) label += ". Lu" else if (receipt.readers > 0) label += ". Lu par ${receipt.readers}"
            }
        }
        return label
    }

    /** Group size in the details screen and the public groups: "0 membre", "1 membre", "4 membres" (French keeps 0 singular). */
    fun memberCount(count: Int): String = if (count <= 1) "$count membre" else "$count membres"

    /**
     * Under a message with a pending `/rappel` (#267): « ⏰ Reviendra le 22 octobre à 12 h 18 », the year after the month
     * when it is not this year's.
     */
    fun remindLabel(at: Instant, now: Instant = Instant.now(), zone: ZoneId = ZoneId.systemDefault()): String =
        "⏰ Reviendra le " + remindDate(at, now, zone)

    /** « 22 octobre à 12 h 18 », the year after the month when it is not this year's (the reminders' moments, #285). */
    fun remindDate(at: Instant, now: Instant = Instant.now(), zone: ZoneId = ZoneId.systemDefault()): String {
        val date = at.atZone(zone)
        val pattern = if (date.year == now.atZone(zone).year) "d MMMM 'à' H 'h' mm" else "d MMMM yyyy 'à' H 'h' mm"
        return java.time.format.DateTimeFormatter.ofPattern(pattern, DateLabels.locale).format(date)
    }

    /**
     * Under a translated message (`/traduire`, 2026-11-04): the server's label (« 🌐 Traduit du français »), then
     * « · Voir l'original » when the original is kept, « · Masquer l'original » once it is shown.
     */
    fun translationLabel(translation: TranslationDto, showsOriginal: Boolean): String =
        if (translation.original == null) translation.label
        else translation.label + " · " + if (showsOriginal) "Masquer l'original" else "Voir l'original"

    /** Under a message the author's AI agent sent (`viaAgent`): « via l'IA de Martin », or « via ton IA » on mine. */
    fun viaAgentLabel(authorName: String, isMine: Boolean): String = if (isMine) "via ton IA" else "via l’IA de $authorName"

    /**
     * "Léa écrit…", "Léa et Tom écrivent…", "iavener réfléchit…" (an AI persona composes its answer).
     * [names] are the people typing, [botNames] the AI personas.
     */
    fun typingLine(names: List<String>, botNames: List<String>): String? {
        if (names.isEmpty() && botNames.isNotEmpty()) {
            return when (botNames.size) {
                1 -> "${botNames[0]} réfléchit…"
                2 -> "${botNames[0]} et ${botNames[1]} réfléchissent…"
                else -> "Plusieurs IA réfléchissent…"
            }
        }
        val all = names + botNames
        return when (all.size) {
            0 -> null
            1 -> "${all[0]} écrit…"
            2 -> "${all[0]} et ${all[1]} écrivent…"
            else -> "Plusieurs personnes écrivent…"
        }
    }
}
