import Foundation

/// A link of the server that opens a screen of the app instead of the site (`contract/cases/app_links.json`): a
/// Bijou's page, `<server>/b/<id>`, the link of the Agenda Bije and 📅 events. It comes from another app (universal
/// link, `server/src/app_links.rs`) or is touched in a message. Only a link of the session's server (same scheme, host
/// in any case, and port); the id is lowercased, as the server writes it.
public enum AppLink: Equatable, Sendable {
    case bijou(String)

    public init?(url: URL, server: URL) {
        guard let link = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let base = URLComponents(url: server, resolvingAgainstBaseURL: false),
              let scheme = link.scheme?.lowercased(), scheme == base.scheme?.lowercased(),
              let host = link.host?.lowercased(), host == base.host?.lowercased(),
              Self.port(of: link) == Self.port(of: base) else { return nil }
        let prefix = Self.trimmingSlash(base.path) + "/b/"
        guard link.path.hasPrefix(prefix) else { return nil }
        let id = Self.trimmingSlash(String(link.path.dropFirst(prefix.count)))
        guard Self.isUUID(id) else { return nil }
        self = .bijou(id.lowercased())
    }

    private static func port(of components: URLComponents) -> Int? {
        components.port ?? ["http": 80, "https": 443][components.scheme?.lowercased() ?? ""]
    }

    private static func trimmingSlash(_ path: String) -> String {
        path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    /// 8-4-4-4-12 ASCII hexadecimal digits, any case.
    private static func isUUID(_ text: String) -> Bool {
        let groups = text.split(separator: "-", omittingEmptySubsequences: false)
        return groups.map(\.count) == [8, 4, 4, 4, 12]
            && groups.allSatisfy { $0.allSatisfy { $0.isASCII && $0.isHexDigit } }
    }
}
