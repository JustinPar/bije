package com.riento.bije.kit.presentation

import com.riento.bije.kit.model.PrivateTranslationDto
import com.riento.bije.kit.model.TranslationLanguage
import com.riento.bije.kit.net.ApiError
import com.riento.bije.kit.store.DeliveryStatus
import com.riento.bije.kit.store.MessageRecord

/**
 * « Traduire » (docs/superpowers/specs/2026-11-04-translate-command-design.md, « Traduction privée », 2026-11-07): a
 * message translated for me alone, from its menu, kept on this device. Nothing is posted, nobody else sees it.
 */
object PrivateTranslation {
    /** The menu: into the device's language, into a language picked in the server's list, and back to the message. */
    const val TRANSLATE = "🌐 Traduire"
    const val TRANSLATE_TO = "🌐 Traduire en…"
    const val HIDE = "Masquer la traduction"

    /** The title of the list « Traduire en… » opens. */
    const val PICK_LANGUAGE = "Traduire en"

    /** Under the bubble while the server translates. */
    const val IN_PROGRESS = "🌐 Traduction…"

    /** After the mark: a tap shows the original, then the translation again. */
    const val SHOW_ORIGINAL = "Voir l'original"
    const val SHOW_TRANSLATION = "Voir la traduction"

    /** The alerts (the bubble stays as it was). */
    const val UNAVAILABLE = SlashCommands.TRANSLATION_UNAVAILABLE
    const val NOTHING_TO_TRANSLATE = SlashCommands.NOTHING_TO_TRANSLATE
    const val ALREADY_IN_LANGUAGE = SlashCommands.ALREADY_IN_LANGUAGE
    const val UNKNOWN_LANGUAGE = "Langue inconnue"

    private const val ALREADY_IN_SERVER = "this message is already in "

    /**
     * Whether the menu offers « Traduire »: a message the server holds (sent), not deleted, of kind text with a text,
     * a photo or a file with a caption, or a voice message whose transcript is done and says something. Never a
     * poll, a Bijou or a system line. Mine too.
     */
    fun offers(message: MessageRecord): Boolean {
        if (message.isDeleted || message.status != DeliveryStatus.SENT) return false
        return when (message.kind) {
            "text", "image", "file" -> message.body.isNotBlank()
            "voice" -> message.voice?.let { it.status == "done" && !it.transcript.isNullOrBlank() } == true
            else -> false
        }
    }

    /** Under the translated bubble: « 🌐 Traduit de l'anglais · Voir l'original », « · Voir la traduction » once shown. */
    fun label(translation: PrivateTranslationDto, showsOriginal: Boolean): String =
        translation.label + " · " + if (showsOriginal) SHOW_TRANSLATION else SHOW_ORIGINAL

    /**
     * The message as its bubble draws it while translated: the translation in place of the text or the caption, or
     * of a voice message's transcript (whole: no summary). `/traduire`'s own mark gives way to this one.
     */
    fun shown(message: MessageRecord, translation: PrivateTranslationDto): MessageRecord =
        if (message.kind == "voice") {
            message.copy(voice = message.voice?.copy(transcript = translation.text, summary = null), translation = null)
        } else {
            message.copy(body = translation.text, translation = null)
        }

    /**
     * The alert of a refused translation, or null for any other error (shown as usual): [UNAVAILABLE] after the AI's
     * 503 or a 504, then the 400s: nothing to translate, already in a language (its name from [languages], else « dans
     * cette langue »), an unknown language.
     */
    fun refusal(error: ApiError, languages: List<TranslationLanguage>): String? {
        if (SlashCommands.isAiFailure(error)) return UNAVAILABLE
        if (error !is ApiError.Http || error.status != 400) return null
        val message = error.serverMessage
        return when {
            message == SlashCommands.UNKNOWN_LANGUAGE_SERVER -> UNKNOWN_LANGUAGE
            message.contains("nothing to translate") -> NOTHING_TO_TRANSLATE
            alreadyInCode(message) != null -> {
                val code = alreadyInCode(message)
                languages.firstOrNull { it.code.equals(code, ignoreCase = true) }?.let { "Ce message est déjà en ${it.name}" }
                    ?: ALREADY_IN_LANGUAGE
            }
            else -> null
        }
    }

    /** The code of `this message is already in <code>`, or null for another message. */
    fun alreadyInCode(serverMessage: String): String? =
        serverMessage.takeIf { it.startsWith(ALREADY_IN_SERVER) }?.removePrefix(ALREADY_IN_SERVER)?.trim()?.takeIf { it.isNotEmpty() }
}
