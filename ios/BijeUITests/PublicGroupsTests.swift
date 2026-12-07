import XCTest

/// Public groups, private groups and direct messages (#15), on fixtures (no server):
/// `-BijeUITestPublicGroups` makes « Famille » public and answers « Groupes publics » from fixtures, where
/// « Voisins » is new (the button's dot, docs/superpowers/specs/2026-10-20-public-groups-discovery-design.md).
/// Screenshots go to `BIJE_SHOT_DIR` when set.
final class PublicGroupsTests: XCTestCase {
    private var app: XCUIApplication!

    func testTheListSaysWhichKindEachConversationIs() throws {
        continueAfterFailure = true
        launch([])
        let famille = row("Famille")
        XCTAssertTrue(famille.waitForExistence(timeout: 10), "conversation list shown")
        XCTAssertTrue(famille.label.contains("groupe privé"), famille.label)
        XCTAssertTrue(row("Léa").label.contains("message direct"), row("Léa").label)
        attach("list-private")
        app.terminate()

        launch(["-BijeUITestPublicGroups"])
        XCTAssertTrue(row("Famille").waitForExistence(timeout: 10), "conversation list shown")
        XCTAssertTrue(row("Famille").label.contains("groupe public"), row("Famille").label)
        attach("list-public")
    }

    func testAPublicGroupNeedsNoMember() throws {
        continueAfterFailure = true
        launch([])
        app.buttons["list.new"].tap()
        let kind = app.segmentedControls["new.kind"]
        XCTAssertTrue(kind.waitForExistence(timeout: 5), "new conversation sheet")
        kind.buttons["Groupe"].tap()
        let title = app.textFields["new.title"]
        title.tap()
        title.typeText("Voisins")
        let create = app.buttons["new.create"]
        XCTAssertFalse(create.isEnabled, "a private group needs someone")
        XCTAssertTrue(app.staticTexts["Seules les personnes que tu ajoutes peuvent y entrer."].exists)
        let toggle = app.switches["new.public"]
        XCTAssertTrue(toggle.exists, "« Groupe public » switch")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        XCTAssertTrue(app.staticTexts["Tout le monde sur Bije peut le trouver, le rejoindre et lire tout l'historique."].waitForExistence(timeout: 2))
        XCTAssertTrue(create.isEnabled, "a public group can be created alone")
        attach("new-public-group")
    }

    func testBrowseAndOpenAPublicGroup() throws {
        continueAfterFailure = true
        launch(["-BijeUITestPublicGroups"])
        app.buttons["list.new"].tap()
        let browse = app.buttons["new.browsePublic"]
        XCTAssertTrue(browse.waitForExistence(timeout: 5), "« Rejoindre un groupe public »")
        browse.tap()
        XCTAssertTrue(app.buttons["public.join.club"].waitForExistence(timeout: 5), "« Rejoindre » for a group I am not in")
        XCTAssertTrue(app.buttons["public.join.voisins"].exists)
        XCTAssertTrue(app.staticTexts["0 membre"].exists || app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS '0 membre'")).firstMatch.exists, "member count of Voisins")
        let open = app.buttons["public.open.famille"]
        XCTAssertTrue(open.exists, "« Ouvrir » for a group I am in")
        attach("public-groups")
        open.tap()
        XCTAssertTrue(app.buttons["conversation.header"].waitForExistence(timeout: 5), "the group opened, sheet closed")
    }

    /// The button next to the pencil: its dot says a group is new, the list shows each group's activity, and the
    /// dot goes out once the list has loaded.
    func testTheButtonNextToThePencilOpensTheListAndItsDotGoesOut() throws {
        continueAfterFailure = true
        launch(["-BijeUITestPublicGroups"])
        let button = app.buttons["list.publicGroups"]
        XCTAssertTrue(button.waitForExistence(timeout: 10), "« Groupes publics » in the toolbar")
        XCTAssertTrue(app.buttons["list.new"].exists, "next to the pencil")
        XCTAssertEqual(button.label, "Groupes publics, nouveaux groupes", "the dot is spoken")
        attach("list-public-groups-dot")
        button.tap()
        XCTAssertTrue(app.buttons["public.join.voisins"].waitForExistence(timeout: 5), "the list, in a sheet")
        XCTAssertTrue(element(where: "label BEGINSWITH 'Voisins' AND label CONTAINS 'nouveau'").exists,
                      "« Nouveau » on the new group")
        XCTAssertTrue(element(where: "label BEGINSWITH 'Voisins' AND label CONTAINS 'dernier message'").exists,
                      "when its last message was")
        XCTAssertTrue(element(where: "label BEGINSWITH 'Famille' AND label CONTAINS '≈ 45 messages par mois'").exists,
                      "the activity of a group")
        XCTAssertTrue(element(where: #"label BEGINSWITH 'Club lecture' AND label CONTAINS "Aucun message pour l'instant""#).exists,
                      "a group without any message")
        XCTAssertFalse(element(where: "label BEGINSWITH 'Famille' AND label CONTAINS 'nouveau'").exists,
                       "a group I am in is never new")
        attach("public-groups-activity")
        app.buttons["public.close"].tap()
        XCTAssertTrue(button.waitForExistence(timeout: 5), "back to the list")
        XCTAssertEqual(button.label, "Groupes publics", "the dot went out with the visit")
        attach("list-public-groups-seen")
    }

    func testThePublicGroupsListOffersARetryWhenItCannotLoad() throws {
        continueAfterFailure = true
        launch([])
        app.buttons["list.new"].tap()
        app.buttons["new.browsePublic"].tap()
        XCTAssertTrue(app.staticTexts["Impossible de charger les groupes publics."].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["public.retry"].exists, "« Réessayer »")
        attach("public-groups-failed")
    }

    func testTheOwnerSwitchesTheVisibilityInInfos() throws {
        continueAfterFailure = true
        launch(["-BijeUITestPublicGroups"])
        let famille = row("Famille")
        XCTAssertTrue(famille.waitForExistence(timeout: 10), "conversation list shown")
        let header = app.buttons["conversation.header"]
        for _ in 0..<3 where !header.exists {
            famille.tap()
            _ = header.waitForExistence(timeout: 3)
        }
        header.tap()
        let toggle = app.switches["details.public"]
        for _ in 0..<4 where !toggle.exists { app.swipeUp() }
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "the owner's « Groupe public » switch")
        XCTAssertEqual(toggle.value as? String, "1")
        XCTAssertTrue(app.staticTexts["Tout le monde sur Bije peut le trouver, le rejoindre et lire tout l'historique."].exists)
        attach("infos-visibility")
    }

    // MARK: Helpers

    private func row(_ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    private func element(where format: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: format)).firstMatch
    }

    private func launch(_ extra: [String]) {
        app = XCUIApplication()
        app.launchArguments = ["-BijeUITestFixtures"] + extra
        app.launch()
        dismissNotificationPermissionAlert()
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
