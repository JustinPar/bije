import XCTest
@testable import BijeKit

/// A group's picture can be an emoji instead of a photo (2026-10-30): same rights as the photo, and the server keeps
/// only one of the two.
@MainActor
final class GroupEmojiTests: XCTestCase {
    // MARK: Wire

    func testConversationDecodesWithAndWithoutTheKey() throws {
        let decoder = BijeJSON.decoder()
        let withEmoji = #"{"id":"g","kind":"group","title":"Famille","avatar_media_id":null,"avatar_emoji":"🏡","last_seq":3,"created_at":"2026-09-28T10:00:00Z"}"#
        XCTAssertEqual(try decoder.decode(ConversationDTO.self, from: Data(withEmoji.utf8)).avatarEmoji, "🏡")
        let removed = #"{"id":"g","kind":"group","title":"Famille","avatar_media_id":null,"avatar_emoji":null,"last_seq":3,"created_at":"2026-09-28T10:00:00Z"}"#
        XCTAssertNil(try decoder.decode(ConversationDTO.self, from: Data(removed.utf8)).avatarEmoji)
        let missing = #"{"id":"g","kind":"group","title":"Famille","last_seq":3,"created_at":"2026-09-28T10:00:00Z"}"#
        XCTAssertNil(try decoder.decode(ConversationDTO.self, from: Data(missing.utf8)).avatarEmoji,
                     "a server older than the feature: no emoji")
        let publicGroup = #"{"id":"v","title":"Voisins","avatar_media_id":null,"avatar_emoji":"🏡","member_count":2,"is_member":false}"#
        XCTAssertEqual(try decoder.decode(PublicConversationDTO.self, from: Data(publicGroup.utf8)).avatarEmoji, "🏡")
    }

    func testUpdateRequestSendsTheEmojiOrRemovesBoth() throws {
        func json(_ value: UpdateConversationRequest) throws -> String {
            String(decoding: try BijeJSON.encoder().encode(value), as: UTF8.self)
        }
        XCTAssertEqual(try json(UpdateConversationRequest(avatarEmoji: .set("🏡"))), #"{"avatar_emoji":"🏡"}"#)
        XCTAssertEqual(try json(UpdateConversationRequest(avatar: .remove, avatarEmoji: .remove)),
                       #"{"avatar_emoji":null,"avatar_media_id":null}"#, "removes whichever is set")
        XCTAssertEqual(try json(UpdateConversationRequest(avatar: .set("p1"))), #"{"avatar_media_id":"p1"}"#,
                       "a photo leaves the emoji out: the server removes it")
        XCTAssertEqual(try json(UpdateConversationRequest(title: "V")), #"{"title":"V"}"#, "absent when unchanged")
    }

    // MARK: Store

    func testGroupEmojiRoundTripsThroughTheStore() throws {
        let store = try Store.inMemory()
        var snapshot = Make.snapshot()
        snapshot.conversations[0].avatarEmoji = "🏡"
        snapshot.conversations.append(Make.conversation("d", kind: "direct"))
        snapshot.members += [Make.member("d", Make.me), Make.member("d", "tom")]
        try store.applySnapshot(snapshot, cursor: 5)
        XCTAssertEqual(try details(store)?.avatarEmoji, "🏡")
        XCTAssertNil(try details(store)?.avatarMediaId)
        XCTAssertNil(try details(store, "d")?.avatarEmoji, "a direct conversation: the other person's avatar")

        let listed = try store.reader.read { db in try Queries.conversationList(db, me: Make.me) }
        XCTAssertEqual(listed.first { $0.id == "g" }?.avatarEmoji, "🏡", "the list row shows the group's emoji")
        XCTAssertNil(listed.first { $0.id == "d" }?.avatarEmoji)
        let targets = ShareTargets(serverURL: URL(string: "https://bije.example")!, me: Make.me, items: listed)
        XCTAssertEqual(targets.conversations.first { $0.id == "g" }?.avatarEmoji, "🏡", "the share extension draws it too")
        XCTAssertEqual(try JSONDecoder().decode(ShareTargets.self, from: try JSONEncoder().encode(targets)), targets)
        let candidates = try store.reader.read { db in try Queries.bijouInviteGroups(db, me: Make.me) }
        XCTAssertEqual(BijouInviteGroups.groups(candidates, me: Make.me).first?.avatarEmoji, "🏡",
                       "the groups offered to a Bijou's guests too")

        var changed = Make.conversation("g")
        changed.avatarMediaId = "p1"
        _ = try store.apply(events: [Make.event(6, .conversationUpdated(ConversationBundle(conversation: changed)),
                                                conversation: "g")], cursor: 6, me: Make.me)
        XCTAssertEqual(try details(store)?.avatarMediaId, "p1", "a photo replaces the emoji")
        XCTAssertNil(try details(store)?.avatarEmoji)

        changed.avatarMediaId = nil
        changed.avatarEmoji = "🎉"
        _ = try store.apply(events: [Make.event(7, .conversationUpdated(ConversationBundle(conversation: changed)),
                                                conversation: "g")], cursor: 7, me: Make.me)
        XCTAssertEqual(try details(store)?.avatarEmoji, "🎉", "conversation.updated brings the new emoji")

        changed.avatarEmoji = nil
        _ = try store.apply(events: [Make.event(8, .conversationUpdated(ConversationBundle(conversation: changed)),
                                                conversation: "g")], cursor: 8, me: Make.me)
        XCTAssertNil(try details(store)?.avatarEmoji, "removed: back to the group icon")
    }

    // MARK: Session

    func testSettingTheGroupEmojiPatchesItAndRemovingClearsBoth() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        let api = FakeAPIClient()
        api.conversationHandler = { id, request in
            var conversation = Make.conversation(id)
            if case .set(let emoji) = request.avatarEmoji { conversation.avatarEmoji = emoji }
            return conversation
        }
        let live = makeLive(store: store, api: api)
        try await live.setGroupEmoji(conversationId: "g", emoji: "🏡")
        XCTAssertFalse(api.calls.contains("upload:avatar"), "nothing to upload")
        XCTAssertEqual(api.conversationRequests.last?.0, "g")
        XCTAssertEqual(api.conversationRequests.last?.1, UpdateConversationRequest(avatarEmoji: .set("🏡")))

        try await live.removeGroupPhoto(conversationId: "g")
        XCTAssertEqual(api.conversationRequests.last?.1, UpdateConversationRequest(avatar: .remove, avatarEmoji: .remove))
        live.stop()
    }

    /// A server that ignores `avatar_emoji` answers without it: « not supported yet ».
    func testAServerWithoutGroupEmojisIsReported() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        let live = makeLive(store: store, api: FakeAPIClient())
        do {
            try await live.setGroupEmoji(conversationId: "g", emoji: "🏡")
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? FeatureUnavailable, .groupEmoji)
            XCTAssertEqual(UserFacingError.message(for: error),
                           "Le serveur ne gère pas encore ce réglage. Réessaie après sa mise à jour.")
        }
        live.stop()
    }

    // MARK: Helpers

    private func details(_ store: Store, _ id: String = "g") throws -> ConversationDetails? {
        try store.reader.read { db in try Queries.conversationDetails(db, conversationId: id, me: Make.me) }
    }

    private func makeLive(store: Store, api: FakeAPIClient) -> LiveSession {
        LiveSession(me: Make.me, serverURL: URL(string: "http://localhost:8080")!, store: store, api: api,
                    tokens: InMemoryTokenStore("tok"), socket: FakeSocketClient(), connectivity: ConnectivityMonitor(),
                    networkUpdates: AsyncStream { _ in })
    }
}
