import Foundation

public enum SyncError: Error, Equatable {
    /// The server kept asking for a full resync (reset or unknown conversation) within one call.
    case resyncLoop
    /// The server said `has_more` without moving the cursor: pulling again would loop forever.
    case cursorDidNotAdvance
}

/// Pulls `/sync` from the stored cursor until `has_more` is false, then flushes the outbox.
/// Handles `sync_reset` (purge, `since=0`) and unknown conversations (`since=0` without purge).
/// Concurrent `sync()` calls coalesce: callers share the running pass plus at most one rerun.
///
/// A failure (transport, or a payload that no longer decodes) is thrown to every waiting caller and
/// never retried here: the next trigger (socket event, foreground, push) starts a fresh pass.
public actor SyncEngine {
    private let api: APIClient
    private let store: Store
    private let me: String
    private let outbox: Outbox
    private var running: Task<Void, Error>?
    private var rerun = false
    private var onPassEnd: (@Sendable () -> Void)?
    /// `GET /quick-reactions` is due: at session start, after a snapshot (a `sync_reset` included:
    /// snapshots carry no quick reactions), after a `quick_reactions.changed` event, and after a
    /// failed fetch. Quick reactions never hold messages back: a failure only leaves them stale.
    private var quickReactionsStale = true
    /// Same for `GET /settings`, after a `settings.changed` event.
    private var settingsStale = true
    /// The values this device kept before settings moved to the server, forgotten once the server answers.
    private let legacySettings: LegacySettings

    /// `outbox` must be the app's single Outbox instance.
    public init(api: APIClient, store: Store, me: String, outbox: Outbox, legacySettings: LegacySettings = .none) {
        self.api = api
        self.store = store
        self.me = me
        self.outbox = outbox
        self.legacySettings = legacySettings
    }

    /// Others' new messages from incremental events (never from a snapshot), once stored.
    private var onIncoming: (@Sendable ([MessageDTO]) -> Void)?

    /// Groups whose AI memory changed, from incremental events (never from a snapshot).
    private var onAiMemoryChanged: (@Sendable ([String]) -> Void)?

    /// Bijoux that changed, and conversations whose suggestions changed, from incremental events (never from a snapshot).
    private var onBijouChanged: (@Sendable ([String]) -> Void)?
    private var onBijouSuggestionsChanged: (@Sendable ([String]) -> Void)?

    /// A `public_groups.changed` came with incremental events (never from a snapshot): once per batch.
    private var onPublicGroupsChanged: (@Sendable () -> Void)?

    /// A snapshot was applied: it skips the events, a `public_groups.changed` among them, so the dot of
    /// « Groupes publics » is to be read again (like Android). Taken by the session after the sync.
    private var publicGroupsStale = false

    /// Whether a snapshot came since the last call, and clears it.
    public func takePublicGroupsStale() -> Bool {
        defer { publicGroupsStale = false }
        return publicGroupsStale
    }

    /// Test hook, called inside the pass task right after the final `rerun` check.
    func setOnPassEnd(_ hook: (@Sendable () -> Void)?) { onPassEnd = hook }

    public func setOnIncoming(_ hook: (@Sendable ([MessageDTO]) -> Void)?) { onIncoming = hook }

    public func setOnAiMemoryChanged(_ hook: (@Sendable ([String]) -> Void)?) { onAiMemoryChanged = hook }

    public func setOnBijouChanged(_ hook: (@Sendable ([String]) -> Void)?) { onBijouChanged = hook }

    public func setOnBijouSuggestionsChanged(_ hook: (@Sendable ([String]) -> Void)?) { onBijouSuggestionsChanged = hook }

    public func setOnPublicGroupsChanged(_ hook: (@Sendable () -> Void)?) { onPublicGroupsChanged = hook }

    /// A `server.updated` came with incremental events (multi-server): the server's name, colour or logo changed;
    /// the session reads `GET /server/info` again. Once per batch; nothing is stored.
    private var onServerUpdated: (@Sendable () -> Void)?

    public func setOnServerUpdated(_ hook: (@Sendable () -> Void)?) { onServerUpdated = hook }

    static let serverUpdatedType = "server.updated"

    public func sync() async throws {
        if let running {
            rerun = true
            try await running.value
            return
        }
        rerun = false
        let task = Task { try await self.loop() }
        running = task
        try await task.value
    }

    private func loop() async throws {
        // Cleared in the same actor turn as the last `rerun` check: a request can never slip between
        // "no rerun wanted" and "no longer running".
        defer { running = nil }
        // A logout wipe while this pass is in flight makes every later write of the pass throw.
        let generation = store.generation
        repeat {
            try await pullAll(generation: generation)
            try await refreshQuickReactionsIfStale(generation: generation)
            try await refreshSettingsIfStale(generation: generation)
            await outbox.flush()
        } while takeRerun()
        onPassEnd?()
    }

    /// A `sync()` that arrives before the loop task's first turn sets `rerun` too: it is cleared only
    /// here, once a pass has run, never at the start of one.
    private func takeRerun() -> Bool {
        defer { rerun = false }
        return rerun
    }

    private func pullAll(generation: Int) async throws {
        var cursor = try store.cursor()
        var fullResyncs = 0
        while true {
            let response: SyncResponse
            do {
                response = try await api.sync(since: cursor)
            } catch let error as APIError where error.code == "sync_reset" {
                fullResyncs += 1
                guard fullResyncs <= 2 else { throw SyncError.resyncLoop }
                try store.purgeMirror(generation: generation)
                cursor = 0
                continue
            }
            if response.snapshot != nil
                || response.events.contains(where: { $0.type == EventPayload.quickReactionsChanged.typeName }) {
                quickReactionsStale = true
            }
            if response.snapshot != nil
                || response.events.contains(where: { $0.type == EventPayload.settingsChanged.typeName }) {
                settingsStale = true
            }
            if let snapshot = response.snapshot {
                try store.applySnapshot(snapshot, cursor: response.cursor, generation: generation)
                publicGroupsStale = true
            } else if try store.apply(events: response.events, cursor: response.cursor, me: me,
                                       generation: generation) == .needsFullResync {
                fullResyncs += 1
                guard fullResyncs <= 2 else { throw SyncError.resyncLoop }
                cursor = 0
                continue
            } else {
                if let onIncoming {
                    let incoming = response.events.compactMap { event -> MessageDTO? in
                        guard case .messageNew(let message) = event.payload, message.authorId != me else { return nil }
                        return message
                    }
                    if !incoming.isEmpty { onIncoming(incoming) }
                }
                let memory = response.events.compactMap { event -> String? in
                    guard case .aiMemoryChanged(let id) = event.payload else { return nil }
                    return id
                }
                if !memory.isEmpty { onAiMemoryChanged?(memory) }
                let bijoux = response.events.compactMap { event -> String? in
                    guard case .bijouChanged(let id) = event.payload else { return nil }
                    return id
                }
                // A shared event always carries the reduced card of a private Bijou: ask for the Bijou itself.
                // The `messages` of a `conversation.updated` bundle (a member added) follow the same rule.
                let hidden = response.events.flatMap { event -> [String] in
                    let messages: [MessageDTO]
                    switch event.payload {
                    case .messageNew(let message), .messageUpdated(let message): messages = [message]
                    case .conversationUpdated(let bundle): messages = bundle.messages ?? []
                    default: return []
                    }
                    return messages.compactMap { message in
                        guard let card = message.bijou, !card.visible else { return nil }
                        return card.id
                    }
                }
                let changed = Array(NSOrderedSet(array: bijoux + hidden)) as? [String] ?? bijoux
                if !changed.isEmpty { onBijouChanged?(changed) }
                let suggestions = response.events.compactMap { event -> String? in
                    guard case .bijouSuggestionChanged(let id) = event.payload else { return nil }
                    return id
                }
                if !suggestions.isEmpty { onBijouSuggestionsChanged?(suggestions) }
                if response.events.contains(where: { $0.payload == .publicGroupsChanged }) { onPublicGroupsChanged?() }
                if response.events.contains(where: { $0.type == Self.serverUpdatedType }) { onServerUpdated?() }
            }
            if !response.hasMore { return }
            guard response.cursor > cursor else { throw SyncError.cursorDidNotAdvance }
            cursor = response.cursor
        }
    }

    private func refreshQuickReactionsIfStale(generation: Int) async throws {
        guard quickReactionsStale else { return }
        do {
            try store.replaceQuickReactionPrefs(try await api.quickReactions(), generation: generation)
            quickReactionsStale = false
        } catch let error as APIError where error.status == 404 {
            // A server older than quick reactions: the built-in emojis apply, the settings are hidden.
            try store.markQuickReactionsUnsupported(generation: generation)
            quickReactionsStale = false
        } catch let error as APIError where error.isUnauthorized {
            throw error
        } catch let error as StoreError {
            throw error
        } catch {
            // Transport or server error: retried on the next pass.
            Log.sync.info("quick reactions not refreshed: \(String(describing: error))")
        }
    }

    private func refreshSettingsIfStale(generation: Int) async throws {
        guard settingsStale else { return }
        do {
            let settings = try await api.settings()
            // The values this device kept before the feature are forgotten, never sent: the
            // server's (reset on 2026-10-20) were chosen on some device since.
            legacySettings.remove()
            try store.replaceSettings(settings, generation: generation)
            settingsStale = false
        } catch let error as APIError where error.status == 404 {
            // A server older than settings: the defaults apply, the switches are hidden. The
            // device keeps its old values for a later server.
            try store.markSettingsUnsupported(generation: generation)
            settingsStale = false
        } catch let error as APIError where error.isUnauthorized {
            throw error
        } catch let error as StoreError {
            throw error
        } catch {
            // Transport or server error: retried on the next pass.
            Log.sync.info("settings not refreshed: \(String(describing: error))")
        }
    }
}
