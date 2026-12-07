package com.riento.bije.kit.presentation

import com.riento.bije.kit.model.SlashCommand
import com.riento.bije.kit.net.ApiError

/**
 * The « / » commands of the composer (#267, #285, #319). The server owns the list (`GET /commands`) and runs its own
 * commands; the app opens its shortcuts ([OPENS]) and sends `/rappel` and `/rappelperso` to `POST …/reminders`
 * ([HIDDEN_REMINDERS]). Shared cases: `contract/cases/commands.json`.
 */
object SlashCommands {
    const val WHO = "qui"
    const val REMINDER = "rappel"
    const val PERSONAL_REMINDER = "rappelperso"
    const val REMINDER_FOR_ALL = "rappelatous"
    const val TRANSLATE = "traduire"
    const val REWRITE = "reecrire"
    const val POLL = "sondage"
    const val BIJOU = "bijou"

    /** The commands every client knows, should the server's list be missing: names and aliases only. */
    val BUILT_IN = listOf(
        SlashCommand(WHO, kind = SlashCommand.SERVER),
        SlashCommand(REMINDER, kind = SlashCommand.SERVER, aliases = listOf("remind")),
        SlashCommand(PERSONAL_REMINDER, kind = SlashCommand.APP),
        SlashCommand(REMINDER_FOR_ALL, kind = SlashCommand.SERVER),
        SlashCommand(TRANSLATE, kind = SlashCommand.SERVER, aliases = listOf("translate")),
        SlashCommand(REWRITE, kind = SlashCommand.SERVER, aliases = listOf("réécrire", "rewrite")),
        SlashCommand(POLL, kind = SlashCommand.APP),
        SlashCommand(BIJOU, kind = SlashCommand.APP),
    )

    /** The screens « /sondage » and « /bijou » open instead of sending anything. */
    val OPENS = setOf(POLL, BIJOU)

    /** The `app` commands this app handles: its screens, and `/rappelperso`. Any other `app` command is hidden. */
    val SHORTCUTS = OPENS + PERSONAL_REMINDER

    /** The reminders sent to `POST /conversations/{id}/reminders` (#285): no message in the conversation. */
    val HIDDEN_REMINDERS = setOf(REMINDER, PERSONAL_REMINDER)

    /** The translations (`/traduire`, `/reecrire`): the AI answers 503 or 504 when it cannot translate. */
    val TRANSLATIONS = setOf(TRANSLATE, REWRITE)

    /** The reminders and the translations: a command only at the very start of the text (the delay or the language follows it). */
    private val START_ONLY = setOf(REMINDER, PERSONAL_REMINDER, REMINDER_FOR_ALL, TRANSLATE, REWRITE)

    /** The commands the app shows and knows: the server's, without the `app` ones it cannot handle. */
    fun shown(commands: List<SlashCommand>, shortcuts: Set<String> = SHORTCUTS): List<SlashCommand> =
        commands.filter { it.kind != SlashCommand.APP || it.name in shortcuts }

    /** An empty list (not loaded yet, an older server) falls back to [BUILT_IN]; the screens open in any case. */
    private fun known(commands: List<SlashCommand>): List<SlashCommand> {
        val list = shown(commands.ifEmpty { BUILT_IN })
        return list + BUILT_IN.filter { it.name in OPENS && list.none { c -> c.name == it.name } }
    }

    /**
     * The first command of [text] (#319): « / » and a known name or alias (any case) at the start or after white
     * space, then white space or the end; the reminders and the translations only at the very start. The canonical name comes back
     * (`/remind` gives `rappel`) with the text without the command (and the white space after it, or before it when
     * it ends the text), trimmed. null for an ordinary message (« /quiz », « /etc/hosts », « 10/11 »).
     */
    fun parse(text: String, commands: List<SlashCommand> = BUILT_IN): Pair<String, String>? {
        val known = known(commands)
        var from = 0
        while (from < text.length) {
            val slash = text.indexOf('/', from)
            if (slash < 0) return null
            from = slash + 1
            if (slash > 0 && !text[slash - 1].isWhitespace()) continue
            val end = (slash + 1 until text.length).firstOrNull { text[it].isWhitespace() } ?: text.length
            val typed = text.substring(slash + 1, end)
            if (typed.isEmpty()) continue
            val command = known.firstOrNull { c -> c.name.equals(typed, ignoreCase = true) || c.aliases.any { it.equals(typed, ignoreCase = true) } }
                ?: continue
            if (slash > 0 && command.name in START_ONLY) continue
            val before = text.substring(0, slash)
            val after = text.substring(end).trimStart()
            return command.name to (if (after.isEmpty()) before else before + after).trim()
        }
        return null
    }

    /** The « / » word the cursor ends: where its « / » is, and what follows it so far. */
    data class Query(val anchor: Int, val prefix: String)

    /** The word before [cursor] when it starts with « / » (at the start or after white space); null otherwise. */
    fun query(text: String, cursor: Int = text.length): Query? {
        if (cursor < 0 || cursor > text.length) return null
        val start = (cursor - 1 downTo 0).firstOrNull { text[it].isWhitespace() }?.plus(1) ?: 0
        if (start >= cursor || text[start] != '/') return null
        return Query(start, text.substring(start + 1, cursor))
    }

    /**
     * The rows offered for the « / » word at [cursor] (#319): the names starting with what follows « / » (never an
     * alias), in list order; after the start of the text, without the reminders and the translations. App shortcuts this app cannot
     * handle ([shortcuts]) are hidden.
     */
    fun menu(text: String, commands: List<SlashCommand>, cursor: Int = text.length, shortcuts: Set<String> = SHORTCUTS): List<SlashCommand> {
        val query = query(text, cursor) ?: return emptyList()
        return shown(commands, shortcuts).filter { command ->
            command.name.startsWith(query.prefix, ignoreCase = true) && (query.anchor == 0 || command.name !in START_ONLY)
        }
    }

    /** The field once a row is chosen: the « / » word at [cursor] becomes `/name `, the cursor after it. */
    data class Completion(val text: String, val cursor: Int)

    /** What choosing [command] writes for the « / » word at [cursor]; null when the cursor is on no such word. */
    fun complete(text: String, cursor: Int, command: SlashCommand): Completion? {
        val query = query(text, cursor) ?: return null
        // The rest of the word after the cursor goes too.
        val end = (cursor until text.length).firstOrNull { text[it].isWhitespace() } ?: text.length
        val rest = text.substring(end)
        // Already followed by white space: no second space, the cursor after the one there.
        val inserted = if (rest.firstOrNull()?.isWhitespace() == true) "/${command.name}" else "/${command.name} "
        return Completion(text.substring(0, query.anchor) + inserted + rest, query.anchor + command.name.length + 2)
    }

    /** The server's 400 message past 50 pending reminders, and the alert shown for it. */
    const val TOO_MANY_REMINDERS_SERVER = "too many pending reminders"
    const val TOO_MANY_REMINDERS = "Tu as déjà 50 rappels en attente."

    /** The server's 400 message for a language it does not know (`/traduire klingon …`). */
    const val UNKNOWN_LANGUAGE_SERVER = "unknown language"

    /** The alert shown for it, its example with the command typed ([command] is its name, never an alias). */
    fun unknownLanguage(command: String): String = "Langue inconnue. Exemple : /$command anglais <texte>"

    /** `/traduire` in reply: the quoted message has no text, or is already in that language (400). */
    const val NOTHING_TO_TRANSLATE = "Rien à traduire dans ce message"
    const val ALREADY_IN_LANGUAGE = "Ce message est déjà dans cette langue"

    /** The alert of a 503 (`ai_unavailable`) or 504 (`ai_timeout`) on `/traduire` or `/reecrire`. */
    const val TRANSLATION_UNAVAILABLE = "Traduction impossible pour l'instant, réessaie plus tard"

    /** Whether [text] starts with `/traduire` or `/reecrire` (or an alias): their AI errors get [TRANSLATION_UNAVAILABLE]. */
    fun isTranslation(text: String, commands: List<SlashCommand> = BUILT_IN): Boolean =
        parse(text, commands)?.first in TRANSLATIONS

    /**
     * The AI could not answer: 503 `ai_unavailable`, or any 504 (`ai_timeout`, or a proxy's, without a JSON body,
     * that cut the call). Only for a translation: retrying it would call the AI again on each flush.
     */
    fun isAiFailure(error: ApiError): Boolean =
        (error.status == 503 && error.code == "ai_unavailable") || error.status == 504

    /**
     * The alert of a refused translation, or null for any other refusal: [TRANSLATION_UNAVAILABLE] after the AI's
     * 503 or 504, [unknownLanguage] after the 400 `unknown language`. [command] is the translation's name.
     */
    fun translationRefusal(error: ApiError, command: String = TRANSLATE): String? = when {
        isAiFailure(error) -> TRANSLATION_UNAVAILABLE
        error is ApiError.Http && error.status == 400 && error.serverMessage == UNKNOWN_LANGUAGE_SERVER -> unknownLanguage(command)
        error is ApiError.Http && error.status == 400 && error.serverMessage.contains("nothing to translate") -> NOTHING_TO_TRANSLATE
        error is ApiError.Http && error.status == 400 && error.serverMessage.contains("already in") -> ALREADY_IN_LANGUAGE
        else -> null
    }

    /** The alert of a 400 on a command: « Commande incomplète : /rappel <délai> <texte> ». */
    fun usageError(command: SlashCommand): String =
        "Commande incomplète : /${command.name}" + if (command.usage.isEmpty()) "" else " ${command.usage}"
}
