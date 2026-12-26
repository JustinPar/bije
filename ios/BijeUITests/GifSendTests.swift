import XCTest

/// MANUAL, LOCAL ONLY (#13). Register → new group with ia → « + » → « GIF » → the first trend → the GIF is
/// acknowledged by the server. Needs the server on this Mac with the fake Klipy (ios/README.md), then
///   TEST_RUNNER_BIJE_UITEST_INVITE=<link or code> xcodebuild test … -only-testing:BijeUITests/GifSendTests
/// Without the variable the test is skipped.
final class GifSendTests: XCTestCase {
    private var app: XCUIApplication!

    func testPickAndSendAgainstTheFakeKlipy() throws {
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
        type("Gif\(suffix)", into: app.textFields["onboarding.name"])
        type("correct horse", into: app.secureTextFields["onboarding.password"])
        // « J'accepte les conditions d'utilisation » (#3): « Créer le compte » waits for it.
        let terms = app.switches["onboarding.terms"]
        for _ in 0..<3 where !(terms.exists && terms.isHittable) { app.swipeUp() }
        XCTAssertTrue(terms.waitForExistence(timeout: 5), "terms checkbox shown")
        if terms.value as? String != "1" { terms.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap() }
        XCTAssertEqual(terms.value as? String, "1", "terms accepted")
        app.buttons["onboarding.submit"].tap()
        let newConversation = require(app.buttons["list.new"], "registered", timeout: 15)
        for label in ["Plus tard", "Not Now"] where app.buttons[label].waitForExistence(timeout: 3) {
            app.buttons[label].tap()
            break
        }
        newConversation.tap()
        let groupKind = app.buttons["Groupe"]
        if !groupKind.waitForExistence(timeout: 3) { newConversation.tap() }
        require(groupKind, "new conversation sheet").tap()
        type("Gif \(suffix)", into: require(app.textFields["new.title"], "group title field"))
        require(app.buttons["new.user.ia"], "directory loaded").tap()
        app.buttons["new.create"].tap()

        require(app.descendants(matching: .any).matching(identifier: "composer.field").firstMatch, "conversation", timeout: 15)
        app.buttons["composer.photo"].tap()
        require(app.buttons["GIF"], "« GIF » in the menu").tap()
        require(app.buttons["gif.cell.chat-qui-danse-7Hx2"], "the fake Klipy's trends", timeout: 15).tap()
        let sent = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'bubble-sent' AND label CONTAINS ': GIF'")).firstMatch
        require(sent, "the GIF acknowledged by the server", timeout: 20)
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
