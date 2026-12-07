import Foundation
import GRDB

/// Why the app's database did not open: the error screen with « Réessayer » shows only `summary` (#287).
public struct StoreOpeningFailure: Error, Equatable, Sendable {
    /// The full error, for the private log only: it may hold the file path (with the account name on a Mac) and SQL.
    public let description: String
    /// SQLite's primary result code (26 for « not a database »), nil when the error is not SQLite's.
    public let sqliteCode: Int32?

    public init(description: String, sqliteCode: Int32? = nil) {
        self.description = description
        self.sqliteCode = sqliteCode
    }

    /// The one detail the error screen shows, nil without a SQLite code.
    public var summary: String? {
        sqliteCode.map { "Code SQLite \($0)" }
    }
}

/// Opens the app's on-disk store. A failure is returned, never hidden: no fallback on an in-memory store (which
/// would lose everything at the next launch), and the file is never deleted nor recreated. Only previews and UI
/// test fixtures use `Store.inMemory()`.
public enum StoreOpening {
    public static func open(at url: URL) -> Result<Store, StoreOpeningFailure> {
        do {
            return .success(try Store.onDisk(at: url))
        } catch {
            let description = String(describing: error)
            let code = (error as? DatabaseError)?.resultCode.primaryResultCode.rawValue
            Log.store.fault("store did not open (SQLite code \(code ?? -1, privacy: .public)): \(description, privacy: .private)")
            return .failure(StoreOpeningFailure(description: description, sqliteCode: code))
        }
    }
}
