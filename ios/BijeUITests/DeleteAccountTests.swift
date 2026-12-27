import XCTest

/// Réglages: the « Confidentialité » and « Assistance » links (#88) and « Supprimer mon compte » (#86).
/// The first test runs on the test data; the second needs a real server, like `SmokeTests`
/// (TEST_RUNNER_BIJE_UITEST_INVITE, see ios/README.md), and is skipped without it.
final class DeleteAccountTests: XCTestCase {
    private var app: XCUIApplication!

    func testSettingsOfferHelpAndAGuardedDeletion() throws {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments = ["-BijeUITestFixtures"]
        app.launch()
        dismissNotificationPermissionAlert()
        let settings = app.buttons["Réglages"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10), "conversation list shown")
        settings.tap()

        XCTAssertTrue(app.buttons["settings.messageStyle"].waitForExistence(timeout: 5), "settings shown")
        let delete = app.buttons["settings.deleteAccount"]
        for _ in 0..<6 where !(delete.exists && delete.isHittable) { app.swipeUp() }
        // A SwiftUI `Link` is exposed as a link or a button depending on the system.
        XCTAssertTrue(app.descendants(matching: .any)["settings.privacy"].exists, "« Confidentialité »")
        XCTAssertTrue(app.descendants(matching: .any)["settings.support"].exists, "« Assistance »")
        XCTAssertTrue(delete.isHittable, "« Supprimer mon compte »")
        delete.tap()

        let password = app.secureTextFields["deleteAccount.password"]
        XCTAssertTrue(password.waitForExistence(timeout: 5), "the deletion asks for the password")
        XCTAssertFalse(app.buttons["deleteAccount.submit"].isEnabled, "nothing to send without the password")
        app.buttons["Annuler"].tap()
        XCTAssertFalse(password.waitForExistence(timeout: 2), "« Annuler » closes it")
    }

    func testDeletingTheAccountGoesBackToOnboarding() throws {
        guard let invite = ProcessInfo.processInfo.environment["BIJE_UITEST_INVITE"], !invite.isEmpty else {
            throw XCTSkip("Set TEST_RUNNER_BIJE_UITEST_INVITE to a fresh invite (see ios/README.md).")
        }
        continueAfterFailure = false
        let suffix = String(Int(Date().timeIntervalSince1970) % 1_000_000)
        app = XCUIApplication()
        app.launchArguments = ["-BijeResetState"]
        app.launch()
        type(UITestServer.address, into: require(app.textFields["onboarding.server"], "onboarding shown"))
        type(invite, into: app.textFields["onboarding.invite"])
        type("Delete\(suffix)", into: app.textFields["onboarding.name"])
        type("correct horse", into: app.secureTextFields["onboarding.password"])
        // « J'accepte les conditions d'utilisation » (#3): « Créer le compte » waits for it.
        let terms = app.switches["onboarding.terms"]
        for _ in 0..<3 where !(terms.exists && terms.isHittable) { app.swipeUp() }
        XCTAssertTrue(terms.waitForExistence(timeout: 5), "terms checkbox shown")
        if terms.value as? String != "1" { terms.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap() }
        XCTAssertEqual(terms.value as? String, "1", "terms accepted")
        app.buttons["onboarding.submit"].tap()
        require(app.buttons["list.new"], "registered", timeout: 15)
        dismissSavePasswordSheet()

        let settings = app.buttons["Réglages"]
        for _ in 0..<3 where !app.buttons["settings.messageStyle"].exists {
            settings.tap()
            _ = app.buttons["settings.messageStyle"].waitForExistence(timeout: 3)
        }
        let delete = app.buttons["settings.deleteAccount"]
        for _ in 0..<6 where !(delete.exists && delete.isHittable) { app.swipeUp() }
        delete.tap()

        let password = require(app.secureTextFields["deleteAccount.password"], "deletion sheet")
        type("wrong password", into: password)
        app.buttons["deleteAccount.submit"].tap()
        require(confirmButton, "confirmation").tap()
        require(app.staticTexts["Mot de passe incorrect."], "a wrong password is refused, the session stays")

        password.tap()
        password.press(forDuration: 1)
        if app.menuItems["Tout sélectionner"].waitForExistence(timeout: 2) { app.menuItems["Tout sélectionner"].tap() }
        else if app.menuItems["Select All"].waitForExistence(timeout: 1) { app.menuItems["Select All"].tap() }
        password.typeText(XCUIKeyboardKey.delete.rawValue)
        password.typeText("correct horse")
        app.buttons["deleteAccount.submit"].tap()
        require(confirmButton, "confirmation").tap()
        require(app.textFields["onboarding.invite"], "back to onboarding", timeout: 15)
    }

    // MARK: Helpers

    /// The confirmation dialog's button, not the sheet's own (same label).
    private var confirmButton: XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == 'Supprimer définitivement' AND identifier != 'deleteAccount.submit'")).firstMatch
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

    private func dismissSavePasswordSheet() {
        for label in ["Plus tard", "Not Now"] {
            let button = app.buttons[label]
            if button.waitForExistence(timeout: 3) {
                button.tap()
                return
            }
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
