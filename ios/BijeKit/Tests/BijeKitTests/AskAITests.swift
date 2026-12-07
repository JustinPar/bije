import XCTest
@testable import BijeKit

private actor Questions {
    private(set) var log: [String] = []
    func add(_ question: String) { log.append(question) }
}

/// A gate a test opens to let an answer through.
private actor Gate {
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var open = false

    func wait() async {
        if open { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        open = true
        waiters.forEach { $0.resume() }
        waiters = []
    }
}

/// « Demander à l'IA » (spec 2026-11-06-ask-ai-search-design.md): the answer's shape, the texts, the card's states.
/// Foundation only: no store, no network. Only the model's tests run on the main actor (a main-actor class breaks the
/// test discovery of Linux, where these run too).
final class AskAITests: XCTestCase {
    private nonisolated func answer(_ text: String = "Le 12 novembre, chez Tom.", queries: [String] = ["anniv"]) -> AskAnswerDTO {
        AskAnswerDTO(answer: text, sources: [], queries: queries, model: "test")
    }

    // MARK: Contract and texts

    func testTheFixtureDecodes() throws {
        let found = try Fixture.decode(AskAnswerDTO.self, "search_ask")
        XCTAssertEqual(found.answer, "Le 12 novembre, chez Tom.")
        XCTAssertEqual(found.sources.map(\.seq), [13])
        XCTAssertEqual(found.sources.first?.body, "On fait ça le 12 chez Tom")
        XCTAssertEqual(found.queries, ["anniv", "anniversaire Léa"])
        XCTAssertEqual(found.model, "gemma4:31b")
        XCTAssertEqual(AskAI.searchedLine(found.queries), "Cherché : anniv · anniversaire Léa")
    }

    func testTheQuestionAndItsLines() {
        XCTAssertNil(AskAI.question(" a "), "one character: no row")
        XCTAssertEqual(AskAI.question("  le code du portail ? \n"), "le code du portail ?")
        XCTAssertEqual(AskAI.question(String(repeating: "é", count: 400))?.unicodeScalars.count, 300,
                       "cut to the server's 300")
        XCTAssertEqual(AskAI.quoted("le code ?"), "« le code ? »")
        XCTAssertEqual(AskAI.searchedLine(["anniv"]), "Cherché : anniv")
        XCTAssertNil(AskAI.searchedLine([]))
        XCTAssertNil(AskAI.searchedLine(["  "]))
    }

    func testEachFailureHasItsText() {
        let cases: [(Error, AskAI.Failure, String, Bool)] = [
            (APIError.http(status: 503, code: "ai_unavailable", message: ""), .unavailable,
             "L'IA est indisponible pour le moment.", true),
            (APIError.http(status: 504, code: "ai_timeout", message: ""), .timedOut,
             "L'IA met trop de temps, réessaie plus tard.", true),
            (APIError.transport(.timedOut), .timedOut, "L'IA met trop de temps, réessaie plus tard.", true),
            // A gateway's 503 or 504, without the server's JSON code.
            (APIError.http(status: 503, code: "http_503", message: ""), .unavailable,
             "L'IA est indisponible pour le moment.", true),
            (APIError.http(status: 504, code: "http_504", message: ""), .timedOut,
             "L'IA met trop de temps, réessaie plus tard.", true),
            (APIError.http(status: 429, code: "rate_limited", message: ""), .rateLimited,
             "Trop de questions à l'IA, réessaie plus tard.", false),
            (FeatureUnavailable.askAI, .notSupported, "L'IA n'est pas disponible sur ce serveur.", false),
            (APIError.http(status: 404, code: "http_404", message: ""), .notSupported,
             "L'IA n'est pas disponible sur ce serveur.", false),
            (APIError.transport(.notConnectedToInternet), .unreachable, "Impossible de joindre l'IA.", true),
            (APIError.http(status: 500, code: "internal", message: ""), .unreachable, "Impossible de joindre l'IA.", true),
        ]
        for (error, failure, text, retry) in cases {
            XCTAssertEqual(AskAI.failure(for: error), failure, "\(error)")
            XCTAssertEqual(failure.text, text)
            XCTAssertEqual(failure.canRetry, retry, "\(failure)")
        }
    }

    // MARK: The card

    @MainActor
    func testTheRowAsksThenShowsTheAnswer() async {
        let questions = Questions()
        let model = AskAIModel(availability: SearchAvailability()) { [self] question in
            await questions.add(question)
            return answer()
        }
        XCTAssertFalse(model.isShown, "nothing typed")
        model.update("c")
        XCTAssertFalse(model.isShown, "one character")
        model.update("  code portail ")
        XCTAssertTrue(model.isShown, "from 2 characters, even before any search answered")
        XCTAssertEqual(model.card, .row)
        XCTAssertEqual(model.question, "code portail")
        var log = await questions.log
        XCTAssertTrue(log.isEmpty, "nothing is asked before the row is touched")
        model.ask()
        XCTAssertEqual(model.card, .loading)
        await model.settle()
        XCTAssertEqual(model.card, .answer(answer()))
        log = await questions.log
        XCTAssertEqual(log, ["code portail"])
        model.update("code portail  ")
        XCTAssertEqual(model.card, .answer(answer()), "the same question once trimmed keeps the answer")
        model.update("")
        XCTAssertEqual(model.card, .row, "an emptied field forgets the card")
        XCTAssertFalse(model.isShown)
    }

    @MainActor
    func testAnAnswerForAnOlderQuestionIsDropped() async {
        let gate = Gate()
        let model = AskAIModel(availability: SearchAvailability()) { [self] question in
            if question == "ancienne" { await gate.wait() }
            return answer(question)
        }
        model.update("ancienne")
        model.ask()
        model.update("nouvelle")
        XCTAssertEqual(model.card, .row, "editing the query brings the row back")
        await gate.release()
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(model.card, .row, "the old question's answer is ignored")
        model.ask()
        await model.settle()
        XCTAssertEqual(model.card, .answer(answer("nouvelle")))
    }

    @MainActor
    func testLeavingStopsTheQuestionAndBringsTheRowBack() async {
        let gate = Gate()
        let model = AskAIModel(availability: SearchAvailability()) { [self] question in
            await gate.wait()
            return answer(question)
        }
        model.update("code portail")
        model.ask()
        XCTAssertEqual(model.card, .loading)
        model.cancel()
        XCTAssertEqual(model.card, .row, "back on the screen, the row asks again")
        await gate.release()
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(model.card, .row, "the stopped question's answer is ignored")
        model.ask()
        await model.settle()
        XCTAssertEqual(model.card, .answer(answer("code portail")))
    }

    @MainActor
    func testFailuresThenRetry() async {
        let failing = Failing()
        let model = AskAIModel(availability: SearchAvailability()) { [self] _ in
            if let error = await failing.next() { throw error }
            return answer()
        }
        model.update("code portail")
        await failing.set(APIError.http(status: 503, code: "ai_unavailable", message: ""))
        model.ask()
        await model.settle()
        XCTAssertEqual(model.card, .failed(.unavailable))
        model.ask()
        await model.settle()
        XCTAssertEqual(model.card, .answer(answer()), "« Réessayer » asks again")

        model.update("autre question")
        await failing.set(APIError.http(status: 429, code: "rate_limited", message: ""))
        model.ask()
        await model.settle()
        XCTAssertEqual(model.card, .failed(.rateLimited))
        model.ask()
        XCTAssertEqual(model.card, .failed(.rateLimited), "no « Réessayer » after 429")
        XCTAssertTrue(model.isShown, "the card stays")
    }

    @MainActor
    func testA404HidesTheRowForTheRestOfTheSession() async {
        let availability = SearchAvailability()
        let model = AskAIModel(availability: availability) { _ in throw FeatureUnavailable.askAI }
        let other = AskAIModel(availability: availability) { [self] _ in answer() }
        model.update("code portail")
        other.update("code portail")
        model.ask()
        await model.settle()
        XCTAssertEqual(model.card, .failed(.notSupported))
        XCTAssertTrue(model.isShown, "the card says why")
        XCTAssertFalse(other.isShown, "no row elsewhere either")
        model.update("autre chose")
        XCTAssertFalse(model.isShown, "no row for another question")
        XCTAssertFalse(availability.askAISupported)
        XCTAssertTrue(availability.messagesSupported)
    }

    /// A 404 of the message search, once, for the session: the row does not come back at each key.
    @MainActor
    func testNoRowWithoutMessageSearch() async {
        let availability = SearchAvailability()
        let search = MessageSearchModel(debounce: .milliseconds(10), availability: availability) { _, _ in
            throw FeatureUnavailable.messageSearch
        }
        let model = AskAIModel(availability: availability) { [self] _ in answer() }
        model.update("code portail")
        XCTAssertTrue(model.isShown)
        search.search("code portail")
        await search.settle()
        XCTAssertEqual(search.phase, .failed(.unavailable))
        XCTAssertFalse(availability.messagesSupported)
        XCTAssertFalse(model.isShown, "the message search answered 404")
        model.update("code portail ?")
        XCTAssertFalse(model.isShown, "nor for the next key")
    }
}

/// The error the next question gets (nil: it is answered), once.
private actor Failing {
    private var error: Error?
    func set(_ error: Error) { self.error = error }
    func next() -> Error? {
        defer { error = nil }
        return error
    }
}
