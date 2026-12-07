import XCTest

/// A group with many members (`-BijeUITestCrowd`): the header stays between the back button and the
/// screen's edge, its member list truncated (#64); a short one stays centred. Screenshots go to `BIJE_SHOT_DIR` when set.
final class HeaderWidthTests: XCTestCase {
    private var app: XCUIApplication!

    func testALongMemberListStaysInsideTheScreen() {
        let header = openFamille(["-BijeUITestCrowd"])
        attach("header-crowd")

        let screen = app.windows.firstMatch.frame
        let back = app.navigationBars.buttons.element(boundBy: 0).frame
        XCTAssertGreaterThanOrEqual(header.frame.minX, back.maxX, "clear of the back button")
        XCTAssertLessThanOrEqual(header.frame.maxX, screen.maxX, "inside the screen")
    }

    /// A short list keeps its own width: the header stays centred, as before #64.
    func testAShortMemberListStaysCentred() {
        let header = openFamille([])
        attach("header-short")
        let screen = app.windows.firstMatch.frame
        XCTAssertEqual(header.frame.midX, screen.midX, accuracy: 30, "centred")
    }

    private func openFamille(_ arguments: [String]) -> XCUIElement {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments = ["-BijeUITestFixtures"] + arguments
        app.launch()
        dismissNotificationPermissionAlert()
        let famille = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Famille'")).firstMatch
        XCTAssertTrue(famille.waitForExistence(timeout: 10))
        let header = app.buttons["conversation.header"]
        for _ in 0..<3 where !header.exists {
            famille.tap()
            _ = header.waitForExistence(timeout: 3)
        }
        XCTAssertTrue(header.waitForExistence(timeout: 5))
        return header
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
