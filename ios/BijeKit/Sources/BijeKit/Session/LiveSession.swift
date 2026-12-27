import Foundation
import Observation

/// Upload fractions of photos being sent, by client id (nil once done).
@MainActor
@Observable
public final class UploadProgress {
    public private(set) var fractions: [String: Double] = [:]

    public init() {}

    public func set(_ clientId: String, _ fraction: Double?) {
        fractions[clientId] = fraction
    }
}

/// One logged-in session: wires Store, SyncEngine, the single Outbox, ReadMarker, the socket and
/// the ephemeral state together, and exposes the actions views call. Views never touch `api`.
///
/// Sync triggers (spec section 6): start, every `poke`, every (re)connect, foreground, network
/// back, push. The socket is open only while the app is in the foreground (ruling R3). A stopped
/// session is finished: the owner builds a new one rather than restarting it.
@MainActor
@Observable
public final class LiveSession {
    public let me: String
    public let serverURL: URL
    public let store: Store
    public let tokens: TokenStore
    public let connectivity: ConnectivityMonitor
    public let realtime: RealtimeState
    public let uploads: UploadProgress
    /// The « / » menu's list and the command the server last refused (#267).
    public let slash: SlashCommandState
    /// « Traduire »: the requests under way and the languages of « Traduire en… » (2026-11-07).
    public let translations: PrivateTranslationState
    /// The search's routes a 404 showed missing (message search, « Demander à l'IA »), for the rest of the session.
    public let searchAvailability = SearchAvailability()
    /// The conversations where a send or a reaction came back 403 `blocked` (#3).
    public let writeRefusals: WriteRefusals
    /// The conversation on screen (foreground notifications for it are not shown; its read
    /// position is re-offered on reconnect and foreground).
    public var openConversationId: String?
    /// Successful syncs so far. Every caller of a coalesced sync returns once a pass started
    /// after its call has finished, so a screen that asked for a sync can wait for this to grow
    /// and then trust the store (ConversationView pops when its conversation is still unknown).
    public private(set) var completedSyncs = 0
    /// Bumped per group on every `ai_memory.changed`: the memory screen reloads when its count moves.
    public private(set) var aiMemoryRevisions: [String: Int] = [:]
    /// Bumped per Bijou on every `bijou.changed` (and a reduced card of it): the Bijoux of a conversation's Infos
    /// reload when the count of one they show moves (`ConversationBijoux.shownChanged`).
    public private(set) var bijouRevisions: [String: Int] = [:]
    /// The dot on « Groupes publics »: a group became public since my last visit of the list
    /// (docs/superpowers/specs/2026-10-20-public-groups-discovery-design.md). Never kept on the device: read
    /// after the session starts and on every `public_groups.changed`, cleared once the list has loaded.
    public internal(set) var hasNewPublicGroups = false

    /// Bijoux (docs/superpowers/specs/2026-10-20-bijoux-design.md): my « Qui est chaud ? » suggestions, the tab badge
    /// (invitations I have not answered), the Agenda Bije address once loaded, and the Bijoux the server hides from me.
    public internal(set) var suggestions: [BijouSuggestionDTO] = []
    public internal(set) var bijouBadge = 0
    public internal(set) var calendarFeed: CalendarFeedDTO?
    public internal(set) var bijouUnavailable: Set<String> = []
    /// The lists with a next page (`loadBijoux(_, more: true)`).
    public internal(set) var bijouHasMore: Set<BijouWhen> = []
    /// Banners uploaded for a creation not yet confirmed, by form `client_id`.
    @ObservationIgnored var bannerUploads: [String: (data: Data, mediaId: String)] = [:]
    @ObservationIgnored var bijouCursors: [BijouWhen: String] = [:]
    /// The clock of the Bijoux (what is over, the badge, the list's headings): `SessionDependencies.now`.
    @ObservationIgnored public var now: @Sendable () -> Date = { Date() }

    @ObservationIgnored let api: APIClient
    @ObservationIgnored let syncEngine: SyncEngine
    /// The app's only Outbox: SyncEngine flushes this same instance, so drains coalesce in its actor.
    @ObservationIgnored let outbox: Outbox
    @ObservationIgnored let reads: ReadMarker
    @ObservationIgnored private let socket: SocketClient
    @ObservationIgnored private let networkUpdates: AsyncStream<Bool>
    @ObservationIgnored private var loops: [Task<Void, Never>] = []
    @ObservationIgnored private var started = false
    /// Logged out (or replaced): nothing it answers is to be trusted any more.
    @ObservationIgnored public private(set) var stopped = false
    /// The store's generation when this session began (#305). Every store write that follows an `await` passes it:
    /// a logout wipes the store (the generation moves on), so an answer of this session that comes back later,
    /// even after another account logged in, throws `StoreError.wiped` and writes nothing.
    let generation: Int
    /// `enterBackground()` before `start()` (launch by a silent push): the socket stays closed.
    @ObservationIgnored private(set) var inBackground = false
    /// Reads are held (the Mac's window visible behind another app): the socket stays open, nothing is read.
    @ObservationIgnored private(set) var readsHeld = false
    /// Conversations seen while in the background or while reads were held: their reads go out when
    /// the app comes back.
    @ObservationIgnored var heldReads: Set<String> = []
    @ObservationIgnored var typingThrottle = TypingThrottle()
    /// Highest seq the screens offered to `markSeen`, per conversation. Re-offered for the open
    /// conversation because ReadMarker does not retry a failed `PUT /read`. Only what the UI
    /// offered is re-sent, so a held read position (ruling R1) is never pushed from here.
    @ObservationIgnored var offeredReads: [String: Int64] = [:]
    /// Conversations opened while marked « non lu »: their next read goes out even with nothing new,
    /// to clear the mark. Held like the reads themselves.
    @ObservationIgnored var unmarkOnRead: Set<String> = []
    /// The token is dead (401): the owner ends the session.
    @ObservationIgnored public var onUnauthorized: @MainActor () -> Void = {}
    /// `server.updated` (multi-server): the server's appearance changed; the account manager reads it again.
    @ObservationIgnored public var onServerUpdated: @MainActor () -> Void = {}
    /// New app badge value, computed from the local store after every sync.
    @ObservationIgnored public var onBadge: @MainActor (Int) -> Void = { _ in }
    /// After every sync: my read position in each conversation, read here or on another device. The
    /// app removes the notifications of the messages read from Notification Center (#82).
    @ObservationIgnored public var onReadPositions: @MainActor ([String: ReadNotifications.Position]) -> Void = { _ in }
    /// A message of mine reached the server, with its conversation: the iPhone offers it in the share sheet.
    @ObservationIgnored public var onSent: @MainActor (_ conversationId: String) -> Void = { _ in }
    /// The Mac: notifications to show for others' messages that came over the open socket (the
    /// server pushes nothing to a device it sees online). The app shows them while it is not frontmost.
    @ObservationIgnored public var onLocalAlerts: (@MainActor ([LocalAlert.Content]) -> Void)?
    /// A poke came over the socket since it connected: what syncs bring from then on was not pushed.
    /// The catch-up sync of a (re)connect brings messages that may have been, so it never alerts.
    @ObservationIgnored private var alertsArmed = false
    /// The iPhone: « Enregistrer les photos reçues » (spec 2026-10-20-media-links-files-design.md). Saves one photo
    /// that arrived by the sync to the photo library, never asking for the permission (without it, nothing is
    /// saved); returns whether it was saved, which marks it « Déjà enregistrée ». nil: nothing saves itself (the Mac).
    /// A video too (#358, `AutoSavePhoto.isVideo`), downloaded then added to Photos.
    @ObservationIgnored public var onAutoSavePhoto: (@MainActor (AutoSavePhoto) async -> Bool)?
    /// Whether the device is on a network not charged by use (Wi-Fi) now: a received video saves itself only then
    /// (#358), never later. False by default: no video saves itself.
    @ObservationIgnored public var isNetworkUnmetered: @MainActor () -> Bool = { false }
    /// Media ids handed to `onAutoSavePhoto` and not finished: a later sync bringing one again does not save it twice.
    @ObservationIgnored private(set) var autoSaving: Set<String> = []
    /// The photos are saved one after another, across syncs.
    @ObservationIgnored private var autoSaveQueue: Task<Void, Never>?
    /// The dot is read after the next successful sync: set at start, by a snapshot (which skips the events),
    /// by a `public_groups.changed` that came in the background, and by a read that failed.
    @ObservationIgnored var newPublicGroupsDue = false
    /// Bumped by each read of the dot and by each visit of the list: an answer that comes back after a newer
    /// read, or after a visit cleared the dot, is dropped.
    @ObservationIgnored var newPublicGroupsReads = 0

    public init(me: String, serverURL: URL, store: Store, api: APIClient, tokens: TokenStore,
                socket: SocketClient, connectivity: ConnectivityMonitor,
                networkUpdates: AsyncStream<Bool> = NetworkPath.updates(), readInterval: TimeInterval = 1,
                backgroundActivity: BackgroundActivity? = nil, legacySettings: LegacySettings = .none) {
        self.me = me
        self.serverURL = serverURL
        self.store = store
        generation = store.generation
        self.api = api
        self.tokens = tokens
        self.socket = socket
        self.networkUpdates = networkUpdates
        self.connectivity = connectivity
        realtime = RealtimeState(me: me)
        let uploads = UploadProgress()
        self.uploads = uploads
        let slash = SlashCommandState()
        self.slash = slash
        translations = PrivateTranslationState()
        let refusals = WriteRefusals()
        writeRefusals = refusals
        // The app's background task covers every outbox drain (a send just before locking the phone).
        let outbox = Outbox(api: api, store: store, onProgress: { clientId, fraction in
            Task { @MainActor in uploads.set(clientId, fraction) }
        }, backgroundActivity: backgroundActivity, onRejected: { item, error in
            Task { @MainActor in
                slash.refused(item, error)
                if error.code == "blocked" { refusals.refused(item.conversationId) }
            }
        })
        self.outbox = outbox
        syncEngine = SyncEngine(api: api, store: store, me: me, outbox: outbox, legacySettings: legacySettings)
        reads = ReadMarker(api: api, store: store, me: me, interval: readInterval)
    }

    public func start() {
        guard !started, !stopped else { return }
        started = true
        // The cached Bijoux count at once, before (or without) an answer from the server.
        refreshBijouBadge()
        newPublicGroupsDue = true
        let events = socket.events
        loops.append(Task { [weak self] in
            for await event in events {
                self?.handle(event)
            }
        })
        let paths = networkUpdates
        loops.append(Task { [weak self] in
            // NWPathMonitor repeats equal values: only a false → true transition counts.
            var wasOnline = true
            for await online in paths {
                if online && !wasOnline { self?.networkCameBack() }
                wasOnline = online
            }
        })
        loops.append(Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self else { return }
                connectivity.tick()
                realtime.expire()
            }
        })
        if !inBackground { socket.start() }
        let syncEngine = syncEngine
        let outbox = outbox
        Task { [weak self] in
            await outbox.setOnSent { conversationId in
                Task { @MainActor in self?.onSent(conversationId) }
            }
            await syncEngine.setOnIncoming { messages in
                Task { @MainActor in
                    self?.alert(for: messages)
                    self?.autoSave(messages)
                }
            }
            await syncEngine.setOnAiMemoryChanged { ids in
                Task { @MainActor in self?.aiMemoryChanged(ids) }
            }
            await syncEngine.setOnBijouChanged { ids in
                Task { @MainActor in
                    self?.bijouxChanged(ids)
                    await self?.refreshBijoux(ids: ids)
                }
            }
            await syncEngine.setOnBijouSuggestionsChanged { _ in
                Task { @MainActor in await self?.reloadSuggestions() }
            }
            await syncEngine.setOnPublicGroupsChanged {
                Task { @MainActor in self?.publicGroupsChanged() }
            }
            await syncEngine.setOnServerUpdated {
                Task { @MainActor in self?.onServerUpdated() }
            }
            await self?.syncNow()
            await self?.loadBijouxInBackground()
        }
    }

    func aiMemoryChanged(_ ids: [String]) {
        for id in ids { aiMemoryRevisions[id, default: 0] += 1 }
    }

    func bijouxChanged(_ ids: [String]) {
        for id in ids { bijouRevisions[id, default: 0] += 1 }
    }

    /// `public_groups.changed`: the dot is read again, at once unless the app is in the background (then by
    /// the sync of the next foreground).
    func publicGroupsChanged() {
        newPublicGroupsDue = true
        readNewPublicGroupsIfDue()
    }

    func readNewPublicGroupsIfDue() {
        guard newPublicGroupsDue, !inBackground, !stopped else { return }
        newPublicGroupsDue = false
        Task { await readNewPublicGroups() }
    }

    /// `GET /conversations/public`, then whether any group is new. A failure keeps the dot as it was and reads
    /// again after the next successful sync; a server older than public groups (404) never shows it.
    func readNewPublicGroups() async {
        newPublicGroupsDue = false
        newPublicGroupsReads += 1
        let read = newPublicGroupsReads
        do {
            let groups = try await api.publicConversations().conversations
            guard read == newPublicGroupsReads, !stopped else { return }
            hasNewPublicGroups = groups.contains(where: \.isNew)
        } catch let error as APIError where error.status == 404 {
            // Nothing to discover on that server.
        } catch {
            if read == newPublicGroupsReads { newPublicGroupsDue = true }
        }
    }

    private func alert(for messages: [MessageDTO]) {
        guard let onLocalAlerts, alertsArmed, !inBackground, !stopped else { return }
        let me = me
        guard let alerts = try? store.reader.read({ db -> [LocalAlert.Content] in
            // Never for someone I blocked (#3), like the server's pushes.
            let blocked = try Queries.blockedUserIds(db)
            return try Queries.localAlerts(db, for: messages.filter { !blocked.contains($0.authorId) }, me: me)
        }),
              !alerts.isEmpty else { return }
        onLocalAlerts(alerts)
    }

    /// Others' messages that arrived by the sync (never a snapshot, so never the history from before): the photos
    /// (and, on the Wi-Fi, the videos) my settings save (`Queries.autoSavePhotos`) go to `onAutoSavePhoto`, one at a
    /// time, each once. Background syncs (silent pushes) save too: an app left closed for a week saves what came
    /// meanwhile when it syncs.
    func autoSave(_ messages: [MessageDTO]) {
        guard let onAutoSavePhoto, !stopped else { return }
        let me = me
        // Read as the videos arrive: off the Wi-Fi, they are not saved, now or later.
        let unmetered = isNetworkUnmetered()
        guard let photos = try? store.reader.read({ db in
            try Queries.autoSavePhotos(db, among: messages, me: me, unmetered: unmetered)
        }) else { return }
        let new = photos.filter { !autoSaving.contains($0.mediaId) }
        guard !new.isEmpty else { return }
        autoSaving.formUnion(new.map(\.mediaId))
        // A logout while saving: the next account's store gets no mark.
        let generation = store.generation
        let previous = autoSaveQueue
        autoSaveQueue = Task { [weak self] in
            await previous?.value
            for photo in new {
                guard let self, !self.stopped else { return }
                // Saved meanwhile (by hand, or by an earlier pass of this queue): not twice.
                if (try? self.store.isSaved(mediaId: photo.mediaId)) == true {
                    self.autoSaving.remove(photo.mediaId)
                    continue
                }
                if await onAutoSavePhoto(photo), !self.stopped {
                    try? self.store.markSaved(mediaId: photo.mediaId, generation: generation)
                }
                self.autoSaving.remove(photo.mediaId)
            }
        }
    }

    /// A photo or file saved on this device (menu, viewer, swipe, « Médias, liens et fichiers »): « Déjà enregistrée »
    /// from now on. Not a profile photo.
    public func markSaved(mediaId: String) {
        guard !stopped else { return }
        try? store.markSaved(mediaId: mediaId, generation: generation)
    }

    public func stop() {
        guard !stopped else { return }
        stopped = true
        loops.forEach { $0.cancel() }
        loops.removeAll()
        socket.stop()
        let reads = reads
        Task { await reads.stop() }
    }

    /// The server treats a device silent for 40 s as offline for push: close the socket as soon
    /// as the app leaves the screen so pushes start at once.
    public func enterBackground() {
        inBackground = true
        guard started, !stopped else { return }
        socket.stop()
    }

    public func enterForeground() {
        inBackground = false
        guard started, !stopped else { return }
        socket.start()
        reofferOpenConversationRead()
        sendHeldReads()
        Task { await syncNow() }
    }

    /// The Mac: hold reads while the app is not frontmost (its window may stay visible and live);
    /// releasing sends what was seen meanwhile.
    public func holdReads(_ held: Bool) {
        guard held != readsHeld else { return }
        readsHeld = held
        guard !held, !inBackground, started, !stopped else { return }
        reofferOpenConversationRead()
        sendHeldReads()
    }

    /// Whether `markSeen` may send now: not in the background, reads not held.
    var mayMarkRead: Bool { !inBackground && !readsHeld }

    /// The reads `markSeen` held, including conversations no longer open.
    func sendHeldReads() {
        guard mayMarkRead else { return }
        let held = heldReads.compactMap { id in offeredReads[id].map { (id, $0) } }
        heldReads.removeAll()
        for (conversationId, seq) in held { sendRead(conversationId: conversationId, seq: seq) }
    }

    /// Hands a read to ReadMarker, with the « non lu » mark to clear if the screen asked for it.
    func sendRead(conversationId: String, seq: Int64) {
        let unmark = unmarkOnRead.remove(conversationId) != nil
        let reads = reads
        Task { await reads.markSeen(conversationId: conversationId, seq: seq, unmark: unmark) }
    }

    /// Skip the socket's backoff wait and pull what was missed.
    func networkCameBack() {
        guard !inBackground, !stopped else { return }
        socket.stop()
        socket.start()
        Task { await syncNow() }
    }

    func handle(_ event: SocketEvent) {
        realtime.handle(event)
        switch event {
        case .connected:
            alertsArmed = false
            connectivity.report(success: true)
            reofferOpenConversationRead()
            Task {
                await syncNow()
                await loadBijouxInBackground()
            }
        case .poke:
            alertsArmed = true
            Task { await syncNow() }
        case .disconnected:
            alertsArmed = false
            // A transport outcome, unless we closed it ourselves for the background.
            if !inBackground && !stopped { connectivity.report(success: false) }
        case .typing, .presence:
            break
        }
    }

    func socketSendTyping(_ conversationId: String) {
        socket.sendTyping(conversationId: conversationId)
    }

    func reofferOpenConversationRead() {
        guard mayMarkRead else { return }
        guard let conversationId = openConversationId, let seq = offeredReads[conversationId] else { return }
        sendRead(conversationId: conversationId, seq: seq)
    }

    /// Returns whether the sync succeeded.
    @discardableResult
    public func syncNow() async -> Bool {
        // A stopped session must not write into a store that may already hold the next account.
        guard !stopped else { return false }
        do {
            try await syncEngine.sync()
            completedSyncs += 1
            refreshBijouBadge()
            if !slash.settled { Task { await loadCommandsIfNeeded() } }
            if await syncEngine.takePublicGroupsStale() { newPublicGroupsDue = true }
            readNewPublicGroupsIfDue()
            onBadge(try store.totalUnread(me: me))
            onReadPositions(try store.readPositions(me: me))
            return true
        } catch let error as APIError where error.isUnauthorized {
            Log.sync.notice("sync unauthorized: session ends")
            onUnauthorized()
        } catch {
            // Transport failures reach the offline banner through the client hooks, and HTTP
            // errors say nothing about reachability; the next trigger retries.
            Log.sync.notice("sync failed: \(String(describing: error))")
        }
        return false
    }

    /// Silent or foreground push: sync, then the badge from the local store (Apple does not
    /// guarantee the badge of a silent push) and the read positions, up to which the app removes
    /// the notifications before it hands the push back. Never opens the socket.
    public func handleRemoteNotification() async -> (synced: Bool, badge: Int, positions: [String: ReadNotifications.Position]) {
        let synced = await syncNow()
        do {
            return (synced, try store.totalUnread(me: me), try store.readPositions(me: me))
        } catch {
            Log.push.error("badge not read after a push: \(String(describing: error))")
            return (synced, 0, [:])
        }
    }
}
