import GRDB
import XCTest
@testable import BijeKit

final class SchemaMigrationTests: XCTestCase {
    /// Old apps ignored `king_user_id` events; once updated they must not resume incrementally
    /// past them, or `kingUserId` stays NULL until the king changes again.
    func testKingMigrationClearsCursorSoNextSyncIsASnapshot() throws {
        let queue = try DatabaseQueue()
        try Schema.migrator.migrate(queue, upTo: "v4-quick-reactions")
        try queue.write { db in
            try MetaRecord(key: MetaKey.cursor.rawValue, value: "123").save(db)
            try MetaRecord(key: MetaKey.meUserId.rawValue, value: "me").save(db)
        }
        try Schema.migrator.migrate(queue)
        let store = try Store(writer: queue)
        XCTAssertEqual(try store.cursor(), 0)
        XCTAssertEqual(try store.meta(.meUserId), "me")
        try queue.read { db in
            let columns = try db.columns(in: "conversations").map(\.name)
            XCTAssertTrue(columns.contains("kingUserId"))
        }
    }

    /// Servers already hold descriptions older apps ignored: the update must resync from scratch.
    func testGroupAboutMigrationAddsColumnsAndClearsCursor() throws {
        let queue = try DatabaseQueue()
        try Schema.migrator.migrate(queue, upTo: "v6-deleted-users")
        try queue.write { db in try MetaRecord(key: MetaKey.cursor.rawValue, value: "123").save(db) }
        try Schema.migrator.migrate(queue)
        XCTAssertEqual(try Store(writer: queue).cursor(), 0)
        try queue.read { db in
            let columns = try db.columns(in: "conversations").map(\.name)
            XCTAssertTrue(columns.contains("description"))
            XCTAssertTrue(columns.contains("aiInstructions"))
        }
    }

    /// Voice messages may already be on the server: an updated app must resync them with their voice data.
    func testVoiceMigrationAddsColumnAndClearsCursor() throws {
        let queue = try DatabaseQueue()
        try Schema.migrator.migrate(queue, upTo: "v7-group-about")
        try queue.write { db in try MetaRecord(key: MetaKey.cursor.rawValue, value: "123").save(db) }
        try Schema.migrator.migrate(queue)
        XCTAssertEqual(try Store(writer: queue).cursor(), 0)
        try queue.read { db in
            XCTAssertTrue(try db.columns(in: "messages").map(\.name).contains("voice"))
        }
    }

    /// Previews attached before the update arrived as ignored fields: resync from scratch.
    func testLinkPreviewMigrationAddsColumnAndClearsCursor() throws {
        let queue = try DatabaseQueue()
        try Schema.migrator.migrate(queue, upTo: "v8-voice")
        try queue.write { db in try MetaRecord(key: MetaKey.cursor.rawValue, value: "123").save(db) }
        try Schema.migrator.migrate(queue)
        XCTAssertEqual(try Store(writer: queue).cursor(), 0)
        try queue.read { db in
            XCTAssertTrue(try db.columns(in: "messages").map(\.name).contains("linkPreview"))
        }
    }

    /// Groups made public before the update (#15): existing rows read private until the snapshot resync.
    func testVisibilityMigrationDefaultsToPrivateAndClearsCursor() throws {
        let queue = try DatabaseQueue()
        try Schema.migrator.migrate(queue, upTo: "v10-group-owner")
        try queue.write { db in
            try MetaRecord(key: MetaKey.cursor.rawValue, value: "123").save(db)
            try db.execute(sql: """
                INSERT INTO conversations (id, kind, title, lastSeq, createdAt) VALUES ('g', 'group', 'F', 0, '2026-09-28 10:00:00')
                """)
        }
        try Schema.migrator.migrate(queue)
        XCTAssertEqual(try Store(writer: queue).cursor(), 0)
        try queue.read { db in
            XCTAssertEqual(try ConversationRecord.fetchOne(db, key: "g")?.visibility, "private")
        }
    }

    /// Every group already has an owner and a role for new members on the server: resync from scratch.
    func testGroupOwnerMigrationAddsColumnsAndClearsCursor() throws {
        let queue = try DatabaseQueue()
        try Schema.migrator.migrate(queue, upTo: "v9-link-preview")
        try queue.write { db in try MetaRecord(key: MetaKey.cursor.rawValue, value: "123").save(db) }
        try Schema.migrator.migrate(queue)
        XCTAssertEqual(try Store(writer: queue).cursor(), 0)
        try queue.read { db in
            let columns = try db.columns(in: "conversations").map(\.name)
            XCTAssertTrue(columns.contains("ownerUserId"))
            XCTAssertTrue(columns.contains("newMemberRole"))
        }
    }

    /// Folders were removed (#155): their tables and flag go, the cursor and the rest stay.
    func testDropFoldersMigrationRemovesTheTablesAndTheFlag() throws {
        let queue = try DatabaseQueue()
        try Schema.migrator.migrate(queue, upTo: "v12-file")
        try queue.write { db in
            try db.execute(sql: "INSERT INTO folders (id, name, createdAt) VALUES ('f', 'Vacances', '2026-10-01')")
            try db.execute(sql: "INSERT INTO folderItems (conversationId, folderId) VALUES ('c', 'f')")
            try MetaRecord(key: "foldersSupported", value: "1").save(db)
            try MetaRecord(key: MetaKey.cursor.rawValue, value: "123").save(db)
        }
        try Schema.migrator.migrate(queue, upTo: "v13-drop-folders")   // v14 then clears the cursor
        try queue.read { db in
            XCTAssertEqual(try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = ?",
                                               arguments: [MetaKey.cursor.rawValue]), "123")
            XCTAssertFalse(try db.tableExists("folders"))
            XCTAssertFalse(try db.tableExists("folderItems"))
            XCTAssertNil(try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = 'foldersSupported'"))
        }
    }

    /// « Marquer comme non lu »: members start unmarked; marks set elsewhere come back with the snapshot.
    func testMarkedUnreadMigrationAddsTheColumnAndClearsCursor() throws {
        let queue = try DatabaseQueue()
        try Schema.migrator.migrate(queue, upTo: "v13-drop-folders")
        try queue.write { db in try MetaRecord(key: MetaKey.cursor.rawValue, value: "123").save(db) }
        try Schema.migrator.migrate(queue)
        XCTAssertEqual(try Store(writer: queue).cursor(), 0)
        try queue.read { db in
            XCTAssertTrue(try db.columns(in: "members").map(\.name).contains("markedUnread"))
        }
    }

    /// Groups whose memory is already on: the updated app must resync from scratch to show it.
    func testAiMemoryMigrationAddsTheColumnAndClearsCursor() throws {
        let queue = try DatabaseQueue()
        try Schema.migrator.migrate(queue, upTo: "v14-marked-unread")
        try queue.write { db in try MetaRecord(key: MetaKey.cursor.rawValue, value: "123").save(db) }
        try Schema.migrator.migrate(queue)
        XCTAssertEqual(try Store(writer: queue).cursor(), 0)
        try queue.read { db in
            XCTAssertTrue(try db.columns(in: "conversations").map(\.name).contains("aiMemoryEnabled"))
        }
    }

    /// GIFs received by an older app have no `image`: the updated app resyncs from scratch.
    func testGifMigrationAddsTheColumnsAndClearsCursor() throws {
        let queue = try DatabaseQueue()
        try Schema.migrator.migrate(queue, upTo: "v15-ai-memory")
        try queue.write { db in
            try MetaRecord(key: MetaKey.cursor.rawValue, value: "123").save(db)
            try db.execute(sql: """
                INSERT INTO messages (id, conversationId, seq, authorId, kind, body, createdAt, status, localOrder)
                VALUES ('m1', 'c', 1, 'u', 'image', '', '2026-10-01 10:00:00', 'sent', 0)
                """)
            try db.execute(sql: """
                INSERT INTO outbox (clientId, conversationId, kind, imageData, localOrder)
                VALUES ('k1', 'c', 'image', x'FFD8FFD9', 1)
                """)
        }
        try Schema.migrator.migrate(queue)
        XCTAssertEqual(try Store(writer: queue).cursor(), 0)
        try queue.read { db in
            XCTAssertTrue(try db.columns(in: "messages").map(\.name).contains("image"))
            XCTAssertTrue(try db.columns(in: "outbox").map(\.name).contains("gifId"))
            let message = try XCTUnwrap(MessageRecord.fetchOne(db, key: "m1"))
            XCTAssertNil(message.image)
            let queued = try XCTUnwrap(OutboxRecord.fetchOne(db, key: "k1"))
            XCTAssertNil(queued.gifId)
            XCTAssertEqual(queued.imageData, Data([0xFF, 0xD8, 0xFF, 0xD9]))
        }
    }

    /// « Déjà enregistrée » (2026-10-20) is this device's own: a new empty table, no resync (the cursor stays).
    func testSavedMediaMigrationAddsTheTableAndKeepsTheCursor() throws {
        let queue = try DatabaseQueue()
        // Up to the migration before it (v19 drops the cursor on its own).
        try Schema.migrator.migrate(queue, upTo: "v19-agents-blocked")
        try queue.write { db in try MetaRecord(key: MetaKey.cursor.rawValue, value: "123").save(db) }
        // Up to it only: v23-bijoux, after it, drops the cursor.
        try Schema.migrator.migrate(queue, upTo: "v22-saved-media")
        try queue.read { db in
            XCTAssertEqual(try MetaRecord.fetchOne(db, key: MetaKey.cursor.rawValue)?.value, "123")
            XCTAssertTrue(try db.tableExists("saved_media"))
            XCTAssertEqual(try db.columns(in: "saved_media").map(\.name), ["media_id", "saved_at"])
        }
        let store = try Store(writer: queue)
        XCTAssertFalse(try store.isSaved(mediaId: "p1"))
        try store.markSaved(mediaId: "p1")
        XCTAssertTrue(try store.isSaved(mediaId: "p1"))
    }

    /// Bijou cards and discussions received by an older app have no Bijou data: the updated app resyncs from scratch.
    func testBijouxMigrationAddsTheTableAndColumnsAndClearsCursor() throws {
        let queue = try DatabaseQueue()
        try Schema.migrator.migrate(queue, upTo: "v22-saved-media")
        try queue.write { db in try MetaRecord(key: MetaKey.cursor.rawValue, value: "123").save(db) }
        try Schema.migrator.migrate(queue)
        XCTAssertEqual(try Store(writer: queue).cursor(), 0)
        try queue.read { db in
            XCTAssertTrue(try db.tableExists("bijoux"))
            XCTAssertEqual(Set(try db.columns(in: "bijoux").map(\.name)), ["id", "json", "startsAt"])
            XCTAssertTrue(try db.columns(in: "messages").map(\.name).contains("bijou"))
            XCTAssertTrue(try db.columns(in: "conversations").map(\.name).contains("bijouId"))
        }
    }

    /// Group emojis chosen on another app before the update (2026-10-30): existing groups read none until the
    /// snapshot resync brings them.
    func testAvatarEmojiMigrationAddsTheColumnAndClearsCursor() throws {
        let queue = try DatabaseQueue()
        try Schema.migrator.migrate(queue, upTo: "v26-remind-at")
        try queue.write { db in
            try MetaRecord(key: MetaKey.cursor.rawValue, value: "123").save(db)
            try db.execute(sql: """
                INSERT INTO conversations (id, kind, title, lastSeq, createdAt) VALUES ('g', 'group', 'F', 0, '2026-09-28 10:00:00')
                """)
        }
        try Schema.migrator.migrate(queue)
        XCTAssertEqual(try Store(writer: queue).cursor(), 0)
        try queue.read { db in
            XCTAssertTrue(try db.columns(in: "conversations").map(\.name).contains("avatarEmoji"))
            XCTAssertNil(try ConversationRecord.fetchOne(db, key: "g")?.avatarEmoji)
        }
    }

    /// Messages translated by `/traduire` before the update (2026-11-04): the resync brings their `translation`.
    func testTranslationMigrationAddsTheColumnAndClearsCursor() throws {
        let queue = try DatabaseQueue()
        try Schema.migrator.migrate(queue, upTo: "v27-avatar-emoji")
        try queue.write { db in try MetaRecord(key: MetaKey.cursor.rawValue, value: "123").save(db) }
        try Schema.migrator.migrate(queue)
        XCTAssertEqual(try Store(writer: queue).cursor(), 0)
        try queue.read { db in
            XCTAssertTrue(try db.columns(in: "messages").map(\.name).contains("translation"))
        }
    }

    /// « Traduire » (2026-11-07) is this device's own: a new empty table, no resync (the cursor stays).
    func testPrivateTranslationsMigrationAddsTheTableAndKeepsTheCursor() throws {
        let queue = try DatabaseQueue()
        try Schema.migrator.migrate(queue, upTo: "v29-video")
        try queue.write { db in try MetaRecord(key: MetaKey.cursor.rawValue, value: "123").save(db) }
        try Schema.migrator.migrate(queue, upTo: "v30-private-translations")
        try queue.read { db in
            XCTAssertEqual(try MetaRecord.fetchOne(db, key: MetaKey.cursor.rawValue)?.value, "123")
            XCTAssertTrue(try db.tableExists("privateTranslations"))
            XCTAssertEqual(Set(try db.columns(in: "privateTranslations").map(\.name)),
                           ["messageId", "language", "sourceLanguage", "label", "translatedText"])
            XCTAssertEqual(try PrivateTranslationRecord.fetchCount(db), 0)
        }
        try queue.write { db in
            try PrivateTranslationRecord(messageId: "m1", language: "fr", sourceLanguage: nil, label: "🌐 Traduit",
                                         translatedText: "Salut").save(db)
        }
        let store = try Store(writer: queue)
        XCTAssertEqual(try store.cursor(), 123)
        XCTAssertEqual(try store.privateTranslation(messageId: "m1")?.translatedText, "Salut")
    }
}
