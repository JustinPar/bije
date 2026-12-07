import XCTest

/// A notification tap while a conversation is open replaces the navigation path in place
/// (`path = [id]`). The screen must then show the tapped conversation, and a message typed there
/// must go to the conversation the screen shows. Runs on `PreviewData` fixtures (Debug only):
/// group « Famille » and the direct with Léa; no server, so the send stays in the outbox (failed)
/// under the conversation id it was queued for.
final class NotificationSwitchTests: XCTestCase {
    private var app: XCUIApplication!
    /// Counted by the app from the moment the group is open.
    private static let tapDelay: TimeInterval = 4

    func testNotificationTapWhileAConversationIsOpenShowsAndSendsToTheSameConversation() throws {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments = ["-BijeUITestFixtures",
                               "-BijeUITestNotificationTap", "direct-lea",
                               "-BijeUITestNotificationDelay", "\(Self.tapDelay)"]
        app.launch()
        dismissNotificationPermissionAlert()

        // Open the group before the simulated notification tap.
        let famille = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Famille'")).firstMatch
        XCTAssertTrue(famille.waitForExistence(timeout: 10), "conversation list shown\n\(app.debugDescription)")
        famille.tap()
        let header = app.buttons["conversation.header"]
        XCTAssertTrue(header.waitForExistence(timeout: 10))
        XCTAssertTrue(waitFor(header, label: "Famille", timeout: 5), "group opened, header: \(header.label)")
        attach("1-group-open")

        // The notification for the direct with Léa is tapped.
        Thread.sleep(forTimeInterval: Self.tapDelay + 3)
        attach("2-after-notification-tap")
        let shownAfterTap = header.label
        XCTContext.runActivity(named: "header after the tap: \(shownAfterTap)") { _ in }
        XCTAssertEqual(shownAfterTap, "Léa", "the tapped conversation must be on screen")

        // Send from whatever the screen shows.
        let text = "switch \(Int(Date().timeIntervalSince1970) % 100_000)"
        let composer = app.descendants(matching: .any).matching(identifier: "composer.field").firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 5))
        composer.tap()
        composer.typeText(text)
        app.buttons["composer.send"].tap()
        let bubble = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'bubble-' AND label CONTAINS %@", text)).firstMatch
        let bubbleOnScreen = bubble.waitForExistence(timeout: 5)
        attach("3-after-send")
        XCTAssertTrue(bubbleOnScreen, "the sent message must show on the screen it was sent from (\(shownAfterTap))")

        // Back to the list: which conversation got the message?
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "the message is in some conversation\n\(app.debugDescription)")
        attach("4-list-after-send")
        let receivedBy = row.label.hasPrefix("Famille") ? "Famille" : row.label.hasPrefix("Léa") ? "Léa" : row.label
        XCTContext.runActivity(named: "message queued in: \(receivedBy) (row: \(row.label))") { _ in }
        XCTAssertEqual(receivedBy, shownAfterTap, "sent from the screen showing \(shownAfterTap), queued in \(receivedBy)")
    }

    private func waitFor(_ element: XCUIElement, label: String, timeout: TimeInterval) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: element)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    private func attach(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = ProcessInfo.processInfo.environment["BIJE_SHOT_DIR"] {
            try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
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
