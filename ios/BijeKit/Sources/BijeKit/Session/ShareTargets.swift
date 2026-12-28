import Foundation
#if os(macOS)
import Security
#endif

/// What the share extension (`BijeShare`) needs of the app, which it cannot read itself: the server, who I am and my
/// conversations as the list shows them (spec `2026-10-16-share-to-bije-design.md`). The app writes it to the App
/// Group's container when a session starts and each time it leaves the screen, and removes it at logout. No message,
/// no token: the token stays in the Keychain.
public struct ShareTargets: Codable, Equatable, Sendable {
    public struct Conversation: Codable, Equatable, Sendable, Identifiable {
        public var id: String
        /// `direct`, `private_group`, `public_group` or `bijou`.
        public var kind: String
        public var title: String
        /// Group avatar, or the other person's avatar in a direct conversation.
        public var avatarMediaId: String?
        /// A group's emoji in place of a photo, nil otherwise (and in a file written by an older app).
        public var avatarEmoji: String?
        /// The list's order across accounts (multi-server); nil in a file written by an older app.
        public var lastActivity: Date?

        public init(id: String, kind: ConversationKind, title: String, avatarMediaId: String?, avatarEmoji: String? = nil,
                    lastActivity: Date? = nil) {
            self.id = id
            self.kind = Self.wire(kind)
            self.title = title
            self.avatarMediaId = avatarMediaId
            self.avatarEmoji = avatarEmoji
            self.lastActivity = lastActivity
        }

        public var conversationKind: ConversationKind {
            switch kind {
            case "public_group": .publicGroup
            case "private_group": .privateGroup
            case "bijou": .bijou
            default: .direct
            }
        }

        private static func wire(_ kind: ConversationKind) -> String {
            switch kind {
            case .direct: "direct"
            case .privateGroup: "private_group"
            case .publicGroup: "public_group"
            case .bijou: "bijou"
            }
        }
    }

    public var serverURL: URL
    public var me: String
    /// Most recent first, as in the list.
    public var conversations: [Conversation]
    /// The account (`Account.id`) this file is of; nil in a file written by an older app (the main account's).
    public var accountId: String?

    public init(serverURL: URL, me: String, conversations: [Conversation], accountId: String? = nil) {
        self.serverURL = serverURL
        self.me = me
        self.conversations = conversations
        self.accountId = accountId
    }

    /// From the conversation list (`Queries.conversationList`), in its order.
    public init(serverURL: URL, me: String, items: [ConversationListItem], accountId: String? = nil) {
        self.init(serverURL: serverURL, me: me, conversations: items.map {
            Conversation(id: $0.id, kind: $0.kind, title: $0.title, avatarMediaId: $0.avatarMediaId, avatarEmoji: $0.avatarEmoji,
                         lastActivity: $0.lastActivity)
        }, accountId: accountId)
    }

    /// One file per account: the main account keeps `ShareTargets.json`, the others `ShareTargets-<id>.json`.
    public static func fileName(for accountId: String) -> String {
        accountId == Account.mainId ? fileName : "ShareTargets-\(accountId).json"
    }

    /// The account's file in the App Group's container; nil without the entitlement.
    public static func url(for accountId: String) -> URL? {
        containerURL?.appendingPathComponent(fileName(for: accountId), isDirectory: false)
    }

    /// The App Group shared by the app and its share extension (both entitlements). The iPhone's; the Mac's is
    /// prefixed by the team (`L4P667F5UD.com.riento.bije`, valid from macOS 14 without registration) and read from
    /// the process's own entitlement (`appGroup(in:)`).
    public static let appGroup = "group.com.riento.bije"
    public static let fileName = "ShareTargets.json"

    /// The App Group's container; nil without the entitlement (tests, a Mac build signed without the team).
    public static var containerURL: URL? {
        #if os(macOS)
        // On the Mac the system returns a path even for an undeclared group, and touching it makes macOS ask the
        // user for access: only the group of the entitlement is used.
        guard let group = appGroup(in: ownApplicationGroups()) else { return nil }
        #else
        let group = appGroup
        #endif
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
    }

    /// The file in the App Group's container; nil without the entitlement.
    public static var defaultURL: URL? {
        containerURL?.appendingPathComponent(fileName, isDirectory: false)
    }

    /// The Mac's group among the process's `com.apple.security.application-groups`: the one ending like the iPhone's.
    static func appGroup(in groups: [String]) -> String? {
        groups.first { $0.hasSuffix(".com.riento.bije") }
    }

    #if os(macOS)
    private static func ownApplicationGroups() -> [String] {
        guard let task = SecTaskCreateFromSelf(nil),
              let value = SecTaskCopyValueForEntitlement(task, "com.apple.security.application-groups" as CFString, nil)
        else { return [] }
        return value as? [String] ?? []
    }
    #endif

    /// Replaces the file at once (atomic write). On the iPhone it stays readable after the first unlock, like the
    /// token: the extension may run while the phone is locked again.
    public func write(to url: URL) throws {
        let data = try JSONEncoder().encode(self)
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: url, options: .atomic)
        #endif
    }

    /// Nil when there is none (never signed in, logged out) or it cannot be read.
    public static func read(from url: URL) -> ShareTargets? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(ShareTargets.self, from: data)
    }

    public static func remove(at url: URL) {
        try? FileManager.default.removeItem(at: url)
    }
}
