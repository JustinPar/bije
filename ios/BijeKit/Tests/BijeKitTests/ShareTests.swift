import CoreGraphics
import GRDB
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import BijeKit

/// Sharing to Bije from another app: shared rules (`contract/cases/share.json`), the list the app leaves for the
/// extension, and the extension's sender.
final class ShareTests: XCTestCase {
    private var scratch: URL!

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("share-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: scratch)
    }

    // MARK: Shared cases

    private struct Repeat: Decodable {
        let unit: String
        let count: Int
        var text: String { String(repeating: unit, count: count) }
    }

    private struct Cases: Decodable {
        struct Initial: Decodable { let texts: [String]; let urls: [String]; let text: String }
        struct Kind: Decodable { let mime: String; let kind: String }
        struct Attachment: Decodable { let name: String; let size: Int; let kind: String }
        struct Message: Decodable {
            let kind: String
            let body: String?
            let body_repeat: Repeat?
            let index: Int?
            let caption: String?
        }
        struct Plan: Decodable {
            let name: String
            let text: String?
            let text_repeat: Repeat?
            let attachments: [Attachment]
            let messages: [Message]?
            let refusal: String?
        }
        struct Suggested: Decodable {
            let name: String
            let conversations: [String]
            let suggested: String?
            let selected: String?
            let order: [String]
        }
        struct Placeholder: Decodable {
            let name: String
            let group: Bool
            let title: String
            let emoji: String?
            let initials: String?
            let drawn_emoji: String?
        }
        let initial_text: [Initial]
        let kinds: [Kind]
        let plans: [Plan]
        let suggested: [Suggested]
        let placeholders: [Placeholder]
    }

    private func cases() throws -> Cases {
        let url = Fixture.directory.deletingLastPathComponent().appendingPathComponent("cases/share.json")
        return try JSONDecoder().decode(Cases.self, from: Data(contentsOf: url))
    }

    func testInitialTextMatchesTheSharedCases() throws {
        let items = try cases().initial_text
        XCTAssertFalse(items.isEmpty)
        for item in items {
            XCTAssertEqual(ShareText.initial(texts: item.texts, urls: item.urls), item.text, "\(item.texts) \(item.urls)")
        }
    }

    func testKindsMatchTheSharedCases() throws {
        for item in try cases().kinds {
            XCTAssertEqual(ShareKind.of(mime: item.mime).rawValue, item.kind, item.mime)
        }
    }

    func testPlansMatchTheSharedCases() throws {
        let plans = try cases().plans
        XCTAssertGreaterThanOrEqual(plans.count, 10)
        for plan in plans {
            let attachments = try plan.attachments.map {
                ShareAttachment(name: $0.name, size: $0.size, kind: try XCTUnwrap(ShareKind(rawValue: $0.kind)))
            }
            let text = plan.text ?? plan.text_repeat?.text ?? ""
            let refusal = SharePlan.refusal(text: text, attachments: attachments)
            if let expected = plan.refusal {
                XCTAssertEqual(refusal, expected, plan.name)
                continue
            }
            XCTAssertNil(refusal, plan.name)
            let expected: [SharePlan.Message] = try XCTUnwrap(plan.messages).map {
                $0.kind == "text" ? .text($0.body ?? $0.body_repeat?.text ?? "")
                    : .attachment(index: $0.index ?? -1, caption: $0.caption ?? "")
            }
            XCTAssertEqual(SharePlan.messages(text: text, attachmentCount: attachments.count), expected, plan.name)
        }
    }

    // MARK: The list left for the extension

    func testTargetsFollowTheConversationListAndRoundTrip() throws {
        let store = try Store(writer: DatabaseQueue())
        try store.applySnapshot(Make.snapshot(), cursor: 1)
        let items = try store.reader.read { try Queries.conversationList($0, me: Make.me) }
        let targets = ShareTargets(serverURL: URL(string: "https://bije.example")!, me: Make.me, items: items)
        XCTAssertEqual(targets.conversations.map(\.id), items.map(\.id))
        XCTAssertEqual(targets.conversations.map(\.title), items.map(\.title))
        XCTAssertEqual(targets.conversations.map(\.conversationKind), items.map(\.kind))

        let file = scratch.appendingPathComponent(ShareTargets.fileName)
        XCTAssertNil(ShareTargets.read(from: file), "nothing written yet")
        try targets.write(to: file)
        XCTAssertEqual(ShareTargets.read(from: file), targets)
        ShareTargets.remove(at: file)
        XCTAssertNil(ShareTargets.read(from: file))
    }

    func testEveryKindSurvivesTheFile() {
        for kind in [ConversationKind.direct, .privateGroup, .publicGroup] {
            let conversation = ShareTargets.Conversation(id: "c", kind: kind, title: "T", avatarMediaId: nil)
            XCTAssertEqual(conversation.conversationKind, kind)
        }
        XCTAssertEqual(ShareTargets.Conversation(id: "c", kind: .publicGroup, title: "T", avatarMediaId: nil).kind, "public_group")
    }

    /// The Mac reads its group from its own entitlement (#193): the team-prefixed one, never another app's.
    func testTheMacGroupIsTheOneEndingLikeTheIPhones() {
        XCTAssertEqual(ShareTargets.appGroup(in: ["L4P667F5UD.other", "L4P667F5UD.com.riento.bije"]), "L4P667F5UD.com.riento.bije")
        XCTAssertNil(ShareTargets.appGroup(in: ["L4P667F5UD.com.riento.bijex"]))
        XCTAssertNil(ShareTargets.appGroup(in: []))
        // Unsigned test runner: no entitlement, no container (and macOS is never asked for access).
        XCTAssertNil(ShareTargets.containerURL)
    }

    // MARK: Conversations in the system's share sheet

    private func target(_ id: String, kind: ConversationKind = .privateGroup) -> ShareTargets.Conversation {
        ShareTargets.Conversation(id: id, kind: kind, title: id, avatarMediaId: nil)
    }

    func testTheSuggestedConversationMatchesTheSharedCases() throws {
        let items = try cases().suggested
        XCTAssertFalse(items.isEmpty)
        for item in items {
            let opening = ShareSuggestions.opening(item.conversations.map { target($0) }, on: item.suggested, conversationId: { $0.id })
            XCTAssertEqual(opening.selected?.id, item.selected, item.name)
            XCTAssertEqual(opening.rows.map(\.id), item.order, item.name)
        }
    }

    func testPlaceholdersMatchTheSharedCases() throws {
        let items = try cases().placeholders
        XCTAssertFalse(items.isEmpty)
        for item in items {
            let conversation = ShareTargets.Conversation(id: "c", kind: item.group ? .publicGroup : .direct, title: item.title,
                                                         avatarMediaId: nil, avatarEmoji: item.emoji)
            let expected: ShareSuggestions.Placeholder = item.initials.map { .initials($0) } ?? item.drawn_emoji.map { .emoji($0) } ?? .group
            XCTAssertEqual(ShareSuggestions.placeholder(for: conversation), expected, item.name)
        }
    }

    func testAConversationLeftSinceIsForgotten() {
        let server = URL(string: "https://bije.example")!
        let old = ShareTargets(serverURL: server, me: Make.me, conversations: [target("a"), target("b"), target("c")])
        let new = ShareTargets(serverURL: server, me: Make.me, conversations: [target("d"), target("b")])
        XCTAssertEqual(ShareSuggestions.gone(from: old, to: new), ["a", "c"])
        XCTAssertEqual(ShareSuggestions.gone(from: nil, to: new), [], "first list written")
    }

    /// What a send donates: the title and the photo or emoji of the list; nothing once the group is left.
    func testOneConversationIsReadAsInTheList() throws {
        let store = try Store(writer: DatabaseQueue())
        var snapshot = Make.snapshot()
        snapshot.conversations.append(Make.conversation("d", kind: "direct"))
        snapshot.members += [Make.member("d", Make.me), Make.member("d", "tom")]
        // A group I am not in.
        snapshot.conversations.append(Make.conversation("x"))
        snapshot.members.append(Make.member("x", "tom"))
        try store.applySnapshot(snapshot, cursor: 1)
        let listed = ShareTargets(serverURL: URL(string: "https://bije.example")!, me: Make.me,
                                  items: try store.reader.read { try Queries.conversationList($0, me: Make.me) })
        XCTAssertEqual(Set(listed.conversations.map(\.id)), ["g", "d"])
        for var conversation in listed.conversations {
            // The list's order across accounts: of no use to a send, which leaves it out.
            conversation.lastActivity = nil
            XCTAssertEqual(try store.reader.read { try Queries.shareTarget($0, conversationId: conversation.id, me: Make.me) }, conversation)
        }
        XCTAssertEqual(try store.reader.read { try Queries.shareTarget($0, conversationId: "d", me: Make.me) }?.title, "Tom")
        XCTAssertNil(try store.reader.read { try Queries.shareTarget($0, conversationId: "x", me: Make.me) })
        XCTAssertNil(try store.reader.read { try Queries.shareTarget($0, conversationId: "nope", me: Make.me) })
    }

    /// Someone I blocked (#3) leaves the share sheet; the groups we share stay.
    func testADirectConversationWithSomeoneBlockedIsNotOffered() throws {
        let store = try Store(writer: DatabaseQueue())
        var snapshot = Make.snapshot()
        snapshot.conversations.append(Make.conversation("d", kind: "direct"))
        snapshot.members += [Make.member("d", Make.me), Make.member("d", "tom")]
        try store.applySnapshot(snapshot, cursor: 1)
        XCTAssertEqual(try store.reader.read { try Queries.blockedDirectConversations($0, me: Make.me) }, [])
        try store.setBlocked("tom", true)
        XCTAssertEqual(try store.reader.read { try Queries.blockedDirectConversations($0, me: Make.me) }, ["d"])
    }

    // MARK: Sender

    /// « GIF animé, 2 images » of `contract/cases/animated_images.json`: the server keeps it as is.
    private let animatedGif = Data(base64Encoded: "R0lGODlhBAAEAIEAAP8AAAAAAAAAAAAAACH/C05FVFNDQVBFMi4wAwEAAAAh+QQACgAAACwAAAAABAAEAAAICQABCBxIsCCAgAAh+QQBCgABACwAAAAABAAEAIEAAP8AAAAAAAAAAAAICQABCBxIsCCAgAA7")!

    private func png() throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        let image = try XCTUnwrap(context.makeImage())
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func item(_ name: String, _ mime: String, _ data: Data) throws -> ShareSender.Item {
        let url = scratch.appendingPathComponent(name)
        try data.write(to: url)
        return ShareSender.Item(url: url, name: name, mime: mime, size: data.count)
    }

    private func echo(_ conversationId: String, _ request: SendMessageRequest) -> MessageDTO {
        MessageDTO(id: "s-\(request.clientId)", conversationId: conversationId, seq: 1, authorId: Make.me, kind: request.kind,
                   body: request.body ?? "", mediaId: request.mediaId, replyToId: nil, clientId: request.clientId,
                   createdAt: Date(), editedAt: nil, deletedAt: nil)
    }

    /// A preparation that compresses nothing: the shared file copied as the « compressed » MP4, with a poster.
    private func fakePreparation(_ count: Locked<Int>) -> @Sendable (URL, URL) async throws -> StagedVideo {
        { source, directory in
            count.mutate { $0 += 1 }
            let destination = try StagedVideo.makeDestination(in: directory)
            try FileManager.default.copyItem(at: source, to: destination)
            let size = try Data(contentsOf: destination).count
            return StagedVideo(url: destination, poster: Data([0xFF, 0xD8, 0xFF]),
                               video: VideoDTO(durationMs: 42_000, width: 720, height: 1280, size: size, poster: true))
        }
    }

    private var videoDirectory: URL { scratch.appendingPathComponent("Videos", isDirectory: true) }

    func testOnePerItemInOrderCaptionOnTheFirstAndResumeAfterAFailure() async throws {
        let items = [
            try item("IMG_1.png", "image/png", png()),
            try item("chat.gif", "image/gif", animatedGif),
            try item("cassée.heic", "image/heic", Data([1, 2, 3])),
            try item("clip.webm", "video/webm", Data(repeating: 7, count: 10)),
            try item("IMG_2.MOV", "video/quicktime", Data(repeating: 9, count: 12)),
        ]
        let api = FakeAPIClient()
        let uploads = Locked<[String]>([])
        api.uploadHandler = { data, purpose in
            XCTAssertEqual(purpose, .message)
            uploads.mutate { $0.append(data.starts(with: [0xFF, 0xD8]) ? "jpeg" : data == self.animatedGif ? "gif" : "other") }
            return UploadResponse(id: "m\(uploads.value.count)", width: 16, height: 16, size: data.count)
        }
        api.fileUploadHandler = { data, name, mime in
            uploads.mutate { $0.append("file:\(name):\(mime):\(data.count)") }
            return UploadResponse(id: "f\(uploads.value.count)", width: 0, height: 0, size: data.count, mime: mime, fileName: name)
        }
        api.videoUploadHandler = { data, poster in
            XCTAssertEqual(poster, Data([0xFF, 0xD8, 0xFF]))
            uploads.mutate { $0.append("video:\(data.count)") }
            return UploadResponse(id: "v\(uploads.value.count)", width: 720, height: 1280, size: data.count, mime: "video/mp4",
                                  durationMs: 42_000)
        }
        let sends = Locked(0)
        api.sendHandler = { conversationId, request in
            sends.mutate { $0 += 1 }
            if sends.value == 3 { throw APIError.transport(.notConnectedToInternet) }
            return self.echo(conversationId, request)
        }
        let preparations = Locked(0)
        let sender = ShareSender(api: api, videoDirectory: videoDirectory, prepareVideo: fakePreparation(preparations))
        do {
            try await sender.send(text: " Cinq ", items: items, to: "g")
            XCTFail("the third send fails")
        } catch {}
        let sentBefore = await sender.sent
        XCTAssertEqual(sentBefore, 2)
        try await sender.send(text: " Cinq ", items: items, to: "g")
        let sentAfter = await sender.sent
        XCTAssertEqual(sentAfter, 5)

        // The third request failed (maybe stored, its answer lost): the six recorded sends are 1, 2, 3 (failed),
        // 3 again with the same client id and media (the server dedupes on the client id), 4, 5.
        let requests = api.sentRequests
        let delivered = requests.enumerated().filter { $0.offset != 2 }.map(\.element)
        XCTAssertEqual(delivered.map(\.kind), ["image", "image", "file", "file", "video"],
                       "an MP4, MOV or M4V goes as a video, another type of video as a file")
        XCTAssertEqual(delivered.map(\.body), ["Cinq", "", "", "", ""])
        XCTAssertEqual(requests[3].clientId, requests[2].clientId, "the retried message keeps its client id")
        XCTAssertEqual(requests[3].mediaId, requests[2].mediaId, "and its upload")
        XCTAssertEqual(Set(delivered.map(\.clientId)).count, 5, "a client id per message")
        XCTAssertEqual(uploads.value, ["jpeg", "gif", "file:cassée.heic:image/heic:3", "file:clip.webm:video/webm:10", "video:12"],
                       "nothing uploaded twice")
        XCTAssertEqual(preparations.value, 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: videoDirectory.path), [],
                       "the compressed copy goes once uploaded")
    }

    /// A video whose upload failed is sent again as it was compressed: never compressed twice.
    func testAVideoIsCompressedOnceAcrossAttempts() async throws {
        let video = try item("IMG_3.MOV", "video/quicktime", Data(repeating: 3, count: 20))
        let api = FakeAPIClient()
        let attempts = Locked(0)
        api.videoUploadHandler = { data, _ in
            attempts.mutate { $0 += 1 }
            if attempts.value == 1 { throw APIError.transport(.networkConnectionLost) }
            return UploadResponse(id: "v1", width: 720, height: 1280, size: data.count, mime: "video/mp4")
        }
        api.sendHandler = { self.echo($0, $1) }
        let preparations = Locked(0)
        let sender = ShareSender(api: api, videoDirectory: videoDirectory, prepareVideo: fakePreparation(preparations))
        do {
            try await sender.send(text: "Le match", items: [video], to: "g")
            XCTFail("the first upload fails")
        } catch {}
        try await sender.send(text: "Le match", items: [video], to: "g")
        XCTAssertEqual(preparations.value, 1)
        XCTAssertEqual(attempts.value, 2)
        XCTAssertEqual(api.sentRequests.map(\.kind), ["video"])
        XCTAssertEqual(api.sentRequests.first?.mediaId, "v1")
        XCTAssertEqual(api.sentRequests.first?.body, "Le match")
    }

    /// Refused while it is prepared: the sheet names the video.
    func testAVideoRefusedWhilePreparedIsNamed() async throws {
        let video = try item("IMG_0042.MOV", "video/quicktime", Data(repeating: 1, count: 8))
        let expected: [(Error, String)] = [
            (VideoMessageError.tooLong, "« IMG_0042.MOV » est trop longue : 5 minutes au plus."),
            (VideoMessageError.unreadable, "Impossible de préparer « IMG_0042.MOV »."),
            (VideoMessageError.preparationFailed, "Impossible de préparer « IMG_0042.MOV »."),
            (VideoMessageError.tooLarge, "« IMG_0042.MOV » est trop lourde : 100 Mo au plus."),
            (CocoaError(.fileWriteOutOfSpace), "Impossible de préparer « IMG_0042.MOV »."),
        ]
        for (error, text) in expected {
            let sender = ShareSender(api: FakeAPIClient(), videoDirectory: videoDirectory, prepareVideo: { _, _ in throw error })
            do {
                try await sender.send(text: "", items: [video], to: "g")
                XCTFail(text)
            } catch let refusal as ShareRefusal {
                XCTAssertEqual(UserFacingError.message(for: refusal), text)
            }
        }
        // The real preparation, on bytes that are no film.
        let sender = ShareSender(api: FakeAPIClient(), videoDirectory: videoDirectory)
        do {
            try await sender.send(text: "", items: [video], to: "g")
            XCTFail("not a film")
        } catch let refusal as ShareRefusal {
            XCTAssertEqual(refusal.text, "Impossible de préparer « IMG_0042.MOV ».")
        }
    }

    func testATextShareIsOneTextMessage() async throws {
        let api = FakeAPIClient()
        api.sendHandler = { self.echo($0, $1) }
        let sender = ShareSender(api: api)
        try await sender.send(text: " Regarde\nhttps://exemple.fr ", items: [], to: "g")
        XCTAssertEqual(api.sentRequests.map(\.kind), ["text"])
        XCTAssertEqual(api.sentRequests.first?.body, "Regarde\nhttps://exemple.fr")
        XCTAssertNil(api.sentRequests.first?.mediaId)

        let nothing = ShareSender(api: api)
        try await nothing.send(text: "  ", items: [], to: "g")
        let none = await nothing.sent
        XCTAssertEqual(none, 0)
    }

    func testAnItemThatCannotLeaveIsRefusedWithItsName() async throws {
        let big = scratch.appendingPathComponent("big.webm")
        XCTAssertTrue(FileManager.default.createFile(atPath: big.path, contents: nil))
        let handle = try FileHandle(forWritingTo: big)
        try handle.truncate(atOffset: UInt64(FileAttachment.maxBytes + 1))
        try handle.close()
        let items = [ShareSender.Item(url: big, name: "big.webm", mime: "video/webm", size: FileAttachment.maxBytes + 1)]
        do {
            try await ShareSender(api: FakeAPIClient()).send(text: "", items: items, to: "g")
            XCTFail("another type of video is a file: over 25 Mo")
        } catch let refusal as ShareRefusal {
            XCTAssertEqual(UserFacingError.message(for: refusal), "« big.webm » est trop gros : 25 Mo au plus.")
        }
        let missing = ShareSender.Item(url: scratch.appendingPathComponent("nope"), name: "nope.pdf", mime: "application/pdf", size: 3)
        do {
            try await ShareSender(api: FakeAPIClient()).send(text: "", items: [missing], to: "g")
            XCTFail("unreadable")
        } catch let refusal as ShareRefusal {
            XCTAssertEqual(refusal.text, "Impossible de lire « nope.pdf ».")
        }
    }
}

/// A value the fake API's handlers change from the sender's tasks.
private final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: Value

    init(_ value: Value) { _value = value }

    var value: Value { lock.withLock { _value } }
    func mutate(_ change: (inout Value) -> Void) { lock.withLock { change(&_value) } }
}
