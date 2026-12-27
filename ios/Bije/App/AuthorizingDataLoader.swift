import BijeKit
import Foundation
import Nuke

/// Nuke data loader that adds `Authorization: Bearer <token>` to `/media/*` requests on the
/// current server (the server has no cookie or query-string auth for images).
/// No URLCache: photos are cached once, in Nuke's DataCache, which logout empties.
final class AuthorizingDataLoader: DataLoading, @unchecked Sendable {
    private let inner = DataLoader(configuration: .bijeNoCache)
    private let tokens: TokenStore
    private let lock = NSLock()
    private var _baseURL: URL?

    init(tokens: TokenStore) {
        self.tokens = tokens
    }

    /// Set when a session starts, cleared when it ends.
    var baseURL: URL? {
        get { lock.withLock { _baseURL } }
        set { lock.withLock { _baseURL = newValue } }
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
        if let baseURL {
            outgoing = MediaAuth.authorize(request, baseURL: baseURL, token: tokens.token())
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
