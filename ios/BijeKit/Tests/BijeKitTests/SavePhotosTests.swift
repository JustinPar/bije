import GRDB
import XCTest
@testable import BijeKit

/// Saving photos (spec 2026-10-20-media-links-files-design.md): the shared rules, « Déjà enregistrée » (this
/// device's own table), the conversation's choice, and the photos that save themselves as they arrive.
@MainActor
final class SavePhotosTests: XCTestCase {
    // MARK: Shared rules (`contract/cases/save_photos.json`)

    private struct Cases: Decodable {
        struct Message: Decodable {
            let kind: String
            let fromMe: Bool
            let deleted: Bool
            let media: Bool
            let animated: Bool

            var item: SavePhotos.Item {
                SavePhotos.Item(kind: kind, fromMe: fromMe, deleted: deleted, hasMedia: media, animated: animated)
            }
        }

        struct AutoSave: Decodable {
            let name: String
            let account: Bool
            let conversation: Bool?
            let message: Message
            let saved: Bool
            let expect: Bool
        }

        struct Offer: Decodable {
            struct Expect: Decodable {
                let menu: Bool
                let swipeLeft: String
            }
            let name: String
            let message: Message
            let saved: Bool
            let expect: Expect
        }

        let autoSave: [AutoSave]
        let saveOffer: [Offer]
    }

    private func cases() throws -> Cases {
        let url = Fixture.directory.deletingLastPathComponent().appendingPathComponent("cases/save_photos.json")
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(Cases.self, from: Data(contentsOf: url))
    }

    func testSharedAutoSaveCases() throws {
        let cases = try cases().autoSave
        XCTAssertFalse(cases.isEmpty)
        for item in cases {
            XCTAssertEqual(SavePhotos.autoSave(item.message.item, account: item.account, conversation: item.conversation,
                                               saved: item.saved), item.expect, item.name)
        }
    }

    func testSharedSaveOfferCases() throws {
        let cases = try cases().saveOffer
        XCTAssertFalse(cases.isEmpty)
        for item in cases {
            let offer = SavePhotos.offer(item.message.item, saved: item.saved)
            XCTAssertEqual(offer.menu, item.expect.menu, item.name)
            XCTAssertEqual(offer.swipeLeft == .save ? "save" : "readers", item.expect.swipeLeft, item.name)
        }
    }

    /// A bubble's row reads the same rule, with its own « Déjà enregistrée ».
    func testABubbleOffersWhatTheRuleSays() {
        var row = Make.row(3, kind: "image")
        XCTAssertEqual(row.saveOffer, SavePhotos.Offer(menu: false, swipeLeft: .readers), "not uploaded")
        row.message.mediaId = "media-3"
        XCTAssertEqual(row.saveOffer, SavePhotos.Offer(menu: true, swipeLeft: .save))
        row.isSaved = true
        XCTAssertEqual(row.saveOffer, SavePhotos.Offer(menu: false, swipeLeft: .readers))
        var mine = Make.row(4, mine: true, kind: "image")
        mine.message.mediaId = "media-4"
        XCTAssertEqual(mine.saveOffer, SavePhotos.Offer(menu: true, swipeLeft: .readers))
    }

    func testTheConversationChoiceReadsAfterTheAccount() {
        XCTAssertEqual(SavePhotos.Choice(nil), .account)
        XCTAssertEqual(SavePhotos.Choice(true), .always)
        XCTAssertEqual(SavePhotos.Choice(false), .never)
        XCTAssertEqual(SavePhotos.Choice.allCases.map(\.value), [nil, true, false])
        XCTAssertEqual(SavePhotos.Choice.account.title(account: false), "Par défaut (Non)")
        XCTAssertEqual(SavePhotos.Choice.account.title(account: true), "Par défaut (Oui)")
        XCTAssertEqual(SavePhotos.Choice.always.title(account: false), "Toujours")
        XCTAssertEqual(SavePhotos.Choice.never.title(account: true), "Jamais")
    }

    func testAChoiceReplacesTheConversationsPreviousOneInOrder() {
        let settings = SettingsDTO(autoSavePhotos: true,
                                   autoSavePhotosOverrides: [AutoSaveOverrideDTO(conversationId: "b", autoSavePhotos: true)])
        XCTAssertNil(settings.autoSavePhotos(in: "a"))
        XCTAssertEqual(settings.autoSavePhotos(in: "b"), true)
        let changed = settings.settingAutoSavePhotos(false, in: "a").settingAutoSavePhotos(false, in: "b")
        XCTAssertEqual(changed.autoSavePhotosOverrides, [AutoSaveOverrideDTO(conversationId: "a", autoSavePhotos: false),
                                                          AutoSaveOverrideDTO(conversationId: "b", autoSavePhotos: false)])
        XCTAssertEqual(changed.settingAutoSavePhotos(nil, in: "a").autoSavePhotosOverrides,
                       [AutoSaveOverrideDTO(conversationId: "b", autoSavePhotos: false)])
        XCTAssertTrue(changed.autoSavePhotos, "the account's setting is left as it is")
    }

    // MARK: Wire

    private func put(_ call: (HTTPAPIClient) async throws -> Void) async throws -> URLRequest {
        StubURLProtocol.reset()
        StubURLProtocol.handler = { _ in .init(status: 204, body: Data()) }
        let client = HTTPAPIClient(baseURL: URL(string: "http://localhost:8080")!, tokens: InMemoryTokenStore("tok"),
                                   session: StubURLProtocol.session())
        try await call(client)
        return try XCTUnwrap(StubURLProtocol.captured.first)
    }

    private func body(_ request: URLRequest) -> String { String(decoding: request.httpBody ?? Data(), as: UTF8.self) }

    /// « Par défaut » sends an explicit null: the server also reads an absent field so, but says it plainly.
    func testTheConversationChoiceSendsAnExplicitNull() async throws {
        var request = try await put { try await $0.setConversationAutoSave(conversationId: "g", value: nil) }
        XCTAssertEqual(request.httpMethod, "PUT")
        XCTAssertEqual(request.url?.absoluteString, "http://localhost:8080/conversations/g/auto-save-photos")
        XCTAssertEqual(body(request), #"{"auto_save_photos":null}"#)

        request = try await put { try await $0.setConversationAutoSave(conversationId: "g", value: true) }
        XCTAssertEqual(body(request), #"{"auto_save_photos":true}"#)
        request = try await put { try await $0.setConversationAutoSave(conversationId: "g", value: false) }
        XCTAssertEqual(body(request), #"{"auto_save_photos":false}"#)
    }

    // MARK: « Déjà enregistrée »

    private func photo(_ id: String, seq: Int64, author: String = "tom", animated: Bool = false,
                       in conversationId: String = "g") -> MessageDTO {
        var message = Make.message(id, in: conversationId, seq: seq, author: author, body: "")
        message.kind = "image"
        message.mediaId = "media-\(id)"
        message.image = ImageDTO(mime: animated ? "image/gif" : "image/jpeg", width: 800, height: 600, animated: animated)
        return message
    }

    func testASaveIsMarkedOnceAndListed() throws {
        let store = try Store.inMemory()
        XCTAssertFalse(try store.isSaved(mediaId: "a"))
        try store.markSaved(mediaId: "a")
        try store.markSaved(mediaId: "a")   // saved again: one mark
        try store.markSaved(mediaId: "b")
        XCTAssertTrue(try store.isSaved(mediaId: "a"))
        try store.reader.read { db in
            XCTAssertEqual(try Queries.savedMediaIds(db), ["a", "b"])
            XCTAssertEqual(try Queries.savedMediaIds(db, among: ["b", "c"]), ["b"])
            XCTAssertEqual(try Queries.savedMediaIds(db, among: []), [])
            XCTAssertEqual(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM saved_media"), 2)
        }
    }

    /// Per account: logout forgets it. A `sync_reset` does not (the photos are still in the library).
    func testLogoutForgetsTheMarksAResyncKeepsThem() throws {
        let store = try Store.inMemory()
        try store.markSaved(mediaId: "a")
        try store.purgeMirror()
        XCTAssertTrue(try store.isSaved(mediaId: "a"))
        let generation = store.generation
        try store.wipeAll()
        XCTAssertFalse(try store.isSaved(mediaId: "a"))
        XCTAssertThrowsError(try store.markSaved(mediaId: "b", generation: generation)) {
            XCTAssertEqual($0 as? StoreError, .wiped, "a save finished after the logout marks nothing")
        }
        XCTAssertFalse(try store.isSaved(mediaId: "b"))
    }

    func testTheConversationPageCarriesTheMark() throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(messages: [photo("p1", seq: 1), photo("p2", seq: 2),
                                                         Make.message("t3", in: "g", seq: 3)]), cursor: 1)
        try store.markSaved(mediaId: "media-p1")
        let rows = try store.reader.read { db in try Queries.messagePage(db, conversationId: "g", me: Make.me, limit: 50) }
        XCTAssertEqual(rows.map(\.message.id), ["t3", "p2", "p1"])
        XCTAssertEqual(rows.map(\.isSaved), [false, false, true])
    }

    /// The bubble's mark, the menu and the swipe follow a save at once: the page's observation reads the marks.
    func testTheConversationObservationFollowsASave() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(messages: [photo("p1", seq: 1)]), cursor: 1)
        let box = RowsBox()
        let observation = ValueObservation.tracking { db in
            try Queries.messagePage(db, conversationId: "g", me: Make.me, limit: 50)
        }
        let task = Task { @MainActor in
            for try await rows in observation.values(in: store.reader) { box.rows = rows }
        }
        defer { task.cancel() }
        await waitUntil("the first page") { box.rows.count == 1 }
        XCTAssertEqual(box.rows.first?.isSaved, false)
        try store.markSaved(mediaId: "media-p1")
        await waitUntil("the page after the save") { box.rows.first?.isSaved == true }
    }

    // MARK: Photos that save themselves

    private func candidates(_ store: Store, _ messages: [MessageDTO]) throws -> [String] {
        try store.reader.read { db in try Queries.autoSavePhotos(db, among: messages, me: Make.me) }.map(\.mediaId)
    }

    func testOnlyOthersStillPhotosNotSavedYetAndOnlyWhenTheSettingsSaySo() throws {
        let store = try Store.inMemory()
        let messages = [photo("p1", seq: 1), photo("mine", seq: 2, author: Make.me), photo("gif", seq: 3, animated: true),
                        photo("p4", seq: 4), Make.message("t5", in: "g", seq: 5)]
        try store.applySnapshot(Make.snapshot(messages: messages), cursor: 1)
        XCTAssertEqual(try candidates(store, messages), [], "off by default")

        try store.replaceSettings(SettingsDTO(autoSavePhotos: true))
        XCTAssertEqual(try candidates(store, messages), ["media-p1", "media-p4"])
        try store.markSaved(mediaId: "media-p4")
        XCTAssertEqual(try candidates(store, messages), ["media-p1"], "not twice")
        XCTAssertEqual(try candidates(store, messages + [photo("p1", seq: 1)]), ["media-p1"], "once per batch")

        try store.setAutoSavePhotos(false, conversationId: "g")
        XCTAssertEqual(try candidates(store, messages), [], "the conversation says no")
        try store.replaceSettings(SettingsDTO(autoSavePhotos: false,
                                              autoSavePhotosOverrides: [AutoSaveOverrideDTO(conversationId: "g", autoSavePhotos: true)]))
        XCTAssertEqual(try candidates(store, messages), ["media-p1"], "the conversation says yes")
    }

    /// Deleted later in the same sync: the stored message decides.
    func testAPhotoDeletedSinceIsNotSaved() throws {
        let store = try Store.inMemory()
        let arrived = photo("p1", seq: 1)
        var deleted = arrived
        deleted.deletedAt = Make.t0
        deleted.mediaId = nil
        deleted.image = nil
        try store.applySnapshot(Make.snapshot(messages: [deleted]), cursor: 1)
        try store.replaceSettings(SettingsDTO(autoSavePhotos: true))
        XCTAssertEqual(try candidates(store, [arrived]), [])
    }

    func testACandidateCarriesWhatNamesTheFile() throws {
        let store = try Store.inMemory()
        let arrived = photo("p1", seq: 1)
        try store.applySnapshot(Make.snapshot(messages: [arrived]), cursor: 1)
        try store.replaceSettings(SettingsDTO(autoSavePhotos: true))
        let found = try store.reader.read { db in try Queries.autoSavePhotos(db, among: [arrived], me: Make.me) }
        XCTAssertEqual(found, [AutoSavePhoto(mediaId: "media-p1", messageId: "p1", conversationId: "g",
                                             date: arrived.createdAt, mime: "image/jpeg")])
    }

    private func makeLive(_ store: Store, _ api: FakeAPIClient) -> LiveSession {
        LiveSession(me: Make.me, serverURL: URL(string: "http://localhost:8080")!, store: store, api: api,
                    tokens: InMemoryTokenStore("tok"), socket: FakeSocketClient(), connectivity: ConnectivityMonitor(),
                    networkUpdates: AsyncStream { _ in })
    }

    private func autoSaveStore() throws -> Store {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(messages: [photo("p1", seq: 1)]), cursor: 1)
        try store.replaceSettings(SettingsDTO(autoSavePhotos: true))
        return store
    }

    func testAPhotoIsHandedOverOnceThenMarked() async throws {
        let store = try autoSaveStore()
        let live = makeLive(store, FakeAPIClient())
        let saver = SaverSpy()
        live.onAutoSavePhoto = { photo in
            saver.photos.append(photo.mediaId)
            return true
        }
        live.autoSave([photo("p1", seq: 1)])
        live.autoSave([photo("p1", seq: 1)])   // a second sync while the first save runs
        await waitUntil("saved") { (try? store.isSaved(mediaId: "media-p1")) == true }
        await waitUntil("done") { live.autoSaving.isEmpty }
        live.autoSave([photo("p1", seq: 1)])   // already saved
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(saver.photos, ["media-p1"])
        live.stop()
    }

    /// No permission (the app never asks on its own): nothing is marked, a later arrival may try again.
    func testAPhotoNotSavedIsNotMarked() async throws {
        let store = try autoSaveStore()
        let live = makeLive(store, FakeAPIClient())
        let saver = SaverSpy()
        live.onAutoSavePhoto = { photo in
            saver.photos.append(photo.mediaId)
            return false
        }
        live.autoSave([photo("p1", seq: 1)])
        await waitUntil("tried") { saver.photos.count == 1 && live.autoSaving.isEmpty }
        XCTAssertFalse(try store.isSaved(mediaId: "media-p1"))
        live.autoSave([photo("p1", seq: 1)])
        await waitUntil("tried again") { saver.photos.count == 2 }
        live.stop()
    }

    /// The Mac sets no saver: nothing saves itself.
    func testWithoutASaverNothingHappens() throws {
        let store = try autoSaveStore()
        let live = makeLive(store, FakeAPIClient())
        live.autoSave([photo("p1", seq: 1)])
        XCTAssertTrue(live.autoSaving.isEmpty)
        XCTAssertFalse(try store.isSaved(mediaId: "media-p1"))
        live.stop()
    }

    /// End to end: the sync brings a photo from Tom (an incremental event, never a snapshot) and it saves itself.
    func testAPhotoThatArrivesByTheSyncSavesItself() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        try store.replaceSettings(SettingsDTO(autoSavePhotos: true))
        let api = FakeAPIClient()
        api.syncResults = [.success(SyncResponse(events: [
            Make.event(6, .messageNew(photo("p1", seq: 1)), conversation: "g"),
            Make.event(7, .messageNew(photo("mine", seq: 2, author: Make.me)), conversation: "g"),
        ], cursor: 7))]
        api.settingsResults = [.success(SettingsDTO(autoSavePhotos: true))]
        let live = makeLive(store, api)
        let saver = SaverSpy()
        live.onAutoSavePhoto = { photo in
            saver.photos.append(photo.mediaId)
            return true
        }
        live.start()
        await waitUntil("saved") { (try? store.isSaved(mediaId: "media-p1")) == true }
        XCTAssertEqual(saver.photos, ["media-p1"])
        live.stop()
    }

    // MARK: Videos that save themselves (#358)

    /// `auto_save` of `contract/cases/videos.json`, for a video.
    func testSharedVideoAutoSaveCases() throws {
        struct Cases: Decodable {
            struct Message: Decodable { let fromMe: Bool; let deleted: Bool; let media: Bool }
            struct AutoSave: Decodable {
                let name: String
                let photos: Bool
                let videos: Bool
                let conversation: Bool?
                let unmetered: Bool
                let message: Message
                let saved: Bool
                let expect: Bool
            }
            let autoSave: [AutoSave]
        }
        let url = Fixture.directory.deletingLastPathComponent().appendingPathComponent("cases/videos.json")
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let cases = try decoder.decode(Cases.self, from: Data(contentsOf: url)).autoSave
        XCTAssertFalse(cases.isEmpty)
        for item in cases {
            let video = SavePhotos.Item(kind: "video", fromMe: item.message.fromMe, deleted: item.message.deleted,
                                        hasMedia: item.message.media, animated: false)
            XCTAssertEqual(SavePhotos.autoSaveVideo(video, account: item.photos, videos: item.videos,
                                                    conversation: item.conversation, unmetered: item.unmetered,
                                                    saved: item.saved), item.expect, item.name)
        }
        // A photo never goes this way, nor a video the photos' way.
        let photo = SavePhotos.Item(kind: "image", fromMe: false, deleted: false, hasMedia: true, animated: false)
        XCTAssertFalse(SavePhotos.autoSaveVideo(photo, account: true, videos: true, conversation: nil, unmetered: true, saved: false))
        let video = SavePhotos.Item(kind: "video", fromMe: false, deleted: false, hasMedia: true, animated: false)
        XCTAssertFalse(SavePhotos.autoSave(video, account: true, conversation: nil, saved: false))
    }

    func testTheNetworkRule() {
        XCTAssertTrue(UnmeteredNetwork.isUnmeteredPath(satisfied: true, expensive: false, constrained: false), "Wi-Fi")
        XCTAssertFalse(UnmeteredNetwork.isUnmeteredPath(satisfied: true, expensive: true, constrained: false), "mobile data")
        XCTAssertFalse(UnmeteredNetwork.isUnmeteredPath(satisfied: true, expensive: false, constrained: true), "Low Data Mode")
        XCTAssertFalse(UnmeteredNetwork.isUnmeteredPath(satisfied: false, expensive: false, constrained: false), "no network")
    }

    private func video(_ id: String, seq: Int64, author: String = "tom") -> MessageDTO {
        var message = Make.message(id, in: "g", seq: seq, author: author, body: "")
        message.kind = "video"
        message.mediaId = "media-\(id)"
        message.video = VideoDTO(durationMs: 42_000, width: 720, height: 1280, size: 10, poster: true)
        return message
    }

    private func found(_ store: Store, _ messages: [MessageDTO], unmetered: Bool) throws -> [AutoSavePhoto] {
        try store.reader.read { db in try Queries.autoSavePhotos(db, among: messages, me: Make.me, unmetered: unmetered) }
    }

    /// #3: the photos and videos of someone I blocked never save themselves; others' still do.
    func testNothingOfSomeoneIBlockedSavesItself() throws {
        let store = try Store.inMemory()
        let messages = [photo("p1", seq: 1), photo("p2", seq: 2, author: "eve"), video("v3", seq: 3, author: "eve")]
        try store.applySnapshot(Make.snapshot(messages: messages), cursor: 1)
        try store.replaceSettings(SettingsDTO(autoSavePhotos: true, autoSaveVideos: true, blockedUserIds: ["eve"]))
        XCTAssertEqual(try found(store, messages, unmetered: true).map(\.mediaId), ["media-p1"])
        try store.setBlocked("eve", false)
        XCTAssertEqual(try found(store, messages, unmetered: true).map(\.mediaId), ["media-p1", "media-p2", "media-v3"])
    }

    func testAVideoSavesItselfOnlyOnTheWiFiAndWhenBothSettingsSaySo() throws {
        let store = try Store.inMemory()
        let messages = [photo("p1", seq: 1), video("v2", seq: 2), video("mine", seq: 3, author: Make.me)]
        try store.applySnapshot(Make.snapshot(messages: messages), cursor: 1)
        try store.replaceSettings(SettingsDTO(autoSavePhotos: true))
        XCTAssertEqual(try found(store, messages, unmetered: true).map(\.mediaId), ["media-p1"], "videos off")

        try store.replaceSettings(SettingsDTO(autoSavePhotos: true, autoSaveVideos: true))
        XCTAssertEqual(try found(store, messages, unmetered: false).map(\.mediaId), ["media-p1"], "on mobile data")
        let both = try found(store, messages, unmetered: true)
        XCTAssertEqual(both, [
            AutoSavePhoto(mediaId: "media-p1", messageId: "p1", conversationId: "g", date: messages[0].createdAt, mime: "image/jpeg"),
            AutoSavePhoto(mediaId: "media-v2", messageId: "v2", conversationId: "g", date: messages[1].createdAt,
                          mime: "video/mp4", isVideo: true),
        ])
        try store.markSaved(mediaId: "media-v2")
        XCTAssertEqual(try found(store, messages, unmetered: true).map(\.mediaId), ["media-p1"], "not twice")

        try store.replaceSettings(SettingsDTO(autoSavePhotos: false, autoSavePhotosOverrides: [
            AutoSaveOverrideDTO(conversationId: "g", autoSavePhotos: true),
        ], autoSaveVideos: true))
        XCTAssertEqual(try found(store, [video("v4", seq: 4)], unmetered: true).map(\.mediaId), ["media-v4"],
                       "the conversation says yes")
        try store.setAutoSavePhotos(false, conversationId: "g")
        XCTAssertEqual(try found(store, [video("v4", seq: 4)], unmetered: true), [], "the conversation says no")
    }

    /// The network is read as the video arrives: off the Wi-Fi it is not handed over, and not kept for later.
    func testTheSessionReadsTheNetworkAsAVideoArrives() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(messages: [video("v1", seq: 1)]), cursor: 1)
        try store.replaceSettings(SettingsDTO(autoSavePhotos: true, autoSaveVideos: true))
        let live = makeLive(store, FakeAPIClient())
        let saver = SaverSpy()
        live.onAutoSavePhoto = { photo in
            XCTAssertTrue(photo.isVideo)
            saver.photos.append(photo.mediaId)
            return true
        }
        live.autoSave([video("v1", seq: 1)])
        XCTAssertTrue(live.autoSaving.isEmpty, "not on the Wi-Fi by default")
        live.isNetworkUnmetered = { true }
        live.autoSave([video("v1", seq: 1)])
        await waitUntil("saved") { (try? store.isSaved(mediaId: "media-v1")) == true }
        XCTAssertEqual(saver.photos, ["media-v1"])
        live.stop()
    }

    func testAManualSaveIsMarked() throws {
        let store = try Store.inMemory()
        let live = makeLive(store, FakeAPIClient())
        live.markSaved(mediaId: "a")
        XCTAssertTrue(try store.isSaved(mediaId: "a"))
        live.stop()
        live.markSaved(mediaId: "b")
        XCTAssertFalse(try store.isSaved(mediaId: "b"), "a stopped session writes nothing")
    }

    // MARK: The conversation's choice

    private func settings(_ store: Store) throws -> SettingsDTO {
        try store.reader.read { db in try Queries.settings(db) }
    }

    func testAChoiceIsWrittenBeforeTheRequest() async throws {
        let store = try Store.inMemory()
        try store.replaceSettings(SettingsDTO(autoSavePhotos: true))
        let api = FakeAPIClient()
        var seenDuringRequest: SettingsDTO?
        api.autoSaveInFlight = { seenDuringRequest = try? self.settings(store) }
        let live = makeLive(store, api)
        try await live.setConversationAutoSave(conversationId: "g", value: false)
        XCTAssertEqual(api.calls, ["autoSave:g:false"])
        let never = [AutoSaveOverrideDTO(conversationId: "g", autoSavePhotos: false)]
        XCTAssertEqual(seenDuringRequest?.autoSavePhotosOverrides, never)
        XCTAssertEqual(try settings(store), SettingsDTO(autoSavePhotos: true, autoSavePhotosOverrides: never))

        try await live.setConversationAutoSave(conversationId: "g", value: nil)
        XCTAssertEqual(api.calls.last, "autoSave:g:nil")
        XCTAssertEqual(try settings(store), SettingsDTO(autoSavePhotos: true))
        live.stop()
    }

    func testARefusedChoiceIsUndone() async throws {
        let store = try Store.inMemory()
        try store.replaceSettings(SettingsDTO(autoSavePhotosOverrides: [AutoSaveOverrideDTO(conversationId: "g", autoSavePhotos: true)]))
        let api = FakeAPIClient()
        api.voidResult = .failure(APIError.http(status: 403, code: "not_member", message: ""))
        let live = makeLive(store, api)
        do {
            try await live.setConversationAutoSave(conversationId: "g", value: false)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(UserFacingError.message(for: error), "Tu ne fais plus partie de cette conversation.")
        }
        XCTAssertEqual(try settings(store).autoSavePhotos(in: "g"), true)

        api.voidResult = .failure(APIError.http(status: 404, code: "not_found", message: ""))
        do {
            try await live.setConversationAutoSave(conversationId: "g", value: nil)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? FeatureUnavailable, .settings, "a server older than the feature")
        }
        XCTAssertEqual(try settings(store).autoSavePhotos(in: "g"), true)
        live.stop()
    }
}

@MainActor
private final class SaverSpy {
    var photos: [String] = []
}

@MainActor
private final class RowsBox {
    var rows: [MessageRow] = []
}
