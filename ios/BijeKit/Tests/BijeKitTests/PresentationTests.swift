import XCTest
@testable import BijeKit

final class PresentationTests: XCTestCase {
    private var paris: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        return calendar
    }()

    private func date(_ text: String) -> Date { Timestamp.parse(text)! }

    func testTimesAndDays() {
        let now = date("2026-09-30T12:00:00Z")   // Wednesday 14:00 in Paris
        XCTAssertEqual(DateLabels.time(date("2026-09-30T12:05:00Z"), calendar: paris), "14:05")
        XCTAssertEqual(DateLabels.spokenTime(date("2026-09-30T12:05:00Z"), calendar: paris), "14 h 05")
        XCTAssertEqual(DateLabels.day(date("2026-09-30T06:00:00Z"), now: now, calendar: paris), "Aujourd'hui")
        XCTAssertEqual(DateLabels.day(date("2026-09-29T06:00:00Z"), now: now, calendar: paris), "Hier")
        XCTAssertEqual(DateLabels.day(date("2026-09-28T06:00:00Z"), now: now, calendar: paris), "Lundi 28 septembre")
        XCTAssertEqual(DateLabels.day(date("2025-12-24T06:00:00Z"), now: now, calendar: paris), "Mercredi 24 décembre 2025")
        XCTAssertEqual(DateLabels.listTimestamp(date("2026-09-30T08:00:00Z"), now: now, calendar: paris), "10:00")
        XCTAssertEqual(DateLabels.listTimestamp(date("2026-09-29T08:00:00Z"), now: now, calendar: paris), "Hier")
        XCTAssertEqual(DateLabels.listTimestamp(date("2026-09-26T08:00:00Z"), now: now, calendar: paris), "samedi")
        XCTAssertEqual(DateLabels.listTimestamp(date("2026-09-01T08:00:00Z"), now: now, calendar: paris), "01/09/2026")
    }

    /// F6: the mute end shows its time once (it used to read « Jusqu'à 22:05 22:05 » the same day).
    func testMutedUntilShowsTheTimeOnce() {
        let now = date("2026-09-30T12:00:00Z")   // Wednesday 14:00 in Paris
        XCTAssertEqual(DateLabels.mutedUntil(date("2026-09-30T20:05:00Z"), now: now, calendar: paris), "Jusqu'à 22:05")
        XCTAssertEqual(DateLabels.mutedUntil(date("2026-10-01T04:05:00Z"), now: now, calendar: paris), "Jusqu'à demain, 06:05")
        XCTAssertEqual(DateLabels.mutedUntil(date("2026-10-07T12:00:00Z"), now: now, calendar: paris), "Jusqu'au 7 octobre, 14:00")
        XCTAssertEqual(DateLabels.mutedUntil(date("2027-01-02T12:00:00Z"), now: now, calendar: paris),
                       "Jusqu'au 2 janvier 2027, 13:00")
    }

    func testMemberCountIsSingularForOne() {
        XCTAssertEqual(MessageText.memberCount(1), "1 membre")
        XCTAssertEqual(MessageText.memberCount(4), "4 membres")
    }

    func testRunsSplitOnAuthorTwoMinutesAndDay() {
        let t = date("2026-09-30T10:00:00Z")
        let chronological: [MessageLayout.Item] = [
            .init(authorId: "tom", date: t),
            .init(authorId: "tom", date: t.addingTimeInterval(60)),     // same run
            .init(authorId: "tom", date: t.addingTimeInterval(200)),    // > 2 min after the previous: new run
            .init(authorId: "lea", date: t.addingTimeInterval(210)),    // other author
            .init(authorId: "lea", date: t.addingTimeInterval(86_400)), // next day
        ]
        let positions = MessageLayout.positions(newestFirst: chronological.reversed(), now: t.addingTimeInterval(86_400),
                                                calendar: paris).reversed().map { $0 }
        XCTAssertEqual(positions.map(\.startsRun), [true, false, true, true, true])
        XCTAssertEqual(positions.map(\.endsRun), [false, true, true, true, true])
        XCTAssertEqual(positions.map(\.daySeparator), ["Hier", nil, nil, nil, "Aujourd'hui"])
    }

    func testAMessageDatedBeforeItsPredecessorDoesNotJoinTheRun() {
        let t = date("2026-09-30T10:00:00Z")
        let chronological: [MessageLayout.Item] = [
            .init(authorId: "tom", date: t),
            .init(authorId: "tom", date: t.addingTimeInterval(-30)),   // device clock behind
        ]
        let positions = MessageLayout.positions(newestFirst: chronological.reversed(), now: t, calendar: paris)
        XCTAssertEqual(positions.map(\.startsRun), [true, true])
    }

    func testListPreviewAndAccessibilityAndTyping() {
        let mine = MessagePreview(text: "J'arrive", isMine: true, authorName: "Moi", date: Date(), status: .sent)
        let theirs = MessagePreview(text: "Ok", isMine: false, authorName: "Léa", date: Date(), status: .sent)
        XCTAssertEqual(MessageText.listPreview(mine, isGroup: true), "Toi : J'arrive")
        XCTAssertEqual(MessageText.listPreview(theirs, isGroup: true), "Léa : Ok")
        XCTAssertEqual(MessageText.listPreview(theirs, isGroup: false), "Ok")
        XCTAssertEqual(MessageText.accessibilityLabel(authorName: "Léa", isMine: false, date: date("2026-09-30T12:05:00Z"),
                                                      kind: "text", body: "À quelle heure ?", deleted: false, status: .sent,
                                                      calendar: paris),
                       "Message de Léa, 14 h 05 : À quelle heure ?")
        XCTAssertEqual(MessageText.accessibilityLabel(authorName: nil, isMine: true, date: date("2026-09-30T12:05:00Z"),
                                                      kind: "image", body: "", deleted: false, status: .failed, calendar: paris),
                       "Ton message, 14 h 05 : 📷 Photo. Échec de l'envoi")
        XCTAssertEqual(MessageText.accessibilityLabel(authorName: nil, isMine: true, date: date("2026-09-30T12:05:00Z"),
                                                      kind: "text", body: "Ok", deleted: false, status: .sent,
                                                      receipt: ReadReceipt(readers: 1, audience: 1), calendar: paris),
                       "Ton message, 14 h 05 : Ok. Lu")
        XCTAssertEqual(MessageText.accessibilityLabel(authorName: nil, isMine: true, date: date("2026-09-30T12:05:00Z"),
                                                      kind: "text", body: "Ok", deleted: false, status: .sent,
                                                      receipt: ReadReceipt(readers: 2, audience: 4), calendar: paris),
                       "Ton message, 14 h 05 : Ok. Lu par 2")
        XCTAssertEqual(MessageText.accessibilityLabel(authorName: nil, isMine: true, date: date("2026-09-30T12:05:00Z"),
                                                      kind: "text", body: "Ok", deleted: false, status: .sent,
                                                      receipt: ReadReceipt(readers: 0, audience: 4), calendar: paris),
                       "Ton message, 14 h 05 : Ok")
        XCTAssertEqual(MessageText.viaAgentLabel(authorName: "Martin", isMine: false), "via l’IA de Martin")
        XCTAssertEqual(MessageText.viaAgentLabel(authorName: "Martin", isMine: true), "via ton IA")
        let own = TranslationDTO(kind: "own", from: "fr", to: "en", label: "🌐 Traduit du français",
                                 original: "On se voit samedi ?")
        XCTAssertEqual(MessageText.translationLine(own, showsOriginal: false), "🌐 Traduit du français · Voir l'original")
        XCTAssertEqual(MessageText.translationLine(own, showsOriginal: true), "🌐 Traduit du français · Masquer l'original")
        let quoted = TranslationDTO(kind: "quoted", from: "es", to: "fr",
                                    label: "🌐 Traduction du message de Ana, de l'espagnol", original: nil)
        XCTAssertEqual(MessageText.translationLine(quoted, showsOriginal: false),
                       "🌐 Traduction du message de Ana, de l'espagnol", "no original: the label alone")
        XCTAssertNil(MessageText.typingLine(names: [], botNames: []))
        XCTAssertEqual(MessageText.typingLine(names: [], botNames: ["ia"]), "ia réfléchit…")
        XCTAssertEqual(MessageText.typingLine(names: [], botNames: ["iavener"]), "iavener réfléchit…")
        XCTAssertEqual(MessageText.typingLine(names: [], botNames: ["iada", "ia"]), "iada et ia réfléchissent…")
        XCTAssertEqual(MessageText.typingLine(names: [], botNames: ["iada", "ia", "iapoete"]), "Plusieurs IA réfléchissent…")
        XCTAssertEqual(MessageText.typingLine(names: ["Léa"], botNames: []), "Léa écrit…")
        XCTAssertEqual(MessageText.typingLine(names: ["Léa", "Tom"], botNames: []), "Léa et Tom écrivent…")
        XCTAssertEqual(MessageText.typingLine(names: ["Léa"], botNames: ["ia"]), "Léa et ia écrivent…")
    }
}

/// Reads the app's asset catalog (ios/Bije/Assets.xcassets) and checks WCAG contrast of the brand colors.
final class BrandColorTests: XCTestCase {
    private func colors(_ name: String) throws -> (light: RGB, dark: RGB) {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Bije/Assets.xcassets/\(name).colorset/Contents.json")
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let entries = try XCTUnwrap(json["colors"] as? [[String: Any]])
        func rgb(_ entry: [String: Any]) throws -> RGB {
            let components = try XCTUnwrap((entry["color"] as? [String: Any])?["components"] as? [String: String])
            func channel(_ key: String) throws -> String {
                String(try XCTUnwrap(components[key]).dropFirst(2))   // "0x1F" -> "1F"
            }
            return try XCTUnwrap(RGB(hex: try channel("red") + channel("green") + channel("blue")))
        }
        let light = try XCTUnwrap(entries.first { $0["appearances"] == nil })
        let dark = try XCTUnwrap(entries.first { $0["appearances"] != nil })
        return (try rgb(light), try rgb(dark))
    }

    func testOutgoingBubbleTextIsAAInBothModes() throws {
        let bubble = try colors("BubbleOutgoing")
        XCTAssertGreaterThanOrEqual(Contrast.ratio(.white, bubble.light), Contrast.aaText)
        XCTAssertGreaterThanOrEqual(Contrast.ratio(.white, bubble.dark), Contrast.aaText)
    }

    func testPrimaryWorksForBadgesAndAsTextOnSystemBackground() throws {
        let primary = try colors("BrandPrimary")
        XCTAssertGreaterThanOrEqual(Contrast.ratio(.white, primary.light), Contrast.aaText, "badge, light")
        XCTAssertGreaterThanOrEqual(Contrast.ratio(.white, primary.dark), Contrast.aaText, "badge, dark")
        XCTAssertGreaterThanOrEqual(Contrast.ratio(primary.light, .white), Contrast.aaText, "tinted text on white")
        XCTAssertGreaterThanOrEqual(Contrast.ratio(primary.dark, .black), Contrast.aaText, "tinted text on black")
    }

    /// AccentColor tints text buttons app-wide. Light equals BrandPrimary; dark is a lighter blue
    /// that stays AA as text on grouped cells (#1C1C1E) and on a sheet's elevated cells (#2C2C2E).
    /// Filled controls keep BrandPrimary (white on it is AA, see above).
    func testAccentIsPrimaryInLightAndAATextOnDarkCells() throws {
        let primary = try colors("BrandPrimary")
        let accent = try colors("AccentColor")
        XCTAssertEqual(accent.light, primary.light)
        for background in ["000000", "1C1C1E", "2C2C2E"] {
            XCTAssertGreaterThanOrEqual(Contrast.ratio(accent.dark, try XCTUnwrap(RGB(hex: background))), Contrast.aaText,
                                        "dark accent on \(background)")
        }
    }

    func testBotAvatarGlyphIsVisible() throws {
        let secondary = try colors("BrandSecondary")
        XCTAssertGreaterThanOrEqual(Contrast.ratio(.white, secondary.light), 3, "non-text contrast")
        XCTAssertGreaterThanOrEqual(Contrast.ratio(.white, secondary.dark), 3)
    }

    // The pairs below are the ones the views draw (see Theme.Palette and the views' comments).

    func testFailedIndicatorIsVisibleOnTheOutgoingBubble() throws {
        let failure = try colors("Failure")
        let bubble = try colors("BubbleOutgoing")
        // White disc on the blue bubble, dark-red exclamation on the white disc.
        XCTAssertGreaterThanOrEqual(Contrast.ratio(.white, bubble.light), 3, "disc on bubble, light")
        XCTAssertGreaterThanOrEqual(Contrast.ratio(.white, bubble.dark), 3, "disc on bubble, dark")
        XCTAssertGreaterThanOrEqual(Contrast.ratio(failure.light, .white), Contrast.aaText, "mark on disc, light")
        XCTAssertGreaterThanOrEqual(Contrast.ratio(failure.dark, .white), Contrast.aaText, "mark on disc, dark")
    }

    func testReplyQuoteTextOnTheOutgoingBubbleIsAA() throws {
        let bubble = try colors("BubbleOutgoing")
        // White text on the bubble tinted by the quote's 8 % white overlay.
        for background in [bubble.light, bubble.dark] {
            let tinted = RGB.white.blended(alpha: 0.08, over: background)
            XCTAssertGreaterThanOrEqual(Contrast.ratio(.white, tinted), Contrast.aaText)
        }
    }

    func testBotTagAndInitialsUseLabelColorOnTheirTintAA() throws {
        let secondary = try colors("BrandSecondary")
        let primary = try colors("BrandPrimary")
        // Label color on the system background: black in light mode, white in dark mode.
        let modes: [(label: RGB, background: RGB, secondary: RGB, primary: RGB)] = [
            (.black, .white, secondary.light, primary.light),
            (.white, .black, secondary.dark, primary.dark),
        ]
        for mode in modes {
            let tag = mode.secondary.blended(alpha: 0.18, over: mode.background)   // Theme.Palette.tagTintOpacity
            XCTAssertGreaterThanOrEqual(Contrast.ratio(mode.label, tag), Contrast.aaText, "BotTag")
            let avatar = mode.primary.blended(alpha: 0.15, over: mode.background)  // Theme.Palette.avatarTintOpacity
            XCTAssertGreaterThanOrEqual(Contrast.ratio(mode.label, avatar), Contrast.aaText, "initials")
        }
    }

    func testIncomingFooterAndDeletedTextAreAAOnTheIncomingBubble() throws {
        let bubble = try colors("IncomingBubble")
        let meta = try colors("IncomingMeta")
        XCTAssertGreaterThanOrEqual(Contrast.ratio(meta.light, bubble.light), Contrast.aaText, "light")
        XCTAssertGreaterThanOrEqual(Contrast.ratio(meta.dark, bubble.dark), Contrast.aaText, "dark")
    }

    /// Theme.Palette.secondaryText (IncomingMeta) on plain backgrounds and on grouped cells,
    /// including the elevated dark cell of a sheet (#2C2C2E).
    func testSecondaryTextIsAAOnScreenAndCellBackgrounds() throws {
        let meta = try colors("IncomingMeta")
        XCTAssertGreaterThanOrEqual(Contrast.ratio(meta.light, .white), Contrast.aaText, "light, white")
        XCTAssertGreaterThanOrEqual(Contrast.ratio(meta.light, try XCTUnwrap(RGB(hex: "F2F2F7"))), Contrast.aaText, "light, grouped")
        for background in ["000000", "1C1C1E", "2C2C2E"] {
            XCTAssertGreaterThanOrEqual(Contrast.ratio(meta.dark, try XCTUnwrap(RGB(hex: background))), Contrast.aaText,
                                        "dark, \(background)")
        }
    }

    /// Tinted buttons placed on a grouped screen background (onboarding's « J'ai déjà un compte »):
    /// #F2F2F7 in light, black in dark (the latter is covered above).
    func testPrimaryTextIsAAOnTheLightGroupedBackground() throws {
        let primary = try colors("BrandPrimary")
        XCTAssertGreaterThanOrEqual(Contrast.ratio(primary.light, try XCTUnwrap(RGB(hex: "F2F2F7"))), Contrast.aaText)
    }
}
