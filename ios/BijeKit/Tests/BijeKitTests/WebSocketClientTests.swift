import XCTest
@testable import BijeKit

private final class FakeConnection: WebSocketConnection, @unchecked Sendable {
    private let lock = NSLock()
    private var _cancelled = false
    private var _resumed = false
    private let incoming: AsyncThrowingStream<URLSessionWebSocketTask.Message, Error>
    private let feed: AsyncThrowingStream<URLSessionWebSocketTask.Message, Error>.Continuation
    private var iterator: AsyncThrowingStream<URLSessionWebSocketTask.Message, Error>.AsyncIterator

    var cancelled: Bool { lock.withLock { _cancelled } }
    var resumed: Bool { lock.withLock { _resumed } }

    init() {
        (incoming, feed) = AsyncThrowingStream.makeStream(of: URLSessionWebSocketTask.Message.self)
        iterator = incoming.makeAsyncIterator()
    }

    func resume() { lock.withLock { _resumed = true } }
    func cancel() {
        lock.withLock { _cancelled = true }
        feed.finish(throwing: URLError(.cancelled))
    }
    func send(text: String) async throws {}
    func receive() async throws -> URLSessionWebSocketTask.Message {
        guard let message = try await iterator.next() else { throw URLError(.networkConnectionLost) }
        return message
    }

    func serverSends(_ text: String) { feed.yield(.string(text)) }
}

private final class FakeFactory: WebSocketConnectionFactory, @unchecked Sendable {
    private let lock = NSLock()
    private var _made: [FakeConnection] = []
    private var _onMake: (@Sendable () -> Void)?
    var made: [FakeConnection] { lock.withLock { _made } }
    func onMake(_ hook: @escaping @Sendable () -> Void) { lock.withLock { _onMake = hook } }

    func makeConnection(for request: URLRequest) -> WebSocketConnection {
        let connection = FakeConnection()
        let hook = lock.withLock { () -> (@Sendable () -> Void)? in
            _made.append(connection)
            return _onMake
        }
        hook?()
        return connection
    }
}

private final class EventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var _events: [SocketEvent] = []
    var events: [SocketEvent] { lock.withLock { _events } }
    func append(_ event: SocketEvent) { lock.withLock { _events.append(event) } }
}

final class WebSocketClientTests: XCTestCase {
    private let url = URL(string: "ws://localhost/ws")!

    private func eventually(_ what: String, timeout: TimeInterval = 3, _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(condition(), what)
    }

    func testStopDuringConnectLeavesNoLiveSocket() async {
        let factory = FakeFactory()
        let client = WebSocketClient(url: url, tokens: InMemoryTokenStore("t"), factory: factory)
        // stop() lands after the loop decided to connect but before it stored the socket.
        factory.onMake { client.stop() }
        client.start()

        await eventually("socket created") { !factory.made.isEmpty }
        await eventually("socket cancelled") { factory.made.first?.cancelled == true }
        XCTAssertEqual(factory.made.count, 1)
        XCTAssertFalse(factory.made[0].resumed)
        XCTAssertFalse(client.isRunning)
    }

    func testStartAfterNoTokenExitStartsANewLoop() async {
        let tokens = InMemoryTokenStore()
        let factory = FakeFactory()
        let client = WebSocketClient(url: url, tokens: tokens, factory: factory)
        client.start()
        await eventually("loop ended without token") { !client.isRunning }
        XCTAssertTrue(factory.made.isEmpty)

        try? tokens.save("t")
        client.start()
        await eventually("new loop connected") { factory.made.first?.resumed == true }
        client.stop()
    }

    func testStopThenStartEmitsDisconnectedOnceAndNothingStaleAfterNewConnected() async {
        let factory = FakeFactory()
        let client = WebSocketClient(url: url, tokens: InMemoryTokenStore("t"), factory: factory)
        let log = EventLog()
        let collector = Task { for await event in client.events { log.append(event) } }

        client.start()
        await eventually("first socket") { factory.made.count == 1 }
        factory.made[0].serverSends(#"{"type":"pong"}"#)
        await eventually("first connected") { log.events == [.connected] }

        client.stop()
        client.start()
        await eventually("second socket") { factory.made.count == 2 }
        factory.made[1].serverSends(#"{"type":"pong"}"#)
        await eventually("second connected") { log.events.contains(.connected) && log.events.filter { $0 == .connected }.count == 2 }
        await eventually("old socket closed") { factory.made[0].cancelled }
        try? await Task.sleep(for: .milliseconds(150)) // let the drained old loop run

        XCTAssertEqual(log.events, [.connected, .disconnected, .connected])
        XCTAssertFalse(factory.made[1].cancelled)
        client.stop()
        collector.cancel()
    }
}
