import Foundation

// Bijoux: events with their own discussion (docs/superpowers/specs/2026-10-20-bijoux-design.md, contract: section « Bijoux »).

/// My answer to a Bijou. `invited` is never sent, only read.
public enum BijouStatus: String, Codable, Equatable, Sendable {
    case invited, going, maybe, declined
}

public enum BijouVisibility: String, Codable, Equatable, Sendable {
    case private_ = "private"
    case public_ = "public"
}

extension KeyedDecodingContainer {
    /// An enum value this app does not know reads as absent instead of failing the whole payload.
    func decodeLenient<T: Decodable>(_ type: T.Type, forKey key: Key) -> T? {
        (try? decodeIfPresent(type, forKey: key)) ?? nil
    }
}

/// `GET /bijoux?when=`.
public enum BijouWhen: String, Equatable, Sendable {
    case upcoming, past
}

public struct BijouCounts: Codable, Equatable, Sendable {
    public var going: Int
    public var maybe: Int
    public var invited: Int

    public init(going: Int, maybe: Int, invited: Int) {
        self.going = going
        self.maybe = maybe
        self.invited = invited
    }
}

/// The stored full image of a banner (`GET /media/{id}`).
public struct BannerDTO: Codable, Equatable, Sendable {
    public var id: String
    public var width: Int?
    public var height: Int?

    public init(id: String, width: Int? = nil, height: Int? = nil) {
        self.id = id
        self.width = width
        self.height = height
    }
}

/// A row of `responses` whose status this app does not know decodes as nil and is dropped by the Bijou.
private struct LossyResponse: Decodable {
    var value: BijouResponseDTO?
    init(from decoder: Decoder) throws { value = try? BijouResponseDTO(from: decoder) }
}

public struct BijouResponseDTO: Codable, Equatable, Sendable {
    public var userId: String
    public var status: BijouStatus
    public var invitedBy: String?

    public init(userId: String, status: BijouStatus, invitedBy: String? = nil) {
        self.userId = userId
        self.status = status
        self.invitedBy = invitedBy
    }
}

public struct BijouDTO: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    /// Its discussion (a group).
    public var conversationId: String
    /// The conversation it was made from; nil once that one is gone.
    public var originConversationId: String?
    public var ownerId: String
    /// The human admins of the discussion, the owner first.
    public var organizerIds: [String]
    public var title: String
    public var description: String?
    public var location: String?
    public var startsAt: Date
    public var endsAt: Date?
    public var banner: BannerDTO?
    public var visibility: BijouVisibility
    public var guestsCanInvite: Bool
    public var cancelledAt: Date?
    public var counts: BijouCounts
    public var responses: [BijouResponseDTO]
    /// Nil without an answer row (a public Bijou I never answered).
    public var myStatus: BijouStatus?
    public var createdAt: Date
    public var updatedAt: Date

    public init(id: String, conversationId: String, originConversationId: String? = nil, ownerId: String,
                organizerIds: [String], title: String, description: String? = nil, location: String? = nil,
                startsAt: Date, endsAt: Date? = nil, banner: BannerDTO? = nil,
                visibility: BijouVisibility = .private_, guestsCanInvite: Bool = false, cancelledAt: Date? = nil,
                counts: BijouCounts, responses: [BijouResponseDTO] = [], myStatus: BijouStatus? = nil,
                createdAt: Date, updatedAt: Date) {
        self.id = id
        self.conversationId = conversationId
        self.originConversationId = originConversationId
        self.ownerId = ownerId
        self.organizerIds = organizerIds
        self.title = title
        self.description = description
        self.location = location
        self.startsAt = startsAt
        self.endsAt = endsAt
        self.banner = banner
        self.visibility = visibility
        self.guestsCanInvite = guestsCanInvite
        self.cancelledAt = cancelledAt
        self.counts = counts
        self.responses = responses
        self.myStatus = myStatus
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case id, conversationId, originConversationId, ownerId, organizerIds, title, description, location, startsAt,
             endsAt, banner, visibility, guestsCanInvite, cancelledAt, counts, responses, myStatus, createdAt, updatedAt
    }

    /// Lenient: an unknown `visibility` reads as private, an unknown `my_status` as no answer, a response row with an
    /// unknown status is left out.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        conversationId = try c.decode(String.self, forKey: .conversationId)
        originConversationId = try c.decodeIfPresent(String.self, forKey: .originConversationId)
        ownerId = try c.decode(String.self, forKey: .ownerId)
        organizerIds = try c.decodeIfPresent([String].self, forKey: .organizerIds) ?? []
        title = try c.decode(String.self, forKey: .title)
        description = try c.decodeIfPresent(String.self, forKey: .description)
        location = try c.decodeIfPresent(String.self, forKey: .location)
        startsAt = try c.decode(Date.self, forKey: .startsAt)
        endsAt = try c.decodeIfPresent(Date.self, forKey: .endsAt)
        banner = try c.decodeIfPresent(BannerDTO.self, forKey: .banner)
        visibility = c.decodeLenient(BijouVisibility.self, forKey: .visibility) ?? .private_
        guestsCanInvite = try c.decodeIfPresent(Bool.self, forKey: .guestsCanInvite) ?? false
        cancelledAt = try c.decodeIfPresent(Date.self, forKey: .cancelledAt)
        counts = try c.decode(BijouCounts.self, forKey: .counts)
        responses = (try c.decodeIfPresent([LossyResponse].self, forKey: .responses) ?? []).compactMap(\.value)
        myStatus = c.decodeLenient(BijouStatus.self, forKey: .myStatus)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
    }

    /// Over once its end has passed, or 6 hours after its start when it has no end
    /// (`contract/cases/bijoux.json`, `past`).
    public func isOver(now: Date) -> Bool {
        (endsAt ?? startsAt.addingTimeInterval(6 * 3600)) <= now
    }
}

/// The card of a `bijou` message (`MessageDTO.bijou`). `visible: false` is the reduced card of a private Bijou
/// (« 🔒 Sur invitation »): only id, title, start, banner, visibility and `cancelled` are filled.
public struct BijouCardDTO: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var startsAt: Date
    public var endsAt: Date?
    public var location: String?
    public var banner: BannerDTO?
    public var visibility: BijouVisibility?
    public var cancelled: Bool
    public var counts: BijouCounts?
    /// The first people who go, three at most.
    public var goingPreview: [String]
    /// `"created"` | `"shared"`.
    public var header: String?
    public var visible: Bool
    /// The reader's answer. Only present in answers made for a reader (history, snapshot, share): an event
    /// carries no key at all, which is not the same as an explicit null (`hasMyStatus`).
    public var myStatus: BijouStatus?
    /// The `my_status` key was present, even as null.
    public var hasMyStatus: Bool

    public init(id: String, title: String, startsAt: Date, endsAt: Date? = nil, location: String? = nil,
                banner: BannerDTO? = nil, visibility: BijouVisibility? = nil, cancelled: Bool = false,
                counts: BijouCounts? = nil, goingPreview: [String] = [], header: String? = nil, visible: Bool = true,
                myStatus: BijouStatus? = nil, hasMyStatus: Bool = false) {
        self.id = id
        self.title = title
        self.startsAt = startsAt
        self.endsAt = endsAt
        self.location = location
        self.banner = banner
        self.visibility = visibility
        self.cancelled = cancelled
        self.counts = counts
        self.goingPreview = goingPreview
        self.header = header
        self.visible = visible
        self.myStatus = myStatus
        self.hasMyStatus = hasMyStatus
    }

    enum CodingKeys: String, CodingKey {
        case id, title, startsAt, endsAt, location, banner, visibility, cancelled, counts, goingPreview, header,
             visible, myStatus
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        startsAt = try c.decode(Date.self, forKey: .startsAt)
        endsAt = try c.decodeIfPresent(Date.self, forKey: .endsAt)
        location = try c.decodeIfPresent(String.self, forKey: .location)
        banner = try c.decodeIfPresent(BannerDTO.self, forKey: .banner)
        visibility = c.contains(.visibility) ? (c.decodeLenient(BijouVisibility.self, forKey: .visibility) ?? .private_) : nil
        cancelled = try c.decodeIfPresent(Bool.self, forKey: .cancelled) ?? false
        counts = try c.decodeIfPresent(BijouCounts.self, forKey: .counts)
        goingPreview = try c.decodeIfPresent([String].self, forKey: .goingPreview) ?? []
        header = try c.decodeIfPresent(String.self, forKey: .header)
        visible = try c.decodeIfPresent(Bool.self, forKey: .visible) ?? true
        hasMyStatus = c.contains(.myStatus)
        myStatus = c.decodeLenient(BijouStatus.self, forKey: .myStatus)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(title, forKey: .title)
        try c.encode(startsAt, forKey: .startsAt)
        try c.encode(endsAt, forKey: .endsAt)
        try c.encode(location, forKey: .location)
        try c.encode(banner, forKey: .banner)
        try c.encode(visibility, forKey: .visibility)
        try c.encode(cancelled, forKey: .cancelled)
        try c.encode(counts, forKey: .counts)
        try c.encode(goingPreview, forKey: .goingPreview)
        try c.encode(header, forKey: .header)
        try c.encode(visible, forKey: .visible)
        if hasMyStatus { try c.encode(myStatus, forKey: .myStatus) }
    }
}

/// « Qui est chaud ? »: an outing the AI read in a short yes, offered to its proposer only.
public struct BijouSuggestionDTO: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var conversationId: String
    public var sourceMessageId: String
    public var title: String
    public var startsAt: Date?
    public var location: String?
    /// Who said yes, never the proposer.
    public var yesUserIds: [String]
    public var createdAt: Date

    public init(id: String, conversationId: String, sourceMessageId: String, title: String, startsAt: Date? = nil,
                location: String? = nil, yesUserIds: [String] = [], createdAt: Date) {
        self.id = id
        self.conversationId = conversationId
        self.sourceMessageId = sourceMessageId
        self.title = title
        self.startsAt = startsAt
        self.location = location
        self.yesUserIds = yesUserIds
        self.createdAt = createdAt
    }
}

struct BijouSuggestionsResponse: Decodable { var suggestions: [BijouSuggestionDTO] }

/// `GET /me/calendar-feed`: the Agenda Bije address (`webcal://` to subscribe, `https://` to copy).
public struct CalendarFeedDTO: Codable, Equatable, Sendable {
    public var url: String
    public var httpsUrl: String
    /// The « subscribe » sheet was already shown.
    public var offered: Bool

    public init(url: String, httpsUrl: String, offered: Bool) {
        self.url = url
        self.httpsUrl = httpsUrl
        self.offered = offered
    }
}

/// One page of `GET /bijoux`, 50 at most; `nextBefore` goes back as `before`.
public struct BijouPage: Decodable, Equatable, Sendable {
    public var items: [BijouDTO]
    public var nextBefore: String?

    public init(items: [BijouDTO], nextBefore: String? = nil) {
        self.items = items
        self.nextBefore = nextBefore
    }

    enum CodingKeys: String, CodingKey { case items = "bijoux", nextBefore = "next" }
}

/// `POST /bijoux` (and, without the creation-only fields, `PATCH /bijoux/{id}`). `PATCH` sends only what is set;
/// `clearing` names the fields sent as an explicit null (`description`, `location`, `ends_at`, `banner_media_id`).
public struct BijouForm: Encodable, Equatable, Sendable {
    public enum Clearable: String, Sendable { case description, location, endsAt, bannerMediaId }

    // Creation only.
    public var clientId: String?
    public var inviteUserIds: [String]?
    public var inviteOriginMembers: Bool?
    public var suggestionId: String?
    public var originConversationId: String?
    // Both.
    public var title: String?
    public var description: String?
    public var location: String?
    public var startsAt: Date?
    public var endsAt: Date?
    public var bannerMediaId: String?
    public var visibility: BijouVisibility?
    public var guestsCanInvite: Bool?
    public var clearing: Set<Clearable> = []

    public init(clientId: String? = BijouForm.newClientId(), title: String? = nil, description: String? = nil, location: String? = nil,
                startsAt: Date? = nil, endsAt: Date? = nil, bannerMediaId: String? = nil,
                visibility: BijouVisibility? = nil, guestsCanInvite: Bool? = nil, originConversationId: String? = nil,
                inviteUserIds: [String]? = nil, inviteOriginMembers: Bool? = nil, suggestionId: String? = nil,
                clearing: Set<Clearable> = []) {
        self.clientId = clientId
        self.title = title
        self.description = description
        self.location = location
        self.startsAt = startsAt
        self.endsAt = endsAt
        self.bannerMediaId = bannerMediaId
        self.visibility = visibility
        self.guestsCanInvite = guestsCanInvite
        self.originConversationId = originConversationId
        self.inviteUserIds = inviteUserIds
        self.inviteOriginMembers = inviteOriginMembers
        self.suggestionId = suggestionId
        self.clearing = clearing
    }

    /// A form made for creation carries its own `client_id`: every send of the same form is the same Bijou for the
    /// server (a double tap, a retry).
    public static func newClientId() -> String { UUID().uuidString.lowercased() }

    /// The same fields without the creation-only ones: the body of `PATCH`.
    public var forUpdate: BijouForm {
        var copy = self
        copy.clientId = nil
        copy.inviteUserIds = nil
        copy.inviteOriginMembers = nil
        copy.suggestionId = nil
        copy.originConversationId = nil
        return copy
    }

    enum CodingKeys: String, CodingKey {
        case clientId, title, description, location, startsAt, endsAt, bannerMediaId, visibility, guestsCanInvite,
             originConversationId, inviteUserIds, inviteOriginMembers, suggestionId
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(clientId, forKey: .clientId)
        try c.encodeIfPresent(title, forKey: .title)
        try encode(&c, description, .description, clears: .description)
        try encode(&c, location, .location, clears: .location)
        try c.encodeIfPresent(startsAt.map(Timestamp.format), forKey: .startsAt)
        try encode(&c, endsAt.map(Timestamp.format), .endsAt, clears: .endsAt)
        try encode(&c, bannerMediaId, .bannerMediaId, clears: .bannerMediaId)
        try c.encodeIfPresent(visibility, forKey: .visibility)
        try c.encodeIfPresent(guestsCanInvite, forKey: .guestsCanInvite)
        try c.encodeIfPresent(originConversationId, forKey: .originConversationId)
        try c.encodeIfPresent(inviteUserIds, forKey: .inviteUserIds)
        try c.encodeIfPresent(inviteOriginMembers, forKey: .inviteOriginMembers)
        try c.encodeIfPresent(suggestionId, forKey: .suggestionId)
    }

    private func encode(_ c: inout KeyedEncodingContainer<CodingKeys>, _ value: String?, _ key: CodingKeys,
                        clears: Clearable) throws {
        if let value { try c.encode(value, forKey: key) } else if clearing.contains(clears) { try c.encodeNil(forKey: key) }
    }
}

struct RespondBijouRequest: Encodable, Equatable, Sendable { var status: BijouStatus }
struct InviteBijouRequest: Encodable, Equatable, Sendable { var userIds: [String] }
struct ShareBijouRequest: Encodable, Equatable, Sendable {
    var conversationId: String
    var clientId: String
    var inviteMembers: Bool?
}
