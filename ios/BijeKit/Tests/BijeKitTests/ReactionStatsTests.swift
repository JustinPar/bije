@testable import BijeKit
import GRDB
import XCTest

final class ReactionStatsTests: XCTestCase {
    func testConversationDecodesKingOrNone() throws {
        let decoder = BijeJSON.decoder()
        let withKing = #"{"id":"c","kind":"group","title":"Amis","last_seq":1,"created_at":"2026-10-04T10:00:00Z","king_user_id":"bob"}"#
        let older = #"{"id":"c","kind":"group","title":"Amis","last_seq":1,"created_at":"2026-10-04T10:00:00Z"}"#
        XCTAssertEqual(try decoder.decode(ConversationDTO.self, from: Data(withKing.utf8)).kingUserId, "bob")
        XCTAssertNil(try decoder.decode(ConversationDTO.self, from: Data(older.utf8)).kingUserId)
    }

    func testKingIsStored() throws {
        let store = try Store.inMemory()
        var dto = ConversationDTO(id: "c", kind: "group", title: "Amis", lastSeq: 1, createdAt: Date())
        dto.kingUserId = "bob"
        try store.writer.write { db in try ConversationRecord(dto).insert(db) }
        let stored = try store.reader.read { db in try ConversationRecord.fetchOne(db, key: "c") }
        XCTAssertEqual(stored?.kingUserId, "bob")
    }

    func testLeaderboardAndStatsDecode() throws {
        let decoder = BijeJSON.decoder()
        let board = #"{"since":"2026-09-27T10:00:00Z","entries":[{"user_id":"bob","score":3}],"king_user_id":"bob"}"#
        XCTAssertEqual(try decoder.decode(LeaderboardResponse.self, from: Data(board.utf8)),
                       LeaderboardResponse(since: ISO8601DateFormatter().date(from: "2026-09-27T10:00:00Z")!,
                                           entries: [LeaderboardEntry(userId: "bob", score: 3)], kingUserId: "bob"))
        let stats = #"""
        {"period":"all","received":4,"given":1,"fans":[{"user_id":"carol","count":3}],"favorites":[],
         "top_received_emoji":"👍","top_given_emoji":null,
         "star_message":{"message_id":"m","conversation_id":"c","count":2,"body":"Le message star","kind":"text"},
         "crowns":["c"]}
        """#
        let decoded = try decoder.decode(MyStatsResponse.self, from: Data(stats.utf8))
        XCTAssertEqual(decoded.received, 4)
        XCTAssertNil(decoded.receivedPrevious, "absent for all")
        XCTAssertEqual(decoded.fans, [PersonCount(userId: "carol", count: 3)])
        XCTAssertEqual(decoded.starMessage?.body, "Le message star")
        XCTAssertEqual(decoded.crowns, ["c"])
    }

    @MainActor
    func testOlderServerMeansStatsUnavailable() async throws {
        let api = FakeAPIClient()
        api.leaderboardResult = .failure(APIError.http(status: 404, code: "not_found", message: "no route"))
        api.myStatsResult = .failure(APIError.http(status: 404, code: "not_found", message: "no route"))
        let live = LiveSession(me: Make.me, serverURL: URL(string: "http://localhost:8080")!, store: try Store.inMemory(),
                               api: api, tokens: InMemoryTokenStore("tok"), socket: FakeSocketClient(),
                               connectivity: ConnectivityMonitor(), networkUpdates: AsyncStream { _ in })
        do {
            _ = try await live.leaderboard(conversationId: "c")
            XCTFail("expected FeatureUnavailable.stats")
        } catch FeatureUnavailable.stats {}
        do {
            _ = try await live.myStats(period: .week)
            XCTFail("expected FeatureUnavailable.stats")
        } catch FeatureUnavailable.stats {}
        XCTAssertEqual(api.calls.suffix(2), ["leaderboard:c", "myStats:week"])
    }
}
