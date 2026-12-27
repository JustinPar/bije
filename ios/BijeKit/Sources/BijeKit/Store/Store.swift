import Foundation
import GRDB
import os

public enum StoreError: Error, Equatable {
    /// The store was wiped (logout, revoked session) after the writer captured its generation:
    /// a sync still in flight from the old session must not write.
    case wiped
}

/// The local cache. The UI reads only from here (through `ValueObservation` on `reader`);
/// SyncEngine and Outbox are the only writers of server data.
public final class Store: Sendable {
    public let writer: any DatabaseWriter
    public var reader: any DatabaseReader { writer }
    /// Files waiting in the outbox, one per client id (`enqueueFile`): up to 25 MB each, kept out of the database.
    public let outboxFiles: URL
    private let generationLock = OSAllocatedUnfairLock(initialState: 0)

    /// Incremented by `wipeAll()` inside its write transaction. A writer that captured it earlier
    /// passes it back to its writes, which then throw `StoreError.wiped` instead of writing.
    public var generation: Int { generationLock.withLock { $0 } }

    /// Call at the start of a write transaction: writes are serialized, so a matching generation
    /// here means no wipe happened since `expected` was captured, nor can one until this commits.
    func checkGeneration(_ expected: Int?) throws {
        guard let expected else { return }
        guard generation == expected else { throw StoreError.wiped }
    }

    /// `outboxFiles`: nil gives a folder of its own in the temporary directory (in-memory stores, tests).
    public init(writer: any DatabaseWriter, outboxFiles: URL? = nil) throws {
        self.writer = writer
        self.outboxFiles = outboxFiles ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("bije-outbox-\(UUID().uuidString.lowercased())", isDirectory: true)
        try Schema.migrator.migrate(writer)
    }

    public static func inMemory() throws -> Store {
        try Store(writer: DatabaseQueue(configuration: configuration))
    }

    /// Every connection overwrites what it deletes with zeros (#306): a wiped message does not stay readable in
    /// the file's free pages. Apple's SQLite defaults to `FAST`, which leaves some of it. `journal_size_limit = 0`
    /// cuts the WAL to zero bytes each time SQLite restarts it after a complete checkpoint, so its old frames do not
    /// linger even when the compaction after a wipe could not run.
    static var configuration: Configuration {
        var configuration = Configuration()
        configuration.prepareDatabase { db in
            try db.execute(sql: "PRAGMA secure_delete = ON")
            try db.execute(sql: "PRAGMA journal_size_limit = 0")
        }
        return configuration
    }

    /// `Application Support/bije.sqlite` in the app; any file URL in tests. Files waiting in the outbox go
    /// next to it, in `Outbox/`.
    public static func onDisk(at url: URL) throws -> Store {
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = try Store(writer: DatabasePool(path: url.path, configuration: configuration),
                              outboxFiles: directory.appendingPathComponent("Outbox", isDirectory: true))
        // The last wipe could not compact the file (#306): retry now, before any screen reads it.
        if try store.meta(.needsCompaction) != nil { store.compact() }
        return store
    }

    // MARK: Meta

    public func meta(_ key: MetaKey) throws -> String? {
        try writer.read { db in try MetaRecord.fetchOne(db, key: key.rawValue)?.value }
    }

    public func setMeta(_ key: MetaKey, _ value: String?) throws {
        try writer.write { db in try Self.setMeta(db, key, value) }
    }

    static func setMeta(_ db: Database, _ key: MetaKey, _ value: String?) throws {
        if let value {
            try MetaRecord(key: key.rawValue, value: value).save(db)
        } else {
            _ = try MetaRecord.deleteOne(db, key: key.rawValue)
        }
    }

    public func cursor() throws -> Int64 {
        try meta(.cursor).flatMap(Int64.init) ?? 0
    }

    // MARK: Purges

    /// `sync_reset`: drop the mirror and the cursor. Keeps the outbox and the rows of messages
    /// not yet acknowledged, the session meta, and what this device saved (`saved_media`); not my private
    /// translations, whose messages go.
    public func purgeMirror(generation: Int? = nil) throws {
        try writer.write { db in
            try checkGeneration(generation)
            try UserRecord.deleteAll(db)
            try ConversationRecord.deleteAll(db)
            try MemberRecord.deleteAll(db)
            try ReactionRecord.deleteAll(db)
            try BijouRecord.deleteAll(db)
            // The messages they translate go: a message coming back may have been edited meanwhile.
            try PrivateTranslationRecord.deleteAll(db)
            try db.execute(sql: "DELETE FROM messages WHERE status = 'sent'")
            try Self.setMeta(db, .cursor, nil)
        }
    }

    /// Logout or revoked session: everything goes, except the server URL the user chose. Then the file is rebuilt
    /// and its WAL emptied (#306), so nothing of the account stays readable in `bije.sqlite` nor `bije.sqlite-wal`.
    public func wipeAll() throws {
        try wipeRows()
        compact()
    }

    /// Marks the store `needsCompaction` in the same transaction: a crash before the compaction retries it at launch.
    /// Measured on a Mac with 50 000 messages and 10 MB of photos in the outbox: about 30 ms for the rows, under
    /// 10 ms for the compaction (the file is nearly empty by then), so both stay on the caller's thread.
    private func wipeRows() throws {
        try writer.write { db in
            try UserRecord.deleteAll(db)
            try ConversationRecord.deleteAll(db)
            try MemberRecord.deleteAll(db)
            try MessageRecord.deleteAll(db)
            try ReactionRecord.deleteAll(db)
            try OutboxRecord.deleteAll(db)
            try BijouRecord.deleteAll(db)
            // « Déjà enregistrée » is per account too.
            try db.execute(sql: "DELETE FROM saved_media")
            // The 📅 links too (the events stay in the calendar, no longer followed).
            try db.execute(sql: "DELETE FROM calendar_links")
            // And what I translated for myself.
            try PrivateTranslationRecord.deleteAll(db)
            try db.execute(sql: "DELETE FROM meta WHERE key <> ?", arguments: [MetaKey.serverURL.rawValue])
            try Self.setMeta(db, .needsCompaction, "1")
            generationLock.withLock { $0 += 1 }
        }
        try? FileManager.default.removeItem(at: outboxFiles)
    }

    /// `VACUUM` rewrites the file without the deleted pages, then `wal_checkpoint(TRUNCATE)` copies the WAL in and
    /// cuts it to zero bytes, old frames included. Both run behind a barrier of the pool: it waits for the reads in
    /// progress (the `ValueObservation`s the wipe's commit woke) and holds new ones back, otherwise the checkpoint
    /// fails busy and the old frames stay in the WAL. SQLite's own checkpoints are `PASSIVE` and never truncate it.
    /// On failure the store stays marked `needsCompaction` and `onDisk` retries at the next launch; the rows are
    /// already gone either way (and zeroed by `secure_delete`).
    private func compact() {
        do {
            try exclusively { db in
                try Self.setMeta(db, .needsCompaction, nil)
                try db.execute(sql: "VACUUM")
                guard try String.fetchOne(db, sql: "PRAGMA journal_mode") == "wal" else { return }
                try db.checkpoint(.truncate)
            }
        } catch {
            Log.store.error("store not compacted after the wipe: \(String(describing: error))")
            try? setMeta(.needsCompaction, "1")
        }
    }

    /// Closes the database before its files are deleted (an account forgotten, multi-server rule 13): any later
    /// access throws.
    public func close() {
        do { try writer.close() } catch {
            Log.store.error("store not closed: \(String(describing: error))")
        }
    }

    /// A write outside any transaction with no read in progress: a barrier on a pool, a plain write on a queue
    /// (in-memory stores, which have no concurrent readers).
    private func exclusively(_ body: (Database) throws -> Void) throws {
        if let pool = writer as? DatabasePool {
            try pool.barrierWriteWithoutTransaction(body)
        } else {
            try writer.writeWithoutTransaction(body)
        }
    }

    // MARK: Shared write helpers (used inside write transactions)

    static func nextLocalOrder(_ db: Database) throws -> Int64 {
        let current = try Int64.fetchOne(db, sql: "SELECT MAX(localOrder) FROM messages") ?? 0
        return current + 1
    }

    /// Inserts or replaces a server message. A local unacknowledged row with the same
    /// (author, client_id) is replaced, never duplicated, and its outbox entry is dropped.
    /// Keeps the conversation's `lastSeq` at least the message's `seq`.
    static func upsertMessage(_ db: Database, _ dto: MessageDTO) throws {
        var localOrder = try Int64.fetchOne(db, sql: "SELECT localOrder FROM messages WHERE id = ?", arguments: [dto.id])
        if let clientId = dto.clientId {
            if let local = try MessageRecord
                .filter(Column("authorId") == dto.authorId && Column("clientId") == clientId && Column("id") != dto.id)
                .fetchOne(db) {
                localOrder = localOrder ?? local.localOrder
                try local.delete(db)
            }
            _ = try OutboxRecord.deleteOne(db, key: clientId)
        }
        var record = MessageRecord(dto, localOrder: try localOrder ?? nextLocalOrder(db))
        let stored = try MessageRecord.fetchOne(db, key: dto.id)
        // A shared event carries no `myVotes`: keep the ones I knew.
        if var poll = record.poll, poll.myVotes == nil, let known = stored?.poll?.myVotes {
            poll.myVotes = known
            record.poll = poll
        }
        // Same for a card's `myStatus`: absent from events (not the same as an explicit null), keep the known one.
        if var card = record.bijou, !card.hasMyStatus, let known = stored?.bijou, known.hasMyStatus {
            card.myStatus = known.myStatus
            card.hasMyStatus = true
            record.bijou = card
        }
        // A reduced card (`visible: false`, what shared events always carry for a private Bijou) never replaces a
        // full one I hold: the session refetches the Bijou and refreshes the card.
        if let card = record.bijou, !card.visible, let known = stored?.bijou, known.visible {
            record.bijou = known
        }
        // My translation of it (« Traduire ») is of the text I had: edited or deleted, it goes.
        try forgetPrivateTranslationIfChanged(db, known: stored, now: dto)
        try record.save(db)
        try db.execute(sql: "UPDATE conversations SET lastSeq = MAX(lastSeq, ?) WHERE id = ?",
                       arguments: [dto.seq, dto.conversationId])
    }

    /// Removes a conversation and everything hanging off it (left or removed from a group).
    static func deleteConversation(_ db: Database, id: String) throws {
        try db.execute(sql: """
            DELETE FROM reactions WHERE messageId IN (SELECT id FROM messages WHERE conversationId = ?)
            """, arguments: [id])
        try db.execute(sql: """
            DELETE FROM privateTranslations WHERE messageId IN (SELECT id FROM messages WHERE conversationId = ?)
            """, arguments: [id])
        try db.execute(sql: "DELETE FROM messages WHERE conversationId = ?", arguments: [id])
        try db.execute(sql: "DELETE FROM members WHERE conversationId = ?", arguments: [id])
        try db.execute(sql: "DELETE FROM outbox WHERE conversationId = ?", arguments: [id])
        _ = try ConversationRecord.deleteOne(db, key: id)
    }

    /// Direct writes of API results (create conversation, profile update, directory). Like every write that
    /// follows a request, they take the session's `generation` (#305): an answer that comes back after a logout
    /// throws `StoreError.wiped` and writes nothing into the next account's store.
    public func save(users: [UserDTO], generation: Int? = nil) throws {
        try writer.write { db in
            try checkGeneration(generation)
            for user in users { try UserRecord(user).save(db) }
        }
    }

    public func save(conversation: ConversationWithMembers, generation: Int? = nil) throws {
        try writer.write { db in
            try checkGeneration(generation)
            try ConversationRecord(conversation.conversation).save(db)
            for member in conversation.members { try MemberRecord(member).save(db) }
        }
    }

    /// Applies an edit or delete answer at once (the `message.updated` event follows anyway).
    public func save(message: MessageDTO, generation: Int? = nil) throws {
        try writer.write { db in
            try checkGeneration(generation)
            guard try MessageRecord.exists(db, key: message.id) else { return }
            try Self.upsertMessage(db, message)
        }
    }

    /// A message the server just created for me (a poll): stored at once, the `message.new` event follows.
    public func insert(message: MessageDTO, generation: Int? = nil) throws {
        try writer.write { db in
            try checkGeneration(generation)
            try Self.upsertMessage(db, message)
        }
    }

    public func lastReadSeq(conversationId: String, userId: String) throws -> Int64? {
        try reader.read { db in
            try Int64.fetchOne(db, sql: "SELECT lastReadSeq FROM members WHERE conversationId = ? AND userId = ?",
                               arguments: [conversationId, userId])
        }
    }

    /// The single definition of the read-seq rule: it never decreases (ruling R5). Later tasks
    /// (event application, read marker) call this, or `raiseReadSeq` inside their own transaction.
    public func setReadSeq(conversationId: String, userId: String, seq: Int64) throws {
        try writer.write { db in
            try Self.raiseReadSeq(db, conversationId: conversationId, userId: userId, seq: seq)
        }
    }

    /// The answer to my `PUT /read`: the position it stored, and no « non lu » mark any more (any
    /// read clears it on the server; the `member.updated` event follows anyway).
    public func applyReadAnswer(conversationId: String, userId: String, seq: Int64, generation: Int? = nil) throws {
        try writer.write { db in
            try checkGeneration(generation)
            try Self.raiseReadSeq(db, conversationId: conversationId, userId: userId, seq: seq)
            try db.execute(sql: "UPDATE members SET markedUnread = 0 WHERE conversationId = ? AND userId = ?",
                           arguments: [conversationId, userId])
        }
    }

    /// « Non lu » accepted by the server, shown at once (the `member.updated` event follows anyway).
    public func setMarkedUnread(conversationId: String, userId: String, generation: Int? = nil) throws {
        try writer.write { db in
            try checkGeneration(generation)
            try db.execute(sql: "UPDATE members SET markedUnread = 1 WHERE conversationId = ? AND userId = ?",
                           arguments: [conversationId, userId])
        }
    }

    static func raiseReadSeq(_ db: Database, conversationId: String, userId: String, seq: Int64) throws {
        try db.execute(sql: """
            UPDATE members SET lastReadSeq = MAX(lastReadSeq, ?) WHERE conversationId = ? AND userId = ?
            """, arguments: [seq, conversationId, userId])
    }
}
