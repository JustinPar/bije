import BijeKit
import Foundation
import Nuke

/// Nuke data loader that adds `Authorization: Bearer <token>` to `/media/*` requests on the
/// current server (the server has no cookie or query-string auth for images).
/// No URLCache: photos are cached once, in Nuke's DataCache, which logout empties.
final class AuthorizingDataLoader: DataLoading, @unchecked Sendable {
    private let inner = DataLoader(configuration: .bijeNoCache)
    private let lock = NSLock()
    /// Every account's server and token (multi-server): a media of a server gets that account's token only.
    private var servers: [String: (baseURL: URL, tokens: TokenStore)] = [:]

    init() {}

    /// Set when an account's session starts, removed when it ends.
    func setServer(_ baseURL: URL, tokens: TokenStore, accountId: String) {
        lock.withLock { servers[accountId] = (baseURL: baseURL, tokens: tokens) }
    }

    func removeServer(accountId: String) {
        lock.withLock { servers[accountId] = nil }
    }

    func removeAll() {
        lock.withLock { servers.removeAll() }
    }

    func loadData(with request: URLRequest,
                  didReceiveData: @escaping @Sendable (Data, URLResponse) -> Void,
                  completion: @escaping @Sendable (Error?) -> Void) -> any Cancellable {
        var outgoing = request
        let candidates = lock.withLock { Array(servers.values) }
        // `MediaAuth.authorize` leaves a request of another host unchanged: the first server it is for authorizes it.
        for server in candidates {
            let authorized = MediaAuth.authorize(request, baseURL: server.baseURL, token: server.tokens.token())
            if authorized.value(forHTTPHeaderField: "Authorization") != nil {
                outgoing = authorized
                break
            }
        }
        return inner.loadData(with: outgoing, didReceiveData: didReceiveData, completion: completion)
    }
}
