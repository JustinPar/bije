import Foundation

public enum APIError: Error, Equatable, Sendable {
    /// The server answered with a JSON error body (`code` is the stable error code).
    case http(status: Int, code: String, message: String)
    /// No usable HTTP answer: offline, DNS, TLS, timeout...
    case transport(URLError.Code)
    /// A 2xx body that does not match the DTO.
    case decoding(String)

    public var status: Int? {
        if case .http(let status, _, _) = self { return status }
        return nil
    }

    public var code: String? {
        if case .http(_, let code, _) = self { return code }
        return nil
    }

    /// 401 on an authenticated route: the device was revoked or logged out elsewhere.
    public var isUnauthorized: Bool { status == 401 }

    /// A send refused because its media is not (or no longer) one of mine on the server: an upload left unsent
    /// is purged after 24 h, so a message retried later names a media that is gone. The server has no
    /// specific code for it (400 `bad_request`): told by its message, « … you uploaded … »
    /// (`require_own_media`, `require_own_file`, `require_own_voice` in `server/src/authz.rs`).
    public var isUploadedMediaGone: Bool {
        guard case .http(400, _, let message) = self else { return false }
        return message.contains("you uploaded")
    }

    /// The AI is down, busy (503 `ai_unavailable`) or too slow (504 `ai_timeout`): a `/traduire` stored nothing.
    public var isAiUnavailable: Bool {
        code == "ai_unavailable" || code == "ai_timeout"
    }

    /// A 4xx that retrying the same request will not fix. 401 (session problem, handled by
    /// the session), 408 and 429 (transient) are excluded.
    public var isDefinitive: Bool {
        guard let status else { return false }
        return (400..<500).contains(status) && ![401, 408, 429].contains(status)
    }
}
