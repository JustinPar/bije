import GRDB
import XCTest
@testable import BijeKit

private final class Collected: @unchecked Sendable {
    private let lock = NSLock()
    private var _values: [[String]] = []
    var values: [[String]] { lock.withLock { _values } }
    func append(_ ids: [String]) { lock.withLock { _values.append(ids) } }
}

final class BijouStoreTests: XCTestCase {
    private let lea = "8a1f7c2e-3b4d-4e5f-9a6b-7c8d9e0f1a2b"
    private let famille = "c0000000-0000-4000-8000-00000000000a"
    private let bijouId = "b0000000-0000-4000-8000-000000000001"
    private var store: Store!

    override func setUpWithError() throws {
        store = try Store.inMemory()
    }

    /// The `bijou_message` fixture with `edit` applied to its card, decoded again.
    private func cardMessage(_ edit: (inout [String: Any]) -> Void) throws -> MessageDTO {
        var message = try XCTUnwrap(JSONSerialization.jsonObject(with: Fixture.data("bijou_message")) as? [String: Any])
        var card = try XCTUnwrap(message["bijou"] as? [String: Any])
        edit(&card)
        message["bijou"] = card
        return try BijeJSON.decoder().decode(MessageDTO.self, from: JSONSerialization.data(withJSONObject: message))
    }

    private func stored(_ id: String = "a0000000-0000-4000-8000-00000000000e") throws -> BijouCardDTO? {
        try store.reader.read { db in try MessageRecord.fetchOne(db, key: id)?.bijou }
    }

    private func bijou(_ id: String, start: TimeInterval, end: TimeInterval? = nil) -> BijouDTO {
        BijouDTO(id: id, conversationId: "c", ownerId: lea, organizerIds: [lea], title: id,
                 startsAt: Make.t0.addingTimeInterval(start), endsAt: end.map { Make.t0.addingTimeInterval($0) },
                 counts: BijouCounts(going: 1, maybe: 0, invited: 0), createdAt: Make.t0, updatedAt: Make.t0)
    }

    func testFixturesDecode() throws {
        let b: BijouDTO = try Fixture.decode(BijouDTO.self, "bijou")
        XCTAssertEqual(b.title, "Les 30 ans de Rob")
        XCTAssertEqual(b.counts, BijouCounts(going: 1, maybe: 0, invited: 1))
        XCTAssertEqual(b.visibility, .public_)
        XCTAssertEqual(b.myStatus, .going)
        XCTAssertEqual(b.banner, BannerDTO(id: "d0000000-0000-4000-8000-000000000001", width: 1600, height: 900))
        XCTAssertEqual(b.responses.map(\.status), [.going, .invited])
        XCTAssertEqual(b.responses.last?.invitedBy, lea)
        XCTAssertEqual(b.organizerIds, [lea])
        XCTAssertNil(b.cancelledAt)
        let page = try Fixture.decode(BijouPage.self, "bijoux_page")
        XCTAssertEqual(page.items.map(\.id), [bijouId])
        XCTAssertNotNil(page.nextBefore)
        let m = try Fixture.decode(MessageDTO.self, "bijou_message")
        XCTAssertEqual(m.kind, "bijou")
        XCTAssertEqual(m.bijou?.visible, true)
        XCTAssertEqual(m.bijou?.header, "created")
        XCTAssertEqual(m.bijou?.goingPreview, [lea])
        XCTAssertTrue(m.bijou!.hasMyStatus)
        XCTAssertEqual(m.bijou?.myStatus, .going)
        let h = try Fixture.decode(MessageDTO.self, "bijou_message_hidden")
        XCTAssertEqual(h.bijou?.visible, false)
        XCTAssertNil(h.bijou?.location)
        XCTAssertNil(h.bijou?.counts)
        XCTAssertEqual(h.bijou?.goingPreview, [])
        XCTAssertTrue(h.bijou!.hasMyStatus, "an explicit null is still a present key")
        XCTAssertNil(h.bijou?.myStatus)
        let s = try Fixture.decode(BijouSuggestionsResponse.self, "bijou_suggestion").suggestions
        XCTAssertFalse(s[0].yesUserIds.isEmpty)
        XCTAssertEqual(s[0].title, "Bière")
        let f = try Fixture.decode(CalendarFeedDTO.self, "calendar_feed")
        XCTAssertTrue(f.url.hasPrefix("webcal://"))
        XCTAssertTrue(f.httpsUrl.hasPrefix("https://"))
        XCTAssertFalse(f.offered)
    }

    func testConversationCarriesTheBijouId() throws {
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Fixture.data("conversation")) as? [String: Any])
        json["bijou_id"] = bijouId
        let dto = try BijeJSON.decoder().decode(ConversationDTO.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(dto.bijouId, bijouId)
        XCTAssertEqual(ConversationRecord(dto).bijouId, bijouId)
        XCTAssertNil(try Fixture.decode(ConversationDTO.self, "conversation").bijouId, "null for any other conversation")
    }

    func testSharedUpdateKeepsMyStatus() throws {
        try store.insert(message: try cardMessage { _ in })
        let event = try cardMessage { card in
            card.removeValue(forKey: "my_status")
            card["counts"] = ["going": 2, "maybe": 0, "invited": 1]
        }
        XCTAssertFalse(try XCTUnwrap(event.bijou).hasMyStatus)
        try store.insert(message: event)
        let card = try XCTUnwrap(try stored())
        XCTAssertEqual(card.myStatus, .going)
        XCTAssertEqual(card.counts?.going, 2)
        XCTAssertTrue(card.hasMyStatus)
    }

    func testExplicitNullMyStatusClears() throws {
        try store.insert(message: try cardMessage { _ in })
        try store.insert(message: try cardMessage { $0["my_status"] = NSNull() })
        XCTAssertNil(try XCTUnwrap(try stored()).myStatus)
    }

    func testStoredCardRoundTripsWithoutMyStatusKey() throws {
        try store.insert(message: try cardMessage { $0.removeValue(forKey: "my_status") })
        let card = try XCTUnwrap(try stored())
        XCTAssertNil(card.myStatus)
        XCTAssertFalse(card.hasMyStatus, "never known: a later event does not invent one")
        XCTAssertEqual(card.startsAt, try Fixture.decode(MessageDTO.self, "bijou_message").bijou?.startsAt)
    }

    func testApplyMyBijouStatusPatchesEveryCard() throws {
        try store.insert(message: try cardMessage { _ in })
        var other = try cardMessage { _ in }
        other.id = "a0000000-0000-4000-8000-0000000000e2"
        other.conversationId = "c0000000-0000-4000-8000-0000000000e2"
        other.seq = 1
        try store.insert(message: other)
        var another = try cardMessage { $0["id"] = "b0000000-0000-4000-8000-0000000000ff" }
        another.id = "a0000000-0000-4000-8000-0000000000e3"
        another.seq = 2
        try store.insert(message: another)
        try store.applyMyBijouStatus(bijouId: bijouId, status: .maybe)
        XCTAssertEqual(try stored()?.myStatus, .maybe)
        XCTAssertEqual(try stored(other.id)?.myStatus, .maybe)
        XCTAssertEqual(try stored(another.id)?.myStatus, .going, "another Bijou is left alone")
    }

    func testApplyMyBijouStatusPatchesTheListedBijou() throws {
        try store.save(bijoux: [try Fixture.decode(BijouDTO.self, "bijou")])
        try store.applyMyBijouStatus(bijouId: bijouId, status: .declined)
        let all = try store.bijoux(when: .upcoming, now: try XCTUnwrap(Timestamp.parse("2026-10-20T10:00:00Z")))
        XCTAssertEqual(all.first?.myStatus, .declined)
    }

    func testBijouWithoutCardFieldDecodes() throws {
        let m = try cardMessage { _ in }
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Fixture.data("bijou_message")) as? [String: Any])
        json.removeValue(forKey: "bijou")
        let dto = try BijeJSON.decoder().decode(MessageDTO.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(dto.kind, "bijou")
        XCTAssertNil(dto.bijou)
        XCTAssertEqual(dto.body, m.body)
        try store.insert(message: dto)
        XCTAssertNil(try stored(dto.id))
    }

    func testUpcomingAndPastQueries() throws {
        let now = Make.t0
        let hour: TimeInterval = 3600
        // Past by its end, past 6 h after its start without an end, upcoming (and one just before the 6 h).
        let endedEarly = bijou("ended", start: -10 * hour, end: -9 * hour)
        let sixHours = bijou("six", start: -6 * hour)
        let stillOn = bijou("still", start: -5 * hour)
        let later = bijou("later", start: 2 * hour)
        try store.save(bijoux: [later, endedEarly, sixHours, stillOn])
        XCTAssertEqual(try store.bijoux(when: .upcoming, now: now).map(\.id), ["still", "later"])
        XCTAssertEqual(try store.bijoux(when: .past, now: now).map(\.id), ["six", "ended"])
        try store.deleteBijou(id: "still")
        XCTAssertEqual(try store.bijoux(when: .upcoming, now: now).map(\.id), ["later"])
    }

    func testSaveReplacesTheSameBijou() throws {
        var b = bijou("a", start: 3600)
        try store.save(bijoux: [b])
        b.title = "Renamed"
        b.myStatus = .maybe
        try store.save(bijoux: [b])
        let all = try store.bijoux(when: .upcoming, now: Make.t0)
        XCTAssertEqual(all, [b])
    }

    func testObservationSeesTheList() throws {
        let observed = try store.reader.read { db in try Queries.bijoux(db, when: .upcoming, now: Make.t0) }
        XCTAssertEqual(observed, [])
    }

    func testEventsDecodeAndLeaveTheStoreAlone() throws {
        let batch = try Fixture.decode(SyncResponse.self, "sync_events")
        XCTAssertEqual(batch.events[15].payload, .bijouChanged(bijouId))
        XCTAssertEqual(batch.events[16].payload, .bijouSuggestionChanged(famille))
        XCTAssertEqual(batch.events[15].payload.typeName, "bijou.changed")
        try store.applySnapshot(Make.snapshot(messages: [Make.message("m1", in: "g", seq: 1)]), cursor: 10)
        let events = [Make.event(20, .bijouChanged(bijouId), conversation: nil),
                      Make.event(21, .bijouSuggestionChanged("g"), conversation: "g")]
        XCTAssertEqual(try store.apply(events: events, cursor: 21, me: Make.me), .applied)
        XCTAssertEqual(try store.cursor(), 21)
        XCTAssertEqual(try store.bijoux(when: .upcoming).count, 0)
    }

    func testMessagePreviewForBijou() throws {
        try store.applySnapshot(Make.snapshot(), cursor: 1)
        var message = try Fixture.decode(MessageDTO.self, "bijou_message")
        message.conversationId = "g"
        message.seq = 1
        message.authorId = "tom"
        try store.insert(message: message)
        let item = try store.reader.read { db in try Queries.conversationList(db, me: Make.me).first }
        XCTAssertEqual(item?.lastMessage?.text, "💎 Les 30 ans de Rob")
        XCTAssertEqual(Queries.previewText(kind: "bijou", body: "autre", deleted: false), "autre")
        XCTAssertEqual(Queries.previewText(kind: "bijou", body: message.body, deleted: true), "Message supprimé")
    }

    func testBijouIsOverRule() throws {
        let cases = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: Fixture.directory
            .deletingLastPathComponent().appendingPathComponent("cases/bijoux.json"))) as? [String: Any])
        for c in try XCTUnwrap(cases["past"] as? [[String: Any]]) {
            let now = try XCTUnwrap(Timestamp.parse(c["now"] as! String))
            var b = bijou("p", start: 0)
            b.startsAt = try XCTUnwrap(Timestamp.parse(c["starts_at"] as! String))
            b.endsAt = (c["ends_at"] as? String).flatMap(Timestamp.parse)
            XCTAssertEqual(b.isOver(now: now), c["past"] as? Bool, "\(c)")
        }
    }

    func testFormEncodesCreationAndUpdate() throws {
        let start = try XCTUnwrap(Timestamp.parse("2026-10-24T19:00:00Z"))
        var form = BijouForm(clientId: "c1", title: "Brunch", startsAt: start, visibility: .public_,
                             originConversationId: "g", inviteUserIds: ["u1"], inviteOriginMembers: false)
        func json(_ form: BijouForm) throws -> String {
            String(decoding: try BijeJSON.encoder().encode(form), as: UTF8.self)
        }
        XCTAssertEqual(try json(form), #"{"client_id":"c1","invite_origin_members":false,"invite_user_ids":["u1"],"origin_conversation_id":"g","starts_at":"2026-10-24T19:00:00Z","title":"Brunch","visibility":"public"}"#)
        form.clearing = [.location, .endsAt]
        XCTAssertEqual(try json(form.forUpdate), #"{"ends_at":null,"location":null,"starts_at":"2026-10-24T19:00:00Z","title":"Brunch","visibility":"public"}"#)
    }

    func testTheSyncEngineReportsBijouEventsWithoutStoringAnything() async throws {
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        let api = FakeAPIClient()
        api.syncResults = [.success(SyncResponse(events: [Make.event(6, .bijouChanged("b1"), conversation: nil),
                                                          Make.event(7, .bijouChanged("b2"), conversation: nil),
                                                          Make.event(8, .bijouSuggestionChanged("g"), conversation: "g")],
                                                 cursor: 8, hasMore: false))]
        let engine = SyncEngine(api: api, store: store, me: Make.me, outbox: Outbox(api: api, store: store))
        let bijoux = Collected(), suggestions = Collected()
        await engine.setOnBijouChanged { ids in bijoux.append(ids) }
        await engine.setOnBijouSuggestionsChanged { ids in suggestions.append(ids) }
        try await engine.sync()
        XCTAssertEqual(bijoux.values, [["b1", "b2"]])
        XCTAssertEqual(suggestions.values, [["g"]])
        XCTAssertEqual(try store.cursor(), 8)
    }

    /// A `conversation.updated` bundle with `messages` follows the event rule: the reduced cards in it (and only
    /// those) are reported, once, so the Bijou itself is fetched.
    func testTheSyncEngineReportsTheReducedCardsOfAConversationUpdatedBundle() async throws {
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        let api = FakeAPIClient()
        let hidden = try Fixture.decode(MessageDTO.self, "bijou_message_hidden")
        let full = try Fixture.decode(MessageDTO.self, "bijou_message")
        let bundle = ConversationBundle(conversation: Make.conversation(famille, lastSeq: 11), messages: [full, hidden])
        api.syncResults = [.success(SyncResponse(events: [Make.event(6, .conversationUpdated(bundle), conversation: famille)],
                                                 cursor: 6, hasMore: false))]
        let engine = SyncEngine(api: api, store: store, me: Make.me, outbox: Outbox(api: api, store: store))
        let bijoux = Collected()
        await engine.setOnBijouChanged { ids in bijoux.append(ids) }
        try await engine.sync()
        XCTAssertEqual(bijoux.values, [["b0000000-0000-4000-8000-000000000002"]])
    }

    /// The detail page reads one Bijou, past or upcoming; a dropped one reads as nil.
    func testOneBijouById() throws {
        try store.save(bijoux: [bijou("old", start: -86400 * 3), bijou("next", start: 86400)])
        XCTAssertEqual(try store.reader.read { db in try Queries.bijou(db, id: "old") }?.id, "old")
        XCTAssertEqual(try store.reader.read { db in try Queries.bijou(db, id: "next") }?.id, "next")
        try store.deleteBijou(id: "next")
        XCTAssertNil(try store.reader.read { db in try Queries.bijou(db, id: "next") })
    }
}
