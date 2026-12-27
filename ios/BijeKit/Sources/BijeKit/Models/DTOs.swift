import Foundation

/// Wire shapes, field for field from docs/superpowers/research/2026-09-30-server-api.md section 3.
/// Ids are lowercase UUID strings, kept as `String` so they round-trip byte for byte.

public enum BotUser {
    public static let id = "00000000-0000-4000-8000-000000000001"
    public static let displayName = "ia"
}

public struct UserDTO: Codable, Equatable, Sendable {
    public var id: String
    public var displayName: String
    public var avatarMediaId: String?
    public var kind: String            // "human" | "bot" | "system" (bije_app, #213)
    /// Message style chosen by this user, all three nil for the default bubbles (and from servers
    /// older than the feature, which omit the keys).
    public var bubbleColor: String?
    public var textColor: String?
    public var font: String?
    /// The account was deleted (#86): kept as the author of past messages, never offered in a
    /// picker. False from servers older than the feature, which omit the key.
    public var deleted: Bool

    public init(id: String, displayName: String, avatarMediaId: String? = nil, kind: String = "human",
                bubbleColor: String? = nil, textColor: String? = nil, font: String? = nil, deleted: Bool = false) {
        self.id = id
        self.displayName = displayName
        self.avatarMediaId = avatarMediaId
        self.kind = kind
        self.bubbleColor = bubbleColor
        self.textColor = textColor
        self.font = font
        self.deleted = deleted
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        displayName = try c.decode(String.self, forKey: .displayName)
        avatarMediaId = try c.decodeIfPresent(String.self, forKey: .avatarMediaId)
        kind = try c.decode(String.self, forKey: .kind)
        bubbleColor = try c.decodeIfPresent(String.self, forKey: .bubbleColor)
        textColor = try c.decodeIfPresent(String.self, forKey: .textColor)
        font = try c.decodeIfPresent(String.self, forKey: .font)
        deleted = try c.decodeIfPresent(Bool.self, forKey: .deleted) ?? false
    }
}

public struct ConversationDTO: Codable, Equatable, Sendable {
    public var id: String
    public var kind: String            // "direct" | "group"
    public var title: String?
    public var avatarMediaId: String?
    /// The group's emoji, drawn in place of a photo; nil without one, always nil for a direct conversation and when
    /// `avatarMediaId` is set, and from servers older than the feature, which omit the key.
    public var avatarEmoji: String?
    public var lastSeq: Int64
    public var createdAt: Date
    /// Quick reactions a group admin chose for everyone in the group. nil: none (and from servers
    /// older than the feature, which omit the key).
    public var quickReactions: [String]?
    /// The group's king; nil without one or from servers older than the feature.
    public var kingUserId: String?
    /// What the group is about (admins set it); nil when empty or from older servers.
    public var description: String?
    /// Instructions @ia follows in this group (admins set them); nil when empty or from older servers.
    public var aiInstructions: String?
    /// The group's owner, always an admin; nil for a direct conversation, a group without humans, or
    /// from servers older than the feature.
    public var ownerUserId: String?
    /// Role given to the humans added from now on, `"admin"` | `"member"`; nil for a direct
    /// conversation and from older servers.
    public var newMemberRole: String?
    /// "private" | "public" (#15): anyone can find and join a public group. Always "private" for a
    /// direct conversation, and from servers older than the feature, which omit the key.
    public var visibility: String
    /// The group's AI memory is on; nil from servers older than the feature (the memory section stays hidden).
    public var aiMemoryEnabled: Bool?
    /// External AI agents (MCP) cannot see the conversation: the group's flag, or in a direct conversation
    /// either member's refusal (`MemberDTO.agentsBlocked`). nil from servers older than the feature (switch hidden).
    public var agentsBlocked: Bool?
    /// The Bijou whose discussion this is (the apps draw a calendar icon); nil for any other conversation and
    /// from servers older than the feature.
    public var bijouId: String?

    public init(id: String, kind: String, title: String?, avatarMediaId: String? = nil, avatarEmoji: String? = nil,
                lastSeq: Int64, createdAt: Date,
                quickReactions: [String]? = nil, kingUserId: String? = nil,
                description: String? = nil, aiInstructions: String? = nil,
                ownerUserId: String? = nil, newMemberRole: String? = nil,
                visibility: String = GroupVisibility.private, aiMemoryEnabled: Bool? = nil,
                agentsBlocked: Bool? = nil,
                bijouId: String? = nil) {
        self.id = id
        self.kind = kind
        self.title = title
        self.avatarMediaId = avatarMediaId
        self.avatarEmoji = avatarEmoji
        self.lastSeq = lastSeq
        self.createdAt = createdAt
        self.quickReactions = quickReactions
        self.kingUserId = kingUserId
        self.description = description
        self.aiInstructions = aiInstructions
        self.ownerUserId = ownerUserId
        self.newMemberRole = newMemberRole
        self.visibility = visibility
        self.aiMemoryEnabled = aiMemoryEnabled
        self.agentsBlocked = agentsBlocked
        self.bijouId = bijouId
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = try c.decode(String.self, forKey: .kind)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        avatarMediaId = try c.decodeIfPresent(String.self, forKey: .avatarMediaId)
        avatarEmoji = try c.decodeIfPresent(String.self, forKey: .avatarEmoji)
        lastSeq = try c.decode(Int64.self, forKey: .lastSeq)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        quickReactions = try c.decodeIfPresent([String].self, forKey: .quickReactions)
        kingUserId = try c.decodeIfPresent(String.self, forKey: .kingUserId)
        description = try c.decodeIfPresent(String.self, forKey: .description)
        aiInstructions = try c.decodeIfPresent(String.self, forKey: .aiInstructions)
        ownerUserId = try c.decodeIfPresent(String.self, forKey: .ownerUserId)
        newMemberRole = try c.decodeIfPresent(String.self, forKey: .newMemberRole)
        visibility = try c.decodeIfPresent(String.self, forKey: .visibility) ?? GroupVisibility.private
        aiMemoryEnabled = try c.decodeIfPresent(Bool.self, forKey: .aiMemoryEnabled)
        agentsBlocked = try c.decodeIfPresent(Bool.self, forKey: .agentsBlocked)
        bijouId = try c.decodeIfPresent(String.self, forKey: .bijouId)
    }
}

/// One group of `GET /conversations/public` (#15): what someone outside it sees before joining.
public struct PublicConversationDTO: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var avatarMediaId: String?
    /// The group's emoji in place of a photo; nil without one and from servers older than the feature.
    public var avatarEmoji: String?
    public var description: String?
    /// Human members only: the AI personas are not counted, so it can be 0 once every human left.
    public var memberCount: Int
    public var isMember: Bool
    /// Became public after my last visit of the list, and I am not in it: « Nouveau », and the dot on the
    /// « Groupes publics » button. False from servers older than the feature, which omit the key.
    public var isNew: Bool
    /// The last visible message (no system line, nothing deleted), whatever its age; nil without any.
    public var lastMessageAt: Date?
    /// Messages of the last 8 weeks brought to 30 days. nil from servers older than the activity, which
    /// hides it all (no chart, no text, the member count alone).
    public var messagesPerMonth: Int?
    /// Messages of each of the last 8 weeks, the oldest first; nil from older servers.
    public var activity: [Int]?

    public init(id: String, title: String, avatarMediaId: String? = nil, avatarEmoji: String? = nil, description: String? = nil,
                memberCount: Int, isMember: Bool, isNew: Bool = false, lastMessageAt: Date? = nil,
                messagesPerMonth: Int? = nil, activity: [Int]? = nil) {
        self.id = id
        self.title = title
        self.avatarMediaId = avatarMediaId
        self.avatarEmoji = avatarEmoji
        self.description = description
        self.memberCount = memberCount
        self.isMember = isMember
        self.isNew = isNew
        self.lastMessageAt = lastMessageAt
        self.messagesPerMonth = messagesPerMonth
        self.activity = activity
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        avatarMediaId = try c.decodeIfPresent(String.self, forKey: .avatarMediaId)
        avatarEmoji = try c.decodeIfPresent(String.self, forKey: .avatarEmoji)
        description = try c.decodeIfPresent(String.self, forKey: .description)
        memberCount = try c.decode(Int.self, forKey: .memberCount)
        isMember = try c.decode(Bool.self, forKey: .isMember)
        isNew = try c.decodeIfPresent(Bool.self, forKey: .isNew) ?? false
        lastMessageAt = try c.decodeIfPresent(Date.self, forKey: .lastMessageAt)
        messagesPerMonth = try c.decodeIfPresent(Int.self, forKey: .messagesPerMonth)
        activity = try c.decodeIfPresent([Int].self, forKey: .activity)
    }
}

/// `GET /conversations/public`: every public group of the server, the new ones first, then by name.
public struct PublicConversationsResponse: Codable, Equatable, Sendable {
    public var conversations: [PublicConversationDTO]
    /// When the server read the list, kept as sent (to the microsecond) and given back to
    /// `PUT /conversations/public/seen`. Nil from an older server.
    public var listedAt: String?

    public init(conversations: [PublicConversationDTO], listedAt: String? = nil) {
        self.conversations = conversations
        self.listedAt = listedAt
    }
}

/// `PUT /conversations/public/seen`: the visit, as of the list seen.
public struct PublicGroupsSeenRequest: Encodable, Sendable {
    public var listedAt: String

    public init(listedAt: String) {
        self.listedAt = listedAt
    }
}

public struct MemberDTO: Codable, Equatable, Sendable {
    public var conversationId: String
    public var userId: String
    public var role: String            // "admin" | "member"
    public var joinedAt: Date
    public var lastReadSeq: Int64
    public var mutedUntil: Date?
    /// « Marquer comme non lu »: shown unread with nothing to read, until the next `PUT /read`.
    /// False from servers older than the feature, which omit the key.
    public var markedUnread: Bool
    /// This member refuses external AI agents in this direct conversation; always false in a group (the flag is
    /// on the conversation). False from servers older than the feature, which omit the key.
    public var agentsBlocked: Bool
    /// My nickname and title in this group (#261); nil from servers older than the feature, which omit the keys.
    public var nickname: String?
    public var title: String?

    public init(conversationId: String, userId: String, role: String = "member", joinedAt: Date,
                lastReadSeq: Int64 = 0, mutedUntil: Date? = nil, markedUnread: Bool = false, agentsBlocked: Bool = false,
                nickname: String? = nil, title: String? = nil) {
        self.conversationId = conversationId
        self.userId = userId
        self.role = role
        self.joinedAt = joinedAt
        self.lastReadSeq = lastReadSeq
        self.mutedUntil = mutedUntil
        self.markedUnread = markedUnread
        self.agentsBlocked = agentsBlocked
        self.nickname = nickname
        self.title = title
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        conversationId = try c.decode(String.self, forKey: .conversationId)
        userId = try c.decode(String.self, forKey: .userId)
        role = try c.decode(String.self, forKey: .role)
        joinedAt = try c.decode(Date.self, forKey: .joinedAt)
        lastReadSeq = try c.decode(Int64.self, forKey: .lastReadSeq)
        mutedUntil = try c.decodeIfPresent(Date.self, forKey: .mutedUntil)
        markedUnread = try c.decodeIfPresent(Bool.self, forKey: .markedUnread) ?? false
        agentsBlocked = try c.decodeIfPresent(Bool.self, forKey: .agentsBlocked) ?? false
        nickname = try c.decodeIfPresent(String.self, forKey: .nickname)
        title = try c.decodeIfPresent(String.self, forKey: .title)
    }
}

/// A voice message's length and transcript (#14); nil on other kinds and from older servers.
public struct VoiceDTO: Codable, Equatable, Sendable {
    public var durationMs: Int
    /// "pending" | "done" | "failed"
    public var status: String
    /// nil until done; "" when no speech was detected.
    public var transcript: String?
    /// Only past a minute, and only when the AI could make one.
    public var summary: String?
    /// The server deleted the audio file (retention): the player gives way to « Audio expiré ».
    public var audioExpired: Bool

    public init(durationMs: Int, status: String = "pending", transcript: String? = nil, summary: String? = nil,
                audioExpired: Bool = false) {
        self.durationMs = durationMs
        self.status = status
        self.transcript = transcript
        self.summary = summary
        self.audioExpired = audioExpired
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        durationMs = try c.decode(Int.self, forKey: .durationMs)
        status = try c.decode(String.self, forKey: .status)
        transcript = try c.decodeIfPresent(String.self, forKey: .transcript)
        summary = try c.decodeIfPresent(String.self, forKey: .summary)
        audioExpired = try c.decodeIfPresent(Bool.self, forKey: .audioExpired) ?? false
    }
}

/// A file sent as is: its name, size in bytes and type (MIME). nil on other kinds, once deleted, and from
/// older servers (which omit the key).
public struct FileDTO: Codable, Equatable, Sendable {
    public var name: String
    public var size: Int
    public var mime: String

    public init(name: String, size: Int, mime: String) {
        self.name = name
        self.size = size
        self.mime = mime
    }
}

/// The picture of an `image` message (#13): its stored type, size in pixels, and whether it moves (a GIF or a
/// WebP kept as is). nil on other kinds, once deleted, and from older servers (a still photo then).
public struct ImageDTO: Codable, Equatable, Hashable, Sendable {
    public var mime: String
    public var width: Int
    public var height: Int
    public var animated: Bool

    public init(mime: String, width: Int, height: Int, animated: Bool) {
        self.mime = mime
        self.width = width
        self.height = height
        self.animated = animated
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mime = try c.decodeIfPresent(String.self, forKey: .mime) ?? "image/jpeg"
        width = try c.decodeIfPresent(Int.self, forKey: .width) ?? 0
        height = try c.decodeIfPresent(Int.self, forKey: .height) ?? 0
        animated = try c.decodeIfPresent(Bool.self, forKey: .animated) ?? false
    }
}

/// The video of a `video` message (spec 2026-11-12-video-messages-design.md): its length, its display size (the
/// rotation applied; 0 when unknown), its size in bytes and type, and whether a poster (`GET /media/{id}/thumb`)
/// exists. nil on other kinds, once deleted, and from older servers (which omit the key).
public struct VideoDTO: Codable, Equatable, Hashable, Sendable {
    public var durationMs: Int
    public var width: Int
    public var height: Int
    public var size: Int
    public var mime: String
    public var poster: Bool

    public init(durationMs: Int, width: Int, height: Int, size: Int, mime: String = "video/mp4", poster: Bool) {
        self.durationMs = durationMs
        self.width = width
        self.height = height
        self.size = size
        self.mime = mime
        self.poster = poster
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        durationMs = try c.decodeIfPresent(Int.self, forKey: .durationMs) ?? 0
        width = try c.decodeIfPresent(Int.self, forKey: .width) ?? 0
        height = try c.decodeIfPresent(Int.self, forKey: .height) ?? 0
        size = try c.decodeIfPresent(Int.self, forKey: .size) ?? 0
        mime = try c.decodeIfPresent(String.self, forKey: .mime) ?? "video/mp4"
        poster = try c.decodeIfPresent(Bool.self, forKey: .poster) ?? false
    }
}

/// One result of `GET /gifs/trending` or `/gifs/search` (#13): Klipy's id, its title, the preview's size.
public struct GifItem: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var width: Int
    public var height: Int

    public init(id: String, title: String, width: Int, height: Int) {
        self.id = id
        self.title = title
        self.width = width
        self.height = height
    }
}

/// A page of GIF results; `hasNext` asks for `page + 1`.
public struct GifPage: Codable, Equatable, Sendable {
    public var items: [GifItem]
    public var hasNext: Bool

    public init(items: [GifItem], hasNext: Bool) {
        self.items = items
        self.hasNext = hasNext
    }
}

public struct MessageDTO: Codable, Equatable, Sendable {
    public var id: String
    public var conversationId: String
    public var seq: Int64
    public var authorId: String
    public var kind: String            // "text" | "image" | "system" | "voice" | "file" | "poll" | "bijou" | "video"
    public var body: String            // "" when empty or deleted, never null
    public var mediaId: String?
    public var replyToId: String?
    public var clientId: String?
    public var createdAt: Date
    public var editedAt: Date?
    public var deletedAt: Date?
    public var voice: VoiceDTO?
    /// The card under a link (#121), filled in later by `message.updated`; nil when none.
    public var linkPreview: LinkPreviewDTO?
    /// File messages only; the body is the caption.
    public var file: FileDTO?
    /// Image messages (#13): type, size and `animated`; nil from older servers.
    public var image: ImageDTO?
    /// Sent by the author's AI agent (MCP): « via l'IA de … » under the bubble. Nil from older servers.
    public var viaAgent: Bool?
    /// Poll messages: question, answers, totals; nil for other kinds, once deleted, and from older servers.
    public var poll: PollDTO?
    /// `bijou` messages: the event card; nil for other kinds, once deleted, and from older servers.
    public var bijou: BijouCardDTO?
    /// When a `/rappel` brings this message back (#267); nil once it came back, and from older servers.
    public var remindAt: Date?
    /// A `/traduire` message (docs/superpowers/specs/2026-11-04-translate-command-design.md): « 🌐 Traduit du
    /// français » under the bubble, and the original when kept. Nil otherwise, once edited, and from older servers.
    public var translation: TranslationDTO?
    /// `video` messages: length, size, poster; nil for other kinds, once deleted, and from older servers.
    public var video: VideoDTO?

    public init(id: String, conversationId: String, seq: Int64, authorId: String, kind: String = "text",
                body: String, mediaId: String? = nil, replyToId: String? = nil, clientId: String? = nil,
                createdAt: Date, editedAt: Date? = nil, deletedAt: Date? = nil, voice: VoiceDTO? = nil,
                linkPreview: LinkPreviewDTO? = nil, file: FileDTO? = nil, image: ImageDTO? = nil,
                viaAgent: Bool? = nil, poll: PollDTO? = nil, bijou: BijouCardDTO? = nil, remindAt: Date? = nil,
                translation: TranslationDTO? = nil, video: VideoDTO? = nil) {
        self.id = id
        self.conversationId = conversationId
        self.seq = seq
        self.authorId = authorId
        self.kind = kind
        self.body = body
        self.mediaId = mediaId
        self.replyToId = replyToId
        self.clientId = clientId
        self.createdAt = createdAt
        self.editedAt = editedAt
        self.deletedAt = deletedAt
        self.voice = voice
        self.linkPreview = linkPreview
        self.file = file
        self.image = image
        self.viaAgent = viaAgent
        self.poll = poll
        self.bijou = bijou
        self.remindAt = remindAt
        self.translation = translation
        self.video = video
    }
}

/// The translation a `/traduire` message carries: `own`, the author's text translated (`original`: what they
/// typed), or `quoted`, the quoted message translated by a reader (no `original`: it is the quote just above).
/// `label` comes from the server, ready to show (« 🌐 Traduit du français »); `from` is nil when the detected
/// language is not one of the list.
public struct TranslationDTO: Codable, Equatable, Hashable, Sendable {
    public var kind: String            // "own" | "quoted"
    public var from: String?
    public var to: String
    public var label: String
    public var original: String?

    public init(kind: String, from: String?, to: String, label: String, original: String?) {
        self.kind = kind
        self.from = from
        self.to = to
        self.label = label
        self.original = original
    }
}

/// `POST /messages/{id}/translation` (spec 2026-11-04-translate-command-design.md, « Traduction privée »): the message
/// translated for me alone. `to`: the language asked, `from`: the one detected, nil when not in the list; `label` is
/// ready to show (« 🌐 Traduit de l'anglais »); `text` the translation.
public struct PrivateTranslationDTO: Codable, Equatable, Sendable {
    public var messageId: String
    public var to: String
    public var from: String?
    public var label: String
    public var text: String

    public init(messageId: String, to: String, from: String?, label: String, text: String) {
        self.messageId = messageId
        self.to = to
        self.from = from
        self.label = label
        self.text = text
    }
}

/// One language « Traduire en… » offers (`GET /translation/languages`): its ISO 639-1 code and its French name.
public struct TranslationLanguage: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var code: String
    /// « anglais ».
    public var name: String
    public var id: String { code }

    public init(code: String, name: String) {
        self.code = code
        self.name = name
    }
}

/// A poll (docs/superpowers/specs/2026-10-17-polls-design.md). `myVotes`: my answers, only in answers made for
/// me (send, history, snapshot, vote); nil in shared events, where the stored value is kept.
public struct PollDTO: Codable, Equatable, Sendable {
    public var question: String
    public var multiple: Bool
    public var anonymous: Bool
    public var allowAdd: Bool
    public var closesAt: Date?
    public var closedAt: Date?
    /// People who voted, not votes.
    public var voterCount: Int
    public var options: [PollOptionDTO]
    public var myVotes: [String]?

    public init(question: String, multiple: Bool = false, anonymous: Bool = false, allowAdd: Bool = false,
                closesAt: Date? = nil, closedAt: Date? = nil, voterCount: Int = 0, options: [PollOptionDTO],
                myVotes: [String]? = nil) {
        self.question = question
        self.multiple = multiple
        self.anonymous = anonymous
        self.allowAdd = allowAdd
        self.closesAt = closesAt
        self.closedAt = closedAt
        self.voterCount = voterCount
        self.options = options
        self.myVotes = myVotes
    }
}

public struct PollOptionDTO: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var text: String
    public var votes: Int
    /// Nil in an anonymous poll.
    public var voters: [String]?
    public var addedBy: String?

    public init(id: String, text: String, votes: Int = 0, voters: [String]? = [], addedBy: String? = nil) {
        self.id = id
        self.text = text
        self.votes = votes
        self.voters = voters
        self.addedBy = addedBy
    }
}

/// What the server read from the page behind the first link of a message. Always has a title;
/// the image (served by `/media`) and its size are nil when the page has none.
public struct LinkPreviewDTO: Codable, Equatable, Sendable {
    public var url: String
    public var siteName: String?
    public var title: String?
    public var description: String?
    public var imageMediaId: String?
    public var imageWidth: Int?
    public var imageHeight: Int?

    public init(url: String, siteName: String? = nil, title: String? = nil, description: String? = nil,
                imageMediaId: String? = nil, imageWidth: Int? = nil, imageHeight: Int? = nil) {
        self.url = url
        self.siteName = siteName
        self.title = title
        self.description = description
        self.imageMediaId = imageMediaId
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
    }

    /// The page to open, only for an `http://` or `https://` URL (any case): never `javascript:` or another
    /// scheme. Without it, no card is shown.
    public var webURL: URL? {
        guard let url = URL(string: url), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              url.host?.isEmpty == false else { return nil }
        return url
    }
}

public struct ReactionDTO: Codable, Equatable, Sendable {
    public var messageId: String
    public var userId: String
    public var emoji: String
    public var createdAt: Date

    public init(messageId: String, userId: String, emoji: String, createdAt: Date) {
        self.messageId = messageId
        self.userId = userId
        self.emoji = emoji
        self.createdAt = createdAt
    }
}

public struct SessionResponse: Codable, Equatable, Sendable {
    public var token: String
    public var user: UserDTO
    public var deviceId: String

    public init(token: String, user: UserDTO, deviceId: String) {
        self.token = token
        self.user = user
        self.deviceId = deviceId
    }
}

public struct DeviceDTO: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String?
    public var hasPush: Bool
    public var createdAt: Date
    public var lastSeenAt: Date
    public var current: Bool
}

public struct DevicesResponse: Codable, Equatable, Sendable {
    public var devices: [DeviceDTO]
}

public struct UsersResponse: Codable, Equatable, Sendable {
    public var users: [UserDTO]
}

public struct UploadResponse: Codable, Equatable, Sendable {
    public var id: String
    public var width: Int
    public var height: Int
    public var size: Int
    public var mime: String
    /// Voice uploads only (#14): the length the server read in the file.
    public var durationMs: Int?
    /// File uploads only: the name the server kept (cleaned).
    public var fileName: String?

    public init(id: String, width: Int, height: Int, size: Int, mime: String = "image/jpeg", durationMs: Int? = nil,
                fileName: String? = nil) {
        self.id = id
        self.width = width
        self.height = height
        self.size = size
        self.mime = mime
        self.durationMs = durationMs
        self.fileName = fileName
    }
}

public struct SummaryResponse: Codable, Equatable, Sendable {
    public var summary: String
    public var fromSeq: Int64
    public var toSeq: Int64
    public var model: String
    public var unreadCount: Int64

    public init(summary: String, fromSeq: Int64, toSeq: Int64, model: String, unreadCount: Int64) {
        self.summary = summary
        self.fromSeq = fromSeq
        self.toSeq = toSeq
        self.model = model
        self.unreadCount = unreadCount
    }
}

public struct ReadResponse: Codable, Equatable, Sendable {
    public var seq: Int64
}

public struct ConversationWithMembers: Codable, Equatable, Sendable {
    public var conversation: ConversationDTO
    public var members: [MemberDTO]
    /// Creating a group (#3): the people asked for but not added because they blocked me. Empty otherwise, and from
    /// servers older than the feature, which omit the key.
    public var skippedMemberIds: [String]

    public init(conversation: ConversationDTO, members: [MemberDTO], skippedMemberIds: [String] = []) {
        self.conversation = conversation
        self.members = members
        self.skippedMemberIds = skippedMemberIds
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        conversation = try c.decode(ConversationDTO.self, forKey: .conversation)
        members = try c.decode([MemberDTO].self, forKey: .members)
        skippedMemberIds = try c.decodeIfPresent([String].self, forKey: .skippedMemberIds) ?? []
    }
}

public struct Snapshot: Codable, Equatable, Sendable {
    public var users: [UserDTO]
    public var conversations: [ConversationDTO]
    public var members: [MemberDTO]
    public var messages: [MessageDTO]
    public var reactions: [ReactionDTO]

    public init(users: [UserDTO] = [], conversations: [ConversationDTO] = [], members: [MemberDTO] = [],
                messages: [MessageDTO] = [], reactions: [ReactionDTO] = []) {
        self.users = users
        self.conversations = conversations
        self.members = members
        self.messages = messages
        self.reactions = reactions
    }
}

public struct SyncResponse: Decodable, Equatable, Sendable {
    public var events: [EventDTO]
    public var snapshot: Snapshot?
    public var cursor: Int64
    public var hasMore: Bool

    public init(events: [EventDTO] = [], snapshot: Snapshot? = nil, cursor: Int64, hasMore: Bool = false) {
        self.events = events
        self.snapshot = snapshot
        self.cursor = cursor
        self.hasMore = hasMore
    }
}

/// `{"error":{"code":"...","message":"..."}}`
public struct ErrorEnvelope: Decodable, Equatable, Sendable {
    public struct Body: Decodable, Equatable, Sendable {
        public var code: String
        public var message: String
    }
    public var error: Body
}

public struct ConversationQuickReactionsDTO: Codable, Equatable, Sendable {
    public var conversationId: String
    public var emojis: [String]

    public init(conversationId: String, emojis: [String]) {
        self.conversationId = conversationId
        self.emojis = emojis
    }
}

/// `GET /quick-reactions`: my own lists, the general one (nil: none) and one per conversation I
/// customised. The group admin's list is not here: it travels with the conversation.
public struct QuickReactionsResponse: Codable, Equatable, Sendable {
    public var global: [String]?
    public var conversations: [ConversationQuickReactionsDTO]

    public init(global: [String]? = nil, conversations: [ConversationQuickReactionsDTO] = []) {
        self.global = global
        self.conversations = conversations
    }
}

/// `GET /settings` and the answer to `PATCH /settings`: my settings, the same on every device of my
/// account. Nobody else sees them. `SettingsDTO()` holds the server's defaults.
public struct SettingsDTO: Codable, Equatable, Sendable {
    /// « Afficher les styles des autres », my general choice: off (the default since 2026-10-20), others'
    /// bubbles keep the default style (see `MessageStyle.displayed`). A conversation's own choice wins.
    public var showOthersStyles: Bool
    /// My own choice of others' styles for some conversations (spec 2026-10-20). nil from servers older
    /// than the feature, which omit the key (kept nil in the store, so the screens can hide the choice).
    public var conversations: [ConversationSettingsDTO]?
    /// « Enregistrer les photos reçues » (spec 2026-10-20-media-links-files-design.md): my phones save the photos
    /// others send me as they arrive. False from servers older than the feature, which omit the key.
    public var autoSavePhotos: Bool
    /// My own choice for some conversations, over `autoSavePhotos` (`PUT /conversations/{id}/auto-save-photos`),
    /// ordered by conversation id. Empty from servers older than the feature, which omit the key.
    public var autoSavePhotosOverrides: [AutoSaveOverrideDTO]
    /// « Enregistrer aussi les vidéos (en Wi-Fi) » (#358): the videos of the conversations whose photos save
    /// themselves save too, on a network not charged by use. False from servers older than the feature, which omit
    /// the key.
    public var autoSaveVideos: Bool
    /// The account accepted the terms of use (#3), at sign-up or with `PUT /users/me/terms`; false: the blocking
    /// « Conditions d'utilisation » sheet shows first. True from servers older than the feature, which omit the key
    /// (they ask nothing), and before the first answer.
    public var termsAccepted: Bool
    /// The people I blocked (#3, `PUT /users/{id}/block`), oldest first. Empty from servers older than the feature,
    /// which omit the key.
    public var blockedUserIds: [String]

    public init(showOthersStyles: Bool = false, conversations: [ConversationSettingsDTO]? = [],
                autoSavePhotos: Bool = false, autoSavePhotosOverrides: [AutoSaveOverrideDTO] = [],
                autoSaveVideos: Bool = false, termsAccepted: Bool = true, blockedUserIds: [String] = []) {
        self.showOthersStyles = showOthersStyles
        self.conversations = conversations
        self.autoSavePhotos = autoSavePhotos
        self.autoSavePhotosOverrides = autoSavePhotosOverrides
        self.autoSaveVideos = autoSaveVideos
        self.termsAccepted = termsAccepted
        self.blockedUserIds = blockedUserIds
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        showOthersStyles = try c.decode(Bool.self, forKey: .showOthersStyles)
        conversations = try c.decodeIfPresent([ConversationSettingsDTO].self, forKey: .conversations)
        autoSavePhotos = try c.decodeIfPresent(Bool.self, forKey: .autoSavePhotos) ?? false
        autoSavePhotosOverrides = try c.decodeIfPresent([AutoSaveOverrideDTO].self, forKey: .autoSavePhotosOverrides) ?? []
        autoSaveVideos = try c.decodeIfPresent(Bool.self, forKey: .autoSaveVideos) ?? false
        termsAccepted = try c.decodeIfPresent(Bool.self, forKey: .termsAccepted) ?? true
        blockedUserIds = try c.decodeIfPresent([String].self, forKey: .blockedUserIds) ?? []
    }

    /// These settings with `userId` blocked (added last, as the server orders them) or unblocked.
    public func settingBlocked(_ userId: String, _ blocked: Bool) -> SettingsDTO {
        var settings = self
        settings.blockedUserIds.removeAll { $0 == userId }
        if blocked { settings.blockedUserIds.append(userId) }
        return settings
    }

    /// Whether the server knows a choice of others' styles per conversation: false for one older than 2026-10-20.
    public var supportsConversationChoices: Bool { conversations != nil }

    /// My own choice of others' styles in this conversation; nil: none, the general one applies.
    public func othersStylesChoice(in conversationId: String) -> Bool? {
        conversations?.first { $0.conversationId == conversationId }?.showOthersStyles
    }

    /// Whether others' bubbles keep their style in this conversation: my choice there, else my general one.
    public func showsOthersStyles(in conversationId: String) -> Bool {
        othersStylesChoice(in: conversationId) ?? showOthersStyles
    }

    /// Sets (or, with nil, removes) my own choice of others' styles for one conversation, as the server does.
    public mutating func setOthersStylesChoice(_ show: Bool?, in conversationId: String) {
        var mine = (conversations ?? []).filter { $0.conversationId != conversationId }
        if let show { mine.append(ConversationSettingsDTO(conversationId: conversationId, showOthersStyles: show)) }
        conversations = mine
    }

    /// My choice for one conversation, nil when it follows `autoSavePhotos`.
    public func autoSavePhotos(in conversationId: String) -> Bool? {
        autoSavePhotosOverrides.first { $0.conversationId == conversationId }?.autoSavePhotos
    }

    /// These settings with my choice for one conversation changed (nil: back to the account's), ordered as the
    /// server orders them.
    public func settingAutoSavePhotos(_ value: Bool?, in conversationId: String) -> SettingsDTO {
        var settings = self
        var overrides = autoSavePhotosOverrides.filter { $0.conversationId != conversationId }
        if let value { overrides.append(AutoSaveOverrideDTO(conversationId: conversationId, autoSavePhotos: value)) }
        settings.autoSavePhotosOverrides = overrides.sorted { $0.conversationId < $1.conversationId }
        return settings
    }
}

/// One entry of `SettingsDTO.conversations`: my own choice for that conversation, which wins over the general one.
public struct ConversationSettingsDTO: Codable, Equatable, Sendable {
    public var conversationId: String
    public var showOthersStyles: Bool

    public init(conversationId: String, showOthersStyles: Bool) {
        self.conversationId = conversationId
        self.showOthersStyles = showOthersStyles
    }
}

/// One of my own « Enregistrer les photos reçues » choices: « Toujours » (true) or « Jamais » (false) in this conversation.
public struct AutoSaveOverrideDTO: Codable, Equatable, Sendable {
    public var conversationId: String
    public var autoSavePhotos: Bool

    public init(conversationId: String, autoSavePhotos: Bool) {
        self.conversationId = conversationId
        self.autoSavePhotos = autoSavePhotos
    }
}

/// `GET /conversations/{id}/shared?tab=`: a page of « Médias, liens et fichiers », newest first. `nextBefore`: the
/// `before` of the next page, nil when nothing is older (a page of « Liens » may be short, even empty, and have one).
public struct SharedPageDTO: Codable, Equatable, Sendable {
    public var messages: [MessageDTO]
    public var nextBefore: Int64?

    public init(messages: [MessageDTO], nextBefore: Int64? = nil) {
        self.messages = messages
        self.nextBefore = nextBefore
    }
}

/// `GET /search/messages` (#31): a page of results, newest first, without reactions. `nextBefore`: the `before` of the
/// next page (the id of this page's last message), nil once a page is not full.
public struct SearchPageDTO: Codable, Equatable, Sendable {
    public var messages: [MessageDTO]
    public var nextBefore: String?

    public init(messages: [MessageDTO], nextBefore: String? = nil) {
        self.messages = messages
        self.nextBefore = nextBefore
    }
}

/// `POST /search/ask`: « Demander à l'IA » (spec 2026-11-06-ask-ai-search-design.md). The answer in plain text, the
/// messages it relies on (3 at most, in its order, empty when it cites none), the searches it made, the model.
public struct AskAnswerDTO: Codable, Equatable, Sendable {
    public var answer: String
    public var sources: [MessageDTO]
    public var queries: [String]
    public var model: String

    public init(answer: String, sources: [MessageDTO] = [], queries: [String] = [], model: String = "") {
        self.answer = answer
        self.sources = sources
        self.queries = queries
        self.model = model
    }
}

/// `GET /conversations/{id}/messages?before=<seq>`: older history, ascending `seq`, deleted messages included, with
/// those messages' reactions.
public struct MessagesPageDTO: Codable, Equatable, Sendable {
    public var messages: [MessageDTO]
    public var reactions: [ReactionDTO]

    public init(messages: [MessageDTO] = [], reactions: [ReactionDTO] = []) {
        self.messages = messages
        self.reactions = reactions
    }
}

/// The tabs of « Médias, liens et fichiers », as `GET /conversations/{id}/shared?tab=` names them: `image` messages
/// (photos and GIFs), `text` messages holding a link, `file` messages.
public enum SharedTab: String, CaseIterable, Hashable, Sendable {
    case media
    case links
    case files
}

/// `GET /users/me/stats?period=`: 7 rolling days, the calendar month (Paris), or all time.
public enum StatsPeriod: String, CaseIterable, Sendable {
    case week, month, all
}

/// `GET /conversations/{id}/leaderboard`: reactions received since the group began, best first.
public struct LeaderboardResponse: Codable, Equatable, Sendable {
    public var since: Date
    public var entries: [LeaderboardEntry]
    public var kingUserId: String?

    public init(since: Date, entries: [LeaderboardEntry], kingUserId: String? = nil) {
        self.since = since
        self.entries = entries
        self.kingUserId = kingUserId
    }
}

public struct LeaderboardEntry: Codable, Equatable, Sendable, Identifiable {
    public var userId: String
    public var score: Int
    public var id: String { userId }

    public init(userId: String, score: Int) {
        self.userId = userId
        self.score = score
    }
}

public struct PersonCount: Codable, Equatable, Sendable, Identifiable {
    public var userId: String
    public var count: Int
    public var id: String { userId }

    public init(userId: String, count: Int) {
        self.userId = userId
        self.count = count
    }
}

/// My most reacted message of the period, with its text: it may not be in the local cache.
public struct StarMessage: Codable, Equatable, Sendable {
    public var messageId: String
    public var conversationId: String
    public var count: Int
    public var body: String
    public var kind: String

    public init(messageId: String, conversationId: String, count: Int, body: String, kind: String) {
        self.messageId = messageId
        self.conversationId = conversationId
        self.count = count
        self.body = body
        self.kind = kind
    }
}

/// `GET /users/me/stats`: the previous period is nil for `all`.
public struct MyStatsResponse: Codable, Equatable, Sendable {
    public var period: String
    public var received: Int
    public var given: Int
    public var receivedPrevious: Int?
    public var givenPrevious: Int?
    public var fans: [PersonCount]
    public var favorites: [PersonCount]
    public var topReceivedEmoji: String?
    public var topGivenEmoji: String?
    public var starMessage: StarMessage?
    public var crowns: [String]

    public init(period: String, received: Int, given: Int, receivedPrevious: Int? = nil, givenPrevious: Int? = nil,
                fans: [PersonCount] = [], favorites: [PersonCount] = [], topReceivedEmoji: String? = nil,
                topGivenEmoji: String? = nil, starMessage: StarMessage? = nil, crowns: [String] = []) {
        self.period = period
        self.received = received
        self.given = given
        self.receivedPrevious = receivedPrevious
        self.givenPrevious = givenPrevious
        self.fans = fans
        self.favorites = favorites
        self.topReceivedEmoji = topReceivedEmoji
        self.topGivenEmoji = topGivenEmoji
        self.starMessage = starMessage
        self.crowns = crowns
    }
}

/// One entry of `GET /commands` (#267): what the « / » menu offers. `kind` is `server` (sent as is, run by the
/// server) or `app` (a shortcut the app opens itself); kept as text so a newer kind is just hidden.
public struct SlashCommand: Codable, Equatable, Sendable, Identifiable {
    public var name: String
    public var usage: String
    public var description: String
    public var kind: String
    /// Other names the server accepts for it (`/remind` for `/rappel`), never shown in the menu; [] from older servers.
    public var aliases: [String]

    public var id: String { name }

    public init(name: String, usage: String, description: String, kind: String, aliases: [String] = []) {
        self.name = name
        self.usage = usage
        self.description = description
        self.kind = kind
        self.aliases = aliases
    }

    private enum CodingKeys: String, CodingKey { case name, usage, description, kind, aliases }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        usage = try container.decode(String.self, forKey: .usage)
        description = try container.decode(String.self, forKey: .description)
        kind = try container.decode(String.self, forKey: .kind)
        aliases = try container.decodeIfPresent([String].self, forKey: .aliases) ?? []
    }
}

/// A pending reminder (#285): `shared` (`/rappel`, posted for everyone when due), `personal` (`/rappelperso`, for
/// me alone) or `quoted` (`/rappelatous`, the message comes back; `text` is then the message's). Kept as text so a
/// newer kind still shows.
public struct ReminderDTO: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var conversationId: String
    public var kind: String
    public var text: String
    public var dueAt: Date
    public var replyToId: String?
    public var messageId: String?
    public var createdAt: Date

    public init(id: String, conversationId: String, kind: String, text: String, dueAt: Date,
                replyToId: String? = nil, messageId: String? = nil, createdAt: Date) {
        self.id = id
        self.conversationId = conversationId
        self.kind = kind
        self.text = text
        self.dueAt = dueAt
        self.replyToId = replyToId
        self.messageId = messageId
        self.createdAt = createdAt
    }
}

/// `POST /commands/bijou-draft` (#319): the Bijou screen's name, and its start when the text named a moment.
public struct BijouDraftDTO: Codable, Equatable, Sendable {
    public var title: String
    public var startsAt: Date?

    public init(title: String, startsAt: Date? = nil) {
        self.title = title
        self.startsAt = startsAt
    }
}

/// One of my invitations (spec 2026-12-27-one-click-server-design.md): `link` (`<PUBLIC_URL>/invite/<code>`) is what
/// « Inviter quelqu'un » shares.
public struct InviteDTO: Codable, Equatable, Sendable, Identifiable {
    public var code: String
    public var link: String
    public var usesLeft: Int
    public var expiresAt: Date
    public var createdAt: Date

    public var id: String { code }

    public init(code: String, link: String, usesLeft: Int, expiresAt: Date, createdAt: Date) {
        self.code = code
        self.link = link
        self.usesLeft = usesLeft
        self.expiresAt = expiresAt
        self.createdAt = createdAt
    }
}

/// `GET /invites`: my active invitations, the most recent first.
public struct InviteListResponse: Codable, Equatable, Sendable {
    public var invites: [InviteDTO]
}
