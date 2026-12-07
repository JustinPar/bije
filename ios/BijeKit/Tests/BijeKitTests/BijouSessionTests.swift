import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import BijeKit

/// Bijoux in the session: actions, cache rules, events, suggestions and the Agenda Bije offer.
@MainActor
final class BijouSessionTests: XCTestCase {
    private let bijouId = "b0000000-0000-4000-8000-000000000001"
    private let messageId = "a0000000-0000-4000-8000-00000000000e"
    private var store: Store!
    private var api: FakeAPIClient!

    override func setUpWithError() throws {
        store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        api = FakeAPIClient()
    }

    private func makeLive() -> LiveSession {
        LiveSession(me: Make.me, serverURL: URL(string: "http://localhost:8080")!, store: store, api: api,
                    tokens: InMemoryTokenStore("tok"), socket: FakeSocketClient(), connectivity: ConnectivityMonitor(),
                    networkUpdates: AsyncStream { _ in })
    }

    private func bijou(_ id: String? = nil, status: BijouStatus? = .invited, hours: Double = 48,
                       cancelled: Bool = false, going: Int = 1) -> BijouDTO {
        let start = Date().addingTimeInterval(hours * 3600)
        return BijouDTO(id: id ?? bijouId, conversationId: "c", ownerId: "tom", organizerIds: ["tom"], title: "Apéro",
                        startsAt: start, visibility: .private_, cancelledAt: cancelled ? Date() : nil,
                        counts: BijouCounts(going: going, maybe: 0, invited: 1),
                        responses: [BijouResponseDTO(userId: "tom", status: .going)], myStatus: status,
                        createdAt: Make.t0, updatedAt: Make.t0)
    }

    /// The Bijoux of a conversation's Infos (spec 2026-11-20-conversation-bijoux-design.md): the server's list as it
    /// is, nothing stored; an older server's 404 reads « unsupported »; each `bijou.changed` moves its Bijou's count,
    /// and the section reloads only for a Bijou it shows.
    func testTheBijouxOfAConversation() async throws {
        api.conversationBijouxResults["g"] = .success([bijou("b1"), bijou("b2")])
        api.conversationBijouxResults["h"] = .failure(APIError.http(status: 404, code: "http_404", message: ""))
        let live = makeLive()
        let list = try await live.conversationBijoux(conversationId: "g")
        XCTAssertEqual(list.map(\.id), ["b1", "b2"])
        XCTAssertEqual(api.calls, ["conversationBijoux:g"])
        let stored = try await store.reader.read { db in try Queries.bijou(db, id: "b1") }
        XCTAssertNil(stored, "nothing stored")
        do {
            _ = try await live.conversationBijoux(conversationId: "h")
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? BijouError, .unsupported)
        }
        XCTAssertEqual(live.bijouRevisions, [:])
        var seen = live.bijouRevisions
        live.bijouxChanged(["b1", "b1", "b9"])
        XCTAssertEqual(live.bijouRevisions, ["b1": 2, "b9": 1])
        XCTAssertTrue(ConversationBijoux.shownChanged(list, from: seen, to: live.bijouRevisions))
        seen = live.bijouRevisions
        live.bijouxChanged(["b9"])
        XCTAssertFalse(ConversationBijoux.shownChanged(list, from: seen, to: live.bijouRevisions), "a Bijou not shown")
        live.stop()
    }

    /// The `bijou_message` fixture with its card edited.
    private func cardMessage(visible: Bool = true, myStatus: Bool = true) throws -> MessageDTO {
        var message = try XCTUnwrap(JSONSerialization.jsonObject(with: Fixture.data("bijou_message")) as? [String: Any])
        var card = try XCTUnwrap(message["bijou"] as? [String: Any])
        card["id"] = bijouId
        card["visible"] = visible
        if !visible {
            for key in ["location", "counts", "going_preview", "ends_at"] { card.removeValue(forKey: key) }
        }
        if !myStatus { card.removeValue(forKey: "my_status") }
        message["bijou"] = card
        return try BijeJSON.decoder().decode(MessageDTO.self, from: JSONSerialization.data(withJSONObject: message))
    }

    private func storedCard() throws -> BijouCardDTO? {
        try store.reader.read { db in try MessageRecord.fetchOne(db, key: messageId)?.bijou }
    }

    private func png() throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        let image = try XCTUnwrap(context.makeImage())
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func notFound() -> APIError { .http(status: 404, code: "not_found", message: "no") }

    // MARK: Respond

    /// No Agenda Bije offer after « Je participe » (#253): the answer never reads nor marks the feed.
    func testRespondGoingKeepsTheAnswerAndNeverTouchesTheFeed() async throws {
        api.bijouResult = .success(bijou(status: .going))
        let live = makeLive()
        try await live.respond(bijou(), .going)
        XCTAssertEqual(try store.bijoux(when: .upcoming).first?.myStatus, .going, "answer kept")
        XCTAssertFalse(api.calls.contains("calendarFeed"))
        live.stop()
    }

    func testRespondPatchesCardsAndBadge() async throws {
        try store.insert(message: try cardMessage())
        try store.save(bijoux: [bijou(status: .invited)])
        let live = makeLive()
        live.refreshBijouBadge()
        XCTAssertEqual(live.bijouBadge, 1)
        api.bijouResult = .success(bijou(status: .maybe))
        try await live.respond(bijou(), .maybe)
        XCTAssertEqual(try storedCard()?.myStatus, .maybe)
        XCTAssertEqual(live.bijouBadge, 0)
        live.stop()
    }

    func testClosedErrorIsTyped() async throws {
        api.bijouResult = .failure(APIError.http(status: 409, code: "bijou_closed", message: "closed"))
        let live = makeLive()
        do {
            try await live.respond(bijou(), .going)
            XCTFail("should throw")
        } catch let error as BijouError {
            XCTAssertEqual(error, .closed)
        }
        live.stop()
    }

    /// A 409 on an answer is « closed » (no more answers); on share, invite, edit and cancel it is « ended ».
    func testClosedBijouErrorsDependOnTheAction() async throws {
        let closed = APIError.http(status: 409, code: "bijou_closed", message: "closed")
        api.bijouResult = .failure(closed)
        api.messageResult = .failure(closed)
        let live = makeLive()
        func error(_ call: () async throws -> Void) async -> BijouError? {
            do { try await call(); return nil } catch { return error as? BijouError }
        }
        let respond = await error { try await live.respond(self.bijou(), .going) }
        XCTAssertEqual(respond, .closed)
        let invite = await error { _ = try await live.invite(self.bijouId, userIds: ["u1"]) }
        XCTAssertEqual(invite, .ended)
        let share = await error { _ = try await live.shareBijou(self.bijouId, to: "g", inviteMembers: false) }
        XCTAssertEqual(share, .ended)
        let cancel = await error { _ = try await live.cancelBijou(self.bijouId) }
        XCTAssertEqual(cancel, .ended)
        let form = BijouForm(title: "Apéro", startsAt: Date().addingTimeInterval(3600))
        let update = await error { _ = try await live.updateBijou(id: self.bijouId, form) }
        XCTAssertEqual(update, .ended)
        live.stop()
    }

    /// « Désinviter » (#271) keeps the answer like an invitation; 409 is « ended ».
    func testUninviteKeepsTheBijou() async throws {
        try store.save(bijoux: [bijou()])
        var after = bijou()
        after.responses = []
        api.bijouResult = .success(after)
        let live = makeLive()
        let kept = try await live.uninvite(bijouId, userId: "tom")
        XCTAssertEqual(kept?.responses, [])
        XCTAssertEqual(try store.bijoux(when: .upcoming).first?.responses, [])
        XCTAssertTrue(api.calls.contains("uninvite:\(bijouId):tom"))
        api.bijouResult = .failure(APIError.http(status: 409, code: "bijou_closed", message: "closed"))
        do {
            _ = try await live.uninvite(bijouId, userId: "tom")
            XCTFail("should throw")
        } catch let error as BijouError {
            XCTAssertEqual(error, .ended)
        }
        live.stop()
    }

    /// A 404 may only mean the person was already gone: the Bijou is read again rather than dropped.
    func testUninviteNotFoundRefreshesTheBijou() async throws {
        try store.save(bijoux: [bijou()])
        api.uninviteResult = .failure(notFound())
        api.bijouResult = .success(bijou())
        let live = makeLive()
        let kept = try await live.uninvite(bijouId, userId: "tom")
        XCTAssertEqual(kept?.id, bijouId)
        XCTAssertTrue(api.calls.contains("bijou:\(bijouId)"))
        XCTAssertEqual(try store.bijoux(when: .upcoming).count, 1, "still there")
        live.stop()
    }

    func testAnswerOnAnInvisibleBijouDeletesItAndSaysUnavailable() async throws {
        try store.save(bijoux: [bijou()])
        api.bijouResult = .failure(notFound())
        let live = makeLive()
        do {
            try await live.respond(bijou(), .going)
            XCTFail("should throw")
        } catch let error as BijouError {
            XCTAssertEqual(error, .unavailable)
        }
        XCTAssertTrue(try store.bijoux(when: .upcoming).isEmpty)
        XCTAssertTrue(live.bijouUnavailable.contains(bijouId))
        live.stop()
    }

    // MARK: Events and the cache

    func testBijouChangedReloadsAndHandles404() async throws {
        try store.save(bijoux: [bijou(status: .invited)])
        let live = makeLive()
        live.refreshBijouBadge()
        XCTAssertEqual(live.bijouBadge, 1)
        api.bijouResult = .failure(notFound())
        api.syncResults = [.success(SyncResponse(events: [Make.event(6, .bijouChanged(bijouId), conversation: nil)],
                                                 cursor: 6, hasMore: false))]
        live.start()
        await waitUntil("bijou deleted") { (try? self.store.bijoux(when: .upcoming).isEmpty) == true }
        XCTAssertTrue(api.calls.contains("bijou:\(bijouId)"))
        XCTAssertTrue(live.bijouUnavailable.contains(bijouId))
        XCTAssertEqual(live.bijouBadge, 0)
        live.stop()
    }

    func testBijouChangedStoresTheFreshBijouAndRefreshesItsCard() async throws {
        try store.insert(message: try cardMessage())
        try store.save(bijoux: [bijou(status: .invited, going: 1)])
        api.bijouResult = .success(bijou(status: .invited, going: 5))
        let live = makeLive()
        try await live.refreshBijou(id: bijouId)
        XCTAssertEqual(try store.bijoux(when: .upcoming).first?.counts.going, 5)
        XCTAssertEqual(try storedCard()?.counts?.going, 5)
        XCTAssertEqual(try storedCard()?.myStatus, .invited)
        live.stop()
    }

    func testAReducedCardNeverOverwritesAFullOne() async throws {
        try store.insert(message: try cardMessage())
        XCTAssertEqual(try storedCard()?.visible, true)
        try store.insert(message: try cardMessage(visible: false, myStatus: false))
        let card = try XCTUnwrap(try storedCard())
        XCTAssertTrue(card.visible, "the full card is kept")
        XCTAssertNotNil(card.counts)
    }

    func testAHiddenCardEventRefetchesAndFillsTheCard() async throws {
        let reduced = try cardMessage(visible: false, myStatus: false)
        api.syncResults = [.success(SyncResponse(events: [Make.event(6, .messageNew(reduced), conversation: "g")],
                                                 cursor: 6, hasMore: false))]
        api.bijouResult = .success(bijou(status: .going, going: 3))
        let live = makeLive()
        live.start()
        await waitUntil("card filled") { (try? self.storedCard())??.visible == true }
        let card = try XCTUnwrap(try storedCard())
        XCTAssertEqual(card.counts?.going, 3)
        XCTAssertEqual(card.myStatus, .going)
        XCTAssertEqual(card.header, "created", "the header is kept")
        live.stop()
    }

    func testAHiddenCardEventWith404KeepsTheLockAndDeletesTheBijou() async throws {
        try store.insert(message: try cardMessage())
        try store.save(bijoux: [bijou()])
        api.syncResults = [.success(SyncResponse(events: [Make.event(6, .messageUpdated(try cardMessage(visible: false, myStatus: false)),
                                                                     conversation: "g")], cursor: 6, hasMore: false))]
        api.bijouResult = .failure(notFound())
        let live = makeLive()
        live.start()
        await waitUntil("card reduced") { (try? self.storedCard())??.visible == false }
        let card = try XCTUnwrap(try storedCard())
        XCTAssertNil(card.counts)
        XCTAssertNil(card.location)
        XCTAssertEqual(card.title, "Les 30 ans de Rob")
        XCTAssertTrue(try store.bijoux(when: .upcoming).isEmpty)
        live.stop()
    }

    func testAFreshListReplacesTheCachedPage() async throws {
        try store.save(bijoux: [bijou("old"), bijou("kept")])
        api.bijouPages = [.success(BijouPage(items: [bijou("kept"), bijou("new")], nextBefore: nil))]
        let live = makeLive()
        try await live.loadBijoux(.upcoming)
        XCTAssertEqual(Set(try store.bijoux(when: .upcoming).map(\.id)), ["kept", "new"])
        live.stop()
    }

    func testLoadMorePagesWithCursor() async throws {
        api.bijouPages = [.success(BijouPage(items: [bijou("a")], nextBefore: "c1")),
                          .success(BijouPage(items: [bijou("b", hours: -30)], nextBefore: nil))]
        let live = makeLive()
        let more1 = try await live.loadBijoux(.past)
        XCTAssertTrue(more1)
        let more2 = try await live.loadBijoux(.past, more: true)
        XCTAssertFalse(more2)
        XCTAssertEqual(api.calls.filter { $0.hasPrefix("bijoux:") }, ["bijoux:past:", "bijoux:past:c1"])
        let ids: [String] = try await store.reader.read { db in try BijouRecord.fetchAll(db).map(\.id) }
        XCTAssertEqual(Set(ids), ["a", "b"], "the next page is added, nothing removed")
        live.stop()
    }

    func testAnOldServerOnTheListIsTyped() async throws {
        api.bijouPages = [.failure(notFound())]
        let live = makeLive()
        do {
            try await live.loadBijoux(.upcoming)
            XCTFail("should throw")
        } catch let error as BijouError {
            XCTAssertEqual(error, .unsupported)
        }
        live.stop()
    }

    func testSessionStartLoadsTheUpcomingBijouxAndSuggestions() async throws {
        api.bijouPages = [.success(BijouPage(items: [bijou(status: .invited)], nextBefore: nil))]
        api.suggestionsResult = .success([])
        let live = makeLive()
        live.start()
        await waitUntil("loaded") { live.bijouBadge == 1 && self.api.calls.contains("suggestions") }
        live.stop()
    }

    /// Offline at launch: the badge counts the cached invitations before any answer from the server.
    func testTheBadgeCountsTheCachedBijouxAtStart() throws {
        try store.save(bijoux: [bijou(status: .invited)])
        api.bijouPages = [.failure(URLError(.notConnectedToInternet))]
        let live = makeLive()
        live.start()
        XCTAssertEqual(live.bijouBadge, 1)
        live.stop()
    }

    /// The badge follows the session's clock (the app pins it for UI tests).
    func testTheBadgeUsesTheSessionClock() throws {
        try store.save(bijoux: [bijou(status: .invited, hours: 48)])
        api.bijouPages = [.failure(URLError(.notConnectedToInternet))]
        let live = makeLive()
        live.now = { Date().addingTimeInterval(72 * 3600) }
        live.start()
        XCTAssertEqual(live.bijouBadge, 0, "over by the session's clock")
        live.stop()
    }

    func testPurgeMirrorClearsTheBijoux() throws {
        try store.save(bijoux: [bijou()])
        try store.purgeMirror()
        XCTAssertTrue(try store.bijoux(when: .upcoming).isEmpty)
    }

    // MARK: Suggestions

    private func suggestion(_ id: String) -> BijouSuggestionDTO {
        BijouSuggestionDTO(id: id, conversationId: "g", sourceMessageId: "m", title: "Bière", yesUserIds: ["tom"],
                           createdAt: Make.t0)
    }

    func testSuggestionEventReloads() async throws {
        api.suggestionsResult = .success([suggestion("s1")])
        api.syncResults = [.success(SyncResponse(events: [Make.event(6, .bijouSuggestionChanged("g"), conversation: nil)],
                                                 cursor: 6, hasMore: false))]
        let live = makeLive()
        live.start()
        await waitUntil("suggestions") { live.suggestions.map(\.id) == ["s1"] }
        live.stop()
    }

    func testDismissRemovesAtOnceAndRestoresOnFailure() async throws {
        api.suggestionsResult = .success([suggestion("s1"), suggestion("s2")])
        let live = makeLive()
        await live.reloadSuggestions()
        try await live.dismissSuggestion(suggestion("s1"))
        XCTAssertEqual(live.suggestions.map(\.id), ["s2"])
        api.voidResult = .failure(APIError.transport(.notConnectedToInternet))
        do {
            try await live.dismissSuggestion(suggestion("s2"))
            XCTFail("should throw")
        } catch {}
        XCTAssertEqual(live.suggestions.map(\.id), ["s2"], "back after a failure")
        live.stop()
    }

    // MARK: Create and update

    func testCreateUploadsBannerFirst() async throws {
        api.uploadHandler = { _, _ in UploadResponse(id: "ban1", width: 16, height: 16, size: 10) }
        api.bijouResult = .success(bijou(status: .going))
        let live = makeLive()
        let form = BijouForm(clientId: "cid", title: "Apéro", startsAt: Date().addingTimeInterval(3600))
        _ = try await live.createBijou(form, banner: try png())
        let calls = api.calls.filter { $0 == "upload:banner" || $0.hasPrefix("createBijou") }
        XCTAssertEqual(calls, ["upload:banner", "createBijou:Apéro"])
        XCTAssertEqual(api.bijouForms.last?.bannerMediaId, "ban1")
        XCTAssertEqual(try store.bijoux(when: .upcoming).count, 1, "stored at once")
        live.stop()
    }

    func testARetryDoesNotUploadTheBannerAgain() async throws {
        api.uploadHandler = { _, _ in UploadResponse(id: "ban1", width: 16, height: 16, size: 10) }
        api.bijouResult = .failure(APIError.transport(.timedOut))
        let live = makeLive()
        let form = BijouForm(title: "Apéro", startsAt: Date().addingTimeInterval(3600))
        let image = try png()
        do { _ = try await live.createBijou(form, banner: image); XCTFail("should throw") } catch {}
        api.bijouResult = .success(bijou(status: .going))
        _ = try await live.createBijou(form, banner: image)
        XCTAssertEqual(api.calls.filter { $0 == "upload:banner" }.count, 1)
        XCTAssertEqual(api.bijouForms.last?.bannerMediaId, "ban1")
        live.stop()
    }

    /// The card's preview is the first three `going` rows of `responses`, ordered like the server's `going_preview`
    /// (last change, then user id): someone who goes after being « peut-être » moves to the end.
    func testAMaybeThenGoingMovesToTheEndOfThePreview() async throws {
        try store.insert(message: try cardMessage())
        var first = bijou(status: .invited)
        first.responses = [BijouResponseDTO(userId: "a", status: .going), BijouResponseDTO(userId: "b", status: .going),
                           BijouResponseDTO(userId: "c", status: .going)]
        api.bijouResult = .success(first)
        let live = makeLive()
        try await live.refreshBijou(id: bijouId)
        XCTAssertEqual(try storedCard()?.goingPreview, ["a", "b", "c"])
        // "a" was maybe, answered going later: the server now lists "a" last.
        var second = first
        second.responses = [BijouResponseDTO(userId: "b", status: .going), BijouResponseDTO(userId: "c", status: .going),
                            BijouResponseDTO(userId: "a", status: .going), BijouResponseDTO(userId: "d", status: .going)]
        api.bijouResult = .success(second)
        try await live.refreshBijou(id: bijouId)
        XCTAssertEqual(try storedCard()?.goingPreview, ["b", "c", "a"])
        live.stop()
    }

    func testTheSameFormKeepsItsClientId() async throws {
        api.bijouResult = .success(bijou(status: .going))
        let live = makeLive()
        let form = BijouForm(title: "Apéro", startsAt: Date().addingTimeInterval(3600))
        XCTAssertNotNil(form.clientId, "a form carries its own client id")
        _ = try await live.createBijou(form, banner: nil)
        _ = try await live.createBijou(form, banner: nil)
        XCTAssertEqual(api.bijouForms.count, 2)
        XCTAssertEqual(api.bijouForms[0].clientId, api.bijouForms[1].clientId)
        XCTAssertNotNil(api.bijouForms[0].clientId)
        live.stop()
    }

    func testUpdateBannerChanges() async throws {
        api.bijouResult = .success(bijou(status: .going))
        api.uploadHandler = { _, _ in UploadResponse(id: "ban2", width: 16, height: 16, size: 10) }
        let live = makeLive()
        let form = BijouForm(title: "Nouveau")
        _ = try await live.updateBijou(id: bijouId, form, banner: .keep)
        XCTAssertNil(api.bijouForms.last?.bannerMediaId)
        XCTAssertFalse(api.bijouForms.last?.clearing.contains(.bannerMediaId) ?? true)
        _ = try await live.updateBijou(id: bijouId, form, banner: .remove)
        XCTAssertTrue(api.bijouForms.last?.clearing.contains(.bannerMediaId) ?? false)
        _ = try await live.updateBijou(id: bijouId, form, banner: .set(try png()))
        XCTAssertEqual(api.bijouForms.last?.bannerMediaId, "ban2")
        XCTAssertNil(api.bijouForms.last?.clientId, "never sent on update")
        live.stop()
    }

    // MARK: Invite, share, cancel, feed

    func testInviteSendsAtMost200IdsPerCall() async throws {
        api.bijouResult = .success(bijou())
        let live = makeLive()
        let ids = (0..<450).map { "u\($0)" }
        try await live.invite(bijouId, userIds: ids)
        let sizes = api.calls.filter { $0.hasPrefix("invite:") }.map { $0.split(separator: ":")[2].split(separator: ",").count }
        XCTAssertEqual(sizes, [200, 200, 50])
        live.stop()
    }

    func testShareInsertsTheRenderedCard() async throws {
        api.messageResult = .success(try cardMessage())
        let live = makeLive()
        try await live.shareBijou(bijouId, to: "g", inviteMembers: true)
        XCTAssertTrue(api.calls.contains("shareBijou:\(bijouId):g:true"))
        XCTAssertNotNil(try storedCard())
        live.stop()
    }

    func testCancelStoresTheCancelledBijouAndLowersTheBadge() async throws {
        try store.save(bijoux: [bijou(status: .invited)])
        let live = makeLive()
        live.refreshBijouBadge()
        XCTAssertEqual(live.bijouBadge, 1)
        api.bijouResult = .success(bijou(status: .invited, cancelled: true))
        try await live.cancelBijou(bijouId)
        XCTAssertEqual(live.bijouBadge, 0)
        live.stop()
    }

    func testResetAndLoadFeed() async throws {
        api.calendarFeedResult = .success(CalendarFeedDTO(url: "webcal://1", httpsUrl: "https://1", offered: true))
        let live = makeLive()
        try await live.loadCalendarFeed()
        XCTAssertEqual(live.calendarFeed?.url, "webcal://1")
        api.calendarFeedResult = .success(CalendarFeedDTO(url: "webcal://2", httpsUrl: "https://2", offered: true))
        try await live.resetCalendarFeed()
        XCTAssertEqual(live.calendarFeed?.url, "webcal://2")
        live.stop()
    }

    // MARK: Lenient enums

    func testUnknownEnumValuesNeverFailDecoding() throws {
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Fixture.data("bijou")) as? [String: Any])
        json["my_status"] = "waitlisted"
        json["visibility"] = "friends"
        json["responses"] = [["user_id": "a", "status": "waitlisted", "invited_by": NSNull()],
                             ["user_id": "b", "status": "going", "invited_by": NSNull()]]
        let dto = try BijeJSON.decoder().decode(BijouDTO.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(dto.myStatus, "unknown status: no answer")
        XCTAssertEqual(dto.visibility, .private_)
        XCTAssertEqual(dto.responses.map(\.userId), ["b"], "a row with an unknown status is left out")
        // The stored copy (camelCase keys) reads back the same.
        try store.save(bijoux: [dto])
        XCTAssertEqual(try store.bijoux(when: .upcoming, now: .distantPast).first?.visibility, .private_)

        var card = try XCTUnwrap(JSONSerialization.jsonObject(with: Fixture.data("bijou_message")) as? [String: Any])
        var inner = try XCTUnwrap(card["bijou"] as? [String: Any])
        inner["my_status"] = "waitlisted"
        inner["visibility"] = "friends"
        card["bijou"] = inner
        let message = try BijeJSON.decoder().decode(MessageDTO.self, from: JSONSerialization.data(withJSONObject: card))
        XCTAssertNil(message.bijou?.myStatus)
        XCTAssertEqual(message.bijou?.visibility, .private_)
    }
}
