import XCTest
@testable import BijeKit

final class SavedPhotoTests: XCTestCase {
    private let paris = TimeZone(identifier: "Europe/Paris")!

    func testAGifKeepsItsExtension() {
        let date = ISO8601DateFormatter().date(from: "2026-10-12T14:30:05Z")!
        XCTAssertEqual(SavedPhoto.fileName(for: date, timeZone: paris, mime: "image/gif"), "Bije-2026-10-12-163005.gif")
        XCTAssertEqual(SavedPhoto.fileName(for: date, timeZone: paris, mime: "image/webp"), "Bije-2026-10-12-163005.webp")
        XCTAssertEqual(SavedPhoto.fileName(for: date, timeZone: paris, mime: "image/jpeg"), "Bije-2026-10-12-163005.jpg")
        XCTAssertEqual(SavedPhoto.fileName(for: date, timeZone: paris, mime: nil), "Bije-2026-10-12-163005.jpg")
    }

    func testNamesTheFileAfterTheLocalDate() {
        let date = ISO8601DateFormatter().date(from: "2026-10-12T14:30:05Z")!
        XCTAssertEqual(SavedPhoto.fileName(for: date, timeZone: paris), "Bije-2026-10-12-163005.jpg")
    }

    func testPadsMonthDayAndTime() {
        let date = ISO8601DateFormatter().date(from: "2026-01-02T02:03:04Z")!
        XCTAssertEqual(SavedPhoto.fileName(for: date, timeZone: paris), "Bije-2026-01-02-030304.jpg")
    }

    func testOnlyAnUploadedPhotoThatIsStillThere() {
        var photo = MessageRecord(Make.message("m1", in: "g", seq: 1))
        photo.kind = "image"
        photo.mediaId = "media1"
        XCTAssertEqual(SavedPhoto.mediaId(of: photo), "media1")

        var text = photo
        text.kind = "text"
        XCTAssertNil(SavedPhoto.mediaId(of: text))

        var deleted = photo
        deleted.deletedAt = Make.t0
        XCTAssertNil(SavedPhoto.mediaId(of: deleted))

        var notUploaded = photo
        notUploaded.mediaId = nil
        XCTAssertNil(SavedPhoto.mediaId(of: notUploaded))
    }

    func testFailuresSpeakFrench() {
        XCTAssertEqual(UserFacingError.message(for: SavedPhotoError.download),
                       "Impossible de récupérer la photo. Vérifie ta connexion.")
        XCTAssertEqual(UserFacingError.message(for: SavedPhotoError.photosAccessDenied),
                       "Autorise Bije à ajouter des photos dans Réglages, puis réessaie.")
    }
}
