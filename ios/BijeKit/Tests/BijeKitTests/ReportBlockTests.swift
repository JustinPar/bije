import XCTest
@testable import BijeKit

/// Reporting a message, blocking a person, the terms of use (#3, docs/superpowers/specs/2026-12-26-report-block-design.md).
@MainActor
final class ReportBlockTests: XCTestCase {
    // MARK: Wire

    func testSettingsReadTheNewFieldsWithDefaultsForAnOlderServer() throws {
        let older = try BijeJSON.decoder().decode(SettingsDTO.self, from: Data(#"{"show_others_styles":false}"#.utf8))
        XCTAssertTrue(older.termsAccepted, "an older server asks nothing")
        XCTAssertEqual(older.blockedUserIds, [])
        XCTAssertTrue(SettingsDTO().termsAccepted, "nothing shown before the first answer")
        let json = #"{"show_others_styles":false,"terms_accepted":false,"blocked_user_ids":["tom","ana"]}"#
        let current = try BijeJSON.decoder().decode(SettingsDTO.self, from: Data(json.utf8))
        XCTAssertFalse(current.termsAccepted)
        XCTAssertEqual(current.blockedUserIds, ["tom", "ana"])
        // Mirrored in the store as JSON: the fields come back.
        let again = try BijeJSON.decoder().decode(SettingsDTO.self, from: try BijeJSON.encoder().encode(current))
        XCTAssertEqual(again, current)
    }

    func testBlockingAddsLastAndUnblockingRemoves() {
        let settings = SettingsDTO(blockedUserIds: ["ana"])
        XCTAssertEqual(settings.settingBlocked("tom", true).blockedUserIds, ["ana", "tom"])
        XCTAssertEqual(settings.settingBlocked("ana", true).blockedUserIds, ["ana"], "idempotent")
        XCTAssertEqual(settings.settingBlocked("ana", false).blockedUserIds, [])
        XCTAssertEqual(settings.settingBlocked("tom", false).blockedUserIds, ["ana"])
    }

    func testSkippedMembersDefaultToNone() throws {
        let old = #"{"conversation":{"id":"g","kind":"group","title":"F","avatar_media_id":null,"last_seq":0,"created_at":"2026-09-28T10:00:00Z"},"members":[]}"#
        XCTAssertEqual(try BijeJSON.decoder().decode(ConversationWithMembers.self, from: Data(old.utf8)).skippedMemberIds, [])
        let new = #"{"conversation":{"id":"g","kind":"group","title":"F","avatar_media_id":null,"last_seq":0,"created_at":"2026-09-28T10:00:00Z"},"members":[],"skipped_member_ids":["tom"]}"#
        XCTAssertEqual(try BijeJSON.decoder().decode(ConversationWithMembers.self, from: Data(new.utf8)).skippedMemberIds, ["tom"])
    }

    func testRequests() throws {
        func json(_ value: some Encodable) throws -> String { String(decoding: try BijeJSON.encoder().encode(value), as: UTF8.self) }
        XCTAssertEqual(try json(RegisterRequest(inviteCode: "c", displayName: "Ana", password: "p", deviceName: nil, acceptedTerms: true)),
                       #"{"accepted_terms":true,"display_name":"Ana","invite_code":"c","password":"p"}"#)
        XCTAssertEqual(try json(RegisterRequest(inviteCode: "c", displayName: "Ana", password: "p", deviceName: nil)),
                       #"{"display_name":"Ana","invite_code":"c","password":"p"}"#, "left out: an older server never sees it")
        XCTAssertEqual(try json(ReportRequest(reason: "Insultes")), #"{"reason":"Insultes"}"#)
        XCTAssertEqual(try json(ReportRequest(reason: nil)), #"{"reason":null}"#)
    }

    func testRoutes() async throws {
        StubURLProtocol.reset()
        StubURLProtocol.handler = { _ in .init(status: 204, body: Data()) }
        let client = HTTPAPIClient(baseURL: URL(string: "http://localhost:8080")!, tokens: InMemoryTokenStore("tok"),
                                   session: StubURLProtocol.session())
        try await client.acceptTerms()
        try await client.blockUser(id: "u1")
        try await client.unblockUser(id: "u1")
        try await client.reportMessage(id: "m1", reason: nil)
        XCTAssertEqual(StubURLProtocol.captured.map { "\($0.httpMethod ?? "") \($0.url?.path ?? "")" },
                       ["PUT /users/me/terms", "PUT /users/u1/block", "DELETE /users/u1/block", "POST /messages/m1/report"])
    }

    func testTheTermsPageIsOnTheServer() {
        XCTAssertEqual(AppConfig.termsURL(for: URL(string: "https://bije.example.org")!).absoluteString,
                       "https://bije.example.org/conditions.html")
    }

    // MARK: Who and what

    func testOnlyAnotherPersonCanBeBlocked() {
        XCTAssertTrue(Blocking.canBlock(UserRecord(Make.user("tom")), me: Make.me))
        XCTAssertFalse(Blocking.canBlock(UserRecord(Make.user(Make.me)), me: Make.me), "not myself")
        XCTAssertFalse(Blocking.canBlock(UserRecord(Make.user(BotUser.id, "ia", kind: "bot")), me: Make.me), "not the AI")
        XCTAssertFalse(Blocking.canBlock(UserRecord(Make.user("app", "bije_app", kind: "system")), me: Make.me), "not bije_app")
        XCTAssertFalse(Blocking.canBlock(UserRecord(UserDTO(id: "gone", displayName: "Compte supprimé", deleted: true)), me: Make.me))
        XCTAssertFalse(Blocking.canBlock(nil, me: Make.me))
    }

    func testReportOffersEverySentMessageOfSomeoneElseButSystemLines() {
        XCTAssertTrue(Blocking.canReport(Make.row(3)))
        XCTAssertFalse(Blocking.canReport(Make.row(3, mine: true)), "not mine")
        XCTAssertFalse(Blocking.canReport(Make.row(3, kind: "system")), "not a system line")
        XCTAssertFalse(Blocking.canReport(Make.row(nil)), "not a send not acknowledged")
        var deleted = Make.row(3)
        deleted.message.deletedAt = Make.t0
        XCTAssertFalse(Blocking.canReport(deleted), "not a deleted message")
        var ai = Make.row(4)
        ai.author = UserRecord(Make.user(BotUser.id, "ia", kind: "bot"))
        XCTAssertTrue(Blocking.canReport(ai), "the AI's messages too")
    }

    func testTheReasonIsTrimmedAndCut() {
        XCTAssertNil(Blocking.reason("  \n "))
        XCTAssertEqual(Blocking.reason("  Insultes "), "Insultes")
        XCTAssertEqual(Blocking.reason(String(repeating: "é", count: 600))?.count, 500)
        // Code points, as the server counts: « é » typed as e + U+0301 is two.
        let decomposed = String(repeating: "e\u{301}", count: 300)
        XCTAssertEqual(decomposed.count, 300)
        XCTAssertEqual(Blocking.reason(decomposed)?.unicodeScalars.count, 500)
        XCTAssertEqual(Blocking.cut(String(repeating: "👍", count: 501)).unicodeScalars.count, 500)
        XCTAssertEqual(Blocking.cut("court"), "court")
    }

    // MARK: Messages and reactions

    func testAGroupMessageOfSomeoneIBlockedIsHidden() {
        let blocked: Set<String> = ["tom"]
        XCTAssertTrue(Blocking.hides(Make.row(3), isGroup: true, blocked: blocked))
        XCTAssertFalse(Blocking.hides(Make.row(3), isGroup: false, blocked: blocked), "a direct conversation keeps its history")
        XCTAssertFalse(Blocking.hides(Make.row(3), isGroup: true, blocked: []))
        XCTAssertFalse(Blocking.hides(Make.row(3, mine: true), isGroup: true, blocked: [Make.me]))
        XCTAssertFalse(Blocking.hides(Make.row(3, kind: "system"), isGroup: true, blocked: blocked), "« Tom a rejoint le groupe » stays")
    }

    func testTheirReactionsGo() {
        let summaries = [
            ReactionSummary(emoji: "👍", reactors: [Reactor(userId: Make.me, reactedAt: Make.t0), Reactor(userId: "tom", reactedAt: Make.t0)],
                            includesMe: true),
            ReactionSummary(emoji: "😂", reactors: [Reactor(userId: "tom", reactedAt: Make.t0)], includesMe: false),
        ]
        let visible = Blocking.visibleReactions(summaries, blocked: ["tom"])
        XCTAssertEqual(visible.map(\.emoji), ["👍"])
        XCTAssertEqual(visible.first?.reactors.map(\.userId), [Make.me])
        XCTAssertEqual(visible.first?.includesMe, true)
        XCTAssertEqual(Blocking.visibleReactions(summaries, blocked: []), summaries)
    }

    func testMaskedMarksTheRowsAndFiltersTheReactions() {
        var mine = Make.row(4, mine: true)
        mine.reactions = [ReactionSummary(emoji: "😂", reactors: [Reactor(userId: "tom", reactedAt: Make.t0)], includesMe: false)]
        let rows = Blocking.masked([mine, Make.row(3)], isGroup: true, blocked: ["tom"])
        XCTAssertEqual(rows.map(\.hiddenAsBlocked), [false, true])
        XCTAssertEqual(rows[0].reactions, [])
        XCTAssertEqual(Blocking.masked([Make.row(3)], isGroup: false, blocked: ["tom"]).map(\.hiddenAsBlocked), [false])
    }

    // MARK: Lists

    func testPeopleListsLeaveThemOut() throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        XCTAssertEqual(try store.reader.read { db in try Queries.directory(db, me: Make.me) }.map(\.id), [BotUser.id, "tom"])
        try store.replaceSettings(SettingsDTO(blockedUserIds: ["tom"]))
        XCTAssertEqual(try store.reader.read { db in try Queries.directory(db, me: Make.me) }.map(\.id), [BotUser.id])
        let members = try XCTUnwrap(try store.reader.read { db in
            try Queries.conversationDetails(db, conversationId: "g", me: Make.me)
        }).members
        XCTAssertEqual(Blocking.mentionable(members, blocked: ["tom"]).map(\.id), [Make.me])
    }

    func testBlockedPeopleByName() throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        try store.replaceSettings(SettingsDTO(blockedUserIds: ["tom", "unknown"]))
        let people = try store.reader.read { db in try Queries.blockedPeople(db) }
        XCTAssertEqual(people.map(\.name), ["Tom", "Personne inconnue"])
        XCTAssertEqual(people.map(\.id), ["tom", "unknown"])
    }

    // MARK: The composer

    func testComposerState() {
        let tom = UserRecord(Make.user("tom"))
        XCTAssertEqual(Blocking.composerState(isGroup: false, other: tom, blocked: ["tom"], refused: false),
                       .blockedByMe(userId: "tom", name: "Tom"))
        XCTAssertEqual(Blocking.composerState(isGroup: false, other: tom, blocked: ["tom"], refused: true),
                       .blockedByMe(userId: "tom", name: "Tom"), "my block says more")
        XCTAssertEqual(Blocking.composerState(isGroup: false, other: tom, blocked: [], refused: true), .cannotWrite)
        XCTAssertEqual(Blocking.composerState(isGroup: false, other: tom, blocked: [], refused: false), .open)
        XCTAssertEqual(Blocking.composerState(isGroup: true, other: nil, blocked: ["tom"], refused: true), .open,
                       "a group never closes")
        XCTAssertEqual(Blocking.composerState(isGroup: false, other: nil, blocked: [], refused: false), .open, "« Toi »")
    }

    func testNoQuickReactionsWhereIBlockedTheOtherPerson() {
        XCTAssertFalse(Blocking.offersReactions(.blockedByMe(userId: "tom", name: "Tom")))
        XCTAssertTrue(Blocking.offersReactions(.open))
        XCTAssertTrue(Blocking.offersReactions(.cannotWrite), "the server may let them through again")
    }

    func testTexts() {
        XCTAssertEqual(Blocking.blockConfirmationTitle("Tom"), "Bloquer Tom ?")
        XCTAssertEqual(Blocking.blockedPeopleHelp, "Une personne bloquée ne peut plus t'écrire en privé ni t'ajouter à un groupe, et ses messages de groupe sont masqués. Elle n'est pas prévenue.")
        XCTAssertEqual(Blocking.termsWelcomeTitle, "Bienvenue sur Bije")
        XCTAssertEqual(Blocking.termsWelcomeSubtitle, "Avant de commencer, trois règles pour que chacun s'y sente bien.")
        XCTAssertEqual(Blocking.termsRules.map(\.title),
                       ["Respecte les autres", "Rien d'illégal ni de choquant", "Signale, bloque"])
        XCTAssertEqual(Blocking.termsRules.map(\.detail), [
            "Pas de haine, de harcèlement ni de menaces.",
            "Aucun contenu sexuel non consenti, violent ou illégal.",
            "Un message signalé est examiné sous 24 h, et son auteur peut être exclu.",
        ])
        XCTAssertEqual(Blocking.termsRules.map(\.symbol), ["person.2.fill", "nosign", "flag.fill"])
        XCTAssertEqual(Blocking.termsAcceptButton, "J'accepte et je continue")
        XCTAssertEqual(Blocking.termsLink, "Lire les conditions d'utilisation")
        XCTAssertEqual(Blocking.reportIntro, "Le message est transmis à l'exploitant du serveur, qui l'examine sous 24 h.")
        XCTAssertEqual(Blocking.reportSheetTitle, "Signaler ce message")
    }

    func testMessages() {
        XCTAssertEqual(UserFacingError.message(for: APIError.http(status: 403, code: "blocked", message: "blocked")),
                       "Tu ne peux pas écrire dans cette conversation.")
        XCTAssertEqual(UserFacingError.addMemberMessage(for: APIError.http(status: 403, code: "blocked", message: "blocked")),
                       "Tu ne peux pas ajouter cette personne.")
        XCTAssertEqual(UserFacingError.message(for: ReportFailure.messageGone), "Ce message n'existe plus.")
        XCTAssertEqual(UserFacingError.message(for: FeatureUnavailable.moderation),
                       "Ton serveur ne gère pas encore cette fonction. Réessaie après sa mise à jour.")
        XCTAssertEqual(Blocking.blockedByMeText("Tom"), "Tu as bloqué Tom.")
    }

    // MARK: The session

    func testBlockingShowsAtOnceAndGoesBackOnARefusal() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        let api = FakeAPIClient()
        let live = makeLive(store: store, api: api)
        try await live.setBlocked(true, userId: "tom")
        XCTAssertEqual(api.calls, ["block:tom"])
        let blocked207 = try await store.reader.read { db in try Queries.blockedUserIds(db) }
        XCTAssertEqual(blocked207, ["tom"])

        api.voidResult = .failure(APIError.http(status: 400, code: "bad_request", message: "not a person"))
        do {
            try await live.setBlocked(false, userId: "tom")
            XCTFail("expected the refusal")
        } catch {}
        let blocked214 = try await store.reader.read { db in try Queries.blockedUserIds(db) }
        XCTAssertEqual(blocked214, ["tom"], "put back")

        api.voidResult = .failure(APIError.http(status: 404, code: "not_found", message: "no route"))
        do {
            try await live.setBlocked(true, userId: "ana")
            XCTFail("expected the refusal")
        } catch {
            XCTAssertEqual(error as? FeatureUnavailable, .moderation, "an older server")
        }
        let blocked223 = try await store.reader.read { db in try Queries.blockedUserIds(db) }
        XCTAssertEqual(blocked223, ["tom"])
    }

    func testUnblockingOpensAComposerARefusalClosed() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        let live = makeLive(store: store, api: FakeAPIClient())
        live.writeRefusals.refused("d")
        XCTAssertTrue(live.writeRefusals.contains("d"))
        try await live.setBlocked(false, userId: "tom")
        XCTAssertFalse(live.writeRefusals.contains("d"))
    }

    func testReportSendsTheReasonThenBlocks() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        let api = FakeAPIClient()
        let live = makeLive(store: store, api: api)
        try await live.report(messageId: "m1", reason: "  ", alsoBlock: nil)
        try await live.report(messageId: "m2", reason: " Spam ", alsoBlock: "tom")
        XCTAssertEqual(api.calls, ["report:m1", "report:m2", "block:tom"])
        XCTAssertEqual(api.reportReasons, [nil, "Spam"])
        let blocked245 = try await store.reader.read { db in try Queries.blockedUserIds(db) }
        XCTAssertEqual(blocked245, ["tom"])
    }

    func testARefusedReportBlocksNobody() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        let api = FakeAPIClient()
        api.voidResult = .failure(APIError.http(status: 403, code: "not_member", message: "not a member"))
        let live = makeLive(store: store, api: api)
        do {
            try await live.report(messageId: "m1", reason: "", alsoBlock: "tom")
            XCTFail("expected the refusal")
        } catch {}
        XCTAssertEqual(api.calls, ["report:m1"])
        let blocked259 = try await store.reader.read { db in try Queries.blockedUserIds(db) }
        XCTAssertEqual(blocked259, [])
    }

    /// Both a message the server no longer has and a route an older server lacks are 404 `not_found`.
    func testA404OnReportTellsAGoneMessageFromAnOlderServer() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        let api = FakeAPIClient()
        let live = makeLive(store: store, api: api)
        api.voidResult = .failure(APIError.http(status: 404, code: "not_found", message: "message not found"))
        do {
            try await live.report(messageId: "m1", reason: "", alsoBlock: "tom")
            XCTFail("expected the refusal")
        } catch {
            XCTAssertEqual(error as? ReportFailure, .messageGone)
        }
        for message in ["no route", ""] {
            api.voidResult = .failure(APIError.http(status: 404, code: "not_found", message: message))
            do {
                try await live.report(messageId: "m1", reason: "", alsoBlock: nil)
                XCTFail("expected the refusal")
            } catch {
                XCTAssertEqual(error as? FeatureUnavailable, .moderation, "an older server: \(message)")
            }
        }
        let blocked284 = try await store.reader.read { db in try Queries.blockedUserIds(db) }
        XCTAssertEqual(blocked284, [])
    }

    /// « Bloquer aussi » refused after the report went through: the report stands, only the block is said to fail.
    func testABlockFailingAfterTheReportKeepsTheReport() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        let api = FakeAPIClient()
        api.blockResult = .failure(APIError.transport(.notConnectedToInternet))
        let live = makeLive(store: store, api: api)
        let outcome = try await live.report(messageId: "m1", reason: "Spam", alsoBlock: "tom")
        XCTAssertEqual(api.calls, ["report:m1", "block:tom"], "the report is not sent again")
        let blockError = try XCTUnwrap(outcome.blockError)
        XCTAssertTrue(blockError.hasPrefix("Le blocage a échoué. "))
        let blocked298 = try await store.reader.read { db in try Queries.blockedUserIds(db) }
        XCTAssertEqual(blocked298, [], "put back")
        let second = try await live.report(messageId: "m2", reason: "", alsoBlock: nil)
        XCTAssertNil(second.blockError)
    }

    func testAcceptingTheTermsClosesTheSheetAtOnce() async throws {
        let store = try Store.inMemory()
        try store.replaceSettings(SettingsDTO(termsAccepted: false))
        let api = FakeAPIClient()
        let live = makeLive(store: store, api: api)
        try await live.acceptTerms()
        XCTAssertEqual(api.calls, ["acceptTerms"])
        let settings309 = try await store.reader.read { db in try Queries.settings(db) }
        XCTAssertTrue(settings309.termsAccepted)
    }

    func testRegisteringSendsTheAcceptedTerms() async throws {
        let deps = SessionDependencyRecorder()
        deps.api.sessionResult = .success(SessionResponse(token: String(repeating: "a", count: 64),
                                                          user: Make.user(Make.me, "Moi"), deviceId: "dev1"))
        let controller = SessionController(store: try Store.inMemory(), tokens: InMemoryTokenStore(),
                                           dependencies: deps.dependencies)
        try await controller.register(serverURL: URL(string: "http://localhost:8080")!, invite: "9f86d081884c7d65",
                                      displayName: "Moi",
                                      password: "12345678", deviceName: nil, acceptedTerms: true)
        XCTAssertEqual(deps.api.registerRequests.first?.acceptedTerms, true)
        controller.endSession()
    }

    private func makeLive(store: Store, api: FakeAPIClient) -> LiveSession {
        LiveSession(me: Make.me, serverURL: URL(string: "http://localhost:8080")!, store: store, api: api,
                    tokens: InMemoryTokenStore("tok"), socket: FakeSocketClient(), connectivity: ConnectivityMonitor(),
                    networkUpdates: AsyncStream { _ in })
    }
}
