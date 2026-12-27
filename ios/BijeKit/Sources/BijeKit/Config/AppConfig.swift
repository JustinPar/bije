import Foundation

/// Server URL resolution. The default comes from the `BijeServerURL` Info.plist key,
/// which Xcode fills from the `BIJE_SERVER_URL` build setting.
public enum AppConfig {
    public static let infoPlistServerKey = "BijeServerURL"
    public static let fallbackServerURL = URL(string: "http://localhost:8080")!

    public static func defaultServerURL(info: [String: Any]?) -> URL {
        if let raw = info?[infoPlistServerKey] as? String, let url = normalizedServerURL(raw) {
            return url
        }
        return fallbackServerURL
    }

    /// Accepts `host`, `host:port`, `https://host/`; returns `scheme://host[:port]` without a trailing
    /// slash, or nil when unusable (empty, unexpanded `$(...)`, other scheme, no host).
    public static func normalizedServerURL(_ raw: String) -> URL? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains("$(") else { return nil }
        if !text.contains("://") { text = "https://" + text }
        while text.hasSuffix("/") { text.removeLast() }
        guard let url = URL(string: text),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    /// The server's privacy policy and help pages (#88), served with its web site.
    public static func privacyURL(for server: URL) -> URL { server.appendingPathComponent("confidentialite.html") }
    public static func supportURL(for server: URL) -> URL { server.appendingPathComponent("support.html") }
    /// The terms of use (#3), served by each server like the privacy policy.
    public static func termsURL(for server: URL) -> URL { server.appendingPathComponent("conditions.html") }

    /// `http(s)://host[:port]` becomes `ws(s)://host[:port]/ws`.
    public static func webSocketURL(for server: URL) -> URL {
        var components = URLComponents(url: server, resolvingAgainstBaseURL: false)!
        components.scheme = components.scheme == "https" ? "wss" : "ws"
        components.path += "/ws"
        return components.url!
    }
}
