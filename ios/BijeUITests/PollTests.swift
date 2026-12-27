import XCTest

/// Polls on the test data (no server): votes in the card, « Votes », « Ajouter une réponse », and the creation form,
/// where Return goes from field to field. Screenshots go to `BIJE_SHOT_DIR` when set.
final class PollTests: XCTestCase {
    private var app: XCUIApplication!

    func testVotingShowsAtOnceAndListsTheVoters() throws {
        continueAfterFailure = false
        openFamille()
        let sushis = require(option("Sushis"), "Léa's poll")
        attach("poll-cards")
        XCTAssertTrue(option("Pizza chez Marcello").isSelected, "my answer is checked")
        sushis.tap()
        XCTAssertTrue(waitUntil { sushis.isSelected && !self.option("Pizza chez Marcello").isSelected }, "a single choice moves")
        XCTAssertTrue(waitUntil { (sushis.value as? String)?.hasPrefix("2 votes") == true }, "with its total")

        // Several choices: two answers in a row.
        option("Vendredi soir").tap()
        option("Dimanche").tap()
        XCTAssertTrue(waitUntil { self.option("Vendredi soir").isSelected && !self.option("Dimanche").isSelected }, "both touches count")
        XCTAssertFalse(option("Mer").isEnabled, "a closed poll takes no vote")
        attach("poll-voted")

        app.buttons.matching(identifier: "poll.votes").firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Votes"].waitForExistence(timeout: 5), "who chose what")
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "poll.voter").firstMatch.exists)
        attach("poll-votes")
        app.navigationBars["Votes"].buttons["OK"].tap()

        require(app.buttons["poll.add"], "« Ajouter une réponse »").tap()
        let field = require(app.textFields["poll.add.text"], "its field")
        field.typeText("sushis")
        XCTAssertFalse(app.buttons["poll.add.send"].isEnabled, "already there")
        XCTAssertTrue(app.staticTexts["Cette réponse existe déjà."].exists, "and said")
        attach("poll-add")
        field.typeText(" et tempuras")
        XCTAssertTrue(app.buttons["poll.add.send"].isEnabled)
    }

    func testReturnGoesFromFieldToField() throws {
        continueAfterFailure = false
        openFamille()
        app.buttons["composer.photo"].tap()
        require(app.buttons["Sondage"], "« Sondage » in the « + » menu").tap()
        let question = app.descendants(matching: .any).matching(identifier: "poll.question").firstMatch
        require(question, "the form")
        XCTAssertFalse(app.buttons["poll.send"].isEnabled, "nothing to send yet")
        // Field by field: a person sees the cursor move before typing on.
        for line in ["On part quand ?\n", "Vendredi\n", "Samedi\n"] { app.typeText(line) }
        XCTAssertEqual(question.value as? String, "On part quand ?", "Return left the question")
        XCTAssertEqual(app.textFields["poll.answer.1"].value as? String, "Vendredi")
        XCTAssertEqual(app.textFields["poll.answer.2"].value as? String, "Samedi")
        XCTAssertTrue(app.textFields["poll.answer.3"].exists, "a field for the next answer")
        XCTAssertTrue(app.buttons["poll.send"].isEnabled, "not sent by Return, ready to be")
        attach("poll-form")
        app.typeText("samedi")
        XCTAssertFalse(app.buttons["poll.send"].isEnabled, "twice the same answer")
        app.textFields["poll.answer.3"].swipeLeft()
        attach("poll-form-duplicate")
    }

    // MARK: Helpers

    private func option(_ text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'poll.option.' AND label == %@", text)).firstMatch
    }

    private func openFamille() {
        app = XCUIApplication()
        app.launchArguments = ["-BijeUITestFixtures", "-BijeUITestPolls"]
        app.launch()
        let alert = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        if alert.waitForExistence(timeout: 3) {
            let allow = ["Autoriser", "Allow"].first { alert.buttons[$0].exists }
            (allow.map { alert.buttons[$0] } ?? alert.buttons.element(boundBy: 0)).tap()
        }
        let famille = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Famille'")).firstMatch
        require(famille, "conversation list shown")
        let header = app.buttons["conversation.header"]
        for _ in 0..<3 where !header.exists {
            famille.tap()
            _ = header.waitForExistence(timeout: 3)
        }
        XCTAssertTrue(header.exists, "conversation opened")
    }

    @discardableResult
    private func require(_ element: XCUIElement, _ what: String) -> XCUIElement {
        XCTAssertTrue(element.waitForExistence(timeout: 10), what)
        return element
    }

    private func waitUntil(_ condition: @escaping () -> Bool) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        return XCTWaiter().wait(for: [expectation], timeout: 5) == .completed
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
}
