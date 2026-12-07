import Foundation

/// The « / » commands of the composer (#267, docs/superpowers/specs/2026-10-21-slash-commands-design.md, « Suite »
/// for #285 and #319). The list comes from `GET /commands`; the server runs its own commands, the app opens its
/// shortcuts and sends `/rappel` and `/rappelperso` to `POST /conversations/{id}/reminders`. Shared cases:
/// `contract/cases/commands.json` (`parse`, `menu`), replayed by the server and every client.
public enum SlashCommands {
    /// The shortcuts this app knows how to open; any other `app` command of the list is hidden.
    public static let appShortcuts: Set<String> = ["sondage", "bijou", "rappelperso"]
    /// Sent to `POST /conversations/{id}/reminders` instead of as a message (#285): nothing shows in the conversation.
    public static let reminderRoutes: Set<String> = ["rappel", "rappelperso"]
    /// The translations (docs/superpowers/specs/2026-11-04-translate-command-design.md): sent as a message, the
    /// server asks the AI before storing it.
    public static let translations: Set<String> = ["traduire", "reecrire"]
    /// The reminders and the translations: recognized at the very start of the text only, and offered there only
    /// (#319; the language must follow the command).
    public static let startOnly: Set<String> = ["rappel", "rappelperso", "rappelatous", "traduire", "reecrire"]
    /// The commands known without a list from the server, in menu order: what `parse` recognizes by default.
    public static let knownNames = ["qui", "rappel", "rappelperso", "rappelatous", "traduire", "reecrire", "sondage",
                                    "bijou"]
    /// Their other names (alias → name), accepted like the name and never offered in the menu.
    public static let knownAliases = ["remind": "rappel", "translate": "traduire", "réécrire": "reecrire",
                                      "rewrite": "reecrire"]

    /// The first command of a text: `/` at the start or after a blank, a known name or alias (any case), then a
    /// blank or the end; the reminders at the very start only. Gives the name (an alias gives its command's) and the
    /// argument: the text without the command and the blanks after it (before it when it ends the text), trimmed.
    /// Anything else (`/quiz`, `/etc/hosts`, `10/11`, `salut/qui`) is an ordinary message.
    public static func parse(_ text: String, names: [String] = knownNames,
                             aliases: [String: String] = knownAliases) -> (name: String, arg: String)? {
        let chars = Array(text)
        for slash in chars.indices where chars[slash] == "/" && (slash == 0 || chars[slash - 1].isWhitespace) {
            var end = slash + 1
            while end < chars.count, !chars[end].isWhitespace { end += 1 }
            let typed = String(chars[(slash + 1)..<end]).lowercased()
            guard !typed.isEmpty, let name = names.contains(typed) ? typed : aliases[typed],
                  slash == 0 || !startOnly.contains(name) else { continue }
            var before = slash
            var after = end
            if end < chars.count {
                while after < chars.count, chars[after].isWhitespace { after += 1 }
            } else {
                while before > 0, chars[before - 1].isWhitespace { before -= 1 }
            }
            let arg = String(chars[..<before]) + String(chars[after...])
            return (name, arg.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }

    /// `parse` with the names and aliases of a list.
    public static func parse(_ text: String, commands: [SlashCommand]) -> (name: String, arg: String)? {
        var aliases: [String: String] = [:]
        for command in commands {
            for alias in command.aliases { aliases[alias.lowercased()] = command.name.lowercased() }
        }
        return parse(text, names: commands.map { $0.name.lowercased() }, aliases: aliases)
    }

    /// The word being typed, at the end of the text (like « @ »), when it starts with `/` (the text's start or after a
    /// blank): what follows the `/`, and whether the word starts the text. Nil once a blank follows it.
    public static func query(in text: String) -> (query: String, atStart: Bool)? {
        let wordStart = text.lastIndex(where: \.isWhitespace).map { text.index(after: $0) } ?? text.startIndex
        let word = text[wordStart...]
        guard word.hasPrefix("/") else { return nil }
        return (String(word.dropFirst()), wordStart == text.startIndex)
    }

    /// The menu for the composer's text: the names starting with what follows the `/` of the word being typed (any
    /// case, never an alias), in list order; past the start of the text, without the reminders.
    public static func menu(_ text: String, commands: [SlashCommand]) -> [SlashCommand] {
        guard let found = query(in: text) else { return [] }
        let typed = found.query.lowercased()
        return commands.filter { command in
            let name = command.name.lowercased()
            return name.hasPrefix(typed) && (found.atStart || !startOnly.contains(name))
        }
    }

    /// The list as the menu shows it: server commands, and the shortcuts this app can open.
    public static func shown(_ commands: [SlashCommand]) -> [SlashCommand] {
        commands.filter { $0.kind == "server" || ($0.kind == "app" && appShortcuts.contains($0.name)) }
    }

    /// The server refused a reminder past the 50 pending ones (the three kinds together).
    public static let tooManyReminders = "Tu as déjà 50 rappels en attente."
    /// `/rappel` and `/rappelperso` need the server: no outbox for them.
    public static let reminderOffline = "Rappel impossible hors ligne."

    /// Choosing a row replaces the word being typed with `/name ` (with the space), which closes the menu.
    public static func complete(_ text: String, with command: SlashCommand) -> String {
        guard let found = query(in: text) else { return text }
        return String(text.dropLast(found.query.count + 1)) + "/\(command.name) "
    }

    /// The text sent was refused (400 `bad_request`) and is a command of the list: « Commande incomplète : /rappel
    /// <délai> <texte> » (for `/remind` too, its alias). Nil for any other text (an ordinary refusal).
    public static func usageError(for text: String, commands: [SlashCommand]) -> String? {
        guard let parsed = parse(text, commands: commands),
              let command = commands.first(where: { $0.name.lowercased() == parsed.name }) else { return nil }
        let usage = command.usage.isEmpty ? "" : " \(command.usage)"
        return "Commande incomplète\u{00A0}: /\(command.name)\(usage)"
    }

    /// A translation the AI could not make, for good: 503 `ai_unavailable`, 504 `ai_timeout`, or any 504 (a proxy
    /// that cuts the wait answers without the JSON body): resending would call the AI again each time.
    public static func isTranslationFailure(_ error: APIError) -> Bool {
        error.isAiUnavailable || error.status == 504
    }

    /// `/traduire` or `/reecrire` (or an alias) starts the text: the server translates it with the AI.
    public static func isTranslation(_ text: String, commands: [SlashCommand] = []) -> Bool {
        let parsed = commands.isEmpty ? parse(text) : parse(text, commands: commands)
        return parsed.map { translations.contains($0.name) } ?? false
    }

    /// The AI could not translate (503 `ai_unavailable`, any 504): the text stays in the field.
    public static let translationUnavailable = "Traduction impossible pour l'instant, réessaie plus tard"
    /// The word after `/traduire` or `/reecrire` (named as typed, an alias by its command) is no language of the list
    /// (400 `unknown language`).
    public static func unknownLanguage(command: String) -> String {
        "Langue inconnue. Exemple\u{00A0}: /\(command) anglais <texte>"
    }
    /// `/traduire` in reply to a message with no text (a photo without caption, a poll…).
    public static let nothingToTranslate = "Rien à traduire dans ce message"
    /// `/traduire` in reply to a message already in that language.
    public static let alreadyInLanguage = "Ce message est déjà dans cette langue"

    /// Why a text sent as a message was refused, when it is a command whose text goes back into the field: a
    /// translation the AI could not make (503, 504), or a command of the list refused (400): « Langue inconnue… »,
    /// the reminder limit, or « Commande incomplète : /traduire <langue> [texte] ». Nil for any other refusal.
    public static func refusal(for text: String, error: APIError, commands: [SlashCommand]) -> String? {
        // The known names too: the outbox, which has no list, failed it as a translation.
        let translation = isTranslation(text) || isTranslation(text, commands: commands)
        if translation, isTranslationFailure(error) { return translationUnavailable }
        guard case .http(400, _, let detail) = error else { return nil }
        if translation {
            if detail.contains("unknown language") {
                let typed = parse(text, commands: commands) ?? parse(text)
                return unknownLanguage(command: typed?.name ?? "traduire")
            }
            if detail.contains("nothing to translate") { return nothingToTranslate }
            if detail.contains("already in") { return alreadyInLanguage }
        }
        guard let usage = usageError(for: text, commands: commands) else { return nil }
        return detail.contains("too many pending reminders") ? tooManyReminders : usage
    }

    /// Why `POST /conversations/{id}/reminders` failed, for the alert; the text stays in the field. 400: the limit, or
    /// « Commande incomplète : /rappel <quand> <texte> »; no answer: offline.
    public static func reminderError(_ error: Error, text: String, commands: [SlashCommand]) -> String {
        guard let apiError = error as? APIError else { return UserFacingError.message(for: error) }
        switch apiError {
        case .http(400, _, let detail):
            if detail.contains("too many pending reminders") { return tooManyReminders }
            if let usage = usageError(for: text, commands: commands) { return usage }
            return "Commande incomplète\u{00A0}: /\(parse(text)?.name ?? "rappel")"
        case .transport:
            return reminderOffline
        default:
            return UserFacingError.message(for: error)
        }
    }

    /// The discreet confirmation once a reminder is set: « ⏰ Rappel programmé pour le 27 octobre à 8 h 00 ».
    public static func reminderScheduled(_ dueAt: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        "⏰ Rappel programmé pour \(DateLabels.due(dueAt, now: now, calendar: calendar))"
    }

    /// « Mes rappels »: who the reminder is for.
    public static func reminderKindLabel(_ kind: String) -> String {
        switch kind {
        case "shared": "Pour la conversation"
        case "personal": "Pour toi seul"
        case "quoted": "Message cité"
        default: ""
        }
    }
}
