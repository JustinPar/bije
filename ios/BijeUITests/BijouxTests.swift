import XCTest

/// Bijoux (#228), on fixtures (no server): `-BijeUITestBijoux` pins the Bijoux's clock to Tuesday 20 October 2026 and
/// caches three Bijoux, « Bière » on Wednesday which I organize, « Les 30 ans de Rob » on Saturday where I am invited
/// without an answer, and a past cancelled one. Their routes answer from memory (`UITestBijouxAPI`).
/// Screenshots go to `BIJE_SHOT_DIR` when set.
final class BijouxTests: XCTestCase {
    private var app: XCUIApplication!

    func testTabsAndList() throws {
        continueAfterFailure = true
        launch(["-BijeUITestBijoux"])
        let tabs = app.tabBars.firstMatch
        XCTAssertTrue(tabs.waitForExistence(timeout: 10), "tab bar shown")
        XCTAssertTrue(tabs.buttons["Discussions"].exists)
        XCTAssertTrue(tabs.buttons["Réglages"].exists)
        let bijouxTab = tabs.buttons["Bijoux"]
        XCTAssertTrue(bijouxTab.exists)
        // The badge reads « 1 élément » (VoiceOver) or « 1 ».
        XCTAssertTrue((bijouxTab.value as? String)?.hasPrefix("1") == true, "badge: one invitation without an answer")
        XCTAssertFalse(app.navigationBars["Bije"].buttons["Réglages"].exists, "no settings button in Discussions")
        attach("bijoux-tabs-discussions")

        bijouxTab.tap()
        let when = app.segmentedControls["bijoux.when"]
        XCTAssertTrue(when.waitForExistence(timeout: 5), "« À venir / Passés »")
        XCTAssertTrue(when.buttons["À venir"].isSelected, "« À venir » first")
        let beer = app.buttons["bijoux.row.beer"]
        let rob = app.buttons["bijoux.row.rob"]
        XCTAssertTrue(beer.waitForExistence(timeout: 5), "« Bière » listed")
        XCTAssertTrue(rob.exists, "« Les 30 ans de Rob » listed")
        XCTAssertLessThan(beer.frame.minY, rob.frame.minY, "soonest first")
        XCTAssertTrue(rob.label.contains("À répondre"), rob.label)
        XCTAssertTrue(beer.label.contains("J'y vais"), beer.label)
        XCTAssertFalse(app.buttons["bijoux.row.petanque"].exists, "the past one is not upcoming")
        XCTAssertTrue(app.staticTexts["Cette semaine"].exists, "« Cette semaine » heading")
        XCTAssertTrue(beer.label.contains("Demain"), beer.label)
        XCTAssertTrue(rob.label.contains("Samedi"), rob.label)
        XCTAssertFalse(app.staticTexts["Hors ligne — les messages partiront dès le retour du réseau"].exists,
                       "no word about messages on the Bijoux")
        attach("bijoux-list")

        when.buttons["Passés"].tap()
        let petanque = app.buttons["bijoux.row.petanque"]
        XCTAssertTrue(petanque.waitForExistence(timeout: 5), "the cancelled one in « Passés »")
        XCTAssertTrue(petanque.label.contains("Annulé"), petanque.label)
        XCTAssertFalse(beer.exists, "upcoming ones are not past")
        attach("bijoux-list-past")

        tabs.buttons["Réglages"].tap()
        XCTAssertTrue(app.navigationBars["Réglages"].waitForExistence(timeout: 5), "settings in their tab")
        XCTAssertFalse(app.navigationBars["Réglages"].buttons["OK"].exists, "no « OK » in a tab")
        attach("bijoux-tabs-settings")
    }

    /// « Les 30 ans de Rob », invited: the discussion waits for an answer; « Je participe » opens no Agenda Bije
    /// offer (#253), the counters follow.
    func testGuestDetail() throws {
        continueAfterFailure = true
        launch(["-BijeUITestBijoux", "-BijeUITestOpenBijou", "rob"])
        XCTAssertTrue(app.staticTexts["bijou.title"].waitForExistence(timeout: 10), "the page is open")
        XCTAssertEqual(app.staticTexts["bijou.title"].label, "Les 30 ans de Rob")
        XCTAssertTrue(app.staticTexts["Organisé par Léa · Privé"].exists, "organizers line")
        XCTAssertTrue(app.staticTexts["Samedi 24 octobre, 21 h – 2 h"].exists, "date line")
        XCTAssertTrue(app.buttons["bijou.location"].exists, "the place opens Plans")
        let discussion = app.buttons["bijou.discussion"]
        XCTAssertTrue(discussion.exists)
        XCTAssertFalse(discussion.isEnabled, "no discussion before answering")
        XCTAssertTrue(app.staticTexts["Réponds pour rejoindre la discussion"].exists)
        XCTAssertTrue(app.buttons["bijou.calendar"].exists, "📅")
        XCTAssertEqual(app.buttons["bijou.counts"].label, "8 participent · 3 peut-être · 5 sans réponse")
        XCTAssertFalse(app.buttons["bijou.invite"].exists, "a guest has no « Inviter »")
        XCTAssertFalse(app.staticTexts["RÉGLAGES DU BIJOU"].exists, "nor the organizer's blocks")
        XCTAssertFalse(app.descendants(matching: .any)["bijou.organizerCallout"].exists, "nor the organizer's callout")
        XCTAssertFalse(app.buttons["bijou.edit"].exists, "nor the 🖊")
        attach("bijou-guest-unanswered")

        let response = app.buttons["bijou.response"]
        XCTAssertEqual(response.label, "Participer")
        // The other answers, without joining.
        let more = app.buttons["bijou.response.more"]
        XCTAssertEqual(more.label, "Autres réponses")
        more.tap()
        XCTAssertTrue(app.buttons["Peut-être"].waitForExistence(timeout: 5), "the answers' menu")
        XCTAssertTrue(app.buttons["Non"].exists, "a guest may say no")
        app.staticTexts["bijou.title"].tap()
        XCTAssertTrue(app.buttons["Non"].waitForNonExistence(timeout: 5))
        // « Participer » is « Je participe » in one tap.
        response.tap()

        expectation(for: NSPredicate(format: "label == '✓ Je participe ▾'"), evaluatedWith: response)
        waitForExpectations(timeout: 5)
        XCTAssertFalse(app.buttons["calendarFeed.google"].exists, "no Agenda Bije offer (#253)")
        XCTAssertTrue(discussion.isEnabled, "the discussion opens once I go")
        XCTAssertFalse(app.staticTexts["Réponds pour rejoindre la discussion"].exists)
        XCTAssertEqual(app.buttons["bijou.counts"].label, "9 participent · 3 peut-être · 4 sans réponse")
        attach("bijou-guest")

        // Another answer, then « Je participe » again from the menu.
        response.tap()
        app.buttons["Peut-être"].tap()
        XCTAssertTrue(app.buttons["bijou.response"].waitForExistence(timeout: 5))
        expectation(for: NSPredicate(format: "label == 'Peut-être ▾'"), evaluatedWith: response)
        waitForExpectations(timeout: 5)
        response.tap()
        app.buttons["Je participe"].tap()
        expectation(for: NSPredicate(format: "label == '✓ Je participe ▾'"), evaluatedWith: response)
        waitForExpectations(timeout: 5)

        // Who answered what.
        app.buttons["bijou.counts"].tap()
        XCTAssertTrue(app.navigationBars["Réponses"].waitForExistence(timeout: 5), "the people by answer")
        XCTAssertTrue(app.staticTexts["Je participe · 2"].exists)
        XCTAssertTrue(app.staticTexts["Peut-être · 1"].exists)
        attach("bijou-people")
        app.navigationBars["Réponses"].buttons["OK"].tap()
    }

    /// 📅 (#255): written in the calendar and followed, « Dans mon agenda »; tapped again, « Retirer de mon agenda ».
    /// Never asked before: why, then the system's prompt (granted beforehand with
    /// `xcrun simctl privacy <udid> grant calendar com.riento.bije`, the app adds at once).
    func testAddToCalendar() throws {
        continueAfterFailure = true
        launch(["-BijeUITestBijoux", "-BijeUITestOpenBijou", "rob"])
        let calendar = app.buttons["bijou.calendar"]
        XCTAssertTrue(calendar.waitForExistence(timeout: 10))
        // Left in the simulator's calendar by an interrupted run: attached on opening the page, removed first.
        if calendar.label == "Dans mon agenda" {
            calendar.tap()
            app.buttons["Retirer de mon agenda"].firstMatch.tap()
        }
        expectation(for: NSPredicate(format: "label == 'Ajouter à mon agenda'"), evaluatedWith: calendar)
        waitForExpectations(timeout: 5)
        calendar.tap()
        let why = app.alerts["Ajouter à mon agenda"]
        if why.waitForExistence(timeout: 2) {
            XCTAssertTrue(why.staticTexts["Pour mettre l'événement à jour tout seul si le Bijou change"].exists)
            why.buttons["Continuer"].tap()
            let prompt = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
            if prompt.waitForExistence(timeout: 5) {
                for label in ["Autoriser l'accès complet", "Allow Full Access"] where prompt.buttons[label].exists {
                    prompt.buttons[label].tap()
                }
            }
        }
        expectation(for: NSPredicate(format: "label == 'Dans mon agenda'"), evaluatedWith: calendar)
        waitForExpectations(timeout: 10)
        attach("bijou-calendar-added")

        calendar.tap()
        let remove = app.buttons["Retirer de mon agenda"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        remove.tap()
        expectation(for: NSPredicate(format: "label == 'Ajouter à mon agenda'"), evaluatedWith: calendar)
        waitForExpectations(timeout: 5)
    }

    /// « Bière », which I organize: « Tu es l'organisateur », « Inviter », « Partager », the read-only settings, the 🖊
    /// over the banner; its sheet ends with « Gérer les organisateurs » and « Annuler le Bijou », confirmed.
    func testOrganizerDetail() throws {
        continueAfterFailure = true
        launch(["-BijeUITestBijoux", "-BijeUITestOpenBijou", "beer"])
        XCTAssertTrue(app.staticTexts["bijou.title"].waitForExistence(timeout: 10), "the page is open")
        XCTAssertEqual(app.staticTexts["bijou.title"].label, "Bière")
        let callout = app.descendants(matching: .any)["bijou.organizerCallout"]
        XCTAssertTrue(callout.exists, "the organizer's callout")
        XCTAssertEqual(callout.label, "Tu es l'organisateur de ce Bijou")
        XCTAssertLessThan(app.staticTexts["Organisé par Justin · Privé"].frame.maxY, callout.frame.minY + 1,
                          "under the organizers line")
        XCTAssertTrue(app.buttons["bijou.discussion"].isEnabled, "the organizer is in the discussion")
        XCTAssertEqual(app.buttons["bijou.response"].label, "✓ Je participe ▾")
        XCTAssertTrue(app.buttons["bijou.invite"].exists, "＋ Inviter")
        XCTAssertTrue(app.buttons["bijou.share"].exists, "↗ Partager")
        XCTAssertEqual(app.buttons["bijou.invite"].label, "＋ Inviter")
        XCTAssertEqual(app.buttons["bijou.share"].label, "↗ Partager")
        let edit = app.buttons["bijou.edit"]
        XCTAssertTrue(edit.exists, "🖊")
        XCTAssertEqual(edit.label, "Modifier le Bijou")
        XCTAssertGreaterThan(edit.frame.midX, app.frame.midX, "top right")
        attach("bijou-organizer")

        let block = app.otherElements["bijou.settingsBlock"].exists ? app.otherElements["bijou.settingsBlock"]
            : app.staticTexts["bijou.settingsBlock"]
        XCTAssertTrue(block.label.contains("🔒 Privé, sur invitation"), block.label)
        XCTAssertTrue(block.label.contains("Les invités ne peuvent pas inviter"), block.label)
        app.swipeUp()
        XCTAssertFalse(app.staticTexts["ORGANISATION"].exists, "no « Organisation » block any more")
        XCTAssertFalse(app.buttons["bijou.organizers"].exists)
        XCTAssertFalse(app.buttons["bijou.cancel"].exists, "cancelling is in the edit sheet")
        XCTAssertFalse(app.buttons["bijou.discussionSettings"].exists, "« Gérer les organisateurs » covers it")
        attach("bijou-organizer-bottom")

        // The 🖊 stays in the bar once the banner has scrolled away.
        edit.tap()
        XCTAssertTrue(app.textFields["bijouForm.title"].waitForExistence(timeout: 5), "the edit sheet")
        app.swipeUp()
        app.swipeUp()
        let organizers = app.buttons["bijouForm.organizers"]
        let cancel = app.buttons["bijouForm.cancelBijou"]
        XCTAssertTrue(organizers.waitForExistence(timeout: 5), "« Gérer les organisateurs »")
        XCTAssertEqual(organizers.label, "Gérer les organisateurs")
        XCTAssertTrue(cancel.exists)
        XCTAssertEqual(cancel.label, "Annuler le Bijou")
        XCTAssertLessThan(organizers.frame.minY, cancel.frame.minY, "« Annuler le Bijou » last")
        attach("bijou-form-edit-bottom")

        organizers.tap()
        XCTAssertTrue(app.buttons["groupInfo.openBijou"].waitForExistence(timeout: 5), "the discussion's Infos")
        attach("bijou-form-organizers")
        app.navigationBars.buttons.matching(NSPredicate(format: "label == 'Modifier le Bijou' AND identifier != 'bijou.edit'"))
            .firstMatch.tap()
        XCTAssertTrue(cancel.waitForExistence(timeout: 5), "back in the sheet")

        cancel.tap()
        let confirm = app.buttons.matching(NSPredicate(format: "label == 'Annuler le Bijou' AND identifier != 'bijouForm.cancelBijou'"))
            .firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "a confirmation first")
        confirm.tap()
        XCTAssertTrue(app.textFields["bijouForm.title"].waitForNonExistence(timeout: 10), "the sheet closes")
        app.swipeDown()
        XCTAssertTrue(app.descendants(matching: .any)["bijou.cancelled"].waitForExistence(timeout: 5), "« Annulé »")
        XCTAssertFalse(app.buttons["bijou.response"].exists, "no more answers")
        XCTAssertFalse(app.buttons["bijou.edit"].exists, "no 🖊 on a cancelled Bijou")
        XCTAssertFalse(app.buttons["bijou.invite"].exists)
        XCTAssertTrue(callout.exists, "still its organizer")
        attach("bijou-cancelled")
    }

    /// « Bière », organizer (#271): swiping Tom (« Je participe ») asks first, Léa (no answer) goes at once.
    func testUninviteBySwiping() throws {
        continueAfterFailure = true
        launch(["-BijeUITestBijoux", "-BijeUITestOpenBijou", "beer"])
        XCTAssertTrue(app.buttons["bijou.counts"].waitForExistence(timeout: 10), "the page is open")
        app.buttons["bijou.counts"].tap()
        XCTAssertTrue(app.navigationBars["Réponses"].waitForExistence(timeout: 5), "the people by answer")
        let justin = app.cells.containing(.staticText, identifier: "Justin").firstMatch
        justin.swipeLeft()
        XCTAssertFalse(app.buttons["Désinviter"].exists, "never on myself, the owner")

        let tom = app.cells.containing(.staticText, identifier: "Tom").firstMatch
        XCTAssertTrue(tom.exists)
        tom.swipeLeft()
        XCTAssertTrue(app.buttons["Désinviter"].waitForExistence(timeout: 3), "the swipe action")
        attach("bijou-uninvite-swipe")
        app.buttons["Désinviter"].tap()
        XCTAssertTrue(app.staticTexts["Retirer Tom du Bijou ?"].waitForExistence(timeout: 3), "asked first")
        XCTAssertTrue(app.staticTexts["Tom sera prévenu."].exists)
        attach("bijou-uninvite-confirm")
        app.alerts.buttons["Désinviter"].tap()
        XCTAssertTrue(tom.waitForNonExistence(timeout: 5), "Tom is gone from a private Bijou")

        let lea = app.cells.containing(.staticText, identifier: "Léa").firstMatch
        lea.swipeLeft()
        XCTAssertTrue(app.buttons["Désinviter"].waitForExistence(timeout: 3))
        app.buttons["Désinviter"].tap()
        XCTAssertFalse(app.staticTexts["Retirer Léa du Bijou ?"].waitForExistence(timeout: 1), "no question without an answer")
        XCTAssertTrue(lea.waitForNonExistence(timeout: 5), "Léa is gone at once")
        attach("bijou-uninvite-after")
        app.buttons["OK"].tap()
        XCTAssertEqual(app.buttons["bijou.counts"].label, "1 participe · 0 peut-être · 0 sans réponse")
    }

    func testOwnerCannotDecline() throws {
        launch(["-BijeUITestBijoux", "-BijeUITestOpenBijou", "beer"])
        let response = app.buttons["bijou.response"]
        XCTAssertTrue(response.waitForExistence(timeout: 10))
        response.tap()
        XCTAssertTrue(app.buttons["Peut-être"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Non"].exists, "the owner cannot say no")
    }

    /// A Bijou notification (`type: "bijou"`) opens its page in « Bijoux ».
    func testNotificationOpensBijou() throws {
        launch(["-BijeUITestBijoux", "-BijeUITestNotificationBijou", "rob"])
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 10))
        let title = app.staticTexts["bijou.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10), "the Bijou's page")
        XCTAssertEqual(title.label, "Les 30 ans de Rob")
        XCTAssertTrue(app.tabBars.firstMatch.buttons["Bijoux"].isSelected)
    }

    /// No longer invited while the page is open (404): it closes with its message, and the list drops it.
    func testUnavailableBijouCloses() throws {
        launch(["-BijeUITestBijoux", "-BijeUITestBijouGone", "rob", "-BijeUITestOpenBijou", "rob"])
        let alert = app.alerts["Ce Bijou n'est plus disponible."]
        let shown = alert.waitForExistence(timeout: 10)
        attach("bijou-gone")
        XCTAssertTrue(shown, "the message\n\(app.debugDescription)")
        alert.buttons["OK"].tap()
        XCTAssertTrue(app.buttons["bijoux.row.beer"].waitForExistence(timeout: 5), "back to the list")
        XCTAssertFalse(app.buttons["bijoux.row.rob"].exists, "the cache dropped it")
    }

    /// Réglages › « Agenda Bije »: the three ways to subscribe, the copy, and « Changer de lien » confirmed.
    func testCalendarFeedRow() throws {
        continueAfterFailure = true
        launch(["-BijeUITestBijoux", "-BijeUITestSection", "settings"])
        let row = app.buttons["settings.calendarFeed"]
        XCTAssertTrue(row.waitForExistence(timeout: 10), "« Agenda Bije » in the settings")
        attach("bijou-settings-row")
        row.tap()
        XCTAssertTrue(app.navigationBars["Agenda Bije"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["calendarFeed.google"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["calendarFeed.google"].label, "Ajouter à Google Agenda")
        XCTAssertEqual(app.buttons["calendarFeed.apple"].label, "Ajouter à Calendrier")
        XCTAssertEqual(app.buttons["calendarFeed.copy"].label, "Copier le lien")
        XCTAssertEqual(app.buttons["calendarFeed.reset"].label, "Changer de lien")
        attach("bijou-agenda-settings")
        app.buttons["calendarFeed.copy"].tap()
        XCTAssertTrue(app.buttons["Lien copié"].waitForExistence(timeout: 3), "« Lien copié »")
        app.buttons["calendarFeed.reset"].tap()
        XCTAssertTrue(app.staticTexts["L'ancien lien cessera de fonctionner. Il faudra te réabonner."]
            .waitForExistence(timeout: 5), "the confirmation")
        let confirm = app.buttons.matching(NSPredicate(format: "label == 'Changer de lien' AND identifier != 'calendarFeed.reset'"))
            .firstMatch
        XCTAssertTrue(confirm.exists)
        confirm.tap()
        XCTAssertTrue(app.buttons["Copier le lien"].waitForExistence(timeout: 5), "a new address, not copied yet")
    }

    /// « Famille »: the full card (« Participer », its banner and name open it), the reduced one (« 🔒 Sur
    /// invitation », a tap asks to be invited), the suggestion bar above the composer; « Créer » fills the form;
    /// « + › Bijou » makes one, whose card appears; its banner opens the page; the Bijou's discussion has the agenda
    /// icon and its title opens the page.
    func testCardsSuggestionAndForm() throws {
        continueAfterFailure = true
        launch(["-BijeUITestBijoux"])
        let famille = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Famille'")).firstMatch
        XCTAssertTrue(famille.waitForExistence(timeout: 10))
        let beerRow = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Bière, discussion d'un Bijou")).firstMatch
        XCTAssertTrue(beerRow.exists, "the Bijou's discussion is read with its kind")
        famille.tap()

        // The newest messages, without the summary pill.
        let pill = app.buttons["conversation.summary.dismiss"]
        if pill.waitForExistence(timeout: 3) { pill.tap() }
        let latest = app.descendants(matching: .any)["conversation.jumpToLatest"]
        if latest.waitForExistence(timeout: 3) { latest.tap() }
        let card = app.descendants(matching: .any)["bijouCard.rob"]
        XCTAssertTrue(card.waitForExistence(timeout: 10), "the full card")
        XCTAssertTrue(card.buttons["bijou.response"].exists, "« Participer »")
        XCTAssertTrue(card.buttons["bijouCard.open"].exists, "the banner opens it")
        XCTAssertFalse(card.buttons["Ouvrir"].exists, "no « Ouvrir » button")
        XCTAssertTrue(app.staticTexts["💎 Léa a créé un Bijou"].exists)
        let hidden = app.staticTexts["bijouCard.hidden"]
        XCTAssertTrue(hidden.exists, "« 🔒 Sur invitation »")
        let suggestion = app.descendants(matching: .any)["bijouSuggestion.text"]
        XCTAssertTrue(suggestion.waitForExistence(timeout: 5), "the suggestion bar")
        XCTAssertTrue(suggestion.label.contains("Bière demain soir · Léa et Tom sont chauds"), suggestion.label)
        attach("bijou-cards")

        hidden.tap()
        let ask = app.alerts["Demande à un organisateur de t'inviter"]
        XCTAssertTrue(ask.waitForExistence(timeout: 5), "the reduced card asks to be invited")
        ask.buttons["OK"].tap()

        // « Créer » on the suggestion: name, start and those who said yes, the whole group not invited.
        app.buttons["bijouSuggestion.create"].tap()
        let title = app.textFields["bijouForm.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5), "the form")
        XCTAssertEqual(title.value as? String, "Bière demain soir")
        attach("bijou-form-suggestion")
        app.swipeUp()
        app.swipeUp()
        XCTAssertEqual(app.switches["bijouForm.inviteAll"].value as? String, "0", "« Inviter tous les membres » off")
        XCTAssertTrue(app.buttons["bijouForm.guest.Léa"].isSelected)
        XCTAssertTrue(app.buttons["bijouForm.guest.Tom"].isSelected)
        attach("bijou-form-guests")
        app.buttons["Annuler"].tap()

        // « + › Bijou »: the origin's members are invited by default; an empty name is refused.
        app.buttons["composer.photo"].tap()
        app.buttons["composer.bijou"].tap()
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        app.buttons["bijouForm.submit"].tap()
        XCTAssertTrue(app.staticTexts["Donne un nom au Bijou."].waitForExistence(timeout: 5))
        attach("bijou-form")
        app.swipeUp()
        app.swipeUp()
        XCTAssertEqual(app.switches["bijouForm.inviteAll"].value as? String, "1", "« Inviter tous les membres de Famille »")
        app.swipeDown()
        app.swipeDown()
        title.tap()
        title.typeText("Apéro sur les quais")
        app.buttons["bijouForm.submit"].tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 10), "the sheet closes")
        XCTAssertTrue(app.staticTexts["💎 Tu as créé un Bijou"].waitForExistence(timeout: 10), "its card in « Famille »")

        // The new card's banner: the page, over the conversation.
        let made = app.descendants(matching: .any)["bijouCard.made-1"]
        XCTAssertTrue(made.waitForExistence(timeout: 5))
        attach("bijou-card-created")
        made.buttons["bijouCard.open"].tap()
        XCTAssertTrue(app.staticTexts["bijou.title"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["bijou.title"].label, "Apéro sur les quais")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // The discussion of « Bière »: its title opens the Bijou.
        XCTAssertTrue(beerRow.waitForExistence(timeout: 5))
        beerRow.tap()
        let header = app.buttons["conversation.header"]
        XCTAssertTrue(header.waitForExistence(timeout: 5))
        header.tap()
        XCTAssertTrue(app.staticTexts["bijou.title"].waitForExistence(timeout: 5), "the title opens the page")
        XCTAssertEqual(app.staticTexts["bijou.title"].label, "Bière")
    }

    /// The organizer: the 🖊 (no guests), « ＋ Inviter », « ↗ Partager » into « Famille » with
    /// « Inviter tous les membres », then « Famille » opens on the shared card.
    func testEditInviteAndShare() throws {
        continueAfterFailure = true
        launch(["-BijeUITestBijoux", "-BijeUITestOpenBijou", "beer"])
        XCTAssertTrue(app.staticTexts["bijou.title"].waitForExistence(timeout: 10))
        let invite = app.buttons["bijou.invite"]
        let share = app.buttons["bijou.share"]
        let response = app.buttons["bijou.response"]
        XCTAssertEqual(invite.frame.minY, share.frame.minY, accuracy: 1, "one line")
        XCTAssertEqual(response.frame.minY, share.frame.minY, accuracy: 1, "one line")

        invite.tap()
        XCTAssertTrue(app.navigationBars["Inviter au Bijou"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["bijouInvite.user.Tom"].exists, "already answering")
        XCTAssertFalse(app.buttons["bijouInvite.user.Léa"].exists, "already invited")
        app.buttons["Annuler"].tap()

        app.swipeUp()
        app.buttons["bijou.edit"].tap()
        let title = app.textFields["bijouForm.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.value as? String, "Bière")
        XCTAssertFalse(app.switches["bijouForm.inviteAll"].exists, "no guests when editing")
        XCTAssertFalse(app.staticTexts["Invités"].exists)
        attach("bijou-form-edit")
        // The name only: the end stays where it was (the form must not move it when it opens).
        title.tap()
        title.typeText(" au Baron")
        app.buttons["bijouForm.submit"].tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 10), "saved")
        XCTAssertEqual(app.staticTexts["bijou.title"].label, "Bière au Baron")
        XCTAssertTrue(app.staticTexts["Mercredi 21 octobre, 20 h – 23 h"].exists, "same start and end")
        app.swipeDown()

        share.tap()
        XCTAssertTrue(app.navigationBars["Partager dans…"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["bijouShare.conversation.Bière"].exists, "not into its own discussion")
        app.buttons["bijouShare.conversation.Famille"].tap()
        let inviteAll = app.switches["bijouShare.inviteAll"]
        XCTAssertTrue(inviteAll.waitForExistence(timeout: 5))
        XCTAssertEqual(inviteAll.value as? String, "1", "on for an organizer")
        attach("bijou-share")
        app.buttons["bijouShare.send"].tap()
        XCTAssertTrue(app.staticTexts["💎 Tu as partagé un Bijou"].waitForExistence(timeout: 10), "« Famille » opens on the card")
        attach("bijou-card-shared")
    }

    /// #248: « Conversations » above the guests checks a whole group, its people of the moment, and unchecks it; with
    /// « ＋ Inviter », neither the Bijou's discussion nor a group whose people all answered.
    func testInviteConversations() throws {
        continueAfterFailure = true
        launch(["-BijeUITestBijoux"])
        let bijouxTab = app.tabBars.firstMatch.buttons["Bijoux"]
        XCTAssertTrue(bijouxTab.waitForExistence(timeout: 10))
        bijouxTab.tap()
        let new = app.buttons["bijoux.new"]
        XCTAssertTrue(new.waitForExistence(timeout: 5))
        new.tap()
        XCTAssertTrue(app.textFields["bijouForm.title"].waitForExistence(timeout: 5), "the form")
        let famille = app.buttons["bijouForm.group.Famille"]
        let copains = app.buttons["bijouForm.group.Copains du lycée"]
        for _ in 0..<4 where !copains.isHittable { app.swipeUp() }
        XCTAssertTrue(famille.exists, "« Famille » offered")
        XCTAssertTrue(app.buttons["bijouForm.group.Bière"].exists, "another Bijou's discussion is a group too")
        XCTAssertTrue(copains.label.contains("3 membres"), copains.label)
        XCTAssertFalse(app.buttons["bijouForm.group.Léa"].exists, "no direct conversation")
        XCTAssertLessThan(famille.frame.minY, copains.frame.minY, "most recent first")

        famille.tap()
        XCTAssertTrue(famille.isSelected)
        XCTAssertTrue(app.buttons["bijouForm.guest.Léa"].isSelected)
        XCTAssertTrue(app.buttons["bijouForm.guest.Tom"].isSelected)
        XCTAssertFalse(app.buttons["bijouForm.guest.Gabou"].isSelected)
        XCTAssertFalse(copains.isSelected, "Gabou and Rom1 are not checked")
        attach("bijou-form-conversations")
        famille.tap()
        XCTAssertFalse(app.buttons["bijouForm.guest.Léa"].isSelected, "a second tap unchecks them")
        XCTAssertFalse(app.buttons["bijouForm.guest.Tom"].isSelected)
        app.buttons["Annuler"].tap()

        // « Bière »: Tom answered and Léa is invited, so « Famille » has no one left; its discussion is not offered.
        app.buttons["bijoux.row.beer"].tap()
        let invite = app.buttons["bijou.invite"]
        XCTAssertTrue(invite.waitForExistence(timeout: 10))
        invite.tap()
        let group = app.buttons["bijouInvite.group.Copains du lycée"]
        XCTAssertTrue(group.waitForExistence(timeout: 5))
        XCTAssertTrue(group.label.contains("2 membres"), group.label)
        XCTAssertFalse(app.buttons["bijouInvite.group.Famille"].exists, "everyone there already answered")
        XCTAssertFalse(app.buttons["bijouInvite.group.Bière"].exists, "not its own discussion")
        group.tap()
        XCTAssertTrue(app.buttons["bijouInvite.user.Gabou"].isSelected)
        XCTAssertTrue(app.buttons["bijouInvite.user.Rom1"].isSelected)
        XCTAssertTrue(app.buttons["Inviter (2)"].exists)
        attach("bijou-invite-conversations")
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
