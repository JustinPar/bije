import XCTest

/// Swipe a bubble to the right to reply, to the left to see who read it (WhatsApp style), without
/// breaking the other gestures of a bubble: a vertical scroll never replies, a long press still opens
/// the menu, a tap on a Markdown link still opens it. Runs on `PreviewData` fixtures (Debug only): in
/// « Famille », Tom's « Et des jeux » and my « Parfait, on dit 12 h ? ».
final class SwipeToReplyTests: XCTestCase {
    private var app: XCUIApplication!

    private var replyBar: XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Réponse à'")).firstMatch
    }

    func testSwipingABubbleRightReplies() throws {
        continueAfterFailure = true
        openFamille()
        let theirs = try XCTUnwrap(visible(bubbleLabelled("Et des jeux"), timeout: 10), "Tom's message shown")
        XCTAssertFalse(replyBar.exists, "no reply at start")

        // Held past the threshold: the bubble has moved right, the arrow shows. BIJE_SWIPE_HOLD (seconds)
        // holds longer, to capture it from outside (`simctl io screenshot`).
        let hold = ProcessInfo.processInfo.environment["BIJE_SWIPE_HOLD"].flatMap(TimeInterval.init) ?? 0.5
        swipe(theirs, dx: 110, hold: hold)
        XCTAssertTrue(replyBar.waitForExistence(timeout: 3), "the reply bar appears")
        XCTAssertEqual(replyBar.label, "Réponse à Tom")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3), "the composer takes the focus")
        attach("after-swipe-incoming")
        let back = try XCTUnwrap(visible(bubbleLabelled("Et des jeux"), timeout: 2))
        XCTAssertEqual(back.frame.minX, theirs.frame.minX, accuracy: 2, "the bubble sprang back")
    }

    /// Mine too, like WhatsApp.
    func testSwipingMyBubbleRightReplies() throws {
        continueAfterFailure = true
        openFamille()
        let mine = try XCTUnwrap(visible(bubbleLabelled("Parfait, on dit 12 h"), timeout: 10), "my message shown")
        swipe(mine, dx: 110, hold: 0.2)
        XCTAssertTrue(replyBar.waitForExistence(timeout: 3), "the reply bar appears for my message")
        XCTAssertEqual(replyBar.label, "Réponse à toi")
    }

    func testShortSwipesLeftSwipesAndScrollsDoNotReply() throws {
        continueAfterFailure = true
        // A longer conversation, so the list has room to scroll.
        openFamille(extraArguments: ["-BijeUITestMarkdown", "-BijeUITestMentions"])
        let label = "j'arrive"
        let bubble = try XCTUnwrap(visible(bubbleLabelled(label), timeout: 10), "message shown")

        swipe(bubble, dx: 30, hold: 0.2)
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertFalse(replyBar.exists, "released before the threshold: no reply")

        swipe(bubble, dx: -110, hold: 0.2)
        XCTAssertTrue(readersSheet.waitForExistence(timeout: 3), "leftward: « Qui a lu »")
        XCTAssertFalse(replyBar.exists, "leftward: no reply")
        readersSheet.buttons["OK"].tap()
        XCTAssertTrue(readersSheet.waitForNonExistence(timeout: 3), "sheet closed")

        // Slow vertical drags starting on a bubble, slightly slanted to the right, held at the end (no
        // momentum): the list scrolls, nothing replies.
        let before = bubble.frame
        let start = bubble.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 25, dy: 150)),
                    withVelocity: .slow, thenHoldForDuration: 0.5)
        Thread.sleep(forTimeInterval: 0.5)
        let scrolled = try XCTUnwrap(visible(bubbleLabelled(label), timeout: 2), "message still shown")
        XCTAssertGreaterThan(scrolled.frame.minY, before.minY + 60, "the list scrolled (\(before) -> \(scrolled.frame))")
        XCTAssertEqual(scrolled.frame.minX, before.minX, accuracy: 2, "the bubble did not move sideways")
        XCTAssertFalse(replyBar.exists, "scrolling down does not reply")
        let back = scrolled.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
        back.press(forDuration: 0.1, thenDragTo: back.withOffset(CGVector(dx: 25, dy: -150)),
                   withVelocity: .slow, thenHoldForDuration: 0.5)
        Thread.sleep(forTimeInterval: 0.5)
        attach("after-scrolls")
        XCTAssertFalse(replyBar.exists, "a vertical scroll never replies")
    }

    /// Swipe left, on my messages as on other people's (spec 2026-10-14-read-by-design.md). In
    /// « Famille », Léa read up to 18, Tom up to 3, me up to 4; the AI never counts.
    func testSwipingABubbleLeftShowsWhoRead() throws {
        continueAfterFailure = true
        openFamille()
        let mine = try XCTUnwrap(visible(bubbleLabelled("Parfait, on dit 12 h"), timeout: 10), "my message shown")
        swipe(mine, dx: -110, hold: 0.5)
        XCTAssertTrue(readersSheet.waitForExistence(timeout: 3), "« Qui a lu » opens")
        XCTAssertFalse(replyBar.exists, "a left swipe does not reply")
        XCTAssertEqual(readers("readBy.read"), ["Léa"])
        XCTAssertEqual(readers("readBy.unread"), ["Tom"], "seq 4, Tom read up to 3")
        attach("readers-mine")
        readersSheet.buttons["OK"].tap()
        XCTAssertTrue(readersSheet.waitForNonExistence(timeout: 3), "sheet closed")
        let back = try XCTUnwrap(visible(bubbleLabelled("Parfait, on dit 12 h"), timeout: 2))
        XCTAssertEqual(back.frame.maxX, mine.frame.maxX, accuracy: 2, "the bubble sprang back")

        let theirs = try XCTUnwrap(visible(bubbleLabelled("Et des jeux"), timeout: 5), "Tom's message shown")
        swipe(theirs, dx: -110, hold: 0.2)
        XCTAssertTrue(readersSheet.waitForExistence(timeout: 3), "on other people's messages too")
        XCTAssertEqual(readers("readBy.read"), ["Toi", "Léa"], "me first; Tom wrote it")
        XCTAssertEqual(readers("readBy.unread"), [])
        attach("readers-theirs")
    }

    /// « Qui a lu » is in the long-press menu too.
    func testTheMenuShowsWhoRead() throws {
        continueAfterFailure = true
        openFamille()
        let theirs = try XCTUnwrap(visible(bubbleLabelled("Et des jeux"), timeout: 10), "Tom's message shown")
        theirs.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.6)
        let action = app.buttons.matching(identifier: "messageMenu.action")
            .matching(NSPredicate(format: "label CONTAINS 'Qui a lu'")).firstMatch
        XCTAssertTrue(action.waitForExistence(timeout: 5), "menu entry shown")
        action.tap()
        XCTAssertTrue(readersSheet.waitForExistence(timeout: 5), "« Qui a lu » opens once the menu is gone")
        XCTAssertEqual(readers("readBy.read"), ["Toi", "Léa"])
    }

    /// The long-press menu has priority over the bubble's buttons: a short tap on a Markdown link must
    /// still open the link, and a long press still open the menu.
    func testALinkTapOpensTheLinkAndALongPressOpensTheMenu() throws {
        continueAfterFailure = true
        openFamille(extraArguments: ["-BijeUITestMarkdown", "-BijeUITestCaptureLinks"])
        let link = try XCTUnwrap(visible(app.links.matching(NSPredicate(format: "label == 'la carte'")), timeout: 10),
                                 "link shown")
        link.tap()
        let opened = app.staticTexts["uitest.openedURL"]
        XCTAssertTrue(opened.waitForExistence(timeout: 3), "the link was opened")
        XCTAssertEqual(opened.label, "https://exemple.fr/plan")
        XCTAssertFalse(app.buttons["messageMenu.more"].exists, "a tap does not open the menu")

        let bubble = try XCTUnwrap(visible(bubbleLabelled("Samedi"), timeout: 5), "Markdown message shown")
        bubble.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.6)
        XCTAssertTrue(app.buttons["messageMenu.more"].waitForExistence(timeout: 5), "a long press opens the menu")
        attach("link-long-press-menu")
    }

    // MARK: Helpers

    private var readersSheet: XCUIElement { app.navigationBars["Qui a lu"] }

    /// The names of one section of « Qui a lu », in order.
    private func readers(_ identifier: String) -> [String] {
        app.descendants(matching: .any).matching(identifier: identifier).allElementsBoundByIndex.map(\.label)
    }

    /// Drags from the bubble's left part, horizontally, slowly, holding at the end before lifting.
    private func swipe(_ bubble: XCUIElement, dx: CGFloat, hold: TimeInterval) {
        let start = bubble.coordinate(withNormalizedOffset: CGVector(dx: dx > 0 ? 0.2 : 0.8, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: dx, dy: 0)),
                    withVelocity: .slow, thenHoldForDuration: hold)
    }

    private func openFamille(extraArguments: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = ["-BijeUITestFixtures"] + extraArguments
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
        // With unread messages the screen opens on the « non lus » bar: these gesture tests start from
        // the newest messages, away from the bottom edge's system gestures.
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
            try? shot.pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/swipe-\(name).png"))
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
