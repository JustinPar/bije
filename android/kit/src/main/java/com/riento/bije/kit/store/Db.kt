package com.riento.bije.kit.store

import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.update

/**
 * The SQLite file behind [Store]: schema, serialized write transactions, and a change counter
 * the screens observe (BijeKit uses GRDB's `ValueObservation`). No foreign keys: the server is
 * the authority and the store deletes related rows explicitly.
 */
class Db(context: Context?, name: String?) {
    private val helper = object : SQLiteOpenHelper(context, name, null, VERSION) {
        override fun onCreate(db: SQLiteDatabase) = SCHEMA.forEach(db::execSQL)

        // Write-ahead log: screens read while a sync writes, instead of waiting for its transaction.
        override fun onConfigure(db: SQLiteDatabase) {
            if (name != null) db.enableWriteAheadLogging()
        }
        override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) = migrate(db, oldVersion)
    }
    private val lock = Any()

    /** Incremented after every committed write. */
    val changes = MutableStateFlow(0L)

    fun <T> read(block: (SQLiteDatabase) -> T): T = block(helper.writableDatabase)

    fun <T> write(block: (SQLiteDatabase) -> T): T {
        val result = synchronized(lock) {
            val db = helper.writableDatabase
            db.beginTransaction()
            try {
                block(db).also { db.setTransactionSuccessful() }
            } finally {
                db.endTransaction()
            }
        }
        // Atomic: two writers committing at once must both count, or a screen keeps a stale list (#307).
        changes.update { it + 1 }
        return result
    }

    /** Closes the file (before it is deleted, an account's logout); a later read opens it again. */
    fun close() = helper.close()

    /** Re-runs [query] after each write; emits only when the result changed. */
    fun <T> observe(query: (SQLiteDatabase) -> T): Flow<T> =
        changes.map { read(query) }.distinctUntilChanged().flowOn(Dispatchers.IO)

    companion object {
        /** 16 and 17 were kept for PRs in flight; the Bijoux (#236) came after 18, as 19, so a device already on 18 runs it. */
        const val VERSION = 26

        /**
         * « Déjà enregistrée » (2026-10-20): the photos and files this device saved for this account, by media id.
         * Local only (another device did not save them); emptied at logout, kept by a resync. No record type: named
         * like BijeKit's table.
         */
        internal const val SAVED_MEDIA_TABLE = "CREATE TABLE saved_media (media_id TEXT PRIMARY KEY NOT NULL, saved_at INTEGER NOT NULL)"

        /**
         * The Bijoux 📅 put in this phone's calendar (#255): the calendar event's id and the fingerprint of the fields
         * written. Local only, like [SAVED_MEDIA_TABLE]: emptied at logout, kept by a resync.
         */
        internal const val CALENDAR_LINKS_TABLE =
            "CREATE TABLE IF NOT EXISTS calendar_links (bijou_id TEXT PRIMARY KEY NOT NULL, event_id INTEGER NOT NULL, fingerprint TEXT NOT NULL)"

        /**
         * « Traduire » (2026-11-07): the translations made for me alone, by message id, the server's answer as JSON, with
         * the message's body and edit date it was made from (an edit or a deletion forgets it). Local only (my other
         * devices do not have them): emptied at logout, kept by a resync.
         */
        internal const val PRIVATE_TRANSLATIONS_TABLE =
            "CREATE TABLE IF NOT EXISTS private_translations (messageId TEXT PRIMARY KEY NOT NULL, json TEXT NOT NULL, body TEXT NOT NULL, editedAt INTEGER)"

        /** Steps from [oldVersion] to [VERSION]; [SCHEMA] is the result of all of them (a new file skips them). */
        internal fun migrate(db: SQLiteDatabase, oldVersion: Int) {
            if (oldVersion < 2) {
                // #86. A sync from 0 then learns which accounts were deleted while an older app ran.
                db.execSQL("ALTER TABLE users ADD COLUMN deleted INTEGER NOT NULL DEFAULT 0")
                db.execSQL("DELETE FROM meta WHERE key = ?", arrayOf(MetaKey.CURSOR.key))
            }
            if (oldVersion < 3) {
                // #95. The server already holds texts this app ignored: the next sync must be a snapshot.
                db.execSQL("ALTER TABLE conversations ADD COLUMN description TEXT")
                db.execSQL("ALTER TABLE conversations ADD COLUMN aiInstructions TEXT")
                db.execSQL("DELETE FROM meta WHERE key = ?", arrayOf(MetaKey.CURSOR.key))
            }
            if (oldVersion < 4) {
                // #14. Voice messages synced by an older app lack their voice data: the next sync is a snapshot.
                db.execSQL("ALTER TABLE messages ADD COLUMN voice TEXT")
                db.execSQL("DELETE FROM meta WHERE key = ?", arrayOf(MetaKey.CURSOR.key))
            }
            if (oldVersion < 5) {
                // #121. Previews already attached on the server come back with the snapshot.
                db.execSQL("ALTER TABLE messages ADD COLUMN linkPreview TEXT")
                db.execSQL("DELETE FROM meta WHERE key = ?", arrayOf(MetaKey.CURSOR.key))
            }
            if (oldVersion < 6) {
                // Group owners. The server already holds owners and settings this app ignored: the next sync must be a snapshot.
                db.execSQL("ALTER TABLE conversations ADD COLUMN ownerUserId TEXT")
                db.execSQL("ALTER TABLE conversations ADD COLUMN newMemberRole TEXT")
                db.execSQL("DELETE FROM meta WHERE key = ?", arrayOf(MetaKey.CURSOR.key))
            }
            if (oldVersion < 7) {
                // #15. Groups made public while an older app ran were stored as private: the next sync is a snapshot.
                db.execSQL("ALTER TABLE conversations ADD COLUMN visibility TEXT NOT NULL DEFAULT 'private'")
                db.execSQL("DELETE FROM meta WHERE key = ?", arrayOf(MetaKey.CURSOR.key))
            }
            if (oldVersion < 8) {
                // File messages synced by an older app lack their name, size and type: the next sync is a snapshot.
                db.execSQL("ALTER TABLE messages ADD COLUMN file TEXT")
                db.execSQL("ALTER TABLE outbox ADD COLUMN file TEXT")
                db.execSQL("DELETE FROM meta WHERE key = ?", arrayOf(MetaKey.CURSOR.key))
            }
            if (oldVersion < 9) {
                // #155. Conversations by folder is gone: its tables go too.
                db.execSQL("DROP TABLE IF EXISTS folders")
                db.execSQL("DROP TABLE IF EXISTS folderItems")
                db.execSQL("DELETE FROM meta WHERE key = 'foldersSupported'")
            }
            if (oldVersion < 10) {
                // « Marquer comme non lu ». Marks set on another device while an older app ran were dropped: the next sync is a snapshot.
                db.execSQL("ALTER TABLE members ADD COLUMN markedUnread INTEGER NOT NULL DEFAULT 0")
                db.execSQL("DELETE FROM meta WHERE key = ?", arrayOf(MetaKey.CURSOR.key))
            }
            if (oldVersion < 11) {
                // AI memory (2026-10-15): NULL = an older server. Groups already on must show it: resync from a snapshot.
                db.execSQL("ALTER TABLE conversations ADD COLUMN aiMemoryEnabled INTEGER")
                db.execSQL("DELETE FROM meta WHERE key = ?", arrayOf(MetaKey.CURSOR.key))
            }
            if (oldVersion < 12) {
                // GIF (#13): GIFs received by an older app have no `image` and would stay still: resync from a snapshot.
                db.execSQL("ALTER TABLE messages ADD COLUMN image TEXT")
                db.execSQL("ALTER TABLE outbox ADD COLUMN gifId TEXT")
                db.execSQL("DELETE FROM meta WHERE key = ?", arrayOf(MetaKey.CURSOR.key))
            }
            if (oldVersion < 13) {
                // Agents' messages (2026-10-17): those an agent sent before would show no « via l'IA de … »: resync.
                db.execSQL("ALTER TABLE messages ADD COLUMN viaAgent INTEGER NOT NULL DEFAULT 0")
                db.execSQL("DELETE FROM meta WHERE key = ?", arrayOf(MetaKey.CURSOR.key))
            }
            if (oldVersion < 14) {
                // Polls: those received by an older app have no `poll` and would show the fallback text: resync.
                db.execSQL("ALTER TABLE messages ADD COLUMN poll TEXT")
                db.execSQL("DELETE FROM meta WHERE key = ?", arrayOf(MetaKey.CURSOR.key))
            }
            if (oldVersion < 15) {
                // External agents switch (2026-10-20): NULL = an older server. Conversations already blocked must show it: resync.
                db.execSQL("ALTER TABLE conversations ADD COLUMN agentsBlocked INTEGER")
                db.execSQL("ALTER TABLE members ADD COLUMN agentsBlocked INTEGER NOT NULL DEFAULT 0")
                db.execSQL("DELETE FROM meta WHERE key = ?", arrayOf(MetaKey.CURSOR.key))
            }
            if (oldVersion < 18) {
                // Saved marks start empty: nothing synced is missing, no resync.
                db.execSQL(SAVED_MEDIA_TABLE)
            }
            if (oldVersion < 19) {
                // Bijoux: cards received by an older app have no `bijou` and their discussions no `bijouId`: resync.
                db.execSQL("ALTER TABLE messages ADD COLUMN bijou TEXT")
                db.execSQL("ALTER TABLE conversations ADD COLUMN bijouId TEXT")
                db.execSQL(BIJOUX_TABLE)
                db.execSQL("DELETE FROM meta WHERE key = ?", arrayOf(MetaKey.CURSOR.key))
            }
            if (oldVersion < 20) {
                // Calendar links start empty: nothing synced is missing, no resync.
                db.execSQL(CALENDAR_LINKS_TABLE)
            }
            if (oldVersion < 21) {
                // Nicknames and titles (#261): those set before this app must show: resync.
                db.execSQL("ALTER TABLE members ADD COLUMN nickname TEXT")
                db.execSQL("ALTER TABLE members ADD COLUMN title TEXT")
                db.execSQL("DELETE FROM meta WHERE key = ?", arrayOf(MetaKey.CURSOR.key))
            }
            if (oldVersion < 22) {
                // `/rappel` (#267): messages synced by an older app lack their « Reviendra le … »: resync from a snapshot.
                db.execSQL("ALTER TABLE messages ADD COLUMN remindAt INTEGER")
                db.execSQL("DELETE FROM meta WHERE key = ?", arrayOf(MetaKey.CURSOR.key))
            }
            if (oldVersion < 23) {
                // Group emoji (2026-10-30): groups given one while an older app ran would keep the group symbol: resync.
                db.execSQL("ALTER TABLE conversations ADD COLUMN avatarEmoji TEXT")
                db.execSQL("DELETE FROM meta WHERE key = ?", arrayOf(MetaKey.CURSOR.key))
            }
            if (oldVersion < 24) {
                // `/traduire` (2026-11-04): messages synced by an older app lack their mark and original: resync.
                db.execSQL("ALTER TABLE messages ADD COLUMN translation TEXT")
                db.execSQL("DELETE FROM meta WHERE key = ?", arrayOf(MetaKey.CURSOR.key))
            }
            if (oldVersion < 25) {
                // Videos (2026-11-12): those received by an older app have no `video` and would show an empty bubble:
                // resync. The outbox keeps a compressed video as a file in the app's storage, by path.
                db.execSQL("ALTER TABLE messages ADD COLUMN video TEXT")
                db.execSQL("ALTER TABLE outbox ADD COLUMN videoPath TEXT")
                db.execSQL("DELETE FROM meta WHERE key = ?", arrayOf(MetaKey.CURSOR.key))
            }
            if (oldVersion < 26) {
                // « Traduire » (2026-11-07): the private translations start empty, nothing synced is missing, no resync.
                db.execSQL(PRIVATE_TRANSLATIONS_TABLE)
            }
        }

        /**
         * The Bijoux of `GET /bijoux` kept for the tab: the DTO as JSON, its start (epoch ms) for the order. Not in the
         * snapshot: the session loads them.
         */
        private const val BIJOUX_TABLE =
            "CREATE TABLE IF NOT EXISTS bijoux (id TEXT PRIMARY KEY NOT NULL, json TEXT NOT NULL, startsAt INTEGER NOT NULL)"

        /** BijeKit `Schema.swift` after all its migrations; column names are the record property names. */
        val SCHEMA = listOf(
            """CREATE TABLE users (id TEXT PRIMARY KEY NOT NULL, displayName TEXT NOT NULL, avatarMediaId TEXT,
               kind TEXT NOT NULL, bubbleColor TEXT, textColor TEXT, font TEXT, deleted INTEGER NOT NULL DEFAULT 0)""",
            """CREATE TABLE conversations (id TEXT PRIMARY KEY NOT NULL, kind TEXT NOT NULL, title TEXT, avatarMediaId TEXT,
               lastSeq INTEGER NOT NULL, createdAt INTEGER NOT NULL, quickReactions TEXT, kingUserId TEXT, description TEXT, aiInstructions TEXT, ownerUserId TEXT, newMemberRole TEXT, visibility TEXT NOT NULL DEFAULT 'private', aiMemoryEnabled INTEGER, agentsBlocked INTEGER, bijouId TEXT, avatarEmoji TEXT)""",
            """CREATE TABLE members (conversationId TEXT NOT NULL, userId TEXT NOT NULL, role TEXT NOT NULL,
               joinedAt INTEGER NOT NULL, lastReadSeq INTEGER NOT NULL, mutedUntil INTEGER, markedUnread INTEGER NOT NULL DEFAULT 0,
               agentsBlocked INTEGER NOT NULL DEFAULT 0, nickname TEXT, title TEXT, PRIMARY KEY (conversationId, userId))""",
            // `id` is the server id, or "local:<clientId>" while the send is not acknowledged.
            // `seq` is NULL until acknowledged. `localOrder` orders unacknowledged rows.
            """CREATE TABLE messages (id TEXT PRIMARY KEY NOT NULL, conversationId TEXT NOT NULL, seq INTEGER,
               authorId TEXT NOT NULL, kind TEXT NOT NULL, body TEXT NOT NULL, mediaId TEXT, replyToId TEXT,
               clientId TEXT, createdAt INTEGER NOT NULL, editedAt INTEGER, deletedAt INTEGER,
               status TEXT NOT NULL, localOrder INTEGER NOT NULL, voice TEXT, linkPreview TEXT, file TEXT, image TEXT,
               viaAgent INTEGER NOT NULL DEFAULT 0, poll TEXT, bijou TEXT, remindAt INTEGER, translation TEXT, video TEXT)""",
            "CREATE INDEX messages_by_conversation ON messages (conversationId, seq, localOrder)",
            "CREATE INDEX messages_by_client_id ON messages (authorId, clientId)",
            "CREATE INDEX messages_by_client_id_only ON messages (clientId)",
            """CREATE TABLE reactions (messageId TEXT NOT NULL, userId TEXT NOT NULL, emoji TEXT NOT NULL,
               createdAt INTEGER NOT NULL, PRIMARY KEY (messageId, userId, emoji))""",
            """CREATE TABLE outbox (clientId TEXT PRIMARY KEY NOT NULL, conversationId TEXT NOT NULL, kind TEXT NOT NULL,
               body TEXT, replyToId TEXT, imageData BLOB, mediaId TEXT, localOrder INTEGER NOT NULL, file TEXT, gifId TEXT, videoPath TEXT)""",
            "CREATE TABLE meta (key TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL)",
            BIJOUX_TABLE,
            SAVED_MEDIA_TABLE,
            CALENDAR_LINKS_TABLE,
            PRIVATE_TRANSLATIONS_TABLE,
        )
    }
}

// Small SQL helpers, used by the store and the queries.

internal fun args(values: Array<out Any?>): Array<String?> = values.map { it?.toString() }.toTypedArray()

fun SQLiteDatabase.longOf(sql: String, vararg values: Any?): Long =
    rawQuery(sql, args(values)).use { if (it.moveToFirst() && !it.isNull(0)) it.getLong(0) else 0 }

fun SQLiteDatabase.longOrNull(sql: String, vararg values: Any?): Long? =
    rawQuery(sql, args(values)).use { if (it.moveToFirst() && !it.isNull(0)) it.getLong(0) else null }

fun SQLiteDatabase.stringOrNull(sql: String, vararg values: Any?): String? =
    rawQuery(sql, args(values)).use { if (it.moveToFirst() && !it.isNull(0)) it.getString(0) else null }

fun SQLiteDatabase.strings(sql: String, vararg values: Any?): List<String> =
    rawQuery(sql, args(values)).use { c -> buildList { while (c.moveToNext()) add(c.getString(0)) } }

fun <T> SQLiteDatabase.all(sql: String, vararg values: Any?, map: (Cursor) -> T): List<T> =
    rawQuery(sql, args(values)).use { c -> buildList { while (c.moveToNext()) add(map(c)) } }

fun <T> SQLiteDatabase.one(sql: String, vararg values: Any?, map: (Cursor) -> T): T? =
    rawQuery(sql, args(values)).use { c -> if (c.moveToFirst()) map(c) else null }

fun SQLiteDatabase.exec(sql: String, vararg values: Any?) = execSQL(sql, values.map { if (it is Boolean) (if (it) 1 else 0) else it }.toTypedArray())

fun SQLiteDatabase.save(table: String, values: ContentValues) {
    insertWithOnConflict(table, null, values, SQLiteDatabase.CONFLICT_REPLACE)
}

/**
 * A BLOB of any size: read in 1 MB slices, because a row bigger than Android's cursor window
 * (2 MB) cannot be read in one go. null when the row or the value is absent.
 */
fun SQLiteDatabase.blob(table: String, column: String, keyColumn: String, key: String): ByteArray? {
    val size = longOrNull("SELECT length($column) FROM $table WHERE $keyColumn = ?", key) ?: return null
    val out = java.io.ByteArrayOutputStream(size.toInt())
    var at = 1L
    while (at <= size) {
        val chunk = rawQuery("SELECT substr($column, ?, ?) FROM $table WHERE $keyColumn = ?", arrayOf(at.toString(), BLOB_SLICE.toString(), key))
            .use { if (it.moveToFirst() && !it.isNull(0)) it.getBlob(0) else null } ?: return null
        out.write(chunk)
        at += BLOB_SLICE
    }
    return out.toByteArray()
}

private const val BLOB_SLICE = 1L shl 20

/** `?, ?, ?` for an IN list. */
fun marks(count: Int) = List(count) { "?" }.joinToString(", ")

fun Cursor.str(column: String): String = getString(getColumnIndexOrThrow(column))
fun Cursor.strOrNull(column: String): String? = getColumnIndexOrThrow(column).let { if (isNull(it)) null else getString(it) }
fun Cursor.long(column: String): Long = getLong(getColumnIndexOrThrow(column))
fun Cursor.longOrNull(column: String): Long? = getColumnIndexOrThrow(column).let { if (isNull(it)) null else getLong(it) }
fun Cursor.blobOrNull(column: String): ByteArray? = getColumnIndexOrThrow(column).let { if (isNull(it)) null else getBlob(it) }
