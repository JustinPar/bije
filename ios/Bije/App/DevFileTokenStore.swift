#if DEBUG && os(macOS)
import BijeKit
import Foundation

/// Debug builds on the Mac only. They are signed locally (no team), so every rebuild has another
/// signature and the Keychain refuses the previous build's item: the session would be lost at each
/// build. The token is kept in a file instead: in the App Group's container when the build has it
/// (signed by the team), where the share extension reads it too (#193), else in the app's sandbox
/// container. Release builds (team signed, TestFlight) use the Keychain.
final class DevFileTokenStore: TokenStore, @unchecked Sendable {
    private let url: URL
    private let lock = NSLock()

    /// `fileName`: one file per account (`dev-session-token` for the main one, `dev-session-token-<id>` for the others).
    init(directory: URL, fileName: String = "dev-session-token") {
        url = directory.appendingPathComponent(fileName)
    }

    static func fileName(for accountId: String) -> String {
        accountId == Account.mainId ? "dev-session-token" : "dev-session-token-\(accountId)"
    }

    func token() -> String? {
        lock.withLock { try? String(contentsOf: url, encoding: .utf8) }
    }

    func read() -> TokenRead {
        lock.withLock {
            guard FileManager.default.fileExists(atPath: url.path) else { return .absent }
            guard let token = try? String(contentsOf: url, encoding: .utf8) else { return .unreadable }
            return .present(token)
        }
    }

    func save(_ token: String) throws {
        try lock.withLock {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(token.utf8).write(to: url, options: .atomic)
        }
    }

    func clear() {
        lock.withLock { try? FileManager.default.removeItem(at: url) }
    }
}
#endif
