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

    /// What a sealed notification gives (multi-server rule 3).
    public enum Outcome: Equatable, Sendable {
        case opened(Opened)
        /// No account of mine has this `key_id`: nothing is shown.
        case unknownKey
        /// My key, but the box does not open (no secret key here, changed on the way): « Nouveau message sur Bije ».
        case unopened(Account)
        /// It opened, but names another server than the account of the key: nothing is shown.
        case wrongServer
    }

    /// Opens `p` (base64) with the key of `key_id`. The account is the key's alone; the payload's `server` must be
    /// that account's (canonical address), else nothing is shown.
    public static func open(keyId: String?, sealed: String?, accounts: AccountList,
                            secretKey: (String) -> Data?) -> Outcome {
        guard let keyId, let account = accounts.account(forKeyId: keyId) else { return .unknownKey }
        guard let sealed, let box = Data(base64Encoded: sealed), let key = secretKey(keyId),
              let clear = SealedBox.open(box, secretKey: key),
              let payload = RelayedPushPayload.decode(clear) else { return .unopened(account) }
        guard let server = payload.server, ServerKey.canonical(server) == ServerKey.canonical(account.serverURL) else {
            return .wrongServer
        }
        return .opened(Opened(account: account, payload: payload))
    }

    /// The key a tap or the app reads to open the right account: written by the notification extension.
    public static let accountIdKey = "account_id"

    /// The account of a notification sent without the relay (multi-server rule 4): by its `server`, else by the
    /// account that holds its `conversation_id`, else the only account. Nil when none fits: a tap still opens the app.
    public static func directAccount(server: String?, conversationId: String?, accounts: AccountList,
                                     holds: (Account, String) -> Bool) -> Account? {
        if let server, let account = accounts.account(forServer: server) { return account }
        if let conversationId, let holder = accounts.accounts.first(where: { holds($0, conversationId) }) {
            return holder
        }
        // A server named that is none of mine (an account I left) never falls on the only other one.
        guard server == nil, accounts.accounts.count == 1 else { return nil }
        return accounts.accounts.first
    }

    /// The account a notification is for, as the app reads it at a tap or on arrival: the extension's `account_id`,
    /// else the account of the `key_id` in clear, else `directAccount`.
    public static func account(userInfo: [AnyHashable: Any], accounts: AccountList,
                               holds: (Account, String) -> Bool) -> Account? {
        if let id = userInfo[accountIdKey] as? String { return accounts.account(id: id) }
        if let keyId = userInfo["key_id"] as? String { return accounts.account(forKeyId: keyId) }
        return directAccount(server: userInfo["server"] as? String, conversationId: userInfo["conversation_id"] as? String,
                             accounts: accounts, holds: holds)
    }

    /// « Asso · Léa » with two accounts or more, the server's title alone with one.
    public static func title(_ title: String, shortName: String, accountCount: Int) -> String {
        accountCount >= 2 ? "\(shortName) · \(title)" : title
    }
}
