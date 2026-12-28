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
        #if DEBUG
        // `-BijeUITestAppStore`: every photo is the drawn picture, without a server.
        if UITestHooks.usesFixtures, UITestHooks.appStoreLook, let url = request.url, let picture = UITestHooks.fixturePicture {
            didReceiveData(picture, URLResponse(url: url, mimeType: "image/png", expectedContentLength: picture.count,
                                                textEncodingName: nil))
            completion(nil)
            return FinishedFixtureLoad()
        }
        #endif
        var outgoing = request
        // The server of the request first, by its address alone: the Keychain is read only for that account.
        let server = lock.withLock { servers.values.first { MediaAuth.isOnServer(request.url, baseURL: $0.baseURL) } }
        if let server {
            outgoing = MediaAuth.authorize(request, baseURL: server.baseURL, token: server.tokens.token())
        }
        return inner.loadData(with: outgoing, didReceiveData: didReceiveData, completion: completion)
    }
}

#if DEBUG
/// A fixture load, already finished: nothing to cancel.
private final class FinishedFixtureLoad: Cancellable {
    func cancel() {}
}
#endif
