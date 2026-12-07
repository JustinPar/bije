import XCTest

/// The crown, the leaderboard of Infos and « Mes stats », on fixtures (no server):
/// `-BijeUITestKing` makes Léa the king of « Famille », `-BijeUITestStats` answers the leaderboard
/// and « Mes stats » from fixtures. Screenshots go to `BIJE_SHOT_DIR` when set.
final class ReactionStatsTests: XCTestCase {
    private var app: XCUIApplication!

    func testTheKingWearsACrownInTheConversationAndInInfos() throws {
        continueAfterFailure = true
        launch(["-BijeUITestKing"])
        openFamille()
        XCTAssertTrue(app.descendants(matching: .any)["crown"].firstMatch.waitForExistence(timeout: 5),
                      "a crown next to Léa's messages")
        attach("king-conversation")
        app.buttons["conversation.header"].tap()
        let crownedRow = app.cells.containing(.any, identifier: "crown").firstMatch
        for _ in 0..<4 where !crownedRow.exists { app.swipeUp() }
        XCTAssertTrue(crownedRow.waitForExistence(timeout: 5), "a crown in the members list")
        XCTAssertTrue(crownedRow.staticTexts["Léa"].exists, "on Léa's row")
        attach("king-infos")
    }

    func testInfosShowsTheLeaderboard() throws {
        continueAfterFailure = true
        launch(["-BijeUITestKing", "-BijeUITestStats"])
        openFamille()
        app.buttons["conversation.header"].tap()
        let open = app.buttons["info.action.leaderboard"]
        XCTAssertTrue(open.waitForExistence(timeout: 5), "« Classement » under the header")
        open.tap()
        XCTAssertTrue(app.staticTexts["leaderboard.score.lea"].waitForExistence(timeout: 5), "leaderboard page shown")
        XCTAssertTrue(app.staticTexts["leaderboard.score.lea"].exists, "Léa's score")
        XCTAssertEqual(app.staticTexts["leaderboard.score.lea"].label, "5")
        attach("leaderboard-infos")
    }

    func testMyStatsShowsMyNumbersReadOnly() throws {
        continueAfterFailure = true
        launch(["-BijeUITestKing", "-BijeUITestStats"])
        app.buttons["Réglages"].tap()
        let link = app.buttons["settings.myStats"]
        XCTAssertTrue(link.waitForExistence(timeout: 5), "« Mes stats » in Réglages")
        link.tap()
        XCTAssertTrue(app.staticTexts["myStats.received"].waitForExistence(timeout: 5), "received count")
        XCTAssertEqual(app.staticTexts["myStats.received"].label, "12")
        XCTAssertTrue(app.staticTexts["+4 vs période précédente"].exists, "evolution")
        XCTAssertTrue(app.staticTexts["Pour samedi, qui ramène le gâteau ?"].exists, "the star message, as text")
        XCTAssertFalse(app.buttons["myStats.star"].exists, "the star message is not a button")
        attach("my-stats-week")
        app.segmentedControls["myStats.period"].buttons["Depuis le début"].tap()
        XCTAssertFalse(app.staticTexts["+4 vs période précédente"].waitForExistence(timeout: 2),
                       "no evolution for all time")
        attach("my-stats-all")
    }

    // MARK: Helpers

    private func launch(_ extra: [String]) {
        app = XCUIApplication()
        app.launchArguments = ["-BijeUITestFixtures"] + extra
        app.launch()
        dismissNotificationPermissionAlert()
    }

    private func openFamille() {
        let famille = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Famille'")).firstMatch
        XCTAssertTrue(famille.waitForExistence(timeout: 10), "conversation list shown")
        let header = app.buttons["conversation.header"]
        for _ in 0..<3 where !header.exists {
            famille.tap()
            _ = header.waitForExistence(timeout: 3)
        }
        XCTAssertTrue(header.exists, "conversation opened")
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
