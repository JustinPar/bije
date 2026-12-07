import GRDB
import XCTest
@testable import BijeKit

/// A GIF chosen in the picker (#13): shown at once, uploaded by its id, the same retries as a photo.
final class GifSendTests: XCTestCase {
    private var store: Store!
    private var api: FakeAPIClient!
    private let item = GifItem(id: "chat-qui-danse-7Hx2", title: "Chat qui danse", width: 220, height: 124)

    override func setUpWithError() throws {
        store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 1)
        api = FakeAPIClient()
        api.sendHandler = { conversationId, request in
            MessageDTO(id: "s1", conversationId: conversationId, seq: 1, authorId: Make.me, kind: request.kind,
                       body: request.body ?? "", mediaId: request.mediaId, replyToId: request.replyToId,
                       clientId: request.clientId, createdAt: Make.t0,
                       image: ImageDTO(mime: "image/webp", width: 498, height: 280, animated: true))
        }
    }

    private func page() throws -> [MessageRow] {
        try store.reader.read { db in try Queries.messagePage(db, conversationId: "g", me: Make.me, limit: 10) }
    }

    func testThePendingBubbleShowsThePreviewThenTheServerMessage() async throws {
        let clientId = try store.enqueueGif(conversationId: "g", gifId: item.id, width: item.width, height: item.height,
                                            replyToId: "m0", authorId: Make.me)
        let pending = try XCTUnwrap(try page().first { $0.message.clientId == clientId })
        XCTAssertEqual(pending.message.kind, "image")
        XCTAssertEqual(pending.message.body, "")
        XCTAssertEqual(pending.message.image, ImageDTO(mime: "image/webp", width: 220, height: 124, animated: true))
        XCTAssertEqual(pending.pendingGifId, item.id)
        XCTAssertNil(pending.pendingImage)

        api.gifUploadHandler = { id in
            XCTAssertEqual(id, "chat-qui-danse-7Hx2")
            return UploadResponse(id: "media9", width: 498, height: 280, size: 184_320, mime: "image/webp")
        }
        await Outbox(api: api, store: store, onProgress: { _, _ in }).flush()
        XCTAssertEqual(api.calls.filter { $0.hasPrefix("upload") }, ["upload:gif:chat-qui-danse-7Hx2"])
        XCTAssertEqual(api.sentRequests.first?.kind, "image")
        XCTAssertEqual(api.sentRequests.first?.mediaId, "media9")
        XCTAssertEqual(api.sentRequests.first?.replyToId, "m0")
        let sent = try XCTUnwrap(try page().first { $0.message.clientId == clientId })
        XCTAssertEqual(sent.message.status, .sent)
        XCTAssertNil(sent.pendingGifId)
    }

    func testOfflineKeepsItPendingAndUploadsOnce() async throws {
        let clientId = try store.enqueueGif(conversationId: "g", gifId: item.id, width: 220, height: 124,
                                            replyToId: nil, authorId: Make.me)
        api.gifUploadHandler = { _ in UploadResponse(id: "media9", width: 498, height: 280, size: 1, mime: "image/webp") }
        let send = api.sendHandler
        api.sendHandler = { _, _ in throw APIError.transport(.notConnectedToInternet) }
        await Outbox(api: api, store: store, onProgress: { _, _ in }).flush()
        XCTAssertEqual(try page().first { $0.message.clientId == clientId }?.message.status, .pending)
        api.sendHandler = send
        await Outbox(api: api, store: store, onProgress: { _, _ in }).flush()
        XCTAssertEqual(api.calls.filter { $0.hasPrefix("upload") }.count, 1, "the media id is kept: never uploaded twice")
        XCTAssertEqual(api.sentRequests.last?.mediaId, "media9")
    }

    func testAnUnknownGifFailsLikeARefusedPhoto() async throws {
        let clientId = try store.enqueueGif(conversationId: "g", gifId: item.id, width: 220, height: 124,
                                            replyToId: nil, authorId: Make.me)
        api.gifUploadHandler = { _ in throw APIError.http(status: 404, code: "not_found", message: "unknown gif") }
        await Outbox(api: api, store: store, onProgress: { _, _ in }).flush()
        XCTAssertEqual(try page().first { $0.message.clientId == clientId }?.message.status, .failed)
    }

    @MainActor
    func testTheSessionSearchesOrShowsTheTrends() async throws {
        let live = LiveSession(me: Make.me, serverURL: URL(string: "http://localhost:8080")!, store: store, api: api,
                               tokens: InMemoryTokenStore("tok"), socket: FakeSocketClient(),
                               connectivity: ConnectivityMonitor(), networkUpdates: AsyncStream { _ in })
        defer { live.stop() }
        let page = GifPage(items: [item], hasNext: false)
        api.gifPages = ["trending:1": .success(page), "search:chat:2": .success(page)]
        _ = try await live.gifs(query: "", page: 1)
        _ = try await live.gifs(query: "chat", page: 2)
        XCTAssertEqual(api.calls.filter { $0.hasPrefix("gifs") }, ["gifs:trending:1", "gifs:search:chat:2"])
        XCTAssertEqual(GifQuery.normalized("  chat \n"), "chat")
        XCTAssertEqual(GifQuery.normalized(String(repeating: "é", count: 120)), String(repeating: "é", count: 100))
    }

    func testMediaAuthCoversThePreviews() {
        let base = URL(string: "http://localhost:8080")!
        XCTAssertEqual(MediaAuth.gifPreviewURL(baseURL: base, id: "chat qui/danse").absoluteString,
                       "http://localhost:8080/gifs/preview/chat%20qui%2Fdanse")
        let preview = MediaAuth.authorize(URLRequest(url: MediaAuth.gifPreviewURL(baseURL: base, id: "a")), baseURL: base, token: "tok")
        XCTAssertEqual(preview.value(forHTTPHeaderField: "Authorization"), "Bearer tok")
        let elsewhere = MediaAuth.authorize(URLRequest(url: URL(string: "https://static.klipy.com/gifs/preview/a")!),
                                            baseURL: base, token: "tok")
        XCTAssertNil(elsewhere.value(forHTTPHeaderField: "Authorization"))
    }

    func testTheGifMultipartHasNoFile() {
        let body = String(decoding: MultipartBody(gifId: "chat-qui-danse-7Hx2", boundary: "XYZ").data, as: UTF8.self)
        XCTAssertEqual(body, "--XYZ\r\nContent-Disposition: form-data; name=\"purpose\"\r\n\r\ngif\r\n"
                       + "--XYZ\r\nContent-Disposition: form-data; name=\"gif_id\"\r\n\r\nchat-qui-danse-7Hx2\r\n--XYZ--\r\n")
    }

    /// Klipy answering 503 `gifs_unavailable` to the upload fails that item for good: the queue goes on (#13).
    func testAGifAnswering503IsDefinitiveAndTheNextTextStillSends() async throws {
        let gifClientId = try store.enqueueGif(conversationId: "g", gifId: item.id, width: item.width, height: item.height,
                                               replyToId: nil, authorId: Make.me)
        try store.enqueueText(conversationId: "g", body: "Ensuite", replyToId: nil, authorId: Make.me)
        api.gifUploadHandler = { _ in throw APIError.http(status: 503, code: "gifs_unavailable", message: "") }
        await Outbox(api: api, store: store).flush()
        let rows = try page()
        XCTAssertEqual(rows.first { $0.message.clientId == gifClientId }?.message.status, .failed)
        XCTAssertEqual(api.sentRequests.map(\.body), ["Ensuite"], "the text behind it was sent")
    }
}
