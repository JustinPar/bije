import Foundation
import GRDB

/// A message translated for me alone (« Traduire », spec 2026-11-04-translate-command-design.md, « Traduction privée »):
/// kept on this device only, never synced. Forgotten when the message is edited or deleted (`Store.upsertMessage`),
/// gone with its conversation and at logout (`wipeAll`).
public struct PrivateTranslationRecord: Codable, Equatable, Sendable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "privateTranslations"
    public var messageId: String
    /// The language asked (`to`).
    public var language: String
    /// The language detected (`from`), nil when not in the list.
    public var sourceLanguage: String?
    /// « 🌐 Traduit de l'anglais », from the server.
    public var label: String
    public var translatedText: String

    public init(_ dto: PrivateTranslationDTO) {
        messageId = dto.messageId
        language = dto.to
        sourceLanguage = dto.from
        label = dto.label
        translatedText = dto.text
    }

    public init(messageId: String, language: String, sourceLanguage: String?, label: String, translatedText: String) {
        self.messageId = messageId
        self.language = language
        self.sourceLanguage = sourceLanguage
        self.label = label
        self.translatedText = translatedText
    }
}

extension Store {
    /// The answer of `POST /messages/{id}/translation`, shown at once by the page's observation. Written only while
    /// the message is here and not deleted (an edit or a delete during the request forgot the old text already: the
    /// translation would show the old words). Throws `StoreError.wiped` (and writes nothing) when `generation` is
    /// given and no longer current.
    public func savePrivateTranslation(_ translation: PrivateTranslationDTO, original: String? = nil,
                                       generation: Int? = nil) throws {
        try writer.write { db in
            try checkGeneration(generation)
            guard let message = try MessageRecord.fetchOne(db, key: translation.messageId), !message.isDeleted else {
                return
            }
            if let original, PrivateTranslations.text(of: message) != original { return }
            try PrivateTranslationRecord(translation).save(db)
        }
    }

    /// « Masquer la traduction »: the bubble is the message again.
    public func removePrivateTranslation(messageId: String, generation: Int? = nil) throws {
        try writer.write { db in
            try checkGeneration(generation)
            _ = try PrivateTranslationRecord.deleteOne(db, key: messageId)
        }
    }

    public func privateTranslation(messageId: String) throws -> PrivateTranslationRecord? {
        try reader.read { db in try PrivateTranslationRecord.fetchOne(db, key: messageId) }
    }

    /// Inside `upsertMessage`: the stored message `known` (nil when new here) becomes `dto`. Its translation goes when
    /// the text changed (an edit: `body` or `edited_at`) or the message is deleted; a message new here has none to
    /// keep (one left from a `sync_reset` may be of an older text).
    static func forgetPrivateTranslationIfChanged(_ db: Database, known: MessageRecord?, now dto: MessageDTO) throws {
        if let known, dto.deletedAt == nil, known.body == dto.body,
           !Self.editChanged(known.editedAt, dto.editedAt) { return }
        _ = try PrivateTranslationRecord.deleteOne(db, key: dto.id)
    }

    /// The database keeps dates to the millisecond, the server writes microseconds: the same edit reads back a
    /// fraction of a millisecond apart.
    static func editChanged(_ stored: Date?, _ received: Date?) -> Bool {
        switch (stored, received) {
        case (nil, nil): return false
        case let (stored?, received?): return abs(stored.timeIntervalSince(received)) >= 0.002
        default: return true
        }
    }
}

extension Queries {
    /// The private translations among `messageIds`, by message id (`messagePage`).
    static func privateTranslations(_ db: Database, among messageIds: [String]) throws -> [String: PrivateTranslationRecord] {
        guard !messageIds.isEmpty else { return [:] }
        let records = try PrivateTranslationRecord.filter(keys: messageIds).fetchAll(db)
        return Dictionary(records.map { ($0.messageId, $0) }, uniquingKeysWith: { first, _ in first })
    }
}
