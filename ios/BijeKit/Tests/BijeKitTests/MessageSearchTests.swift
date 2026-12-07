import XCTest
@testable import BijeKit

private actor Requests {
    private(set) var log: [String] = []
    func add(_ entry: String) { log.append(entry) }
}

/// Message search (#31, spec 2026-11-05-message-search-design.md): the shared rule (`contract/cases/message_search.json`),
/// a result's line, the paging of the results and the ↑ ↓ of a conversation. Foundation only: no store, no network.
/// Only the model's tests run on the main actor (a main-actor class breaks the test discovery of Linux, where these run
/// too).
final class MessageSearchTests: XCTestCase {
    private struct Cases: Decodable {
        struct Fold: Decodable {
            let text: String
            let folded: String
        }

        struct Match: Decodable {
            let name: String
            let query: String
            let text: String
            let matches: Bool
        }

        struct Excerpt: Decodable {
            let name: String
            let query: String
            let body: String
            let transcript: String?
            let fileName: String?
            let excerpt: String
            let highlights: [String]
        }

        let fold: [Fold]
        let matches: [Match]
        let excerpt: [Excerpt]
    }

    private func cases() throws -> Cases {
        let url = Fixture.directory.deletingLastPathComponent().appendingPathComponent("cases/message_search.json")
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(Cases.self, from: Data(contentsOf: url))
    }

    private nonisolated func message(_ id: String, seq: Int64 = 1, kind: String = "text", body: String = "",
                                     in conversationId: String = "g") -> MessageDTO {
        MessageDTO(id: id, conversationId: conversationId, seq: seq, authorId: "tom", kind: kind, body: body,
                   createdAt: Date(timeIntervalSince1970: 1_790_000_000 + TimeInterval(seq)))
    }

    /// An id starting with « bj » is a result from a Bijou's discussion (conversation "bijou").
    private nonisolated func page(_ ids: [String], next: String?) -> SearchPageDTO {
        SearchPageDTO(messages: ids.map { message($0, in: $0.hasPrefix("bj") ? "bijou" : "g") }, nextBefore: next)
    }

    // MARK: Shared cases

    func testFoldingFollowsTheSharedCases() throws {
        let cases = try cases().fold
        XCTAssertFalse(cases.isEmpty)
        for item in cases {
            XCTAssertEqual(MessageSearch.fold(item.text), item.folded, item.text)
        }
    }

    func testMatchingFollowsTheSharedCases() throws {
        let cases = try cases().matches
        XCTAssertFalse(cases.isEmpty)
        for item in cases {
            XCTAssertEqual(MessageSearch.matches(item.text, query: item.query), item.matches, item.name)
        }
    }

    func testExcerptsAndHighlightsFollowTheSharedCases() throws {
        let cases = try cases().excerpt
        XCTAssertFalse(cases.isEmpty)
        for item in cases {
            let excerpt = MessageSearch.excerpt(query: item.query, body: item.body, transcript: item.transcript,
                                                fileName: item.fileName)
            XCTAssertEqual(excerpt.text, item.excerpt, item.name)
            XCTAssertEqual(excerpt.highlightedParts, item.highlights, item.name)
        }
    }

    // MARK: Query and line

    func testTheQueryIsTrimmedAndNeedsTwoCharacters() {
        XCTAssertNil(MessageSearch.query(""))
        XCTAssertNil(MessageSearch.query("  a  "), "one character asks nothing")
        XCTAssertEqual(MessageSearch.query("  ga "), "ga")
        XCTAssertEqual(MessageSearch.query(String(repeating: "é", count: 150))?.unicodeScalars.count, 100,
                       "cut to the server's 100")
        XCTAssertEqual(MessageSearch.terms("  gare  lyon gare Gare "), ["gare", "lyon", "Gare"],
                       "repeats dropped before folding")
        XCTAssertEqual(MessageSearch.terms((1...12).map { "m\($0)" }.joined(separator: " ")).count, 10)
    }

    func testAMessageShowsItsTranscriptOrItsFileName() {
        var voice = message("v", kind: "voice")
        voice.voice = VoiceDTO(durationMs: 4_000, status: "done", transcript: "On arrive vers midi")
        XCTAssertEqual(MessageSearch.excerpt(of: voice, query: "midi").text, "On arrive vers midi")
        var file = message("f", kind: "file", body: "Voilà")
        file.file = FileDTO(name: "Facture.pdf", size: 10, mime: "application/pdf")
        XCTAssertEqual(MessageSearch.excerpt(of: file, query: "facture").highlightedParts, ["Facture"])
    }

    func testTheLineNamesTheAuthorLikeTheListPreview() {
        XCTAssertEqual(MessageSearch.lineAuthor(isMine: true, isGroup: false, name: "Moi"), "Toi")
        XCTAssertEqual(MessageSearch.lineAuthor(isMine: false, isGroup: true, name: "Le Baron @Rob"), "Le Baron @Rob")
        XCTAssertNil(MessageSearch.lineAuthor(isMine: false, isGroup: false, name: "Léa"), "a direct conversation: the excerpt alone")
        XCTAssertEqual(MessageSearch.lineAuthor(isMine: false, isGroup: true, name: nil), "Quelqu'un", "someone the app does not know")
        XCTAssertEqual(MessageSearch.linePrefix(author: "Léa", kind: "text", excerpt: "On se voit"), "Léa : ")
        XCTAssertEqual(MessageSearch.linePrefix(author: "Toi", kind: "file", excerpt: "Facture.pdf"), "Toi : 📎 ")
        XCTAssertEqual(MessageSearch.linePrefix(author: nil, kind: "voice", excerpt: "On arrive"), "🎤 ")
        XCTAssertEqual(MessageSearch.linePrefix(author: nil, kind: "image", excerpt: "La plage"), "📷 ")
        XCTAssertEqual(MessageSearch.linePrefix(author: nil, kind: "poll", excerpt: "📊 Sondage : Où ?"), "",
                       "its text already starts with it")
        XCTAssertEqual(MessageSearch.linePrefix(author: "Léa", kind: "poll", excerpt: "…pizza ou crêpes ?"), "Léa : 📊 ",
                       "the start of the text was cut")
        XCTAssertEqual(MessageSearch.linePrefix(author: nil, kind: "bijou", excerpt: "💎 Bijou : Pique-nique"), "")
        XCTAssertEqual(MessageSearch.linePrefix(author: nil, kind: "bijou", excerpt: "…au parc"), "💎 ")
    }

    /// Without text to show (a photo without caption, a voice message not transcribed yet), the list's preview, whole.
    func testAMessageWithoutTextShowsItsPreview() {
        var photo = message("p", kind: "image")
        photo.image = ImageDTO(mime: "image/jpeg", width: 10, height: 10, animated: false)
        let line = MessageSearch.line(of: photo, query: "", author: "Léa") { "📷 Photo" }
        XCTAssertEqual(line.prefix, "Léa : ", "the preview carries its own pictogram")
        XCTAssertEqual(line.excerpt.text, "📷 Photo")
        XCTAssertTrue(line.excerpt.highlights.isEmpty)

        var file = message("f", kind: "file", body: "")
        file.file = FileDTO(name: "Facture.pdf", size: 10, mime: "application/pdf")
        let named = MessageSearch.line(of: file, query: "", author: nil) { XCTFail("not needed"); return "" }
        XCTAssertEqual(named.prefix, "📎 ")
        XCTAssertEqual(named.excerpt.text, "Facture.pdf")
    }

    func testThePositionShowsWhenPagesRemain() {
        XCTAssertEqual(MessageSearch.position(2, of: 12, more: false), "3 sur 12")
        XCTAssertEqual(MessageSearch.position(2, of: 12, more: true), "3 sur 12+")
    }

    /// Spec 2026-11-20-conversation-bijoux-design.md: a result from a Bijou's discussion names it before its author,
    /// and ↑ ↓ and « 3 sur 12 » count only the results of the conversation searched.
    func testTheResultsOfTheBijouxAreNamedAndSkipped() {
        XCTAssertEqual(MessageSearch.bijouResultAuthor(discussion: "Pique-nique", author: "Toi"), "💎 Pique-nique · Toi")
        let messages = [message("a"), message("x", in: "bijou"), message("b"), message("y", in: "bijou"),
                        message("z", in: "bijou")]
        XCTAssertEqual(MessageSearch.ownResults(messages, conversationId: "g"), [0, 2])
        XCTAssertEqual(MessageSearch.ownResults(messages, conversationId: nil), [0, 1, 2, 3, 4], "nil: every result")
        XCTAssertEqual(MessageSearch.older(than: 0, in: messages, conversationId: "g"), 2, "the Bijou's result skipped")
        XCTAssertNil(MessageSearch.older(than: 2, in: messages, conversationId: "g"), "only Bijou results after it")
        XCTAssertEqual(MessageSearch.older(than: 0, in: messages, conversationId: nil), 1)
        XCTAssertEqual(MessageSearch.newer(than: 2, in: messages, conversationId: "g"), 0)
        XCTAssertNil(MessageSearch.newer(than: 0, in: messages, conversationId: "g"))
        XCTAssertEqual(MessageSearch.position(of: 2, in: messages, conversationId: "g", more: false), "2 sur 2")
        XCTAssertEqual(MessageSearch.position(of: 2, in: messages, conversationId: "g", more: true), "2 sur 2+")
        XCTAssertNil(MessageSearch.position(of: 1, in: messages, conversationId: "g", more: false),
                     "a Bijou's result is never « shown » in the conversation")
        XCTAssertEqual(MessageSearch.position(of: 2, in: messages, conversationId: nil, more: false), "3 sur 5")
    }

    func testFailuresAreSortedByStatus() {
        XCTAssertEqual(MessageSearch.failure(for: FeatureUnavailable.messageSearch), .unavailable)
        XCTAssertEqual(MessageSearch.failure(for: APIError.http(status: 404, code: "http_404", message: "")), .unavailable)
        XCTAssertEqual(MessageSearch.failure(for: APIError.http(status: 429, code: "rate_limited", message: "")), .rateLimited)
        XCTAssertEqual(MessageSearch.failure(for: APIError.transport(.notConnectedToInternet)), .error)
        XCTAssertEqual(MessageSearch.failure(for: APIError.http(status: 500, code: "internal", message: "")), .error)
        XCTAssertEqual(MessageSearch.Failure.rateLimited.text, "Trop de recherches, réessaie dans un instant.")
        XCTAssertEqual(MessageSearch.Failure.unavailable.text, "La recherche n'est pas disponible sur ce serveur.")
    }

    // MARK: Paging

    func testPagesFollowNextBefore() {
        var results = MessageSearch.Results()
        XCTAssertEqual(results.phase, .searching)
        XCTAssertNil(results.nextBefore, "the first page starts from the newest")
        results.startLoading()
        XCTAssertFalse(results.canLoadMore, "one request at a time")
        results.append(page(["a", "b"], next: "b"))
        XCTAssertEqual(results.nextBefore, "b")
        XCTAssertTrue(results.canLoadMore)
        XCTAssertTrue(results.hasMore)
        XCTAssertEqual(results.phase, .results)
        results.startLoading()
        results.append(page(["b", "c"], next: nil))
        XCTAssertEqual(results.messages.map(\.id), ["a", "b", "c"], "a result already shown is not shown twice")
        XCTAssertTrue(results.reachedEnd)
        XCTAssertFalse(results.canLoadMore)
        XCTAssertFalse(results.hasMore)
    }

    func testAnEmptyFirstPageAndAFailure() {
        var empty = MessageSearch.Results()
        empty.startLoading()
        empty.append(page([], next: nil))
        XCTAssertEqual(empty.phase, .empty)

        var failed = MessageSearch.Results()
        failed.startLoading()
        failed.fail(.rateLimited)
        XCTAssertEqual(failed.phase, .failed(.rateLimited))
        XCTAssertFalse(failed.canLoadMore, "the end of the list reached again does not loop on the failure")
        failed.retry()
        XCTAssertTrue(failed.canLoadMore)
    }

    // MARK: The model

    @MainActor
    func testOneSearchAfterThePauseThenTheNextPage() async {
        let requests = Requests()
        let model = MessageSearchModel(debounce: .milliseconds(50)) { [self] query, before in
            await requests.add("\(query):\(before ?? "nil")")
            return before == nil ? page(["a", "b"], next: "b") : page(["c"], next: nil)
        }
        model.search("g")
        XCTAssertEqual(model.phase, .idle, "one character asks nothing")
        model.search("ga")
        model.search("  gare ")
        XCTAssertEqual(model.phase, .searching)
        await model.settle()
        var log = await requests.log
        XCTAssertEqual(log, ["gare:nil"], "one request for the keys typed in the pause, trimmed")
        XCTAssertEqual(model.results.messages.map(\.id), ["a", "b"])
        model.search("gare  ")
        model.loadMore()
        await model.settle()
        log = await requests.log
        XCTAssertEqual(log, ["gare:nil", "gare:b"], "the same query asks nothing again; the next page from next_before")
        XCTAssertEqual(model.results.messages.map(\.id), ["a", "b", "c"])
        model.loadMore()
        await model.settle()
        let last = await requests.log
        XCTAssertEqual(last.count, 2, "nothing after the last page")
        model.search("g")
        XCTAssertEqual(model.phase, .idle)
        XCTAssertTrue(model.results.messages.isEmpty)
    }

    @MainActor
    func testAnAnswerForAnotherQueryIsDropped() async {
        let model = MessageSearchModel(debounce: .milliseconds(10)) { [self] query, _ in
            if query == "lent" { try await Task.sleep(for: .milliseconds(300)) }
            return page([query], next: nil)
        }
        model.search("lent")
        try? await Task.sleep(for: .milliseconds(60))
        model.search("vite")
        await model.settle()
        try? await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(model.results.messages.map(\.id), ["vite"])
    }

    @MainActor
    func testFailuresThenRetry() async {
        let requests = Requests()
        let failing = FailSwitch()
        let model = MessageSearchModel(debounce: .milliseconds(10)) { [self] query, before in
            await requests.add(query)
            if query == "ancien" { throw FeatureUnavailable.messageSearch }
            if query == "trop" { throw APIError.http(status: 429, code: "rate_limited", message: "") }
            if await failing.on { throw APIError.transport(.notConnectedToInternet) }
            return page(["r"], next: nil)
        }
        model.search("ancien")
        await model.settle()
        XCTAssertEqual(model.phase, .failed(.unavailable))
        model.search("trop")
        await model.settle()
        XCTAssertEqual(model.phase, .failed(.rateLimited))
        await failing.set(true)
        model.search("panne")
        await model.settle()
        XCTAssertEqual(model.phase, .failed(.error))
        await failing.set(false)
        model.retry()
        await model.settle()
        XCTAssertEqual(model.phase, .results)
        let log = await requests.log
        XCTAssertEqual(log, ["ancien", "trop", "panne", "panne"])
    }

    /// A 404 once is remembered for the session: no request at the next keys.
    @MainActor
    func testA404IsRememberedForTheSession() async {
        let requests = Requests()
        let availability = SearchAvailability()
        let model = MessageSearchModel(debounce: .milliseconds(10), availability: availability) { query, _ in
            await requests.add(query)
            throw APIError.http(status: 404, code: "http_404", message: "")
        }
        model.search("gare")
        await model.settle()
        XCTAssertEqual(model.phase, .failed(.unavailable))
        XCTAssertFalse(availability.messagesSupported)
        model.search("gare de lyon")
        XCTAssertEqual(model.phase, .failed(.unavailable), "at once")
        await model.settle()
        let log = await requests.log
        XCTAssertEqual(log, ["gare"], "not asked again")
        let other = MessageSearchModel(debounce: .milliseconds(10), availability: availability) { _, _ in
            SearchPageDTO(messages: [])
        }
        other.search("gare")
        XCTAssertEqual(other.phase, .failed(.unavailable), "nor by another search of the session")
    }

    @MainActor
    func testUpAndDownWalkTheResultsLoadingTheNextPage() async {
        let requests = Requests()
        let model = MessageSearchModel(debounce: .milliseconds(10)) { [self] _, before in
            await requests.add(before ?? "nil")
            return before == nil ? page(["a", "b"], next: "b") : page(["c"], next: nil)
        }
        model.search("gare")
        await model.settle()
        XCTAssertNil(model.positionText)
        XCTAssertFalse(model.canGoOlder)
        model.select(0)
        XCTAssertEqual(model.selectedMessage?.id, "a")
        XCTAssertEqual(model.positionText, "1 sur 2+")
        XCTAssertFalse(model.canGoNewer, "↓ greyed on the first result")
        XCTAssertTrue(model.canGoOlder)
        let firstRequest = model.selectionRequest
        model.older()
        XCTAssertEqual(model.selectedMessage?.id, "b")
        XCTAssertEqual(model.selectionRequest, firstRequest + 1)
        XCTAssertTrue(model.canGoOlder, "more pages remain")
        model.older()
        XCTAssertFalse(model.canGoOlder, "one page at a time")
        await model.settle()
        XCTAssertEqual(model.selectedMessage?.id, "c", "shown once its page is there")
        XCTAssertEqual(model.positionText, "3 sur 3")
        XCTAssertFalse(model.canGoOlder, "↑ greyed on the last result")
        model.newer()
        XCTAssertEqual(model.selectedMessage?.id, "b")
        model.select(1)
        XCTAssertEqual(model.selectionRequest, firstRequest + 4, "the same result again goes to it again")
        let log = await requests.log
        XCTAssertEqual(log, ["nil", "b"])
        model.search("autre")
        XCTAssertNil(model.selected, "a new query starts over")
    }

    /// ↑ skips the results from the Bijoux' discussions, loading the next page when only those are left, and the
    /// position never counts them.
    @MainActor
    func testUpAndDownSkipTheResultsOfTheBijoux() async {
        let requests = Requests()
        let model = MessageSearchModel(debounce: .milliseconds(10), conversationId: "g") { [self] _, before in
            await requests.add(before ?? "nil")
            switch before {
            case nil: return page(["a", "bj1", "c"], next: "c")
            case "c": return page(["bj2", "bj3"], next: "bj3")
            default: return page(["bj4", "d"], next: nil)
            }
        }
        model.search("gare")
        await model.settle()
        model.select(0)
        XCTAssertEqual(model.positionText, "1 sur 2+", "the Bijou's result is not counted")
        model.older()
        XCTAssertEqual(model.selectedMessage?.id, "c", "the Bijou's result skipped")
        XCTAssertEqual(model.positionText, "2 sur 2+")
        XCTAssertTrue(model.canGoNewer)
        XCTAssertTrue(model.canGoOlder, "more pages remain")
        model.older()
        await model.settle()
        XCTAssertEqual(model.selectedMessage?.id, "d", "pages of Bijou results only are passed by")
        XCTAssertEqual(model.positionText, "3 sur 3")
        XCTAssertFalse(model.canGoOlder)
        model.newer()
        XCTAssertEqual(model.selectedMessage?.id, "c")
        model.newer()
        XCTAssertEqual(model.selectedMessage?.id, "a")
        XCTAssertFalse(model.canGoNewer)
        let log = await requests.log
        XCTAssertEqual(log, ["nil", "c", "bj3"])
    }

    // MARK: Contract

    func testTheSearchPageFixtureDecodes() throws {
        let page = try Fixture.decode(SearchPageDTO.self, "search_page")
        XCTAssertEqual(page.messages.map(\.seq), [12])
        XCTAssertEqual(page.nextBefore, "a0000000-0000-4000-8000-00000000000d", "the id of the page's last message")
        let found = try XCTUnwrap(page.messages.first)
        XCTAssertEqual(found.body, "On se retrouve au Café de la gare ?")
        XCTAssertEqual(MessageSearch.excerpt(of: found, query: "cafe").highlightedParts, ["Café"])
    }

    func testTheHistoryPageFixtureDecodes() throws {
        let page = try Fixture.decode(MessagesPageDTO.self, "messages_page")
        XCTAssertEqual(page.messages.map(\.seq), [4])
        XCTAssertEqual(page.reactions.map(\.emoji), ["👍"])
        XCTAssertEqual(page.reactions.first?.messageId, page.messages.first?.id)
    }
}

private actor FailSwitch {
    private(set) var on = false
    func set(_ value: Bool) { on = value }
}
