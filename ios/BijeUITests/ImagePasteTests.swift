import UIKit
import XCTest

/// « Coller » in the composer (#51): an image on the clipboard is sent as a photo, with the draft as
/// its caption; text pastes as before. Runs on `PreviewData` fixtures (no server: a send stays in the
/// outbox). Screenshots go to `BIJE_SHOT_DIR` when set.
final class ImagePasteTests: XCTestCase {
    private var app: XCUIApplication!

    func testAPastedImageIsSentAsAPhotoWithTheDraftAsCaption() {
        continueAfterFailure = true
        UIPasteboard.general.image = Self.redSquare
        let field = openFamilleComposer()
        field.typeText("Légende collée")
        paste(into: field)

        let sent = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'bubble-' AND label CONTAINS 'Légende collée'")).firstMatch
        XCTAssertTrue(sent.waitForExistence(timeout: 10), "the photo is sent with the draft as its caption")
        attach("image-pasted")
        XCTAssertNotEqual(field.value as? String, "Légende collée", "the draft went with the photo")
    }

    func testTextStillPastesAsText() {
        continueAfterFailure = true
        UIPasteboard.general.string = "Texte collé"
        let field = openFamilleComposer()
        paste(into: field)
        XCTAssertEqual(field.value as? String, "Texte collé")
    }

    // MARK: Helpers

    private static var redSquare: UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        }
    }

    private func openFamilleComposer() -> XCUIElement {
        app = XCUIApplication()
        app.launchArguments = ["-BijeUITestFixtures"]
        app.launch()
        dismissNotificationPermissionAlert()
        let famille = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Famille'")).firstMatch
        XCTAssertTrue(famille.waitForExistence(timeout: 10), "conversation list shown")
        let header = app.buttons["conversation.header"]
        for _ in 0..<3 where !header.exists {
            famille.tap()
            _ = header.waitForExistence(timeout: 3)
        }
        let field = app.textFields["composer.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "composer shown")
        field.tap()
        return field
    }

    /// A long press in the field, then « Coller » in the edit menu.
    private func paste(into field: XCUIElement) {
        field.press(forDuration: 1)
        let paste = app.menuItems.matching(NSPredicate(format: "label IN {'Coller', 'Paste'}")).firstMatch
        XCTAssertTrue(paste.waitForExistence(timeout: 5), "« Coller » offered")
        paste.tap()
    }

    private func attach(_ name: String) {
        let shot = app.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = ProcessInfo.processInfo.environment["BIJE_SHOT_DIR"] {
            try? shot.pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        }
    }

    private func dismissNotificationPermissionAlert() {
        let alert = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        guard alert.waitForExistence(timeout: 3) else { return }
        for label in ["Autoriser", "Allow"] where alert.buttons[label].exists {
            alert.buttons[label].tap()
            return
        }
        alert.buttons.element(boundBy: 0).tap()
    }
}
