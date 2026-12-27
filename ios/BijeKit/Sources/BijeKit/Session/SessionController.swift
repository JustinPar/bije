import Foundation
import Observation

/// How a session builds its network clients. `.live` in the app, fakes in tests.
public struct SessionDependencies {
    public var makeAPI: @MainActor (_ baseURL: URL, _ tokens: TokenStore, _ hooks: APIHooks) -> APIClient
    public var makeSocket: @MainActor (_ webSocketURL: URL, _ tokens: TokenStore) -> SocketClient
    public var makeNetworkUpdates: @MainActor () -> AsyncStream<Bool>
    /// Set by the app (UIApplication background tasks); every LiveSession's Outbox uses it.
    public var backgroundActivity: BackgroundActivity?
    /// The settings this device kept before they moved to the server (`UserDefaults` in the app).
    public var legacySettings: LegacySettings
    /// The Bijoux's clock (`LiveSession.now`); UI tests pin it.
    public var now: @Sendable () -> Date = { Date() }

    public init(makeAPI: @escaping @MainActor (URL, TokenStore, APIHooks) -> APIClient,
                makeSocket: @escaping @MainActor (URL, TokenStore) -> SocketClient,
                makeNetworkUpdates: @escaping @MainActor () -> AsyncStream<Bool> = { NetworkPath.updates() },
                backgroundActivity: BackgroundActivity? = nil, legacySettings: LegacySettings = .none) {
        self.makeAPI = makeAPI
        self.makeSocket = makeSocket
        self.makeNetworkUpdates = makeNetworkUpdates
        self.backgroundActivity = backgroundActivity
        self.legacySettings = legacySettings
    }

    public static var live: SessionDependencies {
        SessionDependencies(
            makeAPI: { HTTPAPIClient(baseURL: $0, tokens: $1, session: .bijeNoCache, hooks: $2) },
            makeSocket: { WebSocketClient(url: $0, tokens: $1, session: .bijeNoCache) },
            legacySettings: .standard)
    }
}

/// Onboarding ⇄ logged in. Owns the token (Keychain) and the `LiveSession`.
@MainActor
@Observable
public final class SessionController {
    public enum Phase: Equatable, Sendable {
        case onboarding
        case active
    }

    public private(set) var phase: Phase = .onboarding
    public private(set) var live: LiveSession?

    /// Whether the app is in the foreground (ruling R3). The app sets it from
    /// `UIApplication.applicationState` before `restore()` and then on every scene phase change
    /// (`.active` → true, `.background` → false). A session started while false (launch by a
    /// silent push) keeps its socket closed; each change is forwarded to the live session.
    public var appIsActive = true {
        didSet {
            guard appIsActive != oldValue, let live else { return }
            if appIsActive { live.enterForeground() } else { live.enterBackground() }
        }
    }

    /// The Mac: reads held while the app is not frontmost (its window may stay visible and live).
    /// Forwarded to the live session, and applied to each new one.
    public var readsHeld = false {
        didSet {
            guard readsHeld != oldValue, let live else { return }
            live.holdReads(readsHeld)
        }
    }

    @ObservationIgnored let store: Store
    @ObservationIgnored let tokens: TokenStore
    @ObservationIgnored private let dependencies: SessionDependencies
    /// The app hooks push registration and the badge here.
    @ObservationIgnored public var onSessionStarted: @MainActor (LiveSession) -> Void = { _ in }
    @ObservationIgnored public var onSessionEnded: @MainActor () -> Void = {}

    public init(store: Store, tokens: TokenStore, dependencies: SessionDependencies) {
        self.store = store
        self.tokens = tokens
        self.dependencies = dependencies
    }

    /// The session's server, chosen at its login or registration. No server is built in (#5): nil on a fresh install.
    /// It outlives the session (`Store.wipeAll` keeps it), so after a logout it is the last server used, which the
    /// onboarding screen offers; an existing installation keeps the server it was using.
    public var serverURL: URL? {
        (try? store.meta(.serverURL)).flatMap(AppConfig.normalizedServerURL)
    }

    /// App launch: resume the stored session, if any, without any network round trip.
    public func restore() {
        guard live == nil, tokens.token() != nil, let me = try? store.meta(.meUserId) else { return }
        // Every session stores its server (`begin`); without one there is nothing to resume, and the orphan token goes.
        guard let serverURL else {
            Log.store.fault("a stored session without a server: token cleared, back to onboarding")
            tokens.clear()
            return
        }
        activate(me: me, serverURL: serverURL)
    }

    /// `serverURL` is the « Adresse du serveur » field, nil when empty; it is normalized (`AppConfig`, an unusable one
    /// throws `invalidServerURL`). The field is the only source of the server once filled: the screen fills it from a
    /// full invite link, and the person sees and may correct the address that receives the name and password (#5).
    /// An empty field falls back on the link's server; a bare code with an empty field throws `missingServerURL`.
    /// `acceptedTerms`: « J'accepte les conditions d'utilisation » was ticked (#3).
    public func register(serverURL: URL?, invite: String, displayName: String, password: String,
                         deviceName: String?, acceptedTerms: Bool = false) async throws {
        guard let code = InviteCode.parse(invite) else { throw OnboardingError.invalidInvite }
        let server = try Self.normalized(serverURL ?? InviteCode.serverURL(invite))
        // No hooks: a 401 here is a wrong answer to this form, never a dead session.
        let api = dependencies.makeAPI(server, tokens, APIHooks())
        let session = try await api.register(RegisterRequest(
            inviteCode: code, displayName: displayName.trimmingCharacters(in: .whitespacesAndNewlines),
            password: password, deviceName: deviceName, acceptedTerms: acceptedTerms ? true : nil))
        try begin(session, serverURL: server)
    }

    /// `serverURL` is the « Adresse du serveur » field, required (`missingServerURL` when nil).
    public func login(serverURL: URL?, displayName: String, password: String, deviceName: String?) async throws {
        let server = try Self.normalized(serverURL)
        let api = dependencies.makeAPI(server, tokens, APIHooks())
        let session = try await api.login(LoginRequest(
            displayName: displayName.trimmingCharacters(in: .whitespacesAndNewlines),
            password: password, deviceName: deviceName))
        try begin(session, serverURL: server)
    }

    public func logout() async {
        if let live { try? await live.api.logout() }
        endSession()
    }

    /// Deletes the account on the server (#86), then ends the session like a logout. A wrong
    /// password throws `APIError.http(401, "invalid_credentials")` and keeps the session.
    public func deleteAccount(password: String) async throws {
        guard let live else { return }
        // No hooks: the 401 of a wrong password is an answer to this form, never a dead session.
        let api = dependencies.makeAPI(live.serverURL, tokens, APIHooks())
        try await api.deleteAccount(password: password)
        endSession()
    }

    /// Logout, revoked device or any 401: token and local data go, back to onboarding.
    /// Idempotent.
    public func endSession() {
        guard phase == .active else { return }
        live?.stop()
        live = nil
        tokens.clear()
        do { try store.wipeAll() } catch {
            // The account's data stays on disk: the next session's snapshot replaces it.
            Log.store.fault("local data not wiped at the session's end: \(String(describing: error))")
        }
        VoiceAudio.clearCache()
        FileDownload.clearCache()
        try? FileManager.default.removeItem(at: StagedFile.defaultDirectory)
        phase = .onboarding
        onSessionEnded()
    }

    /// A session just opened that the account manager refuses (I already have that account, or 8 accounts): logged
    /// out on the server, its token and data go, and nobody is told (`onSessionEnded` is not called).
    public func discard() async {
        guard phase == .active else { return }
        if let live { try? await live.api.logout() }
        live?.stop()
        live = nil
        tokens.clear()
        try? store.wipeAll()
        phase = .onboarding
    }

    /// The HTTP client saw a 401 for a request sent with `token`. A late answer to a request of
    /// an ended session (another token, or none now) is ignored.
    func handleUnauthorized(token: String) {
        guard phase == .active, let current = tokens.token(), current == token else { return }
        endSession()
    }

    private static func normalized(_ serverURL: URL?) throws -> URL {
        guard let serverURL else { throw OnboardingError.missingServerURL }
        guard let url = AppConfig.normalizedServerURL(serverURL.absoluteString) else {
            throw OnboardingError.invalidServerURL
        }
        return url
    }

    private func begin(_ session: SessionResponse, serverURL: URL) throws {
        try store.wipeAll()   // never mix two accounts' caches
        try tokens.save(session.token)
        try store.setMeta(.serverURL, serverURL.absoluteString)
        try store.setMeta(.meUserId, session.user.id)
        try store.setMeta(.deviceId, session.deviceId)
        try store.save(users: [session.user])
        activate(me: session.user.id, serverURL: serverURL)
    }

    private func activate(me: String, serverURL: URL) {
        let connectivity = ConnectivityMonitor()
        let hooks = APIHooks(
            onNetworkResult: { success in Task { @MainActor in connectivity.report(success: success) } },
            onUnauthorized: { [weak self] token in Task { @MainActor in self?.handleUnauthorized(token: token) } })
        let api = dependencies.makeAPI(serverURL, tokens, hooks)
        let socket = dependencies.makeSocket(AppConfig.webSocketURL(for: serverURL), tokens)
        let live = LiveSession(me: me, serverURL: serverURL, store: store, api: api, tokens: tokens,
                               socket: socket, connectivity: connectivity,
                               networkUpdates: dependencies.makeNetworkUpdates(),
                               backgroundActivity: dependencies.backgroundActivity,
                               legacySettings: dependencies.legacySettings)
        // Only the current session may end the session: a stopped one finishing a request late is ignored.
        live.onUnauthorized = { [weak self, weak live] in
            guard let self, let live, self.live === live else { return }
            self.endSession()
        }
        live.now = dependencies.now
        if !appIsActive { live.enterBackground() }   // before start(): the socket never opens
        if readsHeld { live.holdReads(true) }
        self.live = live
        phase = .active
        live.start()
        onSessionStarted(live)
    }
}
