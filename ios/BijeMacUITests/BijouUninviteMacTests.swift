import XCTest

/// Uninviting from a Bijou on the Mac (#271), on fixtures: « Bière », which I organize. A right click on Tom
/// (« Je participe ») asks first; Léa (no answer) goes at once. Drives the Mac's mouse.
final class BijouUninviteMacTests: XCTestCase {
    private var app: XCUIApplication!

    func testRightClickUninvites() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-BijeUITestFixtures", "-BijeUITestBijoux", "-BijeUITestOpenBijou", "beer"]
        app.launch()
        app.activate()

        let counts = app.buttons["bijou.counts"]
        XCTAssertTrue(counts.waitForExistence(timeout: 15), "the Bijou is open")
        counts.click()
        let tom = app.staticTexts["Tom"].firstMatch
        XCTAssertTrue(tom.waitForExistence(timeout: 5), "the people by answer")
        attach("mac-people")

        tom.rightClick()
        let item = app.menuItems["Désinviter"]
        XCTAssertTrue(item.waitForExistence(timeout: 3), "the context menu")
        attach("mac-menu")
        item.click()
        XCTAssertTrue(app.staticTexts["Retirer Tom du Bijou ?"].waitForExistence(timeout: 3), "asked first")
        attach("mac-confirm")
        // The alert's button, not its Touch Bar twin.
        let alert = app.sheets.firstMatch.exists ? app.sheets.firstMatch : app.dialogs.firstMatch
        alert.buttons["Désinviter"].click()
        XCTAssertTrue(tom.waitForNonExistence(timeout: 5), "Tom is gone")

        let lea = app.staticTexts["Léa"].firstMatch
        lea.rightClick()
        XCTAssertTrue(app.menuItems["Désinviter"].waitForExistence(timeout: 3))
        app.menuItems["Désinviter"].click()
        XCTAssertTrue(lea.waitForNonExistence(timeout: 5), "Léa is gone at once")
        attach("mac-after")

        // My row reads « Justin, Organisateur » once combined.
        app.staticTexts.matching(NSPredicate(format: "value BEGINSWITH 'Justin, '")).firstMatch.rightClick()
        XCTAssertFalse(app.menuItems["Désinviter"].waitForExistence(timeout: 1), "never on myself")
        app.typeKey(.escape, modifierFlags: [])
    }

    private func attach(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
