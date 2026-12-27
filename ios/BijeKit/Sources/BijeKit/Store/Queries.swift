import Foundation
import GRDB

/// Read models for the screens. Each is a pure function of the database, so views wrap them in
/// `ValueObservation.tracking { db in try Queries.xxx(db, ...) }`.

public struct MessagePreview: Equatable, Sendable {
    public var text: String
    public var isMine: Bool
    public var authorName: String?
    public var date: Date
    public var status: DeliveryStatus

    public init(text: String, isMine: Bool, authorName: String?, date: Date, status: DeliveryStatus) {
        self.text = text
        self.isMine = isMine
        self.authorName = authorName
        self.date = date
        self.status = status
    }
}

public struct ConversationListItem: Identifiable, Equatable, Sendable {
    public var id: String
    /// Direct message, private or public group: the glyph before the title.
    public var kind: ConversationKind
    public var title: String
    /// Group avatar, or the other person's avatar in a direct conversation.
    public var avatarMediaId: String?
    /// A group's emoji in place of a photo (`AvatarViewer.conversationEmoji`), nil otherwise.
    public var avatarEmoji: String? = nil
    public var unreadCount: Int64
    public var isMuted: Bool
    /// I marked it « non lu » (swipe or menu); only shows while nothing is unread.
    public var markedUnread: Bool = false
    public var lastMessage: MessagePreview?
    public var lastActivity: Date

    public var isGroup: Bool { kind.isGroup }
    /// Unread messages, or marked « non lu »: the time is highlighted and « Lu » is offered.
    public var isUnread: Bool { unreadCount > 0 || markedUnread }
    /// Marked « non lu » with nothing to read: a dot without a number in place of the count.
    public var showsUnreadDot: Bool { markedUnread && unreadCount == 0 }
    /// What the leading swipe (and the menu) offers: « Lu » when unread, else « Non lu », except on
    /// a conversation without messages (opening it would never clear the mark).
    public var readAction: ListReadAction? {
        if isUnread { return .markRead }
        return lastMessage == nil ? nil : .markUnread
    }

    public enum ListReadAction: Equatable, Sendable {
        case markRead
        case markUnread
    }
}

public struct ReplyPreview: Equatable, Sendable {
    public var messageId: String
    public var authorName: String
    public var text: String

    public init(messageId: String, authorName: String, text: String) {
        self.messageId = messageId
        self.authorName = authorName
        self.text = text
    }
}

/// What a jump to a message the app may not have needs (`Queries.historyPosition`, #31).
public struct HistoryPosition: Equatable, Sendable {
    /// The message is in the store, in that conversation.
    public var hasMessage: Bool
    /// The seq of the conversation's oldest acknowledged message here; nil without any.
    public var oldestSeq: Int64?
    /// The seq of the conversation's newest acknowledged message here; nil without any.
    public var newestSeq: Int64?
    /// nil when the conversation is not in the store.
    public var lastSeq: Int64?

    public init(hasMessage: Bool, oldestSeq: Int64?, newestSeq: Int64? = nil, lastSeq: Int64?) {
        self.hasMessage = hasMessage
        self.oldestSeq = oldestSeq
        self.newestSeq = newestSeq
        self.lastSeq = lastSeq
    }

    /// The `before` of the next older page: the oldest message's seq, else (nothing here yet) past the last one; nil
    /// when nothing is older (seqs start at 1) or the conversation is unknown.
    public var nextBefore: Int64? {
        guard let before = oldestSeq ?? lastSeq.map({ $0 + 1 }), before > 1 else { return nil }
        return before
    }
}

/// Read receipt of one of my sent messages: how many of its audience have `last_read_seq >= seq`,
/// out of how many (the other human members who were there when it was sent, see `ReadBy`).
public struct ReadReceipt: Equatable, Sendable {
    public var readers: Int
    public var audience: Int

    public init(readers: Int, audience: Int) {
        self.readers = readers
        self.audience = audience
    }

    public var readByAll: Bool { audience > 0 && readers == audience }
}

public struct MessageRow: Identifiable, Equatable, Sendable {
    public var message: MessageRecord
    public var author: UserRecord?
    public var isMine: Bool
    public var reply: ReplyPreview?
    public var reactions: [ReactionSummary]
    /// Only for my acknowledged messages.
    public var receipt: ReadReceipt?
    /// JPEG of a photo still being sent (nil once acknowledged).
    public var pendingImage: Data?
    /// The Klipy id of a picker GIF still being sent (#13): the bubble shows its preview.
    public var pendingGifId: String? = nil
    /// Its photo (or file) was saved on this device (`Store.markSaved`): « Déjà enregistrée ».
    public var isSaved: Bool = false
    /// The author's name in this conversation (#261): nickname and `@real name` while a member, else the real name.
    public var authorName: MemberName = .real("?")
    /// The message translated for me alone on this device (« Traduire »), nil when not; never on a deleted one.
    public var privateTranslation: PrivateTranslationRecord? = nil
    /// A group message of someone I blocked (#3, `Blocking.masked`): drawn as a grey line until tapped.
    public var hiddenAsBlocked: Bool = false
    public var id: String { message.stableId }
}

public struct MemberRow: Identifiable, Equatable, Sendable {
    public var member: MemberRecord
    public var user: UserRecord?
    public var id: String { member.userId }
    public var displayName: String { user?.displayName ?? "?" }
    public var isBot: Bool { user?.isBot == true }
    public var isSystem: Bool { user?.isSystem == true }
}

/// What I can do on a member of a group from its Infos (spec 2026-10-14-group-owner-roles-design.md).
public enum MemberAction: Hashable, Sendable {
    case makeAdmin
    case removeAdmin
    /// The owner hands the group over (with a confirmation).
    case makeOwner
    case remove
    /// My own row, admin but not owner: give up the role (with a confirmation).
    case stepDown
}

public struct ConversationDetails: Equatable, Sendable {
    public var conversation: ConversationRecord
    public var title: String
    public var avatarMediaId: String?
    public var me: MemberRecord?
    public var members: [MemberRow]
    public var unreadCount: Int64

    public var amAdmin: Bool { me?.isAdmin == true }
    public var isGroup: Bool { conversation.isGroup }
    public var kind: ConversationKind { conversation.conversationKind }
    /// The group's emoji in place of a photo (never opened full screen); nil for a direct conversation.
    public var avatarEmoji: String? {
        AvatarViewer.conversationEmoji(isGroup: isGroup, groupPhoto: avatarMediaId, groupEmoji: conversation.avatarEmoji)
    }
    /// « Toi », the conversation with myself: no presence, no typing line, my own photo.
    public var isSelf: Bool {
        guard let me else { return false }
        return SelfConversation.isSelf(kind: conversation.kind, memberIds: members.map(\.id), me: me.userId)
    }
    /// The person of a direct conversation: the other member, or me in « Toi ».
    public var directPerson: UserRecord? {
        members.first { $0.id != me?.userId }?.user ?? (isSelf ? members.first?.user : nil)
    }
    /// The Bijou this discussion belongs to (#228): its name, description, photo, visibility and new members' role
    /// come from the Bijou.
    public var bijouId: String? { conversation.bijouId }
    /// Rename, change the photo and the description: group admins only (server rule of `PATCH /conversations/{id}`),
    /// never in a Bijou's discussion (`bijou_managed`).
    public var canEditGroup: Bool { isGroup && amAdmin && bijouId == nil }
    /// The AI memory switch: group admins, a Bijou's discussion included.
    public var canManageAi: Bool { isGroup && amAdmin }
    /// The owner of a Bijou's discussion cannot leave it (the Bijou is cancelled instead); for the others, leaving it
    /// is answering « Non ».
    public var canLeave: Bool { isGroup && !(bijouId != nil && amOwner) }
    public func isMuted(now: Date = Date()) -> Bool { (me?.mutedUntil).map { $0 > now } ?? false }

    /// nil from an older server: no « Propriétaire » label, no transfer, leaving as before.
    public var ownerUserId: String? { conversation.ownerUserId }
    public func isOwner(_ userId: String) -> Bool { ownerUserId == userId }
    public var amOwner: Bool { me.map { isOwner($0.userId) } ?? false }
    /// Public or private (#15): the owner only (server rule of `PATCH /conversations/{id}`); the admins read it.
    public var canChangeVisibility: Bool { isGroup && amOwner && bijouId == nil }
    /// Role of the people added from now on; nil (setting hidden) for a direct conversation and from older servers.
    public var newMemberRole: MemberRole? { conversation.newMemberRole.flatMap(MemberRole.init(rawValue:)) }
    /// Who can become owner: the other humans of the group, never an AI nor a deleted account.
    public var ownerCandidates: [MemberRow] {
        members.filter { $0.id != me?.userId && !$0.isBot && $0.user?.deleted != true }
    }
    /// The server refuses the owner's departure while another human is in the group: « Quitter le
    /// groupe » first asks who becomes owner.
    public var leaveNeedsNewOwner: Bool { isGroup && bijouId == nil && amOwner && !ownerCandidates.isEmpty }

    /// External AI agents (MCP) in this conversation, nil from an older server (nothing shown).
    public var agentsState: AgentsState? {
        guard let blocked = conversation.agentsBlocked else { return nil }
        if isGroup { return blocked ? .blockedByGroup : .allowed }
        if me?.agentsBlocked == true { return .blockedByMe }
        if let other = members.first(where: { $0.id != me?.userId && $0.member.agentsBlocked }) {
            return .blockedByOther(name: other.displayName)
        }
        return blocked ? .blockedByMe : .allowed
    }
    /// Group admins switch the group's flag; either side of a direct conversation switches their own refusal.
    public var canSwitchAgents: Bool { isGroup ? amAdmin : true }

    /// The actions of `row`'s menu, in menu order. Admins only; nothing on the owner; an AI stays a
    /// member, so it can only be removed (not from a Bijou's discussion: it could not be added back).
    public func actions(for row: MemberRow) -> [MemberAction] {
        guard isGroup, amAdmin, !isOwner(row.id) else { return [] }
        if row.id == me?.userId { return [.stepDown] }
        if row.isBot { return bijouId == nil ? [.remove] : [] }
        var actions: [MemberAction] = [row.member.isAdmin ? .removeAdmin : .makeAdmin]
        if amOwner { actions.append(.makeOwner) }
        actions.append(.remove)
        return actions
    }
}

/// What the agents switch shows (spec 2026-10-20-conversation-settings-redesign-design.md).
public enum AgentsState: Equatable, Sendable {
    case allowed
    /// A group admin blocked them.
    case blockedByGroup
    /// I refuse them in this direct conversation (the other side may too).
    case blockedByMe
    /// Only the other side of the direct conversation refuses them: my switch stays on.
    case blockedByOther(name: String)
}

public enum Queries {
    /// The unread rule, defined once (server rule `last_seq - last_read_seq`, muted conversations included).
    static func unread(lastSeq: Int64, lastReadSeq: Int64) -> Int64 { max(0, lastSeq - lastReadSeq) }
    /// A conversation's share of the badge (server rule): its unread messages, or 1 when marked
    /// « non lu » with nothing to read.
    static func badgeShare(lastSeq: Int64, lastReadSeq: Int64, markedUnread: Bool) -> Int64 {
        let count = unread(lastSeq: lastSeq, lastReadSeq: lastReadSeq)
        return count == 0 && markedUnread ? 1 : count
    }

    /// Whether the server has quick reactions (the settings entries are hidden until it answered).
    public static func quickReactionsSupported(_ db: Database) throws -> Bool {
        try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = ?",
                            arguments: [MetaKey.quickReactionsSupported.rawValue]) == "1"
    }

    /// My own quick-reaction lists as last mirrored from the server (none before the first answer).
    public static func quickReactionPrefs(_ db: Database) throws -> QuickReactionsResponse {
        guard let json = try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = ?",
                                             arguments: [MetaKey.quickReactionPrefs.rawValue]),
              let prefs = try? BijeJSON.decoder().decode(QuickReactionsResponse.self, from: Data(json.utf8))
        else { return QuickReactionsResponse() }
        return prefs
    }

    /// The four levels for a conversation (nil: outside any conversation, only my general list).
    public static func quickReactionLevels(_ db: Database, conversationId: String?) throws -> QuickReactions.Levels {
        let prefs = try quickReactionPrefs(db)
        guard let conversationId else { return QuickReactions.Levels(mine: prefs.global) }
        return QuickReactions.Levels(
            mineInConversation: prefs.conversations.first { $0.conversationId == conversationId }?.emojis,
            group: try ConversationRecord.fetchOne(db, key: conversationId)?.quickReactions,
            mine: prefs.global)
    }

    /// The emojis the long-press menu of this conversation shows.
    public static func quickReactions(_ db: Database, conversationId: String) throws -> QuickReactions.Resolved {
        QuickReactions.resolve(try quickReactionLevels(db, conversationId: conversationId))
    }

    public static func quickReactionEditState(_ db: Database, scope: QuickReactions.Scope) throws -> QuickReactions.EditState {
        let conversationId: String?
        switch scope {
        case .mine: conversationId = nil
        case .mineIn(let id), .group(let id): conversationId = id
        }
        return QuickReactions.editState(scope: scope, levels: try quickReactionLevels(db, conversationId: conversationId))
    }

    /// Whether the server has my settings (their switches are hidden until it answered).
    public static func settingsSupported(_ db: Database) throws -> Bool {
        try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = ?",
                            arguments: [MetaKey.settingsSupported.rawValue]) == "1"
    }

    /// My settings as last mirrored from the server; the defaults before the first answer, and
    /// with a server older than the feature.
    public static func settings(_ db: Database) throws -> SettingsDTO {
        guard let json = try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = ?",
                                             arguments: [MetaKey.settings.rawValue]),
              let settings = try? BijeJSON.decoder().decode(SettingsDTO.self, from: Data(json.utf8))
        else { return SettingsDTO() }
        return settings
    }

    /// Newest first, `limit` rows: unacknowledged sends first (by local order), then by `seq`.
    /// Two range scans of `(conversationId, seq, localOrder)`; the device clock never decides the order.
    static func newestMessages(_ db: Database, conversationId: String, limit: Int) throws -> [MessageRecord] {
        var messages = try MessageRecord.fetchAll(db, sql: """
            SELECT * FROM messages WHERE conversationId = ? AND seq IS NULL ORDER BY localOrder DESC LIMIT ?
            """, arguments: [conversationId, limit])
        if messages.count < limit {
            messages += try MessageRecord.fetchAll(db, sql: """
                SELECT * FROM messages WHERE conversationId = ? AND seq IS NOT NULL ORDER BY seq DESC LIMIT ?
                """, arguments: [conversationId, limit - messages.count])
        }
        return messages
    }

    /// Position of `messageId` in the newest-first order of `messagePage` (0 = newest), nil when the
    /// message is not in the local cache of that conversation (`LiveSession.loadHistory` may bring it, #31).
    public static func newestFirstIndex(_ db: Database, conversationId: String, messageId: String) throws -> Int? {
        guard let target = try MessageRecord.fetchOne(db, key: messageId), target.conversationId == conversationId else {
            return nil
        }
        guard let seq = target.seq else {
            return try Int.fetchOne(db, sql: """
                SELECT COUNT(*) FROM messages WHERE conversationId = ? AND seq IS NULL AND localOrder > ?
                """, arguments: [conversationId, target.localOrder]) ?? 0
        }
        let pending = try Int.fetchOne(db, sql: """
            SELECT COUNT(*) FROM messages WHERE conversationId = ? AND seq IS NULL
            """, arguments: [conversationId]) ?? 0
        let newer = try Int.fetchOne(db, sql: """
            SELECT COUNT(*) FROM messages WHERE conversationId = ? AND seq > ?
            """, arguments: [conversationId, seq]) ?? 0
        return pending + newer
    }

    /// Where the app stands in a conversation's history, to jump to `messageId` (#31): whether it has the message, its
    /// oldest and newest acknowledged messages' seqs, and the conversation's last seq (nil when the conversation is unknown).
    public static func historyPosition(_ db: Database, conversationId: String, messageId: String) throws -> HistoryPosition {
        let target = try MessageRecord.fetchOne(db, key: messageId)
        let oldest = try Int64.fetchOne(db, sql: """
            SELECT MIN(seq) FROM messages WHERE conversationId = ? AND seq IS NOT NULL
            """, arguments: [conversationId])
        let newest = try Int64.fetchOne(db, sql: """
            SELECT MAX(seq) FROM messages WHERE conversationId = ? AND seq IS NOT NULL
            """, arguments: [conversationId])
        let lastSeq = try Int64.fetchOne(db, sql: "SELECT lastSeq FROM conversations WHERE id = ?",
                                         arguments: [conversationId])
        return HistoryPosition(hasMessage: target?.conversationId == conversationId, oldestSeq: oldest, newestSeq: newest,
                               lastSeq: lastSeq)
    }

    /// The names the results of a message search show (#31): each author as their conversation shows them (nickname
    /// included, #261, like the list's preview), by conversation id then user id. Someone the store does not know is
    /// left out.
    public static func searchAuthorNames(_ db: Database, for messages: [MessageDTO]) throws -> [String: [String: String]] {
        guard !messages.isEmpty else { return [:] }
        let conversationIds = Array(Set(messages.map(\.conversationId)))
        let authorIds = Array(Set(messages.map(\.authorId)))
        let users = Dictionary(uniqueKeysWithValues: try UserRecord.filter(keys: authorIds).fetchAll(db).map { ($0.id, $0) })
        let members = try MemberRecord
            .filter(conversationIds.contains(Column("conversationId")) && authorIds.contains(Column("userId")))
            .fetchAll(db)
        let membersByConversation = Dictionary(grouping: members, by: \.conversationId)
        var names: [String: [String: String]] = [:]
        for message in messages {
            guard let author = users[message.authorId] else { continue }
            let member = membersByConversation[message.conversationId]?.first { $0.userId == message.authorId }
            names[message.conversationId, default: [:]][message.authorId] =
                MemberName.of(displayName: author.displayName, nickname: member?.nickname, title: nil).text
        }
        return names
    }

    /// The titles of the conversations of messages found (spec 2026-11-20-conversation-bijoux-design.md: a result from
    /// a Bijou's discussion is named after it), as the conversation list shows them, by conversation id. A conversation
    /// the store does not hold, or that I am not in, is left out.
    public static func searchConversationTitles(_ db: Database, for messages: [MessageDTO],
                                                me: String) throws -> [String: String] {
        let ids = Array(Set(messages.map(\.conversationId)))
        guard !ids.isEmpty else { return [:] }
        let mine = Set(try String.fetchAll(db, sql: """
            SELECT conversationId FROM members WHERE userId = ?
            AND conversationId IN (\(databaseQuestionMarks(count: ids.count)))
            """, arguments: StatementArguments([me] + ids)))
        var titles: [String: String] = [:]
        for conversation in try ConversationRecord.filter(keys: ids).fetchAll(db) where mine.contains(conversation.id) {
            titles[conversation.id] = try titleAndAvatar(db, conversation, me: me).0
        }
        return titles
    }

    /// Text of a message as a one-line preview. An animated image is « GIF », caption ignored (like the push).
    public static func previewText(kind: String, body: String, deleted: Bool, voiceDurationMs: Int? = nil,
                                   fileName: String? = nil, animated: Bool = false, videoDurationMs: Int? = nil) -> String {
        if deleted { return "Message supprimé" }
        if kind == "system" { return body }
        if kind == "voice" { return Voice.preview(durationMs: voiceDurationMs) }
        if kind == "video" { return VideoMessage.preview(body: body, durationMs: videoDurationMs) }
        if kind == "file" { return FileAttachment.preview(name: fileName) }
        if kind == "poll" { return PollRules.preview(body: body) }
        if kind == "bijou" { return BijouRules.preview(body: body) }
        if kind == "image" && animated { return GifText.preview }
        let plain = MarkdownDocument.cached(body).plainText
        if kind == "image" { return plain.isEmpty ? "📷 Photo" : "📷 \(plain)" }
        return plain
    }

    /// The same preview for a message read from the server (#31: a search result or an AI source with no text to show).
    public static func previewText(of message: MessageDTO) -> String {
        previewText(kind: message.kind, body: message.body, deleted: message.deletedAt != nil,
                    voiceDurationMs: message.voice?.durationMs, fileName: message.file?.name,
                    animated: message.image?.animated == true, videoDurationMs: message.video?.durationMs)
    }

    public static func conversationList(_ db: Database, me: String, now: Date = Date()) throws -> [ConversationListItem] {
        let rows = try Row.fetchAll(db, sql: """
            SELECT c.*, m.lastReadSeq AS myLastReadSeq, m.mutedUntil AS myMutedUntil, m.markedUnread AS myMarkedUnread
            FROM conversations c
            JOIN members m ON m.conversationId = c.id AND m.userId = ?
            """, arguments: [me])
        var items: [ConversationListItem] = []
        for row in rows {
            let conversation = try ConversationRecord(row: row)
            let lastReadSeq: Int64 = row["myLastReadSeq"]
            let mutedUntil: Date? = row["myMutedUntil"]
            let markedUnread: Bool = row["myMarkedUnread"]
            let (title, avatar) = try titleAndAvatar(db, conversation, me: me)
            let last = try newestMessages(db, conversationId: conversation.id, limit: 1).first
            var preview: MessagePreview?
            if let last {
                let author = try UserRecord.fetchOne(db, key: last.authorId)
                // « Le Baron @Rob : … » while the author is a member of the group (#261).
                let authorMember = try MemberRecord.filter(Column("conversationId") == conversation.id
                                                           && Column("userId") == last.authorId).fetchOne(db)
                let authorName = author.map { author in
                    MemberName.of(displayName: author.displayName, nickname: authorMember?.nickname,
                                  title: nil).text
                }
                // A system line ("Léa a rejoint la conversation") already names its subject.
                let isSystem = last.kind == "system"
                preview = MessagePreview(text: previewText(kind: last.kind, body: last.body, deleted: last.isDeleted,
                                                           voiceDurationMs: last.voice?.durationMs, fileName: last.file?.name,
                                                           animated: last.image?.animated == true,
                                                           videoDurationMs: last.video?.durationMs),
                                         isMine: !isSystem && last.authorId == me,
                                         authorName: isSystem ? nil : authorName,
                                         date: last.createdAt, status: last.status)
            }
            items.append(ConversationListItem(
                id: conversation.id, kind: conversation.conversationKind, title: title, avatarMediaId: avatar,
                avatarEmoji: AvatarViewer.conversationEmoji(isGroup: conversation.isGroup, groupPhoto: avatar,
                                                            groupEmoji: conversation.avatarEmoji),
                unreadCount: unread(lastSeq: conversation.lastSeq, lastReadSeq: lastReadSeq),
                isMuted: mutedUntil.map { $0 > now } ?? false, markedUnread: markedUnread,
                lastMessage: preview, lastActivity: preview?.date ?? conversation.createdAt))
        }
        return items.sorted { $0.lastActivity > $1.lastActivity }
    }

    /// One conversation as the share sheet offers it: the title and avatar of the list. Nil when it is not mine (any more).
    public static func shareTarget(_ db: Database, conversationId: String, me: String) throws -> ShareTargets.Conversation? {
        guard let conversation = try ConversationRecord.fetchOne(db, key: conversationId),
              try MemberRecord.filter(Column("conversationId") == conversationId && Column("userId") == me).fetchCount(db) > 0
        else { return nil }
        let (title, avatar) = try titleAndAvatar(db, conversation, me: me)
        return ShareTargets.Conversation(
            id: conversation.id, kind: conversation.conversationKind, title: title, avatarMediaId: avatar,
            avatarEmoji: AvatarViewer.conversationEmoji(isGroup: conversation.isGroup, groupPhoto: avatar,
                                                        groupEmoji: conversation.avatarEmoji))
    }

    /// My direct conversations with the people I blocked (#3): never offered in the share sheet.
    public static func blockedDirectConversations(_ db: Database, me: String) throws -> [String] {
        let blocked = try blockedUserIds(db)
        guard !blocked.isEmpty else { return [] }
        return try Row.fetchAll(db, sql: """
            SELECT c.id AS id, m.userId AS userId FROM conversations c JOIN members m ON m.conversationId = c.id
            WHERE c.kind = 'direct' AND m.userId <> ? ORDER BY c.id
            """, arguments: [me])
            .filter { blocked.contains($0["userId"]) }
            .map { $0["id"] }
    }

    /// Newest first, `limit` rows: unacknowledged sends first (by local order), then by `seq`.
    /// The device clock (`createdAt` of pending rows) never decides the order.
    public static func messagePage(_ db: Database, conversationId: String, me: String, limit: Int) throws -> [MessageRow] {
        let messages = try newestMessages(db, conversationId: conversationId, limit: limit)
        // Local JPEG of photos (and posters of videos) still being sent, read here so a bubble never reads the
        // database itself.
        let pendingClientIds = messages.filter { $0.seq == nil && ($0.kind == "image" || $0.kind == "video") }
            .compactMap(\.clientId)
        var pendingImages: [String: Data] = [:]
        var pendingGifs: [String: String] = [:]
        for row in try Row.fetchAll(db, sql: """
            SELECT clientId, imageData, gifId FROM outbox WHERE (imageData IS NOT NULL OR gifId IS NOT NULL)
            AND clientId IN (\(databaseQuestionMarks(count: pendingClientIds.count)))
            """, arguments: StatementArguments(pendingClientIds)) {
            let clientId: String = row["clientId"]
            if let data: Data = row["imageData"] { pendingImages[clientId] = data }
            if let gifId: String = row["gifId"] { pendingGifs[clientId] = gifId }
        }
        let replyIds = Array(Set(messages.compactMap(\.replyToId)))
        // Read first: every name of the page is the member's name in this conversation (#261).
        let members = try MemberRecord.filter(Column("conversationId") == conversationId).fetchAll(db)
        let memberUsers = Dictionary(uniqueKeysWithValues: try UserRecord.filter(keys: members.map(\.userId)).fetchAll(db)
            .map { ($0.id, $0) })
        let memberRows = members.map { MemberRow(member: $0, user: memberUsers[$0.userId]) }
        let names = ConversationNames(members: memberRows)
        let replies = try MessageRecord.filter(keys: replyIds).fetchAll(db)
        let repliesById = Dictionary(uniqueKeysWithValues: replies.map { ($0.id, $0) })
        let reactions = try ReactionRecord
            .filter(messages.map(\.id).contains(Column("messageId")))
            .order(Column("createdAt"))
            .fetchAll(db)
        // Reactors too: someone who left the group keeps their name and photo under the bubble.
        let userIds = Array(Set(messages.map(\.authorId) + replies.map(\.authorId) + reactions.map(\.userId)))
        let users = Dictionary(uniqueKeysWithValues: try UserRecord.filter(keys: userIds).fetchAll(db).map { ($0.id, $0) })
        let reactionsByMessage = Dictionary(grouping: reactions, by: \.messageId)
        // The receipt counts the audience of « Qui a lu » (`ReadBy`, on `memberRows`), so the two always agree.
        // Read here, so the page follows a save (the bubble's « Déjà enregistrée », the menu, the swipe).
        let saved = try savedMediaIds(db, among: messages.compactMap(\.mediaId))
        // Read here too: « Traduire » and « Masquer la traduction » redraw the bubble at once.
        let translations = try privateTranslations(db, among: messages.map(\.id))

        return messages.map { message in
            var reply: ReplyPreview?
            if let replyId = message.replyToId {
                if let target = repliesById[replyId] {
                    reply = ReplyPreview(messageId: replyId, authorName: names.name(target.authorId, user: users[target.authorId]).text,
                                         text: previewText(kind: target.kind, body: target.body, deleted: target.isDeleted,
                                                           voiceDurationMs: target.voice?.durationMs, fileName: target.file?.name,
                                                           animated: target.image?.animated == true,
                                                           videoDurationMs: target.video?.durationMs))
                } else {
                    reply = ReplyPreview(messageId: replyId, authorName: "", text: "Message plus ancien")
                }
            }
            let summaries = ReactionSummary.group(reactionsByMessage[message.id] ?? [], me: me, users: users, names: names)
            var receipt: ReadReceipt?
            if message.authorId == me, message.seq != nil {
                receipt = ReadReceipt(ReadBy.of(message, members: memberRows, me: me))
            }
            return MessageRow(message: message, author: users[message.authorId], isMine: message.authorId == me,
                              reply: reply, reactions: summaries, receipt: receipt,
                              pendingImage: message.clientId.flatMap { pendingImages[$0] },
                              pendingGifId: message.clientId.flatMap { pendingGifs[$0] },
                              isSaved: message.mediaId.map { saved.contains($0) } ?? false,
                              authorName: names.name(message.authorId, user: users[message.authorId]),
                              privateTranslation: message.isDeleted ? nil : translations[message.id])
        }
    }

    /// This database holds that conversation (a notification without its account, multi-server rule 4).
    public static func conversationExists(_ db: Database, id: String) throws -> Bool {
        try ConversationRecord.exists(db, key: id)
    }

    public static func conversationDetails(_ db: Database, conversationId: String, me: String) throws -> ConversationDetails? {
        guard let conversation = try ConversationRecord.fetchOne(db, key: conversationId) else { return nil }
        let (title, avatar) = try titleAndAvatar(db, conversation, me: me)
        let members = try MemberRecord.filter(Column("conversationId") == conversationId).fetchAll(db)
        let users = Dictionary(uniqueKeysWithValues: try UserRecord.filter(keys: members.map(\.userId)).fetchAll(db)
            .map { ($0.id, $0) })
        // The owner, then the admins, then the members, each by name.
        func rank(_ row: MemberRow) -> Int { row.id == conversation.ownerUserId ? 0 : row.member.isAdmin ? 1 : 2 }
        let rows = members
            .map { MemberRow(member: $0, user: users[$0.userId]) }
            .sorted { (rank($0), $0.displayName.lowercased()) < (rank($1), $1.displayName.lowercased()) }
        let mine = members.first { $0.userId == me }
        return ConversationDetails(conversation: conversation, title: title, avatarMediaId: avatar, me: mine,
                                   members: rows,
                                   unreadCount: unread(lastSeq: conversation.lastSeq, lastReadSeq: mine?.lastReadSeq ?? conversation.lastSeq))
    }

    /// The Mac's notifications for messages that came over the live socket (see `LocalAlert`).
    public static func localAlerts(_ db: Database, for messages: [MessageDTO], me: String,
                                   now: Date = Date()) throws -> [LocalAlert.Content] {
        let myName = try UserRecord.fetchOne(db, key: me)?.displayName
        return try messages.compactMap { message in
            guard let conversation = try ConversationRecord.fetchOne(db, key: message.conversationId) else { return nil }
            let members = try MemberRecord.filter(Column("conversationId") == message.conversationId).fetchAll(db)
            let users = try UserRecord.filter(keys: members.map(\.userId)).fetchAll(db)
            let author = try UserRecord.fetchOne(db, key: message.authorId)
            // Nicknames (#261): « Le Baron @Rob dans Famille », and « @Le Baron » mentions Rob, as the push.
            let usersById = Dictionary(uniqueKeysWithValues: users.map { ($0.id, $0) })
            let humans = members.filter { usersById[$0.userId]?.isHuman == true }
            let rows = members.map { MemberRow(member: $0, user: usersById[$0.userId]) }
            let names = ConversationNames(members: rows)
            return LocalAlert.content(
                for: message, me: me, myName: myName, memberNames: users.filter(\.isHuman).map(\.displayName),
                mentionNames: Mentions.names(of: rows.filter { row in humans.contains { $0.userId == row.id } }),
                authorName: names.name(message.authorId, user: author).text, authorIsHuman: author.map(\.isHuman) ?? true,
                conversation: .init(kind: conversation.kind, title: conversation.title,
                                    mutedUntil: members.first { $0.userId == me }?.mutedUntil),
                now: now)
        }
    }

    /// My unread count in one conversation (the `unreadCount` of `conversationDetails`, in one
    /// small read), nil if the conversation is not in the store.
    public static func unreadCount(_ db: Database, conversationId: String, me: String) throws -> Int64? {
        guard let row = try Row.fetchOne(db, sql: """
            SELECT c.lastSeq AS lastSeq, COALESCE(m.lastReadSeq, c.lastSeq) AS lastReadSeq
            FROM conversations c LEFT JOIN members m ON m.conversationId = c.id AND m.userId = ?
            WHERE c.id = ?
            """, arguments: [me, conversationId]) else { return nil }
        return unread(lastSeq: row["lastSeq"], lastReadSeq: row["lastReadSeq"])
    }

    /// Everyone I can add to a group: « ia » first, then the other AI personas, then people, by name.
    /// Never me, a deleted account nor the system account `bije_app` (#213).
    public static func directory(_ db: Database, me: String) throws -> [UserRecord] {
        func rank(_ user: UserRecord) -> Int { user.id == BotUser.id ? 0 : user.isBot ? 1 : 2 }
        let users = try UserRecord.filter(Column("id") != me && Column("deleted") == false && Column("kind") != "system").fetchAll(db)
            .sorted { (rank($0), $0.displayName.lowercased()) < (rank($1), $1.displayName.lowercased()) }
        // The people I blocked are never offered (#3).
        return Blocking.offered(users, blocked: try blockedUserIds(db))
    }

    /// The people I blocked (#3), from my settings; empty before the server answered and with an older server.
    public static func blockedUserIds(_ db: Database) throws -> Set<String> {
        Set(try settings(db).blockedUserIds)
    }

    /// « Personnes bloquées »: the people I blocked, oldest first.
    public static func blockedPeople(_ db: Database) throws -> [BlockedPerson] {
        let ids = try settings(db).blockedUserIds
        let users = Dictionary(uniqueKeysWithValues: try UserRecord.filter(keys: ids).fetchAll(db).map { ($0.id, $0) })
        return BlockedPerson.list(ids, users: users)
    }

    /// My groups, most recent first, each with its members: « Conversations » in the choice of a Bijou's guests
    /// (#248, `BijouInviteGroups`).
    public static func bijouInviteGroups(_ db: Database, me: String) throws -> [BijouInviteGroups.Candidate] {
        let groups = try conversationList(db, me: me).filter(\.isGroup)
        let members = try MemberRecord.filter(groups.map(\.id).contains(Column("conversationId"))).fetchAll(db)
        let users = Dictionary(uniqueKeysWithValues: try UserRecord.filter(keys: Set(members.map(\.userId))).fetchAll(db)
            .map { ($0.id, $0) })
        let byConversation = Dictionary(grouping: members, by: \.conversationId)
        return groups.map { group in
            BijouInviteGroups.Candidate(conversation: group,
                                        members: (byConversation[group.id] ?? []).compactMap { users[$0.userId] })
        }
    }

    /// For the search of the conversation list: the other human members of my conversations,
    /// the people I have a direct conversation with, and the directory.
    public static func searchContext(_ db: Database, me: String) throws -> SearchContext {
        let rows = try Row.fetchAll(db, sql: """
            SELECT m.conversationId, c.kind AS conversationKind, u.id AS userId, u.displayName, u.kind AS userKind
            FROM members m
            JOIN members mine ON mine.conversationId = m.conversationId AND mine.userId = ?
            JOIN conversations c ON c.id = m.conversationId
            JOIN users u ON u.id = m.userId
            WHERE m.userId != ?
            """, arguments: [me, me])
        var context = SearchContext(directory: try directory(db, me: me))
        for row in rows {
            let userId: String = row["userId"]
            if row["conversationKind"] == "direct" { context.directPartners.insert(userId) }
            if row["userKind"] == "human" { context.memberNames[row["conversationId"], default: []].append(row["displayName"]) }
        }
        return context
    }

    public static func user(_ db: Database, id: String) throws -> UserRecord? {
        try UserRecord.fetchOne(db, key: id)
    }

    /// App badge: sum over my conversations of `last_seq - last_read_seq`, plus 1 for each one marked
    /// « non lu » with nothing to read (same rule as the server).
    public static func totalUnread(_ db: Database, me: String) throws -> Int {
        try Row.fetchAll(db, sql: """
            SELECT c.lastSeq AS lastSeq, m.lastReadSeq AS lastReadSeq, m.markedUnread AS markedUnread
            FROM conversations c JOIN members m ON m.conversationId = c.id AND m.userId = ?
            """, arguments: [me]).reduce(0) {
                $0 + Int(badgeShare(lastSeq: $1["lastSeq"], lastReadSeq: $1["lastReadSeq"], markedUnread: $1["markedUnread"]))
            }
    }

    /// My read position in each of my conversations: their notifications go up to it (#82).
    public static func readPositions(_ db: Database, me: String) throws -> [String: ReadNotifications.Position] {
        let rows = try Row.fetchAll(db, sql: """
            SELECT c.id AS id, c.lastSeq AS lastSeq, m.lastReadSeq AS lastReadSeq
            FROM conversations c JOIN members m ON m.conversationId = c.id AND m.userId = ?
            """, arguments: [me])
        return Dictionary(uniqueKeysWithValues: rows.map {
            ($0["id"], ReadNotifications.Position(lastReadSeq: $0["lastReadSeq"], lastSeq: $0["lastSeq"]))
        })
    }

    /// Highest acknowledged seq in a conversation (what `PUT /read` should send when it is visible).
    public static func latestSeq(_ db: Database, conversationId: String) throws -> Int64? {
        try Int64.fetchOne(db, sql: "SELECT MAX(seq) FROM messages WHERE conversationId = ?", arguments: [conversationId])
    }

    private static func titleAndAvatar(_ db: Database, _ conversation: ConversationRecord, me: String) throws -> (String, String?) {
        if conversation.isGroup {
            return (conversation.title ?? "Groupe", conversation.avatarMediaId)
        }
        let other = try UserRecord.fetchOne(db, sql: """
            SELECT u.* FROM members m JOIN users u ON u.id = m.userId
            WHERE m.conversationId = ? AND m.userId <> ? LIMIT 1
            """, arguments: [conversation.id, me])
        if let other { return (other.displayName, other.avatarMediaId) }
        // « Toi »: a direct conversation where I am alone has my own photo.
        let memberIds = try String.fetchAll(db, sql: "SELECT userId FROM members WHERE conversationId = ?",
                                            arguments: [conversation.id])
        if SelfConversation.isSelf(kind: conversation.kind, memberIds: memberIds, me: me) {
            return (SelfConversation.title, try UserRecord.fetchOne(db, key: me)?.avatarMediaId)
        }
        return ("Conversation", nil)
    }
}

extension Store {
    public func totalUnread(me: String) throws -> Int {
        try reader.read { db in try Queries.totalUnread(db, me: me) }
    }

    public func readPositions(me: String) throws -> [String: ReadNotifications.Position] {
        try reader.read { db in try Queries.readPositions(db, me: me) }
    }
}
