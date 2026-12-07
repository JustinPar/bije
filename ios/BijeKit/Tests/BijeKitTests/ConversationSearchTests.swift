import XCTest
@testable import BijeKit

/// The search of the conversation list (#46): people first (direct conversations, then people without
/// one), then groups by name or by member.
final class ConversationSearchTests: XCTestCase {
    private var store: Store!

    override func setUpWithError() throws {
        store = try Store.inMemory()
        var snapshot = Make.snapshot()
        snapshot.users += [Make.user("lea", "Léa"), Make.user("eve", "Ève")]
        snapshot.conversations[0].title = "Famille"
        snapshot.members += [Make.member("g", "lea"), Make.member("g", BotUser.id)]
        snapshot.conversations.append(Make.conversation("d", kind: "direct"))
        snapshot.members += [Make.member("d", Make.me), Make.member("d", "lea")]
        snapshot.conversations.append(Make.conversation("h", title: "Travail"))
        snapshot.members += [Make.member("h", Make.me), Make.member("h", "eve")]
        try store.applySnapshot(snapshot, cursor: 1)
    }

    private func search(_ query: String) throws -> (conversations: [String], people: [String], groupMembers: [[String]]) {
        let results = try store.reader.read { db in
            ConversationSearch.results(for: query, items: try Queries.conversationList(db, me: Make.me),
                                       context: try Queries.searchContext(db, me: Make.me))
        }
        return (results.conversations.map(\.title), results.people.map(\.displayName), results.groups.map(\.members))
    }

    /// Shared cases (`contract/cases/list_search.json`, read by every client).
    func testSharedListSearchCases() throws {
        struct Case: Decodable {
            struct Conversation: Decodable { let id: String; let kind: String; let title: String }
            struct Person: Decodable { let id: String; let display_name: String; let kind: String }
            struct Group: Decodable, Equatable { let id: String; let members: [String] }
            let name: String
            let query: String
            let conversations: [Conversation]
            let member_names: [String: [String]]
            let direct_partners: [String]
            let directory: [Person]
            let directs: [String]
            let people: [String]
            let groups: [Group]
        }
        let url = Fixture.directory.deletingLastPathComponent().appendingPathComponent("cases/list_search.json")
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: url))
        XCTAssertFalse(cases.isEmpty)
        for item in cases {
            let items = item.conversations.map {
                ConversationListItem(id: $0.id, kind: ConversationKind(kind: $0.kind, visibility: "private"), title: $0.title,
                                     unreadCount: 0, isMuted: false, lastActivity: Date())
            }
            let context = SearchContext(
                memberNames: item.member_names, directPartners: Set(item.direct_partners),
                directory: item.directory.map { UserRecord(UserDTO(id: $0.id, displayName: $0.display_name, kind: $0.kind)) })
            let results = ConversationSearch.results(for: item.query, items: items, context: context)
            XCTAssertEqual(results.directs.map(\.id), item.directs, item.name)
            XCTAssertEqual(results.people.map(\.id), item.people, item.name)
            XCTAssertEqual(results.groups.map { Case.Group(id: $0.id, members: $0.members) }, item.groups, item.name)
        }
    }

    func testAPersonFindsHerDirectConversationThenHerGroups() throws {
        let found = try search("lea")
        XCTAssertEqual(found.conversations, ["Léa", "Famille"], "the direct one first, then the group by member")
        XCTAssertEqual(found.people, [], "Léa already has a direct conversation")
        XCTAssertEqual(found.groupMembers, [["Léa"]])
    }

    func testSomeoneWithoutADirectConversationIsOfferedInPeople() throws {
        let found = try search("tom")
        XCTAssertEqual(found.conversations, ["Famille"])
        XCTAssertEqual(found.people, ["Tom"])
    }

    func testCaseAndAccentsAreIgnored() throws {
        let found = try search("EVE")
        XCTAssertEqual(found.conversations, ["Travail"])
        XCTAssertEqual(found.people, ["Ève"])
        XCTAssertEqual(try search("famil").conversations, ["Famille"], "a group by its own name")
        XCTAssertEqual(try search("famil").groupMembers, [[]], "no member to show")
    }

    func testTheBotIsNeverAPersonNorAMemberMatch() throws {
        let found = try search("ia")
        XCTAssertEqual(found.conversations, [], "« Famille » does not match because the bot is a member")
        XCTAssertEqual(found.people, [])
    }

    func testBlankQueryFindsNothing() throws {
        let found = try search("   ")
        XCTAssertEqual(found.conversations, [])
        XCTAssertEqual(found.people, [])
    }

    func testGroupsKeepTheListOrder() throws {
        let items = try store.reader.read { db in try Queries.conversationList(db, me: Make.me) }
        let context = try store.reader.read { db in try Queries.searchContext(db, me: Make.me) }
        let results = ConversationSearch.results(for: "a", items: items, context: context)
        let groupIds = results.groups.map(\.id)
        XCTAssertEqual(groupIds, items.map(\.id).filter { groupIds.contains($0) })
    }
}
