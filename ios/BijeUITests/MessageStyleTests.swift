import XCTest

/// A member's custom bubble style (`-BijeUITestStyled`: Léa is yellow and rounded) and the
/// « Style de mes bulles » settings screen. Screenshots go to `BIJE_SHOT_DIR` when set.
final class MessageStyleTests: XCTestCase {
    /// « Afficher les styles des autres » lives in the fixtures' in-memory store: each launch starts
    /// with it off (the default since 2026-10-20), and no choice for any conversation.
    private var app: XCUIApplication!

    func testStyledBubbleAndSettingsScreen() throws {
        launch(["-BijeUITestStyled", "-BijeUITestMarkdown"])

        let famille = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Famille'")).firstMatch
        XCTAssertTrue(famille.waitForExistence(timeout: 10))
        famille.tap()
        let field = app.descendants(matching: .any).matching(identifier: "composer.field").firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        attach("style-bubbles")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        app.buttons["Réglages"].tap()
        let link = app.buttons["settings.messageStyle"]
        XCTAssertTrue(link.waitForExistence(timeout: 5), "settings has the style entry")
        link.tap()
        XCTAssertTrue(app.buttons["messageStyle.save"].waitForExistence(timeout: 5))
        attach("style-settings")
    }

    /// « Afficher les styles des autres » off by default: Léa's bubble is drawn with the default style
    /// until the switch is on.
    func testOthersStylesCanBeShown() throws {
        launch(["-BijeUITestStyled", "-BijeUITestMarkdown"])
        openFamille()
        let lea = leaBubble()
        XCTAssertTrue(lea.waitForExistence(timeout: 10), "Léa's message shown")
        XCTAssertEqual((lea.value as? String) ?? "", "", "off by default: the default bubble")
        attach("style-others-hidden")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        setShowOthers(true)
        openFamille()
        XCTAssertTrue(lea.waitForExistence(timeout: 10))
        XCTAssertEqual(lea.value as? String, "uitest.styled", "on: her style is drawn")
        attach("style-others-shown")
    }

    /// « Styles des autres » in Infos (spec 2026-10-20): « Affichés » shows Léa's style in « Famille »
    /// while the general switch stays off.
    func testOthersStylesCanBeShownInOneConversation() throws {
        launch(["-BijeUITestStyled", "-BijeUITestMarkdown"])
        openFamille()
        app.buttons["conversation.header"].tap()
        let row = app.buttons["details.othersStyles"]
        for _ in 0..<4 where !(row.exists && row.isHittable) { app.swipeUp() }
        XCTAssertTrue(row.waitForExistence(timeout: 5), "« Styles des autres » in Infos")
        row.tap()
        let shown = app.buttons["Affichés"]
        XCTAssertTrue(shown.waitForExistence(timeout: 5), "the menu offers « Affichés »")
        XCTAssertTrue(app.buttons["Comme dans Réglages (masqués)"].exists, "the first choice recalls the general switch")
        attach("details-others-styles-menu")
        shown.tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()

        let lea = leaBubble()
        XCTAssertTrue(lea.waitForExistence(timeout: 10), "back in the conversation")
        XCTAssertEqual(lea.value as? String, "uitest.styled", "shown in this conversation")
    }

    /// The composer « Aperçu » is drawn with my own style (green serif) and highlights mentions.
    func testComposerPreviewUsesMyStyle() throws {
        launch(["-BijeUITestStyledMe"])
        openFamille()
        let field = app.descendants(matching: .any).matching(identifier: "composer.field").firstMatch
        field.tap()
        field.typeText("**gras** pour @Léa ")
        let preview = app.descendants(matching: .any).matching(identifier: "composer.preview").firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        attach("style-composer-preview")
    }

    private func launch(_ arguments: [String]) {
        app = XCUIApplication()
        app.launchArguments = ["-BijeUITestFixtures"] + arguments
        app.launch()
        dismissNotificationPermissionAlert()
    }

    private func openFamille() {
        let famille = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Famille'")).firstMatch
        XCTAssertTrue(famille.waitForExistence(timeout: 10))
        let field = app.descendants(matching: .any).matching(identifier: "composer.field").firstMatch
        // A tap right after launch can be lost: tap again until the conversation is open.
        for _ in 0..<3 where !field.exists {
            famille.tap()
            _ = field.waitForExistence(timeout: 5)
        }
        XCTAssertTrue(field.exists, "conversation opened")
    }

    /// Léa's Markdown message (« Samedi … »).
    private func leaBubble() -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'bubble-' AND label CONTAINS 'Samedi'")).firstMatch
    }

    /// Opens Réglages > Style de mes bulles, sets the switch, comes back to the list.
    private func setShowOthers(_ on: Bool) {
        app.buttons["Réglages"].tap()
        let link = app.buttons["settings.messageStyle"]
        XCTAssertTrue(link.waitForExistence(timeout: 5))
        link.tap()
        XCTAssertTrue(app.buttons["messageStyle.save"].waitForExistence(timeout: 5))
        let toggle = app.switches["messageStyle.showOthers"]
        for _ in 0..<4 where !(toggle.exists && toggle.isHittable) { app.swipeUp() }
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "the switch is in the style screen")
        let wanted = on ? "1" : "0"
        if toggle.value as? String != wanted { toggle.switches.firstMatch.tap() }
        XCTAssertEqual(toggle.value as? String, wanted)
        attach(on ? "style-settings-others-on" : "style-settings-others-off")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.tabBars.buttons["Discussions"].tap()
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
