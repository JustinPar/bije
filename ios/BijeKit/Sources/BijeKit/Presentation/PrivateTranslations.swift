import Foundation

/// « Traduire » a message for me alone (spec 2026-11-04-translate-command-design.md, « Traduction privée d'un message
/// reçu »): the menu's items, what the bubble shows, the errors' texts. Nothing is posted, nothing reaches the others.
public enum PrivateTranslations {
    /// Into the device's language.
    public static let translateTitle = "Traduire"
    /// Into a language of the server's list.
    public static let translateToTitle = "Traduire en…"
    public static let hideTitle = "Masquer la traduction"
    /// The SF Symbol of the three items.
    public static let systemImage = "translate"
    /// Under the bubble while the request runs.
    public static let pendingLine = "🌐 Traduction…"
    /// The title of the « Traduire en… » list.
    public static let languagesTitle = "Traduire en"

    /// A row of « Traduire en… »: the French name with a capital, « Anglais ».
    public static func languageTitle(_ language: TranslationLanguage) -> String {
        language.name.prefix(1).uppercased() + language.name.dropFirst()
    }

    // MARK: Errors

    /// 503 (`ai_unavailable`), 504 (`ai_timeout`, or a proxy that cut the wait).
    public static let unavailable = SlashCommands.translationUnavailable
    /// 400 `nothing to translate in this message`.
    public static let nothingToTranslate = SlashCommands.nothingToTranslate
    /// 400 `unknown language`.
    public static let unknownLanguage = "Langue inconnue"
    /// 404: a server older than the private translation.
    public static let notSupported = "Ton serveur ne propose pas encore la traduction. Réessaie après sa mise à jour."

    /// 400 `this message is already in <code>`: « Ce message est déjà en anglais », by the name of the list, or
    /// « … dans cette langue » when the code is not in it (or the list was never read).
    public static func alreadyIn(code: String?, languages: [TranslationLanguage]) -> String {
        guard let code, let language = languages.first(where: { $0.code == code }) else {
            return SlashCommands.alreadyInLanguage
        }
        return "Ce message est déjà en \(language.name)"
    }

    /// The text of the alert for a failed « Traduire » or « Traduire en… »; the bubble stays as it was.
    public static func errorMessage(for error: Error, languages: [TranslationLanguage]) -> String {
        guard let error = error as? APIError else { return UserFacingError.message(for: error) }
        if SlashCommands.isTranslationFailure(error) || error.status == 503 { return unavailable }
        if error.status == 404 { return notSupported }
        if case .http(400, _, let detail) = error {
            if detail.contains("nothing to translate") { return nothingToTranslate }
            if detail.contains("unknown language") { return unknownLanguage }
            if let range = detail.range(of: "already in") {
                let code = detail[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
                return alreadyIn(code: code.isEmpty ? nil : code, languages: languages)
            }
        }
        return UserFacingError.message(for: error)
    }

    // MARK: What can be translated

    /// The text the server would translate (`translatable` in `server/src/commands/translate.rs`): a text, a photo's
    /// or a file's caption, a done voice transcript; nil when there is none (spaces only included), and for a poll,
    /// a Bijou, a system line or a deleted message.
    public static func text(of message: MessageRecord) -> String? {
        guard !message.isDeleted else { return nil }
        let text: String
        switch message.kind {
        case "text", "image", "file": text = message.body
        case "voice": text = message.voice?.status == "done" ? message.voice?.transcript ?? "" : ""
        default: return nil
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text
    }

    /// « Traduire » and « Traduire en… » in the menu: a message of the server (my own too) with a text to translate.
    public static func canTranslate(_ row: MessageRow) -> Bool {
        row.acceptsReplies && text(of: row.message) != nil
    }

    // MARK: The bubble

    /// What the bubble shows in place of its text (the caption, the transcript): the translation, unless the
    /// original was asked back with « Voir l'original ».
    public static func shownText(_ row: MessageRow, showsOriginal: Bool) -> String? {
        guard let translation = row.privateTranslation, !row.message.isDeleted, !showsOriginal else { return nil }
        return translation.translatedText
    }

    /// The line under the bubble, like the `/traduire` mark (`MessageText.translationLine`): « 🌐 Traduit de
    /// l'anglais · Voir l'original », then « · Voir la traduction » once the original shows again in its place.
    public static func line(_ translation: PrivateTranslationRecord, showsOriginal: Bool) -> String {
        "\(translation.label) · \(toggle(showsOriginal: showsOriginal))"
    }

    /// The link of that line, also the bubble's accessibility action.
    public static func toggle(showsOriginal: Bool) -> String {
        showsOriginal ? "Voir la traduction" : MessageText.translationToggle(showsOriginal: false)
    }
}
