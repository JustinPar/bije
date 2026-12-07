import GRDB
import XCTest
@testable import BijeKit

/// Message search (#31) against the server: the requests, the session's wrappers, and the history loaded to jump to a
/// message the app does not have.
@MainActor
final class MessageSearchSessionTests: XCTestCase {
    private func makeLive(store: Store, api: FakeAPIClient) -> LiveSession {
        LiveSession(me: Make.me, serverURL: URL(string: "http://localhost:8080")!, store: store, api: api,
                    tokens: InMemoryTokenStore("tok"), socket: FakeSocketClient(), connectivity: ConnectivityMonitor(),
                    networkUpdates: AsyncStream { _ in })
    }

    private func messages(_ seqs: ClosedRange<Int64>, except missing: Int64? = nil) -> [MessageDTO] {
        seqs.filter { $0 != missing }.map { Make.message("m\($0)", in: "g", seq: $0) }
    }

    /// A store holding the group "g" with the messages `seqs` only (the newest of a longer conversation).
    private func makeStore(holding seqs: ClosedRange<Int64>) throws -> Store {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(messages: messages(seqs)), cursor: 5)
        return store
    }

    // MARK: Wire

    func testTheRequestsCarryTheQueryTheCursorAndTheSize() async throws {
        StubURLProtocol.reset()
        StubURLProtocol.handler = { request in
            let name = request.url?.path == "/search/messages" ? "search_page" : "messages_page"
            return .init(status: 200, body: try Fixture.data(name))
        }
        let client = HTTPAPIClient(baseURL: URL(string: "http://localhost:8080")!, tokens: InMemoryTokenStore("tok"),
                                   session: StubURLProtocol.session())
        let page = try await client.searchMessages(query: "l’ami gare", conversationId: nil, before: nil, limit: 30)
        XCTAssertEqual(page.nextBefore, "a0000000-0000-4000-8000-00000000000d")
        var request = try XCTUnwrap(StubURLProtocol.captured.first)
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.url?.absoluteString, "http://localhost:8080/search/messages?q=l%E2%80%99ami%20gare&limit=30")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer tok")

        StubURLProtocol.captured = []
        _ = try await client.searchMessages(query: "gare", conversationId: "g", before: "a1", limit: 30)
        request = try XCTUnwrap(StubURLProtocol.captured.first)
        XCTAssertEqual(request.url?.absoluteString,
                       "http://localhost:8080/search/messages?q=gare&conversation_id=g&before=a1&limit=30")

        StubURLProtocol.captured = []
        let history = try await client.history(conversationId: "g", before: 200, limit: 100)
        XCTAssertEqual(history.messages.map(\.seq), [4])
        request = try XCTUnwrap(StubURLProtocol.captured.first)
        XCTAssertEqual(request.url?.absoluteString, "http://localhost:8080/conversations/g/messages?before=200&limit=100")
    }

    // MARK: Search

    /// Pages of 30; a server older than the search answers 404; 429 stays itself (« Trop de recherches »).
    func testTheSessionAsksPagesOf30() async throws {
        let api = FakeAPIClient()
        api.searchPages["gare:nil:nil"] = .success(SearchPageDTO(messages: messages(1...1), nextBefore: nil))
        let live = makeLive(store: try Store.inMemory(), api: api)
        let page = try await live.searchMessages(query: "gare", conversationId: nil, before: nil)
        XCTAssertEqual(page.messages.map(\.id), ["m1"])
        XCTAssertEqual(api.calls, ["search:gare:nil:nil:30"])

        api.searchPages["gare:g:m9"] = .failure(APIError.http(status: 404, code: "http_404", message: ""))
        do {
            _ = try await live.searchMessages(query: "gare", conversationId: "g", before: "m9")
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? FeatureUnavailable, .messageSearch)
            XCTAssertFalse(live.searchAvailability.messagesSupported, "remembered for the session")
            XCTAssertEqual(MessageSearch.failure(for: error), .unavailable)
            XCTAssertEqual(UserFacingError.message(for: error), "La recherche n'est pas disponible sur ce serveur.")
        }

        api.searchPages["trop:nil:nil"] = .failure(APIError.http(status: 429, code: "rate_limited", message: ""))
        do {
            _ = try await live.searchMessages(query: "trop", conversationId: nil, before: nil)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(MessageSearch.failure(for: error), .rateLimited)
        }
        live.stop()
    }

    /// Each author as the conversation shows them: a nickname with the real name (#261), mine under my name.
    func testResultsNameTheirAuthorsAsTheirConversation() throws {
        let store = try Store.inMemory()
        var snapshot = Make.snapshot()
        snapshot.members[1].nickname = "Le Baron"
        try store.applySnapshot(snapshot, cursor: 5)
        let found = [Make.message("a", in: "g", seq: 1, author: "tom"), Make.message("b", in: "g", seq: 2, author: Make.me),
                     Make.message("c", in: "g", seq: 3, author: "inconnu")]
        let names = try store.reader.read { db in try Queries.searchAuthorNames(db, for: found) }
        XCTAssertEqual(names["g"]?["tom"], "Le Baron @Tom")
        XCTAssertEqual(names["g"]?[Make.me], "Moi")
        XCTAssertNil(names["g"]?["inconnu"], "someone the store does not know")
    }

    /// A result from a Bijou's discussion is named after it (spec 2026-11-20-conversation-bijoux-design.md), as the
    /// list shows it; a conversation the store does not hold, or that I am not in, has no title.
    func testResultsNameTheirConversation() throws {
        let store = try Store.inMemory()
        var snapshot = Make.snapshot()
        snapshot.conversations += [Make.conversation("pique", title: "Pique-nique"), Make.conversation("loin", title: "Loin")]
        snapshot.members += [Make.member("pique", Make.me), Make.member("loin", "tom")]
        try store.applySnapshot(snapshot, cursor: 5)
        let found = [Make.message("a", in: "g", seq: 1), Make.message("b", in: "pique", seq: 1),
                     Make.message("c", in: "loin", seq: 1), Make.message("d", in: "inconnue", seq: 1)]
        let titles = try store.reader.read { db in try Queries.searchConversationTitles(db, for: found, me: Make.me) }
        XCTAssertEqual(titles, ["g": "Groupe", "pique": "Pique-nique"])
    }

    /// The search of a conversation asks for its Bijoux' discussions too; the global one never does.
    func testTheSessionAsksForTheBijouxOfAConversation() async throws {
        let api = FakeAPIClient()
        api.searchPages["gare:g:nil"] = .success(SearchPageDTO(messages: messages(1...1), nextBefore: nil))
        let live = makeLive(store: try Store.inMemory(), api: api)
        _ = try await live.searchMessages(query: "gare", conversationId: "g", includeBijoux: true, before: nil)
        XCTAssertEqual(api.calls, ["search:gare:g:nil:30:bijoux"])
        live.stop()
    }

    // MARK: History

    /// The pages older than the oldest message here, until the message is there, stored with their reactions.
    func testAnOldMessageIsLoadedFromTheHistory() async throws {
        let store = try makeStore(holding: 200...249)
        let api = FakeAPIClient()
        let reaction = ReactionDTO(messageId: "m120", userId: "tom", emoji: "👍", createdAt: Make.t0)
        api.historyPages["g:200"] = .success(MessagesPageDTO(messages: messages(100...199), reactions: [reaction]))
        let live = makeLive(store: store, api: api)
        let found = try await live.loadHistory(conversationId: "g", reaching: "m120", seq: 120)
        XCTAssertTrue(found)
        XCTAssertEqual(api.calls, ["history:g:200:100"])
        let index = try await store.reader.read { db in try Queries.newestFirstIndex(db, conversationId: "g", messageId: "m120") }
        XCTAssertEqual(index, 129, "in the conversation's pages, after the 129 newer messages")
        let reactions = try await store.reader.read { db in try ReactionRecord.filter(Column("messageId") == "m120").fetchCount(db) }
        XCTAssertEqual(reactions, 1)

        let here = try await live.loadHistory(conversationId: "g", reaching: "m150")
        XCTAssertTrue(here)
        XCTAssertEqual(api.calls.count, 1, "a message already here asks nothing")
        live.stop()
    }

    /// A search result's seq is known: once the oldest message here is at it or before, nothing more is asked.
    func testASearchResultStopsAtItsSeq() async throws {
        let store = try makeStore(holding: 200...249)
        let api = FakeAPIClient()
        api.historyPages["g:200"] = .success(MessagesPageDTO(messages: messages(99...199, except: 120)))
        let live = makeLive(store: store, api: api)
        let found = try await live.loadHistory(conversationId: "g", reaching: "m120", seq: 120)
        XCTAssertFalse(found)
        XCTAssertEqual(api.calls, ["history:g:200:100"])
        live.stop()
    }

    /// A result newer than every message here (sent since the last sync): a sync brings it, no history is asked.
    func testANewerMessageIsBroughtByASync() async throws {
        let store = try makeStore(holding: 200...249)
        let api = FakeAPIClient()
        api.syncResults = [.success(SyncResponse(events: [Make.event(6, .messageNew(Make.message("m260", in: "g", seq: 260)),
                                                                     conversation: "g")], cursor: 6))]
        let live = makeLive(store: store, api: api)
        let found = try await live.loadHistory(conversationId: "g", reaching: "m260", seq: 260)
        XCTAssertTrue(found)
        XCTAssertEqual(api.calls.filter { $0.hasPrefix("sync") || $0.hasPrefix("history") }, ["sync:5"])
        live.stop()
    }

    /// A result within the messages here but missing (a gap a snapshot left): the page ending at it, once.
    func testAGapInTheCacheIsFilledByThePageEndingAtTheMessage() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(messages: messages(200...249, except: 230)), cursor: 5)
        let api = FakeAPIClient()
        api.historyPages["g:231"] = .success(MessagesPageDTO(messages: messages(131...230)))
        let live = makeLive(store: store, api: api)
        let found = try await live.loadHistory(conversationId: "g", reaching: "m230", seq: 230)
        XCTAssertTrue(found)
        XCTAssertEqual(api.calls, ["history:g:231:100"])
        live.stop()
    }

    /// A short page is the conversation's start; 30 pages at most; a failed request throws.
    func testTheStartOfTheConversationAndThirtyPagesAtMost() async throws {
        let api = FakeAPIClient()
        api.historyPages["g:200"] = .success(MessagesPageDTO(messages: messages(150...199)))
        let short = makeLive(store: try makeStore(holding: 200...249), api: api)
        let none = try await short.loadHistory(conversationId: "g", reaching: "ailleurs")
        XCTAssertFalse(none)
        XCTAssertEqual(api.calls, ["history:g:200:100"])
        short.stop()

        let deep = FakeAPIClient()
        for page in 0..<MessageSearch.historyMaxPages {
            let before = Int64(5_000 - page * 100)
            deep.historyPages["g:\(before)"] = .success(MessagesPageDTO(messages: messages((before - 100)...(before - 1))))
        }
        let live = makeLive(store: try makeStore(holding: 5_000...5_049), api: deep)
        let far = try await live.loadHistory(conversationId: "g", reaching: "m1000")
        XCTAssertFalse(far, "3 000 messages back at most")
        XCTAssertEqual(deep.calls.count, MessageSearch.historyMaxPages)
        XCTAssertEqual(deep.calls.last, "history:g:2100:100")

        do {
            _ = try await live.loadHistory(conversationId: "g", reaching: "m10")
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? APIError, FakeAPIClient.unscripted)
        }
        live.stop()
    }
}
