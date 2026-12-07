import XCTest
@testable import BijeKit

final class SlashCommandsTests: XCTestCase {
    /// The server's list (`contract/fixtures/commands.json`), in its order.
    private var fixtureCommands: [SlashCommand] {
        get throws { try Fixture.decode([SlashCommand].self, "commands") }
    }

    private struct Cases: Decodable {
        struct Parse: Decodable { let text: String; let command: String?; let arg: String? }
        struct Menu: Decodable { let text: String; let names: [String] }
        let parse: [Parse]
        let menu: [Menu]
    }

    private func cases() throws -> Cases {
        let url = Fixture.directory.deletingLastPathComponent().appendingPathComponent("cases/commands.json")
        return try JSONDecoder().decode(Cases.self, from: Data(contentsOf: url))
    }

    /// Shared cases (`contract/cases/commands.json`, read by the server and every client).
    func testSharedParseCases() throws {
        let parse = try cases().parse
        let commands = try fixtureCommands
        XCTAssertFalse(parse.isEmpty)
        for item in parse {
            let parsed = SlashCommands.parse(item.text)
            XCTAssertEqual(parsed?.name, item.command, item.text)
            let fromList = SlashCommands.parse(item.text, commands: commands)
            XCTAssertEqual(fromList?.name, item.command, item.text)
            if let arg = item.arg {
                XCTAssertEqual(parsed?.arg, arg, item.text)
                XCTAssertEqual(fromList?.arg, arg, item.text)
            }
        }
    }

    func testSharedMenuCases() throws {
        let menu = try cases().menu
        let commands = try fixtureCommands
        XCTAssertFalse(menu.isEmpty)
        for item in menu {
            XCTAssertEqual(SlashCommands.menu(item.text, commands: commands).map(\.name), item.names, item.text)
            // The menu's anchor is where the « / » of the word is, like the « @ » list's.
            if !item.names.isEmpty, let query = SlashCommands.query(in: item.text)?.query {
                let anchor = try XCTUnwrap(SuggestionMenuState.anchor(text: item.text, query: query))
                XCTAssertEqual(Array(item.text)[anchor], "/", item.text)
            }
        }
    }

    func testParseFollowsTheListGiven() {
        XCTAssertEqual(SlashCommands.parse("/des 6", names: ["des"])?.arg, "6")
        XCTAssertNil(SlashCommands.parse("/qui", names: []))
    }

    func testShortcutsTheAppCannotOpenAreHidden() throws {
        let list = try fixtureCommands + [SlashCommand(name: "photo", usage: "", description: "", kind: "app"),
                               SlashCommand(name: "x", usage: "", description: "", kind: "future")]
        XCTAssertEqual(SlashCommands.shown(list).map(\.name),
                       ["qui", "rappel", "rappelperso", "rappelatous", "traduire", "reecrire", "sondage", "bijou"])
    }

    func testCompleteReplacesTheWordWithTheNameAndASpace() throws {
        let commands = try fixtureCommands
        XCTAssertEqual(SlashCommands.complete("/ra", with: commands[1]), "/rappel ")
        XCTAssertEqual(SlashCommands.complete("/", with: commands[0]), "/qui ")
        XCTAssertEqual(SlashCommands.complete("Qui vient ? /s", with: commands[6]), "Qui vient ? /sondage ")
        XCTAssertEqual(SlashCommands.complete("On mange où ?\n/", with: commands[7]), "On mange où ?\n/bijou ")
        XCTAssertEqual(SlashCommands.complete("/t", with: commands[4]), "/traduire ")
        XCTAssertEqual(SlashCommands.complete("sans commande", with: commands[0]), "sans commande")
    }

    func testUsageErrorNamesTheCommandAndItsUsage() throws {
        let commands = try fixtureCommands
        XCTAssertEqual(SlashCommands.usageError(for: "/REMIND 2h", commands: commands),
                       "Commande incomplète\u{00A0}: /rappel <quand> <texte>")
        XCTAssertNil(SlashCommands.usageError(for: "/quiz", commands: commands))
        XCTAssertNil(SlashCommands.usageError(for: "/remind 2h", commands: []))
    }

    func testTheAppHandlesTheShortcutsAndTwoReminders() {
        XCTAssertEqual(SlashCommands.appShortcuts, ["sondage", "bijou", "rappelperso"])
        XCTAssertEqual(SlashCommands.reminderRoutes, ["rappel", "rappelperso"])
        XCTAssertEqual(SlashCommands.parse("/remind 2h x")?.name, "rappel", "the alias goes to the reminders too")
        XCTAssertEqual(SlashCommands.parse("/rappelatous 2h x")?.name, "rappelatous", "sent as a message")
    }

    func testReminderErrors() throws {
        let commands = try fixtureCommands
        func http(_ message: String) -> APIError { .http(status: 400, code: "bad_request", message: message) }
        XCTAssertEqual(SlashCommands.reminderError(http("too many pending reminders"), text: "/rappel 2h x",
                                                   commands: commands), "Tu as déjà 50 rappels en attente.")
        XCTAssertEqual(SlashCommands.reminderError(http("usage: /rappel <délai ou date> <texte>"),
                                                   text: "/rappelperso demain", commands: commands),
                       "Commande incomplète\u{00A0}: /rappelperso <quand> <texte>")
        XCTAssertEqual(SlashCommands.reminderError(http("usage"), text: "/remind 2h", commands: []),
                       "Commande incomplète\u{00A0}: /rappel", "no list yet: the name alone")
        XCTAssertEqual(SlashCommands.reminderError(APIError.transport(.notConnectedToInternet), text: "/rappel 2h x",
                                                   commands: commands), "Rappel impossible hors ligne.")
        XCTAssertEqual(SlashCommands.reminderError(APIError.transport(.timedOut), text: "/rappel 2h x",
                                                   commands: commands), "Rappel impossible hors ligne.")
    }

    func testReminderLabels() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        let now = try XCTUnwrap(Timestamp.parse("2026-10-23T10:00:00Z"))
        let due = try XCTUnwrap(Timestamp.parse("2026-10-27T07:00:00Z"))
        XCTAssertEqual(SlashCommands.reminderScheduled(due, now: now, calendar: calendar),
                       "⏰ Rappel programmé pour le 27 octobre à 8 h 00")
        let later = try XCTUnwrap(Timestamp.parse("2027-01-04T07:30:00Z"))
        XCTAssertEqual(DateLabels.due(later, now: now, calendar: calendar), "le 4 janvier 2027 à 8 h 30")
        XCTAssertEqual(SlashCommands.reminderKindLabel("shared"), "Pour la conversation")
        XCTAssertEqual(SlashCommands.reminderKindLabel("personal"), "Pour toi seul")
        XCTAssertEqual(SlashCommands.reminderKindLabel("quoted"), "Message cité")
        XCTAssertEqual(SlashCommands.reminderKindLabel("future"), "")
    }

    /// `/traduire`, `/reecrire` and their aliases: at the very start only, like the reminders.
    func testTranslationsAreKnownAtTheStartOnly() throws {
        let commands = try fixtureCommands
        XCTAssertTrue(SlashCommands.startOnly.isSuperset(of: SlashCommands.translations))
        for text in ["/traduire anglais Salut", "/translate en", "/reecrire es Hola", "/réécrire de Hallo",
                     "/REWRITE it Ciao"] {
            XCTAssertTrue(SlashCommands.isTranslation(text), text)
            XCTAssertTrue(SlashCommands.isTranslation(text, commands: commands), text)
        }
        XCTAssertFalse(SlashCommands.isTranslation("salut /traduire anglais"))
        XCTAssertFalse(SlashCommands.isTranslation("/qui traduit ?"))
        XCTAssertFalse(SlashCommands.isTranslation("//traduire anglais"))
        XCTAssertEqual(SlashCommands.menu("/re", commands: commands).map(\.name), ["reecrire"])
        XCTAssertEqual(SlashCommands.menu("/rew", commands: commands).map(\.name), [], "an alias is never offered")
    }

    func testTranslationRefusals() throws {
        let commands = try fixtureCommands
        func http(_ status: Int, _ code: String, _ message: String = "") -> APIError {
            .http(status: status, code: code, message: message)
        }
        let unavailable = "Traduction impossible pour l'instant, réessaie plus tard"
        XCTAssertEqual(SlashCommands.refusal(for: "/traduire anglais Salut", error: http(503, "ai_unavailable"),
                                             commands: commands), unavailable)
        XCTAssertEqual(SlashCommands.refusal(for: "/rewrite en Salut", error: http(504, "ai_timeout"),
                                             commands: []), unavailable, "without the list too")
        XCTAssertNil(SlashCommands.refusal(for: "Salut", error: http(503, "ai_unavailable"), commands: commands))
        XCTAssertNil(SlashCommands.refusal(for: "/qui", error: http(503, "ai_unavailable"), commands: commands))
        XCTAssertEqual(SlashCommands.refusal(for: "/traduire klingon Salut",
                                             error: http(400, "bad_request", "unknown language"), commands: commands),
                       "Langue inconnue. Exemple\u{00A0}: /traduire anglais <texte>")
        XCTAssertEqual(SlashCommands.refusal(for: "/rewrite klingon Salut",
                                             error: http(400, "bad_request", "unknown language"), commands: commands),
                       "Langue inconnue. Exemple\u{00A0}: /reecrire anglais <texte>", "the command typed, by its name")
        XCTAssertEqual(SlashCommands.refusal(for: "/reecrire klingon Salut",
                                             error: http(400, "bad_request", "unknown language"), commands: []),
                       "Langue inconnue. Exemple\u{00A0}: /reecrire anglais <texte>", "without the list too")
        XCTAssertEqual(SlashCommands.refusal(for: "/traduire anglais Salut", error: http(504, "http_504"),
                                             commands: commands), unavailable, "a 504 without its JSON body")
        XCTAssertNil(SlashCommands.refusal(for: "Salut", error: http(504, "http_504"), commands: commands))
        XCTAssertEqual(SlashCommands.refusal(for: "/traduire", error: http(400, "bad_request", "usage"),
                                             commands: commands),
                       "Commande incomplète\u{00A0}: /traduire <langue> [texte]")
        XCTAssertEqual(SlashCommands.refusal(for: "/translate en", error: http(400, "bad_request", "usage"),
                                             commands: commands),
                       "Commande incomplète\u{00A0}: /traduire <langue> [texte]")
        XCTAssertEqual(SlashCommands.refusal(for: "/reecrire anglais", error: http(400, "bad_request", "usage"),
                                             commands: commands),
                       "Commande incomplète\u{00A0}: /reecrire <langue> <texte>")
        XCTAssertEqual(SlashCommands.refusal(for: "/traduire", error: http(400, "bad_request",
                                                                          "nothing to translate in this message"),
                                             commands: commands), "Rien à traduire dans ce message")
        XCTAssertEqual(SlashCommands.refusal(for: "/traduire", error: http(400, "bad_request",
                                                                          "this message is already in fr"),
                                             commands: commands), "Ce message est déjà dans cette langue")
        XCTAssertEqual(SlashCommands.refusal(for: "/rappelatous 2h x",
                                             error: http(400, "bad_request", "too many pending reminders"),
                                             commands: commands), "Tu as déjà 50 rappels en attente.")
        XCTAssertNil(SlashCommands.refusal(for: "Salut", error: http(400, "bad_request", "too long"), commands: commands))
    }

    func testAliasesAreOptionalAndNeverOffered() throws {
        let commands = try fixtureCommands
        let json = #"{"name":"qui","usage":"","description":"","kind":"server"}"#
        XCTAssertEqual(try BijeJSON.decoder().decode(SlashCommand.self, from: Data(json.utf8)).aliases, [])
        XCTAssertEqual(SlashCommands.menu("/rem", commands: commands).map(\.name), [])
        XCTAssertEqual(SlashCommands.parse("/REMIND 2h x", commands: commands)?.name, "rappel")
    }

    func testTheListDecodes() throws {
        let commands = try fixtureCommands
        let json = #"[{"name":"qui","usage":"[question]","description":"Tire quelqu'un au sort dans la conversation","kind":"server"}]"#
        let decoded = try BijeJSON.decoder().decode([SlashCommand].self, from: Data(json.utf8))
        XCTAssertEqual(decoded, [commands[0]])
    }
}

@MainActor
final class SlashCommandSessionTests: XCTestCase {
    private var store: Store!
    private var api: FakeAPIClient!
    private var live: LiveSession!

    private let remind = SlashCommand(name: "rappel", usage: "<délai> <texte>",
                                      description: "Fait revenir ce message dans la conversation plus tard", kind: "server",
                                      aliases: ["remind"])

    override func setUp() async throws {
        store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(lastSeq: 12, myLastRead: 0), cursor: 5)
        api = FakeAPIClient()
        live = LiveSession(me: Make.me, serverURL: URL(string: "http://localhost:8080")!, store: store, api: api,
                           tokens: InMemoryTokenStore("tok"), socket: FakeSocketClient(), connectivity: ConnectivityMonitor(),
                           networkUpdates: AsyncStream { _ in })
    }

    override func tearDown() async throws {
        live.stop()
    }

    func testTheListIsReadAfterASyncAndUntilItWorked() async throws {
        api.commandsResults = [.failure(APIError.transport(.notConnectedToInternet)), .success([remind])]
        await live.syncNow()
        await waitUntil("first read") { self.api.calls.filter { $0 == "commands" }.count == 1 }
        XCTAssertTrue(live.slash.commands.isEmpty)
        await live.syncNow()
        await waitUntil("list read") { self.live.slash.commands == [self.remind] }
        await live.syncNow()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(api.calls.filter { $0 == "commands" }.count, 2)
    }

    func testAnOlderServerHasNoCommands() async throws {
        await live.syncNow()
        await live.syncNow()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(live.slash.commands.isEmpty)
        XCTAssertEqual(api.calls.filter { $0 == "commands" }.count, 1)
    }

    func testAnIncompleteCommandComesBackToItsConversation() async throws {
        api.commandsResults = [.success([remind])]
        await live.syncNow()
        await waitUntil("list read") { !self.live.slash.commands.isEmpty }
        api.sendHandler = { _, _ in throw APIError.http(status: 400, code: "bad_request", message: "usage") }
        live.sendText("/remind 2h", in: "g", replyTo: nil)
        await waitUntil("refused") { self.live.slash.rejected != nil }
        XCTAssertNil(live.takeRejectedCommand(in: "other"))
        let rejected = try XCTUnwrap(live.takeRejectedCommand(in: "g"))
        XCTAssertEqual(rejected.text, "/remind 2h")
        XCTAssertEqual(rejected.message, "Commande incomplète\u{00A0}: /rappel <délai> <texte>")
        XCTAssertNil(live.slash.rejected)
        XCTAssertEqual(try failedCount(), 1, "kept failed until the text is back in the field")
        live.putBack(rejected)
        XCTAssertEqual(try failedCount(), 0)
    }

    private func failedCount() throws -> Int {
        try store.reader.read { db in try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM outbox") ?? 0 }
    }

    func testTheReminderLimitHasItsOwnMessage() async throws {
        api.commandsResults = [.success([remind])]
        await live.syncNow()
        await waitUntil("list read") { !self.live.slash.commands.isEmpty }
        api.sendHandler = { _, _ in
            throw APIError.http(status: 400, code: "bad_request", message: "too many pending reminders")
        }
        live.sendText("/remind 2h Appeler", in: "g", replyTo: nil)
        await waitUntil("refused") { self.live.slash.rejected != nil }
        XCTAssertEqual(live.slash.rejected?.message, "Tu as déjà 50 rappels en attente.")
    }

    func testATranslationTheAiCannotMakeComesBackToTheField() async throws {
        api.commandsResults = [.success([remind])]
        await live.syncNow()
        await waitUntil("list read") { !self.live.slash.commands.isEmpty }
        api.sendHandler = { _, _ in throw APIError.http(status: 503, code: "ai_unavailable", message: "ai busy") }
        live.sendText("/traduire anglais On se voit samedi ?", in: "g", replyTo: nil)
        await waitUntil("refused") { self.live.slash.rejected != nil }
        let rejected = try XCTUnwrap(live.takeRejectedCommand(in: "g"))
        XCTAssertEqual(rejected.text, "/traduire anglais On se voit samedi ?")
        XCTAssertNil(rejected.replyToId)
        XCTAssertEqual(rejected.message, "Traduction impossible pour l'instant, réessaie plus tard")
        XCTAssertEqual(try failedCount(), 1)
    }

    /// `/traduire anglais` in reply translates the quoted message: refused, it comes back with that message, or
    /// resending it from the field would be « Commande incomplète ».
    func testATranslationInReplyComesBackWithItsMessage() async throws {
        api.sendHandler = { _, _ in throw APIError.http(status: 503, code: "ai_unavailable", message: "ai busy") }
        live.sendText("/traduire anglais", in: "g", replyTo: "m1")
        await waitUntil("refused") { self.live.slash.rejected != nil }
        let rejected = try XCTUnwrap(live.takeRejectedCommand(in: "g"))
        XCTAssertEqual(rejected.text, "/traduire anglais")
        XCTAssertEqual(rejected.replyToId, "m1")
        XCTAssertEqual(rejected.message, "Traduction impossible pour l'instant, réessaie plus tard")
    }

    func testAnOrdinaryRefusalIsNotACommand() async throws {
        api.commandsResults = [.success([remind])]
        await live.syncNow()
        await waitUntil("list read") { !self.live.slash.commands.isEmpty }
        api.sendHandler = { _, _ in throw APIError.http(status: 400, code: "bad_request", message: "too long") }
        live.sendText("/remindme demain", in: "g", replyTo: nil)
        await waitUntil("sent") { self.api.sentRequests.count == 1 }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertNil(live.slash.rejected)
    }
}

final class RemindAtLabelTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        return calendar
    }

    func testThisYearHasNoYear() throws {
        let date = try XCTUnwrap(Timestamp.parse("2026-10-22T10:18:00Z"))
        let now = try XCTUnwrap(Timestamp.parse("2026-10-21T22:00:00Z"))
        XCTAssertEqual(DateLabels.remindAt(date, now: now, calendar: calendar), "⏰ Reviendra le 22 octobre à 12 h 18")
    }

    func testAnotherYearShowsIt() throws {
        let date = try XCTUnwrap(Timestamp.parse("2027-01-03T08:05:00Z"))
        let now = try XCTUnwrap(Timestamp.parse("2026-10-21T22:00:00Z"))
        XCTAssertEqual(DateLabels.remindAt(date, now: now, calendar: calendar), "⏰ Reviendra le 3 janvier 2027 à 9 h 05")
    }

    func testTheFieldDecodesAndIsOptional() throws {
        let base = #"{"id":"m","conversation_id":"c","seq":1,"author_id":"u","kind":"text","body":"x","#
            + #""created_at":"2026-10-21T10:00:00Z""#
        let decoder = BijeJSON.decoder()
        XCTAssertNil(try decoder.decode(MessageDTO.self, from: Data((base + "}").utf8)).remindAt)
        XCTAssertNil(try decoder.decode(MessageDTO.self, from: Data((base + #","remind_at":null}"#).utf8)).remindAt)
        let set = try decoder.decode(MessageDTO.self, from: Data((base + #","remind_at":"2027-10-21T12:30:00Z"}"#).utf8))
        XCTAssertEqual(set.remindAt, Timestamp.parse("2027-10-21T12:30:00Z"))
    }

    func testTheStoreKeepsIt() throws {
        let store = try Store.inMemory()
        let date = try XCTUnwrap(Timestamp.parse("2027-10-21T12:30:00Z"))
        let message = MessageDTO(id: "m", conversationId: "g", seq: 1, authorId: "u", body: "x",
                                 createdAt: date.addingTimeInterval(-3600), remindAt: date)
        try store.writer.write { db in try MessageRecord(message).insert(db) }
        let read = try store.reader.read { db in try MessageRecord.fetchOne(db, key: "m") }
        XCTAssertEqual(read?.remindAt, date)
    }
}

/// The three reminders (#285) and the Bijou draft (#319), seen from the session.
@MainActor
final class ReminderSessionTests: XCTestCase {
    private var store: Store!
    private var api: FakeAPIClient!
    private var live: LiveSession!

    private let reminder = ReminderDTO(id: "r1", conversationId: "g", kind: "personal", text: "Appeler le plombier",
                                       dueAt: Date(timeIntervalSince1970: 2_000_000_000),
                                       createdAt: Date(timeIntervalSince1970: 1_999_000_000))

    override func setUp() async throws {
        store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(lastSeq: 12, myLastRead: 0), cursor: 5)
        api = FakeAPIClient()
        live = LiveSession(me: Make.me, serverURL: URL(string: "http://localhost:8080")!, store: store, api: api,
                           tokens: InMemoryTokenStore("tok"), socket: FakeSocketClient(), connectivity: ConnectivityMonitor(),
                           networkUpdates: AsyncStream { _ in })
    }

    override func tearDown() async throws {
        live.stop()
    }

    func testAReminderGoesToTheServerWithTheTextAsTyped() async throws {
        let reminder = reminder
        api.reminderHandler = { _, _ in reminder }
        let set = try await live.scheduleReminder(text: "/rappelperso demain Appeler le plombier", in: "g", replyTo: "m1")
        XCTAssertEqual(set, reminder)
        XCTAssertTrue(api.calls.contains("reminder:g"))
        let request = try XCTUnwrap(api.reminderRequests.first)
        XCTAssertEqual(request.text, "/rappelperso demain Appeler le plombier")
        XCTAssertEqual(request.replyToId, "m1")
        XCTAssertFalse(request.clientId.isEmpty)
        let outbox = try await store.reader.read { db in try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM outbox") ?? 0 }
        XCTAssertEqual(outbox, 0, "never through the outbox")
        XCTAssertTrue(api.sentRequests.isEmpty, "no message")
    }

    func testTheRequestHasTheContractKeys() throws {
        let data = try BijeJSON.encoder().encode(ReminderRequest(clientId: "c1", text: "/rappel 2h x", replyToId: "m1"))
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: String])
        XCTAssertEqual(json, ["client_id": "c1", "text": "/rappel 2h x", "reply_to_id": "m1"])
    }

    func testOfflineNothingIsSent() async throws {
        live.connectivity.report(success: false, at: Date().addingTimeInterval(-10))
        live.connectivity.tick()
        XCTAssertTrue(live.connectivity.isOffline)
        do {
            _ = try await live.scheduleReminder(text: "/rappel 2h Appeler", in: "g", replyTo: nil)
            XCTFail("offline")
        } catch {
            XCTAssertEqual(SlashCommands.reminderError(error, text: "/rappel 2h Appeler", commands: []),
                           "Rappel impossible hors ligne.")
        }
        XCTAssertTrue(api.reminderRequests.isEmpty)
    }

    func testARefusalIsThrownForTheField() async throws {
        api.reminderHandler = { _, _ in
            throw APIError.http(status: 400, code: "bad_request", message: "too many pending reminders")
        }
        do {
            _ = try await live.scheduleReminder(text: "/rappel 2h Appeler", in: "g", replyTo: nil)
            XCTFail("refused")
        } catch {
            XCTAssertEqual(SlashCommands.reminderError(error, text: "/rappel 2h Appeler", commands: []),
                           "Tu as déjà 50 rappels en attente.")
        }
    }

    func testMyRemindersAndDeletingOne() async throws {
        let list = try Fixture.decode([ReminderDTO].self, "reminders")
        api.remindersResult = .success(list)
        let loaded = try await live.loadReminders()
        XCTAssertEqual(loaded, list)
        try await live.deleteReminder(id: "f0000000-0000-4000-8000-000000000002")
        XCTAssertTrue(api.calls.contains("deleteReminder:f0000000-0000-4000-8000-000000000002"))
        api.voidResult = .failure(APIError.http(status: 404, code: "not_found", message: "not found"))
        try await live.deleteReminder(id: "gone")
        api.voidResult = .failure(APIError.transport(.notConnectedToInternet))
        do {
            try await live.deleteReminder(id: "r")
            XCTFail("offline")
        } catch {}
    }

    func testTheBijouDraftAndItsFallback() async throws {
        let draft = try Fixture.decode(BijouDraftDTO.self, "bijou_draft")
        api.bijouDraftResult = .success(draft)
        let found = await live.bijouDraft(for: "Soirée chez Max /bijou samedi 20h")
        XCTAssertEqual(found, draft)
        XCTAssertEqual(api.bijouDraftTexts, ["Soirée chez Max /bijou samedi 20h"], "the whole text")
        api.bijouDraftResult = .failure(APIError.transport(.timedOut))
        let missing = await live.bijouDraft(for: "/bijou x")
        XCTAssertNil(missing)
    }
}
