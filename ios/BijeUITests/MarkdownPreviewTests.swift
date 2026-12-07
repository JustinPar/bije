import XCTest

/// Markdown in bubbles and the « Aperçu » strip above the composer. Runs on `PreviewData` fixtures
/// plus two Markdown messages (`-BijeUITestMarkdown`, Debug only). Screenshots are attached, and
/// also written to `BIJE_SHOT_DIR` when set (`TEST_RUNNER_BIJE_SHOT_DIR` on the xcodebuild line).
final class MarkdownPreviewTests: XCTestCase {
    private var app: XCUIApplication!

    func testPreviewShowsOnlyWhileTheDraftHasMarkdown() throws {
        app = XCUIApplication()
        app.launchArguments = ["-BijeUITestFixtures", "-BijeUITestMarkdown"]
        app.launch()
        dismissNotificationPermissionAlert()

        let famille = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Famille'")).firstMatch
        XCTAssertTrue(famille.waitForExistence(timeout: 10), "conversation list shown")
        attach("markdown-list")
        famille.tap()

        let field = app.descendants(matching: .any).matching(identifier: "composer.field").firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        attach("markdown-bubbles")

        let preview = app.descendants(matching: .any).matching(identifier: "composer.preview").firstMatch
        field.tap()
        field.typeText("Juste du texte")
        XCTAssertFalse(preview.exists, "no preview without formatting")
        field.typeText(" **gras** et _italique_\n- un point\n> une citation")
        XCTAssertTrue(preview.waitForExistence(timeout: 5), "preview shown once the draft has Markdown")
        attach("markdown-composer-preview")
        XCTAssertEqual(field.value as? String, "Juste du texte **gras** et _italique_\n- un point\n> une citation",
                       "the field keeps the raw markers")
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
        alert.buttons.element(boundBy: 0).tap()
    }
}
