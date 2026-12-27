import Foundation

/// URLs of `GET /media/{id}` and `GET /media/{id}/thumb`, and the Bearer header they need
/// (the server supports no query-string or cookie auth for images).
public enum MediaAuth {
    public static func url(baseURL: URL, mediaId: String, thumbnail: Bool) -> URL {
        URL(string: baseURL.absoluteString + "/media/\(mediaId)" + (thumbnail ? "/thumb" : ""))!
    }

    /// `GET /gifs/preview/{id}` (#13), authorised like a media.
    public static func gifPreviewURL(baseURL: URL, id: String) -> URL {
        URL(string: baseURL.absoluteString + "/gifs/preview/" + HTTPAPIClient.pathEncode(id))!
    }

    /// `url` is on `baseURL`'s server (same canonical scheme, host and port): checked before any token is read.
    public static func isOnServer(_ url: URL?, baseURL: URL) -> Bool {
        guard let url else { return false }
        return ServerKey.same(url, baseURL)
    }

    /// Adds `Authorization: Bearer <token>` when `request` targets `/media/*` and the GIF previews `/gifs/*` on `baseURL`'s host.
    /// Any other request is returned unchanged, so the token never leaks to another host.
    public static func authorize(_ request: URLRequest, baseURL: URL, token: String?) -> URLRequest {
        guard let token, let url = request.url,
              url.host == baseURL.host, url.port == baseURL.port,
              (url.path.hasPrefix("/media/") || url.path.hasPrefix("/gifs/")) else { return request }
        var authorized = request
        authorized.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return authorized
    }
}
