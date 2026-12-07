import Foundation

/// The slice of `URLSessionWebSocketTask` the client uses, so tests can fake the network.
protocol WebSocketConnection: AnyObject, Sendable {
    func resume()
    func cancel()
    func send(text: String) async throws
    func receive() async throws -> URLSessionWebSocketTask.Message
}

protocol WebSocketConnectionFactory: Sendable {
    func makeConnection(for request: URLRequest) -> WebSocketConnection
}

private final class URLSessionConnection: WebSocketConnection, @unchecked Sendable {
    private let task: URLSessionWebSocketTask
    init(task: URLSessionWebSocketTask) { self.task = task }
    func resume() { task.resume() }
    func cancel() { task.cancel(with: .goingAway, reason: nil) }
    func send(text: String) async throws { try await task.send(.string(text)) }
    func receive() async throws -> URLSessionWebSocketTask.Message { try await task.receive() }
}

private struct URLSessionConnectionFactory: WebSocketConnectionFactory {
    let session: URLSession
    func makeConnection(for request: URLRequest) -> WebSocketConnection {
        URLSessionConnection(task: session.webSocketTask(with: request))
    }
}

/// `GET /ws` over `URLSessionWebSocketTask`, Bearer header on the upgrade request.
/// Right after the upgrade it sends a ping; the first frame back (the pong) means "connected".
/// While connected it pings every 30 s (the server drops a socket silent for 90 s and treats a
/// device silent for 40 s as offline for push). On any failure it waits `Backoff` (1 s → 60 s)
/// and reconnects, until `stop()`.
///
/// Each `start()` begins a new generation. Only the current generation may publish events or own
/// the live connection, so a loop that is still draining after `stop()` can neither emit stale
/// events nor leave a socket open.
public final class WebSocketClient: SocketClient, @unchecked Sendable {
    public static let pingInterval: Duration = .seconds(30)

    public let events: AsyncStream<SocketEvent>
    private let continuation: AsyncStream<SocketEvent>.Continuation
    private let url: URL
    private let tokens: TokenStore
    private let factory: WebSocketConnectionFactory
    private let lock = NSLock()
    private var generation = 0
    private var loop: Task<Void, Never>?
    private var connection: WebSocketConnection?
    private var isConnected = false

    public convenience init(url: URL, tokens: TokenStore, session: URLSession = .bijeNoCache) {
        self.init(url: url, tokens: tokens, factory: URLSessionConnectionFactory(session: session))
    }

    init(url: URL, tokens: TokenStore, factory: WebSocketConnectionFactory) {
        self.url = url
        self.tokens = tokens
        self.factory = factory
        (events, continuation) = AsyncStream.makeStream(of: SocketEvent.self)
    }

    deinit {
        loop?.cancel()
        connection?.cancel()
        continuation.finish()
    }

    /// True while a connect/reconnect loop is alive.
    var isRunning: Bool { lock.withLock { loop != nil } }

    public func start() {
        lock.withLock {
            guard loop == nil else { return }
            generation += 1
            let mine = generation
            loop = Task { [weak self] in await self?.run(generation: mine) }
        }
    }

    public func stop() {
        lock.withLock {
            loop?.cancel()
            loop = nil
            // Ordered before any `.connected` of the next generation: same lock.
            if isConnected {
                isConnected = false
                continuation.yield(.disconnected)
            }
            generation += 1
            connection?.cancel()
            connection = nil
        }
    }

    public func sendTyping(conversationId: String) {
        guard let current = lock.withLock({ connection }) else { return }
        Task { try? await current.send(text: ClientFrame.typing(conversationId: conversationId)) }
    }

    /// Publishes only if `generation` is still current. Under the lock so `stop()`/`start()`
    /// cannot interleave between the check and the yield.
    private func emit(_ event: SocketEvent, generation mine: Int) {
        lock.withLock {
            guard generation == mine else { return }
            switch event {
            case .connected:
                isConnected = true
            case .disconnected:
                isConnected = false
                connection = nil // dead socket: sendTyping must not write into it
            default:
                break
            }
            continuation.yield(event)
        }
    }

    /// Registers the connection for the current generation, or cancels it if that generation is over.
    private func adopt(_ socket: WebSocketConnection, generation mine: Int) -> Bool {
        let adopted = lock.withLock {
            guard generation == mine else { return false }
            connection = socket
            return true
        }
        if !adopted { socket.cancel() }
        return adopted
    }

    private func run(generation mine: Int) async {
        defer {
            // Ended on its own (no token): let a later start() begin a new loop.
            lock.withLock {
                if generation == mine {
                    loop = nil
                    connection = nil
                }
            }
        }
        var backoff = Backoff()
        while !Task.isCancelled {
            guard let token = tokens.token() else { return }
            var request = URLRequest(url: url)
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            let socket = factory.makeConnection(for: request)
            guard adopt(socket, generation: mine) else { return }
            socket.resume()

            var connected = false
            let pinger = Task {
                try? await socket.send(text: ClientFrame.ping)
                while !Task.isCancelled {
                    try? await Task.sleep(for: Self.pingInterval)
                    try? await socket.send(text: ClientFrame.ping)
                }
            }
            do {
                while !Task.isCancelled {
                    let message = try await withTaskCancellationHandler {
                        try await socket.receive()
                    } onCancel: {
                        socket.cancel()
                    }
                    if !connected {
                        connected = true
                        backoff.reset()
                        emit(.connected, generation: mine)
                    }
                    if case .string(let text) = message, let event = ServerFrame.decode(text) {
                        emit(event, generation: mine)
                    }
                }
            } catch {
                // Closed by the server, network lost, 401 on upgrade, or stop(): fall through.
                if !Task.isCancelled { Log.realtime.info("socket closed: \(String(describing: error))") }
            }
            pinger.cancel()
            socket.cancel()
            emit(.disconnected, generation: mine)
            if Task.isCancelled { return }
            try? await Task.sleep(for: .seconds(backoff.next()))
        }
    }
}
