import XCTest

/// The « :nom » emoji list of the composer (#160), on `PreviewData` fixtures (Debug only): it opens in a
/// private conversation as in a group, a tapped row completes the text. Screenshots are attached, and
/// also written to `BIJE_SHOT_DIR` when set.
final class EmojiMenuTests: XCTestCase {
    private var app: XCUIApplication!

    func testEmojiListInAPrivateConversationAndAGroup() throws {
        app = XCUIApplication()
        app.launchArguments = ["-BijeUITestFixtures"]
        app.launch()
        dismissNotificationPermissionAlert()

        let field = app.textFields["composer.field"]
        open("Famille", field: field)
        let list = app.descendants(matching: .any).matching(identifier: "composer.emojis").firstMatch
        focus(field)
        field.typeText("Bravo :fir")
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Insérer :fire:"].exists)
        attach("emoji-group")

        app.buttons["Insérer :fire:"].tap()
        XCTAssertFalse(list.exists, "a picked emoji closes the list")
        XCTAssertEqual(field.value as? String, "Bravo 🔥 ")
        field.typeText("10:30 :)")
        XCTAssertFalse(list.exists)
        field.typeText(" :t")
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Insérer :thumbsup:"].exists)
        attach("emoji-group-t")

        app.navigationBars.buttons.firstMatch.tap()
        open("Léa", field: field)
        focus(field)
        field.typeText(":coeur")
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Insérer :heart:"].exists)
        attach("emoji-direct")
    }

    /// Opens a conversation from the list, tapping again if the first tap came too early.
    private func open(_ title: String, field: XCUIElement) {
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        for _ in 0..<3 where !field.exists {
            row.tap()
            if field.waitForExistence(timeout: 5) { break }
        }
        XCTAssertTrue(field.exists)
    }

    /// Taps the field until it has the keyboard focus (the first tap can come too early).
    private func focus(_ field: XCUIElement) {
        for _ in 0..<3 {
            field.tap()
            if app.keyboards.firstMatch.waitForExistence(timeout: 3) { return }
        }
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
