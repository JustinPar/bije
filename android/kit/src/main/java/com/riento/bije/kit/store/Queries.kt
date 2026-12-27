package com.riento.bije.kit.store

import android.database.sqlite.SQLiteDatabase
import com.riento.bije.kit.model.BijouDto
import com.riento.bije.kit.model.BijouWhen
import com.riento.bije.kit.model.BotUser
import com.riento.bije.kit.model.BijeJson
import com.riento.bije.kit.model.MessageDto
import com.riento.bije.kit.model.PrivateTranslationDto
import com.riento.bije.kit.model.QuickReactionsResponse
import com.riento.bije.kit.model.SettingsDto
import com.riento.bije.kit.presentation.BijouRules
import com.riento.bije.kit.presentation.ConversationKind
import com.riento.bije.kit.presentation.FileAttachment
import com.riento.bije.kit.presentation.MemberName
import com.riento.bije.kit.presentation.Mentions
import com.riento.bije.kit.presentation.memberName
import com.riento.bije.kit.presentation.GifText
import com.riento.bije.kit.presentation.LocalAlert
import com.riento.bije.kit.presentation.MarkUnread
import com.riento.bije.kit.presentation.MarkdownDocument
import com.riento.bije.kit.presentation.SelfConversation
import com.riento.bije.kit.presentation.PollRules
import com.riento.bije.kit.presentation.QuickReactions
import com.riento.bije.kit.presentation.ReactionSummary
import com.riento.bije.kit.presentation.ReadBy
import com.riento.bije.kit.presentation.ReadNotifications
import com.riento.bije.kit.presentation.SearchContext
import com.riento.bije.kit.presentation.ShareSuggestions
import com.riento.bije.kit.presentation.Voice
import com.riento.bije.kit.presentation.VideoRules
import kotlinx.coroutines.flow.Flow
import java.time.Instant

/*
 * Read models for the screens (BijeKit `Queries.swift`). Each is a pure function of the database,
 * so screens observe them through the `Store.observe…` flows at the end of this file.
 */

data class MessagePreview(
    val text: String,
    val isMine: Boolean,
    val authorName: String?,
    val date: Instant,
    val status: DeliveryStatus,
)

data class ConversationListItem(
    val id: String,
    val isGroup: Boolean,
    val title: String,
    /** Group avatar, or the other person's avatar in a direct conversation. */
    val avatarMediaId: String?,
    val unreadCount: Long,
    val isMuted: Boolean,
    val lastMessage: MessagePreview?,
    val lastActivity: Instant,
    /** Direct message, private or public group (#15): the icon before the title. */
    val kind: ConversationKind = if (isGroup) ConversationKind.PrivateGroup else ConversationKind.Direct,
    /** I marked it « non lu » (see [MarkUnread]): a dot when nothing is unread. */
    val markedUnread: Boolean = false,
    /** A group's emoji, drawn when it has no photo ([ConversationRecord.groupEmoji]). */
    val avatarEmoji: String? = null,
)

data class ReplyPreview(val messageId: String, val authorName: String, val text: String)

/**
 * Read receipt of one of my sent messages: how many of its « Qui a lu » audience ([ReadBy]: the other
 * human members who were there when it was sent) have `last_read_seq >= seq`, out of how many.
 */
data class ReadReceipt(val readers: Int, val audience: Int) {
    val readByAll: Boolean get() = audience > 0 && readers == audience
}

data class MessageRow(
    val message: MessageRecord,
    val author: UserRecord?,
    val isMine: Boolean,
    val reply: ReplyPreview?,
    val reactions: List<ReactionSummary>,
    /** Only for my acknowledged messages. */
    val receipt: ReadReceipt?,
    /** JPEG of a photo still being sent (null once acknowledged). */
    val pendingImage: ByteArray?,
    /** The Klipy id of a picker GIF still being sent (#13). */
    val pendingGifId: String? = null,
    /**
     * The author's name in this conversation (#261), nickname and title included, while they are a member; null for
     * someone who left (their messages show the real name alone).
     */
    val authorName: MemberName? = null,
    /** « Traduire » (2026-11-07): the translation made for me alone, kept on this device; null when none. */
    val privateTranslation: PrivateTranslationDto? = null,
) {
    val id: String get() = message.stableId

    /** The author as one line of text (`Le Baron @Rob`, or the real name). */
    val authorText: String get() = authorName?.text ?: author?.displayName ?: "?"

    // By content, so an observed page that did not change is not emitted again.
    override fun equals(other: Any?) = other is MessageRow && other.message == message && other.author == author &&
        other.isMine == isMine && other.reply == reply && other.reactions == reactions && other.receipt == receipt &&
        other.pendingImage.contentEquals(pendingImage) && other.pendingGifId == pendingGifId &&
        other.authorName == authorName && other.privateTranslation == privateTranslation

    override fun hashCode() = message.hashCode()
}

data class MemberRow(val member: MemberRecord, val user: UserRecord?) {
    val id: String get() = member.userId
    val displayName: String get() = user?.displayName ?: "?"

    /** The name in this conversation: nickname then `@real name` (#261). */
    val name: MemberName get() = memberName(displayName, member.nickname, member.title)

    /** A known person, not an AI, the system account nor a deleted account: the only members who can become owner. */
    val isPerson: Boolean get() = user != null && !user.isBot && !user.isSystem && !user.deleted
}

data class ConversationDetails(
    val conversation: ConversationRecord,
    val title: String,
    val avatarMediaId: String?,
    val me: MemberRecord?,
    /** The owner first, then the admins, then the members, each by name. */
    val members: List<MemberRow>,
    val unreadCount: Long,
) {
    val amAdmin: Boolean get() = me?.isAdmin == true
    val isGroup: Boolean get() = conversation.isGroup
    val kind: ConversationKind get() = conversation.conversationKind

    /** The group's emoji, drawn when it has no photo; never an openable photo ([com.riento.bije.kit.presentation.AvatarViewer]). */
    val avatarEmoji: String? get() = conversation.groupEmoji

    /** « Toi », the conversation with myself ([SelfConversation]): no presence, no typing line in its header. */
    val isSelf: Boolean get() = me != null && SelfConversation.isSelf(conversation.kind, members.map { it.id }, me.userId)

    /** The discussion of a Bijou: its name, description, photo, visibility and new members' role come from the Bijou. */
    val bijouId: String? get() = conversation.bijouId

    /**
     * Rename and change the photo: group admins only (server rule of `PATCH /conversations/{id}`), never in a Bijou's
     * discussion (400 `bijou_managed`).
     */
    val canEditGroup: Boolean get() = isGroup && amAdmin && bijouId == null

    /** The AI instructions and the AI memory switch: group admins, a Bijou's organizers too (not `bijou_managed`). */
    val canEditAi: Boolean get() = isGroup && amAdmin

    /** Nobody is owner of a direct conversation, a group without humans, or a group from a server older than owners. */
    fun isOwner(userId: String): Boolean = conversation.ownerUserId == userId

    val amOwner: Boolean get() = me?.let { isOwner(it.userId) } ?: false

    /** Public or private (#15): the owner only (server rule of `PATCH /conversations/{id}`); the admins read it. */
    val canChangeVisibility: Boolean get() = isGroup && amOwner && bijouId == null

    /** The other people of the group, who can become owner (in [members] order). */
    val ownerCandidates: List<MemberRow> get() = members.filter { it.isPerson && it.id != me?.userId }

    /** The owner leaves only after naming another owner, while someone else remains (server rule). */
    val mustNameOwnerToLeave: Boolean get() = amOwner && ownerCandidates.isNotEmpty()

    fun isMuted(now: Instant = Instant.now()): Boolean = me?.mutedUntil?.let { it > now } ?: false

    /** External AI agents (MCP) in this conversation; null from an older server (nothing shown). */
    val agentsState: AgentsState?
        get() {
            val blocked = conversation.agentsBlocked ?: return null
            if (isGroup) return if (blocked) AgentsState.BlockedByGroup else AgentsState.Allowed
            if (me?.agentsBlocked == true) return AgentsState.BlockedByMe
            members.firstOrNull { it.id != me?.userId && it.member.agentsBlocked }?.let { return AgentsState.BlockedByOther(it.displayName) }
            return if (blocked) AgentsState.BlockedByMe else AgentsState.Allowed
        }

    /** Group admins switch the group's flag; either side of a direct conversation switches their own refusal. */
    val canSwitchAgents: Boolean get() = if (isGroup) amAdmin else true
}

/** What the agents switch shows (spec 2026-10-20-conversation-settings-redesign-design.md, BijeKit `AgentsState`). */
sealed interface AgentsState {
    data object Allowed : AgentsState
    /** A group admin blocked them. */
    data object BlockedByGroup : AgentsState
    /** I refuse them in this direct conversation (the other side may too). */
    data object BlockedByMe : AgentsState
    /** Only the other side of the direct conversation refuses them: my switch stays on. */
    data class BlockedByOther(val name: String) : AgentsState
}

/**
 * My settings as the screens use them: the defaults until `GET /settings` answered, and on a server
 * older than settings, which also hides their toggles ([supported] false).
 */
data class MySettings(val values: SettingsDto = SettingsDto(), val supported: Boolean = false)

object Queries {
    /** The unread rule, defined once (server rule `last_seq - last_read_seq`, muted conversations included). */
    internal fun unread(lastSeq: Long, lastReadSeq: Long): Long = maxOf(0, lastSeq - lastReadSeq)

    private fun meta(db: SQLiteDatabase, key: MetaKey) = db.stringOrNull("SELECT value FROM meta WHERE key = ?", key.key)

    /** Whether the server has quick reactions (the settings entries are hidden until it answered). */
    fun quickReactionsSupported(db: SQLiteDatabase): Boolean = meta(db, MetaKey.QUICK_REACTIONS_SUPPORTED) == "1"

    /** My own quick-reaction lists as last mirrored from the server (none before the first answer). */
    fun quickReactionPrefs(db: SQLiteDatabase): QuickReactionsResponse = com.riento.bije.kit.store.quickReactionPrefs(db)

    /** The four levels for a conversation (null: outside any conversation, only my general list). */
    fun quickReactionLevels(db: SQLiteDatabase, conversationId: String?): QuickReactions.Levels {
        val prefs = quickReactionPrefs(db)
        if (conversationId == null) return QuickReactions.Levels(mine = prefs.global)
        return QuickReactions.Levels(
            mineInConversation = prefs.conversations.firstOrNull { it.conversationId == conversationId }?.emojis,
            group = conversation(db, conversationId)?.quickReactions,
            mine = prefs.global,
        )
    }

    /** The emojis the long-press menu of this conversation shows. */
    fun quickReactions(db: SQLiteDatabase, conversationId: String): QuickReactions.Resolved =
        QuickReactions.resolve(quickReactionLevels(db, conversationId))

    fun quickReactionEditState(db: SQLiteDatabase, scope: QuickReactions.Scope): QuickReactions.EditState {
        val conversationId = when (scope) {
            QuickReactions.Scope.Mine -> null
            is QuickReactions.Scope.MineIn -> scope.conversationId
            is QuickReactions.Scope.Group -> scope.conversationId
        }
        return QuickReactions.editState(scope, quickReactionLevels(db, conversationId))
    }

    fun settings(db: SQLiteDatabase): MySettings = storedSettings(db)?.let { MySettings(it, supported = true) } ?: MySettings()

    /** The media this device saved for this account (« déjà enregistrée »). */
    fun savedMedia(db: SQLiteDatabase): Set<String> = db.strings("SELECT media_id FROM saved_media").toSet()

    fun calendarLink(db: SQLiteDatabase, bijouId: String): CalendarLink? =
        db.one("SELECT * FROM calendar_links WHERE bijou_id = ?", bijouId, map = CalendarLink::from)

    fun calendarLinks(db: SQLiteDatabase): List<CalendarLink> = db.all("SELECT * FROM calendar_links ORDER BY bijou_id", map = CalendarLink::from)

    /** My « Traduire » of a message, kept on this device (an unreadable row reads as none). */
    fun privateTranslation(db: SQLiteDatabase, messageId: String): PrivateTranslationDto? =
        db.stringOrNull("SELECT json FROM private_translations WHERE messageId = ?", messageId)?.let(::decodePrivateTranslation)

    private fun decodePrivateTranslation(json: String): PrivateTranslationDto? =
        runCatching { BijeJson.decodeFromString(PrivateTranslationDto.serializer(), json) }.getOrNull()

    /**
     * Newest first, [limit] rows: unacknowledged sends first (by local order), then by `seq`.
     * Two range scans of `(conversationId, seq, localOrder)`; the device clock never decides the order.
     */
    internal fun newestMessages(db: SQLiteDatabase, conversationId: String, limit: Int): List<MessageRecord> {
        val messages = db.all(
            "SELECT * FROM messages WHERE conversationId = ? AND seq IS NULL ORDER BY localOrder DESC LIMIT ?",
            conversationId, limit, map = MessageRecord::from,
        ).toMutableList()
        if (messages.size < limit) {
            messages += db.all(
                "SELECT * FROM messages WHERE conversationId = ? AND seq IS NOT NULL ORDER BY seq DESC LIMIT ?",
                conversationId, limit - messages.size, map = MessageRecord::from,
            )
        }
        return messages
    }

    /**
     * Position of [messageId] in the newest-first order of [messagePage] (0 = newest), null when the
     * message is not in the local cache of that conversation (the server has no history route).
     */
    fun newestFirstIndex(db: SQLiteDatabase, conversationId: String, messageId: String): Int? {
        val target = db.one("SELECT * FROM messages WHERE id = ?", messageId, map = MessageRecord::from)
        if (target == null || target.conversationId != conversationId) return null
        val seq = target.seq ?: return db.longOf(
            "SELECT COUNT(*) FROM messages WHERE conversationId = ? AND seq IS NULL AND localOrder > ?",
            conversationId, target.localOrder,
        ).toInt()
        val pending = db.longOf("SELECT COUNT(*) FROM messages WHERE conversationId = ? AND seq IS NULL", conversationId)
        val newer = db.longOf("SELECT COUNT(*) FROM messages WHERE conversationId = ? AND seq > ?", conversationId, seq)
        return (pending + newer).toInt()
    }

    /** Text of a message as a one-line preview. A file shows its name, never its caption; an animated image is
     * « GIF », caption ignored, like the push (#13). */
    fun previewText(
        kind: String, body: String, deleted: Boolean, voiceDurationMs: Long? = null, fileName: String? = null, animated: Boolean = false,
        videoDurationMs: Long? = null,
    ): String {
        if (deleted) return "Message supprimé"
        if (kind == "system") return body
        if (kind == "voice") return Voice.preview(voiceDurationMs)
        if (kind == "file") return FileAttachment.preview(fileName)
        if (kind == "video") return VideoRules.preview(body, videoDurationMs)
        if (kind == "poll") return PollRules.preview(body)
        if (kind == "bijou") return BijouRules.preview(body)
        if (kind == "image" && animated) return GifText.PREVIEW
        val plain = MarkdownDocument.cached(body).plainText
        if (kind == "image") return if (plain.isEmpty()) "📷 Photo" else "📷 $plain"
        return plain
    }

    fun conversationList(db: SQLiteDatabase, me: String, now: Instant = Instant.now()): List<ConversationListItem> {
        class Row(val conversation: ConversationRecord, val lastReadSeq: Long, val mutedUntil: Long?, val markedUnread: Boolean)
        val rows = db.all(
            """SELECT c.*, m.lastReadSeq AS myLastReadSeq, m.mutedUntil AS myMutedUntil, m.markedUnread AS myMarkedUnread
               FROM conversations c
               JOIN members m ON m.conversationId = c.id AND m.userId = ?""",
            me,
        ) { Row(ConversationRecord.from(it), it.long("myLastReadSeq"), it.longOrNull("myMutedUntil"), it.long("myMarkedUnread") != 0L) }
        val items = rows.map { row ->
            val conversation = row.conversation
            val (title, avatar) = titleAndAvatar(db, conversation, me)
            val preview = newestMessages(db, conversation.id, 1).firstOrNull()?.let { last ->
                // A system line ("Léa a rejoint la conversation") already names its subject.
                val isSystem = last.kind == "system"
                MessagePreview(
                    previewText(
                        last.kind, last.body, last.isDeleted, last.voice?.durationMs, last.file?.name, animated = last.image?.animated == true,
                        videoDurationMs = last.video?.durationMs,
                    ),
                    isMine = !isSystem && last.authorId == me,
                    authorName = if (isSystem) null else nameIn(db, conversation.id, last.authorId),
                    date = last.createdAt, status = last.status,
                )
            }
            ConversationListItem(
                conversation.id, conversation.isGroup, title, avatar,
                unreadCount = unread(conversation.lastSeq, row.lastReadSeq),
                isMuted = row.mutedUntil?.let { Instant.ofEpochMilli(it) > now } ?: false,
                lastMessage = preview, lastActivity = preview?.date ?: conversation.createdAt,
                kind = conversation.conversationKind, markedUnread = row.markedUnread, avatarEmoji = conversation.groupEmoji,
            )
        }
        return items.sortedByDescending { it.lastActivity }
    }

    /**
     * Newest first, [limit] rows: unacknowledged sends first (by local order), then by `seq`.
     * The device clock (`createdAt` of pending rows) never decides the order.
     */
    fun messagePage(db: SQLiteDatabase, conversationId: String, me: String, limit: Int): List<MessageRow> {
        val messages = newestMessages(db, conversationId, limit)
        // Local JPEG of photos still being sent, read here so a bubble never reads the database itself.
        // A video's poster waits there too, as its JPEG.
        val pendingClientIds = messages.filter { it.seq == null && (it.kind == "image" || it.kind == "video") }.mapNotNull { it.clientId }
        // Read one by one, in slices: a prepared JPEG can exceed the 2 MB cursor window.
        val pendingImages = pendingClientIds.mapNotNull { id -> db.blob("outbox", "imageData", "clientId", id)?.let { id to it } }.toMap()
        val pendingGifs = inChunks(pendingClientIds) { ids ->
            db.all("SELECT clientId, gifId FROM outbox WHERE gifId IS NOT NULL AND clientId IN (${marks(ids.size)})", *ids.toTypedArray()) { c ->
                c.str("clientId") to c.str("gifId")
            }
        }.toMap()
        val replyIds = messages.mapNotNull { it.replyToId }.distinct()
        val replies = inChunks(replyIds) { ids ->
            db.all("SELECT * FROM messages WHERE id IN (${marks(ids.size)})", *ids.toTypedArray(), map = MessageRecord::from)
        }
        val repliesById = replies.associateBy { it.id }
        val reactions = inChunks(messages.map { it.id }) { ids ->
            db.all("SELECT * FROM reactions WHERE messageId IN (${marks(ids.size)})", *ids.toTypedArray(), map = ReactionRecord::from)
        }.sortedBy { it.createdAt }
        // Reactors too: someone who left the group keeps their name and photo under the bubble.
        val userIds = (messages.map { it.authorId } + replies.map { it.authorId } + reactions.map { it.userId }).distinct()
        val users = inChunks(userIds) { ids ->
            db.all("SELECT * FROM users WHERE id IN (${marks(ids.size)})", *ids.toTypedArray(), map = UserRecord::from)
        }.associateBy { it.id }
        val reactionsByMessage = reactions.groupBy { it.messageId }
        val translations = inChunks(messages.map { it.id }) { ids ->
            db.all("SELECT messageId, json FROM private_translations WHERE messageId IN (${marks(ids.size)})", *ids.toTypedArray()) { c ->
                c.str("messageId") to c.str("json")
            }
        }.mapNotNull { (id, json) -> decodePrivateTranslation(json)?.let { id to it } }.toMap()
        // Who can read my messages: the rule of « Qui a lu », so the receipt and the sheet agree.
        val members = memberRows(db, conversationId)
        // Names in this conversation (#261): current members only; someone who left keeps the real name.
        val names = members.associate { it.id to it.name }

        return messages.map { message ->
            val reply = message.replyToId?.let { replyId ->
                val target = repliesById[replyId]
                if (target != null) {
                    ReplyPreview(replyId, names[target.authorId]?.text ?: users[target.authorId]?.displayName ?: "?", previewText(target.kind, target.body, target.isDeleted, target.voice?.durationMs, target.file?.name, animated = target.image?.animated == true, videoDurationMs = target.video?.durationMs))
                } else {
                    ReplyPreview(replyId, "", "Message plus ancien")
                }
            }
            val summaries = ReactionSummary.group(reactionsByMessage[message.id].orEmpty(), me, users)
            val seq = message.seq
            val receipt = if (message.authorId == me && seq != null) ReadBy.receipt(members, me, seq, message.createdAt) else null
            MessageRow(
                message, users[message.authorId], message.authorId == me, reply, summaries, receipt,
                message.clientId?.let { pendingImages[it] }, message.clientId?.let { pendingGifs[it] },
                authorName = names[message.authorId],
                privateTranslation = translations[message.id]?.takeIf { !message.isDeleted },
            )
        }
    }

    fun conversationDetails(db: SQLiteDatabase, conversationId: String, me: String): ConversationDetails? {
        val conversation = conversation(db, conversationId) ?: return null
        val (title, avatar) = titleAndAvatar(db, conversation, me)
        val owner = conversation.ownerUserId
        val rows = memberRows(db, conversationId)
            .sortedWith(compareBy({ if (it.id == owner) 0 else if (it.member.isAdmin) 1 else 2 }, { it.displayName.lowercase() }))
        val mine = rows.firstOrNull { it.id == me }?.member
        return ConversationDetails(
            conversation, title, avatar, mine, rows,
            unread(conversation.lastSeq, mine?.lastReadSeq ?: conversation.lastSeq),
        )
    }

    /** Notifications for messages that came over the live socket (see [LocalAlert]). */
    fun localAlerts(db: SQLiteDatabase, messages: List<MessageDto>, me: String, now: Instant = Instant.now()): List<LocalAlert.Content> {
        val myName = user(db, me)?.displayName
        return messages.mapNotNull { message ->
            val conversation = conversation(db, message.conversationId) ?: return@mapNotNull null
            val members = db.all("SELECT * FROM members WHERE conversationId = ?", message.conversationId, map = MemberRecord::from)
            val users = inChunks(members.map { it.userId }) { ids ->
                db.all("SELECT * FROM users WHERE id IN (${marks(ids.size)})", *ids.toTypedArray(), map = UserRecord::from)
            }
            val author = user(db, message.authorId)
            val people = users.filter { !it.isBot && !it.isSystem }.associate { user ->
                val member = members.firstOrNull { it.userId == user.id }
                user.id to memberName(user.displayName, member?.nickname, member?.title)
            }
            val authorMember = members.firstOrNull { it.userId == message.authorId }
            LocalAlert.content(
                message, me, myName, memberNames = Mentions.names(people.values),
                authorName = author?.let { memberName(it.displayName, authorMember?.nickname, null).text } ?: "?", authorIsHuman = author?.let { !it.isBot && !it.isSystem } ?: true,
                conversation = LocalAlert.Conversation(conversation.kind, conversation.title, members.firstOrNull { it.userId == me }?.mutedUntil),
                now = now, people = people,
            )
        }
    }

    /**
     * My unread count in one conversation (the `unreadCount` of [conversationDetails], in one
     * small read), null if the conversation is not in the store.
     */
    fun unreadCount(db: SQLiteDatabase, conversationId: String, me: String): Long? = db.one(
        """SELECT c.lastSeq AS lastSeq, COALESCE(m.lastReadSeq, c.lastSeq) AS lastReadSeq
           FROM conversations c LEFT JOIN members m ON m.conversationId = c.id AND m.userId = ?
           WHERE c.id = ?""",
        me, conversationId,
    ) { unread(it.long("lastSeq"), it.long("lastReadSeq")) }

    /**
     * Everyone I can add to a group: « ia » first, then the other AI personas, then people, by name.
     * Never me, a deleted account or the system account « bije_app » (#213), nor a person I blocked (#3): this list
     * feeds every picker of people (new conversation, add a member, a Bijou's guests, the people of the list's search).
     */
    fun directory(db: SQLiteDatabase, me: String): List<UserRecord> {
        val blocked = blockedUserIds(db)
        return db.all("SELECT * FROM users WHERE id <> ? AND deleted = 0 AND kind <> 'system'", me, map = UserRecord::from)
            .filter { it.id !in blocked }
            .sortedWith(compareBy<UserRecord>({ if (it.id == BotUser.ID) 0 else if (it.isBot) 1 else 2 }, { it.displayName.lowercase() }))
    }

    /** The people I blocked (#3), from my stored settings; empty before the server answered and from an older one. */
    fun blockedUserIds(db: SQLiteDatabase): Set<String> = storedSettings(db)?.blocked.orEmpty()

    /** My direct conversations with the people I blocked (#3): never offered in the system's share sheet. */
    fun blockedDirectConversations(db: SQLiteDatabase, me: String): List<String> {
        val blocked = blockedUserIds(db)
        if (blocked.isEmpty()) return emptyList()
        return db.all(
            """SELECT c.id AS id, m.userId AS userId FROM conversations c JOIN members m ON m.conversationId = c.id
               WHERE c.kind = 'direct' AND m.userId <> ? ORDER BY c.id""",
            me,
        ) { it.str("id") to it.str("userId") }.filter { it.second in blocked }.map { it.first }
    }

    /**
     * For the search of the conversation list: the other human members of my conversations,
     * the people I have a direct conversation with, and the directory.
     */
    fun searchContext(db: SQLiteDatabase, me: String): SearchContext {
        // A group is not found by the name of a person I blocked (#3).
        val blocked = blockedUserIds(db)
        val memberNames = LinkedHashMap<String, MutableList<String>>()
        val directPartners = mutableSetOf<String>()
        db.all(
            """SELECT m.conversationId, c.kind AS conversationKind, u.id AS userId, u.displayName, u.kind AS userKind
               FROM members m
               JOIN members mine ON mine.conversationId = m.conversationId AND mine.userId = ?
               JOIN conversations c ON c.id = m.conversationId
               JOIN users u ON u.id = m.userId
               WHERE m.userId != ?""",
            me, me,
        ) { c ->
            val userId = c.str("userId")
            if (c.str("conversationKind") == "direct") directPartners += userId
            if (c.str("userKind") !in setOf("bot", "system") && userId !in blocked) memberNames.getOrPut(c.str("conversationId")) { mutableListOf() } += c.str("displayName")
        }
        return SearchContext(memberNames, directPartners, directory(db, me))
    }

    /**
     * [userId]'s name in [conversationId] as one line (#261): with the nickname while a member, else the real name; null
     * for someone the app does not know. Also the author of a message search's result (#31).
     */
    fun nameIn(db: SQLiteDatabase, conversationId: String, userId: String): String? = db.one(
        """SELECT u.displayName, m.nickname FROM users u
           LEFT JOIN members m ON m.userId = u.id AND m.conversationId = ?
           WHERE u.id = ?""",
        conversationId, userId,
    ) { memberName(it.str("displayName"), it.strOrNull("nickname"), null).text }

    /** The members of each of my groups (no direct conversation): whole conversations in a Bijou's invitees picker (#248). */
    fun groupMembers(db: SQLiteDatabase, me: String): Map<String, List<String>> {
        val members = LinkedHashMap<String, MutableList<String>>()
        db.all(
            """SELECT m.conversationId, m.userId FROM members m
               JOIN members mine ON mine.conversationId = m.conversationId AND mine.userId = ?
               JOIN conversations c ON c.id = m.conversationId
               WHERE c.kind = 'group'""",
            me,
        ) { c -> members.getOrPut(c.str("conversationId")) { mutableListOf() } += c.str("userId") }
        return members
    }

    fun user(db: SQLiteDatabase, id: String): UserRecord? = db.one("SELECT * FROM users WHERE id = ?", id, map = UserRecord::from)

    /**
     * App badge: sum over my conversations of `last_seq - last_read_seq`, plus 1 for each one marked
     * « non lu » with nothing to read (same rule as the server).
     */
    fun totalUnread(db: SQLiteDatabase, me: String): Int = db.all(
        """SELECT c.lastSeq AS lastSeq, m.lastReadSeq AS lastReadSeq, m.markedUnread AS markedUnread
           FROM conversations c JOIN members m ON m.conversationId = c.id AND m.userId = ?""",
        me,
    ) { MarkUnread.badgeCount(unread(it.long("lastSeq"), it.long("lastReadSeq")), it.long("markedUnread") != 0L) }.sum().toInt()

    /** My read position in each of my conversations: up to where [ReadNotifications] removes notifications. */
    fun readPositions(db: SQLiteDatabase, me: String): Map<String, ReadNotifications.Position> = db.all(
        """SELECT c.id AS id, c.lastSeq AS lastSeq, m.lastReadSeq AS lastReadSeq
           FROM conversations c JOIN members m ON m.conversationId = c.id AND m.userId = ?""",
        me,
    ) { it.str("id") to ReadNotifications.Position(lastReadSeq = it.long("lastReadSeq"), lastSeq = it.long("lastSeq")) }.toMap()

    /** Highest acknowledged seq in a conversation (what `PUT /read` should send when it is visible). */
    fun latestSeq(db: SQLiteDatabase, conversationId: String): Long? =
        db.longOrNull("SELECT MAX(seq) FROM messages WHERE conversationId = ?", conversationId)

    /** Lowest acknowledged seq in a conversation: older history is asked for before it. */
    fun oldestSeq(db: SQLiteDatabase, conversationId: String): Long? =
        db.longOrNull("SELECT MIN(seq) FROM messages WHERE conversationId = ?", conversationId)

    private fun conversation(db: SQLiteDatabase, id: String) =
        db.one("SELECT * FROM conversations WHERE id = ?", id, map = ConversationRecord::from)

    /** One cached Bijou (the detail page), past or upcoming. */
    fun bijou(db: SQLiteDatabase, id: String): BijouDto? = db.one("SELECT * FROM bijoux WHERE id = ?", id, map = BijouRows::from)

    /**
     * The Bijoux I hold. [BijouWhen.UPCOMING]: not over, soonest start first. [BijouWhen.PAST]: over, latest start
     * first. Same start: by id, so the order never flickers.
     */
    fun bijoux(db: SQLiteDatabase, whenParam: String, now: Instant = Instant.now()): List<BijouDto> {
        val all = db.all("SELECT * FROM bijoux ORDER BY startsAt, id", map = BijouRows::from).filterNotNull()
        return if (whenParam == BijouWhen.PAST) all.filter { it.isOver(now) }.reversed() else all.filterNot { it.isOver(now) }
    }

    /** The members of a conversation with their user, in no particular order. */
    private fun memberRows(db: SQLiteDatabase, conversationId: String): List<MemberRow> {
        val members = db.all("SELECT * FROM members WHERE conversationId = ?", conversationId, map = MemberRecord::from)
        val users = inChunks(members.map { it.userId }) { ids ->
            db.all("SELECT * FROM users WHERE id IN (${marks(ids.size)})", *ids.toTypedArray(), map = UserRecord::from)
        }.associateBy { it.id }
        return members.map { MemberRow(it, users[it.userId]) }
    }

    private fun titleAndAvatar(db: SQLiteDatabase, conversation: ConversationRecord, me: String): Pair<String, String?> {
        if (conversation.isGroup) return (conversation.title ?: "Groupe") to conversation.avatarMediaId
        val other = db.one(
            """SELECT u.* FROM members m JOIN users u ON u.id = m.userId
               WHERE m.conversationId = ? AND m.userId <> ? LIMIT 1""",
            conversation.id, me, map = UserRecord::from,
        )
        if (other != null) return other.displayName to other.avatarMediaId
        // « Toi »: a direct conversation where I am the only member, with my own avatar.
        val memberIds = db.strings("SELECT userId FROM members WHERE conversationId = ?", conversation.id)
        if (SelfConversation.isSelf(conversation.kind, memberIds, me)) {
            val mine = db.one("SELECT * FROM users WHERE id = ?", me, map = UserRecord::from)
            return SelfConversation.TITLE to mine?.avatarMediaId
        }
        return "Conversation" to null
    }

    /** SQLite caps bound parameters (999 on older Android releases): IN lists go by chunks. */
    private fun <T> inChunks(ids: List<String>, query: (List<String>) -> List<T>): List<T> =
        if (ids.isEmpty()) emptyList() else ids.chunked(500).flatMap(query)
}

// Flows for the screens: each re-reads after every write and emits only when the result changed.

fun Store.totalUnread(me: String): Int = db.read { Queries.totalUnread(it, me) }

fun Store.readPositions(me: String): Map<String, ReadNotifications.Position> = db.read { Queries.readPositions(it, me) }

/** Emits after every sync or local read that moved a read position. */
fun Store.observeReadPositions(me: String): Flow<Map<String, ReadNotifications.Position>> = db.observe { Queries.readPositions(it, me) }

/** This account's conversations to offer in the system's share sheet, the most recent first. */
fun Store.shareSuggestions(me: String): List<ConversationListItem> =
    db.read { ShareSuggestions.offered(Queries.conversationList(it, me), Queries.blockedDirectConversations(it, me)) }

fun Store.observeConversationList(me: String): Flow<List<ConversationListItem>> = db.observe { Queries.conversationList(it, me) }

fun Store.observeMessagePage(conversationId: String, me: String, limit: Int): Flow<List<MessageRow>> =
    db.observe { Queries.messagePage(it, conversationId, me, limit) }

fun Store.observeConversationDetails(conversationId: String, me: String): Flow<ConversationDetails?> =
    db.observe { Queries.conversationDetails(it, conversationId, me) }

fun Store.observeUnreadCount(conversationId: String, me: String): Flow<Long?> = db.observe { Queries.unreadCount(it, conversationId, me) }

fun Store.observeLatestSeq(conversationId: String): Flow<Long?> = db.observe { Queries.latestSeq(it, conversationId) }

fun Store.observeTotalUnread(me: String): Flow<Int> = db.observe { Queries.totalUnread(it, me) }

fun Store.observeUser(id: String): Flow<UserRecord?> = db.observe { Queries.user(it, id) }

fun Store.observeDirectory(me: String): Flow<List<UserRecord>> = db.observe { Queries.directory(it, me) }

fun Store.observeGroupMembers(me: String): Flow<Map<String, List<String>>> = db.observe { Queries.groupMembers(it, me) }

fun Store.observeSearchContext(me: String): Flow<SearchContext> = db.observe { Queries.searchContext(it, me) }

fun Store.observeQuickReactions(conversationId: String): Flow<QuickReactions.Resolved> =
    db.observe { Queries.quickReactions(it, conversationId) }

fun Store.observeQuickReactionEditState(scope: QuickReactions.Scope): Flow<QuickReactions.EditState> =
    db.observe { Queries.quickReactionEditState(it, scope) }

fun Store.observeQuickReactionsSupported(): Flow<Boolean> = db.observe { Queries.quickReactionsSupported(it) }

fun Store.observeSettings(): Flow<MySettings> = db.observe { Queries.settings(it) }

/** [now] is read at each write: a Bijou that ends moves to the past at the next change (screens also tick). */
fun Store.observeBijoux(whenParam: String, now: () -> Instant = Instant::now): Flow<List<BijouDto>> =
    db.observe { Queries.bijoux(it, whenParam, now()) }

fun Store.observeBijou(id: String): Flow<BijouDto?> = db.observe { Queries.bijou(it, id) }

/** Every known user by id (me included): the names and faces of a Bijou's people. */
fun Store.observeUsers(): Flow<Map<String, UserRecord>> = db.observe { d -> d.all("SELECT * FROM users", map = UserRecord::from).associateBy { it.id } }

/** Emits again when a photo or a file is marked saved: the bubbles and the « Médias » grid show their mark. */
fun Store.observeSavedMedia(): Flow<Set<String>> = db.observe { Queries.savedMedia(it) }

/** The 📅 state of a Bijou page: linked to an event of this phone's calendar, or not. */
fun Store.observeCalendarLink(bijouId: String): Flow<CalendarLink?> = db.observe { Queries.calendarLink(it, bijouId) }

/**
 * What the calendar follows: each link with its cached Bijou (null when not cached). Emits again only when one of
 * them changed, so a message or a read does not wake the reconciler.
 */
fun Store.observeCalendarFollowed(): Flow<List<Pair<CalendarLink, BijouDto?>>> =
    db.observe { d -> Queries.calendarLinks(d).map { it to Queries.bijou(d, it.bijouId) } }
