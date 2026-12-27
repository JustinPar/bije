import XCTest

/// MANUAL, LOCAL ONLY. Register → create a group with ia → send → the message shows as sent.
/// Needs the server running on this Mac against the dedicated `bijsender_smoke` database and a fresh invite
/// (see ios/README.md), then (the TEST_RUNNER_ prefix passes the variable to this test process):
///   TEST_RUNNER_BIJE_UITEST_INVITE=<link or code> xcodebuild test -project ios/Bije.xcodeproj -scheme Bije \
///     -destination 'platform=iOS Simulator,name=iPhone 18 Pro' -only-testing:BijeUITests
/// Without the variable the test is skipped, so `xcodebuild test` stays green anywhere else.
final class SmokeTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
    }

    func testRegisterSendDisplay() throws {
        guard let invite = ProcessInfo.processInfo.environment["BIJE_UITEST_INVITE"], !invite.isEmpty else {
            throw XCTSkip("Set TEST_RUNNER_BIJE_UITEST_INVITE to a fresh invite (see ios/README.md).")
        }
        let suffix = String(Int(Date().timeIntervalSince1970) % 1_000_000)
        app = XCUIApplication()
        app.launchArguments = ["-BijeResetState"]
        app.launch()

        // Onboarding
        type(UITestServer.address, into: require(app.textFields["onboarding.server"], "onboarding shown"))
        type(invite, into: app.textFields["onboarding.invite"])
        type("Smoke\(suffix)", into: app.textFields["onboarding.name"])
        type("correct horse", into: app.secureTextFields["onboarding.password"])
        // « J'accepte les conditions d'utilisation » (#3): « Créer le compte » waits for it.
        let terms = app.switches["onboarding.terms"]
        for _ in 0..<3 where !(terms.exists && terms.isHittable) { app.swipeUp() }
        XCTAssertTrue(terms.waitForExistence(timeout: 5), "terms checkbox shown")
        if terms.value as? String != "1" { terms.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap() }
        XCTAssertEqual(terms.value as? String, "1", "terms accepted")
        app.buttons["onboarding.submit"].tap()

        // Conversation list; iOS may offer to save the password first.
        let newConversation = require(app.buttons["list.new"], "registered, conversation list shown", timeout: 15)
        dismissSavePasswordSheet()
        newConversation.tap()

        // New group with the bot (a tap during the password sheet's dismissal can be lost: tap again)
        let groupKind = app.buttons["Groupe"]
        if !groupKind.waitForExistence(timeout: 3) { newConversation.tap() }
        require(groupKind, "new conversation sheet shown").tap()
        type("Smoke \(suffix)", into: require(app.textFields["new.title"], "group title field"))
        require(app.buttons["new.user.ia"], "directory loaded from GET /users").tap()
        app.buttons["new.create"].tap()

        // Send and wait for the server acknowledgement
        let composer = require(app.descendants(matching: .any).matching(identifier: "composer.field").firstMatch,
                               "conversation opened", timeout: 15)
        let text = "bonjour smoke \(suffix)"
        type(text, into: composer)
        app.buttons["composer.send"].tap()
        let sent = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'bubble-sent' AND label CONTAINS %@", text))
            .firstMatch
        require(sent, "message displayed and acknowledged by the server", timeout: 15)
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

    /// « Enregistrer le mot de passe ? » (French simulator) or "Save Password?" (English).
    private func dismissSavePasswordSheet() {
        for label in ["Plus tard", "Not Now"] {
            let button = app.buttons[label]
            if button.waitForExistence(timeout: 3) {
                button.tap()
                return
            }
        }
    }
}
