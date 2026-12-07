import Foundation

extension URLSession {
    /// The session of the API and WebSocket clients. Ephemeral and without a URLCache, so no
    /// response (message bodies, names, devices) is ever written under `Library/Caches`, where a
    /// logout's `wipeAll` would not reach it.
    public static let bijeNoCache = URLSession(configuration: .bijeNoCache)
}

extension URLSessionConfiguration {
    /// `.ephemeral` with `urlCache = nil`. Also used for Nuke's DataLoader in the app.
    public static var bijeNoCache: URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return configuration
    }
}
