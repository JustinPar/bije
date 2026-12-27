import XCTest

/// MANUAL, LOCAL ONLY (#93). Sign in as a user who received a photo, save it from the message menu
/// then from the photo viewer: each time « Photo enregistrée » shows. The menu goes first: once the photo
/// is saved on the device, the menu no longer offers it (the viewer does, spec
/// 2026-10-20-media-links-files-design.md). Needs the server on this Mac,
/// a user whose newest conversation holds a photo, and Photos access granted beforehand
/// (`xcrun simctl privacy booted grant photos-add com.riento.bije`), then:
///   TEST_RUNNER_BIJE_UITEST_USER=<name> TEST_RUNNER_BIJE_UITEST_PASSWORD=<password> xcodebuild test …
///     -only-testing:BijeUITests/SavePhotoTests
/// Without the variables the test is skipped.
final class SavePhotoTests: XCTestCase {
    private var app: XCUIApplication!

    func testSaveFromTheMenuAndTheViewer() throws {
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
        let conversation = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Pixb'")).firstMatch
        require(conversation, "the conversation with the photo").tap()

        // The message menu (the photo is not saved on this device yet: `-BijeResetState` forgot it). A tap during
        // the list's first load can be lost: tap again.
        let photo = app.buttons["Photo, toucher pour agrandir"]
        if !photo.waitForExistence(timeout: 5), conversation.exists { conversation.tap() }
        require(photo, "photo bubble", timeout: 15)
        photo.press(forDuration: 0.8)
        let save = app.buttons.matching(identifier: "messageMenu.action")
            .matching(NSPredicate(format: "label == 'Enregistrer la photo'")).firstMatch
        require(save, "« Enregistrer la photo » in the menu").tap()
        let banner = app.descendants(matching: .any)["photoSaved.banner"]
        require(banner, "saved from the menu", timeout: 10)
        XCTAssertTrue(banner.waitForNonExistence(timeout: 5), "the banner goes")

        // The viewer's button stays: saving again is allowed.
        photo.tap()
        require(app.buttons["photoViewer.save"], "save button in the viewer")
        shot("viewer")
        app.buttons["photoViewer.save"].tap()
        require(app.descendants(matching: .any)["photoSaved.banner"], "saved from the viewer", timeout: 10)
        app.buttons["photoViewer.close"].tap()
    }

    /// Screenshots go to `BIJE_SHOT_DIR` when set.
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
