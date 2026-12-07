import XCTest
import GRDB
@testable import BijeKit

/// Blocking external AI agents in a conversation (docs/superpowers/specs/2026-10-20-conversation-settings-redesign-design.md).
@MainActor
final class AgentsBlockedTests: XCTestCase {
    func testDecodesTheStateOrNothing() throws {
        let old = #"{"id":"g","kind":"group","title":"F","avatar_media_id":null,"last_seq":0,"created_at":"2026-09-28T10:00:00Z"}"#
        XCTAssertNil(try BijeJSON.decoder().decode(ConversationDTO.self, from: Data(old.utf8)).agentsBlocked, "an older server")
        let new = #"{"id":"g","kind":"group","title":"F","avatar_media_id":null,"last_seq":0,"created_at":"2026-09-28T10:00:00Z","agents_blocked":true}"#
        let dto = try BijeJSON.decoder().decode(ConversationDTO.self, from: Data(new.utf8))
        XCTAssertEqual(dto.agentsBlocked, true)
        XCTAssertEqual(ConversationRecord(dto).agentsBlocked, true)

        let member = #"{"conversation_id":"d","user_id":"me","role":"member","joined_at":"2026-09-28T10:00:00Z","last_read_seq":0,"muted_until":null,"agents_blocked":true}"#
        XCTAssertTrue(try BijeJSON.decoder().decode(MemberDTO.self, from: Data(member.utf8)).agentsBlocked)
        let oldMember = #"{"conversation_id":"d","user_id":"me","role":"member","joined_at":"2026-09-28T10:00:00Z","last_read_seq":0,"muted_until":null}"#
        XCTAssertFalse(try BijeJSON.decoder().decode(MemberDTO.self, from: Data(oldMember.utf8)).agentsBlocked)
    }

    func testTheFixturesCarryIt() throws {
        XCTAssertEqual(try Fixture.decode(ConversationDTO.self, "conversation").agentsBlocked, false)
        let withMembers = try Fixture.decode(ConversationWithMembers.self, "conversation_with_members")
        XCTAssertEqual(withMembers.conversation.agentsBlocked, false)
        XCTAssertEqual(withMembers.members.map(\.agentsBlocked), withMembers.members.map { _ in false })
    }

    func testTheStateIsStored() throws {
        let store = try Store.inMemory()
        var snapshot = Make.snapshot()
        snapshot.conversations[0].agentsBlocked = true
        snapshot.members[0].agentsBlocked = true
        try store.applySnapshot(snapshot, cursor: 5)
        let (conversation, member) = try store.reader.read { db in
            (try ConversationRecord.fetchOne(db, key: "g"),
             try MemberRecord.filter(Column("userId") == Make.me).fetchOne(db))
        }
        XCTAssertEqual(conversation?.agentsBlocked, true)
        XCTAssertEqual(member?.agentsBlocked, true)
    }

    func testStateAndSwitchInAGroup() throws {
        XCTAssertNil(try details { _ in }.agentsState, "an older server: nothing shown")
        let allowed = try details { $0.conversations[0].agentsBlocked = false }
        XCTAssertEqual(allowed.agentsState, .allowed)
        XCTAssertTrue(allowed.canSwitchAgents, "I am an admin of g")
        let blocked = try details { $0.conversations[0].agentsBlocked = true }
        XCTAssertEqual(blocked.agentsState, .blockedByGroup)
        let member = try details { $0.conversations[0].agentsBlocked = false; $0.members[0].role = "member" }
        XCTAssertFalse(member.canSwitchAgents)
    }

    func testStateAndSwitchInADirectConversation() throws {
        func direct(mine: Bool, theirs: Bool) throws -> ConversationDetails {
            try details { snapshot in
                var conversation = Make.conversation("g", kind: "direct")
                conversation.agentsBlocked = mine || theirs
                snapshot.conversations = [conversation]
                snapshot.members = [Make.member("g", Make.me), Make.member("g", "tom")]
                snapshot.members[0].agentsBlocked = mine
                snapshot.members[1].agentsBlocked = theirs
            }
        }
        XCTAssertEqual(try direct(mine: false, theirs: false).agentsState, .allowed)
        XCTAssertEqual(try direct(mine: true, theirs: false).agentsState, .blockedByMe)
        XCTAssertEqual(try direct(mine: true, theirs: true).agentsState, .blockedByMe)
        XCTAssertEqual(try direct(mine: false, theirs: true).agentsState, .blockedByOther(name: "Tom"))
        XCTAssertTrue(try direct(mine: false, theirs: true).canSwitchAgents, "either side of a direct conversation")
    }

    func testTheSwitchSendsTheFieldAndSpotsAnOlderServer() async throws {
        XCTAssertEqual(String(decoding: try BijeJSON.encoder().encode(UpdateConversationRequest(agentsBlocked: true)), as: UTF8.self),
                       #"{"agents_blocked":true}"#)
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        let api = FakeAPIClient()
        var answers = true
        api.conversationHandler = { id, request in
            var conversation = Make.conversation(id)
            if answers { conversation.agentsBlocked = request.agentsBlocked }
            return conversation
        }
        let live = makeLive(store: store, api: api)
        try await live.setAgentsBlocked(conversationId: "g", blocked: true)
        XCTAssertEqual(api.conversationRequests.map(\.1), [UpdateConversationRequest(agentsBlocked: true)])
        answers = false
        do {
            try await live.setAgentsBlocked(conversationId: "g", blocked: false)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? FeatureUnavailable, .agentsBlock)
        }
        live.stop()
    }

    // MARK: Helpers

    private func details(_ change: (inout Snapshot) -> Void) throws -> ConversationDetails {
        let store = try Store.inMemory()
        var snapshot = Make.snapshot()
        change(&snapshot)
        try store.applySnapshot(snapshot, cursor: 5)
        return try XCTUnwrap(try store.reader.read { db in try Queries.conversationDetails(db, conversationId: "g", me: Make.me) })
    }

    private func makeLive(store: Store, api: FakeAPIClient) -> LiveSession {
        LiveSession(me: Make.me, serverURL: URL(string: "http://localhost:8080")!, store: store, api: api,
                    tokens: InMemoryTokenStore("tok"), socket: FakeSocketClient(), connectivity: ConnectivityMonitor(),
                    networkUpdates: AsyncStream { _ in })
    }
}
