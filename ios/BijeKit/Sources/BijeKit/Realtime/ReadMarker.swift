import Foundation

/// Marks conversations read when their newest message is on screen, through `ReadThrottle`.
/// The server's answer (the stored `last_read_seq`) is written to the store at once, so the
/// unread badge drops without waiting for the `read.updated` event.
public actor ReadMarker {
    private let api: APIClient
    private let store: Store
    private let me: String
    private var throttle: ReadThrottle
    private var timers: [String: Task<Void, Never>] = [:]
    private var stopped = false
    /// The store's generation when this marker was made, for its session (#305): `stop()` comes in a Task, so an
    /// answer can still arrive after a logout; it then writes nothing into the next account's store.
    private let generation: Int

    public init(api: APIClient, store: Store, me: String, interval: TimeInterval = 1) {
        self.api = api
        self.store = store
        generation = store.generation
        self.me = me
        throttle = ReadThrottle(interval: interval)
    }

    /// `unmark`: the conversation was marked « non lu » when it opened. Any `PUT /read` clears the
    /// mark, so this one goes out at once, even with nothing new to read.
    public func markSeen(conversationId: String, seq: Int64, unmark: Bool = false) {
        guard !stopped else { return }
        if unmark {
            Task { await self.send(conversationId: conversationId, seq: seq) }
            return
        }
        let stored = (try? store.lastReadSeq(conversationId: conversationId, userId: me)) ?? nil
        if let stored, seq <= stored { return }
        switch throttle.offer(conversationId: conversationId, seq: seq, now: Date()) {
        case .send(let value):
            Task { await self.send(conversationId: conversationId, seq: value) }
        case .wait(let until):
            timers[conversationId] = Task {
                try? await Task.sleep(for: .seconds(max(0, until.timeIntervalSinceNow)))
                await self.fire(conversationId: conversationId)
            }
        case .none:
            break
        }
    }

    /// Session over (logout, revoked device): cancels the scheduled sends and ignores any later
    /// `markSeen`. A request already on the wire is not recalled.
    public func stop() {
        stopped = true
        timers.values.forEach { $0.cancel() }
        timers.removeAll()
    }

    private func fire(conversationId: String) async {
        guard !stopped else { return }
        timers[conversationId] = nil
        guard let seq = throttle.due(conversationId: conversationId, now: Date()) else { return }
        await send(conversationId: conversationId, seq: seq)
    }

    /// Internal, not private: `SessionWipeTests` calls it directly.
    func send(conversationId: String, seq: Int64) async {
        // The generation too (as in `Outbox`): a timer of account A firing after B logged in would send
        // `PUT /read` with B's token, the token store being shared.
        guard !stopped, store.generation == generation else { return }
        do {
            let stored = try await api.markRead(conversationId: conversationId, seq: seq)
            try store.applyReadAnswer(conversationId: conversationId, userId: me, seq: stored, generation: generation)
        } catch {
            Log.api.info("read position not sent: \(String(describing: error))")
            throttle.sendFailed(conversationId: conversationId, seq: seq)
        }
    }
}
