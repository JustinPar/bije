import Foundation

/// Which delivered notifications to remove once their message is read, here or on another device
/// (#82). Same rule as the unread count: a notification goes when its message stops counting as
/// unread. Its conversation is its thread identifier (`thread-id` of a push, `threadIdentifier` of
/// the Mac's local alert), its message the `seq` of its payload.
public enum ReadNotifications {
    public struct Delivered: Equatable, Sendable {
        public let id: String
        public let conversationId: String
        /// nil for a push sent before the server added `seq`.
        public let seq: Int64?

        public init(id: String, conversationId: String, seq: Int64?) {
            self.id = id
            self.conversationId = conversationId
            self.seq = seq
        }
    }

    /// My read position in a conversation.
    public struct Position: Equatable, Sendable {
        public let lastReadSeq: Int64
        public let lastSeq: Int64

        public init(lastReadSeq: Int64, lastSeq: Int64) {
            self.lastReadSeq = lastReadSeq
            self.lastSeq = lastSeq
        }
    }

    /// A notification goes once my read position reaches its message; one without `seq` once the
    /// conversation has nothing unread. A conversation the store does not know yet (its push came
    /// before the sync) has no position, so its notifications stay.
    public static func toRemove(_ delivered: [Delivered], positions: [String: Position]) -> [String] {
        delivered.filter { notification in
            guard let position = positions[notification.conversationId] else { return false }
            return (notification.seq ?? position.lastSeq) <= position.lastReadSeq
        }.map(\.id)
    }
}
