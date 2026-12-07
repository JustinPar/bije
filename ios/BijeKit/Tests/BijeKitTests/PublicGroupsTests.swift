import XCTest
@testable import BijeKit

private final class Count: @unchecked Sendable {
    private let lock = NSLock()
    private var _value = 0
    var value: Int { lock.withLock { _value } }
    func increment() { lock.withLock { _value += 1 } }
}

/// Issue #15: public groups, private groups and direct messages, the kind shown in the list. Since 2026-10-20
/// (docs/superpowers/specs/2026-10-20-public-groups-discovery-design.md): the dot of the new groups and the
/// activity of each group.
@MainActor
final class PublicGroupsTests: XCTestCase {
    // MARK: Wire

    func testConversationVisibilityIsPrivateWhenTheServerOmitsIt() throws {
        let decoder = BijeJSON.decoder()
        let old = #"{"id":"g","kind":"group","title":"F","avatar_media_id":null,"last_seq":0,"created_at":"2026-09-28T10:00:00Z"}"#
        XCTAssertEqual(try decoder.decode(ConversationDTO.self, from: Data(old.utf8)).visibility, "private")
        let new = #"{"id":"g","kind":"group","title":"F","avatar_media_id":null,"last_seq":0,"created_at":"2026-09-28T10:00:00Z","visibility":"public"}"#
        let dto = try decoder.decode(ConversationDTO.self, from: Data(new.utf8))
        XCTAssertEqual(dto.visibility, "public")
        XCTAssertEqual(ConversationRecord(dto).conversationKind, .publicGroup)
    }

    func testRequestsSendVisibilityOnlyWhenSet() throws {
        func json(_ value: some Encodable) throws -> String {
            String(decoding: try BijeJSON.encoder().encode(value), as: UTF8.self)
        }
        XCTAssertEqual(try json(CreateConversationRequest(kind: "group", title: "Voisins", memberIds: [], visibility: "public")),
                       #"{"kind":"group","member_ids":[],"title":"Voisins","visibility":"public"}"#)
        XCTAssertEqual(try json(CreateConversationRequest(kind: "direct", title: nil, memberIds: ["u1"])),
                       #"{"kind":"direct","member_ids":["u1"]}"#)
        XCTAssertEqual(try json(UpdateConversationRequest(visibility: "private")), #"{"visibility":"private"}"#)
        XCTAssertEqual(try json(UpdateConversationRequest(title: "V")), #"{"title":"V"}"#, "a rename leaves the visibility alone")
    }

    // MARK: Presentation

    func testKindFromKindAndVisibility() {
        XCTAssertEqual(ConversationKind(kind: "direct", visibility: "private"), .direct)
        XCTAssertEqual(ConversationKind(kind: "direct", visibility: "public"), .direct, "a direct message is never public")
        XCTAssertEqual(ConversationKind(kind: "group", visibility: "private"), .privateGroup)
        XCTAssertEqual(ConversationKind(kind: "group", visibility: "public"), .publicGroup)
        XCTAssertEqual(ConversationKind(kind: "group", visibility: "secret"), .privateGroup, "unknown values are private")
        XCTAssertFalse(ConversationKind.direct.isGroup)
        XCTAssertTrue(ConversationKind.publicGroup.isGroup)
    }

    func testGlyphAndSpokenKind() {
        XCTAssertNil(ConversationKind.direct.systemImage, "a direct message has no glyph: the avatar is enough")
        XCTAssertEqual(ConversationKind.privateGroup.systemImage, "lock.fill")
        XCTAssertNil(ConversationKind.publicGroup.systemImage, "a public group has no glyph either: only private groups are marked")
        XCTAssertEqual(ConversationKind.direct.accessibilityLabel, "message direct")
        XCTAssertEqual(ConversationKind.privateGroup.accessibilityLabel, "groupe privé")
        XCTAssertEqual(ConversationKind.publicGroup.accessibilityLabel, "groupe public")
    }

    func testHelpSentenceAndCreateRule() {
        XCTAssertEqual(GroupVisibility.help(isPublic: true), "Tout le monde sur Bije peut le trouver, le rejoindre et lire tout l'historique.")
        XCTAssertEqual(GroupVisibility.help(isPublic: false), "Seules les personnes que tu ajoutes peuvent y entrer.")
        XCTAssertFalse(GroupVisibility.canCreate(title: "  ", memberCount: 2, isPublic: true), "a name is needed")
        XCTAssertFalse(GroupVisibility.canCreate(title: "Voisins", memberCount: 0, isPublic: false), "a private group needs someone")
        XCTAssertTrue(GroupVisibility.canCreate(title: "Voisins", memberCount: 0, isPublic: true), "others will join a public one")
        XCTAssertTrue(GroupVisibility.canCreate(title: "Voisins", memberCount: 1, isPublic: false))
    }

    func testMemberCountIsSingularUpToOne() {
        XCTAssertEqual(MessageText.memberCount(0), "0 membre")
        XCTAssertEqual(MessageText.memberCount(1), "1 membre")
        XCTAssertEqual(MessageText.memberCount(2), "2 membres")
    }

    // MARK: Activity

    /// Shared cases of a group's activity (`contract/cases/public_groups.json`, read by every client).
    func testSharedActivityCases() throws {
        struct Cases: Decodable {
            struct Activity: Decodable {
                let name: String
                let messages_per_month: Int
                let last_message_at: String?
                let text: String
            }
            struct LastMessage: Decodable {
                let name: String
                let now: String
                let time_zone: String
                let last_message_at: String
                let text: String
            }
            struct Bars: Decodable {
                let name: String
                let activity: [Int]
                let heights: [Double]
            }
            let activity_text: [Activity]
            let last_message_text: [LastMessage]
            let bars: [Bars]
        }
        let url = Fixture.directory.deletingLastPathComponent().appendingPathComponent("cases/public_groups.json")
        let cases = try JSONDecoder().decode(Cases.self, from: Data(contentsOf: url))
        XCTAssertFalse(cases.activity_text.isEmpty)
        XCTAssertFalse(cases.last_message_text.isEmpty)
        XCTAssertFalse(cases.bars.isEmpty)
        for item in cases.activity_text {
            let last = try item.last_message_at.map { try XCTUnwrap(Timestamp.parse($0), item.name) }
            XCTAssertEqual(PublicGroupActivity.activityText(messagesPerMonth: item.messages_per_month, lastMessageAt: last),
                           item.text, item.name)
        }
        for item in cases.last_message_text {
            let zone = try XCTUnwrap(TimeZone(identifier: item.time_zone), item.name)
            let last = try XCTUnwrap(Timestamp.parse(item.last_message_at), item.name)
            let now = try XCTUnwrap(Timestamp.parse(item.now), item.name)
            XCTAssertEqual(PublicGroupActivity.lastMessageText(last, now: now, timeZone: zone), item.text, item.name)
        }
        for item in cases.bars {
            let heights = PublicGroupActivity.activityBars(item.activity)
            XCTAssertEqual(heights.count, item.heights.count, item.name)
            for (height, expected) in zip(heights, item.heights) {
                XCTAssertEqual(height, expected, accuracy: 1e-9, item.name)
            }
        }
    }

    func testTheMemberCountLineSaysWhenTheLastMessageWas() throws {
        let paris = try XCTUnwrap(TimeZone(identifier: "Europe/Paris"))
        let now = try XCTUnwrap(Timestamp.parse("2026-10-20T10:00:00Z"))
        let yesterday = Timestamp.parse("2026-10-19T08:00:00Z")
        XCTAssertEqual(PublicGroupActivity.details(memberCount: 12, messagesPerMonth: 30, lastMessageAt: yesterday,
                                                   now: now, timeZone: paris), "12 membres · dernier message hier")
        XCTAssertEqual(PublicGroupActivity.details(memberCount: 1, messagesPerMonth: 0, lastMessageAt: nil,
                                                   now: now, timeZone: paris), "1 membre", "no message yet")
        XCTAssertEqual(PublicGroupActivity.details(memberCount: 2, messagesPerMonth: nil, lastMessageAt: yesterday,
                                                   now: now, timeZone: paris), "2 membres", "a server older than the activity")
        XCTAssertEqual(PublicGroupActivity.activityText(messagesPerMonth: 3, lastMessageAt: now).unicodeScalars.prefix(2)
            .map(\.value), [0x2248, 0x20], "« ≈ » then a plain space")
        XCTAssertEqual(PublicGroupActivity.activityBars([]), [], "whatever length the server sends")
        XCTAssertEqual(PublicGroupActivity.activityBars([0, 3]), [0, 1])
    }

    // MARK: Store

    func testListAndDetailsExposeTheKind() throws {
        let store = try Store.inMemory()
        var snapshot = Make.snapshot()
        snapshot.conversations[0].visibility = "public"
        snapshot.conversations.append(Make.conversation("d", kind: "direct"))
        snapshot.conversations.append(Make.conversation("p", title: "Privé"))
        snapshot.members += [Make.member("d", Make.me), Make.member("d", "tom"), Make.member("p", Make.me)]
        try store.applySnapshot(snapshot, cursor: 5)
        let kinds = try store.reader.read { db in
            Dictionary(uniqueKeysWithValues: try Queries.conversationList(db, me: Make.me).map { ($0.id, $0.kind) })
        }
        XCTAssertEqual(kinds, ["g": .publicGroup, "p": .privateGroup, "d": .direct])
        let details = try store.reader.read { db in try Queries.conversationDetails(db, conversationId: "g", me: Make.me) }
        XCTAssertEqual(details?.kind, .publicGroup)
    }

    // MARK: Actions

    func testCreatingAPublicGroupSendsTheVisibility() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        let api = FakeAPIClient()
        var created = Make.conversation("v", title: "Voisins")
        created.visibility = "public"
        api.createResult = .success(ConversationWithMembers(conversation: created, members: [Make.member("v", Make.me, role: "admin")]))
        let live = makeLive(store: store, api: api)
        let id = try await live.createConversation(kind: "group", title: "Voisins", memberIds: [], isPublic: true)
        XCTAssertEqual(id, "v")
        XCTAssertEqual(api.createRequests.last?.visibility, "public")
        XCTAssertEqual(api.createRequests.last?.memberIds, [])
        XCTAssertEqual(try conversation(store, "v")?.visibility, "public")
        live.stop()
    }

    func testAPrivateGroupLeavesTheVisibilityOut() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        let api = FakeAPIClient()
        api.createResult = .success(ConversationWithMembers(conversation: Make.conversation("v"), members: []))
        let live = makeLive(store: store, api: api)
        _ = try await live.createConversation(kind: "group", title: "Voisins", memberIds: ["tom"])
        XCTAssertNil(api.createRequests.last?.visibility)
        live.stop()
    }

    /// A server older than #15 ignores the field: the group exists, private, and the user is told.
    func testAnOldServerCreatingAPrivateGroupIsReported() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        let api = FakeAPIClient()
        api.createResult = .success(ConversationWithMembers(conversation: Make.conversation("v"), members: []))
        let live = makeLive(store: store, api: api)
        do {
            _ = try await live.createConversation(kind: "group", title: "Voisins", memberIds: [], isPublic: true)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? FeatureUnavailable, .visibility)
            XCTAssertEqual(UserFacingError.message(for: error), "Le serveur ne gère pas encore ce réglage. Réessaie après sa mise à jour.")
        }
        XCTAssertNotNil(try conversation(store, "v"), "saved anyway: the group was created")
        live.stop()
    }

    func testJoiningSavesTheGroupLikeACreationThenSyncs() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        let api = FakeAPIClient()
        var group = Make.conversation("v", title: "Voisins")
        group.visibility = "public"
        api.joinResult = .success(ConversationWithMembers(conversation: group, members: [
            Make.member("v", "tom", role: "admin"), Make.member("v", Make.me),
        ]))
        let live = makeLive(store: store, api: api)
        let id = try await live.joinPublicGroup(id: "v")
        XCTAssertEqual(id, "v")
        XCTAssertTrue(api.calls.contains("join:v"))
        XCTAssertTrue(api.calls.contains { $0.hasPrefix("sync:") }, "then a sync brings the bundle")
        let listed = try await store.reader.read { db in try Queries.conversationList(db, me: Make.me) }
        XCTAssertEqual(listed.first { $0.id == "v" }?.kind, .publicGroup, "in my list at once")
        live.stop()
    }

    func testJoiningAGroupNoLongerPublicSaysSo() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        let api = FakeAPIClient()
        api.joinResult = .failure(APIError.http(status: 404, code: "not_found", message: "conversation not found"))
        let live = makeLive(store: store, api: api)
        do {
            _ = try await live.joinPublicGroup(id: "v")
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(UserFacingError.joinMessage(for: error), "Ce groupe n'est plus public.")
        }
        XCTAssertEqual(UserFacingError.joinMessage(for: APIError.transport(.notConnectedToInternet)), "Pas de connexion au serveur.")
        XCTAssertNil(try conversation(store, "v"))
        live.stop()
    }

    func testPublicGroupsAreReadOnline() async throws {
        let store = try Store.inMemory()
        let api = FakeAPIClient()
        api.publicResult = .success([PublicConversationDTO(id: "v", title: "Voisins", memberCount: 2, isMember: false)])
        let live = makeLive(store: store, api: api)
        let groups = try await live.publicGroups().conversations
        XCTAssertEqual(groups.map(\.title), ["Voisins"])
        XCTAssertEqual(api.calls, ["publicConversations"])
        live.stop()
    }

    // MARK: The dot of the new groups

    func testTheEventIsDecodedAndStoresNothing() throws {
        let json = #"{"events":[{"id":12,"conversation_id":null,"type":"public_groups.changed","payload":{},"created_at":"2026-10-20T10:00:00Z"}],"snapshot":null,"cursor":12,"has_more":false}"#
        let response = try BijeJSON.decoder().decode(SyncResponse.self, from: Data(json.utf8))
        XCTAssertEqual(response.events.first?.payload, .publicGroupsChanged)
        XCTAssertEqual(response.events.first?.type, "public_groups.changed")
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        XCTAssertEqual(try store.apply(events: response.events, cursor: 12, me: Make.me), .applied)
        XCTAssertEqual(try store.cursor(), 12)
    }

    func testTheSyncEngineReportsAChangeOncePerBatch() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        let api = FakeAPIClient()
        api.syncResults = [.success(SyncResponse(events: [Make.event(6, .publicGroupsChanged, conversation: nil),
                                                          Make.event(7, .publicGroupsChanged, conversation: nil)], cursor: 7)),
                           .success(SyncResponse(cursor: 8))]
        let engine = SyncEngine(api: api, store: store, me: Make.me, outbox: Outbox(api: api, store: store))
        let changes = Count()
        await engine.setOnPublicGroupsChanged { changes.increment() }
        try await engine.sync()
        XCTAssertEqual(changes.value, 1)
        try await engine.sync()
        XCTAssertEqual(changes.value, 1, "nothing changed")
    }

    func testTheDotIsReadAfterTheStartAndAgainOnEachChange() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        let api = FakeAPIClient()
        api.publicResult = .success([newGroup(true)])
        let live = makeLive(store: store, api: api)
        XCTAssertFalse(live.hasNewPublicGroups)
        live.start()
        await waitUntil("the dot read after the first sync") { live.hasNewPublicGroups }
        XCTAssertEqual(count(api, "publicConversations"), 1)

        // Seen from another of my devices: the server says so, and nothing is new any more.
        api.publicResult = .success([newGroup(false)])
        api.syncResults = [.success(SyncResponse(events: [Make.event(6, .publicGroupsChanged, conversation: nil)], cursor: 6))]
        await live.syncNow()
        await waitUntil("the dot read again") { !live.hasNewPublicGroups }
        XCTAssertEqual(count(api, "publicConversations"), 2)

        await live.syncNow()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(count(api, "publicConversations"), 2, "a sync without the event reads nothing")
        live.stop()
    }

    func testTheListLoadedClearsTheDotAtOnceAndRecordsTheVisit() async throws {
        let api = FakeAPIClient()
        api.publicResult = .success([newGroup(true)])
        let live = makeLive(store: try Store.inMemory(), api: api)
        await live.readNewPublicGroups()
        XCTAssertTrue(live.hasNewPublicGroups)
        live.markPublicGroupsSeen()
        XCTAssertFalse(live.hasNewPublicGroups, "out before the server answers")
        await waitUntil("the visit sent") { api.calls.contains("publicGroupsSeen") }

        // A server older than the feature refuses the visit: nothing to show.
        api.publicSeenResult = .failure(APIError.http(status: 404, code: "not_found", message: ""))
        live.markPublicGroupsSeen()
        await waitUntil("sent again") { self.count(api, "publicGroupsSeen") == 2 }
        XCTAssertFalse(live.hasNewPublicGroups)
        live.stop()
    }

    /// The visit is recorded as of the list seen: a group made public meanwhile stays new on the server.
    func testTheVisitIsRecordedAsOfTheListSeen() async throws {
        let api = FakeAPIClient()
        api.publicResult = .success([newGroup(true)])
        api.publicListedAt = "2026-10-20T09:15:02.123456Z"
        let live = makeLive(store: try Store.inMemory(), api: api)
        let page = try await live.publicGroups()
        live.markPublicGroupsSeen(listedAt: page.listedAt)
        await waitUntil("the visit sent") { api.calls.contains("publicGroupsSeen") }
        XCTAssertEqual(api.publicSeenListedAt, ["2026-10-20T09:15:02.123456Z"])
        live.stop()
    }

    /// A snapshot skips the events, a `public_groups.changed` among them: the dot is read again after it,
    /// like Android.
    func testASnapshotReadsTheDotAgain() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        let api = FakeAPIClient()
        api.publicResult = .success([newGroup(false)])
        let live = makeLive(store: store, api: api)
        live.start()
        await waitUntil("the dot read after the first sync") { self.count(api, "publicConversations") == 1 }
        XCTAssertFalse(live.hasNewPublicGroups)

        api.publicResult = .success([newGroup(true)])
        api.syncResults = [.success(SyncResponse(snapshot: Make.snapshot(), cursor: 9))]
        await live.syncNow()
        await waitUntil("the dot read again after the snapshot") { live.hasNewPublicGroups }
        XCTAssertEqual(count(api, "publicConversations"), 2)
        live.stop()
    }

    /// The dot read just before the list loaded must not light it again.
    func testAnAnswerReadBeforeTheVisitIsDropped() async throws {
        let api = FakeAPIClient()
        api.publicResult = .success([newGroup(true)])
        let (gate, open) = AsyncStream.makeStream(of: Void.self)
        api.publicInFlight = { for await _ in gate { return } }
        let live = makeLive(store: try Store.inMemory(), api: api)
        let read = Task { await live.readNewPublicGroups() }
        await waitUntil("the read in flight") { api.calls.contains("publicConversations") }
        live.markPublicGroupsSeen()
        open.yield()
        await read.value
        XCTAssertFalse(live.hasNewPublicGroups)
        live.stop()
    }

    func testAFailedReadKeepsTheDotAndReadsAgainAfterTheNextSync() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        let api = FakeAPIClient()
        api.publicResult = .success([newGroup(true)])
        let live = makeLive(store: store, api: api)
        await live.readNewPublicGroups()
        XCTAssertTrue(live.hasNewPublicGroups)
        api.publicResult = .failure(APIError.transport(.notConnectedToInternet))
        await live.readNewPublicGroups()
        XCTAssertTrue(live.hasNewPublicGroups, "kept as it was")
        api.publicResult = .success([newGroup(false)])
        await live.syncNow()
        await waitUntil("read again after the sync") { !live.hasNewPublicGroups }
        XCTAssertEqual(count(api, "publicConversations"), 3)
        live.stop()
    }

    func testAnOlderServerNeverShowsTheDot() async throws {
        let api = FakeAPIClient()
        api.publicResult = .success([PublicConversationDTO(id: "v", title: "Voisins", memberCount: 2, isMember: false)])
        let live = makeLive(store: try Store.inMemory(), api: api)
        await live.readNewPublicGroups()
        XCTAssertFalse(live.hasNewPublicGroups, "no `is_new`")
        api.publicResult = .failure(APIError.http(status: 404, code: "not_found", message: ""))
        await live.readNewPublicGroups()
        XCTAssertFalse(live.hasNewPublicGroups)
        XCTAssertFalse(live.newPublicGroupsDue, "older than public groups: not read again")
        live.stop()
    }

    /// In the background (a silent push), the change waits for the foreground.
    func testAChangeInTheBackgroundIsReadInTheForeground() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        let api = FakeAPIClient()
        api.publicResult = .success([newGroup(true)])
        let live = makeLive(store: store, api: api)
        live.start()
        await waitUntil("the dot read after the first sync") { live.hasNewPublicGroups }
        live.enterBackground()
        api.publicResult = .success([newGroup(false)])
        live.publicGroupsChanged()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(count(api, "publicConversations"), 1, "not read in the background")
        XCTAssertTrue(live.hasNewPublicGroups)
        live.enterForeground()
        await waitUntil("read in the foreground") { !live.hasNewPublicGroups }
        XCTAssertEqual(count(api, "publicConversations"), 2)
        live.stop()
    }

    func testSetVisibilitySendsTheValue() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        let api = FakeAPIClient()
        api.conversationHandler = { id, request in
            var conversation = Make.conversation(id)
            conversation.visibility = request.visibility ?? "private"
            return conversation
        }
        let live = makeLive(store: store, api: api)
        try await live.setVisibility(conversationId: "g", isPublic: true)
        XCTAssertEqual(api.conversationRequests.last?.1, UpdateConversationRequest(visibility: "public"))
        try await live.setVisibility(conversationId: "g", isPublic: false)
        XCTAssertEqual(api.conversationRequests.last?.1, UpdateConversationRequest(visibility: "private"))
        live.stop()
    }

    /// An older server ignores the field and answers without it, read as private.
    func testAServerWithoutVisibilityIsReported() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        let live = makeLive(store: store, api: FakeAPIClient())
        do {
            try await live.setVisibility(conversationId: "g", isPublic: true)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? FeatureUnavailable, .visibility)
        }
        live.stop()
    }

    // MARK: Helpers

    private func newGroup(_ isNew: Bool) -> PublicConversationDTO {
        PublicConversationDTO(id: "v", title: "Voisins", memberCount: 2, isMember: false, isNew: isNew)
    }

    private func count(_ api: FakeAPIClient, _ call: String) -> Int { api.calls.filter { $0 == call }.count }

    private func conversation(_ store: Store, _ id: String) throws -> ConversationRecord? {
        try store.reader.read { db in try ConversationRecord.fetchOne(db, key: id) }
    }

    private func makeLive(store: Store, api: FakeAPIClient) -> LiveSession {
        LiveSession(me: Make.me, serverURL: URL(string: "http://localhost:8080")!, store: store, api: api,
                    tokens: InMemoryTokenStore("tok"), socket: FakeSocketClient(), connectivity: ConnectivityMonitor(),
                    networkUpdates: AsyncStream { _ in })
    }
}
