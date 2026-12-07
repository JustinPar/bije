import XCTest

/// The GIF picker (#13) on the test data (no server): « GIF » in the « + » menu, the KLIPY field and logo,
/// the errors, and a GIF touched leaves at once with the reply under way, the draft kept.
final class GifPickerTests: XCTestCase {
    private var app: XCUIApplication!

    func testSearchErrorsAndSendKeepingTheDraft() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-BijeUITestFixtures", "-BijeUITestGifs"]
        app.launch()
        for label in ["Autoriser", "Allow", "Ne pas autoriser", "Don't Allow"] where app.buttons[label].waitForExistence(timeout: 2) {
            app.buttons[label].tap()
            break
        }
        let famille = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Famille'")).firstMatch
        require(famille, "conversation list").tap()

        // Reply to the newest message from Tom, then type a draft.
        let bubble = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'bubble-sent'")).firstMatch
        require(bubble, "a bubble").press(forDuration: 0.8)
        app.buttons.matching(identifier: "messageMenu.action").matching(NSPredicate(format: "label == 'Répondre'")).firstMatch.tap()
        require(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Réponse à'")).firstMatch, "reply bar")
        let field = app.descendants(matching: .any).matching(identifier: "composer.field").firstMatch
        field.tap()
        field.typeText("Bonjour")

        app.buttons["composer.photo"].tap()
        require(app.buttons["GIF"], "« GIF » in the « + » menu").tap()
        let search = require(app.textFields["gif.search"], "the picker's field")
        XCTAssertEqual(search.placeholderValue, "Rechercher sur KLIPY")
        XCTAssertEqual(require(app.images["gif.attribution"], "the KLIPY logo").label, "Propulsé par KLIPY")
        require(app.buttons["gif.cell.trend-1"], "the trends")

        search.tap()
        search.typeText("panne")
        XCTAssertEqual(require(app.staticTexts["gif.message"], "error").label, "Recherche de GIF indisponible pour le moment")
        search.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 5) + "zzz")
        let empty = app.staticTexts.matching(NSPredicate(format: "identifier == 'gif.message' AND label == 'Aucun GIF trouvé'")).firstMatch
        require(empty, "no result")
        search.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 3) + "chat")
        require(app.buttons["gif.cell.chat-1"], "the search's result").tap()

        XCTAssertTrue(app.textFields["gif.search"].waitForNonExistence(timeout: 5), "the sheet closed")
        XCTAssertEqual(field.value as? String, "Bonjour", "the draft stays")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Réponse à'")).firstMatch.exists,
                       "the reply went with the GIF")
        let gif = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'bubble-' AND label CONTAINS ': GIF'")).firstMatch
        require(gif, "the GIF's bubble, waiting (no server)")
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
