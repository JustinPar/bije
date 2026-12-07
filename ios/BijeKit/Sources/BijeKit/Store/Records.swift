import Foundation
import GRDB

public struct UserRecord: Codable, Equatable, Sendable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "users"
    public var id: String
    public var displayName: String
    public var avatarMediaId: String?
    public var kind: String
    public var bubbleColor: String?
    public var textColor: String?
    public var font: String?
    /// A deleted account (#86): shown as the author of its past messages, never offered in a picker.
    public var deleted: Bool

    public var isBot: Bool { kind == "bot" }
    /// The server's own account `bije_app` (#213): signs the disk alert and the release notes, never
    /// a member, never offered in a picker, a search or a mention.
    public var isSystem: Bool { kind == "system" }
    /// Neither an AI nor the system account.
    public var isHuman: Bool { !isBot && !isSystem }

    public init(_ dto: UserDTO) {
        id = dto.id
        displayName = dto.displayName
        avatarMediaId = dto.avatarMediaId
        kind = dto.kind
        bubbleColor = dto.bubbleColor
        textColor = dto.textColor
        font = dto.font
        deleted = dto.deleted
    }
}

public struct ConversationRecord: Codable, Equatable, Sendable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "conversations"
    public var id: String
    public var kind: String
    public var title: String?
    public var avatarMediaId: String?
    /// The group's emoji in place of a photo, nil when none (the server never sends it with a photo).
    public var avatarEmoji: String?
    public var lastSeq: Int64
    public var createdAt: Date
    /// The list of quick reactions a group admin set for everyone (stored as JSON), nil when none.
    public var quickReactions: [String]?
    /// The group's king, nil when none.
    public var kingUserId: String?
    /// What the group is about, nil when none.
    public var description: String?
    /// Instructions @ia follows in this group, nil when none.
    public var aiInstructions: String?
    /// The group's owner, nil when none (or from an older server).
    public var ownerUserId: String?
    /// `"admin"` | `"member"` for a group, nil for a direct conversation (or from an older server).
    public var newMemberRole: String?
    /// "private" | "public" (#15), always "private" for a direct conversation.
    public var visibility: String
    /// The AI memory switch, nil from an older server.
    public var aiMemoryEnabled: Bool?
    /// External AI agents blocked (effective state), nil from an older server.
    public var agentsBlocked: Bool?
    /// The Bijou this discussion belongs to, nil for any other conversation.
    public var bijouId: String?

    public var isGroup: Bool { kind == "group" }
    /// Direct message, private group, public group or a Bijou's discussion.
    public var conversationKind: ConversationKind { ConversationKind(kind: kind, visibility: visibility, bijouId: bijouId) }

    public init(_ dto: ConversationDTO) {
        id = dto.id
        kind = dto.kind
        title = dto.title
        avatarMediaId = dto.avatarMediaId
        avatarEmoji = dto.avatarEmoji
        lastSeq = dto.lastSeq
        createdAt = dto.createdAt
        quickReactions = dto.quickReactions
        kingUserId = dto.kingUserId
        description = dto.description
        aiInstructions = dto.aiInstructions
        ownerUserId = dto.ownerUserId
        newMemberRole = dto.newMemberRole
        visibility = dto.visibility
        aiMemoryEnabled = dto.aiMemoryEnabled
        agentsBlocked = dto.agentsBlocked
        bijouId = dto.bijouId
    }
}

public struct MemberRecord: Codable, Equatable, Sendable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "members"
    public var conversationId: String
    public var userId: String
    public var role: String
    public var joinedAt: Date
    public var lastReadSeq: Int64
    public var mutedUntil: Date?
    public var markedUnread: Bool
    /// My own refusal of external AI agents in a direct conversation.
    public var agentsBlocked: Bool
    /// This member's nickname and title in the group (#261), shown through `MemberName`.
    public var nickname: String?
    public var title: String?

    public var isAdmin: Bool { role == "admin" }

    public init(_ dto: MemberDTO) {
        conversationId = dto.conversationId
        userId = dto.userId
        role = dto.role
        joinedAt = dto.joinedAt
        lastReadSeq = dto.lastReadSeq
        mutedUntil = dto.mutedUntil
        markedUnread = dto.markedUnread
        agentsBlocked = dto.agentsBlocked
        nickname = dto.nickname
        title = dto.title
    }
}

public enum DeliveryStatus: String, Codable, Sendable {
    case sent
    case pending
    case failed
}

public struct MessageRecord: Codable, Equatable, Sendable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "messages"
    public var id: String
    public var conversationId: String
    public var seq: Int64?
    public var authorId: String
    public var kind: String
    public var body: String
    public var mediaId: String?
    public var replyToId: String?
    public var clientId: String?
    public var createdAt: Date
    public var editedAt: Date?
    public var deletedAt: Date?
    public var status: DeliveryStatus
    public var localOrder: Int64
    /// Voice messages only (#14), stored as JSON.
    public var voice: VoiceDTO?
    /// Stored as JSON, nil when none.
    public var linkPreview: LinkPreviewDTO?
    /// File messages only, stored as JSON.
    public var file: FileDTO?
    /// Image messages (#13), stored as JSON; `animated` decides the bubble and the previews.
    public var image: ImageDTO?
    /// Sent by the author's AI agent: « via l'IA de … » under the bubble.
    public var viaAgent: Bool
    /// Poll messages, stored as JSON with my answers (`myVotes`), which shared events leave out.
    public var poll: PollDTO?
    /// Bijou cards, stored as JSON with my answer (`myStatus`), which shared events leave out.
    public var bijou: BijouCardDTO?
    /// When a `/rappel` brings this message back (#267): « ⏰ Reviendra le … » under the bubble.
    public var remindAt: Date?
    /// A `/traduire` message: « 🌐 Traduit du français » under the bubble, and its original; stored as JSON.
    public var translation: TranslationDTO?
    /// Video messages: length, display size and whether a poster exists; stored as JSON.
    public var video: VideoDTO?

    public var isDeleted: Bool { deletedAt != nil }
    /// Stable SwiftUI identity: does not change when a pending row becomes the server row.
    /// Scoped to the author, like the server's `UNIQUE (author_id, client_id)`: several AI personas
    /// answering one message may share a `client_id`, and duplicate identities hide rows.
    public var stableId: String { clientId.map { "\(authorId):\($0)" } ?? id }

    public static func localId(clientId: String) -> String { "local:\(clientId)" }

    public init(_ dto: MessageDTO, localOrder: Int64 = 0) {
        id = dto.id
        conversationId = dto.conversationId
        seq = dto.seq
        authorId = dto.authorId
        kind = dto.kind
        body = dto.body
        mediaId = dto.mediaId
        replyToId = dto.replyToId
        clientId = dto.clientId
        createdAt = dto.createdAt
        editedAt = dto.editedAt
        deletedAt = dto.deletedAt
        status = .sent
        self.localOrder = localOrder
        voice = dto.voice
        linkPreview = dto.linkPreview
        file = dto.file
        image = dto.image
        viaAgent = dto.viaAgent ?? false
        poll = dto.poll
        bijou = dto.bijou
        remindAt = dto.remindAt
        translation = dto.translation
        video = dto.video
    }

    public init(pendingClientId clientId: String, conversationId: String, authorId: String, kind: String,
                body: String, replyToId: String?, createdAt: Date, localOrder: Int64, voice: VoiceDTO? = nil,
                file: FileDTO? = nil, image: ImageDTO? = nil, video: VideoDTO? = nil) {
        id = Self.localId(clientId: clientId)
        self.conversationId = conversationId
        seq = nil
        self.authorId = authorId
        self.kind = kind
        self.body = body
        mediaId = nil
        self.replyToId = replyToId
        self.clientId = clientId
        self.createdAt = createdAt
        editedAt = nil
        deletedAt = nil
        status = .pending
        self.localOrder = localOrder
        self.voice = voice
        linkPreview = nil
        self.file = file
        self.image = image
        viaAgent = false
        poll = nil
        bijou = nil
        remindAt = nil
        translation = nil
        self.video = video
    }
}

public struct ReactionRecord: Codable, Equatable, Sendable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "reactions"
    public var messageId: String
    public var userId: String
    public var emoji: String
    public var createdAt: Date

    public init(_ dto: ReactionDTO) {
        messageId = dto.messageId
        userId = dto.userId
        emoji = dto.emoji
        createdAt = dto.createdAt
    }

    public init(messageId: String, userId: String, emoji: String, createdAt: Date) {
        self.messageId = messageId
        self.userId = userId
        self.emoji = emoji
        self.createdAt = createdAt
    }
}

public struct OutboxRecord: Codable, Equatable, Sendable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "outbox"
    public var clientId: String
    public var conversationId: String
    public var kind: String
    public var body: String?
    public var replyToId: String?
    public var imageData: Data?
    public var mediaId: String?
    public var localOrder: Int64
    /// Files only: name, size and type. Their bytes wait on disk (`Store.outboxFileURL`), not in `imageData`.
    public var file: FileDTO?
    /// A GIF chosen in the picker (#13): uploaded by its Klipy id (`purpose=gif`), never from bytes.
    public var gifId: String? = nil
    /// Videos only: length, display size, size. The compressed file waits on disk (`Store.outboxFileURL`), like a
    /// file's; its poster, when there is one, in `imageData`.
    public var video: VideoDTO? = nil

    /// Photos and voice messages upload their bytes (`imageData`, whatever the kind) before the send, files and
    /// videos theirs from disk.
    public var hasUpload: Bool { kind == "image" || kind == "voice" || kind == "file" || kind == "video" }
}

struct MetaRecord: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "meta"
    var key: String
    var value: String
}

public enum MetaKey: String, Sendable {
    case cursor
    case meUserId
    case deviceId
    case serverURL
    /// `QuickReactionsResponse` as JSON: my own lists, mirrored from `GET /quick-reactions`.
    case quickReactionPrefs
    /// "1" once `GET /quick-reactions` answered; absent before, and after a 404 (older server).
    case quickReactionsSupported
    /// `SettingsDTO` as JSON: my settings, mirrored from `GET /settings`.
    case settings
    /// "1" once `GET /settings` answered; absent before, and after a 404 (older server).
    case settingsSupported
    /// "1" when the compaction after a wipe failed (#306): `Store.onDisk` retries it at the next launch.
    case needsCompaction
}
