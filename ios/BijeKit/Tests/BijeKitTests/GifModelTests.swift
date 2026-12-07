import GRDB
import XCTest
@testable import BijeKit

/// GIF messages (#13, docs/superpowers/specs/2026-10-15-gif-design.md): the model, its storage, its texts.
final class GifModelTests: XCTestCase {
    private let gif = ImageDTO(mime: "image/webp", width: 498, height: 280, animated: true)

    func testImageDecodesOrIsAbsent() throws {
        let old = #"{"id":"m","conversation_id":"g","seq":1,"author_id":"tom","kind":"image","body":"","created_at":"2026-09-30T15:00:00Z"}"#
        XCTAssertNil(try BijeJSON.decoder().decode(MessageDTO.self, from: Data(old.utf8)).image, "an older server")
        let partial = #"{"id":"m","conversation_id":"g","seq":1,"author_id":"tom","kind":"image","body":"","created_at":"2026-09-30T15:00:00Z","image":{"mime":"image/jpeg","width":2048,"height":1536}}"#
        XCTAssertEqual(try BijeJSON.decoder().decode(MessageDTO.self, from: Data(partial.utf8)).image,
                       ImageDTO(mime: "image/jpeg", width: 2048, height: 1536, animated: false))
    }

    func testTheImageIsStored() throws {
        let store = try Store.inMemory()
        var message = Make.message("m1", in: "g", seq: 1)
        message.kind = "image"
        message.body = ""
        message.mediaId = "media1"
        message.image = gif
        var snapshot = Make.snapshot()
        snapshot.messages = [message]
        try store.applySnapshot(snapshot, cursor: 1)
        let stored = try store.reader.read { db in try MessageRecord.fetchOne(db, key: "m1") }
        XCTAssertEqual(stored?.image, gif)
    }

    func testPreviewsSayGifAndIgnoreTheCaption() {
        XCTAssertEqual(Queries.previewText(kind: "image", body: "Trop drôle", deleted: false, animated: true), "GIF")
        XCTAssertEqual(Queries.previewText(kind: "image", body: "", deleted: false, animated: true), "GIF")
        XCTAssertEqual(Queries.previewText(kind: "image", body: "", deleted: false), "📷 Photo")
        XCTAssertEqual(Queries.previewText(kind: "image", body: "La plage", deleted: false), "📷 La plage")
        XCTAssertEqual(Queries.previewText(kind: "image", body: "", deleted: true, animated: true), "Message supprimé")
        XCTAssertEqual(MessageText.accessibilityLabel(authorName: "Tom", isMine: false, date: Make.t0, kind: "image",
                                                      body: "", deleted: false, status: .sent, animated: true,
                                                      calendar: Calendar(identifier: .gregorian)).hasSuffix(" : GIF"), true)
    }

    func testTextsOfThePicker() {
        XCTAssertEqual(GifText.searchPlaceholder, "Rechercher sur KLIPY")
        XCTAssertEqual(GifText.attribution, "Propulsé par KLIPY")
        XCTAssertEqual(GifText.unavailable, "Recherche de GIF indisponible pour le moment")
        XCTAssertEqual(GifText.noResults, "Aucun GIF trouvé")
        XCTAssertEqual(GifText.tooLarge, "Ce GIF est trop lourd (15 Mo au plus)")
        XCTAssertEqual(GifText.tooWide, "Ce GIF est trop grand (1\u{202F}024 px de côté au plus)")
        XCTAssertEqual(GifText.bubbleLabel, "GIF, toucher pour agrandir")
        XCTAssertEqual(GifText.cellLabel(GifItem(id: "a", title: " ", width: 1, height: 1)), "GIF")
        XCTAssertEqual(GifText.cellLabel(GifItem(id: "a", title: "Chat qui danse", width: 1, height: 1)), "Chat qui danse")
    }
}
