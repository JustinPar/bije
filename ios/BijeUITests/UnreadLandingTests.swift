import XCTest

/// Opening a conversation with unread messages lands on the « n messages non lus » bar, not at the
/// bottom (`-BijeUITestBacklog`: « Famille » has 32 unread messages from others). Screenshots go to
/// `BIJE_SHOT_DIR` when set.
final class UnreadLandingTests: XCTestCase {
    private var app: XCUIApplication!

    func testOpensOnTheFirstUnreadMessage() throws {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments = ["-BijeUITestFixtures", "-BijeUITestBacklog"]
        app.launch()
        dismissNotificationPermissionAlert()
        let famille = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Famille'")).firstMatch
        XCTAssertTrue(famille.waitForExistence(timeout: 10), "conversation list shown")
        let header = app.buttons["conversation.header"]
        for _ in 0..<3 where !header.exists {
            famille.tap()
            _ = header.waitForExistence(timeout: 3)
        }

        let bar = app.descendants(matching: .any)["conversation.unreadSeparator"]
        XCTAssertTrue(bar.waitForExistence(timeout: 5), "the unread bar is loaded")
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(bar.isHittable, "the screen opened on the unread bar")
        let newest = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS 'Backlog 30' AND identifier BEGINSWITH 'bubble-'")).firstMatch
        XCTAssertFalse(newest.exists && newest.isHittable, "the newest message is below, off screen")
        let jump = app.descendants(matching: .any)["conversation.jumpToLatest"]
        XCTAssertTrue(jump.waitForExistence(timeout: 3), "« ↓ » offered to go to the newest")
        XCTAssertTrue(jump.label.contains("32"), "with the unread count: \(jump.label)")
        attach("unread-landing")

        jump.tap()
        XCTAssertTrue(newest.waitForExistence(timeout: 5) && newest.isHittable, "« ↓ » goes to the newest")
    }

    // MARK: Helpers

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
