import XCTest
@testable import BijeKit

final class MentionsTests: XCTestCase {
    private let names = ["Léa", "Marie", "Marie Claire", "Tom", "ia"]

    private func mentioned(_ text: String) -> [String] {
        Mentions.ranges(in: text, names: names).map { String(text[$0]) }
    }

    /// Shared cases of the nicknames (`contract/cases/nicknames.json`, `mentions`): display names first, then
    /// nicknames; the longest wins, a display name wins a tie, one person counts once.
    func testSharedNicknameMentionCases() throws {
        struct Cases: Decodable {
            struct Case: Decodable { let name: String; let text: String; let mentioned: [String] }
            struct Member: Decodable { let user_id: String; let display_name: String; let nickname: String? }
            let mentions: [Case]
            let mentions_members: [Member]
        }
        let url = Fixture.directory.deletingLastPathComponent().appendingPathComponent("cases/nicknames.json")
        let cases = try JSONDecoder().decode(Cases.self, from: Data(contentsOf: url))
        let names = Mentions.names(of: cases.mentions_members.map {
            (userId: $0.user_id, displayName: $0.display_name, nickname: $0.nickname)
        })
        XCTAssertFalse(cases.mentions.isEmpty)
        for item in cases.mentions {
            XCTAssertEqual(Mentions.mentioned(in: item.text, names: names), item.mentioned, item.name)
        }
    }

    /// Same cases as the server's `mentions::tests`.
    func testFindsMentionsWithTheServerRules() {
        XCTAssertEqual(mentioned("@Léa tu viens ?"), ["@Léa"])
        XCTAssertEqual(mentioned("salut @léa et @TOM!"), ["@léa", "@TOM"])
        XCTAssertEqual(mentioned("demande à @ia."), ["@ia"])
        XCTAssertEqual(mentioned("(@Tom)"), ["@Tom"])
        XCTAssertEqual(mentioned("@Marie Claire et @Marie"), ["@Marie Claire", "@Marie"], "the longest name wins")
        XCTAssertEqual(mentioned("@Marie Clairement"), ["@Marie"])
        XCTAssertEqual(mentioned("écris à bob@tom.fr"), [])
        XCTAssertEqual(mentioned("@Tommy"), [])
        XCTAssertEqual(mentioned("@ian"), [])
    }

    func testComposerQuery() {
        XCTAssertEqual(MentionComposer.query(in: "Salut @"), "")
        XCTAssertEqual(MentionComposer.query(in: "Salut @Ma"), "Ma")
        XCTAssertEqual(MentionComposer.query(in: "@Marie Cl"), "Marie Cl")
        XCTAssertNil(MentionComposer.query(in: "Salut"))
        XCTAssertNil(MentionComposer.query(in: "mail bob@tom"), "inside a word")
        XCTAssertNil(MentionComposer.query(in: "@Léa\nça va"))
    }

    func testSuggestionsIgnoreCaseAndAccents() {
        XCTAssertEqual(MentionComposer.suggestions(for: "", names: names), ["ia", "Léa", "Marie", "Marie Claire", "Tom"])
        XCTAssertEqual(MentionComposer.suggestions(for: "lea", names: names), ["Léa"])
        XCTAssertEqual(MentionComposer.suggestions(for: "cla", names: names), ["Marie Claire"], "a later word matches too")
        XCTAssertEqual(MentionComposer.suggestions(for: "Marie C", names: names), ["Marie Claire"])
        XCTAssertEqual(MentionComposer.suggestions(for: "Léa ", names: names), [], "a completed mention closes the list")
    }

    /// « ia » leads the list whenever it matches, and every match is listed (no cap: the list scrolls).
    func testBotComesFirstWhenItMatches() {
        let crowd = ["Alice", "Bob", "Chloé", "Damien", "Eva", "Inès", "ia", "Zoé"]
        XCTAssertEqual(MentionComposer.suggestions(for: "", names: crowd), ["ia", "Alice", "Bob", "Chloé", "Damien", "Eva", "Inès", "Zoé"])
        XCTAssertEqual(MentionComposer.suggestions(for: "i", names: crowd), ["ia", "Inès"])
        XCTAssertEqual(MentionComposer.suggestions(for: "I", names: ["Inès", "ia"]), ["ia", "Inès"])
        XCTAssertEqual(MentionComposer.suggestions(for: "e", names: crowd), ["Eva"], "no « ia » when it does not match")
    }

    /// The AI personas come right after « ia », before people (spec 2026-10-12-ai-personas-design.md).
    func testPersonasFollowIaBeforePeople() {
        let crowd = ["Alice", "iavener", "ia", "Inès", "iada"]
        let bots = ["ia", "iavener", "iada"]
        XCTAssertEqual(MentionComposer.suggestions(for: "", names: crowd, botNames: bots), ["ia", "iada", "iavener", "Alice", "Inès"])
        XCTAssertEqual(MentionComposer.suggestions(for: "iav", names: crowd, botNames: bots), ["iavener"])
        XCTAssertEqual(MentionComposer.suggestions(for: "i", names: ["Inès", "iada"], botNames: ["iada"]), ["iada", "Inès"])
    }

    /// « @bar » and « @ro » both find Rob (#261); the list is sorted by what it shows, the nickname.
    func testSuggestionsFindNicknamesAndWriteTheRealName() {
        let names = ["Rob", "Ana", "Zoé"]
        let nicknames = ["Rob": "Le Baron", "Zoé": "Abeille"]
        XCTAssertEqual(MentionComposer.suggestions(for: "bar", names: names, nicknames: nicknames), ["Rob"])
        XCTAssertEqual(MentionComposer.suggestions(for: "ro", names: names, nicknames: nicknames), ["Rob"])
        XCTAssertEqual(MentionComposer.suggestions(for: "", names: names, nicknames: nicknames), ["Zoé", "Ana", "Rob"])
        XCTAssertEqual(MentionComposer.complete("Salut @bar", with: "Rob"), "Salut @Rob ")
    }

    func testCompletionReplacesTheQuery() {
        XCTAssertEqual(MentionComposer.complete("Salut @ma", with: "Marie Claire"), "Salut @Marie Claire ")
        XCTAssertEqual(MentionComposer.complete("Salut", with: "Tom"), "Salut")
    }

    func testMenuPutsPeopleFirstAndFoldsTheAIUntilALetterIsTyped() {
        let names = ["Zoé", "venAIr", "Alice", "ia", "ratafarAI"]
        let bots = ["venAIr", "ratafarAI"]
        XCTAssertEqual(MentionComposer.menu(for: "", names: names, botNames: bots),
                       .init(rows: ["Alice", "Zoé"], folded: ["ia", "ratafarAI", "venAIr"]))
        XCTAssertEqual(MentionComposer.menu(for: "ven", names: names, botNames: bots), .init(rows: ["venAIr"], folded: []))
        XCTAssertEqual(MentionComposer.menu(for: "", names: ["Bob", "Alice"]), .init(rows: ["Alice", "Bob"], folded: []))
    }

    func testRowsShowTheAIRowAfterPeopleAndThePersonasOnceUnfolded() {
        let menu = MentionComposer.Menu(rows: ["Alice", "Zoé"], folded: ["ia", "venAIr"])
        XCTAssertEqual(MentionComposer.rows(menu, unfolded: false).map(\.id), ["@Alice", "@Zoé", "ia-fold"])
        XCTAssertEqual(MentionComposer.rows(menu, unfolded: true), [
            .name("Alice", ai: false), .name("Zoé", ai: false), .fold(count: 2, unfolded: true),
            .name("ia", ai: true), .name("venAIr", ai: true),
        ])
        XCTAssertEqual(MentionComposer.rows(.init(rows: ["venAIr"], folded: []), unfolded: false).map(\.id), ["@venAIr"])
        // No name can take the fold row's id.
        XCTAssertEqual(MentionComposer.rows(.init(rows: ["ia-fold"], folded: ["ia"]), unfolded: false).map(\.id), ["@ia-fold", "ia-fold"])
    }
}
