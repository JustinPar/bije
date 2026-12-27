import Foundation

/// Request bodies. Encoded with `BijeJSON.encoder()` (camelCase properties become snake_case keys);
/// nil optionals are omitted, which the server reads as null/absent.

public struct RegisterRequest: Encodable, Equatable, Sendable {
    public var inviteCode: String
    public var displayName: String
    public var password: String
    public var deviceName: String?
    /// `true`: « J'accepte les conditions d'utilisation » was ticked (#3); nil is left out (an older server ignores it).
    public var acceptedTerms: Bool?

    public init(inviteCode: String, displayName: String, password: String, deviceName: String?,
                acceptedTerms: Bool? = nil) {
        self.inviteCode = inviteCode
        self.displayName = displayName
        self.password = password
        self.deviceName = deviceName
        self.acceptedTerms = acceptedTerms
    }
}

public struct LoginRequest: Encodable, Equatable, Sendable {
    public var displayName: String
    public var password: String
    public var deviceName: String?

    public init(displayName: String, password: String, deviceName: String?) {
        self.displayName = displayName
        self.password = password
        self.deviceName = deviceName
    }
}

/// `POST /messages/{id}/report` (#3): the reason, trimmed, nil (sent as `null`) when blank.
public struct ReportRequest: Encodable, Equatable, Sendable {
    public var reason: String?

    public init(reason: String?) { self.reason = reason }

    enum CodingKeys: String, CodingKey { case reason }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if let reason { try c.encode(reason, forKey: .reason) } else { try c.encodeNil(forKey: .reason) }
    }
}

/// `POST /devices/push-token`. With several accounts the app computes its badge (`computesBadge`), and with the push
/// relay (#13) it sends the account's public key (`pushKey`, `keyId`) and whether the token is from Apple's sandbox
/// (`apnsSandbox`, a Debug build). Nil fields are left out.
public struct PushTokenRequest: Encodable, Equatable, Sendable {
    public var apnsToken: String
    public var computesBadge: Bool?
    public var pushKey: String?
    public var keyId: String?
    public var apnsSandbox: Bool?

    public init(apnsToken: String, computesBadge: Bool? = nil, pushKey: String? = nil, keyId: String? = nil,
                apnsSandbox: Bool? = nil) {
        self.apnsToken = apnsToken
        self.computesBadge = computesBadge
        self.pushKey = pushKey
        self.keyId = keyId
        self.apnsSandbox = apnsSandbox
    }
}

/// `PATCH /server/info` (the server's administrator, « Mon serveur »): an absent field is unchanged; `color`
/// `.remove` sends `null` (back to no colour).
public struct ServerInfoChange: Encodable, Equatable, Sendable {
    public enum ColorChange: Equatable, Sendable {
        case unchanged
        case set(String)
        case remove
    }

    public var name: String?
    public var shortName: String?
    public var color: ColorChange

    public init(name: String? = nil, shortName: String? = nil, color: ColorChange = .unchanged) {
        self.name = name
        self.shortName = shortName
        self.color = color
    }

    enum CodingKeys: String, CodingKey { case name, shortName, color }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(name, forKey: .name)
        try c.encodeIfPresent(shortName, forKey: .shortName)
        switch color {
        case .unchanged: break
        case .set(let value): try c.encode(value, forKey: .color)
        case .remove: try c.encodeNil(forKey: .color)
        }
    }
}

/// `PUT /server/icon`: a still image uploaded first with `POST /media` `purpose=avatar`.
public struct ServerIconRequest: Encodable, Equatable, Sendable {
    public var mediaId: String

    public init(mediaId: String) { self.mediaId = mediaId }
}

public struct DeleteAccountRequest: Encodable, Equatable, Sendable {
    public var password: String
}

public enum AvatarChange: Equatable, Sendable {
    case unchanged
    case set(String)
    case remove
}

public enum MessageStyleChange: Equatable, Sendable {
    case unchanged
    case set(MessageStyle)
    /// Back to the default bubbles.
    case reset
}

/// `{"bubble_color","text_color","font"}` of `PATCH /users/me`.
struct MessageStyleBody: Encodable {
    var bubbleColor: String
    var textColor: String
    var font: String

    init(_ style: MessageStyle) {
        bubbleColor = style.bubble.hex
        textColor = style.text.hex
        font = style.typeface.rawValue
    }
}

/// `PATCH /users/me`: `avatar_media_id: null` and `message_style: null` are sent explicitly to remove.
public struct UpdateProfileRequest: Encodable, Equatable, Sendable {
    public var displayName: String?
    public var avatar: AvatarChange
    public var messageStyle: MessageStyleChange

    public init(displayName: String? = nil, avatar: AvatarChange = .unchanged,
                messageStyle: MessageStyleChange = .unchanged) {
        self.displayName = displayName
        self.avatar = avatar
        self.messageStyle = messageStyle
    }

    enum CodingKeys: String, CodingKey {
        case displayName, avatarMediaId, messageStyle
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(displayName, forKey: .displayName)
        switch avatar {
        case .unchanged: break
        case .set(let id): try c.encode(id, forKey: .avatarMediaId)
        case .remove: try c.encodeNil(forKey: .avatarMediaId)
        }
        switch messageStyle {
        case .unchanged: break
        case .set(let style): try c.encode(MessageStyleBody(style), forKey: .messageStyle)
        case .reset: try c.encodeNil(forKey: .messageStyle)
        }
    }
}

public struct CreateConversationRequest: Encodable, Equatable, Sendable {
    public var kind: String            // "direct" | "group"
    public var title: String?
    public var memberIds: [String]
    /// Groups: "private" | "public" (#15); nil is left out, which the server reads as private.
    public var visibility: String?

    public init(kind: String, title: String?, memberIds: [String], visibility: String? = nil) {
        self.kind = kind
        self.title = title
        self.memberIds = memberIds
        self.visibility = visibility
    }
}

/// A text field of a PATCH: left out, set, or cleared with an explicit `null`.
public enum TextChange: Equatable, Sendable {
    case unchanged
    case set(String)
    case remove
}

/// A group member's role, the `role` of `MemberDTO`. The owner is an admin (`ConversationDTO.ownerUserId`).
public enum MemberRole: String, Codable, CaseIterable, Sendable {
    case admin
    case member
}

/// `PATCH /conversations/{id}` (group admins): rename, change the group photo or emoji, description, AI instructions,
/// visibility (the owner only), the role of new members and the AI memory. Absent fields are left unchanged;
/// `avatar_media_id: null` and `avatar_emoji: null` are sent explicitly to remove the photo and the emoji.
public struct UpdateConversationRequest: Encodable, Equatable, Sendable {
    public var title: String?
    public var avatar: AvatarChange
    /// The group's emoji in place of a photo: setting one removes the photo on the server, and a photo removes it.
    public var avatarEmoji: TextChange
    public var description: TextChange
    public var aiInstructions: TextChange
    /// "private" | "public" (#15); nil leaves it unchanged.
    public var visibility: String?
    public var newMemberRole: MemberRole?
    /// The group's AI memory (admins); nil leaves it unchanged.
    public var aiMemoryEnabled: Bool?
    /// With `aiMemoryEnabled: true`: read the last 2,000 messages first. Sent only then.
    public var aiMemoryBackfill: Bool?
    /// Hide the conversation from external AI agents: the group's flag (admins), or my own refusal in a direct
    /// conversation (the only field a direct conversation accepts). nil leaves it unchanged.
    public var agentsBlocked: Bool?

    public init(title: String? = nil, avatar: AvatarChange = .unchanged, avatarEmoji: TextChange = .unchanged,
                description: TextChange = .unchanged, aiInstructions: TextChange = .unchanged,
                visibility: String? = nil, newMemberRole: MemberRole? = nil,
                aiMemoryEnabled: Bool? = nil, aiMemoryBackfill: Bool? = nil, agentsBlocked: Bool? = nil) {
        self.title = title
        self.avatar = avatar
        self.avatarEmoji = avatarEmoji
        self.description = description
        self.aiInstructions = aiInstructions
        self.visibility = visibility
        self.newMemberRole = newMemberRole
        self.aiMemoryEnabled = aiMemoryEnabled
        self.aiMemoryBackfill = aiMemoryBackfill
        self.agentsBlocked = agentsBlocked
    }

    enum CodingKeys: String, CodingKey {
        case title, avatarMediaId, avatarEmoji, description, aiInstructions, visibility, newMemberRole, aiMemoryEnabled,
             aiMemoryBackfill, agentsBlocked
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(title, forKey: .title)
        try c.encodeIfPresent(visibility, forKey: .visibility)
        switch avatar {
        case .unchanged: break
        case .set(let id): try c.encode(id, forKey: .avatarMediaId)
        case .remove: try c.encodeNil(forKey: .avatarMediaId)
        }
        try encode(avatarEmoji, forKey: .avatarEmoji, in: &c)
        try encode(description, forKey: .description, in: &c)
        try encode(aiInstructions, forKey: .aiInstructions, in: &c)
        try c.encodeIfPresent(newMemberRole, forKey: .newMemberRole)
        try c.encodeIfPresent(aiMemoryEnabled, forKey: .aiMemoryEnabled)
        try c.encodeIfPresent(aiMemoryBackfill, forKey: .aiMemoryBackfill)
        try c.encodeIfPresent(agentsBlocked, forKey: .agentsBlocked)
    }

    private func encode(_ change: TextChange, forKey key: CodingKeys, in c: inout KeyedEncodingContainer<CodingKeys>) throws {
        switch change {
        case .unchanged: break
        case .set(let text): try c.encode(text, forKey: key)
        case .remove: try c.encodeNil(forKey: key)
        }
    }
}

public struct AddMemberRequest: Encodable, Equatable, Sendable {
    public var userId: String
}

/// `PATCH /conversations/{id}/members/{user_id}` (admins): give or take the admin role.
public struct SetMemberRoleRequest: Encodable, Equatable, Sendable {
    public var role: MemberRole
}

/// `PUT /conversations/{id}/owner` (the owner): hand the group to another human member.
public struct TransferOwnerRequest: Encodable, Equatable, Sendable {
    public var userId: String
}

/// `PUT /conversations/{id}/nickname` (#261): the full state of both fields, null removes one.
public struct NicknameRequest: Encodable, Equatable, Sendable {
    public var nickname: String?
    public var title: String?

    public init(nickname: String?, title: String?) {
        self.nickname = nickname
        self.title = title
    }

    private enum CodingKeys: String, CodingKey { case nickname, title }

    /// Nulls are written out: the server reads the whole state.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(nickname, forKey: .nickname)
        try c.encode(title, forKey: .title)
    }
}

public struct MuteRequest: Encodable, Equatable, Sendable {
    public var mutedUntil: String?     // RFC 3339; nil = unmute
}

public struct SendMessageRequest: Encodable, Equatable, Sendable {
    public var clientId: String
    public var kind: String            // "text" | "image" | "voice" | "file" | "video"
    public var body: String?
    public var mediaId: String?
    public var replyToId: String?
    /// The device's language (`fr`, `en-US`, `pt-BR`), read only by `/traduire` in reply without a language
    /// (2026-11-04); nil is left out.
    public var locale: String?

    public init(clientId: String, kind: String, body: String?, mediaId: String?, replyToId: String?,
                locale: String? = nil) {
        self.clientId = clientId
        self.kind = kind
        self.body = body
        self.mediaId = mediaId
        self.replyToId = replyToId
        self.locale = locale
    }

    /// The language the device prefers (BCP 47), what every send carries as `locale`.
    public static var deviceLocale: String? {
        Locale.preferredLanguages.first ?? Locale.current.identifier
    }
}

public struct EditMessageRequest: Encodable, Equatable, Sendable {
    public var body: String
}

/// The `poll` of a poll send (docs/superpowers/specs/2026-10-17-polls-design.md).
public struct NewPollRequest: Encodable, Equatable, Sendable {
    public var question: String
    public var options: [String]
    public var multiple: Bool
    public var anonymous: Bool
    public var allowAdd: Bool
    public var closesAt: String?       // RFC 3339; nil = never

    public init(question: String, options: [String], multiple: Bool, anonymous: Bool, allowAdd: Bool, closesAt: Date?) {
        self.question = question
        self.options = options
        self.multiple = multiple
        self.anonymous = anonymous
        self.allowAdd = allowAdd
        self.closesAt = closesAt.map(Timestamp.format)
    }
}

struct SendPollRequest: Encodable, Equatable, Sendable {
    var clientId: String
    var kind = "poll"
    var poll: NewPollRequest
}

struct VotePollRequest: Encodable, Equatable, Sendable {
    var optionIds: [String]
}

struct AddPollOptionRequest: Encodable, Equatable, Sendable {
    var text: String
}

public struct ReadRequest: Encodable, Equatable, Sendable {
    public var seq: Int64
}

public enum MediaPurpose: String, Sendable {
    case message
    case avatar
    case voice
    /// A Bijou's banner: a JPEG like a message photo.
    case banner
    /// Any file, sent as is (`MultipartBody` gets its name and type).
    case file
    /// A video message's MP4, with its poster (`MultipartFile.video`).
    case video
}

extension MediaPurpose {
    /// The `file` part of `POST /media`: a JPEG, the m4a of a voice message (#14), or a file whose own name and
    /// type `MultipartBody` is given (these are only its fallbacks).
    var fileName: String {
        switch self {
        case .message, .avatar, .banner: "photo.jpg"
        case .voice: "voice.m4a"
        case .file: "file"
        case .video: "video.mp4"
        }
    }

    var mimeType: String {
        switch self {
        case .message, .avatar, .banner: "image/jpeg"
        case .voice: "audio/mp4"
        case .file: FileAttachment.defaultMime
        case .video: VideoMessage.mime
        }
    }
}

/// `PUT /quick-reactions` and `PUT /conversations/:id/quick-reactions`: `emojis: null` is sent
/// explicitly to remove the list.
public struct QuickReactionsRequest: Encodable, Equatable, Sendable {
    public var emojis: [String]?

    public init(emojis: [String]?) { self.emojis = emojis }

    enum CodingKeys: String, CodingKey { case emojis }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if let emojis { try c.encode(emojis, forKey: .emojis) } else { try c.encodeNil(forKey: .emojis) }
    }
}

/// `PATCH /settings`: only the settings that change (nil fields are left out, so unchanged).
public struct UpdateSettingsRequest: Encodable, Equatable, Sendable {
    public var showOthersStyles: Bool?
    /// « Enregistrer les photos reçues », the account's setting.
    public var autoSavePhotos: Bool?
    /// « Enregistrer aussi les vidéos (en Wi-Fi) », the account's setting (#358).
    public var autoSaveVideos: Bool?

    public init(showOthersStyles: Bool? = nil, autoSavePhotos: Bool? = nil, autoSaveVideos: Bool? = nil) {
        self.showOthersStyles = showOthersStyles
        self.autoSavePhotos = autoSavePhotos
        self.autoSaveVideos = autoSaveVideos
    }

    public var isEmpty: Bool { showOthersStyles == nil && autoSavePhotos == nil && autoSaveVideos == nil }

    /// `settings` with this change made, as the server will answer it.
    public func applied(to settings: SettingsDTO) -> SettingsDTO {
        var settings = settings
        if let showOthersStyles { settings.showOthersStyles = showOthersStyles }
        if let autoSavePhotos { settings.autoSavePhotos = autoSavePhotos }
        if let autoSaveVideos { settings.autoSaveVideos = autoSaveVideos }
        return settings
    }
}

/// `PATCH /conversations/:id/settings`: my own choice for that conversation. `show_others_styles: null`
/// is sent explicitly to remove it (the general setting applies again).
public struct ConversationSettingsRequest: Encodable, Equatable, Sendable {
    public var showOthersStyles: Bool?

    public init(showOthersStyles: Bool?) { self.showOthersStyles = showOthersStyles }

    enum CodingKeys: String, CodingKey { case showOthersStyles }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if let showOthersStyles { try c.encode(showOthersStyles, forKey: .showOthersStyles) }
        else { try c.encodeNil(forKey: .showOthersStyles) }
    }

    /// `settings` with this change made to `conversationId`, as the server will answer it.
    public func applied(to settings: SettingsDTO, conversationId: String) -> SettingsDTO {
        var settings = settings
        settings.setOthersStylesChoice(showOthersStyles, in: conversationId)
        return settings
    }
}

/// `PUT /conversations/{id}/auto-save-photos`: my choice for one conversation; `auto_save_photos: null` is sent
/// explicitly to follow the account's setting again.
public struct AutoSavePhotosRequest: Encodable, Equatable, Sendable {
    public var autoSavePhotos: Bool?

    public init(autoSavePhotos: Bool?) { self.autoSavePhotos = autoSavePhotos }

    enum CodingKeys: String, CodingKey { case autoSavePhotos }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if let autoSavePhotos { try c.encode(autoSavePhotos, forKey: .autoSavePhotos) }
        else { try c.encodeNil(forKey: .autoSavePhotos) }
    }
}

/// `PATCH /conversations/:id` carrying only the group's quick reactions; `null` removes them.
public struct GroupQuickReactionsRequest: Encodable, Equatable, Sendable {
    public var quickReactions: [String]?

    public init(quickReactions: [String]?) { self.quickReactions = quickReactions }

    enum CodingKeys: String, CodingKey { case quickReactions }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if let quickReactions { try c.encode(quickReactions, forKey: .quickReactions) }
        else { try c.encodeNil(forKey: .quickReactions) }
    }
}

/// `POST /conversations/{id}/reminders` (#285): the composer's text as typed (`/rappel …` or `/rappelperso …`).
public struct ReminderRequest: Encodable, Equatable, Sendable {
    public var clientId: String
    public var text: String
    public var replyToId: String?

    public init(clientId: String, text: String, replyToId: String?) {
        self.clientId = clientId
        self.text = text
        self.replyToId = replyToId
    }
}

/// `POST /commands/bijou-draft` (#319): the composer's whole text, `/bijou` included.
struct BijouDraftRequest: Encodable, Equatable, Sendable {
    var text: String
}

/// `POST /search/ask`: « Demander à l'IA »; no `conversation_id` asks about all my conversations.
struct AskRequest: Encodable, Equatable, Sendable {
    var question: String
    var conversationId: String?
}

/// `POST /messages/{id}/translation`: `lang` a code or a name of the list (« Traduire en… »), nil for « Traduire »,
/// which the server reads from `locale` (the device's language), then French. Nils are left out.
public struct PrivateTranslationRequest: Encodable, Equatable, Sendable {
    public var lang: String?
    public var locale: String?

    public init(lang: String?, locale: String?) {
        self.lang = lang
        self.locale = locale
    }
}

/// `POST /invites`: `uses` sign-ups (1 to 20), lasting `days` (1 to 30); nil leaves it out (1 sign-up, 7 days).
public struct CreateInviteRequest: Encodable, Equatable, Sendable {
    public var uses: Int?
    public var days: Int?

    public init(uses: Int? = nil, days: Int? = nil) {
        self.uses = uses
        self.days = days
    }
}
