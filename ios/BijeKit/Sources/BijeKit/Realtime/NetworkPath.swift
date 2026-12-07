import Foundation
import Network

/// `true`/`false` each time the device gains or loses a usable network path (NWPathMonitor).
/// LiveSession reconnects and syncs when it comes back ("au retour du réseau").
public enum NetworkPath {
    public static func updates() -> AsyncStream<Bool> {
        AsyncStream { continuation in
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { path in continuation.yield(path.status == .satisfied) }
            continuation.onTermination = { _ in monitor.cancel() }
            monitor.start(queue: DispatchQueue(label: "bije.network-path"))
        }
    }
}

/// Whether the device is on a network not charged by use (Wi-Fi, Ethernet), read when a received video could save
/// itself (#358): a usable path, neither expensive (mobile data, a phone's hotspot) nor constrained (Low Data Mode).
public final class UnmeteredNetwork: @unchecked Sendable {
    /// Started on first use, then kept for the app's life.
    public static let shared = UnmeteredNetwork()

    private let monitor = NWPathMonitor()
    private let lock = NSLock()
    private var unmetered: Bool

    private init() {
        unmetered = false
        monitor.pathUpdateHandler = { [weak self] path in
            self?.update(UnmeteredNetwork.isUnmeteredPath(path))
        }
        monitor.start(queue: DispatchQueue(label: "bije.network-cost"))
        // The path known at once, before the first update.
        update(UnmeteredNetwork.isUnmeteredPath(monitor.currentPath))
    }

    public var isUnmetered: Bool { lock.withLock { unmetered } }

    private func update(_ value: Bool) {
        lock.withLock { unmetered = value }
    }

    private static func isUnmeteredPath(_ path: NWPath) -> Bool {
        isUnmeteredPath(satisfied: path.status == .satisfied, expensive: path.isExpensive, constrained: path.isConstrained)
    }

    /// The rule, apart from the system's path.
    public static func isUnmeteredPath(satisfied: Bool, expensive: Bool, constrained: Bool) -> Bool {
        satisfied && !expensive && !constrained
    }
}
