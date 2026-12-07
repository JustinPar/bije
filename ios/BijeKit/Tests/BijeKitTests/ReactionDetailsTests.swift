import XCTest
@testable import BijeKit

final class ReactionDetailsTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    private func reaction(_ user: String, _ emoji: String, at seconds: TimeInterval) -> ReactionRecord {
        ReactionRecord(messageId: "m", userId: user, emoji: emoji, createdAt: t0.addingTimeInterval(seconds))
    }

    func testGroupingOrdersByReactorsThenFirstReactionAndPutsMeFirst() {
        let summaries = ReactionSummary.group([
            reaction("lea", "😂", at: 0),
            reaction("tom", "❤️", at: 1),
            reaction("lea", "❤️", at: 2),
            reaction("me", "❤️", at: 3),
            reaction("max", "👍", at: 4),
            reaction("me", "👍", at: 5),
        ], me: "me")
        XCTAssertEqual(summaries.map(\.emoji), ["❤️", "👍", "😂"], "most reactors first")
        XCTAssertEqual(summaries.map(\.count), [3, 2, 1])
        XCTAssertEqual(summaries.map(\.includesMe), [true, true, false])
        XCTAssertEqual(summaries[0].reactors.map(\.userId), ["me", "tom", "lea"], "me first, then by reaction time")
        XCTAssertEqual(summaries[1].reactors.map(\.userId), ["me", "max"])
        XCTAssertEqual(summaries[0].reactors[1].reactedAt, t0.addingTimeInterval(1))
    }

    func testSameNumberOfReactorsKeepsTheEarliestFirstReactionFirst() {
        let summaries = ReactionSummary.group([
            reaction("max", "👍", at: 4),
            reaction("lea", "😂", at: 0),
            reaction("tom", "🎉", at: 2),
        ], me: "me")
        XCTAssertEqual(summaries.map(\.emoji), ["😂", "🎉", "👍"])
    }

    func testGroupingOfNothing() {
        XCTAssertEqual(ReactionSummary.group([], me: "me"), [])
    }

    func testAvatarsUpToThreeReactorsThenTheCount() {
        let three = ReactionSummary.group(["a", "b", "c"].enumerated().map { reaction($1, "👍", at: Double($0)) }, me: "me")[0]
        XCTAssertTrue(three.showsAvatars)
        let four = ReactionSummary.group(["a", "b", "c", "d"].enumerated().map { reaction($1, "👍", at: Double($0)) }, me: "me")[0]
        XCTAssertFalse(four.showsAvatars)
        XCTAssertEqual(ReactionSummary.avatarLimit, 3)
    }

    func testFiltersCountEveryReactionThenEachEmoji() {
        let summaries = ReactionSummary.group([
            reaction("lea", "👍", at: 0), reaction("tom", "👍", at: 1), reaction("me", "👍", at: 2),
            reaction("lea", "❤️", at: 3), reaction("max", "❤️", at: 4),
        ], me: "me")
        let filters = ReactionDetails.filters(summaries)
        XCTAssertEqual(filters.map(\.emoji), [nil, "👍", "❤️"])
        XCTAssertEqual(filters.map(\.count), [5, 3, 2])
        XCTAssertEqual(filters.map(\.label), ["Toutes 5", "👍 3", "❤️ 2"])
    }

    func testEntriesPutMyReactionsFirstThenByTimeAndFilter() {
        let summaries = ReactionSummary.group([
            reaction("lea", "👍", at: 0), reaction("tom", "❤️", at: 1), reaction("me", "❤️", at: 2),
            reaction("max", "👍", at: 3), reaction("me", "👍", at: 4),
        ], me: "me")
        let all = ReactionDetails.entries(summaries, me: "me", emoji: nil)
        XCTAssertEqual(all.map(\.userId), ["me", "me", "lea", "tom", "max"])
        XCTAssertEqual(all.map(\.emoji), ["❤️", "👍", "👍", "❤️", "👍"], "mine by time too")
        XCTAssertEqual(all.map(\.isMine), [true, true, false, false, false])
        let hearts = ReactionDetails.entries(summaries, me: "me", emoji: "❤️")
        XCTAssertEqual(hearts.map(\.userId), ["me", "tom"])
        XCTAssertEqual(ReactionDetails.entries(summaries, me: "me", emoji: "🎉"), [])
    }

    private func user(_ id: String, _ name: String) -> UserRecord {
        UserRecord(UserDTO(id: id, displayName: name))
    }

    func testReactorsCarryTheirUserEvenAfterLeavingTheGroup() {
        let lea = user("lea", "Léa")
        let summaries = ReactionSummary.group([reaction("lea", "👍", at: 0), reaction("ghost", "👍", at: 1)],
                                              me: "me", users: ["lea": lea])
        XCTAssertEqual(summaries[0].reactors.map(\.user), [lea, nil], "resolved from the users table, nil if unknown")
        let entries = ReactionDetails.entries(summaries, me: "me", emoji: nil)
        XCTAssertEqual(entries.map(\.user), [lea, nil])
    }

    func testAccessibilityLabelNamesUpToThreeReactorsElseCounts() {
        let users = Dictionary(uniqueKeysWithValues: ["lea": "Léa", "tom": "Tom", "a": "A", "b": "B", "c": "C", "d": "D"]
            .map { ($0.key, user($0.key, $0.value)) })
        let summaries = ReactionSummary.group([
            reaction("lea", "👍", at: 0), reaction("tom", "👍", at: 1),
            reaction("ghost", "❤️", at: 2),
            reaction("a", "😂", at: 3), reaction("b", "😂", at: 4), reaction("c", "😂", at: 5), reaction("d", "😂", at: 6),
        ], me: "me", users: users)
        XCTAssertEqual(ReactionDetails.accessibilityLabel(summaries, me: "me"),
                       "😂 4 personnes, 👍 Léa et Tom, ❤️ 1 personne",
                       "an unknown reactor falls back to the count")
        let mine = ReactionSummary.group([reaction("lea", "👍", at: 0), reaction("me", "👍", at: 1),
                                          reaction("tom", "👍", at: 2)], me: "me", users: users)
        XCTAssertEqual(ReactionDetails.accessibilityLabel(mine, me: "me"), "👍 toi, Léa et Tom")
    }

    func testCapsulesBeyondTheLimitBecomeAPlusCapsule() {
        let summaries = ReactionSummary.group(["👍", "❤️", "😂", "🎉", "🙏", "🔥"].enumerated()
            .map { reaction("u\($0)", $1, at: Double($0)) }, me: "me")
        let split = ReactionSummary.capsules(summaries, limit: 4)
        XCTAssertEqual(split.shown.map(\.emoji), ["👍", "❤️", "😂", "🎉"])
        XCTAssertEqual(split.hidden, 2, "« +2 »: two more emojis")
        let few = ReactionSummary.capsules(Array(summaries.prefix(4)), limit: 4)
        XCTAssertEqual(few.shown.count, 4)
        XCTAssertEqual(few.hidden, 0, "no « + » capsule when everything fits")
        XCTAssertEqual(ReactionSummary.capsules(summaries, limit: 1).hidden, 5)
    }
}
