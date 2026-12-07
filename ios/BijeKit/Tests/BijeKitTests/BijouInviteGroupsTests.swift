import XCTest
@testable import BijeKit

/// « Conversations » in the choice of a Bijou's guests (#248): which groups, which of their members, the tap.
final class BijouInviteGroupsTests: XCTestCase {
    private let me = "me"

    private func user(_ id: String, kind: String = "human", deleted: Bool = false) -> UserRecord {
        UserRecord(UserDTO(id: id, displayName: id.capitalized, kind: kind, deleted: deleted))
    }

    private func candidate(_ id: String, kind: String = "group", minutesAgo: Double,
                           members: [UserRecord]) -> BijouInviteGroups.Candidate {
        let item = ConversationListItem(id: id, kind: ConversationKind(kind: kind, visibility: "private"), title: id.capitalized,
                                        avatarMediaId: "avatar-\(id)", unreadCount: 0, isMuted: false, lastMessage: nil,
                                        lastActivity: Date(timeIntervalSince1970: 1_790_000_000 - minutesAgo * 60))
        return BijouInviteGroups.Candidate(conversation: item, members: members)
    }

    private func group(_ id: String, _ memberIds: [String]) -> BijouInviteGroups.Group {
        BijouInviteGroups.Group(id: id, title: id.capitalized, avatarMediaId: nil, memberIds: memberIds)
    }

    func testEligibleMembersArePeopleButMe() {
        let members = [user(me), user("lea"), user("tom"), user(BotUser.id, kind: "bot"), user("sys", kind: "system"),
                       user("gone", deleted: true), user("rob")]
        XCTAssertEqual(BijouInviteGroups.eligible(members, me: me), ["lea", "tom", "rob"])
        XCTAssertEqual(BijouInviteGroups.eligible(members, me: me, excluded: ["tom", "me"]), ["lea", "rob"],
                       "those the sheet leaves out (already answering)")
    }

    func testGroupsMostRecentFirstWithoutDirectSkippedOrEmptyOnes() {
        let candidates = [
            candidate("famille", minutesAgo: 30, members: [user(me), user("lea"), user("tom")]),
            candidate("direct-lea", kind: "direct", minutesAgo: 1, members: [user(me), user("lea")]),
            candidate("boulot", minutesAgo: 5, members: [user(me), user("rob")]),
            candidate("origin", minutesAgo: 2, members: [user(me), user("lea")]),
            candidate("ia-seule", minutesAgo: 3, members: [user(me), user(BotUser.id, kind: "bot")]),
            candidate("answered", minutesAgo: 4, members: [user(me), user("tom")]),
        ]
        let groups = BijouInviteGroups.groups(candidates, me: me, excluded: ["tom"], skipped: ["origin"])
        XCTAssertEqual(groups.map(\.id), ["boulot", "famille"], "no direct one, origin, AI only nor anyone left")
        XCTAssertEqual(groups.map(\.memberIds), [["rob"], ["lea"]])
        XCTAssertEqual(groups.map(\.title), ["Boulot", "Famille"])
        XCTAssertEqual(groups.first?.avatarMediaId, "avatar-boulot")
    }

    func testMembersLabel() {
        XCTAssertEqual(group("a", ["lea"]).membersLabel, "1 membre")
        XCTAssertEqual(group("a", ["lea", "tom", "rob"]).membersLabel, "3 membres")
    }

    func testTapChecksEveryoneThenUnchecksThem() {
        let famille = group("famille", ["lea", "tom"])
        XCTAssertFalse(BijouInviteGroups.isChecked(famille, selected: ["lea"]))
        let checked = BijouInviteGroups.toggle(famille, selected: ["lea", "rob"])
        XCTAssertEqual(checked, ["lea", "tom", "rob"], "the ones missing are added, the others kept")
        XCTAssertTrue(BijouInviteGroups.isChecked(famille, selected: checked))
        XCTAssertEqual(BijouInviteGroups.toggle(famille, selected: checked), ["rob"], "all checked: unchecks them")
    }

    /// From an origin conversation with « Inviter tous les membres » on, its members are checked already (`locked`).
    func testLockedMembersCountAsChecked() {
        let famille = group("famille", ["lea", "tom"])
        XCTAssertTrue(BijouInviteGroups.isChecked(famille, selected: ["tom"], locked: ["lea"]))
        XCTAssertFalse(BijouInviteGroups.isLocked(famille, locked: ["lea"]))
        XCTAssertEqual(BijouInviteGroups.toggle(famille, selected: [], locked: ["lea"]), ["tom"], "only the others")
        XCTAssertEqual(BijouInviteGroups.toggle(famille, selected: ["tom"], locked: ["lea"]), [])
        XCTAssertTrue(BijouInviteGroups.isLocked(famille, locked: ["lea", "tom"]), "nothing left to tap")
        XCTAssertTrue(BijouInviteGroups.isChecked(famille, selected: [], locked: ["lea", "tom"]))
    }

    /// Read from the store: my groups only, each with its members.
    func testQueryReadsMyGroupsAndTheirMembers() throws {
        let store = try Store.inMemory()
        var snapshot = Make.snapshot()
        snapshot.users += [Make.user("lea", "Léa"), Make.user("rob", "Rob")]
        snapshot.conversations += [Make.conversation("h", title: "Boulot", createdAt: Make.t0.addingTimeInterval(60)),
                                   Make.conversation("d", kind: "direct"),
                                   Make.conversation("x", title: "Pas moi")]
        snapshot.members += [Make.member("g", BotUser.id), Make.member("h", Make.me), Make.member("h", "lea"),
                             Make.member("h", "rob"), Make.member("d", Make.me), Make.member("d", "lea"),
                             Make.member("x", "rob")]
        try store.applySnapshot(snapshot, cursor: 5)
        let candidates = try store.reader.read { db in try Queries.bijouInviteGroups(db, me: Make.me) }
        XCTAssertEqual(candidates.map(\.conversation.id), ["h", "g"], "my groups, most recent first")
        XCTAssertEqual(candidates.map { Set($0.members.map(\.id)) }, [[Make.me, "lea", "rob"], [Make.me, "tom", BotUser.id]])
        let groups = BijouInviteGroups.groups(candidates, me: Make.me)
        XCTAssertEqual(groups.map { Set($0.memberIds) }, [["lea", "rob"], ["tom"]])
    }
}
