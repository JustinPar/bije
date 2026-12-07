import GRDB
import XCTest
@testable import BijeKit

/// My settings (« Afficher les styles des autres », in general and per conversation): mirrored from the
/// server, the same on all my devices, and handed over once from the values each device kept in
/// `UserDefaults` before.
@MainActor
final class SettingsTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName = ""

    override func setUp() {
        super.setUp()
        suiteName = "BijeKitTests.settings.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    private var legacy: LegacySettings { LegacySettings(defaults: defaults) }

    private func settings(_ store: Store) throws -> SettingsDTO {
        try store.reader.read { db in try Queries.settings(db) }
    }

    private func supported(_ store: Store) throws -> Bool {
        try store.reader.read { db in try Queries.settingsSupported(db) }
    }

    // MARK: Wire

    func testWireShapes() throws {
        // `conversations_by_folder` is still sent for older apps (folders were removed, #155): ignored.
        // A server older than 2026-10-20 omits `conversations`: no choice for any conversation, and
        // none to offer (the row of infos is hidden).
        let json = #"{"show_others_styles":true,"conversations_by_folder":true}"#
        let older = try BijeJSON.decoder().decode(SettingsDTO.self, from: Data(json.utf8))
        XCTAssertEqual(older, SettingsDTO(showOthersStyles: true, conversations: nil))
        XCTAssertFalse(older.supportsConversationChoices)
        XCTAssertTrue(older.showsOthersStyles(in: "g"), "the general choice applies")
        XCTAssertTrue(SettingsDTO().supportsConversationChoices)
        let current = #"{"show_others_styles":false,"conversations_by_folder":false,"conversations":[{"conversation_id":"g","show_others_styles":true}]}"#
        XCTAssertEqual(try BijeJSON.decoder().decode(SettingsDTO.self, from: Data(current.utf8)),
                       SettingsDTO(showOthersStyles: false,
                                   conversations: [ConversationSettingsDTO(conversationId: "g", showOthersStyles: true)]))
        // « Enregistrer les photos reçues »: from a server without the per-conversation choice of styles.
        let photos = #"""
            {"show_others_styles":true,"conversations_by_folder":false,"auto_save_photos":true,
            "auto_save_photos_overrides":[{"conversation_id":"a","auto_save_photos":false},{"conversation_id":"b","auto_save_photos":true}]}
            """#
        XCTAssertEqual(try BijeJSON.decoder().decode(SettingsDTO.self, from: Data(photos.utf8)), SettingsDTO(
            showOthersStyles: true, conversations: nil, autoSavePhotos: true,
            autoSavePhotosOverrides: [AutoSaveOverrideDTO(conversationId: "a", autoSavePhotos: false),
                                      AutoSaveOverrideDTO(conversationId: "b", autoSavePhotos: true)]))
        XCTAssertFalse(try BijeJSON.decoder().decode(SettingsDTO.self, from: Data(photos.utf8)).autoSaveVideos,
                       "a server without the videos' setting: off")
        let event = #"{"id":9,"conversation_id":null,"type":"settings.changed","payload":{},"created_at":"2026-10-14T10:00:00Z"}"#
        XCTAssertEqual(try BijeJSON.decoder().decode(EventDTO.self, from: Data(event.utf8)).payload, .settingsChanged)
    }

    /// Off since 2026-10-20 (on before), with no choice for any conversation.
    func testTheDefaultsAreTheServers() {
        XCTAssertEqual(SettingsDTO(), SettingsDTO(showOthersStyles: false, conversations: []))
    }

    /// The mirror keeps every field (it is written with the same coders as the wire).
    func testTheMirrorKeepsTheChoicesOfEachConversation() throws {
        let store = try Store.inMemory()
        let settings = SettingsDTO(showOthersStyles: false, conversations: [ConversationSettingsDTO(conversationId: "h", showOthersStyles: true)],
                                   autoSavePhotos: true,
                                   autoSavePhotosOverrides: [AutoSaveOverrideDTO(conversationId: "g", autoSavePhotos: false)],
                                   autoSaveVideos: true)
        try store.replaceSettings(settings)
        XCTAssertEqual(try self.settings(store), settings)
    }

    func testThePatchCarriesOnlyTheChangedSetting() async throws {
        StubURLProtocol.reset()
        StubURLProtocol.handler = { _ in
            .init(status: 200, body: Data(#"{"show_others_styles":false,"conversations_by_folder":false,"conversations":[]}"#.utf8))
        }
        let client = HTTPAPIClient(baseURL: URL(string: "http://localhost:8080")!, tokens: InMemoryTokenStore("tok"),
                                   session: StubURLProtocol.session())
        let answer = try await client.updateSettings(UpdateSettingsRequest(showOthersStyles: false))
        XCTAssertEqual(answer, SettingsDTO(showOthersStyles: false))
        var request = try XCTUnwrap(StubURLProtocol.captured.first)
        XCTAssertEqual(request.httpMethod, "PATCH")
        XCTAssertEqual(request.url?.absoluteString, "http://localhost:8080/settings")
        XCTAssertEqual(String(decoding: request.httpBody ?? Data(), as: UTF8.self), #"{"show_others_styles":false}"#)

        StubURLProtocol.reset()
        StubURLProtocol.handler = { _ in
            .init(status: 200, body: Data(#"{"show_others_styles":false,"conversations_by_folder":false,"conversations":[],"auto_save_photos":true,"auto_save_photos_overrides":[]}"#.utf8))
        }
        let switched = try await client.updateSettings(UpdateSettingsRequest(autoSavePhotos: true))
        XCTAssertEqual(switched, SettingsDTO(autoSavePhotos: true))
        request = try XCTUnwrap(StubURLProtocol.captured.first)
        XCTAssertEqual(String(decoding: request.httpBody ?? Data(), as: UTF8.self), #"{"auto_save_photos":true}"#)

        // « Enregistrer aussi les vidéos (en Wi-Fi) » (#358): its own key, and read back.
        StubURLProtocol.reset()
        StubURLProtocol.handler = { _ in
            .init(status: 200, body: Data(#"{"show_others_styles":false,"conversations_by_folder":false,"conversations":[],"auto_save_photos":false,"auto_save_photos_overrides":[],"auto_save_videos":true}"#.utf8))
        }
        let videos = try await client.updateSettings(UpdateSettingsRequest(autoSaveVideos: true))
        XCTAssertEqual(videos, SettingsDTO(autoSaveVideos: true))
        request = try XCTUnwrap(StubURLProtocol.captured.first)
        XCTAssertEqual(String(decoding: request.httpBody ?? Data(), as: UTF8.self), #"{"auto_save_videos":true}"#)
        XCTAssertEqual(UpdateSettingsRequest(autoSaveVideos: false).applied(to: SettingsDTO(autoSaveVideos: true)), SettingsDTO())
        XCTAssertFalse(UpdateSettingsRequest(autoSaveVideos: false).isEmpty)

        StubURLProtocol.reset()
        StubURLProtocol.handler = { _ in
            .init(status: 200, body: Data(#"{"show_others_styles":false,"conversations_by_folder":false,"conversations":[]}"#.utf8))
        }
        let fetched = try await client.settings()
        XCTAssertEqual(fetched, SettingsDTO(showOthersStyles: false))
        request = try XCTUnwrap(StubURLProtocol.captured.first)
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.url?.absoluteString, "http://localhost:8080/settings")
    }

    /// `null` removes my choice for the conversation: the key must be there.
    func testTheConversationPatchSendsAnExplicitNullToReset() async throws {
        StubURLProtocol.reset()
        StubURLProtocol.handler = { _ in
            .init(status: 200, body: Data(#"{"show_others_styles":false,"conversations_by_folder":false,"conversations":[]}"#.utf8))
        }
        let client = HTTPAPIClient(baseURL: URL(string: "http://localhost:8080")!, tokens: InMemoryTokenStore("tok"),
                                   session: StubURLProtocol.session())
        let answer = try await client.updateConversationSettings(conversationId: "g",
                                                                 ConversationSettingsRequest(showOthersStyles: nil))
        XCTAssertEqual(answer, SettingsDTO())
        var request = try XCTUnwrap(StubURLProtocol.captured.first)
        XCTAssertEqual(request.httpMethod, "PATCH")
        XCTAssertEqual(request.url?.absoluteString, "http://localhost:8080/conversations/g/settings")
        XCTAssertEqual(String(decoding: request.httpBody ?? Data(), as: UTF8.self), #"{"show_others_styles":null}"#)

        StubURLProtocol.reset()
        StubURLProtocol.handler = { _ in
            .init(status: 200, body: Data(#"{"show_others_styles":false,"conversations_by_folder":false,"conversations":[{"conversation_id":"g","show_others_styles":true}]}"#.utf8))
        }
        let shown = try await client.updateConversationSettings(conversationId: "g",
                                                                ConversationSettingsRequest(showOthersStyles: true))
        XCTAssertTrue(shown.showsOthersStyles(in: "g"))
        request = try XCTUnwrap(StubURLProtocol.captured.first)
        XCTAssertEqual(String(decoding: request.httpBody ?? Data(), as: UTF8.self), #"{"show_others_styles":true}"#)
    }

    func testAChangeAppliesOnlyItsFields() {
        let current = SettingsDTO(showOthersStyles: false)
        XCTAssertEqual(UpdateSettingsRequest(showOthersStyles: true).applied(to: current), SettingsDTO(showOthersStyles: true))
        XCTAssertEqual(UpdateSettingsRequest(autoSavePhotos: true).applied(to: current),
                       SettingsDTO(showOthersStyles: false, autoSavePhotos: true))
        XCTAssertEqual(UpdateSettingsRequest().applied(to: current), current)
        XCTAssertTrue(UpdateSettingsRequest().isEmpty)
        XCTAssertFalse(UpdateSettingsRequest(showOthersStyles: true).isEmpty)
        XCTAssertFalse(UpdateSettingsRequest(autoSavePhotos: false).isEmpty)
    }

    // MARK: Per conversation

    /// My choice for the conversation first, then my general one (spec 2026-10-20).
    func testAConversationsChoiceWinsOverTheGeneralOne() {
        let shownInG = SettingsDTO(showOthersStyles: false,
                                   conversations: [ConversationSettingsDTO(conversationId: "g", showOthersStyles: true)])
        XCTAssertTrue(shownInG.showsOthersStyles(in: "g"))
        XCTAssertFalse(shownInG.showsOthersStyles(in: "h"), "no choice there: the general one")
        XCTAssertEqual(shownInG.othersStylesChoice(in: "g"), true)
        XCTAssertNil(shownInG.othersStylesChoice(in: "h"))

        let hiddenInG = SettingsDTO(showOthersStyles: true,
                                    conversations: [ConversationSettingsDTO(conversationId: "g", showOthersStyles: false)])
        XCTAssertFalse(hiddenInG.showsOthersStyles(in: "g"))
        XCTAssertTrue(hiddenInG.showsOthersStyles(in: "h"))

        XCTAssertFalse(SettingsDTO().showsOthersStyles(in: "g"), "settings unknown: hidden")
    }

    func testAConversationChangeAppliesOnlyToItsConversation() {
        let current = SettingsDTO(showOthersStyles: true,
                                  conversations: [ConversationSettingsDTO(conversationId: "a", showOthersStyles: false)])
        let hiddenInG = ConversationSettingsRequest(showOthersStyles: false).applied(to: current, conversationId: "g")
        XCTAssertEqual(hiddenInG.othersStylesChoice(in: "g"), false)
        XCTAssertEqual(hiddenInG.othersStylesChoice(in: "a"), false, "another conversation's choice stays")
        XCTAssertTrue(hiddenInG.showOthersStyles, "the general one stays")
        let shownInG = ConversationSettingsRequest(showOthersStyles: true).applied(to: hiddenInG, conversationId: "g")
        XCTAssertEqual(shownInG.othersStylesChoice(in: "g"), true)
        XCTAssertEqual(shownInG.conversations?.count, 2, "replaced, not added")
        XCTAssertEqual(ConversationSettingsRequest(showOthersStyles: nil).applied(to: shownInG, conversationId: "g"), current,
                       "removed: the general one applies again")
    }

    /// The three choices of Infos: the first recalls the general setting and removes my choice.
    func testTheChoicesOfInfos() {
        XCTAssertEqual(OthersStylesChoice.allCases.map { $0.label(general: false) },
                       ["Comme dans Réglages (masqués)", "Affichés", "Masqués"])
        XCTAssertEqual(OthersStylesChoice.general.label(general: true), "Comme dans Réglages (affichés)")
        XCTAssertEqual(OthersStylesChoice.allCases.map { $0.choice }, [nil, true, false])
        for choice in OthersStylesChoice.allCases { XCTAssertEqual(OthersStylesChoice(choice.choice), choice) }
    }

    // MARK: Store

    func testTheDefaultsApplyUntilTheServerAnswered() throws {
        let store = try Store.inMemory()
        XCTAssertEqual(try settings(store), SettingsDTO())
        XCTAssertFalse(try supported(store), "the switches are hidden until then")
        let answer = SettingsDTO(showOthersStyles: true,
                                 conversations: [ConversationSettingsDTO(conversationId: "g", showOthersStyles: false)])
        try store.replaceSettings(answer)
        XCTAssertEqual(try settings(store), answer)
        XCTAssertTrue(try supported(store))
    }

    func testALocalChangeCanBeRestored() throws {
        let store = try Store.inMemory()
        try store.replaceSettings(SettingsDTO(showOthersStyles: false))
        try store.setSettings(UpdateSettingsRequest(showOthersStyles: true))
        XCTAssertEqual(try settings(store), SettingsDTO(showOthersStyles: true))
        try store.restoreSettings(SettingsDTO(showOthersStyles: false))
        XCTAssertEqual(try settings(store), SettingsDTO(showOthersStyles: false))
    }

    func testAConversationChoiceIsWrittenAtOnceAndCanBeRestored() throws {
        let store = try Store.inMemory()
        try store.replaceSettings(SettingsDTO(showOthersStyles: true))
        try store.setConversationSettings(ConversationSettingsRequest(showOthersStyles: false), conversationId: "g")
        XCTAssertFalse(try settings(store).showsOthersStyles(in: "g"))
        XCTAssertTrue(try settings(store).showsOthersStyles(in: "h"))
        try store.restoreSettings(SettingsDTO(showOthersStyles: true))
        XCTAssertEqual(try settings(store), SettingsDTO(showOthersStyles: true))
    }

    /// A mirror written by an older app still holds `conversationsByFolder`: read all the same.
    func testAMirrorFromAnOlderAppIsRead() throws {
        let store = try Store.inMemory()
        try store.setMeta(.settings, #"{"show_others_styles":false,"conversations_by_folder":true}"#)
        XCTAssertEqual(try settings(store), SettingsDTO(showOthersStyles: false, conversations: nil))
    }

    func testLogoutForgetsMySettings() throws {
        let store = try Store.inMemory()
        try store.replaceSettings(SettingsDTO(showOthersStyles: true))
        try store.wipeAll()
        XCTAssertEqual(try settings(store), SettingsDTO())
        XCTAssertFalse(try supported(store))
    }

    func testAnUnreadableMirrorFallsBackToTheDefaults() throws {
        let store = try Store.inMemory()
        try store.setMeta(.settings, "not json")
        XCTAssertEqual(try settings(store), SettingsDTO())
    }

    func testAnAnswerForAWipedStoreIsNotWritten() throws {
        let store = try Store.inMemory()
        let generation = store.generation
        try store.wipeAll()
        XCTAssertThrowsError(try store.replaceSettings(SettingsDTO(showOthersStyles: false), generation: generation)) {
            XCTAssertEqual($0 as? StoreError, .wiped)
        }
        XCTAssertFalse(try supported(store))
    }

    // MARK: Sync

    private func makeEngine(_ api: FakeAPIClient, _ store: Store, legacy: LegacySettings = .none) -> SyncEngine {
        SyncEngine(api: api, store: store, me: Make.me, outbox: Outbox(api: api, store: store), legacySettings: legacy)
    }

    private func count(_ api: FakeAPIClient, _ call: String) -> Int { api.calls.filter { $0 == call }.count }

    func testMySettingsAreFetchedAtStartAndAfterAChangedEventOnly() async throws {
        let store = try Store.inMemory()
        let api = FakeAPIClient()
        let engine = makeEngine(api, store)
        api.syncResults = [.success(SyncResponse(snapshot: Make.snapshot(), cursor: 40))]
        api.settingsResults = [.success(SettingsDTO(showOthersStyles: false))]
        try await engine.sync()
        XCTAssertEqual(try settings(store), SettingsDTO(showOthersStyles: false))
        XCTAssertTrue(try supported(store))

        api.syncResults = [.success(SyncResponse(cursor: 41))]
        try await engine.sync()
        XCTAssertEqual(count(api, "settings"), 1, "nothing changed: no refetch")

        // Changed on another of my devices.
        api.syncResults = [.success(SyncResponse(events: [Make.event(42, .settingsChanged, conversation: nil)], cursor: 42))]
        api.settingsResults = [.success(SettingsDTO(showOthersStyles: true))]
        try await engine.sync()
        XCTAssertEqual(count(api, "settings"), 2)
        XCTAssertEqual(try settings(store), SettingsDTO(showOthersStyles: true))
        XCTAssertEqual(try store.cursor(), 42)
    }

    func testAServerWithoutSettingsLeavesTheDefaults() async throws {
        let store = try Store.inMemory()
        try store.replaceSettings(SettingsDTO(showOthersStyles: true))   // from before a rollback
        let api = FakeAPIClient()
        api.syncResults = [.success(SyncResponse(snapshot: Make.snapshot(), cursor: 40))]
        api.settingsResults = [.failure(APIError.http(status: 404, code: "not_found", message: ""))]
        try await makeEngine(api, store).sync()
        XCTAssertEqual(try settings(store), SettingsDTO())
        XCTAssertFalse(try supported(store), "the switches are hidden")
        XCTAssertEqual(try store.cursor(), 40, "the sync itself succeeded")
    }

    func testATransientFailureIsRetriedOnTheNextPass() async throws {
        let store = try Store.inMemory()
        let api = FakeAPIClient()
        let engine = makeEngine(api, store)
        api.syncResults = [.success(SyncResponse(snapshot: Make.snapshot(), cursor: 40))]
        api.settingsResults = [.failure(APIError.transport(.notConnectedToInternet)),
                               .success(SettingsDTO(showOthersStyles: true))]
        try await engine.sync()
        XCTAssertFalse(try supported(store))
        try await engine.sync()
        XCTAssertEqual(try settings(store), SettingsDTO(showOthersStyles: true))
    }

    // MARK: Values kept on the device before

    func testTheValuesAreReadFromTheOldKeys() {
        XCTAssertEqual(legacy.read(), UpdateSettingsRequest(), "never set")
        defaults.set(false, forKey: "showOthersMessageStyles")
        XCTAssertEqual(legacy.read(), UpdateSettingsRequest(showOthersStyles: false))
        legacy.remove()
        XCTAssertEqual(legacy.read(), UpdateSettingsRequest())
        XCTAssertEqual(LegacySettings.none.read(), UpdateSettingsRequest())
    }

    /// Since the server's 2026-10-20 reset, its « on » is a choice made on some device: the old « off »
    /// of this one must not undo it. Forgotten, never sent.
    func testTheOldValuesAreForgottenWithoutARequest() async throws {
        defaults.set(false, forKey: LegacySettings.showOthersStylesKey)
        let store = try Store.inMemory()
        let api = FakeAPIClient()
        api.syncResults = [.success(SyncResponse(snapshot: Make.snapshot(), cursor: 40))]
        api.settingsResults = [.success(SettingsDTO(showOthersStyles: true))]
        try await makeEngine(api, store, legacy: legacy).sync()
        XCTAssertTrue(api.settingsRequests.isEmpty)
        XCTAssertEqual(try settings(store), SettingsDTO(showOthersStyles: true))
        XCTAssertNil(defaults.object(forKey: LegacySettings.showOthersStylesKey), "removed from the device")
    }

    func testAnOlderServerLeavesTheOldValuesForLater() async throws {
        defaults.set(false, forKey: LegacySettings.showOthersStylesKey)
        let store = try Store.inMemory()
        let api = FakeAPIClient()
        api.syncResults = [.success(SyncResponse(snapshot: Make.snapshot(), cursor: 40))]
        api.settingsResults = [.failure(APIError.http(status: 404, code: "not_found", message: ""))]
        try await makeEngine(api, store, legacy: legacy).sync()
        XCTAssertTrue(api.settingsRequests.isEmpty)
        XCTAssertEqual(legacy.read(), UpdateSettingsRequest(showOthersStyles: false))
    }

    func testAFailedFetchKeepsTheOldValuesUntilTheServerAnswers() async throws {
        defaults.set(false, forKey: LegacySettings.showOthersStylesKey)
        let store = try Store.inMemory()
        let api = FakeAPIClient()
        let engine = makeEngine(api, store, legacy: legacy)
        api.syncResults = [.success(SyncResponse(snapshot: Make.snapshot(), cursor: 40))]
        api.settingsResults = [.failure(APIError.transport(.networkConnectionLost)), .success(SettingsDTO())]
        try await engine.sync()
        XCTAssertEqual(legacy.read(), UpdateSettingsRequest(showOthersStyles: false), "kept for the retry")
        XCTAssertFalse(try supported(store))

        try await engine.sync()
        XCTAssertTrue(api.settingsRequests.isEmpty)
        XCTAssertEqual(try settings(store), SettingsDTO())
        XCTAssertEqual(legacy.read(), UpdateSettingsRequest())
    }

    // MARK: Actions

    private func makeLive(_ store: Store, _ api: FakeAPIClient) -> LiveSession {
        LiveSession(me: Make.me, serverURL: URL(string: "http://localhost:8080")!, store: store, api: api,
                    tokens: InMemoryTokenStore("tok"), socket: FakeSocketClient(), connectivity: ConnectivityMonitor(),
                    networkUpdates: AsyncStream { _ in })
    }

    /// The screens follow at once; only the changed setting is sent; the answer is what stays.
    func testAChangeIsWrittenBeforeTheRequestThenTheAnswerIsKept() async throws {
        let store = try Store.inMemory()
        try store.replaceSettings(SettingsDTO())
        let api = FakeAPIClient()
        var seenDuringRequest: SettingsDTO?
        api.updateSettingsHandler = { _ in
            seenDuringRequest = try? self.settings(store)
            // Meanwhile, another device turned the others' styles back off: the server's answer wins.
            return SettingsDTO(showOthersStyles: false)
        }
        let live = makeLive(store, api)
        try await live.updateSettings(UpdateSettingsRequest(showOthersStyles: true))
        XCTAssertEqual(api.settingsRequests, [UpdateSettingsRequest(showOthersStyles: true)])
        XCTAssertEqual(seenDuringRequest, SettingsDTO(showOthersStyles: true))
        XCTAssertEqual(try settings(store), SettingsDTO(showOthersStyles: false))
        live.stop()
    }

    /// My choice for one conversation, like the general switch: shown at once, the answer kept.
    func testAConversationChoiceIsShownAtOnceThenTheAnswerIsKept() async throws {
        let store = try Store.inMemory()
        try store.replaceSettings(SettingsDTO())
        let api = FakeAPIClient()
        var seenDuringRequest: SettingsDTO?
        api.updateConversationSettingsHandler = { id, change in
            seenDuringRequest = try? self.settings(store)
            // Meanwhile, another device turned the general switch on: the server's answer wins.
            return change.applied(to: SettingsDTO(showOthersStyles: true), conversationId: id)
        }
        let live = makeLive(store, api)
        try await live.setShowOthersStyles(false, conversationId: "g")
        XCTAssertEqual(api.conversationSettingsRequests.map { $0.0 }, ["g"])
        XCTAssertEqual(api.conversationSettingsRequests.map { $0.1 }, [ConversationSettingsRequest(showOthersStyles: false)])
        XCTAssertEqual(seenDuringRequest?.othersStylesChoice(in: "g"), false)
        XCTAssertEqual(try settings(store), SettingsDTO(
            showOthersStyles: true, conversations: [ConversationSettingsDTO(conversationId: "g", showOthersStyles: false)]))

        try await live.setShowOthersStyles(nil, conversationId: "g")
        XCTAssertEqual(api.conversationSettingsRequests.last?.1, ConversationSettingsRequest(showOthersStyles: nil))
        XCTAssertEqual(try settings(store), SettingsDTO(showOthersStyles: true), "back to the general switch")
        live.stop()
    }

    func testARefusedConversationChoiceIsUndone() async throws {
        let store = try Store.inMemory()
        try store.replaceSettings(SettingsDTO(showOthersStyles: true))
        let api = FakeAPIClient()
        api.updateConversationSettingsHandler = { _, _ in throw APIError.http(status: 403, code: "not_member", message: "") }
        let live = makeLive(store, api)
        do {
            try await live.setShowOthersStyles(false, conversationId: "g")
            XCTFail("expected an error")
        } catch {
            XCTAssertNotEqual(error as? FeatureUnavailable, .settings)
        }
        XCTAssertEqual(try settings(store), SettingsDTO(showOthersStyles: true))

        // A server older than the per-conversation choice has no such route.
        api.updateConversationSettingsHandler = { _, _ in throw APIError.http(status: 404, code: "not_found", message: "") }
        do {
            try await live.setShowOthersStyles(false, conversationId: "g")
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? FeatureUnavailable, .settings)
        }
        XCTAssertEqual(try settings(store), SettingsDTO(showOthersStyles: true))
        live.stop()
    }

    func testARefusedChangeIsUndone() async throws {
        let store = try Store.inMemory()
        try store.replaceSettings(SettingsDTO(showOthersStyles: false))
        let api = FakeAPIClient()
        api.updateSettingsHandler = { _ in throw APIError.http(status: 500, code: "internal", message: "") }
        let live = makeLive(store, api)
        do {
            try await live.updateSettings(UpdateSettingsRequest(showOthersStyles: true))
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(UserFacingError.message(for: error), "Le serveur a un problème. Réessaie plus tard.")
        }
        XCTAssertEqual(try settings(store), SettingsDTO(showOthersStyles: false))
        live.stop()
    }

    func testAServerWithoutTheRouteIsReported() async throws {
        let store = try Store.inMemory()
        let api = FakeAPIClient()
        api.updateSettingsHandler = { _ in throw APIError.http(status: 404, code: "not_found", message: "") }
        let live = makeLive(store, api)
        do {
            try await live.updateSettings(UpdateSettingsRequest(showOthersStyles: true))
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? FeatureUnavailable, .settings)
            XCTAssertEqual(UserFacingError.message(for: error),
                           "Le serveur ne gère pas encore ce réglage. Réessaie après sa mise à jour.")
        }
        XCTAssertEqual(try settings(store), SettingsDTO())
        live.stop()
    }

    func testAnEmptyChangeIsNeverSent() async throws {
        let api = FakeAPIClient()
        let live = makeLive(try Store.inMemory(), api)
        try await live.updateSettings(UpdateSettingsRequest())
        XCTAssertTrue(api.settingsRequests.isEmpty)
        live.stop()
    }
}
