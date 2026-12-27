import Foundation
import GRDB

extension Store {
    /// `GET /settings` answer (or `PATCH /settings`'s): replaces my mirrored settings and records
    /// that the server has them.
    /// Throws `StoreError.wiped` (and writes nothing) when `generation` is given and no longer current.
    public func replaceSettings(_ settings: SettingsDTO, generation: Int? = nil) throws {
        try writer.write { db in
            try checkGeneration(generation)
            try Self.writeSettings(db, settings)
            try Self.setMeta(db, .settingsSupported, "1")
        }
    }

    /// The server has no settings route (an older release): forget them and hide their switches.
    /// The defaults apply.
    public func markSettingsUnsupported(generation: Int? = nil) throws {
        try writer.write { db in
            try checkGeneration(generation)
            try Self.setMeta(db, .settings, nil)
            try Self.setMeta(db, .settingsSupported, nil)
        }
    }

    /// Puts my settings back as they were before a change the server refused.
    public func restoreSettings(_ settings: SettingsDTO, generation: Int? = nil) throws {
        try writer.write { db in
            try checkGeneration(generation)
            try Self.writeSettings(db, settings)
        }
    }

    /// Makes a change at once, without waiting for the server's answer.
    public func setSettings(_ change: UpdateSettingsRequest, generation: Int? = nil) throws {
        try writer.write { db in
            try checkGeneration(generation)
            try Self.writeSettings(db, change.applied(to: try Queries.settings(db)))
        }
    }

    /// Makes a change to my choice for one conversation at once, without waiting for the server's answer.
    public func setConversationSettings(_ change: ConversationSettingsRequest, conversationId: String,
                                        generation: Int? = nil) throws {
        try writer.write { db in
            try checkGeneration(generation)
            try Self.writeSettings(db, change.applied(to: try Queries.settings(db), conversationId: conversationId))
        }
    }

    /// My « Enregistrer les photos reçues » choice for one conversation (nil: the account's), at once, without
    /// waiting for the server (its answer is a 204; `settings.changed` brings the settings back).
    public func setAutoSavePhotos(_ value: Bool?, conversationId: String, generation: Int? = nil) throws {
        try writer.write { db in
            try checkGeneration(generation)
            try Self.writeSettings(db, try Queries.settings(db).settingAutoSavePhotos(value, in: conversationId))
        }
    }

    /// Blocks (or unblocks) `userId` in my settings at once, without waiting for the server (its answer is a 204;
    /// `settings.changed` brings the settings back).
    public func setBlocked(_ userId: String, _ blocked: Bool, generation: Int? = nil) throws {
        try writer.write { db in
            try checkGeneration(generation)
            try Self.writeSettings(db, try Queries.settings(db).settingBlocked(userId, blocked))
        }
    }

    /// The terms of use accepted (#3), at once: the blocking sheet goes without waiting for `settings.changed`.
    public func setTermsAccepted(generation: Int? = nil) throws {
        try writer.write { db in
            try checkGeneration(generation)
            var settings = try Queries.settings(db)
            settings.termsAccepted = true
            try Self.writeSettings(db, settings)
        }
    }

    private static func writeSettings(_ db: Database, _ settings: SettingsDTO) throws {
        let data = try BijeJSON.encoder().encode(settings)
        try setMeta(db, .settings, String(decoding: data, as: UTF8.self))
    }
}
