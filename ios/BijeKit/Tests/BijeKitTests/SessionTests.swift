import GRDB
import XCTest
@testable import BijeKit

/// Builds the fakes a SessionController asks for, and records what it asked.
@MainActor
final class SessionDependencyRecorder {
    let api = FakeAPIClient()
    private(set) var sockets: [FakeSocketClient] = []
    private(set) var hooks: [APIHooks] = []
    private(set) var apiURLs: [URL] = []
    private(set) var socketURLs: [URL] = []

    /// The socket of the latest session.
    var socket: FakeSocketClient? { sockets.last }

    var dependencies: SessionDependencies {
        SessionDependencies(
            makeAPI: { [unowned self] url, _, hooks in
                apiURLs.append(url)
                self.hooks.append(hooks)
                return api
            },
            makeSocket: { [unowned self] url, _ in
                socketURLs.append(url)
                let socket = FakeSocketClient()
                sockets.append(socket)
                return socket
            },
            makeNetworkUpdates: { AsyncStream { _ in } })
    }
}

@MainActor
final class SessionControllerTests: XCTestCase {
    private let tokenA = String(repeating: "a", count: 64)
    private let tokenB = String(repeating: "b", count: 64)
    private var store: Store!
    private var tokens: InMemoryTokenStore!
    private var deps: SessionDependencyRecorder!
    private var api: FakeAPIClient { deps.api }
    private var controller: SessionController!

    override func setUp() async throws {
        store = try Store.inMemory()
        tokens = InMemoryTokenStore()
        deps = SessionDependencyRecorder()
        controller = SessionController(store: store, tokens: tokens, dependencies: deps.dependencies)
        api.sessionResult = .success(SessionResponse(token: tokenA, user: Make.user(Make.me, "Moi"), deviceId: "dev1"))
    }

    private func registerDefault() async throws {
        try await controller.register(serverURL: URL(string: "http://localhost:8080")!, invite: "9f86d081884c7d65",
                                      displayName: "Moi", password: "12345678", deviceName: nil)
    }

    func testRegisterWithAFullLinkStoresTokenAndMetaAndStartsTheSession() async throws {
        try await controller.register(serverURL: URL(string: "https://bije.example.org")!,
                                      invite: "https://bije.example.org/invite/9f86d081884c7d65",
                                      displayName: "  Moi ", password: "12345678", deviceName: "iPhone")
        XCTAssertEqual(api.registerRequests.first?.inviteCode, "9f86d081884c7d65")
        XCTAssertEqual(api.registerRequests.first?.displayName, "Moi")
        XCTAssertEqual(controller.phase, .active)
        XCTAssertEqual(tokens.token(), tokenA)
        XCTAssertEqual(try store.meta(.meUserId), Make.me)
        XCTAssertEqual(try store.meta(.deviceId), "dev1")
        XCTAssertEqual(controller.serverURL?.absoluteString, "https://bije.example.org")
        XCTAssertEqual(deps.socket?.log.first, "start")
        await waitUntil("initial sync") { self.api.syncSinces == [0] }
    }

    func testTheServerFieldIsNormalized() async throws {
        try await controller.register(serverURL: URL(string: "HTTPS://Bije.Example.ORG/")!, invite: "9f86d081884c7d65",
                                      displayName: "Moi", password: "12345678", deviceName: nil)
        XCTAssertEqual(try store.meta(.serverURL), "https://bije.example.org")
        XCTAssertEqual(controller.serverURL?.absoluteString, "https://bije.example.org")
        XCTAssertEqual(controller.live?.serverURL.absoluteString, "https://bije.example.org")
        XCTAssertEqual(deps.apiURLs.map(\.absoluteString), ["https://bije.example.org", "https://bije.example.org"])
        XCTAssertEqual(deps.socketURLs.map(\.absoluteString), ["wss://bije.example.org/ws"])
    }

    func testUnusableServerFieldNeverReachesTheServer() async {
        do {
            try await controller.login(serverURL: URL(string: "ftp://bije.example.org")!, displayName: "Moi",
                                       password: "12345678", deviceName: nil)
            XCTFail("expected invalidServerURL")
        } catch {
            XCTAssertEqual(error as? OnboardingError, .invalidServerURL)
        }
        XCTAssertTrue(api.calls.isEmpty)
        XCTAssertEqual(controller.phase, .onboarding)
    }

    func testBadInviteNeverReachesTheServer() async {
        do {
            try await controller.register(serverURL: URL(string: "https://bije.example.org")!, invite: "pas un code",
                                          displayName: "Moi",
                                          password: "12345678", deviceName: nil)
            XCTFail("expected invalidInvite")
        } catch {
            XCTAssertEqual(error as? OnboardingError, .invalidInvite)
        }
        XCTAssertTrue(api.calls.isEmpty)
        XCTAssertEqual(controller.phase, .onboarding)
    }

    func testRestoreResumesWithoutNetwork() throws {
        try tokens.save("tok")
        try store.setMeta(.meUserId, Make.me)
        try store.setMeta(.serverURL, "https://bije.example.org")
        controller.restore()
        XCTAssertEqual(controller.phase, .active)
        XCTAssertEqual(controller.live?.me, Make.me)
        XCTAssertEqual(controller.live?.serverURL.absoluteString, "https://bije.example.org")
        XCTAssertFalse(api.calls.contains { $0 == "login" || $0 == "register" })
    }

    /// No server is built in (#5): without a stored one there is nothing to resume, and the orphan token goes.
    func testRestoreWithoutAStoredServerStaysOnOnboarding() throws {
        try tokens.save("tok")
        try store.setMeta(.meUserId, Make.me)
        controller.restore()
        XCTAssertEqual(controller.phase, .onboarding)
        XCTAssertNil(controller.live)
        XCTAssertNil(tokens.token())
        XCTAssertTrue(api.calls.isEmpty)
    }

    func testAFreshInstallKnowsNoServer() {
        XCTAssertNil(controller.serverURL)
    }

    /// An empty field falls back on the invite link's server.
    func testRegisterWithAFullLinkAndAnEmptyFieldUsesTheLinksServer() async throws {
        try await controller.register(serverURL: nil, invite: "Rejoins-moi : http://localhost:8080/invite/9f86d081884c7d65",
                                      displayName: "Moi", password: "12345678", deviceName: nil)
        XCTAssertEqual(controller.serverURL?.absoluteString, "http://localhost:8080")
        XCTAssertEqual(deps.apiURLs.last?.absoluteString, "http://localhost:8080")
    }

    /// The field wins over the link (#5): the screen fills it from the link, and the person sees and may correct the
    /// address that receives the name and password.
    func testTheServerFieldWinsOverTheInviteLink() async throws {
        try await controller.register(serverURL: URL(string: "https://corrige.example.org")!,
                                      invite: "bije.example.org/invite/9f86d081884c7d65",
                                      displayName: "Moi", password: "12345678", deviceName: nil)
        XCTAssertEqual(controller.serverURL?.absoluteString, "https://corrige.example.org")
        XCTAssertEqual(deps.apiURLs.first?.absoluteString, "https://corrige.example.org")
        XCTAssertFalse(deps.apiURLs.contains { $0.host == "bije.example.org" })
    }

    /// A field that is filled but unusable is refused, never replaced by the link's server.
    func testAnUnusableFieldIsRefusedEvenWithAFullLink() async {
        do {
            try await controller.register(serverURL: URL(string: "https://a.b@evil.example")!,
                                          invite: "https://bije.example.org/invite/9f86d081884c7d65",
                                          displayName: "Moi", password: "12345678", deviceName: nil)
            XCTFail("expected invalidServerURL")
        } catch {
            XCTAssertEqual(error as? OnboardingError, .invalidServerURL)
        }
        XCTAssertTrue(api.calls.isEmpty)
    }

    func testBareCodeWithoutAServerNeverReachesTheServer() async {
        do {
            try await controller.register(serverURL: nil, invite: "9f86d081884c7d65", displayName: "Moi",
                                          password: "12345678", deviceName: nil)
            XCTFail("expected missingServerURL")
        } catch {
            XCTAssertEqual(error as? OnboardingError, .missingServerURL)
        }
        XCTAssertTrue(api.calls.isEmpty)
        XCTAssertEqual(controller.phase, .onboarding)
    }

    func testLoginWithoutAServerNeverReachesTheServer() async {
        do {
            try await controller.login(serverURL: nil, displayName: "Moi", password: "12345678", deviceName: nil)
            XCTFail("expected missingServerURL")
        } catch {
            XCTAssertEqual(error as? OnboardingError, .missingServerURL)
        }
        XCTAssertTrue(api.calls.isEmpty)
    }

    /// After a logout the app offers the last server used; the account's data is gone.
    func testTheLastServerOutlivesTheSession() async throws {
        try await controller.login(serverURL: URL(string: "bije.example.org")!, displayName: "Moi",
                                   password: "12345678", deviceName: nil)
        await controller.logout()
        XCTAssertEqual(controller.phase, .onboarding)
        XCTAssertNil(try store.meta(.meUserId))
        XCTAssertEqual(controller.serverURL?.absoluteString, "https://bije.example.org")
    }

    /// Ruling R3: a launch into the background by a silent push syncs but never opens the socket.
    func testBackgroundLaunchKeepsTheSocketClosedUntilTheAppIsActive() async throws {
        try tokens.save("tok")
        try store.setMeta(.meUserId, Make.me)
        try store.setMeta(.serverURL, "https://bije.example.org")
        controller.appIsActive = false
        controller.restore()
        let socket = try XCTUnwrap(deps.socket)
        await waitUntil("launch sync") { self.api.syncSinces.count == 1 }
        XCTAssertFalse(socket.log.contains("start"))
        controller.appIsActive = true
        XCTAssertEqual(socket.log, ["start"])
        await waitUntil("foreground sync") { self.api.syncSinces.count == 2 }
        controller.appIsActive = false
        XCTAssertEqual(socket.log, ["start", "stop"])
    }

    /// Review Focus 3: the device was revoked from another phone; the next sync gets 401.
    func testRevokedTokenSendsBackToOnboardingAndWipesEverything() async throws {
        try await registerDefault()
        let live = try XCTUnwrap(controller.live)
        let socket = try XCTUnwrap(deps.socket)
        await waitUntil("initial sync") { self.api.syncSinces.count == 1 }
        try store.applySnapshot(Make.snapshot(messages: [Make.message("m1", in: "g", seq: 1)]), cursor: 3)
        api.syncResults = [.failure(APIError.http(status: 401, code: "invalid_credentials", message: "invalid or missing token"))]
        await live.syncNow()
        XCTAssertEqual(controller.phase, .onboarding)
        XCTAssertNil(controller.live)
        XCTAssertNil(tokens.token())
        XCTAssertNil(try store.meta(.meUserId))
        let remaining = try await store.reader.read { db in try MessageRecord.fetchCount(db) }
        XCTAssertEqual(remaining, 0)
        XCTAssertTrue(socket.log.contains("stop"))
    }

    /// The HTTP client's hook: a 401 for the current token ends the session, exactly once.
    func testUnauthorizedHookForTheCurrentTokenEndsTheSessionOnce() async throws {
        try await registerDefault()
        var ended = 0
        controller.onSessionEnded = { ended += 1 }
        let hooks = try XCTUnwrap(deps.hooks.last)
        hooks.onUnauthorized(tokenA)
        hooks.onUnauthorized(tokenA)
        await waitUntil("session ended") { self.controller.phase == .onboarding }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(ended, 1)
        XCTAssertNil(tokens.token())
        controller.endSession()
        XCTAssertEqual(ended, 1, "endSession is idempotent")
    }

    func testUnauthorizedHookForAnotherTokenIsIgnored() async throws {
        try await registerDefault()
        deps.hooks.last?.onUnauthorized("stale")
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(controller.phase, .active)
        XCTAssertEqual(tokens.token(), tokenA)
    }

    /// A request of the previous session answering 401 after a new login must not end the new one.
    func testLate401FromAnEndedSessionLeavesTheNewSessionAlone() async throws {
        try await registerDefault()
        let first = try XCTUnwrap(controller.live)
        let firstHooks = try XCTUnwrap(deps.hooks.last)
        await controller.logout()
        api.sessionResult = .success(SessionResponse(token: tokenB, user: Make.user(Make.me, "Moi"), deviceId: "dev2"))
        try await registerDefault()
        let second = try XCTUnwrap(controller.live)

        firstHooks.onUnauthorized(tokenA)   // the HTTP client's hook of the old session
        first.onUnauthorized()              // the old LiveSession's own 401 path
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(controller.phase, .active)
        XCTAssertTrue(controller.live === second)
        XCTAssertEqual(tokens.token(), tokenB)
    }

    /// A 401 to login or register is a wrong password or name, not a dead session: nothing is wiped.
    func testLoginRejectedWith401NeverWipes() async throws {
        try store.setMeta(.serverURL, "https://bije.example.org")
        try store.save(users: [Make.user("tom", "Tom")])
        var ended = false
        controller.onSessionEnded = { ended = true }
        let rejected = APIError.http(status: 401, code: "invalid_credentials", message: "")
        api.sessionResult = .failure(rejected)
        do {
            try await controller.login(serverURL: controller.serverURL, displayName: "Moi", password: "12345678",
                                       deviceName: nil)
            XCTFail("expected invalid_credentials")
        } catch {
            XCTAssertEqual(error as? APIError, rejected)
        }
        deps.hooks.last?.onUnauthorized("anything")   // the login client's hooks do nothing
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(controller.phase, .onboarding)
        XCTAssertFalse(ended)
        XCTAssertEqual(try store.meta(.serverURL), "https://bije.example.org")
        let users = try await store.reader.read { db in try UserRecord.fetchCount(db) }
        XCTAssertEqual(users, 1)
    }

    func testDeleteAccountEndsTheSession() async throws {
        try await registerDefault()
        try await controller.deleteAccount(password: "12345678")
        XCTAssertEqual(api.deletePasswords, ["12345678"])
        XCTAssertEqual(controller.phase, .onboarding)
        XCTAssertNil(tokens.token())
    }

    func testAWrongPasswordKeepsTheSession() async throws {
        try await registerDefault()
        api.voidResult = .failure(APIError.http(status: 401, code: "invalid_credentials", message: "invalid password"))
        do {
            try await controller.deleteAccount(password: "nope")
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual((error as? APIError)?.code, "invalid_credentials")
        }
        XCTAssertEqual(controller.phase, .active)
        XCTAssertEqual(tokens.token(), tokenA)
    }

    func testLogoutCallsServerThenWipes() async throws {
        try await registerDefault()
        var ended = false
        controller.onSessionEnded = { ended = true }
        await controller.logout()
        XCTAssertTrue(api.calls.contains("logout"))
        XCTAssertEqual(controller.phase, .onboarding)
        XCTAssertNil(tokens.token())
        XCTAssertTrue(ended)
    }
}

@MainActor
final class LiveSessionTests: XCTestCase {
    private var store: Store!
    private var api: FakeAPIClient!
    private var socket: FakeSocketClient!
    private var live: LiveSession!
    private var network: AsyncStream<Bool>.Continuation!

    override func setUp() async throws {
        store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(lastSeq: 12, myLastRead: 0), cursor: 5)
        api = FakeAPIClient()
        socket = FakeSocketClient()
        live = makeLive()
    }

    override func tearDown() async throws {
        live.stop()
    }

    private func makeLive(readInterval: TimeInterval = 1) -> LiveSession {
        let (paths, network) = AsyncStream.makeStream(of: Bool.self)
        self.network = network
        return LiveSession(me: Make.me, serverURL: URL(string: "http://localhost:8080")!, store: store, api: api,
                           tokens: InMemoryTokenStore("tok"), socket: socket, connectivity: ConnectivityMonitor(),
                           networkUpdates: paths, readInterval: readInterval)
    }

    func testPokeAndReconnectTriggerSync() async throws {
        live.start()
        await waitUntil("start sync") { self.api.syncSinces.count == 1 }
        socket.emit(.poke)
        await waitUntil("poke sync") { self.api.syncSinces.count == 2 }
        socket.emit(.connected)
        await waitUntil("reconnect sync") { self.api.syncSinces.count == 3 }
    }

    /// NWPathMonitor repeats values: only a real offline → online transition reconnects.
    func testNetworkComingBackReconnectsAndSyncsOnceDespiteRepeatedValues() async throws {
        live.start()
        await waitUntil("start sync") { self.api.syncSinces.count == 1 }
        network.yield(true)    // initial state: nothing to do
        network.yield(true)
        network.yield(false)
        network.yield(false)
        network.yield(true)
        network.yield(true)
        await waitUntil("sync after the network came back") { self.api.syncSinces.count == 2 }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(api.syncSinces.count, 2)
        XCTAssertEqual(socket.log, ["start", "stop", "start"])
    }

    func testBackgroundClosesSocketAndForegroundReopensAndSyncs() async {
        live.start()
        await waitUntil("start sync") { self.api.syncSinces.count == 1 }
        live.enterBackground()
        XCTAssertEqual(socket.log.last, "stop")
        live.enterForeground()
        XCTAssertEqual(socket.log.last, "start")
        await waitUntil("foreground sync") { self.api.syncSinces.count == 2 }
    }

    /// Ruling R3 at the LiveSession level: started in the background, the socket waits for the foreground.
    func testStartedInTheBackgroundOpensTheSocketOnlyOnForeground() async throws {
        live.enterBackground()
        live.start()
        await waitUntil("start sync") { self.api.syncSinces.count == 1 }
        network.yield(false)
        network.yield(true)    // network back while in background: no socket either
        _ = await live.handleRemoteNotification()
        XCTAssertEqual(socket.log, [])
        live.enterForeground()
        XCTAssertEqual(socket.log, ["start"])
    }

    func testPushSyncsThenReturnsBadgeFromStore() async {
        api.syncResults = [.success(SyncResponse(events: [
            Make.event(6, .readUpdated(ReadPayload(conversationId: "g", userId: Make.me, seq: 9)), conversation: "g"),
        ], cursor: 6))]
        var badges: [Int] = []
        var reads: [[String: ReadNotifications.Position]] = []
        live.onBadge = { badges.append($0) }
        live.onReadPositions = { reads.append($0) }
        let outcome = await live.handleRemoteNotification()
        XCTAssertTrue(outcome.synced)
        XCTAssertEqual(outcome.badge, 3)
        XCTAssertEqual(badges, [3])
        XCTAssertEqual(outcome.positions["g"]?.lastReadSeq, 9, "read on another device")
        XCTAssertEqual(outcome.positions, try live.store.readPositions(me: Make.me))
        XCTAssertEqual(reads, [outcome.positions])
        XCTAssertEqual(live.completedSyncs, 1)
    }

    func testPushReportsAFailedSyncWithTheStoreBadge() async {
        api.syncResults = [.failure(APIError.transport(.notConnectedToInternet))]
        let outcome = await live.handleRemoteNotification()
        XCTAssertFalse(outcome.synced)
        XCTAssertEqual(outcome.badge, try live.store.totalUnread(me: Make.me))
        XCTAssertEqual(live.completedSyncs, 0)
    }

    func testSendTextQueuesAndFlushes() async throws {
        api.sendHandler = { conversationId, request in
            Make.message("s1", in: conversationId, seq: 13, author: Make.me, body: request.body ?? "", clientId: request.clientId)
        }
        live.sendText("  Salut  ", in: "g", replyTo: nil)
        live.sendText("   ", in: "g", replyTo: nil)
        await waitUntil("sent") { self.api.sentRequests.count == 1 }
        XCTAssertEqual(api.sentRequests.first?.body, "Salut")
    }

    /// The iPhone offers in its share sheet the conversations I write to.
    func testAnAcceptedSendIsReportedToTheApp() async throws {
        api.sendHandler = { conversationId, request in
            Make.message("s1", in: conversationId, seq: 13, author: Make.me, body: request.body ?? "", clientId: request.clientId)
        }
        var sent: [String] = []
        live.onSent = { sent.append($0) }
        live.start()
        await waitUntil("start sync") { self.api.syncSinces.count == 1 }
        live.sendText("Salut", in: "g", replyTo: nil)
        await waitUntil("reported") { sent == ["g"] }
    }

    /// One Outbox app-wide: the flush after a send and the flush inside a sync coalesce, so a slow
    /// send is never started twice.
    func testSendAndSyncShareTheOutboxSoNothingIsSentTwice() async throws {
        api.sendHandler = { conversationId, request in
            Thread.sleep(forTimeInterval: 0.2)
            return Make.message("s1", in: conversationId, seq: 13, author: Make.me, body: request.body ?? "",
                                clientId: request.clientId)
        }
        live.sendText("Salut", in: "g", replyTo: nil)
        await live.syncNow()
        try await waitUntil("acknowledged") { try self.store.nextPendingOutboxItem() == nil }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(api.sentRequests.count, 1)
    }

    /// F4: the flush after a send runs inside the app's background activity.
    func testSendFlushRunsInsideTheBackgroundActivity() async throws {
        let log = ActivityLog()
        live.stop()
        live = LiveSession(me: Make.me, serverURL: URL(string: "http://localhost:8080")!, store: store, api: api,
                           tokens: InMemoryTokenStore("tok"), socket: socket, connectivity: ConnectivityMonitor(),
                           networkUpdates: AsyncStream { _ in }, backgroundActivity: log)
        api.sendHandler = { conversationId, request in
            log.append("send")
            return Make.message("s1", in: conversationId, seq: 13, author: Make.me, body: request.body ?? "",
                                clientId: request.clientId)
        }
        live.sendText("Salut", in: "g", replyTo: nil)
        await waitUntil("activity ended") { log.entries.last == "end" }
        XCTAssertEqual(log.entries, ["begin", "send", "end"])
    }

    func testSummaryOutcomes() async {
        api.summaryResult = .failure(APIError.http(status: 400, code: "bad_request", message: "nothing to summarize"))
        var outcome = await live.summarize(conversationId: "g")
        XCTAssertEqual(outcome, .nothingToSummarize)
        api.summaryResult = .failure(APIError.http(status: 503, code: "ai_unavailable", message: ""))
        outcome = await live.summarize(conversationId: "g")
        XCTAssertEqual(outcome, .aiOffline)
        api.summaryResult = .failure(APIError.http(status: 504, code: "ai_timeout", message: ""))
        outcome = await live.summarize(conversationId: "g")
        XCTAssertEqual(outcome, .timedOut)
        api.summaryResult = .failure(APIError.transport(.timedOut))
        outcome = await live.summarize(conversationId: "g")
        XCTAssertEqual(outcome, .timedOut)
        let response = SummaryResponse(summary: "Rien de grave.", fromSeq: 1, toSeq: 12, model: "m", unreadCount: 12)
        api.summaryResult = .success(response)
        outcome = await live.summarize(conversationId: "g")
        XCTAssertEqual(outcome, .summary(response))
    }

    func testRevokingThisDeviceEndsTheSession() async throws {
        var ended = false
        live.onUnauthorized = { ended = true }
        let other = try Fixture.decode(DevicesResponse.self, "devices").devices
        try await live.revoke(device: other[1])
        XCTAssertFalse(ended)
        try await live.revoke(device: other[0])
        XCTAssertTrue(ended)
    }

    func testTypingFramesAreThrottled() {
        live.userIsTyping(in: "g")
        live.userIsTyping(in: "g")
        XCTAssertEqual(socket.log.filter { $0.hasPrefix("typing") }, ["typing:g"])
    }

    /// Task 10 wiring: while started, the offline rule and typing expiry are re-evaluated every second;
    /// a socket (re)connect is a transport success.
    func testClockDrivesOfflineBannerAndTypingExpiry() async throws {
        live.start()
        live.connectivity.report(success: false, at: Date().addingTimeInterval(-10))
        live.realtime.handle(.typing(conversationId: "g", userId: "tom"), now: Date().addingTimeInterval(-10))
        XCTAssertFalse(live.connectivity.isOffline)
        XCTAssertFalse(live.realtime.typing.isEmpty)
        await waitUntil(timeout: 3, "ticked") { self.live.connectivity.isOffline && self.live.realtime.typing.isEmpty }
        socket.emit(.connected)
        await waitUntil("back online") { !self.live.connectivity.isOffline }
    }

    /// Task 10 wiring: ReadMarker does not retry a failed PUT /read, so the open conversation's
    /// offered position is re-offered on foreground and on socket (re)connect.
    func testFailedReadIsReofferedOnForegroundAndReconnect() async throws {
        live = makeLive(readInterval: 0.05)
        var failuresLeft = 2
        api.readHandler = { _, seq in
            if failuresLeft > 0 {
                failuresLeft -= 1
                throw APIError.transport(.networkConnectionLost)
            }
            return seq
        }
        live.start()
        live.openConversationId = "g"
        live.markSeen(conversationId: "g", seq: 12)
        await waitUntil("first attempt") { self.api.reads.count == 1 }
        live.enterForeground()
        await waitUntil("re-offered on foreground") { self.api.reads.count == 2 }
        socket.emit(.connected)
        await waitUntil("re-offered on reconnect") { self.api.reads.count == 3 }
        XCTAssertEqual(api.reads.map(\.1), [12, 12, 12])
        await waitUntil("stored") { (try? self.store.lastReadSeq(conversationId: "g", userId: Make.me)) == 12 }
    }

    /// The Mac: a window behind another app is « in the background »; what arrives there is not read.
    func testReadSeenInTheBackgroundIsSentOnlyBackInTheForeground() async throws {
        live.start()
        live.openConversationId = "g"
        live.enterBackground()
        live.markSeen(conversationId: "g", seq: 12)
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertTrue(api.reads.isEmpty, "a window in the background must not mark messages read")
        live.enterForeground()
        await waitUntil("sent back in the foreground") { self.api.reads.count == 1 }
        XCTAssertEqual(api.reads.map(\.1), [12])
    }

    /// A conversation left while in the background (a notification opens another one) still gets
    /// its read back in the foreground, not only the conversation open at that moment.
    func testReadsSeenInTheBackgroundAreAllSentBackInTheForeground() async throws {
        live.start()
        live.enterBackground()
        live.openConversationId = "a"
        live.markSeen(conversationId: "a", seq: 7)
        live.openConversationId = "g"
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(api.reads.isEmpty)
        live.enterForeground()
        await waitUntil("the left conversation is read too") { self.api.reads.contains { $0.0 == "a" && $0.1 == 7 } }
    }

    /// The Mac's window visible behind another app: live (socket open), but nothing is read until
    /// the app is frontmost again, not even on a socket reconnect.
    func testHeldReadsWaitUntilReleasedEvenWithTheSocketOpen() async throws {
        live.start()
        live.openConversationId = "g"
        live.holdReads(true)
        live.markSeen(conversationId: "g", seq: 12)
        socket.emit(.connected)
        await waitUntil("reconnect sync") { self.api.syncSinces.count >= 2 }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(api.reads.isEmpty, "held reads are not sent while the app is not frontmost")
        live.holdReads(false)
        await waitUntil("released") { self.api.reads.count == 1 }
        XCTAssertEqual(api.reads.map(\.1), [12])
    }

    /// « Non lu » / « Lu » from the list: the server is asked, the store follows at once.
    func testMarkUnreadThenReadFromTheList() async throws {
        let isMarked = {
            try self.store.reader.read { db in
                try Bool.fetchOne(db, sql: "SELECT markedUnread FROM members WHERE conversationId = 'g' AND userId = ?",
                                  arguments: [Make.me])
            }
        }
        try await live.markUnread(conversationId: "g")
        XCTAssertTrue(api.calls.contains("unread:g"))
        XCTAssertEqual(try isMarked(), true)
        try await live.markAllRead(conversationId: "g")
        XCTAssertEqual(api.reads.map(\.1), [12], "everything, up to the conversation's last seq")
        XCTAssertEqual(try isMarked(), false)
        XCTAssertEqual(try store.lastReadSeq(conversationId: "g", userId: Make.me), 12)
    }

    /// The Mac: a marked conversation opened behind another app is unmarked once frontmost, not before.
    func testUnmarkIsHeldWithTheRead() async throws {
        try store.applySnapshot(Make.snapshot(lastSeq: 12, myLastRead: 12), cursor: 6)
        try store.setMarkedUnread(conversationId: "g", userId: Make.me)
        live.start()
        live.openConversationId = "g"
        live.holdReads(true)
        live.markSeen(conversationId: "g", seq: 12, unmark: true)
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertTrue(api.reads.isEmpty)
        live.holdReads(false)
        await waitUntil("sent once frontmost") { self.api.reads.count == 1 }
        XCTAssertEqual(api.reads.map(\.1), [12], "nothing new to read: sent for the mark")
    }

    func testClosedConversationIsNotReoffered() async throws {
        api.readHandler = { _, _ in throw APIError.transport(.networkConnectionLost) }
        live.start()
        live.markSeen(conversationId: "g", seq: 12)
        await waitUntil("first attempt") { self.api.reads.count == 1 }
        socket.emit(.connected)
        await waitUntil("reconnect sync") { self.api.syncSinces.count == 2 }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(api.reads.count, 1)
    }

    /// Task 10 wiring: stopping the session (logout, session change) cancels scheduled read sends.
    func testStopCancelsPendingReadSends() async throws {
        live = makeLive(readInterval: 0.2)
        live.start()
        live.markSeen(conversationId: "g", seq: 5)
        await waitUntil("immediate send") { self.api.reads.count == 1 }
        live.markSeen(conversationId: "g", seq: 6)   // within the interval: scheduled
        try await Task.sleep(for: .milliseconds(20))
        live.stop()
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(api.reads.map(\.1), [5])
    }

    func testStoppedSessionNoLongerSyncs() async {
        live.stop()
        await live.syncNow()
        XCTAssertTrue(api.syncSinces.isEmpty)
    }
}
