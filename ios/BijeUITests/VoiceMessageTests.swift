import XCTest

/// Voice messages (#14) on `PreviewData` fixtures (no server, no microphone): the microphone stands
/// where « Envoyer » is while the field is empty. The bubbles are tested with `-BijeUITestVoice`.
final class VoiceMessageTests: XCTestCase {
    private var app: XCUIApplication!

    func testMicrophoneGivesWayToSend() throws {
        app = XCUIApplication()
        app.launchArguments = ["-BijeUITestFixtures"]
        app.launch()
        dismissNotificationPermissionAlert()
        let famille = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Famille'")).firstMatch
        XCTAssertTrue(famille.waitForExistence(timeout: 10), "conversation list shown")
        famille.tap()

        let mic = app.buttons["composer.mic"]
        XCTAssertTrue(mic.waitForExistence(timeout: 10), "microphone while the field is empty")
        XCTAssertEqual(mic.label, "Enregistrer un vocal")
        XCTAssertFalse(app.buttons["composer.send"].exists)
        // The text field itself: the first element of that identifier is a wrapper that cannot take typing.
        let field = app.textFields["composer.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "keyboard shown")
        field.typeText("Salut")
        XCTAssertTrue(app.buttons["composer.send"].waitForExistence(timeout: 5), "« Envoyer » once there is text")
        XCTAssertFalse(mic.exists)
        attach("voice-composer")
    }

    func testBubblesShowTranscriptsAndTheListThePreview() throws {
        app = XCUIApplication()
        app.launchArguments = ["-BijeUITestFixtures", "-BijeUITestVoice"]
        app.launch()
        dismissNotificationPermissionAlert()
        let famille = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Famille'")).firstMatch
        XCTAssertTrue(famille.waitForExistence(timeout: 10), "conversation list shown")
        XCTAssertTrue(famille.label.contains("🎤 Message vocal (0:03)"), "list preview: \(famille.label)")
        famille.tap()

        func bubble(_ text: String) -> XCUIElement {
            app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        }
        XCTAssertTrue(bubble("Message vocal, 0:42. Transcription : On se retrouve à 19h devant le cinéma.")
            .waitForExistence(timeout: 10))
        XCTAssertTrue(bubble("Message vocal, 1:35. Résumé : Tom apporte le gâteau et arrive vers midi.").exists)
        XCTAssertTrue(bubble("Message vocal, 0:03. Transcription indisponible").exists)
        attach("voice-bubbles")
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

    /// The fixture session asks for notification permission on its first foreground.
    private func dismissNotificationPermissionAlert() {
        let alert = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        guard alert.waitForExistence(timeout: 3) else { return }
        for label in ["Autoriser", "Allow"] where alert.buttons[label].exists {
            alert.buttons[label].tap()
            return
        }
    }
}
