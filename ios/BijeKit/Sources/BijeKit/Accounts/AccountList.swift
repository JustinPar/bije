import Foundation

public enum AccountListError: Error, Equatable {
    /// 8 accounts already.
    case limitReached
    /// I already have this account (same server, same user).
    case duplicate(accountId: String)
}

/// The accounts in their order (the order they were added), with the rules that do not touch the disk.
public struct AccountList: Codable, Equatable, Sendable {
    public static let limit = 8

    public var accounts: [Account]

    public init(_ accounts: [Account] = []) {
        self.accounts = accounts
    }

    public var isFull: Bool { accounts.count >= Self.limit }

    public func account(id: String) -> Account? { accounts.first { $0.id == id } }

    /// The account of a server (several users on one server: the first added).
    public func account(forServer server: URL) -> Account? {
        let key = ServerKey.canonical(server)
        return accounts.first { ServerKey.canonical($0.serverURL) == key }
    }

    /// The account a notification is for: its `server` field (the server's `PUBLIC_URL`).
    public func account(forServer server: String) -> Account? {
        let key = ServerKey.canonical(server)
        return accounts.first { ServerKey.canonical($0.serverURL) == key }
    }

    public func account(forKeyId keyId: String) -> Account? {
        accounts.first { $0.pushKeyId == keyId }
    }

    /// Appends an account, refused past the limit or when it is already there.
    public mutating func add(_ account: Account) throws {
        let key = ServerKey.canonical(account.serverURL)
        if let existing = accounts.first(where: { ServerKey.canonical($0.serverURL) == key && $0.userId == account.userId }) {
            throw AccountListError.duplicate(accountId: existing.id)
        }
        guard !isFull else { throw AccountListError.limitReached }
        accounts.append(account)
    }

    public mutating func remove(id: String) {
        accounts.removeAll { $0.id == id }
    }

    public mutating func update(id: String, _ change: (inout Account) -> Void) {
        guard let index = accounts.firstIndex(where: { $0.id == id }) else { return }
        change(&accounts[index])
    }

    /// « Sur quel serveur ? »: the last used first, then the others in their order.
    public var byLastUse: [Account] {
        guard let last = accounts.filter({ $0.lastUsedAt != nil }).max(by: { $0.lastUsedAt! < $1.lastUsedAt! }) else {
            return accounts
        }
        return [last] + accounts.filter { $0.id != last.id }
    }

    /// The id a new account gets: the main one's when it is free (its database keeps the old place), else a new one.
    public func newAccountId() -> String {
        account(id: Account.mainId) == nil ? Account.mainId : UUID().uuidString.lowercased()
    }
}
