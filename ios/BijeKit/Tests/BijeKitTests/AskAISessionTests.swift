import XCTest
@testable import BijeKit

/// « Demander à l'IA » against the server (spec 2026-11-06-ask-ai-search-design.md): the request, and the session's
/// wrapper.
@MainActor
final class AskAISessionTests: XCTestCase {
    private func makeLive(_ api: FakeAPIClient) throws -> LiveSession {
        LiveSession(me: Make.me, serverURL: URL(string: "http://localhost:8080")!, store: try Store.inMemory(), api: api,
                    tokens: InMemoryTokenStore("tok"), socket: FakeSocketClient(), connectivity: ConnectivityMonitor(),
                    networkUpdates: AsyncStream { _ in })
    }

    /// A POST with the question and the conversation (none: all of mine), waiting long enough for two AI calls.
    func testTheRequestCarriesTheQuestionAndWaitsLong() async throws {
        StubURLProtocol.reset()
        StubURLProtocol.handler = { _ in .init(status: 200, body: try Fixture.data("search_ask")) }
        let client = HTTPAPIClient(baseURL: URL(string: "http://localhost:8080")!, tokens: InMemoryTokenStore("tok"),
                                   session: StubURLProtocol.session())
        let found = try await client.askAI(question: "le code du portail ?", conversationId: "g")
        XCTAssertEqual(found.sources.map(\.seq), [13])
        var request = try XCTUnwrap(StubURLProtocol.captured.first)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.absoluteString, "http://localhost:8080/search/ask")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer tok")
        XCTAssertEqual(String(decoding: request.httpBody ?? Data(), as: UTF8.self),
                       #"{"conversation_id":"g","question":"le code du portail ?"}"#)
        XCTAssertGreaterThanOrEqual(request.timeoutInterval, 360)

        StubURLProtocol.captured = []
        _ = try await client.askAI(question: "anniv", conversationId: nil)
        request = try XCTUnwrap(StubURLProtocol.captured.first)
        XCTAssertEqual(String(decoding: request.httpBody ?? Data(), as: UTF8.self), #"{"question":"anniv"}"#,
                       "no conversation: all of mine")
    }

    /// A server older than the feature answers 404; 429 stays itself (« Trop de questions à l'IA »).
    func testTheSessionMapsAnOlderServer() async throws {
        let api = FakeAPIClient()
        api.askResult = .success(AskAnswerDTO(answer: AskAI.nothingFound, queries: ["code"], model: "m"))
        let live = try makeLive(api)
        let found = try await live.askAI(question: "le code ?", conversationId: nil)
        XCTAssertEqual(found.answer, "Je n'ai trouvé aucun message sur ce sujet.")
        XCTAssertEqual(api.calls, ["ask:le code ?:nil"])

        api.askResult = .failure(APIError.http(status: 404, code: "http_404", message: ""))
        do {
            _ = try await live.askAI(question: "le code ?", conversationId: "g")
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? FeatureUnavailable, .askAI)
            XCTAssertEqual(AskAI.failure(for: error), .notSupported)
            XCTAssertEqual(UserFacingError.message(for: error), "L'IA n'est pas disponible sur ce serveur.")
        }

        api.askResult = .failure(APIError.http(status: 429, code: "rate_limited", message: ""))
        do {
            _ = try await live.askAI(question: "le code ?", conversationId: nil)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(AskAI.failure(for: error), .rateLimited)
        }
        XCTAssertFalse(live.searchAvailability.askAISupported, "the 404 is remembered for the session")
        live.stop()
    }

    /// The session's flag is the one the screens' models share: a 404 in one place hides the row everywhere.
    func testA404HidesTheRowForTheSession() async throws {
        let api = FakeAPIClient()
        api.askResult = .failure(APIError.http(status: 404, code: "http_404", message: ""))
        let live = try makeLive(api)
        let model = AskAIModel(availability: live.searchAvailability) { question in
            try await live.askAI(question: question, conversationId: nil)
        }
        model.update("le code ?")
        XCTAssertTrue(model.isShown)
        model.ask()
        await model.settle()
        XCTAssertEqual(model.card, .failed(.notSupported))
        XCTAssertFalse(live.searchAvailability.askAISupported)
        model.update("autre chose")
        XCTAssertFalse(model.isShown)
        live.stop()
    }

    /// A source (or result) with no text to show takes the conversation list's preview of it.
    func testATextlessSourceShowsTheListPreview() {
        var photo = Make.message("p", in: "g", seq: 1, body: "")
        photo.kind = "image"
        var voice = Make.message("v", in: "g", seq: 2, body: "")
        voice.kind = "voice"
        voice.voice = VoiceDTO(durationMs: 42_000)
        let lines = [photo, voice].map { message in
            MessageSearch.line(of: message, query: "", author: nil) { Queries.previewText(of: message) }.excerpt.text
        }
        XCTAssertEqual(lines, ["📷 Photo", "🎤 Message vocal (0:42)"])
    }
}
