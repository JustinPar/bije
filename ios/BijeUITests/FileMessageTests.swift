import XCTest

/// File messages on `PreviewData` fixtures (no server: a file is never downloaded here). `-BijeUITestFile`
/// ends « Famille » with Tom's PDF (with a caption) and my spreadsheet. The « + » menu is in `PhotoSourceTests`.
final class FileMessageTests: XCTestCase {
    private var app: XCUIApplication!

    func testBubblesShowNameTypeAndSizeAndTheListThePreview() throws {
        app = XCUIApplication()
        app.launchArguments = ["-BijeUITestFixtures", "-BijeUITestFile"]
        app.launch()
        dismissNotificationPermissionAlert()
        let famille = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Famille'")).firstMatch
        XCTAssertTrue(famille.waitForExistence(timeout: 10), "conversation list shown")
        XCTAssertTrue(famille.label.contains("📎 budget.xlsx"), "list preview: \(famille.label)")
        famille.tap()

        func bubble(_ text: String) -> XCUIElement {
            app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        }
        XCTAssertTrue(bubble("Fichier Compte rendu été 2026.pdf, PDF, 1,2 Mo. Le compte rendu de samedi")
            .waitForExistence(timeout: 10))
        XCTAssertTrue(bubble("Fichier budget.xlsx, XLSX, 12 Ko").exists)
        attach("file-bubbles")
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

    /// The fixture session asks for notification permission on its first foreground.
    private func dismissNotificationPermissionAlert() {
        let alert = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        guard alert.waitForExistence(timeout: 3) else { return }
        for label in ["Autoriser", "Allow"] where alert.buttons[label].exists {
            alert.buttons[label].tap()
            return
        }
    }
}
