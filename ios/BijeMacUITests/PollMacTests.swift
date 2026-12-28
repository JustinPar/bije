import XCTest

/// Polls on the Mac, on the test data (no server): the creation form's keys (Return: the next field, ⌘↩: send), and a
/// vote with a click. Screenshots go to `BIJE_SHOT_DIR` when set.
final class PollMacTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-BijeUITestFixtures", "-BijeUITestPolls"]
        app.launch()
        app.activate()
        let famille = app.outlines.staticTexts.matching(NSPredicate(format: "value BEGINSWITH 'Famille'")).firstMatch
        XCTAssertTrue(famille.waitForExistence(timeout: 10), "conversation list shown")
        // No server here: « Hors ligne » comes after 5 s, and on macOS 26 the open conversation starts over when it
        // does (scroll position lost, sheet closed). Opened after it, the conversation stays put.
        XCTAssertTrue(app.descendants(matching: .any)["offline-banner"].firstMatch.waitForExistence(timeout: 20))
        famille.click()
    }

    override func tearDown() {
        app.terminate()
    }

    func testAClickVotesAndTheFooterListsTheVoters() {
        let sushis = option("Sushis")
        XCTAssertTrue(sushis.waitForExistence(timeout: 5), "Léa's poll")
        sushis.click()
        let voted = NSPredicate { _, _ in (sushis.value as? String)?.hasPrefix("2 votes") == true }
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: voted, object: nil)], timeout: 5), .completed)
        attach("mac-poll-cards")
        // Down to the newest message: a footer in the middle of the window, not one under the composer's bar.
        sushis.scroll(byDeltaX: 0, deltaY: -1000)
        let window = app.windows.firstMatch.frame.insetBy(dx: 0, dy: 150)
        let footers = app.buttons.matching(identifier: "poll.votes")
        let shown = NSPredicate { _, _ in footers.allElementsBoundByIndex.contains { window.contains($0.frame) } }
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: shown, object: nil)], timeout: 5), .completed)
        footers.allElementsBoundByIndex.first { window.contains($0.frame) }?.click()
        let sheet = app.sheets.firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 5), "« Votes »")
        attach("mac-poll-votes")
        XCTAssertTrue(sheet.descendants(matching: .any).matching(identifier: "poll.voter").firstMatch.exists, "who chose what")
    }

    func testReturnGoesFromFieldToFieldAndNeverSends() {
        app.menuButtons["composer.photo"].firstMatch.click()
        app.menuItems["Sondage"].firstMatch.click()
        let sheet = app.sheets.firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 5), "the form")
        app.typeText("On part quand ?\r")
        app.typeText("Vendredi\r")
        app.typeText("Samedi\r")
        app.typeText("Dimanche")
        attach("mac-poll-form")
        XCTAssertTrue(sheet.exists, "Return did not send")
        for (index, text) in ["Vendredi", "Samedi", "Dimanche"].enumerated() {
            XCTAssertEqual(app.textFields["poll.answer.\(index + 1)"].value as? String, text)
        }
    }

    private func option(_ text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'poll.option.' AND label == %@", text)).firstMatch
    }

    private func attach(_ name: String) {
        let shot = app.windows.firstMatch.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = ProcessInfo.processInfo.environment["BIJE_SHOT_DIR"] {
            try? shot.pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        }
    }
}
