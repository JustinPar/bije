package com.riento.bije.kit.store

import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import com.riento.bije.kit.Make
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment

/** A cache written by an older app opens with the current schema, its rows kept. */
@RunWith(RobolectricTestRunner::class)
class DbMigrationTest {
    private val context = RuntimeEnvironment.getApplication()
    private val name = "bije-migration-${System.nanoTime()}.sqlite"

    @After
    fun cleanUp() {
        context.deleteDatabase(name)
    }

    /** The file as version 1 left it: users without `deleted`, conversations without the description and owner columns. */
    private fun writeVersion1() {
        val v1 = object : SQLiteOpenHelper(context, name, null, 1) {
            override fun onCreate(db: SQLiteDatabase) =
                SCHEMA_V14.map {
                    it.replace(", deleted INTEGER NOT NULL DEFAULT 0", "").replace(", description TEXT, aiInstructions TEXT", "").replace(", voice TEXT", "")
                        .replace(", linkPreview TEXT", "").replace(OWNER_COLUMNS, "").replace(VISIBILITY_COLUMN, "").replace(", file TEXT", "")
                        .replace(MARKED_UNREAD_COLUMN, "").replace(AI_MEMORY_COLUMN, "").replace(IMAGE_COLUMN, "").replace(VIA_AGENT_COLUMN, "").replace(POLL_COLUMN, "").replace(GIF_COLUMN, "")
                }.forEach(db::execSQL)
            override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) = Unit
        }
        v1.writableDatabase.apply {
            execSQL("INSERT INTO users (id, displayName, kind) VALUES ('tom', 'Tom', 'human')")
            execSQL("INSERT INTO meta (key, value) VALUES ('cursor', '42'), ('meUserId', 'me'), ('serverURL', 'https://bije.pariente.org')")
        }
        v1.close()
    }

    @Test
    fun version1GainsTheDeletedFlagAndResyncsFromZero() {
        writeVersion1()
        val store = Store.onDisk(context, name)
        assertFalse(store.user("tom")!!.deleted)
        assertEquals("the next sync asks for a snapshot", 0L, store.cursor())
        assertEquals("me", store.meta(MetaKey.ME_USER_ID))
        assertEquals("https://bije.pariente.org", store.meta(MetaKey.SERVER_URL))
        store.saveUsers(listOf(Make.user("tom", "Compte supprimé").copy(deleted = true)))
        assertTrue(store.user("tom")!!.deleted)
    }

    /** Version 3 (#95) had no voice column; voice messages it synced lack their voice data: resync. */
    @Test
    fun version3GainsTheVoiceColumnAndResyncsFromZero() {
        val v3 = object : SQLiteOpenHelper(context, name, null, 3) {
            override fun onCreate(db: SQLiteDatabase) =
                SCHEMA_V14.map {
                    it.replace(", voice TEXT", "").replace(", linkPreview TEXT", "").replace(OWNER_COLUMNS, "").replace(VISIBILITY_COLUMN, "")
                        .replace(", file TEXT", "").replace(MARKED_UNREAD_COLUMN, "").replace(AI_MEMORY_COLUMN, "").replace(IMAGE_COLUMN, "").replace(VIA_AGENT_COLUMN, "").replace(POLL_COLUMN, "").replace(GIF_COLUMN, "")
                }.forEach(db::execSQL)
            override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) = Unit
        }
        v3.writableDatabase.execSQL("INSERT INTO meta (key, value) VALUES ('cursor', '42')")
        v3.close()
        val store = Store.onDisk(context, name)
        assertEquals(0L, store.cursor())
        assertTrue(store.db.read { db -> db.rawQuery("PRAGMA table_info(messages)", null).use { c -> buildList { while (c.moveToNext()) add(c.getString(1)) } } }.contains("voice"))
    }

    @Test
    fun aNewFileHasTheCurrentSchema() {
        val store = Store.onDisk(context, name)
        store.saveUsers(listOf(Make.user("tom").copy(deleted = true)))
        assertTrue(store.user("tom")!!.deleted)
        assertEquals(Db.VERSION, store.db.read { it.version })
    }

    /** Version 2 as shipped: conversations without the description columns. */
    private val v2Conversations = """CREATE TABLE conversations (id TEXT PRIMARY KEY NOT NULL, kind TEXT NOT NULL, title TEXT, avatarMediaId TEXT,
           lastSeq INTEGER NOT NULL, createdAt INTEGER NOT NULL, quickReactions TEXT, kingUserId TEXT)"""

    @Test
    fun version3AddsGroupAboutColumnsAndDropsTheCursor() {
        val db = SQLiteDatabase.create(null)
        db.execSQL(v2Conversations)
        db.execSQL("CREATE TABLE messages (id TEXT PRIMARY KEY NOT NULL)") // the version 4, 5 and 8 steps add columns to it
        db.execSQL("CREATE TABLE outbox (clientId TEXT PRIMARY KEY NOT NULL)") // the version 8 step adds a column to it
        db.execSQL(v9Members)
        db.execSQL("CREATE TABLE meta (key TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL)")
        db.execSQL("INSERT INTO meta (key, value) VALUES ('cursor', '123'), ('other', 'kept')")

        Db.migrate(db, 2)

        val columns = db.rawQuery("PRAGMA table_info(conversations)", null).use { c ->
            buildList { while (c.moveToNext()) add(c.getString(c.getColumnIndexOrThrow("name"))) }
        }
        assertTrue(columns.containsAll(listOf("description", "aiInstructions")))
        val keys = db.rawQuery("SELECT key FROM meta", null).use { c -> buildList { while (c.moveToNext()) add(c.getString(0)) } }
        assertEquals(listOf("other"), keys)
    }

    /** Messages as version 4 left them: with `voice`, without `linkPreview` (nor `file`). */
    private val v4Messages = SCHEMA_V14.first { it.startsWith("CREATE TABLE messages") }.replace(", linkPreview TEXT", "").replace(", file TEXT", "").replace(IMAGE_COLUMN, "").replace(VIA_AGENT_COLUMN, "").replace(POLL_COLUMN, "").replace(GIF_COLUMN, "")

    /** The outbox before version 8: without `file`. */
    private val v5Outbox = SCHEMA_V14.first { it.startsWith("CREATE TABLE outbox") }.replace(", file TEXT", "").replace(IMAGE_COLUMN, "").replace(VIA_AGENT_COLUMN, "").replace(POLL_COLUMN, "").replace(GIF_COLUMN, "")

    @Test
    fun version5AddsTheLinkPreviewColumnAndDropsTheCursor() {
        val db = SQLiteDatabase.create(null)
        db.execSQL(v4Messages)
        db.execSQL(v5Outbox)
        db.execSQL("CREATE TABLE conversations (id TEXT PRIMARY KEY NOT NULL)") // the version 6 and 7 steps add columns to it
        db.execSQL(v9Members)
        db.execSQL("CREATE TABLE meta (key TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL)")
        db.execSQL("INSERT INTO meta (key, value) VALUES ('cursor', '123'), ('other', 'kept')")
        db.execSQL(
            """INSERT INTO messages (id, conversationId, seq, authorId, kind, body, createdAt, status, localOrder)
               VALUES ('m1', 'g', 1, 'tom', 'text', 'kept', 0, 'sent', 1)""",
        )

        Db.migrate(db, 4)

        val columns = db.rawQuery("PRAGMA table_info(messages)", null).use { c ->
            buildList { while (c.moveToNext()) add(c.getString(c.getColumnIndexOrThrow("name"))) }
        }
        assertTrue(columns.contains("linkPreview"))
        assertEquals("kept", db.stringOrNull("SELECT body FROM messages WHERE id = 'm1'"))
        val keys = db.rawQuery("SELECT key FROM meta", null).use { c -> buildList { while (c.moveToNext()) add(c.getString(0)) } }
        assertEquals(listOf("other"), keys)
    }

    /** Version 7 had no file columns; file messages it synced lack their name, size and type: resync. A queued photo still goes. */
    @Test
    fun version8AddsTheFileColumnsAndResyncsFromZero() {
        val v7 = object : SQLiteOpenHelper(context, name, null, 7) {
            override fun onCreate(db: SQLiteDatabase) = SCHEMA_V14.map { it.replace(", file TEXT", "").replace(MARKED_UNREAD_COLUMN, "").replace(AI_MEMORY_COLUMN, "").replace(IMAGE_COLUMN, "").replace(VIA_AGENT_COLUMN, "").replace(POLL_COLUMN, "").replace(GIF_COLUMN, "") }.forEach(db::execSQL)
            override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) = Unit
        }
        v7.writableDatabase.apply {
            execSQL("INSERT INTO meta (key, value) VALUES ('cursor', '42')")
            execSQL(
                """INSERT INTO messages (id, conversationId, authorId, kind, body, clientId, createdAt, status, localOrder)
                   VALUES ('local:c1', 'g', 'me', 'image', 'légende', 'c1', 0, 'pending', 1)""",
            )
            execSQL("INSERT INTO outbox (clientId, conversationId, kind, body, imageData, localOrder) VALUES ('c1', 'g', 'image', 'légende', x'FFD8', 1)")
        }
        v7.close()
        val store = Store.onDisk(context, name)
        assertEquals(0L, store.cursor())
        fun columns(table: String) =
            store.db.read { db -> db.rawQuery("PRAGMA table_info($table)", null).use { c -> buildList { while (c.moveToNext()) add(c.getString(1)) } } }
        assertTrue(columns("messages").contains("file"))
        assertTrue(columns("outbox").contains("file"))
        val item = store.nextPendingOutboxItem()!!
        assertEquals("image", item.kind)
        assertEquals(null, item.file)
        assertEquals(2, item.imageData?.size)
        assertEquals(null, store.message("local:c1")?.file)
    }

    /** Conversations as version 5 left them: without the owner and the role of new members (nor `visibility`). */
    private val v5Conversations = SCHEMA_V14.first { it.startsWith("CREATE TABLE conversations") }
        .replace(OWNER_COLUMNS, "").replace(VISIBILITY_COLUMN, "").replace(AI_MEMORY_COLUMN, "")

    @Test
    fun version6AddsTheOwnerColumnsAndDropsTheCursor() {
        val db = SQLiteDatabase.create(null)
        db.execSQL(v5Conversations)
        db.execSQL("CREATE TABLE messages (id TEXT PRIMARY KEY NOT NULL)") // the version 8 step adds a column to it
        db.execSQL(v5Outbox)
        db.execSQL(v9Members)
        db.execSQL("CREATE TABLE meta (key TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL)")
        db.execSQL("INSERT INTO meta (key, value) VALUES ('cursor', '123'), ('other', 'kept')")
        db.execSQL("INSERT INTO conversations (id, kind, title, lastSeq, createdAt) VALUES ('g', 'group', 'Famille', 3, 0)")

        Db.migrate(db, 5)

        val columns = db.rawQuery("PRAGMA table_info(conversations)", null).use { c ->
            buildList { while (c.moveToNext()) add(c.getString(c.getColumnIndexOrThrow("name"))) }
        }
        assertTrue(columns.containsAll(listOf("ownerUserId", "newMemberRole")))
        assertEquals("Famille", db.stringOrNull("SELECT title FROM conversations WHERE id = 'g'"))
        assertNull(db.stringOrNull("SELECT ownerUserId FROM conversations WHERE id = 'g'"))
        val keys = db.rawQuery("SELECT key FROM meta", null).use { c -> buildList { while (c.moveToNext()) add(c.getString(0)) } }
        assertEquals(listOf("other"), keys)
    }

    /** Conversations as version 6 left them: without `visibility`. */
    private val v6Conversations = SCHEMA_V14.first { it.startsWith("CREATE TABLE conversations") }.replace(VISIBILITY_COLUMN, "").replace(AI_MEMORY_COLUMN, "")

    /** Version 7 (#15): existing conversations are private; groups made public meanwhile come back with the snapshot. */
    @Test
    fun version7AddsTheVisibilityColumnAndDropsTheCursor() {
        val db = SQLiteDatabase.create(null)
        db.execSQL(v6Conversations)
        db.execSQL("CREATE TABLE messages (id TEXT PRIMARY KEY NOT NULL)") // the version 8 step adds a column to it
        db.execSQL(v5Outbox)
        db.execSQL(v9Members)
        db.execSQL("CREATE TABLE meta (key TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL)")
        db.execSQL("INSERT INTO meta (key, value) VALUES ('cursor', '123'), ('other', 'kept')")
        db.execSQL("INSERT INTO conversations (id, kind, title, lastSeq, createdAt) VALUES ('g', 'group', 'Famille', 3, 0)")

        Db.migrate(db, 6)

        assertEquals("private", db.stringOrNull("SELECT visibility FROM conversations WHERE id = 'g'"))
        assertEquals("Famille", db.stringOrNull("SELECT title FROM conversations WHERE id = 'g'"))
        val keys = db.rawQuery("SELECT key FROM meta", null).use { c -> buildList { while (c.moveToNext()) add(c.getString(0)) } }
        assertEquals(listOf("other"), keys)
    }

    /** Members before version 10: without `markedUnread` (the version 10 step adds it). */
    private val v9Members = SCHEMA_V14.first { it.startsWith("CREATE TABLE members") }.replace(MARKED_UNREAD_COLUMN, "")

    /** Version 10 (« Marquer comme non lu »): members are unmarked; marks set meanwhile come back with the snapshot. */
    @Test
    fun version10AddsTheMarkedUnreadColumnAndResyncsFromZero() {
        val v9 = object : SQLiteOpenHelper(context, name, null, 9) {
            override fun onCreate(db: SQLiteDatabase) = SCHEMA_V14.map { it.replace(MARKED_UNREAD_COLUMN, "").replace(AI_MEMORY_COLUMN, "").replace(IMAGE_COLUMN, "").replace(VIA_AGENT_COLUMN, "").replace(POLL_COLUMN, "").replace(GIF_COLUMN, "") }.forEach(db::execSQL)
            override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) = Unit
        }
        v9.writableDatabase.apply {
            execSQL("INSERT INTO meta (key, value) VALUES ('cursor', '42')")
            execSQL("INSERT INTO conversations (id, kind, title, lastSeq, createdAt) VALUES ('g', 'group', 'Famille', 3, 0)")
            execSQL("INSERT INTO members (conversationId, userId, role, joinedAt, lastReadSeq) VALUES ('g', 'me', 'admin', 0, 3)")
        }
        v9.close()
        val store = Store.onDisk(context, name)
        assertEquals("the next sync asks for a snapshot", 0L, store.cursor())
        val item = store.db.read { Queries.conversationList(it, "me") }.single()
        assertFalse(item.markedUnread)
        assertEquals(3L, store.lastReadSeq("g", "me"))
        store.setMarkedUnread("g", "me", true)
        assertTrue(store.db.read { Queries.conversationList(it, "me") }.single().markedUnread)
    }

    /** Version 9 (#155): the folder tables and their meta key go. */
    @Test
    fun version9DropsTheFolderTables() {
        val v8 = object : SQLiteOpenHelper(context, name, null, 8) {
            override fun onCreate(db: SQLiteDatabase) {
                SCHEMA_V14.map { it.replace(MARKED_UNREAD_COLUMN, "").replace(AI_MEMORY_COLUMN, "").replace(IMAGE_COLUMN, "").replace(VIA_AGENT_COLUMN, "").replace(POLL_COLUMN, "").replace(GIF_COLUMN, "") }.forEach(db::execSQL)
                db.execSQL("CREATE TABLE folders (id TEXT PRIMARY KEY NOT NULL, name TEXT NOT NULL, createdAt INTEGER NOT NULL)")
                db.execSQL("CREATE TABLE folderItems (conversationId TEXT PRIMARY KEY NOT NULL, folderId TEXT NOT NULL)")
            }
            override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) = Unit
        }
        v8.writableDatabase.apply {
            execSQL("INSERT INTO folders (id, name, createdAt) VALUES ('f1', 'Perso', 0)")
            execSQL("INSERT INTO meta (key, value) VALUES ('cursor', '42'), ('foldersSupported', '1')")
        }
        v8.close()
        val store = Store.onDisk(context, name)
        assertEquals("the version 10 step then asks for a snapshot", 0L, store.cursor())
        assertNull(store.db.read { it.stringOrNull("SELECT value FROM meta WHERE key = 'foldersSupported'") })
        val tables = store.db.read { it.strings("SELECT name FROM sqlite_master WHERE type = 'table'") }
        assertFalse(tables.contains("folders"))
        assertFalse(tables.contains("folderItems"))
    }

    /** Version 11 (AI memory): conversations gain the switch, unknown until the next snapshot. */
    @Test
    fun version11AddsTheAiMemoryColumnAndDropsTheCursor() {
        val db = SQLiteDatabase.create(null)
        SCHEMA_V14.map { it.replace(AI_MEMORY_COLUMN, "").replace(IMAGE_COLUMN, "").replace(VIA_AGENT_COLUMN, "").replace(POLL_COLUMN, "").replace(GIF_COLUMN, "") }.forEach(db::execSQL)
        db.execSQL("INSERT INTO meta (key, value) VALUES ('cursor', '123'), ('other', 'kept')")
        db.execSQL("INSERT INTO conversations (id, kind, title, lastSeq, createdAt) VALUES ('g', 'group', 'Famille', 3, 0)")

        Db.migrate(db, 10)

        assertNull(db.longOrNull("SELECT aiMemoryEnabled FROM conversations WHERE id = 'g'"))
        assertEquals("Famille", db.stringOrNull("SELECT title FROM conversations WHERE id = 'g'"))
        val keys = db.rawQuery("SELECT key FROM meta", null).use { c -> buildList { while (c.moveToNext()) add(c.getString(0)) } }
        assertEquals(listOf("other"), keys)
    }

    /** Version 12 (GIF): messages gain `image`, the outbox `gifId`; GIFs already received come back with the snapshot. */
    @Test
    fun version12AddsTheGifColumnsAndDropsTheCursor() {
        val db = SQLiteDatabase.create(null)
        SCHEMA_V14.map { it.replace(IMAGE_COLUMN, "").replace(VIA_AGENT_COLUMN, "").replace(POLL_COLUMN, "").replace(GIF_COLUMN, "") }.forEach(db::execSQL)
        db.execSQL("INSERT INTO meta (key, value) VALUES ('cursor', '123'), ('other', 'kept')")
        db.execSQL(
            """INSERT INTO messages (id, conversationId, authorId, kind, body, createdAt, status, localOrder)
               VALUES ('m1', 'g', 'tom', 'image', '', 0, 'sent', 1)""",
        )

        Db.migrate(db, 11)

        assertNull(db.stringOrNull("SELECT image FROM messages WHERE id = 'm1'"))
        assertNull(db.stringOrNull("SELECT gifId FROM outbox LIMIT 1"))
        val keys = db.rawQuery("SELECT key FROM meta", null).use { c -> buildList { while (c.moveToNext()) add(c.getString(0)) } }
        assertEquals(listOf("other"), keys)
    }

    /** Version 13 (agents' messages): messages gain `viaAgent`, false for those already stored; resync. */
    @Test
    fun version13AddsTheViaAgentColumnAndDropsTheCursor() {
        val db = SQLiteDatabase.create(null)
        SCHEMA_V14.map { it.replace(VIA_AGENT_COLUMN, "").replace(POLL_COLUMN, "") }.forEach(db::execSQL)
        db.execSQL("INSERT INTO meta (key, value) VALUES ('cursor', '123'), ('other', 'kept')")
        db.execSQL(
            """INSERT INTO messages (id, conversationId, authorId, kind, body, createdAt, status, localOrder)
               VALUES ('m1', 'g', 'tom', 'text', 'Salut', 0, 'sent', 1)""",
        )

        Db.migrate(db, 12)

        assertEquals(0L, db.longOrNull("SELECT viaAgent FROM messages WHERE id = 'm1'"))
        val keys = db.rawQuery("SELECT key FROM meta", null).use { c -> buildList { while (c.moveToNext()) add(c.getString(0)) } }
        assertEquals(listOf("other"), keys)
    }

    /** Version 14 (polls): messages gain `poll`, null for those already stored; resync. */
    @Test
    fun version14AddsThePollColumnAndDropsTheCursor() {
        val db = SQLiteDatabase.create(null)
        SCHEMA_V14.map { it.replace(POLL_COLUMN, "") }.forEach(db::execSQL)
        db.execSQL("INSERT INTO meta (key, value) VALUES ('cursor', '123'), ('other', 'kept')")
        db.execSQL(
            """INSERT INTO messages (id, conversationId, authorId, kind, body, createdAt, status, localOrder, viaAgent)
               VALUES ('m1', 'g', 'tom', 'text', 'Salut', 0, 'sent', 1, 1)""",
        )

        Db.migrate(db, 13)

        assertNull(db.stringOrNull("SELECT poll FROM messages WHERE id = 'm1'"))
        assertEquals(1L, db.longOrNull("SELECT viaAgent FROM messages WHERE id = 'm1'"))
        val keys = db.rawQuery("SELECT key FROM meta", null).use { c -> buildList { while (c.moveToNext()) add(c.getString(0)) } }
        assertEquals(listOf("other"), keys)
    }

    @Test
    fun version15AddsTheAgentsColumnsAndDropsTheCursor() {
        val db = SQLiteDatabase.create(null)
        SCHEMA_V14.forEach(db::execSQL)
        db.execSQL("INSERT INTO meta (key, value) VALUES ('cursor', '123'), ('other', 'kept')")
        db.execSQL("INSERT INTO conversations (id, kind, lastSeq, createdAt) VALUES ('g', 'group', 0, 0)")
        db.execSQL("INSERT INTO members (conversationId, userId, role, joinedAt, lastReadSeq) VALUES ('g', 'me', 'admin', 0, 0)")

        Db.migrate(db, 14)

        assertNull("NULL until the server says", db.longOrNull("SELECT agentsBlocked FROM conversations WHERE id = 'g'"))
        assertEquals(0L, db.longOrNull("SELECT agentsBlocked FROM members WHERE conversationId = 'g'"))
        assertNull("the version 19 step runs too", db.stringOrNull("SELECT bijouId FROM conversations WHERE id = 'g'"))
        assertEquals(0L, db.longOf("SELECT COUNT(*) FROM bijoux"))
        val keys = db.rawQuery("SELECT key FROM meta", null).use { c -> buildList { while (c.moveToNext()) add(c.getString(0)) } }
        assertEquals(listOf("other"), keys)
    }

    /** A file at version 15 (agents) goes through 18 (saved marks) and 19 (Bijoux): both appear, the rows stay. */
    @Test
    fun version15GainsTheSavedMarksAndTheBijoux() {
        val db = SQLiteDatabase.create(null)
        SCHEMA_BEFORE_18.forEach(db::execSQL)
        db.execSQL("INSERT INTO meta (key, value) VALUES ('cursor', '123'), ('other', 'kept')")
        db.execSQL("INSERT INTO conversations (id, kind, lastSeq, createdAt, agentsBlocked) VALUES ('g', 'group', 0, 0, 1)")

        Db.migrate(db, 15)

        assertEquals(0L, db.longOf("SELECT COUNT(*) FROM saved_media"))
        assertEquals(0L, db.longOf("SELECT COUNT(*) FROM bijoux"))
        assertNull(db.stringOrNull("SELECT bijouId FROM conversations WHERE id = 'g'"))
        assertEquals("kept", 1L, db.longOrNull("SELECT agentsBlocked FROM conversations WHERE id = 'g'"))
        val keys = db.rawQuery("SELECT key FROM meta", null).use { c -> buildList { while (c.moveToNext()) add(c.getString(0)) } }
        assertEquals(listOf("other"), keys)
    }

    /**
     * Version 19 (Bijoux), after 18 so that a device already on 18 runs it: messages gain `bijou`, conversations
     * `bijouId`, the `bijoux` table appears; resync. The saved marks stay.
     */
    @Test
    fun version19AddsTheBijouColumnsAndTableAndDropsTheCursor() {
        val db = SQLiteDatabase.create(null)
        SCHEMA_V18.forEach(db::execSQL)
        db.execSQL("INSERT INTO meta (key, value) VALUES ('cursor', '123'), ('other', 'kept')")
        db.execSQL(
            """INSERT INTO messages (id, conversationId, authorId, kind, body, createdAt, status, localOrder, poll)
               VALUES ('m1', 'g', 'tom', 'text', 'Salut', 0, 'sent', 1, NULL)""",
        )
        db.execSQL("INSERT INTO conversations (id, kind, lastSeq, createdAt, agentsBlocked) VALUES ('g', 'group', 0, 0, 1)")
        db.execSQL("INSERT INTO saved_media (media_id, saved_at) VALUES ('media1', 0)")

        Db.migrate(db, 18)

        assertNull(db.stringOrNull("SELECT bijou FROM messages WHERE id = 'm1'"))
        assertNull(db.stringOrNull("SELECT bijouId FROM conversations WHERE id = 'g'"))
        assertEquals("kept", 1L, db.longOrNull("SELECT agentsBlocked FROM conversations WHERE id = 'g'"))
        assertEquals(0L, db.longOf("SELECT COUNT(*) FROM bijoux"))
        assertEquals("the saved marks stay", 1L, db.longOf("SELECT COUNT(*) FROM saved_media"))
        val keys = db.rawQuery("SELECT key FROM meta", null).use { c -> buildList { while (c.moveToNext()) add(c.getString(0)) } }
        assertEquals(listOf("other"), keys)
    }

    /** Version 21 (#261): members gain their nickname and title, NULL until the resync brings them. */
    @Test
    fun version21AddsTheNicknameColumnsAndDropsTheCursor() {
        val db = SQLiteDatabase.create(null)
        SCHEMA_V20.forEach(db::execSQL)
        db.execSQL("INSERT INTO meta (key, value) VALUES ('cursor', '123'), ('other', 'kept')")
        db.execSQL("INSERT INTO members (conversationId, userId, role, joinedAt, lastReadSeq, agentsBlocked) VALUES ('g', 'me', 'admin', 0, 0, 1)")

        Db.migrate(db, 20)

        assertNull(db.stringOrNull("SELECT nickname FROM members WHERE conversationId = 'g'"))
        assertNull(db.stringOrNull("SELECT title FROM members WHERE conversationId = 'g'"))
        assertEquals("kept", 1L, db.longOrNull("SELECT agentsBlocked FROM members WHERE conversationId = 'g'"))
        val keys = db.rawQuery("SELECT key FROM meta", null).use { c -> buildList { while (c.moveToNext()) add(c.getString(0)) } }
        assertEquals(listOf("other"), keys)
    }

    /** Version 18 (saved photos and files): the marks start empty; nothing synced is missing, so no resync. */
    @Test
    fun version18AddsTheSavedMarksAndKeepsTheCursor() {
        val v17 = object : SQLiteOpenHelper(context, name, null, 17) {
            override fun onCreate(db: SQLiteDatabase) = SCHEMA_BEFORE_18.forEach(db::execSQL)
            override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) = Unit
        }
        v17.writableDatabase.apply {
            execSQL("INSERT INTO meta (key, value) VALUES ('cursor', '42')")
            execSQL(
                """INSERT INTO messages (id, conversationId, seq, authorId, kind, body, mediaId, createdAt, status, localOrder)
                   VALUES ('m1', 'g', 1, 'tom', 'image', '', 'media1', 0, 'sent', 1)""",
            )
        }
        v17.close()
        val store = Store.onDisk(context, name)
        // Step 18 keeps the cursor; step 19 (Bijoux, run after it) asks for a snapshot.
        assertEquals(0L, store.cursor())
        assertEquals("media1", store.message("m1")?.mediaId)
        assertFalse(store.isSaved("media1"))
        store.markSaved("media1")
        assertTrue(store.isSaved("media1"))
    }

    /** Version 20 (#255): the calendar links start empty and the cached Bijoux stay; the cursor goes only because
     *  step 21 (nicknames, run after it) asks for a resync. */
    @Test
    fun version20AddsTheCalendarLinksAndKeepsTheBijoux() {
        val db = SQLiteDatabase.create(null)
        SCHEMA_V19.forEach(db::execSQL)
        db.execSQL("INSERT INTO meta (key, value) VALUES ('cursor', '123')")
        db.execSQL("INSERT INTO bijoux (id, json, startsAt) VALUES ('b1', '{}', 0)")

        Db.migrate(db, 19)

        assertEquals(0L, db.longOf("SELECT COUNT(*) FROM calendar_links"))
        assertNull(db.stringOrNull("SELECT value FROM meta WHERE key = 'cursor'"))
        assertEquals(1L, db.longOf("SELECT COUNT(*) FROM bijoux"))
    }

    private companion object {
        /** Version 25: [Db.SCHEMA] without the private translations, which version 26 creates (2026-11-07). */
        val SCHEMA_V25 = Db.SCHEMA - Db.PRIVATE_TRANSLATIONS_TABLE

        /** Version 24: [SCHEMA_V25] without the video columns, which version 25 adds (2026-11-12). */
        val SCHEMA_V24 = SCHEMA_V25.map { it.replace(VIDEO_COLUMN, "").replace(VIDEO_PATH_COLUMN, "") }

        /** Version 23: [SCHEMA_V24] without `translation`, which version 24 adds (2026-11-04). */
        val SCHEMA_V23 = SCHEMA_V24.map { it.replace(TRANSLATION_COLUMN, "") }

        /** Version 22: [SCHEMA_V23] without the group emoji, which version 23 adds. */
        val SCHEMA_V22 = SCHEMA_V23.map { it.replace(AVATAR_EMOJI_COLUMN, "") }

        /** Version 21: [SCHEMA_V22] without `remindAt`, which version 22 adds (#267). */
        val SCHEMA_V21 = SCHEMA_V22.map { it.replace(REMIND_AT_COLUMN, "") }

        /** Version 20: [SCHEMA_V21] without the members' nickname and title of version 21. */
        val SCHEMA_V20 = SCHEMA_V21.map { it.replace(NICKNAME_COLUMNS, "") }

        /** Added by version 21 (#261). */
        const val NICKNAME_COLUMNS = "nickname TEXT, title TEXT, "

        /** Version 19: [SCHEMA_V20] without the calendar links of version 20. */
        val SCHEMA_V19 = SCHEMA_V20 - Db.CALENDAR_LINKS_TABLE

        /** Version 18: [SCHEMA_V19] without the Bijoux columns and table of version 19. */
        val SCHEMA_V18 = SCHEMA_V19.filterNot { it.contains("CREATE TABLE IF NOT EXISTS bijoux") }
            .map { it.replace(BIJOU_COLUMN, "").replace(BIJOU_ID_COLUMN, "") }

        /** Versions 15 to 17: [SCHEMA_V18] but the saved marks, which version 18 creates. */
        val SCHEMA_BEFORE_18 = SCHEMA_V18 - Db.SAVED_MEDIA_TABLE

        /** Version 14: [SCHEMA_BEFORE_18] without the agents columns of version 15 (the member's first: it starts like the conversation's). */
        val SCHEMA_V14 = SCHEMA_BEFORE_18.map { it.replace("agentsBlocked INTEGER NOT NULL DEFAULT 0, ", "").replace(", agentsBlocked INTEGER", "") }

        /** Added by version 6. */
        const val OWNER_COLUMNS = ", ownerUserId TEXT, newMemberRole TEXT"

        /** Added by version 7. */
        const val VISIBILITY_COLUMN = ", visibility TEXT NOT NULL DEFAULT 'private'"

        /** Added by version 10. */
        const val MARKED_UNREAD_COLUMN = ", markedUnread INTEGER NOT NULL DEFAULT 0"

        /** Added by version 11. */
        const val AI_MEMORY_COLUMN = ", aiMemoryEnabled INTEGER"

        /** Added by version 12. */
        const val IMAGE_COLUMN = ", image TEXT"
        const val GIF_COLUMN = ", gifId TEXT"

        /** Added by version 13 (with the line break of [SCHEMA_V14]). */
        const val VIA_AGENT_COLUMN = ",\n               viaAgent INTEGER NOT NULL DEFAULT 0"

        /** Added by version 14. */
        const val POLL_COLUMN = ", poll TEXT"

        /** Added by version 19 (with the `bijoux` table). */
        const val BIJOU_COLUMN = ", bijou TEXT"
        const val BIJOU_ID_COLUMN = ", bijouId TEXT"

        /** Added by version 22. */
        const val REMIND_AT_COLUMN = ", remindAt INTEGER"

        /** Added by version 23. */
        const val AVATAR_EMOJI_COLUMN = ", avatarEmoji TEXT"

        /** Added by version 24. */
        const val TRANSLATION_COLUMN = ", translation TEXT"
        const val VIDEO_COLUMN = ", video TEXT"
        const val VIDEO_PATH_COLUMN = ", videoPath TEXT"
    }

    /** Version 21 had no `remindAt` (#267): it is added and the next sync is a snapshot, which fills it. */
    @Test
    fun version22AddsRemindAtAndResyncsFromZero() {
        val v21 = object : SQLiteOpenHelper(context, name, null, 21) {
            override fun onCreate(db: SQLiteDatabase) = SCHEMA_V21.forEach(db::execSQL)
            override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) = Unit
        }
        v21.writableDatabase.apply { execSQL("INSERT INTO meta (key, value) VALUES ('cursor', '42')") }
        v21.close()
        val store = Store.onDisk(context, name)
        assertEquals(0L, store.cursor())
        val at = java.time.Instant.parse("2027-10-21T12:30:00Z")
        store.applySnapshot(Make.snapshot(listOf(Make.message("m1", "g", 1).copy(remindAt = at))), cursor = 1)
        assertEquals(at, store.message("m1")?.remindAt)
        store.saveMessage(Make.message("m1", "g", 1))
        assertNull("message.updated after the reminder fired", store.message("m1")?.remindAt)
    }

    /** Version 22 had no group emoji: groups given one while it ran would keep the group symbol, so the next sync is a snapshot. */
    @Test
    fun version23AddsTheGroupEmojiAndResyncsFromZero() {
        val v22 = object : SQLiteOpenHelper(context, name, null, 22) {
            override fun onCreate(db: SQLiteDatabase) = SCHEMA_V22.forEach(db::execSQL)
            override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) = Unit
        }
        v22.writableDatabase.apply {
            execSQL("INSERT INTO meta (key, value) VALUES ('cursor', '42')")
            execSQL("INSERT INTO conversations (id, kind, title, avatarMediaId, lastSeq, createdAt) VALUES ('g', 'group', 'Famille', 'p1', 3, 0)")
        }
        v22.close()
        val store = Store.onDisk(context, name)
        assertEquals(0L, store.cursor())
        assertEquals("kept", "p1", store.conversation("g")?.avatarMediaId)
        assertNull(store.conversation("g")?.avatarEmoji)
        store.applySnapshot(Make.snapshot().let { it.copy(conversations = listOf(it.conversations[0].copy(avatarEmoji = "🏡"))) }, cursor = 1)
        assertEquals("🏡", store.conversation("g")?.avatarEmoji)
    }

    /** Version 23 had no `translation` (`/traduire`): it is added and the next sync is a snapshot, which fills it. */
    @Test
    fun version24AddsTheTranslationAndResyncsFromZero() {
        val v23 = object : SQLiteOpenHelper(context, name, null, 23) {
            override fun onCreate(db: SQLiteDatabase) = SCHEMA_V23.forEach(db::execSQL)
            override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) = Unit
        }
        v23.writableDatabase.apply { execSQL("INSERT INTO meta (key, value) VALUES ('cursor', '42')") }
        v23.close()
        val store = Store.onDisk(context, name)
        assertEquals(0L, store.cursor())
        val translation = com.riento.bije.kit.model.TranslationDto("own", "fr", "en", "🌐 Traduit du français", "On se voit samedi ?")
        store.applySnapshot(Make.snapshot(listOf(Make.message("m1", "g", 1).copy(translation = translation))), cursor = 1)
        assertEquals(translation, store.message("m1")?.translation)
        store.saveMessage(Make.message("m1", "g", 1).copy(editedAt = java.time.Instant.parse("2026-11-04T12:00:00Z")))
        assertNull("message.updated after an edit", store.message("m1")?.translation)
    }
    /** Version 24 had no `video`: it is added (and the outbox's `videoPath`), and the next sync is a snapshot, which fills it. */
    @Test
    fun version25AddsTheVideoAndResyncsFromZero() {
        val v24 = object : SQLiteOpenHelper(context, name, null, 24) {
            override fun onCreate(db: SQLiteDatabase) = SCHEMA_V24.forEach(db::execSQL)
            override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) = Unit
        }
        v24.writableDatabase.apply { execSQL("INSERT INTO meta (key, value) VALUES ('cursor', '42')") }
        v24.close()
        val store = Store.onDisk(context, name)
        assertEquals(0L, store.cursor())
        val video = com.riento.bije.kit.model.VideoDto(42_000, 720, 1280, 8_421_337, "video/mp4", poster = true)
        store.applySnapshot(Make.snapshot(listOf(Make.message("m1", "g", 1, kind = "video").copy(video = video))), cursor = 1)
        assertEquals(video, store.message("m1")?.video)
    }

    /** Version 25 had no private translations (« Traduire »): the table starts empty, the rows and the cursor stay. */
    @Test
    fun version26AddsThePrivateTranslationsAndKeepsTheCursor() {
        val v25 = object : SQLiteOpenHelper(context, name, null, 25) {
            override fun onCreate(db: SQLiteDatabase) = SCHEMA_V25.forEach(db::execSQL)
            override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) = Unit
        }
        v25.writableDatabase.apply {
            execSQL("INSERT INTO meta (key, value) VALUES ('cursor', '42')")
            execSQL("INSERT INTO saved_media (media_id, saved_at) VALUES ('media1', 0)")
        }
        v25.close()
        val store = Store.onDisk(context, name)
        assertEquals("no resync", 42L, store.cursor())
        assertTrue(store.isSaved("media1"))
        assertNull(store.privateTranslation("m1"))
        store.applySnapshot(Make.snapshot(listOf(Make.message("m1", "g", 1))), cursor = 43)
        val translation = com.riento.bije.kit.model.PrivateTranslationDto("m1", "fr", "en", "🌐 Traduit de l'anglais", "Bonjour")
        assertTrue(store.savePrivateTranslation(translation, store.message("m1")!!))
        assertEquals(translation, store.privateTranslation("m1"))
    }
}
