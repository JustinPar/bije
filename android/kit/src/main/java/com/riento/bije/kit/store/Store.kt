package com.riento.bije.kit.store

import android.content.Context
import android.database.sqlite.SQLiteDatabase
import com.riento.bije.kit.model.BijeJson
import com.riento.bije.kit.model.BijouCardDto
import com.riento.bije.kit.model.BijouDto
import com.riento.bije.kit.model.BijouStatus
import com.riento.bije.kit.model.ConversationQuickReactionsDto
import com.riento.bije.kit.model.ConversationWithMembers
import com.riento.bije.kit.model.EventDto
import com.riento.bije.kit.model.EventPayload
import com.riento.bije.kit.model.FileDto
import com.riento.bije.kit.model.ImageDto
import com.riento.bije.kit.model.MessageDto
import com.riento.bije.kit.model.MessagesPage
import com.riento.bije.kit.model.PrivateTranslationDto
import com.riento.bije.kit.model.QuickReactionsResponse
import com.riento.bije.kit.model.SettingsDto
import com.riento.bije.kit.model.Snapshot
import com.riento.bije.kit.model.UserDto
import com.riento.bije.kit.model.VideoDto
import com.riento.bije.kit.model.VoiceDto
import java.io.File
import java.time.Instant
import java.util.UUID
import java.util.concurrent.atomic.AtomicInteger

/** The store was wiped (logout, revoked session) after the writer captured its generation. */
class StoreWipedException : Exception("store wiped")

enum class ApplyOutcome {
    APPLIED,

    /** An event referenced a conversation this device does not know: redo `since=0`. */
    NEEDS_FULL_RESYNC,
}

private class NeedsFullResync : Exception()

/** Every outbox column but the JPEG, which is read apart by [blob] (it can exceed a cursor window). */
private const val OUTBOX_COLUMNS = "clientId, conversationId, kind, body, replyToId, mediaId, localOrder, file, gifId, videoPath"

/**
 * The local cache (BijeKit `Store`). The screens read only from here; the sync engine and the
 * outbox are the only writers of server data.
 */
class Store(val db: Db) {
    private val generationCounter = AtomicInteger(0)

    /**
     * Incremented by [wipeAll] inside its write transaction. A writer that captured it earlier
     * passes it back, and its writes then throw [StoreWipedException] instead of writing.
     */
    val generation: Int get() = generationCounter.get()

    private fun checkGeneration(expected: Int?) {
        if (expected != null && expected != generation) throw StoreWipedException()
    }

    companion object {
        fun inMemory() = Store(Db(null, null))

        /** `bije.sqlite` in the app's database directory. */
        fun onDisk(context: Context, name: String = "bije.sqlite") = Store(Db(context, name))
    }

    /** Closes the database file, before it is deleted (an account's logout, multi-server). */
    fun close() = db.close()

    // Meta

    fun meta(key: MetaKey): String? = db.read { it.stringOrNull("SELECT value FROM meta WHERE key = ?", key.key) }

    fun setMeta(key: MetaKey, value: String?) = db.write { setMeta(it, key, value) }

    private fun setMeta(d: SQLiteDatabase, key: MetaKey, value: String?) {
        if (value != null) d.exec("INSERT OR REPLACE INTO meta (key, value) VALUES (?, ?)", key.key, value)
        else d.exec("DELETE FROM meta WHERE key = ?", key.key)
    }

    fun cursor(): Long = meta(MetaKey.CURSOR)?.toLongOrNull() ?: 0

    // Simple reads

    fun message(id: String): MessageRecord? = db.read { it.one("SELECT * FROM messages WHERE id = ?", id, map = MessageRecord::from) }
    fun conversation(id: String): ConversationRecord? =
        db.read { it.one("SELECT * FROM conversations WHERE id = ?", id, map = ConversationRecord::from) }
    fun user(id: String): UserRecord? = db.read { it.one("SELECT * FROM users WHERE id = ?", id, map = UserRecord::from) }
    fun outboxItem(clientId: String): OutboxRecord? = db.read { d ->
        d.one("SELECT $OUTBOX_COLUMNS FROM outbox WHERE clientId = ?", clientId, map = OutboxRecord::from)?.withImage(d)
    }

    fun lastReadSeq(conversationId: String, userId: String): Long? =
        db.read { it.longOrNull("SELECT lastReadSeq FROM members WHERE conversationId = ? AND userId = ?", conversationId, userId) }

    // Purges

    /** `sync_reset`: drop the mirror and the cursor. Keeps the outbox, the unacknowledged messages and the session meta. */
    fun purgeMirror(generation: Int? = null) = db.write { d ->
        checkGeneration(generation)
        d.exec("DELETE FROM users")
        d.exec("DELETE FROM conversations")
        d.exec("DELETE FROM members")
        d.exec("DELETE FROM reactions")
        d.exec("DELETE FROM messages WHERE status = 'sent'")
        d.exec("DELETE FROM bijoux")
        setMeta(d, MetaKey.CURSOR, null)
    }

    /**
     * Logout or revoked session: everything goes (the saved marks, calendar links and private translations too: they
     * belong to the account), except the server URL the user chose.
     */
    fun wipeAll() = db.write { d ->
        deleteOutboxVideos(d, "1 = 1")
        for (table in listOf(
            "users", "conversations", "members", "messages", "reactions", "outbox", "bijoux", "saved_media", "calendar_links",
            "private_translations",
        )) {
            d.exec("DELETE FROM $table")
        }
        d.exec("DELETE FROM meta WHERE key <> ?", MetaKey.SERVER_URL.key)
        generationCounter.incrementAndGet()
    }

    // Shared write helpers (inside write transactions)

    private fun nextLocalOrder(d: SQLiteDatabase) = d.longOf("SELECT MAX(localOrder) FROM messages") + 1

    /**
     * Inserts or replaces a server message. A local unacknowledged row with the same
     * (author, client_id) is replaced, never duplicated, and its outbox entry is dropped.
     * Keeps the conversation's `lastSeq` at least the message's `seq`.
     */
    private fun upsertMessage(d: SQLiteDatabase, dto: MessageDto) {
        var localOrder = d.longOrNull("SELECT localOrder FROM messages WHERE id = ?", dto.id)
        if (dto.clientId != null) {
            val local = d.one(
                "SELECT * FROM messages WHERE authorId = ? AND clientId = ? AND id <> ?", dto.authorId, dto.clientId, dto.id,
                map = MessageRecord::from,
            )
            if (local != null) {
                localOrder = localOrder ?: local.localOrder
                d.exec("DELETE FROM messages WHERE id = ?", local.id)
            }
            deleteOutboxVideos(d, "clientId = ?", dto.clientId)
            d.exec("DELETE FROM outbox WHERE clientId = ?", dto.clientId)
        }
        var record = MessageRecord.of(dto, localOrder ?: nextLocalOrder(d))
        val stored by lazy { d.one("SELECT * FROM messages WHERE id = ?", dto.id, map = MessageRecord::from) }
        // A shared event carries no `my_votes`: keep the ones I knew.
        val poll = record.poll
        if (poll != null && poll.myVotes == null) {
            val known = stored?.poll?.myVotes
            if (known != null) record = record.copy(poll = poll.copy(myVotes = known))
        }
        record.bijou?.let { card -> record = record.copy(bijou = mergedCard(d, card, stored?.bijou)) }
        d.save("messages", record.values())
        forgetStalePrivateTranslation(d, dto)
        d.exec("UPDATE conversations SET lastSeq = MAX(lastSeq, ?) WHERE id = ?", dto.seq, dto.conversationId)
    }

    /**
     * A card as received, merged with the one I hold. Shared events carry no `my_status` (not the same as an explicit
     * null): the known answer stays, or else the cached Bijou's. They also always carry the reduced card of a private
     * Bijou (`visible = false`): it never replaces a full one I hold, the session refetches the Bijou and refreshes it.
     */
    private fun mergedCard(d: SQLiteDatabase, card: BijouCardDto, known: BijouCardDto?): BijouCardDto {
        val held = known?.takeIf { it.id == card.id }
        if (held != null && !card.visible && held.visible) return held
        if (card.hasMyStatus) return card
        if (held != null && held.hasMyStatus) return card.copy(myStatus = held.myStatus)
        // A new card (a public Bijou's, shared by event): my answer comes from the Bijou I hold, when I hold it.
        val cached = d.one("SELECT * FROM bijoux WHERE id = ?", card.id, map = BijouRows::from) ?: return card
        return card.copy(myStatus = cached.myStatus)
    }

    /**
     * « Traduire » (2026-11-07): my translation of [dto]'s message is forgotten once the message is deleted, edited or
     * holds another text than the one it was made from (a `message.updated`, or a snapshot after a resync).
     */
    private fun forgetStalePrivateTranslation(d: SQLiteDatabase, dto: MessageDto) {
        val madeFrom = d.one("SELECT body, editedAt FROM private_translations WHERE messageId = ?", dto.id) { c ->
            c.str("body") to c.longOrNull("editedAt")
        } ?: return
        if (dto.deletedAt != null || madeFrom.first != dto.body || madeFrom.second != dto.editedAt?.toEpochMilli()) {
            d.exec("DELETE FROM private_translations WHERE messageId = ?", dto.id)
        }
    }

    /** Removes a conversation and everything hanging off it (left or removed from a group). */
    private fun deleteConversation(d: SQLiteDatabase, id: String) {
        d.exec("DELETE FROM reactions WHERE messageId IN (SELECT id FROM messages WHERE conversationId = ?)", id)
        d.exec("DELETE FROM private_translations WHERE messageId IN (SELECT id FROM messages WHERE conversationId = ?)", id)
        d.exec("DELETE FROM messages WHERE conversationId = ?", id)
        d.exec("DELETE FROM members WHERE conversationId = ?", id)
        deleteOutboxVideos(d, "conversationId = ?", id)
        d.exec("DELETE FROM outbox WHERE conversationId = ?", id)
        d.exec("DELETE FROM conversations WHERE id = ?", id)
    }

    private fun raiseReadSeq(d: SQLiteDatabase, conversationId: String, userId: String, seq: Long) =
        d.exec("UPDATE members SET lastReadSeq = MAX(lastReadSeq, ?) WHERE conversationId = ? AND userId = ?", seq, conversationId, userId)

    private fun exists(d: SQLiteDatabase, table: String, id: String) = d.longOf("SELECT COUNT(*) FROM $table WHERE id = ?", id) > 0

    // Direct writes of API results

    fun saveUsers(users: List<UserDto>) = db.write { d -> users.forEach { d.save("users", UserRecord.of(it).values()) } }

    fun saveConversation(conversation: ConversationWithMembers) = db.write { d ->
        d.save("conversations", ConversationRecord.of(conversation.conversation).values())
        conversation.members.forEach { d.save("members", MemberRecord.of(it).values()) }
    }

    fun saveConversation(conversation: com.riento.bije.kit.model.ConversationDto) =
        db.write { d -> d.save("conversations", ConversationRecord.of(conversation).values()) }

    /** Applies an edit or delete answer at once (the `message.updated` event follows anyway). */
    fun saveMessage(message: MessageDto) = db.write { d -> if (exists(d, "messages", message.id)) upsertMessage(d, message) }

    /** A message the server just created for me (a poll): stored at once, the `message.new` event follows. */
    fun insertMessage(message: MessageDto) = db.write { d -> upsertMessage(d, message) }

    /** Older history from `GET /conversations/{id}/messages?before=`. */
    fun saveHistory(page: MessagesPage) = db.write { d ->
        page.messages.forEach { upsertMessage(d, it) }
        page.reactions.forEach { d.save("reactions", ReactionRecord.of(it).values()) }
    }

    /**
     * My `PUT …/read` succeeded with the server's [seq]: the read seq rises (it never decreases) and
     * my « non lu » mark goes, like on the server.
     */
    fun setRead(conversationId: String, userId: String, seq: Long) = db.write { d ->
        raiseReadSeq(d, conversationId, userId, seq)
        d.exec("UPDATE members SET markedUnread = 0 WHERE conversationId = ? AND userId = ?", conversationId, userId)
    }

    /** « Marquer comme non lu » applied at once (the `member.updated` event follows anyway). */
    fun setMarkedUnread(conversationId: String, userId: String, marked: Boolean) = db.write {
        it.exec("UPDATE members SET markedUnread = ? WHERE conversationId = ? AND userId = ?", marked, conversationId, userId)
    }

    fun setMuted(conversationId: String, userId: String, until: Instant?) = db.write {
        it.exec("UPDATE members SET mutedUntil = ? WHERE conversationId = ? AND userId = ?", until?.toEpochMilli(), conversationId, userId)
    }

    fun setReaction(messageId: String, userId: String, emoji: String, on: Boolean, now: Instant = Instant.now()) = db.write { d ->
        if (on) d.save("reactions", ReactionRecord(messageId, userId, emoji, now).values())
        else d.exec("DELETE FROM reactions WHERE messageId = ? AND userId = ? AND emoji = ?", messageId, userId, emoji)
    }

    // Snapshot and events

    /**
     * `since=0` answer. Replaces users, conversations and members; upserts the snapshot's messages
     * (older cached history of conversations still present is kept); replaces the reactions of those
     * messages; drops conversations the user is no longer in. Stores `cursor`. One transaction.
     */
    fun applySnapshot(snapshot: Snapshot, cursor: Long, generation: Int? = null) = db.write { d ->
        checkGeneration(generation)
        val keep = snapshot.conversations.map { it.id }.toSet()
        d.strings("SELECT id FROM conversations").filterNot { it in keep }.forEach { deleteConversation(d, it) }
        d.exec("DELETE FROM users")
        snapshot.users.forEach { d.save("users", UserRecord.of(it).values()) }
        snapshot.conversations.forEach { d.save("conversations", ConversationRecord.of(it).values()) }
        d.exec("DELETE FROM members")
        snapshot.members.forEach { d.save("members", MemberRecord.of(it).values()) }
        snapshot.messages.forEach { upsertMessage(d, it) }
        snapshot.messages.map { it.id }.chunked(500).forEach { ids ->
            d.exec("DELETE FROM reactions WHERE messageId IN (${marks(ids.size)})", *ids.toTypedArray())
        }
        snapshot.reactions.forEach { d.save("reactions", ReactionRecord.of(it).values()) }
        setMeta(d, MetaKey.CURSOR, cursor.toString())
    }

    /**
     * Incremental events, in id order, in one transaction together with the new cursor. Returns
     * [ApplyOutcome.NEEDS_FULL_RESYNC] (and writes nothing) when an event targets an unknown
     * conversation that no later `conversation.updated` of the same batch creates.
     */
    fun applyEvents(events: List<EventDto>, cursor: Long, me: String, generation: Int? = null): ApplyOutcome = try {
        db.write { d ->
            checkGeneration(generation)
            val createdLater = events.mapNotNull { (it.payload as? EventPayload.ConversationUpdated)?.bundle?.conversation?.id }.toSet()
            events.sortedBy { it.id }.forEach { apply(d, it, me, createdLater) }
            setMeta(d, MetaKey.CURSOR, cursor.toString())
        }
        ApplyOutcome.APPLIED
    } catch (_: NeedsFullResync) {
        ApplyOutcome.NEEDS_FULL_RESYNC
    }

    private fun apply(d: SQLiteDatabase, event: EventDto, me: String, createdLater: Set<String>) {
        when (val p = event.payload) {
            is EventPayload.ConversationUpdated -> {
                d.save("conversations", ConversationRecord.of(p.bundle.conversation).values())
                p.bundle.members.orEmpty().forEach { d.save("members", MemberRecord.of(it).values()) }
                p.bundle.messages.orEmpty().forEach { upsertMessage(d, it) }
                p.bundle.reactions.orEmpty().forEach { d.save("reactions", ReactionRecord.of(it).values()) }
                return
            }
            is EventPayload.UserUpdated -> return d.save("users", UserRecord.of(p.user).values())
            is EventPayload.MemberRemoved -> {
                if (p.removed.userId == me) deleteConversation(d, p.removed.conversationId)
                else d.exec("DELETE FROM members WHERE conversationId = ? AND userId = ?", p.removed.conversationId, p.removed.userId)
                return
            }
            is EventPayload.MemberAdded -> {
                // For "someone added me", member.added precedes the bundle: no row yet, no resync.
                d.save("users", UserRecord.of(p.added.user).values())
                d.save("members", MemberRecord.of(p.added.member).values())
                return
            }
            // The sync engine refetches GET /quick-reactions and GET /settings after the batch; the AI memory, the
            // public groups, and the Bijoux and the suggestions (the session reads them again) are not stored.
            EventPayload.QuickReactionsChanged, EventPayload.SettingsChanged, EventPayload.PublicGroupsChanged, EventPayload.ServerUpdated,
            is EventPayload.AiMemoryChanged, is EventPayload.BijouChanged, is EventPayload.BijouSuggestionChanged,
            is EventPayload.Unknown -> return
            // Private to me, without a conversation id: my answers to a poll I hold.
            is EventPayload.PollVoted -> {
                val record = d.one("SELECT * FROM messages WHERE id = ?", p.voted.messageId, map = MessageRecord::from) ?: return
                val poll = record.poll ?: return
                d.save("messages", record.copy(poll = poll.copy(myVotes = p.voted.optionIds)).values())
                return
            }
            else -> Unit
        }
        val conversationId = event.conversationId ?: return
        if (!exists(d, "conversations", conversationId)) {
            if (conversationId in createdLater) return // the bundle later in this batch covers it
            throw NeedsFullResync()
        }
        when (val p = event.payload) {
            is EventPayload.MessageNew -> upsertMessage(d, p.message)
            // An edit of a message older than the cache: nothing to update.
            is EventPayload.MessageUpdated -> if (exists(d, "messages", p.message.id)) upsertMessage(d, p.message)
            is EventPayload.ReactionSet -> if (exists(d, "messages", p.reaction.messageId)) {
                d.save("reactions", ReactionRecord(p.reaction.messageId, p.reaction.userId, p.reaction.emoji, event.createdAt).values())
            }
            is EventPayload.ReactionUnset -> d.exec(
                "DELETE FROM reactions WHERE messageId = ? AND userId = ? AND emoji = ?",
                p.reaction.messageId, p.reaction.userId, p.reaction.emoji,
            )
            is EventPayload.ReadUpdated -> raiseReadSeq(d, p.read.conversationId, p.read.userId, p.read.seq)
            is EventPayload.MemberUpdated -> d.save("members", MemberRecord.of(p.updated.member).values())
            else -> Unit
        }
    }

    // Outbox

    /** Optimistic text send: a pending message row (shown at once) plus its outbox entry. Returns the client id. */
    fun enqueueText(conversationId: String, body: String, replyToId: String?, authorId: String, now: Instant = Instant.now()) =
        enqueue(conversationId, "text", body, null, replyToId, authorId, now)

    /** Optimistic photo send. [jpeg] stays in the outbox until the upload succeeds, so a relaunch can resume. */
    fun enqueueImage(
        conversationId: String, jpeg: ByteArray, caption: String, replyToId: String?, authorId: String, image: ImageDto? = null,
        now: Instant = Instant.now(),
    ) = enqueue(conversationId, "image", caption, jpeg, replyToId, authorId, now, image = image)

    /** A GIF chosen in the picker (#13): no bytes, no caption; the pending bubble shows the preview of [gifId]. */
    fun enqueueGif(
        conversationId: String, gifId: String, width: Int, height: Int, replyToId: String?, authorId: String, now: Instant = Instant.now(),
    ) = enqueue(
        conversationId, "image", "", null, replyToId, authorId, now,
        image = ImageDto("image/webp", width, height, animated = true), gifId = gifId,
    )

    /** Optimistic voice send (#14): the m4a waits in the outbox until uploaded; the pending bubble shows [durationMs]. */
    fun enqueueVoice(
        conversationId: String, audio: ByteArray, durationMs: Long, replyToId: String?, authorId: String, now: Instant = Instant.now(),
    ) = enqueue(conversationId, "voice", "", audio, replyToId, authorId, now, VoiceDto(durationMs))

    /**
     * Optimistic file send: a copy of the file's bytes waits in the outbox until uploaded (the picked
     * document may not stay readable); the pending bubble shows [name], the size and [mime].
     */
    fun enqueueFile(
        conversationId: String, data: ByteArray, name: String, mime: String, caption: String, replyToId: String?, authorId: String,
        now: Instant = Instant.now(),
    ) = enqueue(conversationId, "file", caption, data, replyToId, authorId, now, file = FileDto(name, data.size.toLong(), mime))

    /**
     * Optimistic video send (2026-11-12): [videoPath] is the compressed MP4 already copied in the app's storage, uploaded
     * from there and deleted once the outbox entry goes; [poster] (JPEG) is shown by the pending bubble.
     */
    fun enqueueVideo(
        conversationId: String, videoPath: String, poster: ByteArray?, video: VideoDto, caption: String, replyToId: String?,
        authorId: String, now: Instant = Instant.now(),
    ) = enqueue(conversationId, "video", caption, poster, replyToId, authorId, now, video = video, videoPath = videoPath)

    private fun enqueue(
        conversationId: String, kind: String, body: String, imageData: ByteArray?, replyToId: String?, authorId: String, now: Instant,
        voice: VoiceDto? = null, file: FileDto? = null, image: ImageDto? = null, gifId: String? = null, video: VideoDto? = null,
        videoPath: String? = null,
    ): String {
        val clientId = UUID.randomUUID().toString().lowercase()
        db.write { d ->
            val order = nextLocalOrder(d)
            d.save(
                "messages",
                MessageRecord.pending(clientId, conversationId, authorId, kind, body, replyToId, now, order, voice, file, image, video).values(),
            )
            d.save("outbox", OutboxRecord(clientId, conversationId, kind, body, replyToId, imageData, null, order, file, gifId, videoPath).values())
        }
        return clientId
    }

    /**
     * The videos of [dir] that no outbox entry needs any more (a crash between the copy and the queue, an older
     * cleanup missed): deleted. The files of the entries still queued stay.
     */
    fun pruneOutboxVideos(dir: File) {
        val kept = db.read { d -> d.strings("SELECT videoPath FROM outbox WHERE videoPath IS NOT NULL") }.map { File(it).absolutePath }.toSet()
        dir.listFiles()?.filter { it.isFile && it.absolutePath !in kept }?.forEach { it.delete() }
    }

    /** The video files of the outbox entries matching [where], deleted before the entries themselves. */
    private fun deleteOutboxVideos(d: SQLiteDatabase, where: String, vararg values: Any?) {
        d.strings("SELECT videoPath FROM outbox WHERE videoPath IS NOT NULL AND $where", *values).forEach { runCatching { File(it).delete() } }
    }

    /** Oldest outbox entry whose message is still pending (failed ones wait for a retry). */
    fun nextPendingOutboxItem(): OutboxRecord? = db.read {
        it.one(
            """SELECT ${OUTBOX_COLUMNS.split(", ").joinToString(", ") { c -> "outbox.$c" }} FROM outbox
               JOIN messages ON messages.clientId = outbox.clientId AND messages.status = 'pending'
               ORDER BY outbox.localOrder LIMIT 1""",
            map = OutboxRecord::from,
        )?.withImage(it)
    }

    /** Upload done: keep the media id on the outbox entry and on the pending bubble. */
    fun setOutboxMedia(clientId: String, mediaId: String) = db.write { d ->
        d.exec("UPDATE outbox SET mediaId = ? WHERE clientId = ?", mediaId, clientId)
        d.exec("UPDATE messages SET mediaId = ? WHERE clientId = ? AND status <> 'sent'", mediaId, clientId)
    }

    /** Server acknowledged: the pending row becomes the server row. */
    fun completeOutbox(clientId: String, message: MessageDto) = db.write { d ->
        deleteOutboxVideos(d, "clientId = ?", clientId)
        upsertMessage(d, message)
        d.exec("DELETE FROM outbox WHERE clientId = ?", clientId)
    }

    /** Definitive 4xx: the message shows as failed with a retry button; the outbox entry is kept. */
    fun failOutbox(clientId: String) =
        db.write { it.exec("UPDATE messages SET status = 'failed' WHERE clientId = ? AND status = 'pending'", clientId) }

    /** « Réessayer »: back to pending, moved to the end of the queue (and of the conversation). */
    fun retryOutbox(clientId: String) = db.write { d ->
        val order = nextLocalOrder(d)
        d.exec("UPDATE messages SET status = 'pending', localOrder = ? WHERE clientId = ? AND status = 'failed'", order, clientId)
        d.exec("UPDATE outbox SET localOrder = ? WHERE clientId = ?", order, clientId)
    }

    /** Abandon a failed send (« Supprimer » on a failed bubble). */
    fun discardOutbox(clientId: String) = db.write { d ->
        deleteOutboxVideos(d, "clientId = ?", clientId)
        d.exec("DELETE FROM outbox WHERE clientId = ?", clientId)
        d.exec("DELETE FROM messages WHERE clientId = ? AND status <> 'sent'", clientId)
    }

    /** JPEG of a photo that is still uploading, for the optimistic bubble. */
    fun pendingImageData(clientId: String): ByteArray? =
        db.read { it.blob("outbox", "imageData", "clientId", clientId) }

    private fun OutboxRecord.withImage(d: SQLiteDatabase) = copy(imageData = d.blob("outbox", "imageData", "clientId", clientId))

    // Bijoux

    /** One cached Bijou (the detail page), past or upcoming. */
    fun bijou(id: String): BijouDto? = db.read { Queries.bijou(it, id) }

    fun bijoux(whenParam: String, now: Instant = Instant.now()): List<BijouDto> = db.read { Queries.bijoux(it, whenParam, now) }

    /**
     * Bijoux the server just answered (`GET /bijoux`, `GET /bijoux/{id}`, every Bijou route), stored with the cards of
     * those Bijoux refreshed from them: the answer is the reader's, so a reduced card is filled in. [replacing]: the
     * cached Bijoux of that list missing from [bijoux] are removed (a fresh first page replaces the cache).
     */
    fun saveBijoux(bijoux: List<BijouDto>, replacing: String? = null, now: Instant = Instant.now(), generation: Int? = null) = db.write { d ->
        checkGeneration(generation)
        if (replacing != null) {
            val keep = bijoux.map { it.id }.toSet()
            Queries.bijoux(d, replacing, now).filterNot { it.id in keep }.forEach { d.exec("DELETE FROM bijoux WHERE id = ?", it.id) }
        }
        bijoux.forEach { d.save("bijoux", BijouRows.values(it)) }
        val byId = bijoux.associateBy { it.id }
        rewriteCards(d) { card ->
            val bijou = byId[card.id] ?: return@rewriteCards null
            card.copy(
                title = bijou.title, startsAt = bijou.startsAt, endsAt = bijou.endsAt, location = bijou.location,
                banner = bijou.banner, visibility = bijou.visibility, cancelled = bijou.cancelledAt != null, counts = bijou.counts,
                goingPreview = bijou.responses.filter { it.status == BijouStatus.GOING }.take(3).map { it.userId },
                visible = true, myStatus = bijou.myStatus,
            )
        }
    }

    /**
     * The Bijou is gone for me (404): its cached copy goes, and its cards fall back to the reduced one
     * (« 🔒 Sur invitation »).
     */
    fun deleteBijou(id: String) = db.write { d ->
        d.exec("DELETE FROM bijoux WHERE id = ?", id)
        rewriteCards(d) { card ->
            if (card.id != id || !card.visible) null
            else card.copy(visible = false, location = null, endsAt = null, counts = null, goingPreview = emptyList())
        }
    }

    /**
     * My answer to a Bijou, applied at once to every card of it and to the cached Bijou (cards come from events that
     * carry no `my_status`; the `message.updated` events follow anyway).
     */
    fun applyMyBijouStatus(bijouId: String, status: String?) = db.write { d ->
        rewriteCards(d) { card -> if (card.id == bijouId) card.copy(myStatus = status) else null }
        d.one("SELECT * FROM bijoux WHERE id = ?", bijouId, map = BijouRows::from)?.let { d.save("bijoux", BijouRows.values(it.copy(myStatus = status))) }
    }

    /** Applies [change] to every stored Bijou card; null leaves the card as it is. */
    private fun rewriteCards(d: SQLiteDatabase, change: (BijouCardDto) -> BijouCardDto?) {
        d.all("SELECT * FROM messages WHERE kind = 'bijou' AND bijou IS NOT NULL", map = MessageRecord::from).forEach { message ->
            val card = message.bijou ?: return@forEach
            val changed = change(card) ?: return@forEach
            if (changed != card) d.save("messages", message.copy(bijou = changed).values())
        }
    }

    // Quick reactions

    /** `GET /quick-reactions` answer: replaces my mirrored lists and records that the server has them. */
    fun replaceQuickReactionPrefs(response: QuickReactionsResponse, generation: Int? = null) = db.write { d ->
        checkGeneration(generation)
        writeQuickReactionPrefs(d, response)
        setMeta(d, MetaKey.QUICK_REACTIONS_SUPPORTED, "1")
    }

    /** The server has no quick-reaction routes: forget my lists and hide the settings. */
    fun markQuickReactionsUnsupported(generation: Int? = null) = db.write { d ->
        checkGeneration(generation)
        setMeta(d, MetaKey.QUICK_REACTION_PREFS, null)
        setMeta(d, MetaKey.QUICK_REACTIONS_SUPPORTED, null)
    }

    fun quickReactionPrefs(): QuickReactionsResponse = db.read { quickReactionPrefs(it) }

    /** Puts my lists back as they were before an edit the server refused. */
    fun restoreQuickReactionPrefs(prefs: QuickReactionsResponse) = db.write { writeQuickReactionPrefs(it, prefs) }

    /** Writes one of my own lists at once: [conversationId] null for my general list. */
    fun setQuickReactionPref(emojis: List<String>?, conversationId: String?) = db.write { d ->
        val prefs = quickReactionPrefs(d)
        val updated = if (conversationId == null) prefs.copy(global = emojis) else prefs.copy(
            conversations = prefs.conversations.filterNot { it.conversationId == conversationId } +
                listOfNotNull(emojis?.let { ConversationQuickReactionsDto(conversationId, it) }),
        )
        writeQuickReactionPrefs(d, updated)
    }

    private fun writeQuickReactionPrefs(d: SQLiteDatabase, prefs: QuickReactionsResponse) =
        setMeta(d, MetaKey.QUICK_REACTION_PREFS, BijeJson.encodeToString(QuickReactionsResponse.serializer(), prefs))

    // Settings

    /** My settings as the server holds them (`GET /settings`, `PATCH /settings`), or as just changed here. */
    fun replaceSettings(settings: SettingsDto, generation: Int? = null) = db.write { d ->
        checkGeneration(generation)
        setMeta(d, MetaKey.SETTINGS, BijeJson.encodeToString(SettingsDto.serializer(), settings))
    }

    /** The server has no settings route: the defaults apply and the screens hide the toggles. */
    fun markSettingsUnsupported(generation: Int? = null) = db.write { d ->
        checkGeneration(generation)
        setMeta(d, MetaKey.SETTINGS, null)
    }

    /** null before the server answered, and on a server older than settings. */
    fun settings(): SettingsDto? = db.read { storedSettings(it) }

    /** Puts my settings back as they were before a change the server refused. */
    fun restoreSettings(settings: SettingsDto?) =
        if (settings != null) replaceSettings(settings) else markSettingsUnsupported()

    // Saved photos and files (spec 2026-10-20-media-links-files-design.md): this device's marks, for this account

    /** [mediaId] was just saved to this device (gallery or « Téléchargements »): its « déjà enregistrée » mark. */
    fun markSaved(mediaId: String, now: Instant = Instant.now(), generation: Int? = null) = db.write { d ->
        checkGeneration(generation)
        d.exec("INSERT OR REPLACE INTO saved_media (media_id, saved_at) VALUES (?, ?)", mediaId, now.toEpochMilli())
    }

    fun isSaved(mediaId: String): Boolean = db.read { it.longOf("SELECT COUNT(*) FROM saved_media WHERE media_id = ?", mediaId) > 0 }

    // Calendar links (spec 2026-10-21-bijou-calendar-sync-design.md): the Bijoux 📅 put in this phone's calendar

    fun calendarLink(bijouId: String): CalendarLink? = db.read { Queries.calendarLink(it, bijouId) }

    fun calendarLinks(): List<CalendarLink> = db.read { Queries.calendarLinks(it) }

    /** Added, attached or rewritten: [link] is what the calendar holds now. */
    fun saveCalendarLink(link: CalendarLink, generation: Int? = null) = db.write { d ->
        checkGeneration(generation)
        d.exec("INSERT OR REPLACE INTO calendar_links (bijou_id, event_id, fingerprint) VALUES (?, ?, ?)", link.bijouId, link.eventId, link.fingerprint)
    }

    fun deleteCalendarLink(bijouId: String) = db.write { it.exec("DELETE FROM calendar_links WHERE bijou_id = ?", bijouId) }

    // Private translations (« Traduire », 2026-11-07): this device's, for this account

    fun privateTranslation(messageId: String): PrivateTranslationDto? = db.read { Queries.privateTranslation(it, messageId) }

    /**
     * Keeps [translation], made from the message as [madeFrom] held it. Dropped (false) when the message is gone,
     * deleted, or edited since: its translation would show a text it no longer has.
     */
    fun savePrivateTranslation(translation: PrivateTranslationDto, madeFrom: MessageRecord, generation: Int? = null): Boolean = db.write { d ->
        checkGeneration(generation)
        val now = d.one("SELECT * FROM messages WHERE id = ?", translation.messageId, map = MessageRecord::from)
        if (now == null || now.isDeleted || now.body != madeFrom.body || now.editedAt != madeFrom.editedAt) return@write false
        d.exec(
            "INSERT OR REPLACE INTO private_translations (messageId, json, body, editedAt) VALUES (?, ?, ?, ?)",
            translation.messageId, BijeJson.encodeToString(PrivateTranslationDto.serializer(), translation), now.body,
            now.editedAt?.toEpochMilli(),
        )
        true
    }

    /** « Masquer la traduction »: the bubble shows the message again. */
    fun deletePrivateTranslation(messageId: String) =
        db.write { it.exec("DELETE FROM private_translations WHERE messageId = ?", messageId) }
}

/** My settings as last mirrored from the server (null before the first answer, or if unreadable). */
internal fun storedSettings(d: SQLiteDatabase): SettingsDto? =
    d.stringOrNull("SELECT value FROM meta WHERE key = ?", MetaKey.SETTINGS.key)
        ?.let { runCatching { BijeJson.decodeFromString(SettingsDto.serializer(), it) }.getOrNull() }

/** My own quick-reaction lists as last mirrored from the server (none before the first answer). */
internal fun quickReactionPrefs(d: SQLiteDatabase): QuickReactionsResponse =
    d.stringOrNull("SELECT value FROM meta WHERE key = ?", MetaKey.QUICK_REACTION_PREFS.key)
        ?.let { runCatching { BijeJson.decodeFromString(QuickReactionsResponse.serializer(), it) }.getOrNull() }
        ?: QuickReactionsResponse()
