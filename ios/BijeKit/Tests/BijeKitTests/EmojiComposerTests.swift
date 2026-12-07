import XCTest
@testable import BijeKit

final class EmojiComposerTests: XCTestCase {
    private func scalars(_ text: String) -> [UInt32] { text.unicodeScalars.map(\.value) }

    /// Shared cases (`contract/cases/emoji.json`, read by every client).
    func testSharedEmojiCases() throws {
        struct Query: Decodable { let text: String; let query: String? }
        struct Search: Decodable { let query: String; let usage: [String: Int]?; let emojis: [String]; let code: String? }
        struct Cases: Decodable { let queries: [Query]; let search: [Search] }
        let url = Fixture.directory.deletingLastPathComponent().appendingPathComponent("cases/emoji.json")
        let cases = try JSONDecoder().decode(Cases.self, from: Data(contentsOf: url))
        XCTAssertFalse(cases.queries.isEmpty)
        XCTAssertFalse(cases.search.isEmpty)
        for item in cases.queries {
            XCTAssertEqual(EmojiComposer.query(in: item.text), item.query, item.text)
        }
        for item in cases.search {
            let found = EmojiComposer.suggestions(for: item.query, usage: item.usage ?? [:])
            // Exact scalars: Character comparison would let U+FE0F slip.
            XCTAssertEqual(found.prefix(item.emojis.count).map { scalars($0.emoji) }, item.emojis.map(scalars),
                           item.query)
            XCTAssertEqual(found.first?.code, item.code, item.query)
            XCTAssertLessThanOrEqual(found.count, EmojiComposer.maxSuggestions)
        }
    }

    func testCatalogIsLoaded() {
        XCTAssertGreaterThan(EmojiComposer.catalog.count, 1_800)
    }

    func testCompleteReplacesTheQueryWithTheEmojiAndASpace() {
        XCTAssertEqual(EmojiComposer.complete("salut :jo", with: "😂"), "salut 😂 ")
        XCTAssertEqual(EmojiComposer.complete(":fe", with: "🔥"), "🔥 ")
        XCTAssertEqual(EmojiComposer.complete("a\n:été", with: "☀️"), "a\n☀️ ")
        XCTAssertEqual(EmojiComposer.complete("10:30", with: "😂"), "10:30")     // no query: unchanged
    }

    func testFold() {
        XCTAssertEqual(EmojiComposer.fold("Cœur"), "coeur")
        XCTAssertEqual(EmojiComposer.fold("Ænéide"), "aeneide")
        XCTAssertEqual(EmojiComposer.fold("ÉTÉ"), "ete")
    }

    func testKeyDropsVariationSelector() {
        XCTAssertEqual(scalars(EmojiComposer.key("❤️")), [0x2764])
        XCTAssertEqual(scalars(EmojiComposer.key("👍️")), scalars("👍"))
    }

    func testUsageIgnoresVariationSelector() {
        // The file writes 👍 with U+FE0F, usage counted without it still lifts it.
        let found = EmojiComposer.suggestions(for: "t", usage: ["👍": 1, "🤔": 0])
        XCTAssertEqual(found.first.map { scalars($0.emoji) }, scalars("👍️"))
        let heart = EmojiComposer.suggestions(for: "h", usage: ["\u{2764}": 9])
        XCTAssertEqual(heart.first.map { EmojiComposer.key($0.emoji) }, EmojiComposer.key("❤️"))
    }

    func testUsageCountsPerDevice() {
        let suite = "EmojiUsageTests-\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let usage = EmojiUsage(suiteName: suite)
        XCTAssertEqual(usage.counts, [:])
        usage.record("❤️")
        usage.record("\u{2764}")
        usage.record("🔥")
        XCTAssertEqual(usage.counts[EmojiComposer.key("❤️")], 2)
        XCTAssertEqual(usage.counts["🔥"], 1)
        XCTAssertEqual(EmojiUsage(suiteName: suite).counts.count, 2)
    }

    func testAtMostEightSuggestions() {
        XCTAssertEqual(EmojiComposer.suggestions(for: "a").count, EmojiComposer.maxSuggestions)
        XCTAssertEqual(EmojiComposer.suggestions(for: ""), [])
    }
}
