import Foundation

/// Server addresses and the pages linked from the app. No server is built in (#5): the person chooses one (the invite
/// link carries it, or the « Adresse du serveur » field), and the app remembers the last one used.
public enum AppConfig {
    /// The project's showcase site (GitHub Pages, `site/`): the app's own privacy policy, support and terms, linked
    /// before a server is known.
    public static let showcaseURL = URL(string: "https://justinpar.github.io/bije/")!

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
