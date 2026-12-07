import XCTest

/// The composer's « + » button: a menu, with the camera (photo or video) first when there is one, then the library
/// (photos and videos) and a file. `-BijeUITestCamera YES|NO` sets whether the camera is offered, whatever the simulator reports.
/// The iOS 27 simulator has a (grey) camera: the camera tests run on it and are skipped where it has none.
/// Runs on `PreviewData` fixtures (no server: a send stays in the outbox).
final class PhotoSourceTests: XCTestCase {
    private var app: XCUIApplication!

    func testWithoutACameraTheMenuOffersTheLibraryAndAFile() throws {
        continueAfterFailure = true
        openFamille(extraArguments: ["-BijeUITestCamera", "NO"])
        XCTAssertEqual(app.buttons["composer.photo"].label, "Joindre une photo, une vidéo ou un fichier")
        app.buttons["composer.photo"].tap()
        let library = app.buttons["Photos et vidéos"]
        XCTAssertTrue(library.waitForExistence(timeout: 5), "« Photos et vidéos » offered")
        XCTAssertTrue(app.buttons["Choisir un fichier"].exists, "« Choisir un fichier » offered")
        XCTAssertFalse(app.buttons["Appareil photo"].exists, "no camera choice without a camera")
        attach("menu-without-camera")
        library.tap()
        XCTAssertTrue(libraryShown(), "the library opens from the menu")
    }

    func testWithACameraTheButtonOffersBothSources() throws {
        continueAfterFailure = true
        openFamille(extraArguments: ["-BijeUITestCamera", "YES"])
        app.buttons["composer.photo"].tap()
        let camera = app.buttons["Appareil photo"]
        let library = app.buttons["Photos et vidéos"]
        XCTAssertTrue(camera.waitForExistence(timeout: 5), "« Appareil photo » offered")
        XCTAssertTrue(library.exists, "« Photos et vidéos » offered")
        XCTAssertTrue(app.buttons["Choisir un fichier"].exists, "« Choisir un fichier » offered")
        attach("menu")
        library.tap()
        XCTAssertTrue(libraryShown(), "the library opens from the menu")
        attach("library-from-menu")
    }

    /// Permission asked on first use (with the French usage text), then the system camera opens full
    /// screen; closing it sends nothing and keeps the draft. The simulator's camera never captures, so
    /// the capture itself (sent through the same `sendPhoto` as a library photo) is checked on device.
    func testTheCameraOpensOnceAllowedAndClosesWithoutSending() throws {
        continueAfterFailure = true
        XCUIApplication().resetAuthorizationStatus(for: .camera)
        openFamille()
        try XCTSkipUnless(openCameraFromMenu(), "this simulator reports no camera")
        try allowCamera(answer: "Autoriser")
        let shutter = app.buttons["PhotoCapture"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 10), "the camera is open")
        attach("camera")
        app.buttons["DismissButton"].tap()
        XCTAssertTrue(shutter.waitForNonExistence(timeout: 5), "the camera closed")
        let field = app.descendants(matching: .any)["composer.field"]
        XCTAssertEqual(field.value as? String, "Légende de la photo", "the draft is kept")
        let sent = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'bubble-' AND label CONTAINS 'Légende de la photo'")).firstMatch
        XCTAssertFalse(sent.exists, "nothing sent")
    }

    /// Refused once: the next « Appareil photo » explains how to allow it, with a way to Réglages.
    func testARefusedCameraExplainsHowToAllowIt() throws {
        continueAfterFailure = true
        XCUIApplication().resetAuthorizationStatus(for: .camera)
        openFamille()
        try XCTSkipUnless(openCameraFromMenu(), "this simulator reports no camera")
        try allowCamera(answer: "Ne pas autoriser")
        XCTAssertTrue(app.buttons["composer.photo"].waitForExistence(timeout: 5), "back on the conversation")
        XCTAssertTrue(openCameraFromMenu())
        let alert = app.alerts["Accès à l'appareil photo refusé"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5), "the refusal is explained")
        XCTAssertTrue(alert.buttons["Ouvrir les Réglages"].exists, "with a way to Réglages")
        attach("camera-denied")
        alert.buttons["Annuler"].tap()
    }

    // MARK: Helpers

    /// Types a draft, then chooses « Appareil photo » (false when the menu is not offered).
    private func openCameraFromMenu() -> Bool {
        let field = app.descendants(matching: .any)["composer.field"]
        if ((field.value as? String) ?? "").isEmpty || (field.value as? String) == "Message" {
            field.tap()
            field.typeText("Légende de la photo")
        }
        app.buttons["composer.photo"].tap()
        let camera = app.buttons["Appareil photo"]
        guard camera.waitForExistence(timeout: 5) else { return false }
        camera.tap()
        return true
    }

    /// The system prompt, with the usage text of `project.yml`.
    private func allowCamera(answer: String) throws {
        let alert = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 10), "permission asked on first use")
        XCTAssertTrue(alert.staticTexts["Bije utilise l'appareil photo pour envoyer des photos et des vidéos dans tes conversations."].exists,
                      "the French usage text")
        attach("camera-permission")
        alert.buttons[answer].tap()
    }

    /// The system photo picker runs out of process: its sheet shows as the « Photos » title or the
    /// cancel button, depending on the iOS version.
    private func libraryShown() -> Bool {
        let deadline = Date().addingTimeInterval(10)
        repeat {
            if app.navigationBars["Photos"].exists || app.staticTexts["Photos"].exists
                || app.buttons["Annuler"].exists || app.buttons["Cancel"].exists
                || app.buttons["Fermer"].exists || app.buttons["Close"].exists {
                return true
            }
            Thread.sleep(forTimeInterval: 0.5)
        } while Date() < deadline
        print(app.debugDescription)
        return false
    }

    private func openFamille(extraArguments: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = ["-BijeUITestFixtures"] + extraArguments
        app.launch()
        dismissNotificationPermissionAlert()
        let famille = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Famille'")).firstMatch
        XCTAssertTrue(famille.waitForExistence(timeout: 10), "conversation list shown")
        let header = app.buttons["conversation.header"]
        for _ in 0..<3 where !header.exists {
            famille.tap()
            _ = header.waitForExistence(timeout: 3)
        }
        XCTAssertTrue(header.exists, "conversation opened")
        XCTAssertTrue(app.buttons["composer.photo"].waitForExistence(timeout: 5), "« + » button shown")
    }

    private func attach(_ name: String) {
        let shot = app.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = ProcessInfo.processInfo.environment["BIJE_SHOT_DIR"] {
            try? shot.pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/photo-\(name).png"))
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
