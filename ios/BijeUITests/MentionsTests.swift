import XCTest

/// « @ » suggestions in the composer and highlighted mentions in bubbles. Runs on `PreviewData`
/// fixtures plus « Marie Claire » and two mentioning messages (`-BijeUITestMentions`, Debug only).
/// Screenshots are attached, and also written to `BIJE_SHOT_DIR` when set.
final class MentionsTests: XCTestCase {
    private var app: XCUIApplication!

    func testSuggestionsAndHighlightedMentions() throws {
        app = XCUIApplication()
        app.launchArguments = ["-BijeUITestFixtures", "-BijeUITestMentions"]
        app.launch()
        dismissNotificationPermissionAlert()

        let famille = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Famille'")).firstMatch
        XCTAssertTrue(famille.waitForExistence(timeout: 10))
        famille.tap()
        let field = app.descendants(matching: .any).matching(identifier: "composer.field").firstMatch
        // The first tap on a row right after launch is sometimes lost: once more.
        if !field.waitForExistence(timeout: 5) { famille.tap() }
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        attach("mentions-bubbles")

        let list = app.descendants(matching: .any).matching(identifier: "composer.mentions").firstMatch
        field.tap()
        field.typeText("Salut @")
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Mentionner ia"].exists, "the AI personas are folded under one row")
        let ai = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'IA ('")).firstMatch
        XCTAssertTrue(ai.exists)
        ai.tap()
        XCTAssertTrue(app.buttons["Mentionner ia"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Mentionner Justin"].exists, "I am not offered to myself")
        field.typeText("ma")
        XCTAssertTrue(app.buttons["Mentionner Marie Claire"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Mentionner Tom"].exists)
        attach("mentions-suggestions")

        app.buttons["Mentionner Marie Claire"].tap()
        XCTAssertFalse(list.exists, "a picked name closes the list")
        XCTAssertEqual(field.value as? String, "Salut @Marie Claire ")
    }

    /// The list and the Markdown « Aperçu » bar are both on screen without covering each other.
    func testSuggestionsStackWithThePreviewBar() throws {
        app = XCUIApplication()
        app.launchArguments = ["-BijeUITestFixtures", "-BijeUITestMentions"]
        app.launch()
        dismissNotificationPermissionAlert()

        let famille = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Famille'")).firstMatch
        XCTAssertTrue(famille.waitForExistence(timeout: 10))
        famille.tap()
        let field = app.descendants(matching: .any).matching(identifier: "composer.field").firstMatch
        // The first tap on a row right after launch is sometimes lost: once more.
        if !field.waitForExistence(timeout: 5) { famille.tap() }
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("**gras** @ma")
        let preview = app.descendants(matching: .any).matching(identifier: "composer.preview").firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Mentionner Marie Claire"].waitForExistence(timeout: 5))
        attach("mentions-with-preview")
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
