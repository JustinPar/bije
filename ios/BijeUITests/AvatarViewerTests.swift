import XCTest

/// Touching an avatar with a photo opens it in the photo viewer (`-BijeUITestAvatars`: Léa and the
/// « Famille » group have one, Tom has initials). Without a server the photo itself never loads:
/// the viewer shows its placeholder. Screenshots go to `BIJE_SHOT_DIR` when set.
final class AvatarViewerTests: XCTestCase {
    private var app: XCUIApplication!

    func testAvatarsWithAPhotoOpenFullScreen() throws {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments = ["-BijeUITestFixtures", "-BijeUITestAvatars"]
        app.launch()
        dismissNotificationPermissionAlert()
        let famille = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Famille'")).firstMatch
        XCTAssertTrue(famille.waitForExistence(timeout: 10))
        let header = app.buttons["conversation.header"]
        for _ in 0..<3 where !header.exists {
            famille.tap()
            _ = header.waitForExistence(timeout: 3)
        }
        let close = app.buttons["photoViewer.close"]

        // The group's photo in the header.
        let groupAvatar = app.buttons["conversation.header.avatar"]
        XCTAssertTrue(groupAvatar.waitForExistence(timeout: 5), "the group's photo is its own button")
        groupAvatar.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 3), "the header photo opens the viewer")
        attach("avatar-fullscreen")
        // Swipe down to close.
        let photo = app.descendants(matching: .any)["photoViewer.photo"]
        photo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
            .press(forDuration: 0.05, thenDragTo: photo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)))
        XCTAssertTrue(close.waitForNonExistence(timeout: 3), "a swipe down closes the viewer")

        // Léa's photo next to her message; Tom's initials are not a button.
        let leaAvatar = app.buttons.matching(identifier: "bubble.avatar")
            .matching(NSPredicate(format: "label CONTAINS 'Léa'")).firstMatch
        XCTAssertTrue(leaAvatar.waitForExistence(timeout: 5), "Léa's avatar is a button")
        XCTAssertFalse(app.buttons.matching(identifier: "bubble.avatar")
            .matching(NSPredicate(format: "label CONTAINS 'Tom'")).firstMatch.exists, "initials open nothing")
        leaAvatar.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 3), "a message avatar opens the viewer")
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 3))

        // The member list of the group info.
        header.tap()
        let member = app.buttons.matching(identifier: "avatar.photo")
            .matching(NSPredicate(format: "label == %@", "Photo de profil de Léa")).firstMatch
        // The AI and group zones push the members below the fold.
        for _ in 0..<4 where !member.exists { app.swipeUp() }
        XCTAssertTrue(member.waitForExistence(timeout: 5), "Léa's photo in the member list")
        attach("avatar-group-info")
        member.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 3), "a member's avatar opens the viewer")
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 3))
        // I am an admin of « Famille »: its photo opens the photo menu (#224), « Voir la photo » the viewer.
        let groupPhoto = app.buttons["groupInfo.changePhoto"]
        for _ in 0..<4 where !(groupPhoto.exists && groupPhoto.isHittable) { app.swipeDown() }
        XCTAssertTrue(groupPhoto.waitForExistence(timeout: 5), "the group's photo menu in the group info")
        groupPhoto.tap()
        let see = app.buttons["Voir la photo"]
        XCTAssertTrue(see.waitForExistence(timeout: 3), "« Voir la photo » in the photo menu")
        see.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 3), "the group info photo opens the viewer")
        close.tap()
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
