import Foundation

/// Asks the OS for time to finish work after the app leaves the screen (a `UIApplication`
/// background task in the app), without BijeKit importing UIKit. The Outbox wraps every drain in
/// one, so "send, then lock the phone" still sends.
public protocol BackgroundActivity: Sendable {
    /// Starts an activity named `name` and returns the closure that ends it. The app's
    /// implementation also ends it on expiration; calling the closure after that does nothing.
    func begin(_ name: String) async -> @Sendable () async -> Void
}
