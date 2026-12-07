import XCTest

/// The search of the conversation list, on fixtures (no server): « Famille » (me, Léa, Tom, the
/// bot) and a direct conversation with Léa. Screenshots go to `BIJE_SHOT_DIR` when set.
final class ListSearchTests: XCTestCase {
    private var app: XCUIApplication!

    /// « tom »: « Famille » because Tom is a member, and Tom in « Personnes » (no direct conversation yet).
    func testAMemberFindsHisGroupsAndIsOfferedAsAPerson() throws {
        continueAfterFailure = true
        launch()
        search("tom")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Famille'")).firstMatch
            .waitForExistence(timeout: 5), "the group Tom is in")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'avec Tom'")).firstMatch.exists,
                      "the group names the member found")
        XCTAssertTrue(app.buttons["search.person.tom"].exists, "Tom offered in « Personnes »")
        attach("list-search-tom")
    }

    /// « lea »: her direct conversation (« Personnes »), then « Famille »; she is not offered again.
    func testAPersonWithADirectConversationIsNotOfferedAgain() throws {
        continueAfterFailure = true
        launch()
        search("lea")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Léa'")).firstMatch
            .waitForExistence(timeout: 5), "the direct conversation with Léa")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Famille'")).firstMatch.exists,
                      "the group Léa is in")
        XCTAssertFalse(app.buttons["search.person.lea"].exists, "Léa already has a direct conversation")
        attach("list-search-lea")
    }

    func testNoResultSaysSo() throws {
        continueAfterFailure = true
        launch()
        search("zzz")
        XCTAssertTrue(app.staticTexts["Aucun résultat pour « zzz »"].waitForExistence(timeout: 5))
    }

    // MARK: Helpers

    private func launch() {
        app = XCUIApplication()
        app.launchArguments = ["-BijeUITestFixtures"]
        app.launch()
        dismissNotificationPermissionAlert()
    }

    /// Pulls the list down to reveal the search field, then types `text`.
    private func search(_ text: String) {
        let famille = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Famille'")).firstMatch
        XCTAssertTrue(famille.waitForExistence(timeout: 10), "conversation list shown")
        let field = app.searchFields.firstMatch
        for _ in 0..<3 where !field.exists { app.swipeDown() }
        XCTAssertTrue(field.waitForExistence(timeout: 3), "search field revealed")
        field.tap()
        field.typeText(text)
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
