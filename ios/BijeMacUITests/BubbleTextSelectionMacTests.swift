import XCTest

/// A bubble's text can be selected and copied on the Mac (#197), and its right click still opens
/// the message menu. Drives the mouse and keyboard: run with the Mac left alone.
final class BubbleTextSelectionMacTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-BijeUITestFixtures"]
        app.launch()
        app.activate()
        let famille = app.outlines.staticTexts.matching(NSPredicate(format: "value BEGINSWITH 'Famille'")).firstMatch
        XCTAssertTrue(famille.waitForExistence(timeout: 10), "conversation list shown")
        famille.click()
        XCTAssertTrue(app.buttons["conversation.header"].waitForExistence(timeout: 5), "conversation open")
    }

    override func tearDown() {
        app.terminate()
    }

    func testADoubleClickedWordIsCopiedWithCommandC() {
        let text = bubbleText("Qui vient samedi ?")
        NSPasteboard.general.clearContents()
        // On « vient »: a third of the way along the line.
        text.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.5)).doubleClick()
        app.typeKey("c", modifierFlags: .command)
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), "vient", "only the double-clicked word")
    }

    func testTheRightClickStillOpensTheMessageMenu() {
        bubbleText("Qui vient samedi ?").rightClick()
        XCTAssertTrue(app.menuItems["Répondre"].waitForExistence(timeout: 5), "the message menu")
        app.typeKey(.escape, modifierFlags: [])
    }

    private func bubbleText(_ body: String) -> XCUIElement {
        let text = app.staticTexts.matching(NSPredicate(format: "value == %@ OR label == %@", body, body)).firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 5), "« \(body) » shown")
        return text
    }
}
