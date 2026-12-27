import XCTest

/// MANUAL, LOCAL ONLY (#93). Against the local server, signed in as a user whose newest conversation
/// holds a photo: « Enregistrer la photo… » saves it through the save panel into `BIJE_UITEST_SAVE_DIR`,
/// and the photo dragged onto a Finder window showing `BIJE_UITEST_DROP_DIR` lands there. The test
/// only drives the app; the shell checks the files. Drives the Mac's mouse and keyboard:
///   TEST_RUNNER_BIJE_UITEST_USER=<name> TEST_RUNNER_BIJE_UITEST_PASSWORD=<password> \
///   TEST_RUNNER_BIJE_UITEST_SAVE_DIR=/tmp/a TEST_RUNNER_BIJE_UITEST_DROP_DIR=/tmp/b \
///   xcodebuild test -scheme BijeMac -destination 'platform=macOS' -only-testing:BijeMacUITests/SavePhotoMacTests
/// (open a Finder window on the drop folder first). Without the variables the test is skipped.
final class SavePhotoMacTests: XCTestCase {
    private var app: XCUIApplication!

    func testSavePanelAndDragOut() throws {
        let env = ProcessInfo.processInfo.environment
        guard let user = env["BIJE_UITEST_USER"], let password = env["BIJE_UITEST_PASSWORD"],
              let saveDir = env["BIJE_UITEST_SAVE_DIR"], let dropDir = env["BIJE_UITEST_DROP_DIR"] else {
            throw XCTSkip("Set the TEST_RUNNER_BIJE_UITEST_* variables.")
        }
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-BijeResetState"]
        app.launch()
        app.activate()

        require(app.buttons["onboarding.switch"], "onboarding shown").click()
        // No server is built in (#5): the server on this Mac unless TEST_RUNNER_BIJE_UITEST_SERVER names another.
        app.textFields["onboarding.server"].click()
        app.typeText(env["BIJE_UITEST_SERVER"] ?? "http://localhost:8080")
        app.textFields["onboarding.name"].click()
        app.typeText(user)
        app.secureTextFields["onboarding.password"].click()
        app.typeText(password)
        app.buttons["onboarding.submit"].click()
        // An account made before #3 (or by an older app) is asked to accept the terms once.
        if app.buttons["terms.accept"].waitForExistence(timeout: 8) { app.buttons["terms.accept"].click() }
        let conversation = app.staticTexts
            .matching(NSPredicate(format: "value BEGINSWITH 'Pixb'")).firstMatch
        require(conversation, "signed in, conversation listed", timeout: 15).click()

        // Right click, « Enregistrer la photo… », then the save panel, pointed at the folder.
        let bubble = require(app.buttons["bubble-sent"], "photo bubble", timeout: 15)
        if app.buttons["photoViewer.close"].exists { app.buttons["photoViewer.close"].click() }
        sleep(2) // the photo loads
        let onPhoto = bubble.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
        onPhoto.rightClick()
        require(app.menuItems["Enregistrer la photo…"], "menu item").click()
        requirePanel()
        app.typeKey("g", modifierFlags: [.command, .shift])
        sleep(1)
        app.typeText(saveDir + "\n")
        sleep(1)
        app.typeKey(.return, modifierFlags: [])
        sleep(2)

        // Drag the photo onto the Finder window of the drop folder.
        let finder = XCUIApplication(bundleIdentifier: "com.apple.finder")
        let window = finder.windows[(dropDir as NSString).lastPathComponent]
        require(window, "Finder window on the drop folder")
        onPhoto.press(forDuration: 0.8, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)))
        sleep(3)

        // The viewer's button opens the panel too (cancelled: the file is already there).
        app.activate()
        onPhoto.click()
        // The first click after the Finder can only bring the window forward.
        if !app.buttons["photoViewer.save"].waitForExistence(timeout: 3) { onPhoto.click() }
        let save = require(app.buttons["photoViewer.save"], "viewer's save button")
        sleep(1)
        shot("mac-viewer")
        app.typeKey(.tab, modifierFlags: [])
        sleep(1)
        shot("mac-viewer-tab")
        save.hover()
        sleep(1)
        shot("mac-viewer-hover")
        save.click()
        requirePanel()
        app.typeKey(.escape, modifierFlags: [])
    }

    private func requirePanel() {
        require(app.windows["save-panel"], "save panel", timeout: 5)
    }

    /// Kept in the test result (the Mac's test runner cannot write outside its sandbox).
    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @discardableResult
    private func require(_ element: XCUIElement, _ what: String, timeout: TimeInterval = 10,
                         file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        if !element.waitForExistence(timeout: timeout) {
            XCTFail("\(what): not found\n\(app.debugDescription)", file: file, line: line)
        }
        return element
    }
}
