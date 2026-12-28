import XCTest

/// The App Store screenshots of the iPhone app (docs/app-store/README.md, section 6), on fixtures (no server), in
/// French (the workflow puts the simulator in light mode). `-BijeUITestAppStore`: never offline, every photo shows a
/// drawn picture. Each screenshot is the whole screen, attached to the result and written as `<name>.png` to
/// `BIJE_APPSTORE_SHOT_DIR` when set (`TEST_RUNNER_BIJE_APPSTORE_SHOT_DIR`). One test per screenshot, run in the order of their names:
/// `.github/workflows/ios-screenshots.yml` runs them on a « Pro Max » simulator with a clean status bar.
final class AppStoreScreenshotTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .portrait
    }

    override func tearDown() {
        app?.terminate()
    }

    /// The list: « Famille », the direct conversation with Léa, a Bijou's discussion, « Copains du lycée ».
    func test01Conversations() {
        launch(["-BijeUITestBijoux", "-BijeUITestKing"])
        XCTAssertTrue(famille.waitForExistence(timeout: 10), "conversation list shown")
        capture("01-conversations")
    }

    /// « Famille »: Léa's yellow bubbles and her crown, six emojis under Tom's « Et des jeux », Tom's photo.
    func test02Famille() {
        launch(["-BijeUITestPhoto", "-BijeUITestManyReactions", "-BijeUITestStyled", "-BijeUITestKing"])
        openFamille()
        XCTAssertTrue(app.buttons["Photo, toucher pour agrandir"].waitForExistence(timeout: 10), "Tom's photo")
        capture("02-famille")
    }

    /// Not for the App Store: the terms sheet shown at first launch (`-BijeUITestTermsPending`), to check its design.
    func test99TermsSheetPreview() {
        launch(["-BijeUITestTermsPending"])
        XCTAssertTrue(app.buttons["terms.accept"].waitForExistence(timeout: 10), "terms sheet shown")
        capture("preview-terms")
    }

    /// The long press on ia's summary: the reaction bar and the actions.
    func test03MessageMenu() {
        launch(["-BijeUITestManyReactions", "-BijeUITestStyled", "-BijeUITestKing"])
        openFamille()
        let bubble = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS 'Pour samedi' AND identifier BEGINSWITH 'bubble-'")).firstMatch
        XCTAssertTrue(bubble.waitForExistence(timeout: 10), "ia's message shown")
        bubble.press(forDuration: 0.8)
        XCTAssertTrue(app.buttons["messageMenu.more"].waitForExistence(timeout: 5), "the menu is open")
        capture("03-menu")
    }

    /// Voice messages: Léa's transcribed, Tom's long one summarised.
    func test04Voice() {
        launch(["-BijeUITestVoice", "-BijeUITestStyled"])
        openFamille()
        let transcript = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS 'On se retrouve à 19h devant le cinéma.'")).firstMatch
        XCTAssertTrue(transcript.waitForExistence(timeout: 10), "Léa's transcribed voice message")
        capture("04-vocal")
    }

    /// The Bijoux: « Bière » tomorrow, « Les 30 ans de Rob » on Saturday.
    func test05Bijoux() {
        launch(["-BijeUITestBijoux", "-BijeUITestSection", "bijoux"])
        let beer = app.buttons["bijoux.row.beer"]
        if !beer.waitForExistence(timeout: 10) { app.tabBars.buttons["Bijoux"].tap() }
        XCTAssertTrue(beer.waitForExistence(timeout: 5), "« Bière » listed")
        XCTAssertTrue(app.buttons["bijoux.row.rob"].exists, "« Les 30 ans de Rob » listed")
        capture("05-bijoux")
    }

    /// « Mes stats » (Réglages): what I received and gave, my fans, my star message. The settings themselves if the
    /// entry is missing.
    func test06Stats() {
        launch(["-BijeUITestKing", "-BijeUITestStats", "-BijeUITestSection", "settings"])
        let link = app.buttons["settings.myStats"]
        if !link.waitForExistence(timeout: 10) { app.tabBars.buttons["Réglages"].tap() }
        guard link.waitForExistence(timeout: 5) else {
            XCTFail("« Mes stats » in Réglages")
            capture("06-reglages")
            return
        }
        link.tap()
        XCTAssertTrue(app.staticTexts["myStats.received"].waitForExistence(timeout: 5), "my numbers shown")
        capture("06-stats")
    }

    // MARK: Helpers

    private var famille: XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Famille'")).firstMatch
    }

    private func launch(_ extra: [String]) {
        app = XCUIApplication()
        app.launchArguments = ["-BijeUITestFixtures", "-BijeUITestAppStore",
                               "-AppleLanguages", "(fr)", "-AppleLocale", "fr_FR"] + extra
        app.launch()
        dismissNotificationPermissionAlert()
    }

    private func openFamille() {
        XCTAssertTrue(famille.waitForExistence(timeout: 10), "conversation list shown")
        // A tap right after launch can be lost: tap again until the conversation is open.
        let header = app.buttons["conversation.header"]
        for _ in 0..<3 where !header.exists {
            famille.tap()
            _ = header.waitForExistence(timeout: 3)
        }
        XCTAssertTrue(header.exists, "conversation opened")
    }

    /// Once the screen is still (no spinner, animations over), the whole screen, status bar included.
    private func capture(_ name: String) {
        let spinner = app.activityIndicators.firstMatch
        let deadline = Date().addingTimeInterval(5)
        while spinner.exists && Date() < deadline { Thread.sleep(forTimeInterval: 0.25) }
        Thread.sleep(forTimeInterval: 1.5)
        let keyboardShown = app.keyboards.firstMatch.exists
        XCTAssertFalse(keyboardShown, "\(name): no keyboard")
        let offline = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Hors ligne'")).firstMatch.exists
        XCTAssertFalse(offline, "\(name): no offline banner")
        let testText = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Backlog'"))
            .firstMatch.exists
        XCTAssertFalse(testText, "\(name): no test text")

        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot, quality: .original)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        guard let dir = ProcessInfo.processInfo.environment["BIJE_APPSTORE_SHOT_DIR"], !dir.isEmpty else { return }
        let folder = URL(fileURLWithPath: dir, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try shot.pngRepresentation.write(to: folder.appendingPathComponent("\(name).png"), options: .atomic)
        } catch {
            // The workflow then takes the attachment from the result bundle.
            print("AppStoreScreenshotTests: \(name).png not written to \(dir): \(error)")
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
