import XCTest

/// Issue #27: the group info of « Famille » (I am its admin in the fixtures) offers to change the
/// group's photo from the menu of its avatar (#224), with the composer's choices, and to remove it when there is one. Fixtures have no
/// media server: the photo itself never loads, the avatar shows its placeholder. Screenshots go to
/// `BIJE_SHOT_DIR` when set.
final class GroupPhotoTests: XCTestCase {
    private var app: XCUIApplication!

    func testAdminCanChangeOrRemoveTheGroupPhoto() throws {
        continueAfterFailure = true
        openFamilleInfo(extraArguments: ["-BijeUITestAvatars", "-BijeUITestCamera", "YES"], shots: true)
        let change = app.buttons["groupInfo.changePhoto"]
        XCTAssertTrue(change.waitForExistence(timeout: 5), "the avatar's menu offered to the admin")
        attach("info")
        change.tap()
        let camera = app.buttons["Prendre une photo"]
        XCTAssertTrue(camera.waitForExistence(timeout: 5), "« Prendre une photo » offered")
        XCTAssertTrue(app.buttons["Choisir dans la photothèque"].exists, "« Choisir dans la photothèque » offered")
        XCTAssertTrue(app.buttons["Retirer la photo"].exists, "« Retirer la photo » when the group has one")
        attach("menu")
    }

    func testWithoutAPhotoThereIsNothingToRemove() throws {
        continueAfterFailure = true
        openFamilleInfo(extraArguments: ["-BijeUITestCamera", "NO"])
        let change = app.buttons["groupInfo.changePhoto"]
        XCTAssertTrue(change.waitForExistence(timeout: 5))
        change.tap()
        XCTAssertTrue(app.buttons["Choisir dans la photothèque"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Retirer la photo"].exists, "no photo: nothing to remove")
        attach("info-no-photo")
    }

    /// `shots`: screenshots of the list row and the conversation header on the way.
    private func openFamilleInfo(extraArguments: [String], shots: Bool = false) {
        app = XCUIApplication()
        app.launchArguments = ["-BijeUITestFixtures"] + extraArguments
        app.launch()
        dismissNotificationPermissionAlert()
        let famille = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Famille'")).firstMatch
        XCTAssertTrue(famille.waitForExistence(timeout: 10), "conversation list shown")
        if shots { attach("list") }
        let header = app.buttons["conversation.header"]
        for _ in 0..<3 where !header.exists {
            famille.tap()
            _ = header.waitForExistence(timeout: 3)
        }
        XCTAssertTrue(header.exists, "conversation opened")
        if shots { attach("header") }
        header.tap()
    }

    private func attach(_ name: String) {
        let shot = app.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = ProcessInfo.processInfo.environment["BIJE_SHOT_DIR"] {
            try? shot.pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/group-photo-\(name).png"))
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
