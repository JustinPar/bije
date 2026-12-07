import XCTest
@testable import BijeKit

/// Owner, admins and the role of new members (spec 2026-10-14-group-owner-roles-design.md).
@MainActor
final class GroupRolesTests: XCTestCase {
    // MARK: Wire

    func testConversationDecodesWithAndWithoutTheKeys() throws {
        let old = #"{"id":"g","kind":"group","title":"F","avatar_media_id":null,"last_seq":0,"created_at":"2026-09-28T10:00:00Z"}"#
        let fromOld = try BijeJSON.decoder().decode(ConversationDTO.self, from: Data(old.utf8))
        XCTAssertNil(fromOld.ownerUserId)
        XCTAssertNil(fromOld.newMemberRole)
        let new = #"{"id":"g","kind":"group","title":"F","avatar_media_id":null,"last_seq":0,"created_at":"2026-09-28T10:00:00Z","owner_user_id":"lea","new_member_role":"member"}"#
        let dto = try BijeJSON.decoder().decode(ConversationDTO.self, from: Data(new.utf8))
        XCTAssertEqual(dto.ownerUserId, "lea")
        XCTAssertEqual(dto.newMemberRole, "member")
        let record = ConversationRecord(dto)
        XCTAssertEqual(record.ownerUserId, "lea")
        XCTAssertEqual(record.newMemberRole, "member")
    }

    func testRequestsEncode() throws {
        func json(_ value: some Encodable) throws -> String {
            String(decoding: try BijeJSON.encoder().encode(value), as: UTF8.self)
        }
        XCTAssertEqual(try json(UpdateConversationRequest(newMemberRole: .admin)), #"{"new_member_role":"admin"}"#)
        XCTAssertEqual(try json(UpdateConversationRequest(title: "V")), #"{"title":"V"}"#, "absent when unchanged")
        XCTAssertEqual(try json(SetMemberRoleRequest(role: .member)), #"{"role":"member"}"#)
        XCTAssertEqual(try json(TransferOwnerRequest(userId: "tom")), #"{"user_id":"tom"}"#)
    }

    /// A transfer reaches everyone through `conversation.updated`, a role change through `member.updated`.
    func testEventsCarryTheOwnerAndRoles() throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        var conversation = Make.conversation("g")
        conversation.ownerUserId = "tom"
        conversation.newMemberRole = "member"
        _ = try store.apply(events: [
            Make.event(6, .conversationUpdated(ConversationBundle(conversation: conversation)), conversation: "g"),
            Make.event(7, .memberUpdated(MemberUpdatedPayload(conversationId: "g", member: Make.member("g", "tom", role: "admin"))),
                       conversation: "g"),
        ], cursor: 7, me: Make.me)
        let details = try XCTUnwrap(try store.reader.read { db in try Queries.conversationDetails(db, conversationId: "g", me: Make.me) })
        XCTAssertEqual(details.ownerUserId, "tom")
        XCTAssertEqual(details.newMemberRole, .member)
        XCTAssertEqual(details.members.map(\.displayName), ["Tom", "Moi"], "the owner first")
    }

    // MARK: Details

    func testOwnerFirstThenAdminsThenMembers() throws {
        let details = try details(owner: "zoe", me: "admin")
        XCTAssertEqual(details.members.map(\.displayName), ["Zoé", "Alice", "Moi", "Bob", "ia"])
        XCTAssertTrue(details.isOwner("zoe"))
        XCTAssertFalse(details.amOwner)
        XCTAssertEqual(details.newMemberRole, .admin)
    }

    func testLeavingAsOwnerNeedsANewOwnerOnlyWithAnotherHuman() throws {
        let owner = try details(owner: Make.me, me: "admin")
        XCTAssertTrue(owner.amOwner)
        XCTAssertEqual(owner.ownerCandidates.map(\.id), ["alice", "zoe", "bob"], "humans only, never ia, never me")
        XCTAssertTrue(owner.leaveNeedsNewOwner)

        let alone = try details(owner: Make.me, me: "admin", others: [])
        XCTAssertTrue(alone.amOwner)
        XCTAssertEqual(alone.ownerCandidates, [])
        XCTAssertFalse(alone.leaveNeedsNewOwner, "the last human leaves freely, even with ia")

        let admin = try details(owner: "zoe", me: "admin")
        XCTAssertFalse(admin.leaveNeedsNewOwner)
    }

    func testOnlyTheOwnerChangesTheVisibility() throws {
        XCTAssertTrue(try details(owner: Make.me, me: "admin").canChangeVisibility)
        let admin = try details(owner: "zoe", me: "admin")
        XCTAssertTrue(admin.canEditGroup, "an admin still renames")
        XCTAssertFalse(admin.canChangeVisibility, "but reads the visibility")
        XCTAssertFalse(try details(owner: "zoe", me: "member").canChangeVisibility)
        XCTAssertFalse(try details(owner: nil, me: "admin").canChangeVisibility, "no owner: nobody")
    }

    /// An older server sends no owner: no label, no transfer, leaving as before; the role actions stay.
    func testWithoutOwnerTheOldBehaviourStays() throws {
        let details = try details(owner: nil, me: "admin", newMemberRole: nil)
        XCTAssertNil(details.ownerUserId)
        XCTAssertFalse(details.amOwner)
        XCTAssertFalse(details.leaveNeedsNewOwner)
        XCTAssertNil(details.newMemberRole)
        XCTAssertEqual(details.members.map(\.displayName), ["Alice", "Moi", "Zoé", "Bob", "ia"], "admins first")
        XCTAssertEqual(details.actions(for: try row(details, "bob")), [.makeAdmin, .remove])
    }

    func testActionsOfAnAdmin() throws {
        let details = try details(owner: "zoe", me: "admin")
        XCTAssertEqual(details.actions(for: try row(details, "bob")), [.makeAdmin, .remove])
        XCTAssertEqual(details.actions(for: try row(details, "alice")), [.removeAdmin, .remove])
        XCTAssertEqual(details.actions(for: try row(details, BotUser.id)), [.remove], "an AI stays a member")
        XCTAssertEqual(details.actions(for: try row(details, "zoe")), [], "nothing on the owner")
        XCTAssertEqual(details.actions(for: try row(details, Make.me)), [.stepDown])
    }

    func testActionsOfTheOwner() throws {
        let details = try details(owner: Make.me, me: "admin")
        XCTAssertEqual(details.actions(for: try row(details, "bob")), [.makeAdmin, .makeOwner, .remove])
        XCTAssertEqual(details.actions(for: try row(details, "alice")), [.removeAdmin, .makeOwner, .remove])
        XCTAssertEqual(details.actions(for: try row(details, BotUser.id)), [.remove])
        XCTAssertEqual(details.actions(for: try row(details, Make.me)), [], "the owner stays admin")
    }

    func testAMemberHasNoAction() throws {
        let details = try details(owner: "zoe", me: "member")
        for member in details.members { XCTAssertEqual(details.actions(for: member), [], member.displayName) }
    }

    // MARK: Actions

    func testSetMemberRoleAndTransferOwnerThenSync() async throws {
        let (live, api) = try makeLive(owner: Make.me)
        try await live.setMemberRole(conversationId: "g", userId: "tom", role: .admin)
        try await live.transferOwner(conversationId: "g", to: "tom")
        XCTAssertEqual(roleCalls(api), ["role:tom:admin", "owner:tom"])
        XCTAssertEqual(api.calls.filter { $0.hasPrefix("sync") }.count, 2, "each action pulls its events")
        live.stop()
    }

    func testOwnerLeavesAfterTransferring() async throws {
        let (live, api) = try makeLive(owner: Make.me)
        try await live.leave(conversationId: "g", newOwner: "tom")
        XCTAssertEqual(roleCalls(api), ["owner:tom", "remove:\(Make.me)"])
        live.stop()
    }

    func testFailedTransferDoesNotLeave() async throws {
        let (live, api) = try makeLive(owner: Make.me)
        api.voidResult = .failure(APIError.http(status: 403, code: "forbidden", message: "only the owner can do this"))
        do {
            try await live.leave(conversationId: "g", newOwner: "tom")
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(UserFacingError.message(for: error), "Tu n'as pas le droit de faire ça.")
        }
        XCTAssertFalse(api.calls.contains("remove:\(Make.me)"))
        live.stop()
    }

    func testSetNewMemberRole() async throws {
        let (live, api) = try makeLive(owner: Make.me)
        api.conversationHandler = { id, request in
            var conversation = Make.conversation(id)
            conversation.newMemberRole = request.newMemberRole?.rawValue
            return conversation
        }
        try await live.setNewMemberRole(conversationId: "g", role: .member)
        XCTAssertEqual(api.conversationRequests.last?.1, UpdateConversationRequest(newMemberRole: .member))
        live.stop()
    }

    // MARK: Older server

    func testAServerWithoutNewMemberRoleIsReported() async throws {
        let (live, _) = try makeLive(owner: nil)
        do {
            try await live.setNewMemberRole(conversationId: "g", role: .admin)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? FeatureUnavailable, .groupRoles)
            XCTAssertEqual(UserFacingError.message(for: error), "Le serveur ne gère pas encore ce réglage. Réessaie après sa mise à jour.")
        }
        live.stop()
    }

    /// An older server has DELETE only on the member path: PATCH answers 405.
    func testRoleChangeOnAnOlderServerIsReported() async throws {
        let (live, api) = try makeLive(owner: nil)
        api.voidResult = .failure(APIError.http(status: 405, code: "http_405", message: ""))
        do {
            try await live.setMemberRole(conversationId: "g", userId: "tom", role: .admin)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? FeatureUnavailable, .groupRoles)
        }
        live.stop()
    }

    /// No owner route on an older server (404); a newer one sends the owner, and its 404 means
    /// « not a member » (someone who just left).
    func testTransfer404DependsOnWhetherTheServerKnowsOwners() async throws {
        let notFound = APIError.http(status: 404, code: "not_found", message: "")
        let (old, oldApi) = try makeLive(owner: nil)
        oldApi.voidResult = .failure(notFound)
        do {
            try await old.transferOwner(conversationId: "g", to: "tom")
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? FeatureUnavailable, .groupRoles)
        }
        old.stop()

        let (new, newApi) = try makeLive(owner: Make.me)
        newApi.voidResult = .failure(notFound)
        do {
            try await new.transferOwner(conversationId: "g", to: "tom")
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? APIError, notFound)
        }
        new.stop()
    }

    // MARK: Helpers

    /// A group with me (`me` role), Alice (admin), Zoé (admin), Bob (member) and ia, owned by `owner`.
    private func details(owner: String?, me role: String, newMemberRole: String? = "admin",
                         others: [String] = ["alice", "zoe", "bob"]) throws -> ConversationDetails {
        let store = try Store.inMemory()
        var conversation = Make.conversation("g")
        conversation.ownerUserId = owner
        conversation.newMemberRole = newMemberRole
        let people = [Make.user(Make.me, "Moi"), Make.user("alice", "Alice"), Make.user("zoe", "Zoé"), Make.user("bob", "Bob")]
            .filter { $0.id == Make.me || others.contains($0.id) }
        let roles = ["alice": "admin", "zoe": "admin", "bob": "member"]
        try store.applySnapshot(Snapshot(
            users: people + [Make.user(BotUser.id, "ia", kind: "bot")],
            conversations: [conversation],
            members: [Make.member("g", Make.me, role: role), Make.member("g", BotUser.id)]
                + others.map { Make.member("g", $0, role: roles[$0] ?? "member") }),
            cursor: 5)
        return try XCTUnwrap(try store.reader.read { db in try Queries.conversationDetails(db, conversationId: "g", me: Make.me) })
    }

    private func roleCalls(_ api: FakeAPIClient) -> [String] {
        api.calls.filter { $0.hasPrefix("role:") || $0.hasPrefix("owner:") || $0.hasPrefix("remove:") }
    }

    private func row(_ details: ConversationDetails, _ userId: String) throws -> MemberRow {
        try XCTUnwrap(details.members.first { $0.id == userId })
    }

    private func makeLive(owner: String?) throws -> (LiveSession, FakeAPIClient) {
        let store = try Store.inMemory()
        var snapshot = Make.snapshot()
        snapshot.conversations[0].ownerUserId = owner
        try store.applySnapshot(snapshot, cursor: 5)
        let api = FakeAPIClient()
        let live = LiveSession(me: Make.me, serverURL: URL(string: "http://localhost:8080")!, store: store, api: api,
                               tokens: InMemoryTokenStore("tok"), socket: FakeSocketClient(), connectivity: ConnectivityMonitor(),
                               networkUpdates: AsyncStream { _ in })
        return (live, api)
    }
}
