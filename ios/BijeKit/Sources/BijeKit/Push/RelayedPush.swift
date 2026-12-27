import Foundation

/// The clear content of a notification sent through the relay (contract §7d), once its box is open.
public struct RelayedPushPayload: Codable, Equatable, Sendable {
    /// The server's `PUBLIC_URL`: which account it is for.
    public var server: String?
    /// `message`, `bijou` or `read`.
    public var kind: String?
    public var title: String?
    public var body: String?
    public var conversationId: String?
    public var messageId: String?
    public var seq: Int64?
    public var bijouId: String?
    public var threadId: String?
    public var badge: Int?

    public init(server: String? = nil, kind: String? = nil, title: String? = nil, body: String? = nil,
                conversationId: String? = nil, messageId: String? = nil, seq: Int64? = nil, bijouId: String? = nil,
                threadId: String? = nil, badge: Int? = nil) {
        self.server = server
        self.kind = kind
        self.title = title
        self.body = body
        self.conversationId = conversationId
        self.messageId = messageId
        self.seq = seq
        self.bijouId = bijouId
        self.threadId = threadId
        self.badge = badge
    }

    public static func decode(_ data: Data) -> RelayedPushPayload? {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try? decoder.decode(RelayedPushPayload.self, from: data)
    }

    /// What the app reads when the notification is touched (`PushTarget`, `ReadNotifications`, the account by
    /// `server`): the same keys as a direct push.
    public var userInfo: [String: Any] {
        var info: [String: Any] = [:]
        if let server { info["server"] = server }
        if let conversationId { info["conversation_id"] = conversationId }
        if let messageId { info["message_id"] = messageId }
        if let seq { info["seq"] = NSNumber(value: seq) }
        if let bijouId { info["bijou_id"] = bijouId }
        return info
    }
}

/// What the notification extension shows (iPhone and Mac), as pure rules.
public enum RelayedPush {
    /// When the box does not open (no key, another key, changed on the way): the relay's text is not shown.
    public static let fallbackTitle = "Bije"
    public static let fallbackBody = "Nouveau message sur Bije"

    public struct Opened: Equatable, Sendable {
        public var account: Account
        public var payload: RelayedPushPayload
    }

    /// Opens `p` (base64) with the key of `key_id`, and finds the account: the one of that key, else the one of the
    /// payload's `server`.
    public static func open(keyId: String?, sealed: String?, accounts: AccountList,
                            secretKey: (String) -> Data?) -> Opened? {
        guard let keyId, let sealed, let box = Data(base64Encoded: sealed), let key = secretKey(keyId),
              let clear = SealedBox.open(box, secretKey: key),
              let payload = RelayedPushPayload.decode(clear) else { return nil }
        guard let account = accounts.account(forKeyId: keyId)
                ?? payload.server.flatMap({ accounts.account(forServer: $0) }) else { return nil }
        return Opened(account: account, payload: payload)
    }

    /// « Asso · Léa » with two accounts or more, the server's title alone with one.
    public static func title(_ title: String, shortName: String, accountCount: Int) -> String {
        accountCount >= 2 ? "\(shortName) · \(title)" : title
    }
}
