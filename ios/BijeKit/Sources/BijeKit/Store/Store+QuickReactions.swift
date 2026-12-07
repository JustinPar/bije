import Foundation
import GRDB

extension Store {
    /// `GET /quick-reactions` answer: replaces my mirrored lists and records that the server has them.
    /// Throws `StoreError.wiped` (and writes nothing) when `generation` is given and no longer current.
    public func replaceQuickReactionPrefs(_ response: QuickReactionsResponse, generation: Int? = nil) throws {
        try writer.write { db in
            try checkGeneration(generation)
            try Self.writeQuickReactionPrefs(db, response)
            try Self.setMeta(db, .quickReactionsSupported, "1")
        }
    }

    /// The server has no quick-reaction routes (an older release): forget my lists and hide the
    /// settings. The menus show the built-in emojis.
    public func markQuickReactionsUnsupported(generation: Int? = nil) throws {
        try writer.write { db in
            try checkGeneration(generation)
            try Self.setMeta(db, .quickReactionPrefs, nil)
            try Self.setMeta(db, .quickReactionsSupported, nil)
        }
    }

    /// Puts my lists back as they were before an edit the server refused.
    public func restoreQuickReactionPrefs(_ prefs: QuickReactionsResponse, generation: Int? = nil) throws {
        try writer.write { db in
            try checkGeneration(generation)
            try Self.writeQuickReactionPrefs(db, prefs)
        }
    }

    /// Writes one of my own lists at once, without waiting for the sync that confirms it.
    /// `scope` is `.mine` or `.mineIn`; the group's list lives in the conversation row.
    public func setQuickReactionPref(_ emojis: [String]?, scope: QuickReactions.Scope, generation: Int? = nil) throws {
        try writer.write { db in
            try checkGeneration(generation)
            var prefs = try Queries.quickReactionPrefs(db)
            switch scope {
            case .mine:
                prefs.global = emojis
            case .mineIn(let conversationId):
                prefs.conversations.removeAll { $0.conversationId == conversationId }
                if let emojis { prefs.conversations.append(ConversationQuickReactionsDTO(conversationId: conversationId, emojis: emojis)) }
            case .group:
                return
            }
            try Self.writeQuickReactionPrefs(db, prefs)
        }
    }

    private static func writeQuickReactionPrefs(_ db: Database, _ prefs: QuickReactionsResponse) throws {
        let data = try BijeJSON.encoder().encode(prefs)
        try setMeta(db, .quickReactionPrefs, String(decoding: data, as: UTF8.self))
    }
}
