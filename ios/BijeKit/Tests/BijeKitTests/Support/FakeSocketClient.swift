import Foundation
@testable import BijeKit

final class FakeSocketClient: SocketClient, @unchecked Sendable {
    let events: AsyncStream<SocketEvent>
    private let continuation: AsyncStream<SocketEvent>.Continuation
    private let lock = NSLock()
    private var _log: [String] = []
    var log: [String] { lock.withLock { _log } }

    init() {
        (events, continuation) = AsyncStream.makeStream(of: SocketEvent.self)
    }

    func start() { lock.withLock { _log.append("start") } }
    func stop() { lock.withLock { _log.append("stop") } }
    func sendTyping(conversationId: String) { lock.withLock { _log.append("typing:\(conversationId)") } }

    func emit(_ event: SocketEvent) { continuation.yield(event) }
}
