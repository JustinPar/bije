import XCTest
@testable import BijeKit

/// « Médias, liens et fichiers » (spec 2026-10-20-media-links-files-design.md): the server's pages, the link a row of
/// « Liens » shows, the paging, and the texts of the selection bar.
@MainActor
final class SharedMediaTests: XCTestCase {
    // MARK: Links

    /// The first link of a text is the first of the shared cases (`contract/cases/links.json`), nil without one.
    func testTheFirstLinkFollowsTheSharedLinkCases() throws {
        struct Case: Decodable {
            struct Link: Decodable { let url: String }
            let input: String
            let links: [Link]
        }
        let url = Fixture.directory.deletingLastPathComponent().appendingPathComponent("cases/links.json")
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: url))
        XCTAssertFalse(cases.isEmpty)
        for item in cases {
            XCTAssertEqual(SharedMedia.firstLink(in: item.input)?.absoluteString, item.links.first?.url, item.input)
        }
    }

    func testCodeBlocksHoldNoLink() {
        XCTAssertNil(SharedMedia.firstLink(in: "```\nhttps://exemple.fr\n```"))
        XCTAssertEqual(SharedMedia.firstLink(in: "```\nhttps://exemple.fr\n```\nvoir www.autre.fr")?.absoluteString,
                       "https://www.autre.fr")
        XCTAssertEqual(SharedMedia.firstLink(in: "# Titre\n- [le plan](https://exemple.fr/plan)")?.absoluteString,
                       "https://exemple.fr/plan")
    }

    private func text(_ body: String, preview: LinkPreviewDTO? = nil) -> MessageDTO {
        var message = Make.message("t1", in: "g", seq: 1, body: body)
        message.linkPreview = preview
        return message
    }

    /// The card's link first (it is the one the bubble shows), else the text's first; the card's title, else the site.
    func testALinkRowShowsTheCardElseTheText() throws {
        let card = LinkPreviewDTO(url: "https://www.exemple.fr/article", siteName: "Exemple", title: "Titre de la page")
        let withCard = text("lis ça https://www.exemple.fr/article", preview: card)
        let url = try XCTUnwrap(SharedMedia.link(of: withCard))
        XCTAssertEqual(url.absoluteString, "https://www.exemple.fr/article")
        XCTAssertEqual(SharedMedia.linkTitle(of: withCard, url: url), "Titre de la page")

        var untitled = card
        untitled.title = nil
        XCTAssertEqual(SharedMedia.linkTitle(of: text("x", preview: untitled), url: url), "Exemple")

        let bare = text("on se voit sur www.exemple.fr/salle et exemple.org")
        let first = try XCTUnwrap(SharedMedia.link(of: bare))
        XCTAssertEqual(first.absoluteString, "https://www.exemple.fr/salle")
        XCTAssertEqual(SharedMedia.linkTitle(of: bare, url: first), "exemple.fr", "the host without « www. »")

        // A card that is not a web link (never shown) gives way to the text.
        let script = text("www.exemple.fr", preview: LinkPreviewDTO(url: "javascript:alert(1)", title: "Piège"))
        XCTAssertEqual(SharedMedia.link(of: script)?.absoluteString, "https://www.exemple.fr")
        XCTAssertNil(SharedMedia.link(of: text("rien ici")))
    }

    // MARK: Texts

    func testTheTabsAndTheirEmptyTexts() {
        XCTAssertEqual(SharedTab.allCases.map(\.rawValue), ["media", "links", "files"])
        XCTAssertEqual(SharedTab.allCases.map(SharedMedia.title(of:)), ["Médias", "Liens", "Fichiers"])
        XCTAssertEqual(SharedTab.allCases.map(SharedMedia.emptyText(of:)), ["Aucun média", "Aucun lien", "Aucun fichier"])
    }

    func testTheSelectionBarSpeaksFrench() {
        XCTAssertEqual([0, 1, 2, 12].map(SharedMedia.selectionText), ["0 sélectionné", "1 sélectionné", "2 sélectionnés",
                                                                       "12 sélectionnés"])
        XCTAssertEqual(SharedMedia.savedText(.media, saved: 3, total: 3), "3 photos enregistrées")
        XCTAssertEqual(SharedMedia.savedText(.media, saved: 1, total: 1), "1 photo enregistrée")
        XCTAssertEqual(SharedMedia.savedText(.media, saved: 2, total: 3), "2 sur 3 enregistrées")
        XCTAssertEqual(SharedMedia.savedText(.media, saved: 1, total: 3), "1 sur 3 enregistrée")
        XCTAssertEqual(SharedMedia.savedText(.files, saved: 3, total: 3), "3 fichiers enregistrés")
        XCTAssertEqual(SharedMedia.savedText(.files, saved: 1, total: 1), "1 fichier enregistré")
        XCTAssertEqual(SharedMedia.savedText(.files, saved: 2, total: 3), "2 sur 3 enregistrés")
        XCTAssertEqual(SharedMedia.copiedText(1), "1 lien copié")
        XCTAssertEqual(SharedMedia.copiedText(3), "3 liens copiés")
    }

    func testTheBylineUsesTheListDates() {
        let now = Make.t0
        XCTAssertEqual(SharedMedia.byline(author: "Léa", date: now.addingTimeInterval(-86_400), now: now), "Léa · Hier")
    }

    /// Several items in one folder (Mac): `-2`, `-3` before the extension, never over a file already there.
    func testNamesInOneFolderNeverCollide() {
        var taken: Set<String> = ["Bije-2026-10-12-163005.jpg", "Bije-2026-10-12-163005-2.jpg", "notes", ".bashrc"]
        XCTAssertEqual(SharedMedia.uniqueFileName("Bije-2026-10-12-163005.jpg", taken: taken.contains),
                       "Bije-2026-10-12-163005-3.jpg")
        XCTAssertEqual(SharedMedia.uniqueFileName("rapport.pdf", taken: taken.contains), "rapport.pdf")
        XCTAssertEqual(SharedMedia.uniqueFileName("notes", taken: taken.contains), "notes-2")
        XCTAssertEqual(SharedMedia.uniqueFileName(".bashrc", taken: taken.contains), ".bashrc-2")
        taken.insert("archive.tar.gz")
        XCTAssertEqual(SharedMedia.uniqueFileName("archive.tar.gz", taken: taken.contains), "archive.tar-2.gz")
    }

    // MARK: Paging

    private func photo(_ seq: Int64) -> MessageDTO {
        var message = Make.message("p\(seq)", in: "g", seq: seq, body: "")
        message.kind = "image"
        message.mediaId = "media-\(seq)"
        return message
    }

    func testPagesFollowEachOtherUntilAShortOne() {
        var list = SharedMedia.List()
        XCTAssertTrue(list.canLoadMore)
        XCTAssertNil(list.nextBefore, "the first page starts from the newest")
        list.startLoading()
        XCTAssertFalse(list.canLoadMore, "one request at a time")
        list.append(SharedPageDTO(messages: (Int64(51)...100).reversed().map(photo), nextBefore: 51))
        XCTAssertEqual(list.nextBefore, 51)
        XCTAssertTrue(list.canLoadMore)
        list.startLoading()
        // The newest of this page was already shown (it moved while paging): not twice.
        list.append(SharedPageDTO(messages: [photo(51)] + (Int64(40)...50).reversed().map(photo), nextBefore: nil))
        XCTAssertEqual(list.messages.count, 61)
        XCTAssertEqual(list.messages.map(\.seq).last, 40)
        XCTAssertTrue(list.reachedEnd)
        XCTAssertFalse(list.canLoadMore)
        XCTAssertFalse(list.isEmpty)
    }

    /// A page of « Liens » cut short by the server's scan limit, even empty, still goes on from its `nextBefore`.
    func testAShortPageWithANextBeforeGoesOn() {
        var list = SharedMedia.List()
        list.startLoading()
        list.append(SharedPageDTO(messages: [photo(900)], nextBefore: 400))
        XCTAssertEqual(list.nextBefore, 400)
        XCTAssertTrue(list.canLoadMore)
        list.startLoading()
        list.append(SharedPageDTO(messages: [], nextBefore: 120))
        XCTAssertEqual(list.nextBefore, 120)
        XCTAssertFalse(list.isEmpty)
        XCTAssertTrue(list.canLoadMore)
        list.startLoading()
        list.append(SharedPageDTO(messages: [photo(80)], nextBefore: nil))
        XCTAssertEqual(list.messages.map(\.seq), [900, 80])
        XCTAssertTrue(list.reachedEnd)
    }

    func testAFailureWaitsForRetry() {
        var list = SharedMedia.List()
        list.startLoading()
        list.fail("Pas de connexion au serveur.")
        XCTAssertEqual(list.error, "Pas de connexion au serveur.")
        XCTAssertFalse(list.canLoadMore, "reaching the end of the list again does not loop on the failure")
        list.retry()
        XCTAssertTrue(list.canLoadMore)
        list.startLoading()
        list.append(SharedPageDTO(messages: []))
        XCTAssertTrue(list.isEmpty)
        XCTAssertNil(list.error)
    }

    // MARK: Wire

    func testAPageAsksForTheTabTheCursorAndTheSize() async throws {
        StubURLProtocol.reset()
        StubURLProtocol.handler = { _ in .init(status: 200, body: try Fixture.data("shared_page")) }
        let client = HTTPAPIClient(baseURL: URL(string: "http://localhost:8080")!, tokens: InMemoryTokenStore("tok"),
                                   session: StubURLProtocol.session())
        let page = try await client.shared(conversationId: "g", tab: .media, before: nil, limit: 50)
        XCTAssertEqual(page.messages.map(\.seq), [11])
        var request = try XCTUnwrap(StubURLProtocol.captured.first)
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.url?.absoluteString, "http://localhost:8080/conversations/g/shared?tab=media&limit=50")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer tok")

        StubURLProtocol.captured = []
        _ = try await client.shared(conversationId: "g", tab: .links, before: 11, limit: 50)
        request = try XCTUnwrap(StubURLProtocol.captured.first)
        XCTAssertEqual(request.url?.absoluteString, "http://localhost:8080/conversations/g/shared?tab=links&before=11&limit=50")
    }

    private func makeLive(_ api: FakeAPIClient) throws -> LiveSession {
        LiveSession(me: Make.me, serverURL: URL(string: "http://localhost:8080")!, store: try Store.inMemory(), api: api,
                    tokens: InMemoryTokenStore("tok"), socket: FakeSocketClient(), connectivity: ConnectivityMonitor(),
                    networkUpdates: AsyncStream { _ in })
    }

    /// Read online each time, 50 at a time; a server older than the page answers 404.
    func testTheSessionAsksPagesOf50() async throws {
        let api = FakeAPIClient()
        api.sharedPages["g:files:12"] = .success(SharedPageDTO(messages: [photo(11)]))
        let live = try makeLive(api)
        let page = try await live.sharedPage(conversationId: "g", tab: .files, before: 12)
        XCTAssertEqual(page.messages.map(\.id), ["p11"])
        XCTAssertEqual(api.calls, ["shared:g:files:12:50"])

        api.sharedPages["g:media:nil"] = .failure(APIError.http(status: 404, code: "http_404", message: ""))
        do {
            _ = try await live.sharedPage(conversationId: "g", tab: .media, before: nil)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? FeatureUnavailable, .sharedMedia)
            XCTAssertEqual(UserFacingError.message(for: error),
                           "Ton serveur ne propose pas encore cette page. Réessaie après sa mise à jour.")
        }

        api.sharedPages["g:links:nil"] = .failure(APIError.transport(.notConnectedToInternet))
        do {
            _ = try await live.sharedPage(conversationId: "g", tab: .links, before: nil)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(UserFacingError.message(for: error), "Pas de connexion au serveur.")
        }
        live.stop()
    }
}
