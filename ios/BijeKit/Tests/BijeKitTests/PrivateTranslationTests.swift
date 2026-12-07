import GRDB
import XCTest
@testable import BijeKit

/// « Traduire » for me alone (spec 2026-11-04-translate-command-design.md, « Traduction privée »): kept on the device,
/// read with the page, forgotten once the message is edited or deleted; the menu's rule and the errors' texts.
final class PrivateTranslationTests: XCTestCase {
    private var store: Store!
    private let translation = PrivateTranslationDTO(messageId: "m1", to: "fr", from: "en",
                                                    label: "🌐 Traduit de l'anglais", text: "On se voit samedi ?")
    private let languages = [TranslationLanguage(code: "fr", name: "français"),
                             TranslationLanguage(code: "en", name: "anglais")]

    override func setUpWithError() throws {
        store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(messages: [Make.message("m1", in: "g", seq: 1, body: "See you Saturday?"),
                                                         Make.message("m2", in: "g", seq: 2)]), cursor: 10)
    }

    private func page() throws -> [MessageRow] {
        try store.reader.read { db in try Queries.messagePage(db, conversationId: "g", me: Make.me, limit: 50) }
    }

    private func row(_ id: String) throws -> MessageRow? {
        try page().first { $0.message.id == id }
    }

    // MARK: Store

    func testSavedTranslationComesWithThePage() throws {
        try store.savePrivateTranslation(translation, original: "See you Saturday?")
        let translated = try XCTUnwrap(row("m1"))
        XCTAssertEqual(translated.privateTranslation?.translatedText, "On se voit samedi ?")
        XCTAssertEqual(translated.privateTranslation?.label, "🌐 Traduit de l'anglais")
        XCTAssertNil(try row("m2")?.privateTranslation, "only that message")
    }

    func testHideRemovesIt() throws {
        try store.savePrivateTranslation(translation)
        try store.removePrivateTranslation(messageId: "m1")
        XCTAssertNil(try row("m1")?.privateTranslation)
    }

    func testAnEditForgetsIt() throws {
        try store.savePrivateTranslation(translation)
        var edited = Make.message("m1", in: "g", seq: 1, body: "See you Sunday?")
        edited.editedAt = Make.t0
        _ = try store.apply(events: [Make.event(11, .messageUpdated(edited), conversation: "g")], cursor: 11, me: Make.me)
        XCTAssertNil(try row("m1")?.privateTranslation)
        XCTAssertNil(try store.privateTranslation(messageId: "m1"))
    }

    func testADeleteForgetsIt() throws {
        try store.savePrivateTranslation(translation)
        var deleted = Make.message("m1", in: "g", seq: 1, body: "")
        deleted.deletedAt = Make.t0
        _ = try store.apply(events: [Make.event(11, .messageUpdated(deleted), conversation: "g")], cursor: 11, me: Make.me)
        XCTAssertNil(try store.privateTranslation(messageId: "m1"))
    }

    /// A reaction, a read, the same message again (a snapshot, a link card arriving): the translation stays.
    func testTheSameTextKeepsIt() throws {
        var edited = Make.message("m1", in: "g", seq: 1, body: "See you Saturday?")
        edited.editedAt = Make.t0
        _ = try store.apply(events: [Make.event(11, .messageUpdated(edited), conversation: "g")], cursor: 11, me: Make.me)
        try store.savePrivateTranslation(translation)
        // The server writes microseconds, the database keeps milliseconds.
        var again = edited
        again.editedAt = Make.t0.addingTimeInterval(0.000_4)
        _ = try store.apply(events: [Make.event(12, .messageUpdated(again), conversation: "g")], cursor: 12, me: Make.me)
        XCTAssertNotNil(try store.privateTranslation(messageId: "m1"))
        try store.applySnapshot(Make.snapshot(messages: [again]), cursor: 20)
        XCTAssertEqual(try row("m1")?.privateTranslation?.translatedText, "On se voit samedi ?")
    }

    /// An edit during the request: the answer is of the old text, it is not kept.
    func testAnAnswerForAnOlderTextIsDropped() throws {
        try store.savePrivateTranslation(translation, original: "Something else")
        XCTAssertNil(try store.privateTranslation(messageId: "m1"))
        try store.savePrivateTranslation(PrivateTranslationDTO(messageId: "gone", to: "fr", from: nil, label: "🌐",
                                                               text: "x"))
        XCTAssertNil(try store.privateTranslation(messageId: "gone"), "a message not here")
    }

    func testLogoutAndLeavingTheConversationEraseIt() throws {
        try store.savePrivateTranslation(translation)
        _ = try store.apply(events: [Make.event(11, .memberRemoved(MemberRemovedPayload(conversationId: "g",
                                                                                       userId: Make.me)),
                                                conversation: "g")], cursor: 11, me: Make.me)
        XCTAssertNil(try store.privateTranslation(messageId: "m1"))
        try store.applySnapshot(Make.snapshot(messages: [Make.message("m1", in: "g", seq: 1, body: "See you Saturday?")]),
                                cursor: 20)
        try store.savePrivateTranslation(translation)
        try store.wipeAll()
        try store.reader.read { db in XCTAssertEqual(try PrivateTranslationRecord.fetchCount(db), 0) }
    }

    func testEditTolerance() {
        XCTAssertFalse(Store.editChanged(nil, nil))
        XCTAssertTrue(Store.editChanged(nil, Make.t0))
        XCTAssertTrue(Store.editChanged(Make.t0, nil))
        XCTAssertFalse(Store.editChanged(Make.t0, Make.t0.addingTimeInterval(0.000_9)))
        XCTAssertTrue(Store.editChanged(Make.t0, Make.t0.addingTimeInterval(1)))
    }

    // MARK: Menu and bubble

    private func record(kind: String, body: String = "", voice: VoiceDTO? = nil, deleted: Bool = false) -> MessageRecord {
        var dto = Make.message("x", in: "g", seq: 3, body: body, deletedAt: deleted ? Make.t0 : nil)
        dto.kind = kind
        dto.voice = voice
        return MessageRecord(dto)
    }

    func testWhatCanBeTranslated() {
        XCTAssertEqual(PrivateTranslations.text(of: record(kind: "text", body: "Hello")), "Hello")
        XCTAssertEqual(PrivateTranslations.text(of: record(kind: "image", body: "Look")), "Look")
        XCTAssertEqual(PrivateTranslations.text(of: record(kind: "file", body: "The plan")), "The plan")
        XCTAssertNil(PrivateTranslations.text(of: record(kind: "image")), "a photo without caption")
        XCTAssertNil(PrivateTranslations.text(of: record(kind: "text", body: "  \n")))
        XCTAssertEqual(PrivateTranslations.text(of: record(kind: "voice", voice: VoiceDTO(durationMs: 3000, status: "done",
                                                                                           transcript: "Hi there"))),
                       "Hi there")
        XCTAssertNil(PrivateTranslations.text(of: record(kind: "voice", voice: VoiceDTO(durationMs: 3000))),
                     "a transcript still pending")
        XCTAssertNil(PrivateTranslations.text(of: record(kind: "poll", body: "Pizza ?")))
        XCTAssertNil(PrivateTranslations.text(of: record(kind: "bijou", body: "💎 Bijou : Apéro")))
        XCTAssertNil(PrivateTranslations.text(of: record(kind: "system", body: "Léa a rejoint le groupe")))
        XCTAssertNil(PrivateTranslations.text(of: record(kind: "text", body: "Hello", deleted: true)))
    }

    func testTheMenuOffersItOnServerMessagesOnly() throws {
        let sent = try XCTUnwrap(row("m1"))
        XCTAssertTrue(PrivateTranslations.canTranslate(sent))
        var mine = sent
        mine.isMine = true
        XCTAssertTrue(PrivateTranslations.canTranslate(mine), "my own messages too")
        var pending = sent
        pending.message = MessageRecord(pendingClientId: "c1", conversationId: "g", authorId: Make.me, kind: "text",
                                        body: "Hello", replyToId: nil, createdAt: Make.t0, localOrder: 9)
        XCTAssertFalse(PrivateTranslations.canTranslate(pending), "not sent yet")
    }

    func testTheBubbleShowsTheTranslationUntilTheOriginalIsAsked() throws {
        try store.savePrivateTranslation(translation)
        let translated = try XCTUnwrap(row("m1"))
        XCTAssertEqual(PrivateTranslations.shownText(translated, showsOriginal: false), "On se voit samedi ?")
        XCTAssertNil(PrivateTranslations.shownText(translated, showsOriginal: true))
        XCTAssertNil(PrivateTranslations.shownText(try XCTUnwrap(row("m2")), showsOriginal: false))
        let record = try XCTUnwrap(translated.privateTranslation)
        XCTAssertEqual(PrivateTranslations.line(record, showsOriginal: false), "🌐 Traduit de l'anglais · Voir l'original")
        XCTAssertEqual(PrivateTranslations.line(record, showsOriginal: true), "🌐 Traduit de l'anglais · Voir la traduction")
    }

    func testLanguageTitle() {
        XCTAssertEqual(PrivateTranslations.languageTitle(TranslationLanguage(code: "en", name: "anglais")), "Anglais")
        XCTAssertEqual(PrivateTranslations.languageTitle(TranslationLanguage(code: "x", name: "")), "")
    }

    // MARK: Errors

    func testErrorTexts() {
        let unavailable = APIError.http(status: 503, code: "ai_unavailable", message: "")
        XCTAssertEqual(PrivateTranslations.errorMessage(for: unavailable, languages: languages),
                       "Traduction impossible pour l'instant, réessaie plus tard")
        let proxy = APIError.http(status: 504, code: "http_504", message: "")
        XCTAssertEqual(PrivateTranslations.errorMessage(for: proxy, languages: languages),
                       "Traduction impossible pour l'instant, réessaie plus tard")
        let nothing = APIError.http(status: 400, code: "bad_request", message: "nothing to translate in this message")
        XCTAssertEqual(PrivateTranslations.errorMessage(for: nothing, languages: languages), "Rien à traduire dans ce message")
        let already = APIError.http(status: 400, code: "bad_request", message: "this message is already in en")
        XCTAssertEqual(PrivateTranslations.errorMessage(for: already, languages: languages), "Ce message est déjà en anglais")
        XCTAssertEqual(PrivateTranslations.errorMessage(for: already, languages: []), "Ce message est déjà dans cette langue",
                       "the list never read")
        let unknown = APIError.http(status: 400, code: "bad_request", message: "unknown language")
        XCTAssertEqual(PrivateTranslations.errorMessage(for: unknown, languages: languages), "Langue inconnue")
        let older = APIError.http(status: 404, code: "not_found", message: "")
        XCTAssertEqual(PrivateTranslations.errorMessage(for: older, languages: languages), PrivateTranslations.notSupported)
        XCTAssertEqual(PrivateTranslations.errorMessage(for: APIError.transport(.notConnectedToInternet), languages: []),
                       "Pas de connexion au serveur.")
    }
}

/// The session's « Traduire »: the request with the device's language, the answer stored, « 🌐 Traduction… » while it
/// runs, and the languages read once.
@MainActor
final class PrivateTranslationSessionTests: XCTestCase {
    private func makeLive(store: Store, api: FakeAPIClient) -> LiveSession {
        LiveSession(me: Make.me, serverURL: URL(string: "http://localhost:8080")!, store: store, api: api,
                    tokens: InMemoryTokenStore("tok"), socket: FakeSocketClient(), connectivity: ConnectivityMonitor(),
                    networkUpdates: AsyncStream { _ in })
    }

    private func makeStore() throws -> Store {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(messages: [Make.message("m1", in: "g", seq: 1, body: "See you?")]), cursor: 5)
        return store
    }

    func testTranslateStoresTheAnswerAndHideRemovesIt() async throws {
        let store = try makeStore()
        let api = FakeAPIClient()
        let live = makeLive(store: store, api: api)
        api.translateHandler = { id, lang in
            PrivateTranslationDTO(messageId: id, to: lang ?? "fr", from: "en", label: "🌐 Traduit de l'anglais",
                                  text: "On se voit ?")
        }
        try await live.translate(messageId: "m1", into: nil)
        XCTAssertEqual(api.calls.filter { $0.hasPrefix("translate:m1:nil:") }.count, 1, "no language: the device's")
        XCTAssertFalse(live.translations.isTranslating("m1"))
        XCTAssertEqual(try store.privateTranslation(messageId: "m1")?.translatedText, "On se voit ?")
        live.hideTranslation(messageId: "m1")
        XCTAssertNil(try store.privateTranslation(messageId: "m1"))
        try await live.translate(messageId: "m1", into: "es")
        XCTAssertEqual(try store.privateTranslation(messageId: "m1")?.language, "es")
    }

    func testAFailureStoresNothing() async throws {
        let store = try makeStore()
        let api = FakeAPIClient()
        let live = makeLive(store: store, api: api)
        api.translateHandler = { _, _ in throw APIError.http(status: 503, code: "ai_unavailable", message: "") }
        do {
            try await live.translate(messageId: "m1", into: nil)
            XCTFail("the error reaches the screen")
        } catch let error as APIError {
            XCTAssertEqual(error.status, 503)
        }
        XCTAssertNil(try store.privateTranslation(messageId: "m1"))
        XCTAssertFalse(live.translations.isTranslating("m1"))
    }

    /// « Ce message est déjà en anglais » after a plain « Traduire »: the list is read for the language's name.
    func testAlreadyInReadsTheLanguagesForTheName() async throws {
        let api = FakeAPIClient()
        let live = makeLive(store: try makeStore(), api: api)
        api.translateHandler = { _, _ in
            throw APIError.http(status: 400, code: "bad_request", message: "this message is already in en")
        }
        api.languagesResult = .success([TranslationLanguage(code: "en", name: "anglais")])
        do {
            try await live.translate(messageId: "m1", into: nil)
            XCTFail("refused")
        } catch {
            XCTAssertEqual(PrivateTranslations.errorMessage(for: error, languages: live.translations.languages),
                           "Ce message est déjà en anglais")
        }
    }

    func testTheLanguagesAreReadOnce() async throws {
        let api = FakeAPIClient()
        let live = makeLive(store: try makeStore(), api: api)
        api.languagesResult = .success([TranslationLanguage(code: "fr", name: "français")])
        _ = try await live.translationLanguages()
        let languages = try await live.translationLanguages()
        XCTAssertEqual(languages.map(\.code), ["fr"])
        XCTAssertEqual(api.calls.filter { $0 == "languages" }.count, 1)
        XCTAssertEqual(live.translations.languages.map(\.name), ["français"])
    }
}
