import XCTest
@testable import BijeKit

final class ImagePasteTests: XCTestCase {
    func testCopiedImageFilesAreSentEvenWithTheirNames() {
        // The Finder copies the file and its name as text: the file wins.
        XCTAssertTrue(ImagePaste.sendsImage(hasImageFiles: true, hasImageData: false, hasText: true))
    }

    func testAnImageWithoutTextIsSent() {
        // A screenshot to the clipboard, « Copier l'image » in a browser.
        XCTAssertTrue(ImagePaste.sendsImage(hasImageFiles: false, hasImageData: true, hasText: false))
    }

    func testTextStaysTextEvenWithImagesAround() {
        // Rich text from a page can carry images: ⌘V pastes the text.
        XCTAssertFalse(ImagePaste.sendsImage(hasImageFiles: false, hasImageData: true, hasText: true))
        XCTAssertFalse(ImagePaste.sendsImage(hasImageFiles: false, hasImageData: false, hasText: true))
        XCTAssertFalse(ImagePaste.sendsImage(hasImageFiles: false, hasImageData: false, hasText: false))
    }
}
