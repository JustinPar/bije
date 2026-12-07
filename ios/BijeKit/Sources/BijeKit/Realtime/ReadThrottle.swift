import Foundation

/// Pure batching rule for `PUT /conversations/:id/read`: at most one call per `interval` per
/// conversation, always carrying the highest seq seen. No clock inside, so tests drive `now`.
public struct ReadThrottle: Sendable {
    public enum Action: Equatable, Sendable {
        case send(Int64)
        case wait(until: Date)
        case none
    }

    public let interval: TimeInterval
    private var lastSentAt: [String: Date] = [:]
    private var sentSeq: [String: Int64] = [:]
    private var pending: [String: Int64] = [:]

    public init(interval: TimeInterval = 1) {
        self.interval = interval
    }

    /// The UI saw `seq` in `conversationId`.
    /// `.send`: call the server now. `.wait`: schedule `due(...)` at that date. `.none`: nothing to do
    /// (already sent, or a wait is already scheduled and now carries the higher seq).
    public mutating func offer(conversationId: String, seq: Int64, now: Date) -> Action {
        if let sent = sentSeq[conversationId], seq <= sent { return .none }
        if let waiting = pending[conversationId] {
            pending[conversationId] = max(waiting, seq)
            return .none
        }
        if let last = lastSentAt[conversationId], now.timeIntervalSince(last) < interval {
            pending[conversationId] = seq
            return .wait(until: last.addingTimeInterval(interval))
        }
        lastSentAt[conversationId] = now
        sentSeq[conversationId] = seq
        return .send(seq)
    }

    /// The scheduled wait fired: the seq to send, if any.
    public mutating func due(conversationId: String, now: Date) -> Int64? {
        guard let seq = pending.removeValue(forKey: conversationId) else { return nil }
        lastSentAt[conversationId] = now
        sentSeq[conversationId] = max(sentSeq[conversationId] ?? 0, seq)
        return seq
    }

    /// The call failed: forget it so the next offer sends again.
    public mutating func sendFailed(conversationId: String, seq: Int64) {
        if sentSeq[conversationId] == seq { sentSeq[conversationId] = nil }
    }
}
