import XCTest

/// The message list is inverted (the ScrollView is flipped, each row flipped back). A row must
/// stay upright, its reaction capsules under the bubble (larger y), whether the reactions came
/// with the data or were just added from the long-press overlay. The overlay (WhatsApp style) draws
/// the message where it was, at the same size, with the reaction bar against it and the action
/// card on the other side. Runs on `PreviewData` fixtures (Debug only), where a toggled reaction is
/// written straight to the store: in « Famille », Tom's « Moi ! Je ramène le dessert. » already
/// carries 👍 from me and Léa (capsule « 👍 toi et Léa »), Tom's « Et des jeux » has none.
final class ReactionRowOrientationTests: XCTestCase {
    private var app: XCUIApplication!

    func testRowWithReactionsAtLoadIsUpright() throws {
        continueAfterFailure = true
        openFamille()
        let bubble = try XCTUnwrap(visible(bubbleLabelled("Je ramène le dessert"), timeout: 10), "message shown")
        let capsule = try XCTUnwrap(visible(capsuleLabelled("👍 toi et Léa"), timeout: 5), "reaction capsule shown")
        attach("at-load")
        assertUpright(bubble: bubble, capsule: capsule, "at load")
    }

    /// Six emojis stay on one line, the last ones in a « +N » capsule that opens the list at a tap; a
    /// long press on any capsule opens it too; a reactor who left the group keeps their name.
    func testManyReactionsStayOnOneLineAndKeepFormerMembers() throws {
        continueAfterFailure = true
        openFamille(extraArguments: ["-BijeUITestManyReactions"])
        let bubble = try XCTUnwrap(visible(bubbleLabelled("Et des jeux"), timeout: 10), "message shown")
        let capsule = try XCTUnwrap(visible(app.buttons.matching(NSPredicate(
            format: "identifier == 'message.reactions' AND label CONTAINS '🔥 Marc'")), timeout: 5),
            "the former member is named")
        attach("many")
        XCTAssertLessThan(capsule.frame.height, 60, "one line (\(capsule.frame))")
        XCTAssertLessThanOrEqual(capsule.frame.maxX, app.windows.firstMatch.frame.maxX, "on screen")
        // Every capsule of this message, not only Marc's: one row, all on screen.
        let row = app.buttons.matching(identifier: "message.reactions").allElementsBoundByIndex
            .filter { $0.frame.minY >= bubble.frame.maxY - 20 && $0.frame.minY <= bubble.frame.maxY + 80 }
        XCTAssertGreaterThan(row.count, 1, "the capsules under the bubble")
        for other in row {
            XCTAssertEqual(other.frame.midY, capsule.frame.midY, accuracy: 2, "one line (\(other.frame))")
            XCTAssertLessThanOrEqual(other.frame.maxX, app.windows.firstMatch.frame.maxX, "on screen (\(other.frame))")
        }
        assertUpright(bubble: bubble, capsule: capsule, "many reactions")
        // Marc's 🔥 is either a capsule (a tap would react) or in « +N »: the long press opens the list in both cases.
        capsule.press(forDuration: 1)
        XCTAssertTrue(app.navigationBars["Réactions"].waitForExistence(timeout: 5))
        attach("many-sheet-medium")
        // Marc is the sixth row, under the medium detent: expand the sheet.
        let rows = app.descendants(matching: .any).matching(identifier: "reactions.entry")
        for _ in 0..<3 where !rows.matching(NSPredicate(format: "label == %@", "Marc, 🔥")).firstMatch.exists {
            rows.firstMatch.swipeUp()
        }
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "reactions.entry")
            .matching(NSPredicate(format: "label == %@", "Marc, 🔥")).firstMatch.waitForExistence(timeout: 3),
                      "Marc listed by name")
        XCTAssertEqual(app.buttons.matching(identifier: "reactions.filter").count, 7, "Toutes + 6 emojis")
        attach("many-sheet")
    }

    /// A tap on a capsule takes my reaction with its emoji off, a second tap puts it back (Telegram
    /// style); a long press opens « Réactions », where touching my reaction removes it.
    func testTappingACapsuleTogglesMineAndALongPressOpensTheList() throws {
        continueAfterFailure = true
        openFamille()
        let capsule = try XCTUnwrap(visible(capsuleLabelled("👍 toi et Léa"), timeout: 10), "reaction capsule shown")
        attach("capsule-avatars")
        capsule.tap()
        XCTAssertTrue(capsuleLabelled("👍 Léa").firstMatch.waitForExistence(timeout: 3), "the tap took my 👍 off")
        XCTAssertFalse(app.navigationBars["Réactions"].exists, "a tap opens no list")
        let leaOnly = try XCTUnwrap(visible(capsuleLabelled("👍 Léa"), timeout: 3), "Léa's capsule shown")
        leaOnly.tap()
        XCTAssertTrue(capsuleLabelled("👍 toi et Léa").firstMatch.waitForExistence(timeout: 3), "a second tap put it back")
        attach("toggled-back")
        let again = try XCTUnwrap(visible(capsuleLabelled("👍 toi et Léa"), timeout: 3))
        again.press(forDuration: 1)
        XCTAssertTrue(app.navigationBars["Réactions"].waitForExistence(timeout: 5), "« Réactions » sheet shown")
        let filters = app.buttons.matching(identifier: "reactions.filter")
        XCTAssertEqual(filters.allElementsBoundByIndex.map(\.label), ["Toutes, 2", "👍 2"])
        attach("sheet")
        let mine = app.descendants(matching: .any)["reactions.mine"]
        XCTAssertTrue(mine.waitForExistence(timeout: 3), "my reaction listed")
        XCTAssertEqual(mine.label, "Toi, 👍")
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "reactions.entry")
            .matching(NSPredicate(format: "label == %@", "Léa, 👍")).firstMatch.exists)
        XCTAssertTrue(capsuleLabelled("👍 toi et Léa").firstMatch.exists, "the long press toggled nothing")
        mine.tap()
        XCTAssertTrue(mine.waitForNonExistence(timeout: 5), "my reaction removed")
        XCTAssertEqual(filters.allElementsBoundByIndex.map(\.label), ["Toutes, 1", "👍 1"])
        app.navigationBars["Réactions"].buttons["OK"].tap()
        XCTAssertNotNil(visible(capsuleLabelled("👍 Léa"), timeout: 5), "row updated")
    }

    /// Incoming message in the middle: bar above, card below, message not moved nor zoomed; a
    /// reaction from the bar closes the overlay and lands under the bubble.
    func testReactingFromTheOverlayOnAnIncomingMessage() throws {
        continueAfterFailure = true
        // Longer conversation, so « Et des jeux » can be brought to the middle of the screen.
        openFamille(extraArguments: ["-BijeUITestMarkdown", "-BijeUITestMentions"])
        let text = "Et des jeux"
        let bubble = try XCTUnwrap(scroll(bubbleLabelled(text), topBetween: 330, and: 430), "message shown mid-screen")
        let before = bubble.frame
        let overlay = try openOverlay(on: bubble)
        attach("overlay-incoming")
        let copy = try XCTUnwrap(visible(overlay.bubble, timeout: 2), "message drawn in the overlay")
        assertSameFrame(copy.frame, before, "incoming")
        let bar = barFrame()
        XCTAssertLessThanOrEqual(bar.maxY, copy.frame.minY + 1, "the bar sits above the message (bar \(bar), message \(copy.frame))")
        // The items sit inside the capsule's padding.
        XCTAssertEqual(bar.minX, copy.frame.minX, accuracy: 12, "incoming: bar aligned on the leading edge")
        let reply = app.buttons.matching(identifier: "messageMenu.action").matching(NSPredicate(format: "label CONTAINS 'Répondre'")).firstMatch
        XCTAssertTrue(reply.exists, "« Répondre » in the card")
        XCTAssertGreaterThanOrEqual(reply.frame.minY, copy.frame.maxY, "the card sits below the message")
        XCTAssertFalse(app.buttons.matching(identifier: "messageMenu.action").matching(NSPredicate(format: "label CONTAINS 'Modifier'")).firstMatch.exists,
                       "no « Modifier » on someone else's message")

        reaction("👍").tap()
        XCTAssertTrue(app.buttons["messageMenu.more"].waitForNonExistence(timeout: 3), "overlay closed")
        let rowBubble = try XCTUnwrap(visible(bubbleLabelled(text), timeout: 5), "row back in the list")
        let capsule = try XCTUnwrap(visible(capsuleLabelled("👍 toi"), timeout: 5), "row shows the reaction")
        attach("after-reaction")
        assertUpright(bubble: rowBubble, capsule: capsule, "after reacting from the overlay")
    }

    /// The newest message, at the very bottom of the list: no room below (the card never covers the
    /// composer), so the card goes above the bar; the message is not moved.
    func testNewestMessagePutsTheCardAbove() throws {
        continueAfterFailure = true
        openFamille()
        let bubble = try XCTUnwrap(visible(bubbleLabelled("Pour samedi"), timeout: 10), "message shown")
        let before = bubble.frame
        let list = visibleList()
        let overlay = try openOverlay(on: bubble)
        attach("overlay-newest")
        let copy = try XCTUnwrap(visible(overlay.bubble, timeout: 2), "message drawn in the overlay")
        assertSameFrame(copy.frame, before, "newest")
        let card = cardFrame()
        let bar = barFrame()
        XCTAssertLessThanOrEqual(bar.maxY, copy.frame.minY + 1, "the bar sits above the message")
        XCTAssertLessThanOrEqual(card.maxY, bar.minY, "the card sits above the bar (card \(card), bar \(bar))")
        XCTAssertLessThanOrEqual(card.maxY, list.maxY, "the card never covers the composer (list \(list))")
        // Tapping the dimmed screen closes without doing anything.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.95)).tap()
        XCTAssertTrue(app.buttons["messageMenu.more"].waitForNonExistence(timeout: 3), "overlay closed")
    }

    /// My message partly under the header and the offline banner: the copy slides down into the list,
    /// the bar goes below it, aligned on the trailing edge; my own message offers « Modifier » and « Supprimer ».
    func testMyMessageNearTheTopPutsTheBarBelow() throws {
        continueAfterFailure = true
        openFamille(extraArguments: ["-BijeUITestMarkdown", "-BijeUITestMentions"])
        // Its top under the header, where the bar has no room above it.
        let bubble = scroll(bubbleLabelled("Parfait, on dit 12 h"), topBetween: 90, and: 130)
        let mine = try XCTUnwrap(bubble, "my message shown")
        XCTAssertLessThan(mine.frame.minY, 130, "my message near the top (\(mine.frame))")
        let before = mine.frame
        let list = visibleList()
        XCTAssertLessThan(before.minY, list.minY, "my message starts under the header (\(before), list \(list))")
        attach("mine-top-before")
        // Its top is under the header: press its visible lower part.
        let overlay = try openOverlay(on: mine, at: CGVector(dx: 0.5, dy: 0.92))
        attach("overlay-mine-top")
        let copy = try XCTUnwrap(visible(overlay.bubble, timeout: 2), "message drawn in the overlay")
        print("OVERLAY mine near the top: original \(before), copy \(copy.frame), list \(list)")
        XCTAssertGreaterThanOrEqual(copy.frame.minY, list.minY, "slid down into the list, off the header")
        XCTAssertEqual(copy.frame.minX, before.minX, accuracy: 2, "slid vertically only")
        XCTAssertEqual(copy.frame.size.width, before.size.width, accuracy: 2, "same size")
        XCTAssertEqual(copy.frame.size.height, before.size.height, accuracy: 2, "same size")
        let bar = barFrame()
        XCTAssertGreaterThanOrEqual(bar.minY, copy.frame.maxY - 1, "the bar sits below the message (bar \(bar), message \(copy.frame))")
        XCTAssertEqual(bar.maxX, copy.frame.maxX, accuracy: 12, "mine: bar aligned on the trailing edge")
        let labels = app.buttons.matching(identifier: "messageMenu.action").allElementsBoundByIndex.map(\.label)
        XCTAssertTrue(labels.contains { $0.contains("Modifier") } && labels.contains { $0.contains("Supprimer") },
                      "my message: « Modifier » and « Supprimer » (\(labels))")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.95)).tap()
        XCTAssertTrue(app.buttons["messageMenu.more"].waitForNonExistence(timeout: 3), "overlay closed")
    }

    /// The photo and the quote are buttons inside the bubble: held, they open the menu and do nothing
    /// else; tapped, they still open the viewer and jump to the quoted message.
    func testLongPressOnAPhotoOrAQuoteOpensTheMenuOnly() throws {
        continueAfterFailure = true
        openFamille(extraArguments: ["-BijeUITestPhoto"])
        let viewerClose = app.buttons["photoViewer.close"]

        let photo = try XCTUnwrap(visible(bubbleLabelled("Message de Tom").matching(NSPredicate(format: "label CONTAINS 'Photo'")),
                                          timeout: 10), "photo shown")
        _ = try openOverlay(on: photo)
        attach("overlay-photo")
        XCTAssertFalse(viewerClose.exists, "a long press does not open the viewer")
        closeOverlayByTappingOutside()
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertFalse(viewerClose.exists, "still no viewer after the menu closed")
        photo.tap()
        XCTAssertTrue(viewerClose.waitForExistence(timeout: 3), "a tap opens the viewer")
        viewerClose.tap()
        XCTAssertTrue(viewerClose.waitForNonExistence(timeout: 3), "viewer closed")

        // « Parfait, on dit 12 h ? » quotes Tom's « Moi ! Je ramène le dessert. » at its top.
        let reply = try XCTUnwrap(visible(bubbleLabelled("Parfait, on dit 12 h"), timeout: 5), "reply shown")
        let quoted = try XCTUnwrap(visible(bubbleLabelled("Je ramène le dessert"), timeout: 5), "quoted message shown")
        let onQuote = CGVector(dx: 0.5, dy: 0.25)
        _ = try openOverlay(on: reply, at: onQuote)
        attach("overlay-quote")
        closeOverlayByTappingOutside()
        XCTAssertNotEqual(quoted.value as? String, "Message cité", "a long press does not jump to the quote")
        reply.coordinate(withNormalizedOffset: onQuote).tap()
        let flashed = NSPredicate(format: "value == 'Message cité'")
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: flashed, evaluatedWith: quoted)], timeout: 2), .completed,
                       "a tap on the quote jumps to it")
    }

    // MARK: Helpers

    private func closeOverlayByTappingOutside() {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.97)).tap()
        XCTAssertTrue(app.buttons["messageMenu.more"].waitForNonExistence(timeout: 3), "overlay closed")
    }


    private func openFamille(extraArguments: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = ["-BijeUITestFixtures"] + extraArguments
        app.launch()
        dismissNotificationPermissionAlert()
        let famille = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Famille'")).firstMatch
        XCTAssertTrue(famille.waitForExistence(timeout: 10), "conversation list shown")
        // A tap right after launch can be lost: tap again until the conversation is open.
        let header = app.buttons["conversation.header"]
        for _ in 0..<3 where !header.exists {
            famille.tap()
            _ = header.waitForExistence(timeout: 3)
        }
        XCTAssertTrue(header.exists, "conversation opened")
    }

    /// Long press on the bubble; returns the overlay's message query. Checks that the 6 emojis and « + »
    /// are all on screen at once (no scrolling bar).
    private func openOverlay(on bubble: XCUIElement, at point: CGVector = CGVector(dx: 0.5, dy: 0.5)) throws
        -> (overlay: XCUIElement, bubble: XCUIElementQuery) {
        bubble.coordinate(withNormalizedOffset: point).press(forDuration: 0.6)
        let overlay = app.buttons["messageMenu.more"]
        XCTAssertTrue(overlay.waitForExistence(timeout: 5), "overlay shown")
        Thread.sleep(forTimeInterval: 0.5)
        let items = app.buttons.matching(identifier: "messageMenu.reaction").allElementsBoundByIndex
            + [app.buttons["messageMenu.more"]]
        XCTAssertEqual(items.count, 7)
        let screen = app.windows.firstMatch.frame
        for item in items {
            XCTAssertTrue(item.exists && screen.contains(item.frame), "\(item.label) fully on screen (\(item.frame))")
        }
        return (overlay, app.descendants(matching: .any).matching(identifier: "messageMenu.bubble"))
    }

    /// Drags the list (holding at the end, so no momentum) until the element's top is between `low`
    /// and `high`. Newer messages are below: an element not found is assumed above the screen.
    private func scroll(_ query: XCUIElementQuery, topBetween low: CGFloat, and high: CGFloat) -> XCUIElement? {
        var element = visible(query, timeout: 2)
        for _ in 0..<15 {
            let top = element?.frame.minY
            if let top, top > low, top < high { break }
            let offset: CGFloat = top.map { (low + high) / 2 - $0 } ?? 120
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: offset)),
                        withVelocity: .slow, thenHoldForDuration: 0.5)
            Thread.sleep(forTimeInterval: 0.5)
            element = visible(query, timeout: 1)
        }
        return element
    }

    /// The visible message list, measured before the overlay opens: below the header and the offline
    /// banner, above the summary pill and the composer.
    private func visibleList() -> CGRect {
        let window = app.windows.firstMatch.frame
        var top = app.buttons["conversation.header"].frame.maxY
        let banner = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Hors ligne'")).firstMatch
        if banner.exists { top = max(top, banner.frame.maxY) }
        var bottom = app.descendants(matching: .any)["composer.field"].frame.minY
        let pill = app.buttons["conversation.summary"]
        if pill.exists { bottom = min(bottom, pill.frame.minY) }
        return CGRect(x: window.minX, y: top, width: window.width, height: bottom - top)
    }

    /// Union of the card's rows.
    private func cardFrame() -> CGRect {
        app.buttons.matching(identifier: "messageMenu.action").allElementsBoundByIndex.map(\.frame)
            .reduce(CGRect.null) { $0.union($1) }
    }

    /// Union of the bar's items.
    private func barFrame() -> CGRect {
        let items = app.buttons.matching(identifier: "messageMenu.reaction").allElementsBoundByIndex
            + [app.buttons["messageMenu.more"]]
        return items.map(\.frame).reduce(CGRect.null) { $0.union($1) }
    }

    private func reaction(_ emoji: String) -> XCUIElement {
        app.buttons.matching(identifier: "messageMenu.reaction").matching(NSPredicate(format: "label == %@", emoji)).firstMatch
    }

    private func assertSameFrame(_ copy: CGRect, _ original: CGRect, _ moment: String,
                                 file: StaticString = #filePath, line: UInt = #line) {
        print("OVERLAY \(moment): original \(original), copy \(copy)")
        XCTAssertEqual(copy.minX, original.minX, accuracy: 2, "\(moment): same x", file: file, line: line)
        XCTAssertEqual(copy.minY, original.minY, accuracy: 2, "\(moment): same y", file: file, line: line)
        XCTAssertEqual(copy.width, original.width, accuracy: 2, "\(moment): same width, no zoom", file: file, line: line)
        XCTAssertEqual(copy.height, original.height, accuracy: 2, "\(moment): same height, no zoom", file: file, line: line)
    }

    private func bubbleLabelled(_ text: String) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ AND identifier BEGINSWITH 'bubble-'", text))
    }

    private func capsuleLabelled(_ label: String) -> XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "identifier == 'message.reactions' AND label == %@", label))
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
        attach("not-visible-\(Int(Date().timeIntervalSince1970))")
        return nil
    }

    private func assertUpright(bubble: XCUIElement, capsule: XCUIElement, _ moment: String,
                               file: StaticString = #filePath, line: UInt = #line) {
        let text = bubble.frame
        let reactions = capsule.frame
        XCTContext.runActivity(named: "\(moment): bubble \(text), capsule \(reactions)") { _ in }
        print("ORIENTATION \(moment): bubble \(text), capsule \(reactions)")
        XCTAssertGreaterThan(reactions.midY, text.maxY - 4,
                             "\(moment): the reactions must sit under the bubble (bubble \(text), capsule \(reactions))",
                             file: file, line: line)
    }

    private func attach(_ name: String) {
        let shot = app.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = ProcessInfo.processInfo.environment["BIJE_SHOT_DIR"] {
            try? shot.pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/reaction-\(name).png"))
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
