import XCTest

/// The Mac's window on fixtures (no server): « Famille » (a group I administer) then the direct
/// conversation with Léa. They drive the Mac's mouse and keyboard: run them with the Mac left alone
/// (`xcodebuild test -scheme BijeMac -destination 'platform=macOS'`).
final class MacWindowTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-BijeUITestFixtures"]
        app.launch()
        app.activate()
        XCTAssertTrue(famille.waitForExistence(timeout: 10), "conversation list shown")
    }

    override func tearDown() {
        app.terminate()
    }

    // MARK: The side panel (#56)

    func testTheInfoPanelClosesWithTheNameTheCrossAndEscape() {
        open(famille)
        let header = app.buttons["conversation.header"]
        XCTAssertTrue(header.waitForExistence(timeout: 5))

        header.click()
        XCTAssertTrue(closeButton.waitForExistence(timeout: 5), "panel open")
        header.click()
        XCTAssertTrue(closeButton.waitForNonExistence(timeout: 5), "a second click on the name closes it")

        header.click()
        XCTAssertTrue(closeButton.waitForExistence(timeout: 5))
        closeButton.click()
        XCTAssertTrue(closeButton.waitForNonExistence(timeout: 5), "the cross closes it")

        header.click()
        XCTAssertTrue(closeButton.waitForExistence(timeout: 5))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(closeButton.waitForNonExistence(timeout: 5), "Escape closes it")
    }

    /// The cross once stopped answering after a sheet had been shown from the panel.
    func testTheCrossStillClosesThePanelAfterASheet() {
        open(famille)
        openPanel()
        let rename = app.buttons["groupInfo.rename"]
        XCTAssertTrue(rename.waitForExistence(timeout: 5), "the pencil next to the group's name")
        rename.click()
        let cancel = app.sheets.buttons["Annuler"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 5), "the rename prompt")
        cancel.click()

        XCTAssertTrue(closeButton.waitForExistence(timeout: 5))
        closeButton.click()
        XCTAssertTrue(closeButton.waitForNonExistence(timeout: 5), "the cross closes the panel")
    }

    // MARK: The composer

    func testOpeningAConversationPutsTheCursorInTheComposer() {
        open(famille)
        let field = composer
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        app.typeText("bonjour")
        XCTAssertEqual(field.value as? String, "bonjour", "typed without clicking the field")
    }

    func testShiftReturnBreaksTheLineAndTabLeavesTheField() {
        open(famille)
        XCTAssertTrue(composer.waitForExistence(timeout: 5))
        app.typeText("un")
        app.typeKey(.return, modifierFlags: .shift)
        app.typeText("deux")
        XCTAssertEqual(composer.value as? String, "un\ndeux", "Shift-Return breaks the line")

        app.typeKey(.tab, modifierFlags: [])
        app.typeText("x")
        XCTAssertEqual(composer.value as? String, "un\ndeux", "Tab moved the focus: no tab, no x in the draft")
    }

    // MARK: Shortcuts (#60)

    /// Through the menu: XCUITest types ⌘ + digit as the US keyboard's key, which on a French
    /// keyboard is not the digit (check the keys by hand there).
    func testConversationMenuOpensTheConversationAtThatPosition() {
        chooseConversationMenuItem("Conversation 2")
        XCTAssertTrue(header(named: "Léa").waitForExistence(timeout: 5), "« Conversation 2 »: the second one")
        chooseConversationMenuItem("Conversation 1")
        XCTAssertTrue(header(named: "Famille").waitForExistence(timeout: 5), "« Conversation 1 »: the first one")
    }

    func testCommandFPutsTheCursorInTheSearchField() {
        open(famille)
        app.typeKey("f", modifierFlags: .command)
        app.typeText("zzz")
        XCTAssertTrue(app.staticTexts["Aucun résultat pour « zzz »"].waitForExistence(timeout: 5))
        XCTAssertNotEqual(composer.value as? String, "zzz", "typed in the search field, not the composer")
    }

    func testEscapeInTheSearchFieldGivesTheCursorBackToTheComposer() {
        open(famille)
        app.typeKey("f", modifierFlags: .command)
        app.typeText("zz")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(composerHasFocus.waitForExistence(timeout: 5), "the composer has the cursor again")
        app.typeText("ok")
        XCTAssertEqual(composer.value as? String, "ok")
    }

    func testControlTabGoesToTheNextAndPreviousConversation() {
        open(famille)
        app.typeKey(.tab, modifierFlags: .control)
        XCTAssertTrue(header(named: "Léa").waitForExistence(timeout: 5), "⌃⇥: the next one")
        app.typeKey(.tab, modifierFlags: .control)
        XCTAssertTrue(header(named: "Famille").waitForExistence(timeout: 5), "⌃⇥ on the last one wraps to the first")
        app.typeKey(.tab, modifierFlags: [.control, .shift])
        XCTAssertTrue(header(named: "Léa").waitForExistence(timeout: 5), "⌃⇧⇥: the previous one, wrapping")
    }

    // MARK: Helpers

    private var famille: XCUIElement {
        // A Mac list row reads as one text: « Famille, 19:22, … ».
        app.outlines.staticTexts.matching(NSPredicate(format: "value BEGINSWITH 'Famille'")).firstMatch
    }

    private var composer: XCUIElement { app.textViews["composer.field"].firstMatch }

    private var closeButton: XCUIElement { app.buttons["conversation.details.close"].firstMatch }

    private func header(named name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == 'conversation.header' AND label == %@", name)).firstMatch
    }

    private func chooseConversationMenuItem(_ title: String) {
        app.menuBars.menuBarItems["Conversations"].click()
        app.menuBars.menuItems[title].click()
    }

    /// A click on the name; once more if the first came while the window was still settling.
    private func openPanel() {
        let header = app.buttons["conversation.header"]
        header.click()
        if !closeButton.waitForExistence(timeout: 3) { header.click() }
        XCTAssertTrue(closeButton.waitForExistence(timeout: 5), "panel open")
    }

    private func open(_ row: XCUIElement) {
        row.click()
        XCTAssertTrue(app.buttons["conversation.header"].waitForExistence(timeout: 5), "conversation open")
        XCTAssertTrue(composerHasFocus.waitForExistence(timeout: 5), "the cursor in the composer")
    }

    /// The composer once it has the keyboard focus (it takes it right after the conversation opens).
    private var composerHasFocus: XCUIElement {
        app.textViews.matching(NSPredicate(format: "identifier == 'composer.field' AND hasKeyboardFocus == true")).firstMatch
    }
}
