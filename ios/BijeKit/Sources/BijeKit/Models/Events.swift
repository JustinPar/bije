import Foundation

/// One row of the server event journal, decoded according to `type` (API contract section 5).
public struct EventDTO: Decodable, Equatable, Sendable {
    public var id: Int64
    public var conversationId: String?
    public var type: String
    public var payload: EventPayload
    public var createdAt: Date

    public init(id: Int64, conversationId: String?, payload: EventPayload, createdAt: Date) {
        self.id = id
        self.conversationId = conversationId
        self.type = payload.typeName
        self.payload = payload
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case id, conversationId, type, payload, createdAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int64.self, forKey: .id)
        conversationId = try c.decodeIfPresent(String.self, forKey: .conversationId)
        type = try c.decode(String.self, forKey: .type)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        switch type {
        case "message.new":
            payload = .messageNew(try c.decode(MessagePayload.self, forKey: .payload).message)
        case "message.updated":
            payload = .messageUpdated(try c.decode(MessagePayload.self, forKey: .payload).message)
        case "reaction.set":
            payload = .reactionSet(try c.decode(ReactionPayload.self, forKey: .payload))
        case "reaction.unset":
            payload = .reactionUnset(try c.decode(ReactionPayload.self, forKey: .payload))
        case "read.updated":
            payload = .readUpdated(try c.decode(ReadPayload.self, forKey: .payload))
        case "conversation.updated":
            payload = .conversationUpdated(try c.decode(ConversationBundle.self, forKey: .payload))
        case "member.added":
            payload = .memberAdded(try c.decode(MemberAddedPayload.self, forKey: .payload))
        case "member.removed":
            payload = .memberRemoved(try c.decode(MemberRemovedPayload.self, forKey: .payload))
        case "member.updated":
            payload = .memberUpdated(try c.decode(MemberUpdatedPayload.self, forKey: .payload))
        case "user.updated":
            payload = .userUpdated(try c.decode(UserPayload.self, forKey: .payload).user)
        case "quick_reactions.changed":
            payload = .quickReactionsChanged
        case "settings.changed":
            payload = .settingsChanged
        case "ai_memory.changed":
            payload = .aiMemoryChanged(try c.decode(AiMemoryPayload.self, forKey: .payload).conversationId)
        case "poll.voted":
            payload = .pollVoted(try c.decode(PollVotedPayload.self, forKey: .payload))
        case "bijou.changed":
            payload = .bijouChanged(try c.decode(BijouPayload.self, forKey: .payload).bijouId)
        case "bijou_suggestion.changed":
            payload = .bijouSuggestionChanged(try c.decode(BijouSuggestionPayload.self, forKey: .payload).conversationId)
        case "public_groups.changed":
            payload = .publicGroupsChanged
        default:
            payload = .unknown(type)
        }
    }
}

public enum EventPayload: Equatable, Sendable {
    case messageNew(MessageDTO)
    case messageUpdated(MessageDTO)
    case reactionSet(ReactionPayload)
    case reactionUnset(ReactionPayload)
    case readUpdated(ReadPayload)
    case conversationUpdated(ConversationBundle)
    case memberAdded(MemberAddedPayload)
    case memberRemoved(MemberRemovedPayload)
    case memberUpdated(MemberUpdatedPayload)
    case userUpdated(UserDTO)
    case quickReactionsChanged
    case settingsChanged
    /// The group's AI memory changed: an open memory screen reloads; nothing is stored.
    case aiMemoryChanged(String)
    /// Private to me: my answers to a poll, also for an anonymous one (my other devices follow).
    case pollVoted(PollVotedPayload)
    /// A Bijou changed (answers, edit, cancellation): the session refetches it; nothing is stored here.
    case bijouChanged(String)
    /// Private to me: my « Qui est chaud ? » suggestions changed (the conversation they come from).
    case bijouSuggestionChanged(String)
    /// A group became public or private (for everyone), or my visit of the public groups was recorded on
    /// another of my devices (for me): the dot on « Groupes publics » is read again; nothing is stored.
    case publicGroupsChanged
    case unknown(String)

    public var typeName: String {
        switch self {
        case .messageNew: "message.new"
        case .messageUpdated: "message.updated"
        case .reactionSet: "reaction.set"
        case .reactionUnset: "reaction.unset"
        case .readUpdated: "read.updated"
        case .conversationUpdated: "conversation.updated"
        case .memberAdded: "member.added"
        case .memberRemoved: "member.removed"
        case .memberUpdated: "member.updated"
        case .userUpdated: "user.updated"
        case .quickReactionsChanged: "quick_reactions.changed"
        case .settingsChanged: "settings.changed"
        case .aiMemoryChanged: "ai_memory.changed"
        case .pollVoted: "poll.voted"
        case .bijouChanged: "bijou.changed"
        case .bijouSuggestionChanged: "bijou_suggestion.changed"
        case .publicGroupsChanged: "public_groups.changed"
        case .unknown(let type): type
        }
    }
}

struct MessagePayload: Decodable { var message: MessageDTO }

public struct PollVotedPayload: Codable, Equatable, Sendable {
    public var messageId: String
    public var optionIds: [String]

    public init(messageId: String, optionIds: [String]) {
        self.messageId = messageId
        self.optionIds = optionIds
    }
}
struct AiMemoryPayload: Decodable { var conversationId: String }
struct BijouPayload: Decodable { var bijouId: String }
struct BijouSuggestionPayload: Decodable { var conversationId: String }
struct UserPayload: Decodable { var user: UserDTO }

public struct ReactionPayload: Codable, Equatable, Sendable {
    public var conversationId: String
    public var messageId: String
    public var userId: String
    public var emoji: String

    public init(conversationId: String, messageId: String, userId: String, emoji: String) {
        self.conversationId = conversationId
        self.messageId = messageId
        self.userId = userId
        self.emoji = emoji
    }
}

public struct ReadPayload: Codable, Equatable, Sendable {
    public var conversationId: String
    public var userId: String
    public var seq: Int64

    public init(conversationId: String, userId: String, seq: Int64) {
        self.conversationId = conversationId
        self.userId = userId
        self.seq = seq
    }
}

/// Plain form `{conversation}` (create, PATCH) or add-member bundle with members/messages/reactions.
public struct ConversationBundle: Codable, Equatable, Sendable {
    public var conversation: ConversationDTO
    public var members: [MemberDTO]?
    public var messages: [MessageDTO]?
    public var reactions: [ReactionDTO]?

    public init(conversation: ConversationDTO, members: [MemberDTO]? = nil, messages: [MessageDTO]? = nil,
                reactions: [ReactionDTO]? = nil) {
        self.conversation = conversation
        self.members = members
        self.messages = messages
        self.reactions = reactions
    }
}

public struct MemberAddedPayload: Codable, Equatable, Sendable {
    public var conversationId: String
    public var member: MemberDTO
    public var user: UserDTO

    public init(conversationId: String, member: MemberDTO, user: UserDTO) {
        self.conversationId = conversationId
        self.member = member
        self.user = user
    }
}

public struct MemberRemovedPayload: Codable, Equatable, Sendable {
    public var conversationId: String
    public var userId: String

    public init(conversationId: String, userId: String) {
        self.conversationId = conversationId
        self.userId = userId
    }
}

public struct MemberUpdatedPayload: Codable, Equatable, Sendable {
    public var conversationId: String
    public var member: MemberDTO

    public init(conversationId: String, member: MemberDTO) {
        self.conversationId = conversationId
        self.member = member
    }
}
