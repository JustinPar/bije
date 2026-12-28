import Foundation

/// The icon's badge is the sum of every account's unread messages (spec « Notifications et pastille de l'icône »): the
/// servers no longer set it (`computes_badge`), each would overwrite the others. The app records each account's
/// count after every sync, with each conversation's last seq; the notification extension, which cannot read the
/// databases, adds the message it shows to its account's count, once (a seq the app already counted is not added),
/// and sets the badge to the sum. The app's next sync puts the exact count back.
public struct BadgeLedger: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public var unread: Int
        /// The last seq counted per conversation.
        public var lastSeqs: [String: Int64]

        public init(unread: Int = 0, lastSeqs: [String: Int64] = [:]) {
            self.unread = unread
            self.lastSeqs = lastSeqs
        }
    }

    public var accounts: [String: Entry]

    public init(accounts: [String: Entry] = [:]) {
        self.accounts = accounts
    }

    public var total: Int { accounts.values.reduce(0) { $0 + max(0, $1.unread) } }

    /// The app, after a sync of an account: its exact count and its conversations' last seqs.
    public mutating func record(accountId: String, unread: Int, lastSeqs: [String: Int64]) {
        accounts[accountId] = Entry(unread: unread, lastSeqs: lastSeqs)
    }

    public mutating func recordUnread(accountId: String, unread: Int) {
        accounts[accountId, default: Entry()].unread = unread
    }

    public mutating func recordLastSeqs(accountId: String, lastSeqs: [String: Int64]) {
        accounts[accountId, default: Entry()].lastSeqs = lastSeqs
    }

    /// The extension, for a new message it shows: counted unless its seq was already (by the app's sync or an
    /// earlier notification). Returns whether it was added.
    @discardableResult
    public mutating func countMessage(accountId: String, conversationId: String, seq: Int64?) -> Bool {
        var entry = accounts[accountId, default: Entry()]
        if let seq {
            if let last = entry.lastSeqs[conversationId], seq <= last { return false }
            entry.lastSeqs[conversationId] = seq
        }
        entry.unread += 1
        accounts[accountId] = entry
        return true
    }

    public mutating func remove(accountId: String) {
        accounts[accountId] = nil
    }

    // MARK: File

    public static let fileName = "Badge.json"

    public static func read(from url: URL) -> BadgeLedger {
        guard let data = try? Data(contentsOf: url),
              let ledger = try? JSONDecoder().decode(BadgeLedger.self, from: data) else { return BadgeLedger() }
        return ledger
    }

    public func write(to url: URL) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        #if os(iOS)
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try? data.write(to: url, options: .atomic)
        #endif
    }
}
