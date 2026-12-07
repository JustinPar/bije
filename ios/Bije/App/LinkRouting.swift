import BijeKit
import Foundation

/// A link of the server opened in the app, the same on the iPhone and the Mac: from another app (universal link, a
/// Bijou's link in Calendrier) or touched in Bije itself. Its screen opens like a notification's.
enum LinkRouting {
    /// Opens the screen of `url` when it is a link of the session's server (`AppLink`) and returns true; any other
    /// link, or no session (or no store, #287), returns false (the browser takes it). Called by SwiftUI on the main
    /// thread.
    @discardableResult
    static func open(_ url: URL) -> Bool {
        MainActor.assumeIsolated {
            guard let services = AppServices.current, let live = services.session.live,
                  let link = AppLink(url: url, server: live.serverURL) else { return false }
            switch link {
            case .bijou(let bijouId):
                services.navigator.section = .bijoux
                services.navigator.pendingBijouId = bijouId
            }
            return true
        }
    }
}
