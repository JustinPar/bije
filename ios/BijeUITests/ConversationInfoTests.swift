import XCTest

/// The reorganised Infos (#224): action buttons under the header, one AI zone with the external agents switch,
/// and the same for a direct conversation. Fixtures have no server: the switches are checked, not flipped (the
/// server tests cover what they do). Screenshots go to `BIJE_SHOT_DIR` when set.
final class ConversationInfoTests: XCTestCase {
    private var app: XCUIApplication!

    func testGroupInfosForItsAdmin() throws {
        continueAfterFailure = true
        launch()
        open("Famille")
        XCTAssertTrue(app.buttons["info.action.mute"].waitForExistence(timeout: 5), "« Silence » under the header")
        XCTAssertTrue(app.buttons["info.action.add"].exists, "« Ajouter » for the admin")
        XCTAssertTrue(app.buttons["groupInfo.rename"].exists, "the pencil beside the name")
        XCTAssertTrue(app.buttons["info.editDescription"].exists, "« Ajouter une description »")
        attach("group-top")
        let agents = app.switches["info.agents"]
        for _ in 0..<3 where !agents.exists { app.swipeUp() }
        XCTAssertTrue(agents.waitForExistence(timeout: 5), "the agents switch in the AI zone")
        XCTAssertEqual(agents.value as? String, "1", "allowed by default")
        XCTAssertTrue(app.buttons["info.editAiInstructions"].exists, "« Ajouter une consigne »")
        attach("group-ai")
        for _ in 0..<3 { app.swipeUp() }
        attach("group-bottom")
    }

    func testDirectConversationInfos() throws {
        continueAfterFailure = true
        launch()
        open("Léa")
        XCTAssertTrue(app.buttons["info.action.mute"].waitForExistence(timeout: 5), "« Silence »")
        XCTAssertFalse(app.buttons["info.action.leaderboard"].exists, "no leaderboard in a direct conversation")
        XCTAssertFalse(app.buttons["info.action.add"].exists)
        XCTAssertTrue(app.switches["info.agents"].exists, "either side switches the agents")
        attach("direct")
    }

    // MARK: Helpers

    private func launch() {
        app = XCUIApplication()
        app.launchArguments = ["-BijeUITestFixtures", "-BijeUITestQuickReactions"]
        app.launch()
        dismissNotificationPermissionAlert()
    }

    private func open(_ title: String) {
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "conversation list shown")
        // A tap right after launch can be lost: tap again until the conversation is open.
        let header = app.buttons.matching(NSPredicate(format: "identifier == 'conversation.header' AND label CONTAINS %@", title)).firstMatch
        for _ in 0..<3 where !header.exists {
            row.tap()
            _ = header.waitForExistence(timeout: 3)
        }
        XCTAssertTrue(header.exists, "\(title) opened")
        header.tap()
    }

    private func attach(_ name: String) {
        let shot = app.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = ProcessInfo.processInfo.environment["BIJE_SHOT_DIR"] {
            try? shot.pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/info-\(name).png"))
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
