import Foundation
import Observation

/// « Traduire » (spec 2026-11-04-translate-command-design.md, « Traduction privée »): the messages whose translation is
/// on its way (« 🌐 Traduction… » under their bubble), and the server's languages once read, for the session.
@MainActor
@Observable
public final class PrivateTranslationState {
    /// Message ids with a request running.
    public internal(set) var translating: Set<String> = []
    /// `GET /translation/languages`, in the list's order; empty until read.
    public internal(set) var languages: [TranslationLanguage] = []

    public init() {}

    public func isTranslating(_ messageId: String) -> Bool { translating.contains(messageId) }

    /// The list as read, without asking the server: the app's UI-test fixtures.
    public func use(_ languages: [TranslationLanguage]) {
        self.languages = languages
    }
}

extension LiveSession {
    /// « Traduire » (`language` nil: the device's language) or « Traduire en… » (a code of the list): the message
    /// translated for me alone, kept on this device; nothing is posted. One request per message at a time. Online
    /// only (`APIError.transport` offline); its errors read with `PrivateTranslations.errorMessage`. A logout during
    /// the request writes nothing.
    public func translate(messageId: String, into language: String?) async throws {
        guard !translations.translating.contains(messageId) else { return }
        guard !connectivity.isOffline else { throw APIError.transport(.notConnectedToInternet) }
        let original = try await store.reader.read { db in
            try MessageRecord.fetchOne(db, key: messageId).flatMap(PrivateTranslations.text(of:))
        }
        translations.translating.insert(messageId)
        defer { translations.translating.remove(messageId) }
        let translation: PrivateTranslationDTO
        do {
            translation = try await api.translateMessage(id: messageId, lang: language,
                                                         locale: SendMessageRequest.deviceLocale)
        } catch let error as APIError where error.status == 400 && error.isAlreadyInLanguage {
            // « Ce message est déjà en anglais »: the name comes from the list, read now if it never was.
            _ = try? await translationLanguages()
            throw error
        }
        guard !stopped else { return }
        do {
            try store.savePrivateTranslation(translation, original: original, generation: generation)
        } catch StoreError.wiped {
            return
        }
    }

    /// « Masquer la traduction »: the bubble shows the message again.
    public func hideTranslation(messageId: String) {
        do {
            try store.removePrivateTranslation(messageId: messageId, generation: generation)
        } catch {
            Log.store.error("translation not removed: \(String(describing: error))")
        }
    }

    /// « Traduire en… »'s list: read once per session, then from memory. 404 from a server older than it.
    public func translationLanguages() async throws -> [TranslationLanguage] {
        if !translations.languages.isEmpty { return translations.languages }
        let languages = try await api.translationLanguages()
        if !stopped { translations.languages = languages }
        return languages
    }
}

extension APIError {
    /// 400 `this message is already in <code>` (a translation into the language the message is in).
    var isAlreadyInLanguage: Bool {
        guard case .http(400, _, let message) = self else { return false }
        return message.contains("already in")
    }
}
