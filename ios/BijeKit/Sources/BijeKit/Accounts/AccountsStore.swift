import Foundation

/// Where the account list lives: `Accounts.json` in the App Group's container, shared with the share extension and
/// the notification extension (which find there the account of a `key_id` and the short names), next to the images
/// I chose for my servers. Without the App Group (tests, a Mac build signed without the team): the directory given.
public struct AccountsStore: Sendable {
    public static let fileName = "Accounts.json"

    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    /// The App Group's container, else `fallback` (the app's own Application Support).
    public static func shared(fallback: URL) -> AccountsStore {
        AccountsStore(directory: ShareTargets.containerURL ?? fallback)
    }

    public var fileURL: URL { directory.appendingPathComponent(Self.fileName, isDirectory: false) }

    /// What the file holds. Unreadable is not absent (multi-server rule 2): such a file is never written over.
    public enum Loaded: Equatable, Sendable {
        case list(AccountList)
        /// No file yet: the first launch of this version, when the single account becomes the first one
        /// (`AccountMigration`), or a fresh install.
        case missing
        /// There, but it could not be read or decoded (locked device, a damaged file).
        case unreadable
    }

    public func read() -> Loaded {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return .missing }
        guard let data = try? Data(contentsOf: fileURL),
              let list = try? JSONDecoder().decode(AccountList.self, from: data) else { return .unreadable }
        return .list(list)
    }

    /// The list, nil when there is none or it could not be read (the extensions, which never write it).
    public func load() -> AccountList? {
        if case .list(let list) = read() { return list }
        return nil
    }

    public func save(_ list: AccountList) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(list)
        #if os(iOS)
        // Readable after the first unlock, like the token: a notification may come while the phone is locked again.
        try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: fileURL, options: .atomic)
        #endif
    }

    /// The photo I chose for an account's badge (« Sur cet appareil »).
    public func imageURL(for accountId: String) -> URL {
        directory.appendingPathComponent("AccountImages", isDirectory: true)
            .appendingPathComponent("\(accountId).jpg", isDirectory: false)
    }

    public func saveImage(_ jpeg: Data, for accountId: String) throws {
        let url = imageURL(for: accountId)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try jpeg.write(to: url, options: .atomic)
    }

    public func removeImage(for accountId: String) {
        try? FileManager.default.removeItem(at: imageURL(for: accountId))
    }

    /// An account's database, in the app's own Application Support: the main account keeps `bije.sqlite` (nothing is
    /// moved nor downloaded again), the others have a folder each (`Accounts/<id>/bije.sqlite`, its outbox files next
    /// to it).
    public static func databaseURL(for accountId: String, supportDirectory: URL) -> URL {
        if accountId == Account.mainId { return supportDirectory.appendingPathComponent("bije.sqlite") }
        return databaseFolder(for: accountId, supportDirectory: supportDirectory).appendingPathComponent("bije.sqlite")
    }

    public static func databaseFolder(for accountId: String, supportDirectory: URL) -> URL {
        supportDirectory.appendingPathComponent("Accounts", isDirectory: true)
            .appendingPathComponent(accountId, isDirectory: true)
    }
}

/// The single account of the versions before several (spec « Migration »): its database, token and server become
/// account n° 1, with nothing downloaded again nor asked.
public enum AccountMigration {
    /// What the single-account app left.
    public enum Outcome: Equatable, Sendable {
        /// Its account, to keep as n° 1.
        case account(Account)
        /// Nothing to keep (never signed in, or the token really absent): the migration is done.
        case nothing
        /// The token or the database could not be read: nothing is decided, the next launch tries again.
        case retryLater
    }

    /// The main account read from what the single-account app left: its store's server and user, and a token.
    public static func legacyAccount(store: Store, hasToken: Bool, now: Date = Date()) -> Account? {
        guard hasToken,
              let userId = try? store.meta(.meUserId),
              let raw = try? store.meta(.serverURL), let server = AppConfig.normalizedServerURL(raw) else { return nil }
        let name = (try? store.reader.read { db in try Queries.user(db, id: userId) })?.displayName
        return Account(id: Account.mainId, serverURL: server, userId: userId, displayName: name, addedAt: now)
    }

    /// `store` nil: the main database did not open. Idempotent: run again until it answers something else than
    /// `retryLater`.
    public static func migrate(store: Store?, token: TokenRead, now: Date = Date()) -> Outcome {
        guard let store else { return .retryLater }
        switch token {
        case .unreadable:
            return .retryLater
        case .absent:
            return .nothing
        case .present:
            let userId: String?
            do { userId = try store.meta(.meUserId) } catch { return .retryLater }
            guard userId != nil else { return .nothing }
            return legacyAccount(store: store, hasToken: true, now: now).map(Outcome.account) ?? .nothing
        }
    }
}
