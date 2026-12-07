import XCTest

/// « Mes réactions rapides » (Réglages) and the long-press bar that shows that list
/// (`-BijeUITestQuickReactions`: my general list holds 8 emojis, 🔥 first; a change is written
/// straight to the store). Screenshots go to `BIJE_SHOT_DIR` when set.
final class QuickReactionsTests: XCTestCase {
    private var app: XCUIApplication!
    private let fixture = ["🔥", "🎉", "👍", "❤️", "😂", "😮", "😢", "🙏"]

    /// The longest list (8 emojis) and « + » are all on screen at once, in the list's order.
    func testEightEmojisAndThePlusFitInTheBar() throws {
        continueAfterFailure = true
        launch()
        openFamille()
        try assertBar(fixture, shot: "quick-reactions-overlay-8")
    }

    /// Removing an emoji from my general list in Réglages changes the bar of the long-press menu.
    func testEditingMyGeneralListChangesTheBar() throws {
        continueAfterFailure = true
        launch()
        app.buttons["Réglages"].tap()
        let link = app.buttons["settings.quickReactions"]
        XCTAssertTrue(link.waitForExistence(timeout: 5), "settings has the quick reactions entry")
        link.tap()
        let fire = app.cells.containing(.staticText, identifier: "🔥").firstMatch
        let first = app.cells.matching(NSPredicate(format: "label == '🔥'")).firstMatch
        let row = fire.waitForExistence(timeout: 5) ? fire : first
        XCTAssertTrue(row.waitForExistence(timeout: 5), "my list is shown")
        XCTAssertFalse(app.buttons["quickReactions.add"].exists, "a full list (8) offers no « Ajouter »")
        attach("quick-reactions-settings")

        row.swipeLeft()
        let delete = app.buttons.matching(NSPredicate(format: "label IN {'Supprimer', 'Delete'}")).firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 3), "swipe offers « Supprimer »")
        delete.tap()
        XCTAssertTrue(app.buttons["quickReactions.add"].waitForExistence(timeout: 5), "room for one more")
        attach("quick-reactions-settings-edited")
        let reset = app.buttons["quickReactions.reset"]
        for _ in 0..<3 where !(reset.exists && reset.isHittable) { app.swipeUp() }
        XCTAssertTrue(reset.exists && reset.isEnabled, "my list can be reset")

        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.tabBars.buttons["Discussions"].tap()
        openFamille()
        try assertBar(Array(fixture.dropFirst()), shot: "quick-reactions-overlay-7")
    }

    /// « Réactions rapides » in Infos opens both lists right away (the admin's group list too).
    func testInfosShowsQuickReactionEntriesRightAway() throws {
        continueAfterFailure = true
        launch()
        openFamille()
        app.buttons["conversation.header"].tap()
        let entry = app.buttons["info.quickReactions"]
        for _ in 0..<3 where !entry.waitForExistence(timeout: 3) { app.swipeUp() }
        entry.tap()
        let mine = app.buttons["details.quickReactions"]
        let group = app.buttons["details.groupQuickReactions"]
        _ = mine.waitForExistence(timeout: 5)
        XCTAssertTrue(mine.exists, "« Mes réactions rapides ici » shown on first opening")
        XCTAssertTrue(group.exists, "« Réactions rapides du groupe » shown to the admin on first opening")
        attach("quick-reactions-details")
    }

    // MARK: Helpers

    private func launch() {
        app = XCUIApplication()
        app.launchArguments = ["-BijeUITestFixtures", "-BijeUITestQuickReactions"]
        app.launch()
        dismissNotificationPermissionAlert()
    }

    private func openFamille() {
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

    /// Long press on the newest message (the AI's « Pour samedi … », on screen even on an iPhone SE): the bar shows `emojis` in order, then « + », every item
    /// fully on screen and side by side.
    private func assertBar(_ emojis: [String], shot: String) throws {
        let bubble = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS 'Pour samedi' AND identifier BEGINSWITH 'bubble-'")).firstMatch
        XCTAssertTrue(bubble.waitForExistence(timeout: 10), "message shown")
        bubble.press(forDuration: 0.6)
        let more = app.buttons["messageMenu.more"]
        XCTAssertTrue(more.waitForExistence(timeout: 5), "overlay shown")
        Thread.sleep(forTimeInterval: 0.5)
        attach(shot)
        let reactions = app.buttons.matching(identifier: "messageMenu.reaction").allElementsBoundByIndex
            .sorted { $0.frame.minX < $1.frame.minX }
        XCTAssertEqual(reactions.map(\.label), emojis, "the bar follows my list")
        let items = reactions + [more]
        let screen = app.windows.firstMatch.frame
        for item in items {
            XCTAssertTrue(screen.contains(item.frame), "\(item.label) fully on screen (\(item.frame))")
        }
        XCTAssertGreaterThan(more.frame.minX, reactions.last?.frame.minX ?? 0, "« + » comes last")
        let rows = Set(items.map { Int($0.frame.midY.rounded()) })
        XCTAssertEqual(rows.count, 1, "one line, no wrap: \(rows)")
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
