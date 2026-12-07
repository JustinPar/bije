import XCTest
@testable import BijeKit

private actor Requests {
    private(set) var log: [String] = []
    func add(_ entry: String) { log.append(entry) }
}

/// The picker's search (#13): 400 ms after the last key, the request under way cancelled by the next one.
@MainActor
final class GifSearchModelTests: XCTestCase {
    private nonisolated func item(_ id: String) -> GifItem { GifItem(id: id, title: id, width: 100, height: 100) }

    func testTrendsAtOnceThenOneSearchAfterThePause() async {
        let requests = Requests()
        let model = GifSearchModel(debounce: .milliseconds(50)) { [self] query, page in
            await requests.add("\(query):\(page)")
            return GifPage(items: [item(query.isEmpty ? "trend" : query)], hasNext: false)
        }
        model.start()
        await model.settle()
        XCTAssertEqual(model.items.map(\.id), ["trend"])
        XCTAssertEqual(model.phase, .results)
        model.search("c")
        model.search("ch")
        model.search("  chat ")
        XCTAssertEqual(model.phase, .loading)
        await model.settle()
        let log = await requests.log
        XCTAssertEqual(log, [":1", "chat:1"], "one request for the three keys, trimmed")
        XCTAssertEqual(model.items.map(\.id), ["chat"])
        model.search("chat  ")
        await model.settle()
        let unchanged = await requests.log
        XCTAssertEqual(unchanged.count, 2, "the same text once trimmed asks nothing")
        model.search("")
        await model.settle()
        XCTAssertEqual(model.items.map(\.id), ["trend"], "an emptied field shows the trends again")
    }

    func testAnOutdatedAnswerNeverWins() async {
        let model = GifSearchModel(debounce: .milliseconds(10)) { [self] query, _ in
            if query == "lent" { try await Task.sleep(for: .milliseconds(300)) }
            return GifPage(items: [item(query)], hasNext: false)
        }
        model.search("lent")
        try? await Task.sleep(for: .milliseconds(60))
        model.search("vite")
        await model.settle()
        try? await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(model.items.map(\.id), ["vite"])
    }

    func testEmptyAndUnavailable() async {
        let model = GifSearchModel(debounce: .milliseconds(10)) { query, _ in
            if query == "panne" { throw APIError.http(status: 503, code: "gifs_unavailable", message: "") }
            if query == "trop" { throw APIError.http(status: 429, code: "rate_limited", message: "") }
            return GifPage(items: [], hasNext: false)
        }
        model.search("rien")
        await model.settle()
        XCTAssertEqual(model.phase, .empty)
        model.search("panne")
        await model.settle()
        XCTAssertEqual(model.phase, .unavailable)
        XCTAssertTrue(model.items.isEmpty)
        model.search("trop")
        await model.settle()
        XCTAssertEqual(model.phase, .unavailable)
    }

    func testPagesFollowNearTheEndOnlyWhileThereAreMore() async {
        let requests = Requests()
        let model = GifSearchModel(debounce: .milliseconds(10)) { [self] _, page in
            await requests.add("\(page)")
            if page == 3 { throw APIError.transport(.notConnectedToInternet) }
            return GifPage(items: (0..<24).map { item("p\(page)-\($0)") }, hasNext: true)
        }
        model.start()
        await model.settle()
        model.loadMore(after: model.items[10])
        await model.settle()
        var log = await requests.log
        XCTAssertEqual(log, ["1"], "far from the end: nothing")
        model.loadMore(after: model.items[20])
        model.loadMore(after: model.items[21])
        await model.settle()
        log = await requests.log
        XCTAssertEqual(log, ["1", "2"], "one page at a time")
        XCTAssertEqual(model.items.count, 48)
        model.loadMore(after: model.items[47])
        await model.settle()
        XCTAssertEqual(model.items.count, 48, "a failed next page keeps the list")
        XCTAssertFalse(model.hasNext)
        XCTAssertEqual(model.phase, .results)
    }

    func testNoNextPageIsAskedWhileANewQueryLoads() async {
        let requests = Requests()
        let model = GifSearchModel(debounce: .milliseconds(30)) { [self] query, page in
            await requests.add("\(query):\(page)")
            return GifPage(items: (0..<24).map { item("\(query)\(page)-\($0)") }, hasNext: true)
        }
        model.start()
        await model.settle()
        let last = model.items[23]
        model.search("a")
        model.loadMore(after: last)
        await model.settle()
        let log = await requests.log
        XCTAssertEqual(log, [":1", "a:1"])
        XCTAssertTrue(model.items.allSatisfy { $0.id.hasPrefix("a1-") })
        XCTAssertEqual(model.items.count, 24)
    }

    func testRepeatedIdsShowOnce() async {
        let model = GifSearchModel(debounce: .milliseconds(10)) { [self] _, page in
            page == 1
                ? GifPage(items: ["a", "b", "a", "c", "d", "e", "f", "g"].map(item), hasNext: true)
                : GifPage(items: ["g", "h", "h", "b", "i"].map(item), hasNext: false)
        }
        model.start()
        await model.settle()
        XCTAssertEqual(model.items.map(\.id), ["a", "b", "c", "d", "e", "f", "g"], "first page deduped by id")
        model.loadMore(after: model.items[6])
        await model.settle()
        XCTAssertEqual(model.items.map(\.id), ["a", "b", "c", "d", "e", "f", "g", "h", "i"],
                       "next page: known ids and repeats within the page dropped")
    }
}
