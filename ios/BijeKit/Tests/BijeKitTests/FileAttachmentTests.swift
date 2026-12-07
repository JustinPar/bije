import GRDB
import XCTest
@testable import BijeKit

/// File messages in BijeKit: shared texts, wire shape, local base, staging, outbox, download.
final class FileAttachmentTests: XCTestCase {
    private var scratch: URL!

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("files-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        StubURLProtocol.reset()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: scratch)
    }

    /// A file of `bytes` under the scratch folder (sparse beyond a few bytes: the size is what counts).
    private func makeFile(_ name: String, bytes: Int) throws -> URL {
        let url = scratch.appendingPathComponent(name)
        XCTAssertTrue(FileManager.default.createFile(atPath: url.path, contents: Data(repeating: 7, count: min(bytes, 16))))
        if bytes > 16 {
            let handle = try FileHandle(forWritingTo: url)
            try handle.truncate(atOffset: UInt64(bytes))
            try handle.close()
        }
        return url
    }

    /// An in-memory store whose outbox files stay under the scratch folder.
    private func makeStore() throws -> Store {
        let store = try Store(writer: DatabaseQueue(), outboxFiles: scratch.appendingPathComponent("outbox", isDirectory: true))
        try store.applySnapshot(Make.snapshot(), cursor: 1)
        return store
    }

    private func staged(_ name: String = "rapport.pdf", contents: Data = Data([1, 2, 3]),
                        mime: String? = "application/pdf") throws -> StagedFile {
        let source = scratch.appendingPathComponent(name)
        try contents.write(to: source)
        return try StagedFile.stage(copying: source, mime: mime, directory: scratch.appendingPathComponent("staged"))
    }

    // MARK: Texts

    /// Shared cases (`contract/cases/files.json`, read by every client).
    func testSharedCases() throws {
        struct Cases: Decodable {
            struct Size: Decodable { let bytes: Int; let label: String }
            struct Kind: Decodable { let name: String; let label: String }
            let sizes: [Size]
            let types: [Kind]
        }
        let url = Fixture.directory.deletingLastPathComponent().appendingPathComponent("cases/files.json")
        let cases = try JSONDecoder().decode(Cases.self, from: Data(contentsOf: url))
        XCTAssertFalse(cases.sizes.isEmpty)
        XCTAssertFalse(cases.types.isEmpty)
        for item in cases.sizes {
            XCTAssertEqual(FileAttachment.sizeLabel(bytes: item.bytes), item.label, "\(item.bytes)")
        }
        for item in cases.types {
            XCTAssertEqual(FileAttachment.typeLabel(name: item.name), item.label, item.name)
        }
    }

    func testDetailAndPreviews() {
        XCTAssertEqual(FileAttachment.detail(name: "rapport.pdf", size: 1_234_567), "PDF · 1,2 Mo")
        XCTAssertEqual(FileAttachment.preview(name: "rapport.pdf"), "📎 rapport.pdf")
        XCTAssertEqual(FileAttachment.preview(name: nil), "📎 fichier")
        XCTAssertEqual(Queries.previewText(kind: "file", body: "La légende", deleted: false, fileName: "rapport.pdf"),
                       "📎 rapport.pdf")
        XCTAssertEqual(Queries.previewText(kind: "file", body: "", deleted: true, fileName: "rapport.pdf"), "Message supprimé")
        XCTAssertEqual(ReactionStats.starText(kind: "file", body: ""), "📎 Fichier")
        XCTAssertEqual(ReactionStats.starText(kind: "file", body: " Le CR "), "📎 Le CR")
    }

    func testSpokenLabels() {
        let file = FileDTO(name: "rapport.pdf", size: 1_234_567, mime: "application/pdf")
        XCTAssertEqual(FileAttachment.spoken(file, caption: ""), "Fichier rapport.pdf, PDF, 1,2 Mo")
        XCTAssertEqual(FileAttachment.spoken(file, caption: "Le **compte rendu**"), "Fichier rapport.pdf, PDF, 1,2 Mo. Le compte rendu")
        XCTAssertEqual(FileAttachment.spoken(nil, caption: ""), "Fichier")
        let label = MessageText.accessibilityLabel(authorName: "Léa", isMine: false, date: Make.t0, kind: "file", body: "",
                                                   deleted: false, status: .sent, file: file)
        XCTAssertTrue(label.hasSuffix(" : Fichier rapport.pdf, PDF, 1,2 Mo"), label)
        let deleted = MessageText.accessibilityLabel(authorName: "Léa", isMine: false, date: Make.t0, kind: "file", body: "",
                                                     deleted: true, status: .sent, file: nil)
        XCTAssertTrue(deleted.hasSuffix(" : Message supprimé"), deleted)
    }

    func testLocalAlertShowsTheNameShortenedLikeAText() {
        var message = Make.message("f1", in: "g", seq: 1, body: "La légende", createdAt: Make.t0)
        message.kind = "file"
        message.file = FileDTO(name: "rapport.pdf", size: 10, mime: "application/pdf")
        func body() -> String? {
            LocalAlert.content(for: message, me: Make.me, myName: "Moi", memberNames: ["Tom"], authorName: "Tom",
                               authorIsHuman: true,
                               conversation: LocalAlert.Conversation(kind: "direct", title: nil, mutedUntil: nil),
                               now: Make.t0.addingTimeInterval(5))?.body
        }
        XCTAssertEqual(body(), "📎 rapport.pdf")
        message.file?.name = String(repeating: "a", count: 200) + ".pdf"
        XCTAssertEqual(body(), "📎 " + String(repeating: "a", count: LocalAlert.bodyMaxChars - 2) + "…")
    }

    func testRefusalsAndTheirMessages() {
        XCTAssertNoThrow(try FileAttachment.check(size: 1))
        XCTAssertNoThrow(try FileAttachment.check(size: FileAttachment.maxBytes))
        XCTAssertThrowsError(try FileAttachment.check(size: FileAttachment.maxBytes + 1)) {
            XCTAssertEqual($0 as? FileAttachmentError, .tooLarge)
        }
        XCTAssertThrowsError(try FileAttachment.check(size: 0)) { XCTAssertEqual($0 as? FileAttachmentError, .empty) }
        XCTAssertEqual(UserFacingError.message(for: FileAttachmentError.tooLarge), "Ce fichier est trop gros : 25 Mo au plus.")
        XCTAssertEqual(UserFacingError.message(for: FileAttachmentError.empty), "Ce fichier est vide.")
        XCTAssertEqual(UserFacingError.message(for: FileAttachmentError.unreadable), "Impossible de lire ce fichier.")
    }

    // MARK: Wire

    /// The examples of `contract/fixtures/` are in `ContractFixturesTests`.
    func testOlderServersOmitTheKey() throws {
        let json = #"{"id":"m","conversation_id":"g","seq":1,"author_id":"tom","kind":"text","body":"Salut","media_id":null,"reply_to_id":null,"client_id":null,"created_at":"2026-10-14T10:00:00Z","edited_at":null,"deleted_at":null}"#
        XCTAssertNil(try BijeJSON.decoder().decode(MessageDTO.self, from: Data(json.utf8)).file)
    }

    func testMultipartCarriesTheNameAndTheType() {
        let body = MultipartBody(file: Data([0, 1]), purpose: .file, fileName: "Été \"2026\".pdf",
                                 mimeType: "application/pdf", boundary: "XYZ")
        let text = String(decoding: body.data, as: UTF8.self)
        XCTAssertTrue(text.hasPrefix("--XYZ\r\nContent-Disposition: form-data; name=\"purpose\"\r\n\r\nfile\r\n"), text)
        XCTAssertTrue(text.contains("--XYZ\r\nContent-Disposition: form-data; name=\"file_name\"\r\n\r\nÉté \"2026\".pdf\r\n"), text)
        XCTAssertTrue(text.contains(
            "Content-Disposition: form-data; name=\"file\"; filename=\"_t_ _2026_.pdf\"\r\nContent-Type: application/pdf\r\n\r\n"), text)
        XCTAssertTrue(text.hasSuffix("\r\n--XYZ--\r\n"))
        // Other purposes keep their single part, without a name.
        XCTAssertFalse(String(decoding: MultipartBody(file: Data([0]), purpose: .message, boundary: "XYZ").data, as: UTF8.self)
            .contains("file_name"))
        XCTAssertEqual(MultipartBody.headerName("日本.txt"), "__.txt")
        XCTAssertEqual(MultipartBody.headerName(""), "file")
    }

    // MARK: Local base

    /// Files may already be on the server: an updated app must resync them with their name, size and type.
    func testMigrationAddsColumnsAndClearsCursor() throws {
        let queue = try DatabaseQueue()
        try Schema.migrator.migrate(queue, upTo: "v11-visibility")
        try queue.write { db in try MetaRecord(key: MetaKey.cursor.rawValue, value: "123").save(db) }
        try Schema.migrator.migrate(queue)
        XCTAssertEqual(try Store(writer: queue).cursor(), 0)
        try queue.read { db in
            XCTAssertTrue(try db.columns(in: "messages").map(\.name).contains("file"))
            XCTAssertTrue(try db.columns(in: "outbox").map(\.name).contains("file"))
        }
    }

    func testFileSurvivesTheStoreAndACaptionEdit() throws {
        let store = try Store.inMemory()
        var message = Make.message("f1", in: "g", seq: 1, body: "")
        message.kind = "file"
        message.mediaId = "m1"
        message.file = FileDTO(name: "rapport.pdf", size: 1_234_567, mime: "application/pdf")
        try store.applySnapshot(Make.snapshot(messages: [message]), cursor: 10)
        XCTAssertEqual(try store.reader.read { db in try MessageRecord.fetchOne(db, key: "f1") }?.file, message.file)
        let items = try store.reader.read { db in try Queries.conversationList(db, me: Make.me) }
        XCTAssertEqual(items.first?.lastMessage?.text, "📎 rapport.pdf")
        message.body = "Le compte rendu"
        message.editedAt = Make.t0.addingTimeInterval(60)
        XCTAssertEqual(try store.apply(events: [Make.event(11, .messageUpdated(message), conversation: "g")],
                                       cursor: 11, me: Make.me), .applied)
        let row = try XCTUnwrap(try store.reader.read { db in try MessageRecord.fetchOne(db, key: "f1") })
        XCTAssertEqual(row.body, "Le compte rendu")
        XCTAssertEqual(row.file, message.file)
    }

    func testQuotedFileShowsItsName() throws {
        let store = try Store.inMemory()
        var file = Make.message("f1", in: "g", seq: 1, body: "")
        file.kind = "file"
        file.file = FileDTO(name: "plan.png", size: 10, mime: "image/png")
        let reply = Make.message("r1", in: "g", seq: 2, body: "Merci", replyTo: "f1")
        try store.applySnapshot(Make.snapshot(messages: [file, reply]), cursor: 1)
        let rows = try store.reader.read { db in try Queries.messagePage(db, conversationId: "g", me: Make.me, limit: 10) }
        XCTAssertEqual(rows.first { $0.message.id == "r1" }?.reply?.text, "📎 plan.png")
    }

    // MARK: Staging

    func testStagingCopiesTheFileUnderItsName() throws {
        let file = try staged()
        XCTAssertEqual(file.file, FileDTO(name: "rapport.pdf", size: 3, mime: "application/pdf"))
        XCTAssertEqual(file.url.lastPathComponent, "rapport.pdf")
        XCTAssertEqual(try Data(contentsOf: file.url), Data([1, 2, 3]))
        XCTAssertTrue(FileManager.default.fileExists(atPath: scratch.appendingPathComponent("rapport.pdf").path),
                      "the original is untouched")
        file.discard()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.url.deletingLastPathComponent().path), "its folder goes too")
        // No type known: the server's default.
        XCTAssertEqual(try staged("notes", mime: nil).file.mime, "application/octet-stream")
    }

    func testStagingRefusesTooLargeEmptyAndFolders() throws {
        let directory = scratch.appendingPathComponent("staged")
        XCTAssertNoThrow(try StagedFile.stage(copying: try makeFile("max.bin", bytes: FileAttachment.maxBytes), mime: nil,
                                              directory: directory))
        XCTAssertThrowsError(try StagedFile.stage(copying: try makeFile("big.bin", bytes: FileAttachment.maxBytes + 1),
                                                  mime: nil, directory: directory)) {
            XCTAssertEqual($0 as? FileAttachmentError, .tooLarge)
        }
        XCTAssertThrowsError(try StagedFile.stage(copying: try makeFile("empty.txt", bytes: 0), mime: nil, directory: directory)) {
            XCTAssertEqual($0 as? FileAttachmentError, .empty)
        }
        let folder = scratch.appendingPathComponent("Document.pages", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        XCTAssertThrowsError(try StagedFile.stage(copying: folder, mime: nil, directory: directory)) {
            XCTAssertEqual($0 as? FileAttachmentError, .unreadable)
        }
        XCTAssertThrowsError(try StagedFile.stage(copying: scratch.appendingPathComponent("missing.pdf"), mime: nil,
                                                  directory: directory)) {
            XCTAssertEqual($0 as? FileAttachmentError, .unreadable)
        }
    }

    // MARK: Outbox

    func testFileIsMovedIntoTheOutboxUploadedAsIsThenSent() async throws {
        let store = try makeStore()
        let file = try staged()
        let clientId = try store.enqueueFile(conversationId: "g", staged: file, caption: "Le CR", replyToId: nil,
                                             authorId: Make.me)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.url.path), "moved, not copied")
        XCTAssertEqual(try Data(contentsOf: store.outboxFileURL(clientId: clientId)), Data([1, 2, 3]))
        let pendingRow = try await store.reader.read { db in try MessageRecord.fetchOne(db, key: MessageRecord.localId(clientId: clientId)) }
        let pending = try XCTUnwrap(pendingRow)
        XCTAssertEqual(pending.kind, "file")
        XCTAssertEqual(pending.body, "Le CR")
        XCTAssertEqual(pending.file, file.file, "the pending bubble shows its name and size at once")
        let entry = try await store.reader.read { db in try OutboxRecord.fetchOne(db, key: clientId) }
        XCTAssertEqual(entry?.file, file.file)
        XCTAssertNil(entry?.imageData, "the bytes stay out of the database")

        let api = FakeAPIClient()
        api.fileUploadHandler = { data, name, mime in
            XCTAssertEqual(data, Data([1, 2, 3]))
            XCTAssertEqual(name, "rapport.pdf")
            XCTAssertEqual(mime, "application/pdf")
            return UploadResponse(id: "a1", width: 0, height: 0, size: 3, mime: mime, fileName: name)
        }
        api.sendHandler = { conversationId, request in
            MessageDTO(id: "s1", conversationId: conversationId, seq: 1, authorId: Make.me, kind: request.kind,
                       body: request.body ?? "", mediaId: request.mediaId, clientId: request.clientId, createdAt: Make.t0,
                       file: FileDTO(name: "rapport.pdf", size: 3, mime: "application/pdf"))
        }
        let fractions = Fractions()
        await Outbox(api: api, store: store, onProgress: { _, fraction in fractions.append(fraction) }).flush()
        XCTAssertEqual(api.calls.filter { $0.hasPrefix("upload") }, ["upload:file"])
        XCTAssertEqual(api.sentRequests.first?.kind, "file")
        XCTAssertEqual(api.sentRequests.first?.mediaId, "a1")
        XCTAssertEqual(api.sentRequests.first?.body, "Le CR")
        let sentRow = try await store.reader.read { db in try MessageRecord.fetchOne(db, key: "s1") }
        XCTAssertEqual(sentRow?.status, .sent)
        XCTAssertEqual(sentRow?.file?.name, "rapport.pdf")
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.outboxFileURL(clientId: clientId).path), "sent: its file goes")
        XCTAssertEqual(fractions.values.last, .some(nil), "the progress ends")
    }

    func testUploadedFileIsNotReuploaded() async throws {
        let store = try makeStore()
        let clientId = try store.enqueueFile(conversationId: "g", staged: try staged(), caption: "", replyToId: nil,
                                             authorId: Make.me)
        let api = FakeAPIClient()
        api.fileUploadHandler = { _, _, _ in UploadResponse(id: "a1", width: 0, height: 0, size: 3, mime: "application/pdf") }
        api.sendHandler = { _, _ in throw APIError.transport(.notConnectedToInternet) }
        await Outbox(api: api, store: store).flush()
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.outboxFileURL(clientId: clientId).path),
                      "still queued: the file stays")
        api.sendHandler = { conversationId, request in
            MessageDTO(id: "s1", conversationId: conversationId, seq: 1, authorId: Make.me, kind: request.kind, body: "",
                       mediaId: request.mediaId, clientId: request.clientId, createdAt: Make.t0)
        }
        await Outbox(api: api, store: store).flush()
        XCTAssertEqual(api.calls.filter { $0.hasPrefix("upload") }.count, 1)
        XCTAssertEqual(api.sentRequests.last?.mediaId, "a1")
    }

    func testAMissingFileFailsTheSend() async throws {
        let store = try makeStore()
        let clientId = try store.enqueueFile(conversationId: "g", staged: try staged(), caption: "", replyToId: nil,
                                             authorId: Make.me)
        try FileManager.default.removeItem(at: store.outboxFileURL(clientId: clientId))
        let api = FakeAPIClient()
        await Outbox(api: api, store: store).flush()
        XCTAssertTrue(api.calls.isEmpty, "nothing to upload")
        let row = try await store.reader.read { db in try MessageRecord.fetchOne(db, key: MessageRecord.localId(clientId: clientId)) }
        XCTAssertEqual(row?.status, .failed)
    }

    func testFilesWithoutAnEntryAreSwept() throws {
        let store = try makeStore()
        let kept = try store.enqueueFile(conversationId: "g", staged: try staged("a.pdf"), caption: "", replyToId: nil,
                                         authorId: Make.me)
        let echoed = try store.enqueueFile(conversationId: "g", staged: try staged("b.pdf"), caption: "", replyToId: nil,
                                           authorId: Make.me)
        // The echo of the send came through the sync before its answer: the entry is gone.
        var echo = Make.message("s1", in: "g", seq: 1, author: Make.me, body: "", clientId: echoed)
        echo.kind = "file"
        XCTAssertEqual(try store.apply(events: [Make.event(2, .messageNew(echo), conversation: "g")], cursor: 2, me: Make.me),
                       .applied)
        store.sweepOutboxFiles()
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.outboxFileURL(clientId: kept).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.outboxFileURL(clientId: echoed).path))
        // « Supprimer » on a failed send, then a logout.
        try store.discardOutbox(clientId: kept)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.outboxFileURL(clientId: kept).path))
        _ = try store.enqueueFile(conversationId: "g", staged: try staged("c.pdf"), caption: "", replyToId: nil, authorId: Make.me)
        try store.wipeAll()
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.outboxFiles.path))
    }

    // MARK: Download

    func testDownloadsWithTheTokenUnderItsNameThenServesTheCache() async throws {
        let base = URL(string: "http://localhost:8080")!
        let cache = scratch.appendingPathComponent("cache")
        func load() async throws -> URL {
            try await FileDownload.load(mediaId: "a1", name: "Compte rendu.pdf", baseURL: base, token: "tok", cache: cache,
                                        session: StubURLProtocol.session())
        }
        StubURLProtocol.handler = { _ in .init(status: 200, body: Data([1, 2, 3])) }
        let file = try await load()
        XCTAssertEqual(file.lastPathComponent, "Compte rendu.pdf")
        XCTAssertEqual(try Data(contentsOf: file), Data([1, 2, 3]))
        let request = try XCTUnwrap(StubURLProtocol.captured.first)
        XCTAssertEqual(request.url?.absoluteString, "http://localhost:8080/media/a1")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer tok")
        StubURLProtocol.handler = nil
        let again = try await load()
        XCTAssertEqual(again, file, "a second open does not download again")
        XCTAssertEqual(StubURLProtocol.captured.count, 1)
        FileDownload.clearCache(cache)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testDownloadFailures() async {
        let base = URL(string: "http://localhost:8080")!
        let cache = scratch.appendingPathComponent("cache")
        for status in [404, 500] {
            StubURLProtocol.handler = { _ in .init(status: status, body: Data([1])) }
            do {
                _ = try await FileDownload.load(mediaId: "a1", name: "x.pdf", baseURL: base, token: "tok", cache: cache,
                                                session: StubURLProtocol.session())
                XCTFail("expected an error for \(status)")
            } catch {
                XCTAssertEqual(error as? FileDownloadError, .download)
            }
        }
        do {
            _ = try await FileDownload.load(mediaId: "../x", name: "x.pdf", baseURL: base, token: "tok", cache: cache,
                                            session: StubURLProtocol.session())
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? FileDownloadError, .download)
        }
    }

    func testDownloadedNamesAreSafeFileNames() {
        XCTAssertEqual(FileDownload.fileName("rapport.pdf"), "rapport.pdf")
        XCTAssertEqual(FileDownload.fileName("a/b:c\u{0}.txt"), "a_b_c.txt")
        XCTAssertEqual(FileDownload.fileName(".."), "fichier")
        XCTAssertEqual(FileDownload.fileName("  "), "fichier")
        let long = FileDownload.fileName(String(repeating: "é", count: 200) + ".docx")
        XCTAssertLessThanOrEqual(long.utf8.count, 200)
        XCTAssertTrue(long.hasSuffix("é.docx"), long)
    }
}

/// Progress values handed to `Outbox`'s callback, from any thread.
private final class Fractions: @unchecked Sendable {
    private let lock = NSLock()
    private var _values: [Double?] = []
    var values: [Double?] { lock.withLock { _values } }
    func append(_ value: Double?) { lock.withLock { _values.append(value) } }
}
