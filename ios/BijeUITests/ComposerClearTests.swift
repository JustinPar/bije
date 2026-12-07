import XCTest

/// After a send, the composer must be empty, even when the keyboard still held an uncommitted
/// word (autocorrection or prediction pending on the last word, no trailing space). Runs on
/// `PreviewData` fixtures (Debug only); no server, so sends stay in the outbox.
final class ComposerClearTests: XCTestCase {
    private var app: XCUIApplication!

    func testComposerIsEmptyAfterEachSend() throws {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments = ["-BijeUITestFixtures"]
        app.launch()
        dismissNotificationPermissionAlert()

        let famille = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Famille'")).firstMatch
        XCTAssertTrue(famille.waitForExistence(timeout: 10), "conversation list shown")
        famille.tap()

        // The text field itself: the first element of that identifier is a wrapper that cannot take typing.
        let field = app.textFields["composer.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "keyboard shown")

        // Misspelled last words (autocorrection pending), plain words, short words.
        let messages = ["helo wrld", "Bonjour tu vas bien", "teh", "on se voit demian", "ok", "thanks alot"]
        let send = app.buttons["composer.send"]
        for (index, text) in messages.enumerated() {
            field.typeText(text)
            send.tap()
            // Give the keyboard time to commit anything it was holding.
            Thread.sleep(forTimeInterval: 1)
            let value = (field.value as? String) ?? ""
            let empty = value.isEmpty || value == "Message"
            attach("\(index)-after-send")
            XCTAssertTrue(empty, "composer must be empty after sending \"\(text)\", shows \"\(value)\"")
            XCTAssertTrue(app.buttons["composer.mic"].waitForExistence(timeout: 2),
                          "the microphone replaces « Envoyer » once the composer is empty (after \"\(text)\")")
            XCTAssertTrue(app.keyboards.firstMatch.exists, "the keyboard stays up after a send")
            // Clean up so the next round starts empty whatever happened.
            if !empty {
                field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: value.count + 2))
            }
        }
    }

    /// `typeText` bypasses the keyboard's autocorrection and predictions, so this variant taps
    /// the software keyboard's keys one by one, like a person: the last word is still an
    /// uncommitted autocorrection candidate when send is tapped.
    func testComposerIsEmptyAfterSendingWordsTypedOnTheKeyboard() throws {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments = ["-BijeUITestFixtures"]
        app.launch()
        dismissNotificationPermissionAlert()

        let famille = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Famille'")).firstMatch
        XCTAssertTrue(famille.waitForExistence(timeout: 10), "conversation list shown")
        famille.tap()
        let field = app.descendants(matching: .any).matching(identifier: "composer.field").firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        XCTAssertTrue(app.keys.firstMatch.waitForExistence(timeout: 5), "keyboard shown")
        // The test types on the on-screen keys and taps the predictive bar. A simulator with the Mac's
        // keyboard connected lays the keys out off screen (#177): nothing to tap, so it is skipped.
        guard app.keys.firstMatch.isHittable else {
            throw XCTSkip("on-screen keyboard hidden (hardware keyboard connected)")
        }

        let send = app.buttons["composer.send"]
        let labels = app.keys.allElementsBoundByIndex.map(\.label).joined(separator: "|")
        print("COMPOSER-KEYS: \(labels)")
        // (typed on the keys, suggestion to tap in the predictive bar before sending)
        let rounds: [(String, String?)] = [("bonjoir", nil), ("merci", nil), ("demian", nil),
                                           ("bonjo", "Bonjour"), ("sal", "Salut"), ("salut ca va", nil),
                                           ("tu viens", "viens"), ("heloo", nil)]
        for (index, (word, suggestion)) in rounds.enumerated() {
            for character in word {
                if character == " " {
                    let space = app.keys.matching(NSPredicate(format: "label IN {'space', 'espace', 'Espace'}"))
                        .firstMatch
                    if space.exists { space.tap() } else { field.typeText(" ") }
                    continue
                }
                // The keyboard starts shifted (keys labelled "B"), then lowercases ("b").
                let key = app.keys.matching(NSPredicate(format: "label ==[c] %@", String(character))).firstMatch
                if key.exists { key.tap() } else { XCTFail("no key \"\(character)\" on the keyboard") }
            }
            if let suggestion {
                let candidate = app.descendants(matching: .any)
                    .matching(NSPredicate(format: "label BEGINSWITH[c] %@ AND NOT (identifier == 'composer.field')",
                                          suggestion)).firstMatch
                if candidate.waitForExistence(timeout: 2) { candidate.tap() } else {
                    print("COMPOSER-NOSUGGESTION: \(suggestion)")
                }
            }
            attach("keys-\(index)-before-send")
            send.tap()
            Thread.sleep(forTimeInterval: 1)
            let value = (field.value as? String) ?? ""
            let empty = value.isEmpty || value == "Message"
            attach("keys-\(index)-after-send")
            XCTAssertTrue(empty, "composer must be empty after sending \"\(word)\", shows \"\(value)\"")
            XCTAssertTrue(app.buttons["composer.mic"].waitForExistence(timeout: 2),
                          "the microphone replaces « Envoyer » once the composer is empty (after \"\(word)\")")
            if !empty {
                field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: value.count + 2))
            }
        }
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
