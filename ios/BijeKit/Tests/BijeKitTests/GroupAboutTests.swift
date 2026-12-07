import XCTest
@testable import BijeKit

/// Issue #95: a group's description and instructions for @ia.
@MainActor
final class GroupAboutTests: XCTestCase {
    func testConversationDecodesWithAndWithoutTheKeys() throws {
        let old = #"{"id":"g","kind":"group","title":"F","avatar_media_id":null,"last_seq":0,"created_at":"2026-09-28T10:00:00Z"}"#
        XCTAssertNil(try BijeJSON.decoder().decode(ConversationDTO.self, from: Data(old.utf8)).description)
        let new = #"{"id":"g","kind":"group","title":"F","avatar_media_id":null,"last_seq":0,"created_at":"2026-09-28T10:00:00Z","description":"D","ai_instructions":"I"}"#
        let dto = try BijeJSON.decoder().decode(ConversationDTO.self, from: Data(new.utf8))
        XCTAssertEqual(dto.description, "D")
        XCTAssertEqual(dto.aiInstructions, "I")
        XCTAssertEqual(ConversationRecord(dto).aiInstructions, "I")
    }

    func testUpdateRequestEncodesThreeStates() throws {
        func json(_ value: UpdateConversationRequest) throws -> String {
            String(decoding: try BijeJSON.encoder().encode(value), as: UTF8.self)
        }
        XCTAssertEqual(try json(UpdateConversationRequest(title: "V")), #"{"title":"V"}"#)
        XCTAssertEqual(try json(UpdateConversationRequest(description: .set("D"), aiInstructions: .remove)),
                       #"{"ai_instructions":null,"description":"D"}"#)
    }

    func testLengthCountsScalarsAfterTrimming() {
        XCTAssertEqual(GroupAbout.length("  é😀 \n"), 2)
        XCTAssertEqual(GroupAbout.length(String(repeating: "é", count: 500)), 500)
    }

    func testSetGroupAboutTrimsAndClearsBlankText() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        let api = FakeAPIClient()
        api.conversationHandler = { id, request in
            var conversation = Make.conversation(id)
            if case .set(let d) = request.description { conversation.description = d }
            if case .set(let i) = request.aiInstructions { conversation.aiInstructions = i }
            return conversation
        }
        let live = makeLive(store: store, api: api)
        try await live.setGroupAbout(conversationId: "g", description: "  Famille \n", aiInstructions: " \n ",
                                     wasDescription: nil, wasAiInstructions: "Sois bref")
        XCTAssertEqual(api.conversationRequests.last?.1, UpdateConversationRequest(description: .set("Famille"), aiInstructions: .remove))
        live.stop()
    }

    /// Two admins editing at once: the field this one did not touch is not sent, so the other's change stays.
    func testOnlyTheChangedFieldIsSent() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        let api = FakeAPIClient()
        api.conversationHandler = { id, request in
            var conversation = Make.conversation(id)
            if case .set(let d) = request.description { conversation.description = d }
            return conversation
        }
        let live = makeLive(store: store, api: api)
        try await live.setGroupAbout(conversationId: "g", description: "Nouvelle", aiInstructions: "Sois bref ",
                                     wasDescription: "Ancienne", wasAiInstructions: "Sois bref")
        XCTAssertEqual(api.conversationRequests.last?.1, UpdateConversationRequest(description: .set("Nouvelle")))
        // Nothing changed: no request at all.
        let count = api.conversationRequests.count
        try await live.setGroupAbout(conversationId: "g", description: "", aiInstructions: "Sois bref",
                                     wasDescription: nil, wasAiInstructions: "Sois bref")
        XCTAssertEqual(api.conversationRequests.count, count)
        live.stop()
    }

    func testAServerWithoutGroupAboutIsReported() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        let live = makeLive(store: store, api: FakeAPIClient())
        do {
            try await live.setGroupAbout(conversationId: "g", description: "Famille", aiInstructions: "",
                                         wasDescription: nil, wasAiInstructions: nil)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? FeatureUnavailable, .groupAbout)
            XCTAssertEqual(UserFacingError.message(for: error), "Le serveur ne gère pas encore ce réglage. Réessaie après sa mise à jour.")
        }
        live.stop()
    }

    // MARK: Helpers

    private func makeLive(store: Store, api: FakeAPIClient) -> LiveSession {
        LiveSession(me: Make.me, serverURL: URL(string: "http://localhost:8080")!, store: store, api: api,
                    tokens: InMemoryTokenStore("tok"), socket: FakeSocketClient(), connectivity: ConnectivityMonitor(),
                    networkUpdates: AsyncStream { _ in })
    }
}
