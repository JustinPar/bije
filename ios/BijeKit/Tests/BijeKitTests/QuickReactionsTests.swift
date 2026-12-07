import GRDB
import XCTest
@testable import BijeKit

/// The four levels of the long-press emoji row: my list for the conversation, the group admin's,
/// my general list, the built-in emojis. A reset removes one level.
@MainActor
final class QuickReactionsTests: XCTestCase {
    private let mineHere = ["🔥", "🎉"]
    private let group = ["👏", "🙌"]
    private let mine = ["😍"]

    // MARK: Resolution

    func testTheMostSpecificLevelWins() {
        let all = QuickReactions.Levels(mineInConversation: mineHere, group: group, mine: mine)
        XCTAssertEqual(QuickReactions.resolve(all), .init(emojis: mineHere, source: .mineInConversation))
        XCTAssertEqual(QuickReactions.resolve(.init(group: group, mine: mine)), .init(emojis: group, source: .group))
        XCTAssertEqual(QuickReactions.resolve(.init(mine: mine)), .init(emojis: mine, source: .mine))
        XCTAssertEqual(QuickReactions.resolve(.init()), .init(emojis: QuickReactions.builtIn, source: .builtIn))
    }

    func testAnEmptyListIsTreatedAsAbsent() {
        XCTAssertEqual(QuickReactions.resolve(.init(mineInConversation: [], group: [], mine: mine)).source, .mine)
        XCTAssertEqual(QuickReactions.resolve(.init(mine: [])).source, .builtIn)
    }

    func testTheBuiltInListIsTheOneTheMenuAlwaysHad() {
        XCTAssertEqual(QuickReactions.builtIn, ["👍", "❤️", "😂", "😮", "😢", "🙏"])
        XCTAssertLessThanOrEqual(QuickReactions.builtIn.count, QuickReactions.maxCount)
    }

    // MARK: Reset

    /// Resetting level after level walks down: mine here → the group's → my general list → built-in.
    func testResettingOneLevelAtATimeWalksDownToTheBuiltInList() {
        var levels = QuickReactions.Levels(mineInConversation: mineHere, group: group, mine: mine)
        var walked: [QuickReactions.Source] = [QuickReactions.resolve(levels).source]

        levels.mineInConversation = nil     // reset my list for the conversation
        walked.append(QuickReactions.resolve(levels).source)
        levels.group = nil                  // an admin resets the group's list
        walked.append(QuickReactions.resolve(levels).source)
        levels.mine = nil                   // reset my general list
        walked.append(QuickReactions.resolve(levels).source)

        XCTAssertEqual(walked, [.mineInConversation, .group, .mine, .builtIn])
    }

    func testAResetSkipsLevelsThatAreAbsent() {
        // No group list: resetting mine-here goes straight to my general list.
        let state = QuickReactions.editState(scope: .mineIn(conversationId: "g"),
                                             levels: .init(mineInConversation: mineHere, mine: mine))
        XCTAssertEqual(state.fallback, .init(emojis: mine, source: .mine))
        // Nothing above either: the built-in emojis.
        let bare = QuickReactions.editState(scope: .mineIn(conversationId: "g"),
                                            levels: .init(mineInConversation: mineHere))
        XCTAssertEqual(bare.fallback, .init(emojis: QuickReactions.builtIn, source: .builtIn))
    }

    // MARK: Editing state per scope

    func testMineInConversationFallsBackToTheGroupListThenMine() {
        let withGroup = QuickReactions.editState(scope: .mineIn(conversationId: "g"),
                                                 levels: .init(mineInConversation: mineHere, group: group, mine: mine))
        XCTAssertEqual(withGroup.own, mineHere)
        XCTAssertEqual(withGroup.shown, .init(emojis: mineHere, source: .mineInConversation))
        XCTAssertEqual(withGroup.fallback, .init(emojis: group, source: .group))
        XCTAssertTrue(withGroup.canReset)
    }

    func testWithoutAListOfItsOwnAScopeShowsAndStartsFromWhatAppliesInstead() {
        let state = QuickReactions.editState(scope: .mineIn(conversationId: "g"),
                                             levels: .init(group: group, mine: mine))
        XCTAssertNil(state.own)
        XCTAssertFalse(state.canReset, "nothing of mine to reset")
        XCTAssertEqual(state.shown, .init(emojis: group, source: .group))
        XCTAssertEqual(state.shown, state.fallback)
    }

    func testMyGeneralListResetsToTheBuiltInEmojis() {
        let state = QuickReactions.editState(scope: .mine, levels: .init(mine: mine))
        XCTAssertEqual(state.shown, .init(emojis: mine, source: .mine))
        XCTAssertEqual(state.fallback, .init(emojis: QuickReactions.builtIn, source: .builtIn))
        // Lists meant for one conversation do not leak into the general screen.
        let other = QuickReactions.editState(scope: .mine, levels: .init(mineInConversation: mineHere, group: group))
        XCTAssertNil(other.own)
        XCTAssertEqual(other.shown.source, .builtIn)
    }

    func testTheGroupListStartsFromTheAdminsOwnGeneralList() {
        let fresh = QuickReactions.editState(scope: .group(conversationId: "g"),
                                             levels: .init(mineInConversation: mineHere, mine: mine))
        XCTAssertNil(fresh.own)
        XCTAssertEqual(fresh.shown, .init(emojis: mine, source: .mine), "my list for this conversation is not the group's")
        let set = QuickReactions.editState(scope: .group(conversationId: "g"), levels: .init(group: group, mine: mine))
        XCTAssertEqual(set.shown, .init(emojis: group, source: .group))
        XCTAssertEqual(set.fallback, .init(emojis: mine, source: .mine))
        XCTAssertTrue(set.canReset)
    }

    // MARK: Building a list

    func testAddingKeepsOrderAndRefusesRepeatsAndOverflow() {
        XCTAssertEqual(QuickReactions.adding("🔥", to: ["👍"]), ["👍", "🔥"])
        XCTAssertEqual(QuickReactions.adding("👍", to: ["👍"]), ["👍"])
        let full = ["👍", "❤️", "😂", "😮", "😢", "🙏", "🔥", "🎉"]
        XCTAssertEqual(full.count, QuickReactions.maxCount)
        XCTAssertEqual(QuickReactions.adding("👏", to: full), full)
    }

    func testSanitizingKeepsOnlySingleEmojisWithoutRepeats() {
        XCTAssertEqual(QuickReactions.sanitized(["👍", "a", "👍", "ab", "❤️", ""]), ["👍", "❤️"])
        let many = ["👍", "❤️", "😂", "😮", "😢", "🙏", "🔥", "🎉", "👏", "🙌"]
        XCTAssertEqual(QuickReactions.sanitized(many).count, QuickReactions.maxCount)
        XCTAssertEqual(QuickReactions.sanitized(["👨‍👩‍👧"]), ["👨‍👩‍👧"], "a ZWJ sequence is one emoji")
    }

    // MARK: Store

    private func makeStore(group quickReactions: [String]? = nil) throws -> Store {
        let store = try Store.inMemory()
        var snapshot = Make.snapshot()
        snapshot.conversations[0].quickReactions = quickReactions
        try store.applySnapshot(snapshot, cursor: 5)
        return store
    }

    private func resolved(_ store: Store, _ conversationId: String = "g") throws -> QuickReactions.Resolved {
        try store.reader.read { db in try Queries.quickReactions(db, conversationId: conversationId) }
    }

    func testTheMenuShowsTheBuiltInEmojisUntilSomethingIsSet() throws {
        XCTAssertEqual(try resolved(try makeStore()), .init(emojis: QuickReactions.builtIn, source: .builtIn))
    }

    func testTheGroupListComesFromTheConversationRow() throws {
        let store = try makeStore(group: group)
        XCTAssertEqual(try resolved(store), .init(emojis: group, source: .group))
        // Another conversation is not affected.
        XCTAssertEqual(try resolved(store, "elsewhere").source, .builtIn)
    }

    func testMyListsAreMirroredAndTheMostSpecificWins() throws {
        let store = try makeStore(group: group)
        try store.replaceQuickReactionPrefs(QuickReactionsResponse(
            global: mine, conversations: [ConversationQuickReactionsDTO(conversationId: "g", emojis: mineHere)]))
        XCTAssertEqual(try resolved(store), .init(emojis: mineHere, source: .mineInConversation))
        XCTAssertEqual(try resolved(store, "elsewhere"), .init(emojis: mine, source: .mine))
    }

    func testAGroupListArrivesWithTheConversationUpdatedEvent() throws {
        let store = try makeStore()
        var conversation = Make.conversation("g")
        conversation.quickReactions = group
        _ = try store.apply(events: [Make.event(6, .conversationUpdated(ConversationBundle(conversation: conversation)),
                                                conversation: "g")], cursor: 6, me: Make.me)
        XCTAssertEqual(try resolved(store), .init(emojis: group, source: .group))
        conversation.quickReactions = nil
        _ = try store.apply(events: [Make.event(7, .conversationUpdated(ConversationBundle(conversation: conversation)),
                                                conversation: "g")], cursor: 7, me: Make.me)
        XCTAssertEqual(try resolved(store).source, .builtIn, "the admin reset it")
    }

    func testSettingAListLocallyReplacesOnlyThatLevel() throws {
        let store = try makeStore(group: group)
        try store.setQuickReactionPref(mine, scope: .mine)
        try store.setQuickReactionPref(mineHere, scope: .mineIn(conversationId: "g"))
        XCTAssertEqual(try resolved(store).source, .mineInConversation)
        try store.setQuickReactionPref(nil, scope: .mineIn(conversationId: "g"))
        XCTAssertEqual(try resolved(store), .init(emojis: group, source: .group))
        try store.setQuickReactionPref(nil, scope: .mine)
        let prefs = try store.reader.read { db in try Queries.quickReactionPrefs(db) }
        XCTAssertEqual(prefs, QuickReactionsResponse())
    }

    func testLogoutForgetsMyLists() throws {
        let store = try makeStore()
        try store.replaceQuickReactionPrefs(QuickReactionsResponse(global: mine))
        try store.wipeAll()
        let prefs = try store.reader.read { db in try Queries.quickReactionPrefs(db) }
        XCTAssertEqual(prefs, QuickReactionsResponse())
    }

    func testAnUnreadableMirrorFallsBackToNothing() throws {
        let store = try makeStore()
        try store.setMeta(.quickReactionPrefs, "not json")
        XCTAssertEqual(try resolved(store).source, .builtIn)
    }

    // MARK: Wire

    func testWireShapes() throws {
        let response = #"{"global":["🔥"],"conversations":[{"conversation_id":"g","emojis":["🎉","👍"]}]}"#
        let decoded = try BijeJSON.decoder().decode(QuickReactionsResponse.self, from: Data(response.utf8))
        XCTAssertEqual(decoded, QuickReactionsResponse(
            global: ["🔥"], conversations: [ConversationQuickReactionsDTO(conversationId: "g", emojis: ["🎉", "👍"])]))
        let none = try BijeJSON.decoder().decode(QuickReactionsResponse.self,
                                                 from: Data(#"{"global":null,"conversations":[]}"#.utf8))
        XCTAssertEqual(none, QuickReactionsResponse())

        let conversation = #"{"id":"g","kind":"group","title":"T","avatar_media_id":null,"last_seq":1,"created_at":"2026-10-03T10:00:00Z","quick_reactions":["🔥"]}"#
        XCTAssertEqual(try BijeJSON.decoder().decode(ConversationDTO.self, from: Data(conversation.utf8)).quickReactions, ["🔥"])
        // A server older than the feature omits the key.
        let old = #"{"id":"g","kind":"group","title":"T","avatar_media_id":null,"last_seq":1,"created_at":"2026-10-03T10:00:00Z"}"#
        XCTAssertNil(try BijeJSON.decoder().decode(ConversationDTO.self, from: Data(old.utf8)).quickReactions)

        let event = #"{"id":9,"conversation_id":null,"type":"quick_reactions.changed","payload":{},"created_at":"2026-10-03T10:00:00Z"}"#
        XCTAssertEqual(try BijeJSON.decoder().decode(EventDTO.self, from: Data(event.utf8)).payload, .quickReactionsChanged)
    }

    private func put(_ call: (HTTPAPIClient) async throws -> Void) async throws -> URLRequest {
        StubURLProtocol.reset()
        StubURLProtocol.handler = { _ in .init(status: 204, body: Data()) }
        let client = HTTPAPIClient(baseURL: URL(string: "http://localhost:8080")!, tokens: InMemoryTokenStore("tok"),
                                   session: StubURLProtocol.session())
        try await call(client)
        return try XCTUnwrap(StubURLProtocol.captured.first)
    }

    private func body(_ request: URLRequest) -> String { String(decoding: request.httpBody ?? Data(), as: UTF8.self) }

    func testRequestsSendAnExplicitNullToReset() async throws {
        var request = try await put { try await $0.setQuickReactions(nil) }
        XCTAssertEqual(request.httpMethod, "PUT")
        XCTAssertEqual(request.url?.absoluteString, "http://localhost:8080/quick-reactions")
        XCTAssertEqual(body(request), #"{"emojis":null}"#)

        request = try await put { try await $0.setQuickReactions(["🔥", "👍"]) }
        XCTAssertEqual(body(request), #"{"emojis":["🔥","👍"]}"#)

        request = try await put { try await $0.setQuickReactions(nil, conversationId: "g") }
        XCTAssertEqual(request.url?.absoluteString, "http://localhost:8080/conversations/g/quick-reactions")
        XCTAssertEqual(body(request), #"{"emojis":null}"#)
    }

    func testTheGroupListGoesThroughTheConversationPatch() async throws {
        StubURLProtocol.reset()
        StubURLProtocol.handler = { _ in
            .init(status: 200, body: Data(#"{"id":"g","kind":"group","title":"T","avatar_media_id":null,"last_seq":1,"created_at":"2026-10-03T10:00:00Z","quick_reactions":null}"#.utf8))
        }
        let client = HTTPAPIClient(baseURL: URL(string: "http://localhost:8080")!, tokens: InMemoryTokenStore("tok"),
                                   session: StubURLProtocol.session())
        let conversation = try await client.setGroupQuickReactions(nil, conversationId: "g")
        XCTAssertNil(conversation.quickReactions)
        let request = try XCTUnwrap(StubURLProtocol.captured.first)
        XCTAssertEqual(request.httpMethod, "PATCH")
        XCTAssertEqual(request.url?.absoluteString, "http://localhost:8080/conversations/g")
        XCTAssertEqual(body(request), #"{"quick_reactions":null}"#)
    }

    // MARK: Sync

    private func makeEngine(_ api: FakeAPIClient, _ store: Store) -> SyncEngine {
        SyncEngine(api: api, store: store, me: Make.me, outbox: Outbox(api: api, store: store))
    }

    func testMyListsAreFetchedAtStartAndAfterAChangedEventOnly() async throws {
        let store = try Store.inMemory()
        let api = FakeAPIClient()
        let engine = makeEngine(api, store)
        api.syncResults = [.success(SyncResponse(snapshot: Make.snapshot(), cursor: 40))]
        api.quickReactionsResults = [.success(QuickReactionsResponse(global: mine))]
        try await engine.sync()
        XCTAssertEqual(try resolved(store).emojis, mine)

        api.syncResults = [.success(SyncResponse(cursor: 41))]
        try await engine.sync()
        XCTAssertEqual(api.calls.filter { $0 == "quickReactions" }.count, 1, "nothing changed: no refetch")

        api.syncResults = [.success(SyncResponse(events: [Make.event(42, .quickReactionsChanged, conversation: nil)], cursor: 42))]
        api.quickReactionsResults = [.success(QuickReactionsResponse(global: mineHere))]
        try await engine.sync()
        XCTAssertEqual(api.calls.filter { $0 == "quickReactions" }.count, 2)
        XCTAssertEqual(try resolved(store).emojis, mineHere)
    }

    func testAServerWithoutQuickReactionsLeavesTheBuiltInEmojis() async throws {
        let store = try Store.inMemory()
        let api = FakeAPIClient()
        api.syncResults = [.success(SyncResponse(snapshot: Make.snapshot(), cursor: 40))]
        api.quickReactionsResults = [.failure(APIError.http(status: 404, code: "not_found", message: ""))]
        try store.replaceQuickReactionPrefs(QuickReactionsResponse(global: mine))   // from before a rollback
        try await makeEngine(api, store).sync()
        XCTAssertEqual(try resolved(store).source, .builtIn)
        XCTAssertEqual(try store.cursor(), 40, "the sync itself succeeded")
        XCTAssertFalse(try supported(store), "the settings entries are hidden")
    }

    func testTheSettingsAppearOnceTheServerAnswered() async throws {
        let store = try Store.inMemory()
        XCTAssertFalse(try supported(store), "unknown before the first answer")
        let api = FakeAPIClient()
        api.syncResults = [.success(SyncResponse(snapshot: Make.snapshot(), cursor: 40))]
        try await makeEngine(api, store).sync()
        XCTAssertTrue(try supported(store))
        try store.wipeAll()
        XCTAssertFalse(try supported(store), "forgotten at logout")
    }

    private func supported(_ store: Store) throws -> Bool {
        try store.reader.read { db in try Queries.quickReactionsSupported(db) }
    }

    func testATransientFailureIsRetriedOnTheNextPass() async throws {
        let store = try Store.inMemory()
        let api = FakeAPIClient()
        let engine = makeEngine(api, store)
        api.syncResults = [.success(SyncResponse(snapshot: Make.snapshot(), cursor: 40))]
        api.quickReactionsResults = [.failure(APIError.transport(.notConnectedToInternet)),
                                     .success(QuickReactionsResponse(global: mine))]
        try await engine.sync()
        XCTAssertEqual(try resolved(store).source, .builtIn)
        try await engine.sync()
        XCTAssertEqual(try resolved(store).emojis, mine)
    }

    // MARK: Actions

    private func makeLive(_ store: Store, _ api: FakeAPIClient) -> LiveSession {
        LiveSession(me: Make.me, serverURL: URL(string: "http://localhost:8080")!, store: store, api: api,
                    tokens: InMemoryTokenStore("tok"), socket: FakeSocketClient(), connectivity: ConnectivityMonitor(),
                    networkUpdates: AsyncStream { _ in })
    }

    func testSettingMyListWritesItAtOnceAndThenSyncs() async throws {
        let store = try makeStore()
        let api = FakeAPIClient()
        api.quickReactionsResults = [.success(QuickReactionsResponse(global: ["🔥", "👍"]))]   // what the sync confirms
        let live = makeLive(store, api)
        try await live.setQuickReactions(["🔥", "🔥", "👍"], scope: .mine)
        XCTAssertEqual(api.calls.first, "setQuickReactions:🔥👍", "repeats are dropped before sending")
        XCTAssertEqual(try resolved(store).emojis, ["🔥", "👍"])
        XCTAssertTrue(api.calls.contains { $0.hasPrefix("sync:") })
        live.stop()
    }

    func testResettingMyListForAConversationFallsBackToTheGroupList() async throws {
        let store = try makeStore(group: group)
        try store.setQuickReactionPref(mineHere, scope: .mineIn(conversationId: "g"))
        let api = FakeAPIClient()
        let live = makeLive(store, api)
        try await live.setQuickReactions(nil, scope: .mineIn(conversationId: "g"))
        XCTAssertEqual(api.calls.first, "setQuickReactions:g:nil")
        XCTAssertEqual(try resolved(store), .init(emojis: group, source: .group))
        live.stop()
    }

    /// The group's row changes through the synced `conversation.updated`, in event order.
    func testTheGroupListArrivesThroughTheSync() async throws {
        let store = try makeStore()
        let api = FakeAPIClient()
        api.syncResults = [.success(SyncResponse(events: [groupUpdated(group, lastSeq: 0, id: 6)], cursor: 6)),
                           .success(SyncResponse(events: [groupUpdated(nil, lastSeq: 0, id: 7)], cursor: 7))]
        let live = makeLive(store, api)
        try await live.setQuickReactions(group, scope: .group(conversationId: "g"))
        XCTAssertEqual(api.calls.first, "setGroupQuickReactions:g:👏🙌")
        XCTAssertEqual(try resolved(store), .init(emojis: group, source: .group))
        try await live.setQuickReactions(nil, scope: .group(conversationId: "g"))
        XCTAssertEqual(try resolved(store).source, .builtIn)
        live.stop()
    }

    /// The PATCH answer is not written to the row: while it was in flight, the WebSocket already
    /// applied the `conversation.updated` and newer messages (seq 9). That `lastSeq` must survive the
    /// older answer (seq 3), so the unread count stays right.
    func testTheGroupAnswerNeverLowersTheStoredLastSeq() async throws {
        let store = try Store.inMemory()
        var snapshot = Make.snapshot(messages: (1...9).map { Make.message("m\($0)", in: "g", seq: $0) })
        snapshot.conversations[0].quickReactions = group
        try store.applySnapshot(snapshot, cursor: 6)
        let api = FakeAPIClient()
        api.groupQuickReactionsHandler = { id, emojis in
            var answer = Make.conversation(id, lastSeq: 3)      // older than what the store holds
            answer.quickReactions = emojis
            return answer
        }
        let live = makeLive(store, api)                          // the sync has nothing newer
        try await live.setQuickReactions(group, scope: .group(conversationId: "g"))
        let row = try await store.reader.read { db in try ConversationRecord.fetchOne(db, key: "g") }
        XCTAssertEqual(row?.lastSeq, 9)
        XCTAssertEqual(row?.quickReactions, group)
        live.stop()
    }

    private func groupUpdated(_ emojis: [String]?, lastSeq: Int64, id: Int64) -> EventDTO {
        var conversation = Make.conversation("g", lastSeq: lastSeq)
        conversation.quickReactions = emojis
        return Make.event(id, .conversationUpdated(ConversationBundle(conversation: conversation)), conversation: "g")
    }

    func testAnEmptyListIsNeverSent() async throws {
        let api = FakeAPIClient()
        let live = makeLive(try makeStore(), api)
        try await live.setQuickReactions([], scope: .mine)
        try await live.setQuickReactions(["a"], scope: .mine)     // sanitised to nothing
        XCTAssertFalse(api.calls.contains { $0.hasPrefix("setQuickReactions") })
        live.stop()
    }

    /// An older server ignores `quick_reactions` on the PATCH and answers a conversation without it.
    func testAServerWithoutGroupQuickReactionsIsReported() async throws {
        let api = FakeAPIClient()
        api.groupQuickReactionsHandler = { id, _ in Make.conversation(id) }
        let live = makeLive(try makeStore(), api)
        do {
            try await live.setQuickReactions(group, scope: .group(conversationId: "g"))
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? FeatureUnavailable, .quickReactions)
        }
        live.stop()
    }

    /// My list is in the store while the request runs, so the menus and the screen follow at once.
    func testMyListIsWrittenBeforeTheRequest() async throws {
        let store = try makeStore()
        let api = FakeAPIClient()
        var seenDuringRequest: [String]?
        api.voidHandler = { seenDuringRequest = try? self.resolved(store).emojis }
        let live = makeLive(store, api)
        try await live.setQuickReactions(mine, scope: .mine)
        XCTAssertEqual(seenDuringRequest, mine)
        live.stop()
    }

    /// A refused change puts the list back as it was.
    func testARefusedChangeRestoresMyList() async throws {
        let store = try makeStore()
        try store.setQuickReactionPref(mineHere, scope: .mineIn(conversationId: "g"))
        let api = FakeAPIClient()
        api.voidResult = .failure(APIError.http(status: 400, code: "bad_request", message: ""))
        let live = makeLive(store, api)
        do {
            try await live.setQuickReactions(nil, scope: .mineIn(conversationId: "g"))
            XCTFail("expected an error")
        } catch {}
        XCTAssertEqual(try resolved(store), .init(emojis: mineHere, source: .mineInConversation))
        live.stop()
    }

    func testAChangeIsSanitizedOrDropped() {
        XCTAssertEqual(QuickReactions.change(nil), .reset)
        XCTAssertNil(QuickReactions.change(nil)?.emojis)
        XCTAssertEqual(QuickReactions.change(["🔥", "🔥", "a", "👍"]), .set(["🔥", "👍"]))
        XCTAssertNil(QuickReactions.change([]), "an empty list is never sent")
        XCTAssertNil(QuickReactions.change(["a"]), "nothing valid left")
    }

    func testAServerWithoutTheRoutesIsReported() async throws {
        let api = FakeAPIClient()
        api.voidResult = .failure(APIError.http(status: 404, code: "not_found", message: ""))
        let live = makeLive(try makeStore(), api)
        do {
            try await live.setQuickReactions(mine, scope: .mine)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? FeatureUnavailable, .quickReactions)
            XCTAssertEqual(UserFacingError.message(for: error),
                           "Le serveur ne gère pas encore ce réglage. Réessaie après sa mise à jour.")
        }
        live.stop()
    }
}
