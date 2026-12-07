import XCTest

/// A notification tap opens its conversation on its message, which flashes (#50). Fixtures (no
/// server): the direct with Léa is open; the notification is for « Qui vient samedi ? » (m1), the
/// oldest message of « Famille », above its « non lus » bar.
final class NotificationOpensMessageTests: XCTestCase {
    private var app: XCUIApplication!
    /// Counted by the app from the moment a conversation is open.
    private static let tapDelay: TimeInterval = 2

    func testTheNotifiedMessageIsShownAndFlashes() throws {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments = ["-BijeUITestFixtures",
                               "-BijeUITestNotificationTap", "famille",
                               "-BijeUITestNotificationMessage", "m1",
                               "-BijeUITestNotificationDelay", "\(Self.tapDelay)"]
        app.launch()
        dismissNotificationPermissionAlert()

        let lea = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Léa'")).firstMatch
        XCTAssertTrue(lea.waitForExistence(timeout: 10), "conversation list shown")
        lea.tap()
        let header = app.buttons["conversation.header"]
        XCTAssertTrue(header.waitForExistence(timeout: 10))

        // The tap opens « Famille » on m1, flashing (VoiceOver hears « Message cité »).
        let flashing = app.descendants(matching: .any)
            .matching(NSPredicate(format: "value == 'Message cité' AND label CONTAINS 'Qui vient samedi'")).firstMatch
        XCTAssertTrue(flashing.waitForExistence(timeout: Self.tapDelay + 5), "the notified message flashes\n\(app.debugDescription)")
        attach("notification-opens-message")
        XCTAssertEqual(header.label, "Famille")
        XCTAssertTrue(flashing.isHittable, "on screen")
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
