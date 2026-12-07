import Foundation
import Observation

/// Pure rule for the offline banner: offline once network attempts have been failing for
/// `threshold` seconds with no success in between.
public struct OfflineState: Equatable, Sendable {
    public let threshold: TimeInterval
    public private(set) var failingSince: Date?

    public init(threshold: TimeInterval = 5) {
        self.threshold = threshold
    }

    public mutating func record(success: Bool, at date: Date) {
        if success {
            failingSince = nil
        } else if failingSince == nil {
            failingSince = date
        }
    }

    public func isOffline(at now: Date) -> Bool {
        guard let failingSince else { return false }
        return now.timeIntervalSince(failingSince) >= threshold
    }
}

/// Observable wrapper the banner reads. Fed by the HTTP client hooks and the socket; `tick()`
/// re-evaluates the 5 s rule (the session calls it every second).
@MainActor
@Observable
public final class ConnectivityMonitor {
    public private(set) var isOffline = false
    private var state = OfflineState()

    public init() {}

    public func report(success: Bool, at date: Date = Date()) {
        state.record(success: success, at: date)
        tick(now: date)
    }

    public func tick(now: Date = Date()) {
        let offline = state.isOffline(at: now)
        if offline != isOffline { isOffline = offline }
    }
}
