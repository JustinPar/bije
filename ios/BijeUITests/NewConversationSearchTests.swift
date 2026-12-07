import XCTest

/// « Nouvelle conversation » opens with the search focused and the keyboard up (#277): typing a name at once
/// filters the people, accents ignored. In « Groupe », the group's name takes the focus. On fixtures (no server).
/// Screenshots go to `BIJE_SHOT_DIR` when set.
final class NewConversationSearchTests: XCTestCase {
    private var app: XCUIApplication!

    func testTheSearchHasTheFocusOnOpening() throws {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments = ["-BijeUITestFixtures"]
        app.launch()
        dismissNotificationPermissionAlert()
        let newConversation = app.buttons["list.new"]
        XCTAssertTrue(newConversation.waitForExistence(timeout: 10), "conversation list shown")
        newConversation.tap()

        let search = app.textFields["new.search"]
        XCTAssertTrue(search.waitForExistence(timeout: 5), "search field")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "keyboard up without a tap")
        XCTAssertTrue(hasFocus(search), "search focused")
        attach("new-conversation-opened")

        app.typeText("lea")
        XCTAssertTrue(app.buttons["new.user.Léa"].waitForExistence(timeout: 2), "Léa found from « lea »")
        XCTAssertFalse(app.buttons["new.user.Tom"].exists, "Tom filtered out")
        attach("new-conversation-search")

        app.typeText("x")
        XCTAssertTrue(app.staticTexts["Personne ne s'appelle « leax »."].waitForExistence(timeout: 2))

        app.segmentedControls["new.kind"].buttons["Groupe"].tap()
        let title = app.textFields["new.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 2))
        XCTAssertTrue(hasFocus(title), "group name focused in « Groupe »")
    }

    private func hasFocus(_ element: XCUIElement) -> Bool {
        let predicate = NSPredicate(format: "hasKeyboardFocus == true")
        return XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: element)], timeout: 3) == .completed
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
