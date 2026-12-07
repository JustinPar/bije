import XCTest
@testable import BijeKit

private final class Seen: @unchecked Sendable {
    private let lock = NSLock()
    private var _values: [[String]] = []
    var values: [[String]] { lock.withLock { _values } }
    func append(_ ids: [String]) { lock.withLock { _values.append(ids) } }
}

/// The AI memory of a group (docs/superpowers/specs/2026-10-15-ai-memory-design.md).
@MainActor
final class AiMemoryTests: XCTestCase {
    func testConversationDecodesTheSwitchOrNothing() throws {
        let old = #"{"id":"g","kind":"group","title":"F","avatar_media_id":null,"last_seq":0,"created_at":"2026-09-28T10:00:00Z"}"#
        XCTAssertNil(try BijeJSON.decoder().decode(ConversationDTO.self, from: Data(old.utf8)).aiMemoryEnabled, "an older server")
        let new = #"{"id":"g","kind":"group","title":"F","avatar_media_id":null,"last_seq":0,"created_at":"2026-09-28T10:00:00Z","ai_memory_enabled":true}"#
        let dto = try BijeJSON.decoder().decode(ConversationDTO.self, from: Data(new.utf8))
        XCTAssertEqual(dto.aiMemoryEnabled, true)
        XCTAssertEqual(ConversationRecord(dto).aiMemoryEnabled, true)
    }

    func testTheSwitchIsStored() throws {
        let store = try Store.inMemory()
        var group = Make.conversation("g")
        group.aiMemoryEnabled = true
        var snapshot = Make.snapshot()
        snapshot.conversations = [group]
        try store.applySnapshot(snapshot, cursor: 5)
        let stored = try store.reader.read { db in try ConversationRecord.fetchOne(db, key: "g") }
        XCTAssertEqual(stored?.aiMemoryEnabled, true)
    }

    func testTheEventIsDecodedAndStoresNothing() throws {
        let json = #"{"events":[{"id":12,"conversation_id":"g","type":"ai_memory.changed","payload":{"conversation_id":"g"},"created_at":"2026-10-15T10:00:00Z"}],"snapshot":null,"cursor":12,"has_more":false}"#
        let response = try BijeJSON.decoder().decode(SyncResponse.self, from: Data(json.utf8))
        XCTAssertEqual(response.events.first?.payload, .aiMemoryChanged("g"))
        XCTAssertEqual(response.events.first?.type, "ai_memory.changed")
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        XCTAssertEqual(try store.apply(events: response.events, cursor: 12, me: Make.me), .applied)
        XCTAssertEqual(try store.cursor(), 12)
    }

    func testTheSyncEngineReportsTheGroupsWhoseMemoryChanged() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        let api = FakeAPIClient()
        api.syncResults = [.success(SyncResponse(events: [Make.event(6, .aiMemoryChanged("g"), conversation: "g"),
                                                          Make.event(7, .aiMemoryChanged("h"), conversation: "h")],
                                                 cursor: 7, hasMore: false))]
        let engine = SyncEngine(api: api, store: store, me: Make.me, outbox: Outbox(api: api, store: store))
        let seen = Seen()
        await engine.setOnAiMemoryChanged { ids in seen.append(ids) }
        try await engine.sync()
        XCTAssertEqual(seen.values, [["g", "h"]], "an unknown group is reported too: the event stores nothing")
    }

    func testTheSessionCountsTheChangesPerGroup() {
        let live = makeLive(store: try! Store.inMemory(), api: FakeAPIClient())
        XCTAssertEqual(live.aiMemoryRevisions, [:])
        live.aiMemoryChanged(["g", "g", "h"])
        XCTAssertEqual(live.aiMemoryRevisions, ["g": 2, "h": 1])
        live.stop()
    }

    func testTheSwitchSendsTheBackfillOnlyWhenSwitchingOn() async throws {
        func json(_ value: UpdateConversationRequest) throws -> String {
            String(decoding: try BijeJSON.encoder().encode(value), as: UTF8.self)
        }
        XCTAssertEqual(try json(UpdateConversationRequest(aiMemoryEnabled: true, aiMemoryBackfill: true)),
                       #"{"ai_memory_backfill":true,"ai_memory_enabled":true}"#)
        XCTAssertEqual(try json(UpdateConversationRequest(aiMemoryEnabled: false)), #"{"ai_memory_enabled":false}"#)

        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        let api = FakeAPIClient()
        api.conversationHandler = { id, request in
            var conversation = Make.conversation(id)
            conversation.aiMemoryEnabled = request.aiMemoryEnabled
            return conversation
        }
        let live = makeLive(store: store, api: api)
        try await live.setAiMemory(conversationId: "g", enabled: true, backfill: true)
        try await live.setAiMemory(conversationId: "g", enabled: true, backfill: false)
        try await live.setAiMemory(conversationId: "g", enabled: false, backfill: true)
        XCTAssertEqual(api.conversationRequests.map(\.1), [
            UpdateConversationRequest(aiMemoryEnabled: true, aiMemoryBackfill: true),
            UpdateConversationRequest(aiMemoryEnabled: true),
            UpdateConversationRequest(aiMemoryEnabled: false),
        ])
        live.stop()
    }

    func testAnOlderServerIsReported() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        let api = FakeAPIClient()
        api.aiMemoryResult = .failure(APIError.http(status: 404, code: "not_found", message: "no route"))
        let live = makeLive(store: store, api: api)
        do {
            try await live.setAiMemory(conversationId: "g", enabled: true, backfill: false)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? FeatureUnavailable, .aiMemory)
            XCTAssertEqual(UserFacingError.message(for: error), AiMemoryText.unavailable)
        }
        do {
            _ = try await live.aiMemory(conversationId: "g")
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? FeatureUnavailable, .aiMemory)
        }
        live.stop()
    }

    /// A refusal (no longer admin) stays what it is: the screen shows it and the switch goes back.
    func testARefusedSwitchIsReportedAsIs() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        let api = FakeAPIClient()
        api.updateConversationError = APIError.http(status: 403, code: "not_admin", message: "only admins can do this")
        let live = makeLive(store: store, api: api)
        do {
            try await live.setAiMemory(conversationId: "g", enabled: true, backfill: false)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual((error as? APIError)?.code, "not_admin")
        }
        live.stop()
    }

    func testNumbersAndDates() {
        XCTAssertEqual(AiMemoryText.grouped(999), "999")
        XCTAssertEqual(AiMemoryText.grouped(1200), "1\u{202F}200")
        XCTAssertEqual(AiMemoryText.grouped(2_000_000), "2\u{202F}000\u{202F}000")
        XCTAssertEqual(AiMemoryText.backfill(AiMemoryBackfill(done: 1200, total: 2000)), "L'IA lit l'historique… 1\u{202F}200 / 2\u{202F}000")
        let now = Date(timeIntervalSince1970: 1_792_000_000)
        func ago(_ days: Double) -> String { AiMemoryText.age(now.addingTimeInterval(-days * 86_400), now: now) }
        XCTAssertEqual(ago(0.5), "aujourd'hui")
        XCTAssertEqual(ago(-2), "aujourd'hui", "a date ahead of the phone's clock")
        XCTAssertEqual(ago(1.2), "hier")
        XCTAssertEqual(ago(3), "il y a 3 jours")
        XCTAssertEqual(ago(8), "il y a 1 semaine")
        XCTAssertEqual(ago(15), "il y a 2 semaines")
        XCTAssertEqual(ago(65), "il y a 2 mois")
        XCTAssertEqual(ago(400), "il y a 1 an")
        XCTAssertEqual(ago(800), "il y a 2 ans")
    }

    func testTheDisabledText() {
        XCTAssertEqual(AiMemoryText.disabled, "La mémoire de l'IA est désactivée.")
    }

    func testSectionsGroupPeopleAndHideEmptyOnes() {
        let t = Date(timeIntervalSince1970: 1_792_000_000)
        let item = { (id: String) in AiMemoryItem(id: id, text: "Ligne \(id)", updatedAt: t) }
        let memory = AiMemoryResponse(enabled: true, people: [AiMemoryPerson(userId: "tom", items: [item("1"), item("2")]),
                                                              AiMemoryPerson(userId: "gone", items: [item("3")])],
                                      topics: [], dynamics: [item("4")])
        let sections = AiMemoryLayout.sections(memory, names: ["tom": "Tom"])
        XCTAssertEqual(sections.map(\.title), ["Les gens", "Ambiance du groupe"], "no empty « Sujets en cours »")
        XCTAssertEqual(sections[0].groups.map(\.subtitle), ["Tom", "?"])
        XCTAssertEqual(sections[0].groups[0].items.map(\.id), ["1", "2"])
        XCTAssertEqual(sections[1].groups.map(\.subtitle), [nil])
        XCTAssertEqual(AiMemoryLayout.sections(AiMemoryResponse(enabled: true), names: [:]), [])
    }

    // MARK: Helpers

    func makeLive(store: Store, api: FakeAPIClient) -> LiveSession {
        LiveSession(me: Make.me, serverURL: URL(string: "http://localhost:8080")!, store: store, api: api,
                    tokens: InMemoryTokenStore("tok"), socket: FakeSocketClient(), connectivity: ConnectivityMonitor(),
                    networkUpdates: AsyncStream { _ in })
    }
}
