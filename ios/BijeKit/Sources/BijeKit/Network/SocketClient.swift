import Foundation

/// What the socket tells the rest of the app. Persistent data never arrives here: `poke` only
/// means "call /sync" (API contract section 6).
public enum SocketEvent: Equatable, Sendable {
    case connected
    case disconnected
    case poke
    case typing(conversationId: String, userId: String)
    case presence(userId: String, online: Bool)
}

public protocol SocketClient: AnyObject, Sendable {
    /// One stream for the client's whole life; survives reconnects.
    var events: AsyncStream<SocketEvent> { get }
    /// Connects (and keeps reconnecting with backoff) until `stop()`.
    func start()
    /// Closes the socket and stops reconnecting. Call when the app goes to background.
    func stop()
    func sendTyping(conversationId: String)
}

/// Server → client text frames. `pong` and unknown frames map to nil.
public enum ServerFrame {
    public static func decode(_ text: String) -> SocketEvent? {
        guard let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = object["type"] as? String else { return nil }
        switch type {
        case "poke":
            return .poke
        case "typing":
            guard let conversation = object["conversation_id"] as? String,
                  let user = object["user_id"] as? String else { return nil }
            return .typing(conversationId: conversation, userId: user)
        case "presence":
            guard let user = object["user_id"] as? String, let online = object["online"] as? Bool else { return nil }
            return .presence(userId: user, online: online)
        default:
            return nil
        }
    }
}

/// Client → server text frames.
public enum ClientFrame {
    public static let ping = #"{"type":"ping"}"#

    public static func typing(conversationId: String) -> String {
        #"{"type":"typing","conversation_id":"\#(conversationId)"}"#
    }
}

/// Reconnect delays: 1, 2, 4, 8, 16, 32, 60, 60... seconds.
public struct Backoff: Equatable, Sendable {
    public let initial: TimeInterval
    public let maximum: TimeInterval
    private var attempt = 0

    public init(initial: TimeInterval = 1, maximum: TimeInterval = 60) {
        self.initial = initial
        self.maximum = maximum
    }

    public mutating func next() -> TimeInterval {
        let delay = min(maximum, initial * pow(2, Double(attempt)))
        attempt += 1
        return delay
    }

    public mutating func reset() {
        attempt = 0
    }
}
