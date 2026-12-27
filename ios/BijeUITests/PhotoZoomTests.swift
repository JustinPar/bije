import XCTest

/// MANUAL, LOCAL ONLY (#151). Sign in as a user whose newest conversation holds a wide photo, then in
/// the viewer: a double tap near the left edge zooms there (not on the center) and the zoom stays, the
/// zoomed photo pans, a pinch stays zoomed once released, a double tap goes back to ×1 and a swipe down
/// still closes. Needs the server on this Mac, then:
///   TEST_RUNNER_BIJE_UITEST_USER=<name> TEST_RUNNER_BIJE_UITEST_PASSWORD=<password> xcodebuild test …
///     -only-testing:BijeUITests/PhotoZoomTests
/// `TEST_RUNNER_BIJE_UITEST_PEER`: the conversation's name (default « Capteur »). Without the user
/// variables the test is skipped. Screenshots go to `BIJE_SHOT_DIR` when set.
final class PhotoZoomTests: XCTestCase {
    private var app: XCUIApplication!

    func testZoomFollowsTheFingersAndStays() throws {
        let env = ProcessInfo.processInfo.environment
        guard let user = env["BIJE_UITEST_USER"], let password = env["BIJE_UITEST_PASSWORD"] else {
            throw XCTSkip("Set TEST_RUNNER_BIJE_UITEST_USER and TEST_RUNNER_BIJE_UITEST_PASSWORD.")
        }
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-BijeResetState"]
        app.launch()

        require(app.buttons["onboarding.switch"], "onboarding shown").tap()
        type(UITestServer.address, into: app.textFields["onboarding.server"])
        type(user, into: app.textFields["onboarding.name"])
        type(password, into: app.secureTextFields["onboarding.password"])
        app.buttons["onboarding.submit"].tap()
        require(app.buttons["list.new"], "signed in", timeout: 15)
        // An account made before #3 (or by an older app) is asked to accept the terms once.
        if app.buttons["terms.accept"].waitForExistence(timeout: 5) { app.buttons["terms.accept"].tap() }
        for label in ["Plus tard", "Not Now"] where app.buttons[label].waitForExistence(timeout: 2) {
            app.buttons[label].tap()
        }
        let conversation = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", env["BIJE_UITEST_PEER"] ?? "Capteur")).firstMatch
        require(conversation, "the conversation with the photo")
        // A tap during the list's first load can be lost: tap again.
        let bubble = app.buttons["Photo, toucher pour agrandir"]
        for _ in 0..<4 where !bubble.exists && conversation.exists {
            conversation.tap()
            _ = bubble.waitForExistence(timeout: 4)
        }
        require(bubble, "photo bubble", timeout: 15).tap()

        let photo = require(app.descendants(matching: .any)["photoViewer.photo"], "photo in the viewer")
        sleep(2) // the full photo loads, the zoomed view takes its size
        let width = app.windows.firstMatch.frame.width
        shot("zoom-1x")
        XCTAssertEqual(photo.frame.width, width, accuracy: 2, "×1: the photo fits the width")

        // Double tap near the left edge: zoomed there, and still zoomed a moment later.
        photo.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.25)).doubleTap()
        sleep(2)
        shot("zoom-doubletap-left")
        XCTAssertGreaterThan(photo.frame.width, width * 2, "zoomed in")
        XCTAssertGreaterThan(photo.frame.minX, -width * 0.5, "the left of the photo is shown, not its center")

        // One finger pans the zoomed photo.
        let before = photo.frame.minX
        app.windows.firstMatch.swipeLeft()
        sleep(1)
        XCTAssertLessThan(photo.frame.minX, before - 20, "the zoomed photo pans")
        shot("zoom-panned")

        // Double tap: back to ×1.
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).doubleTap()
        sleep(1)
        XCTAssertEqual(photo.frame.width, width, accuracy: 2, "back to ×1")

        // A pinch stays once the fingers lift.
        photo.pinch(withScale: 2.5, velocity: 1)
        sleep(1)
        XCTAssertGreaterThan(photo.frame.width, width * 1.5, "the pinch zoom stays")
        shot("zoom-pinched")
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).doubleTap()
        sleep(1)

        // Swipe down at ×1 closes.
        let close = app.buttons["photoViewer.close"]
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
            .press(forDuration: 0.05, thenDragTo: app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)))
        XCTAssertTrue(close.waitForNonExistence(timeout: 3), "a swipe down closes the viewer")
    }

    private func shot(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["BIJE_SHOT_DIR"] else { return }
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
    }

    @discardableResult
    private func require(_ element: XCUIElement, _ what: String, timeout: TimeInterval = 10,
                         file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        if !element.waitForExistence(timeout: timeout) {
            XCTFail("\(what): not found\n\(app.debugDescription)", file: file, line: line)
        }
        return element
    }

    private func type(_ text: String, into element: XCUIElement) {
        element.tap()
        element.typeText(text)
    }
}
