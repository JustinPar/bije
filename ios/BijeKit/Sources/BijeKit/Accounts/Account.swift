import Foundation

/// `GET /server/info` (multi-server spec `2026-12-27-multi-server-design.md`): the server's official appearance, chosen
/// by its administrator. Public; a server older than it answers 404 (`ServerAppearance.fallback`).
public struct ServerInfoDTO: Codable, Equatable, Sendable {
    public var name: String
    public var shortName: String
    /// One of `ServerPalette.colors`, or nil.
    public var color: String?
    /// `<PUBLIC_URL>/server/icon?v=<id>`, public; nil without a logo.
    public var iconUrl: String?
    public var updatedAt: String?

    public init(name: String, shortName: String, color: String? = nil, iconUrl: String? = nil, updatedAt: String? = nil) {
        self.name = name
        self.shortName = shortName
        self.color = color
        self.iconUrl = iconUrl
        self.updatedAt = updatedAt
    }
}

/// `GET /auth/invite/{code}` (public): « Rejoindre » says who invites me, or that the link no longer works.
public struct InviteCheckDTO: Codable, Equatable, Sendable {
    public var valid: Bool
    public var inviterName: String?

    public init(valid: Bool, inviterName: String? = nil) {
        self.valid = valid
        self.inviterName = inviterName
    }
}

/// `GET /users/me`: my `UserDTO` plus what only I see of myself. Also the `user` of register and login.
public struct MeDTO: Decodable, Equatable, Sendable {
    public var user: UserDTO
    /// I am the server's administrator (« Mon serveur »); false from a server older than it.
    public var serverAdmin: Bool

    public init(user: UserDTO, serverAdmin: Bool) {
        self.user = user
        self.serverAdmin = serverAdmin
    }

    enum CodingKeys: String, CodingKey { case serverAdmin }

    public init(from decoder: Decoder) throws {
        user = try UserDTO(from: decoder)
        serverAdmin = try decoder.container(keyedBy: CodingKeys.self).decodeIfPresent(Bool.self, forKey: .serverAdmin) ?? false
    }
}

/// What I chose for a server on this device only (« Sur cet appareil »): nothing is sent to the server.
public struct AccountCustomization: Codable, Equatable, Sendable {
    public var shortName: String?
    /// One of `ServerPalette.colors`.
    public var color: String?
    /// A photo of mine, kept in `AccountsStore.imageURL(for:)`.
    public var hasImage: Bool

    public init(shortName: String? = nil, color: String? = nil, hasImage: Bool = false) {
        self.shortName = shortName
        self.color = color
        self.hasImage = hasImage
    }

    public var isEmpty: Bool { shortName == nil && color == nil && !hasImage }
}

/// One account: a server and my user on it. Every account has its own database, token and push key; the app shows
/// them together (spec `2026-12-27-multi-server-design.md`).
public struct Account: Codable, Equatable, Sendable, Identifiable {
    /// A local id, never sent anywhere: `Account.mainId` for the account that existed before several were possible
    /// (its database, token and share file keep their old places), a UUID for the others.
    public var id: String
    /// Canonical (`AppConfig.normalizedServerURL`).
    public var serverURL: URL
    public var userId: String
    /// My name there, for « Moi : Léa ».
    public var displayName: String?
    public var addedAt: Date
    /// The last time I created something with it (« DERNIER UTILISÉ »).
    public var lastUsedAt: Date?
    /// `GET /server/info` as last read; nil before the first answer (and from an older server).
    public var server: ServerInfoDTO?
    public var custom: AccountCustomization
    public var serverAdmin: Bool
    /// The `key_id` of this account's push key pair on this device (`PushKeyStore`).
    public var pushKeyId: String?
    /// « Notifications de ce serveur » turned off on this device (multi-server rule 10): its push token is deleted
    /// there. Optional so that a list written before it still reads.
    public var pushDisabled: Bool?

    public static let mainId = "main"

    public init(id: String, serverURL: URL, userId: String, displayName: String? = nil, addedAt: Date = Date(),
                lastUsedAt: Date? = nil, server: ServerInfoDTO? = nil, custom: AccountCustomization = AccountCustomization(),
                serverAdmin: Bool = false, pushKeyId: String? = nil, pushDisabled: Bool? = nil) {
        self.id = id
        self.serverURL = serverURL
        self.userId = userId
        self.displayName = displayName
        self.addedAt = addedAt
        self.lastUsedAt = lastUsedAt
        self.server = server
        self.custom = custom
        self.serverAdmin = serverAdmin
        self.pushKeyId = pushKeyId
        self.pushDisabled = pushDisabled
    }

    public var notificationsEnabled: Bool { pushDisabled != true }

    public var isMain: Bool { id == Self.mainId }

    /// The server's name: the official one, else its host.
    public var serverName: String { server?.name ?? ServerKey.host(of: serverURL) }

    /// What filters and notifications show: mine, else the server's, else the host's first word (12 characters).
    public var shortName: String {
        if let mine = custom.shortName, !mine.isEmpty { return mine }
        if let official = server?.shortName, !official.isEmpty { return official }
        return Self.defaultShortName(for: serverName)
    }

    static func defaultShortName(for name: String) -> String {
        let first = name.split(whereSeparator: { $0 == " " || $0 == "." }).first.map(String.init) ?? name
        return String(first.prefix(12))
    }

    /// The Keychain account of this account's session token: the old one for the main account.
    public var tokenKey: String { Self.tokenKey(for: id) }

    public static func tokenKey(for accountId: String) -> String {
        accountId == mainId ? "session-token" : "session-token-\(accountId)"
    }
}

/// How two addresses of the same server compare: canonical, lowercase, without a default port nor a trailing `/`.
public enum ServerKey {
    public static func canonical(_ url: URL) -> String { canonical(url.absoluteString) }

    /// The string the derived colour hashes (`contract/cases/server_color.json`, `canonical`), also how accounts are
    /// matched: scheme and host in lowercase, no path nor trailing `/`, no port when it is the scheme's default (443
    /// in https, 80 in http). An address without a scheme is https. Multi-server rule 6.
    public static func canonical(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("://") { text = "https://" + text }
        guard let parts = URLComponents(string: text), let scheme = parts.scheme?.lowercased(),
              let host = parts.host?.lowercased(), !host.isEmpty else {
            var fallback = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            while fallback.hasSuffix("/") { fallback.removeLast() }
            return fallback
        }
        let hostPart = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        let defaultPort = ["http": 80, "https": 443][scheme]
        let portPart = parts.port.flatMap { $0 == defaultPort ? nil : ":\($0)" } ?? ""
        return "\(scheme)://\(hostPart)\(portPart)"
    }

    /// A folder name of the canonical address, for this server's caches on disk (one account per server).
    public static func folderName(_ url: URL) -> String {
        String(canonical(url).map { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" ? $0 : "_" })
    }

    public static func host(of url: URL) -> String {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.host ?? url.absoluteString
    }

    public static func same(_ a: URL, _ b: URL) -> Bool { canonical(a) == canonical(b) }
}
