import Foundation
import Observation

/// Ephemeral WebSocket state: who is typing where, who is online. Never persisted.
/// Typing has no "stop" frame, so an entry expires `typingTTL` seconds after the last frame.
@MainActor
@Observable
public final class RealtimeState {
    public static let typingTTL: TimeInterval = 5

    public private(set) var typing: [String: [String: Date]] = [:]   // conversation -> user -> last frame
    public private(set) var online: Set<String> = []
    private let me: String

    public init(me: String) {
        self.me = me
    }

    public func handle(_ event: SocketEvent, now: Date = Date()) {
        switch event {
        case .typing(let conversationId, let userId) where userId != me:
            typing[conversationId, default: [:]][userId] = now
        case .presence(let userId, let online):
            if online { self.online.insert(userId) } else { self.online.remove(userId) }
        case .disconnected:
            // Presence is only learned from transitions: stale after a reconnect.
            online.removeAll()
            typing.removeAll()
        default:
            break
        }
    }

    public func typingUsers(in conversationId: String, now: Date = Date()) -> [String] {
        (typing[conversationId] ?? [:])
            .filter { now.timeIntervalSince($0.value) < Self.typingTTL }
            .map(\.key)
            .sorted()
    }

    /// Drops expired entries so views observing `typing` refresh (called every second).
    public func expire(now: Date = Date()) {
        for (conversationId, users) in typing {
            let alive = users.filter { now.timeIntervalSince($0.value) < Self.typingTTL }
            if alive.count != users.count { typing[conversationId] = alive.isEmpty ? nil : alive }
        }
    }
}

/// Client side of `typing`: at most one frame every `interval` seconds per conversation.
public struct TypingThrottle: Sendable {
    public let interval: TimeInterval
    private var lastSent: [String: Date] = [:]

    public init(interval: TimeInterval = 3) {
        self.interval = interval
    }

    public mutating func shouldSend(conversationId: String, now: Date) -> Bool {
        if let last = lastSent[conversationId], now.timeIntervalSince(last) < interval { return false }
        lastSent[conversationId] = now
        return true
    }
}
