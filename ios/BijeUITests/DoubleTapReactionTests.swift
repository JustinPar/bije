import XCTest

/// Double tap on a bubble (#131): my first quick reaction goes on, a second double tap takes it off,
/// and the single taps of the bubble (photo, quote, link) still work at once. Runs on `PreviewData`
/// fixtures with `-BijeUITestQuickReactions` (my general list starts with 🔥; a reaction is written
/// straight to the store). Screenshots go to `BIJE_SHOT_DIR` when set.
final class DoubleTapReactionTests: XCTestCase {
    private var app: XCUIApplication!

    /// The capsules of a message that hold my 🔥.
    private var fireCapsules: XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "identifier == 'message.reactions' AND label CONTAINS '🔥'"))
    }

    func testDoubleTapPutsMyFirstQuickReactionThenTakesItOff() throws {
        continueAfterFailure = true
        openFamille()
        let bubble = try XCTUnwrap(visible(bubbleLabelled("Et des jeux"), timeout: 10), "Tom's message shown")
        XCTAssertEqual(fireCapsules.count, 0, "no 🔥 at start")

        bubble.doubleTap()
        attach("pop")
        XCTAssertTrue(fireCapsules.firstMatch.waitForExistence(timeout: 3), "the double tap put 🔥 on")
        XCTAssertFalse(app.buttons["messageMenu.more"].exists, "no menu")
        Thread.sleep(forTimeInterval: 1)
        attach("after-double-tap")

        let again = try XCTUnwrap(visible(bubbleLabelled("Et des jeux"), timeout: 3))
        again.doubleTap()
        XCTAssertTrue(fireCapsules.firstMatch.waitForNonExistence(timeout: 3), "a second double tap took it off")
    }

    /// The photo and the quote keep their single tap (not held back by the double tap), and a double
    /// tap on the photo opens it without reacting.
    func testSingleTapsOnAPhotoAndAQuoteAreNotDelayed() throws {
        continueAfterFailure = true
        openFamille(extraArguments: ["-BijeUITestPhoto"])
        let viewerClose = app.buttons["photoViewer.close"]
        let photo = try XCTUnwrap(visible(bubbleLabelled("Message de Tom").matching(NSPredicate(format: "label CONTAINS 'Photo'")),
                                          timeout: 10), "photo shown")
        let start = Date()
        photo.tap()
        XCTAssertTrue(viewerClose.waitForExistence(timeout: 3), "a tap opens the viewer")
        let elapsed = Date().timeIntervalSince(start)
        // XCUITest's tap, its wait for the app to settle and the cover's animation take about 1.8 s on the
        // simulator, double tap on or off (measured 2026-10-16: 1.77 s both): a generous bound, the double
        // tap below (the viewer opens) is the real check.
        XCTAssertLessThan(elapsed, 2.5, "the viewer opened without waiting for a second tap (\(elapsed) s)")
        viewerClose.tap()
        XCTAssertTrue(viewerClose.waitForNonExistence(timeout: 3), "viewer closed")

        photo.doubleTap()
        XCTAssertTrue(viewerClose.waitForExistence(timeout: 3), "a double tap on the photo opens it")
        viewerClose.tap()
        XCTAssertTrue(viewerClose.waitForNonExistence(timeout: 3), "viewer closed")
        XCTAssertEqual(fireCapsules.count, 0, "a double tap on the photo does not react")

        // « Parfait, on dit 12 h ? » quotes Tom's « Moi ! Je ramène le dessert. » at its top.
        let reply = try XCTUnwrap(visible(bubbleLabelled("Parfait, on dit 12 h"), timeout: 5), "reply shown")
        let quoted = try XCTUnwrap(visible(bubbleLabelled("Je ramène le dessert"), timeout: 5), "quoted message shown")
        reply.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).tap()
        let flashed = NSPredicate(format: "value == 'Message cité'")
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: flashed, evaluatedWith: quoted)], timeout: 2), .completed,
                       "a tap on the quote jumps to it")
    }

    func testALinkTapStillOpensTheLink() throws {
        continueAfterFailure = true
        openFamille(extraArguments: ["-BijeUITestMarkdown", "-BijeUITestCaptureLinks"])
        let link = try XCTUnwrap(visible(app.links.matching(NSPredicate(format: "label == 'la carte'")), timeout: 10),
                                 "link shown")
        link.tap()
        let opened = app.staticTexts["uitest.openedURL"]
        XCTAssertTrue(opened.waitForExistence(timeout: 3), "the link was opened")
        XCTAssertEqual(opened.label, "https://exemple.fr/plan")
    }

    // MARK: Helpers

    private func openFamille(extraArguments: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = ["-BijeUITestFixtures", "-BijeUITestQuickReactions"] + extraArguments
        app.launch()
        dismissNotificationPermissionAlert()
        let famille = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Famille'")).firstMatch
        XCTAssertTrue(famille.waitForExistence(timeout: 10), "conversation list shown")
        let header = app.buttons["conversation.header"]
        for _ in 0..<3 where !header.exists {
            famille.tap()
            _ = header.waitForExistence(timeout: 3)
        }
        XCTAssertTrue(header.exists, "conversation opened")
        let jump = app.descendants(matching: .any)["conversation.jumpToLatest"]
        if jump.waitForExistence(timeout: 2) {
            jump.tap()
            Thread.sleep(forTimeInterval: 0.8)
        }
    }

    private func bubbleLabelled(_ text: String) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ AND identifier BEGINSWITH 'bubble-'", text))
    }

    /// Only an element drawn on screen (not one scrolled away to a negative x).
    private func visible(_ query: XCUIElementQuery, timeout: TimeInterval) -> XCUIElement? {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if let match = query.allElementsBoundByIndex.first(where: { $0.exists && $0.frame.minX >= 0 }) {
                return match
            }
            Thread.sleep(forTimeInterval: 0.25)
        } while Date() < deadline
        return nil
    }

    private func attach(_ name: String) {
        let shot = app.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = ProcessInfo.processInfo.environment["BIJE_SHOT_DIR"] {
            try? shot.pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/double-tap-\(name).png"))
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
