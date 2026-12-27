import Foundation

/// Server addresses and the pages linked from the app. No server is built in (#5): the person chooses one (the invite
/// link carries it, or the « Adresse du serveur » field), and the app remembers the last one used.
public enum AppConfig {
    /// The project's showcase site (GitHub Pages, `site/`): the app's own privacy policy, support and terms, linked
    /// before a server is known.
    public static let showcaseURL = URL(string: "https://justinpar.github.io/bije/")!

    /// « Pas encore de serveur ? Héberger le tien » under the welcome screen's form (spec
    /// 2026-12-27-one-click-server-design.md): the showcase site's page on hosting one's own server, opened in the
    /// browser.
    public static let hostingPrompt = "Pas encore de serveur ? Héberger le tien"
    public static let hostingURL = showcaseURL.appendingPathComponent("heberger.html")

    /// The canonical server address (#5): accepts `host`, `host:port`, `http(s)://host[:port]` with an optional
    /// trailing `/`, and returns `scheme://host[:port]` rebuilt from its parts (scheme and host lowercased, no trailing
    /// slash; `https://` when no scheme is given). Nil when unusable: empty, unexpanded `$(...)`, a scheme other than
    /// http/https, no host, credentials (`user@`, `user:pass@`), a path other than empty or `/`, a query or a fragment.
    /// So `https://a.b@evil.example/` and `https://evil.example/https://bije.exemple.fr` are refused, never turned into
    /// a server that would receive a name and a password. Stored addresses go through it too (already canonical).
    public static func normalizedServerURL(_ raw: String) -> URL? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains("$(") else { return nil }
        if !text.contains("://") { text = "https://" + text }
        guard let parts = URLComponents(string: text),
              let scheme = parts.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = parts.host?.lowercased(), !host.isEmpty,
              parts.user == nil, parts.password == nil,
              parts.percentEncodedPath.isEmpty || parts.percentEncodedPath == "/",
              parts.query == nil, parts.fragment == nil else { return nil }
        // An IPv6 literal (`[::1]`) keeps its brackets.
        let hostPart = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        let portPart = parts.port.map { ":\($0)" } ?? ""
        return URL(string: "\(scheme)://\(hostPart)\(portPart)")
    }

    /// The server's privacy policy and help pages (#88), served with its web site; the showcase site's before a server
    /// is known (same file names).
    public static func privacyURL(for server: URL?) -> URL { page("confidentialite.html", of: server) }
    public static func supportURL(for server: URL?) -> URL { page("support.html", of: server) }
    /// The terms of use (#3), served by each server like the privacy policy.
    public static func termsURL(for server: URL?) -> URL { page("conditions.html", of: server) }

    private static func page(_ name: String, of server: URL?) -> URL {
        (server ?? showcaseURL).appendingPathComponent(name)
    }

    /// `http(s)://host[:port]` becomes `ws(s)://host[:port]/ws`.
    public static func webSocketURL(for server: URL) -> URL {
        var components = URLComponents(url: server, resolvingAgainstBaseURL: false)!
        components.scheme = components.scheme == "https" ? "wss" : "ws"
        components.path += "/ws"
        return components.url!
    }
}
