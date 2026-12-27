import XCTest
@testable import BijeKit

/// « Inviter quelqu'un » (spec docs/superpowers/specs/2026-12-27-one-click-server-design.md): texts the same on every
/// client, the lines of « Invitations en cours », the failures.
final class InvitesTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        calendar.locale = Locale(identifier: "fr_FR")
        return calendar
    }

    private let now = Timestamp.parse("2026-12-27T10:00:00Z")!

    private func invites() throws -> [InviteDTO] {
        try Fixture.decode(InviteListResponse.self, "invite_list").invites
    }

    func testTexts() {
        XCTAssertEqual(Invites.title, "Inviter quelqu'un")
        XCTAssertEqual(Invites.help, "Le lien est valable 7 jours. Toute personne qui l'a peut créer un compte sur ce serveur.")
        XCTAssertEqual(Invites.create, "Créer le lien")
        XCTAssertEqual(Invites.current, "Invitations en cours")
        XCTAssertEqual(Invites.empty, "Aucune invitation en cours.")
        XCTAssertEqual(Invites.copy, "Copier")
        XCTAssertEqual(Invites.revoke, "Retirer")
    }

    func testOnePersonOrSeveral() {
        XCTAssertEqual(Invites.Audience.allCases.map(\.label), ["Une personne", "Plusieurs personnes"])
        XCTAssertEqual(Invites.Audience.allCases.map(\.uses), [1, 10])
        XCTAssertEqual(Invites.Audience.several.request, CreateInviteRequest(uses: 10))
        XCTAssertNil(Invites.Audience.one.request.days, "7 days: the server's default")
    }

    /// The body sent: only `uses` (`days` left out).
    func testTheRequestSendsOnlyTheSignUps() throws {
        let body = try BijeJSON.encoder().encode(Invites.Audience.one.request)
        XCTAssertEqual(String(decoding: body, as: UTF8.self), #"{"uses":1}"#)
    }

    func testShareText() {
        XCTAssertEqual(Invites.shareText(link: "https://b.example/invite/abc"),
                       "Rejoins-moi sur Bije : https://b.example/invite/abc")
    }

    func testARowSaysWhatIsLeftAndUntilWhen() throws {
        let list = try invites()
        XCTAssertEqual(Invites.row(list[0], now: now, calendar: calendar),
                       "10 inscriptions restantes · jusqu'au 3 janvier 2027")
        XCTAssertEqual(Invites.row(list[1], now: now, calendar: calendar),
                       "1 inscription restante · jusqu'au 2 janvier 2027")
        var sameYear = list[1]
        // 23:30 UTC is already the next day in Paris.
        sameYear.expiresAt = try XCTUnwrap(Timestamp.parse("2026-12-30T23:30:00Z"))
        XCTAssertEqual(Invites.row(sameYear, now: now, calendar: calendar), "1 inscription restante · jusqu'au 31 décembre")
    }

    func testANewInvitationGoesFirstAndAWithdrawnOneGoes() throws {
        let list = try invites()
        let new = InviteDTO(code: "aaaaaaaaaaaaaaaa", link: "https://bije.example.org/invite/aaaaaaaaaaaaaaaa", usesLeft: 1,
                            expiresAt: now, createdAt: now)
        XCTAssertEqual(Invites.adding(new, to: list).map(\.code), [new.code] + list.map(\.code))
        XCTAssertEqual(Invites.adding(list[1], to: list).map(\.code), [list[1].code, list[0].code], "never twice")
        XCTAssertEqual(Invites.removing(list[0].code, from: list), [list[1]])
    }

    func testFailures() {
        XCTAssertEqual(UserFacingError.message(for: InviteFailure.tooMany), "Tu as déjà 20 invitations en cours. Retires-en une.")
        XCTAssertEqual(UserFacingError.message(for: InviteFailure.unsupported), "Ton serveur ne propose pas encore les invitations.")
        XCTAssertTrue(Invites.isUnsupported(APIError.http(status: 404, code: "not_found", message: "")))
        XCTAssertTrue(Invites.isUnsupported(APIError.http(status: 405, code: "http_405", message: "")))
        XCTAssertTrue(Invites.isUnsupported(InviteFailure.unsupported))
        XCTAssertFalse(Invites.isUnsupported(InviteFailure.tooMany))
        XCTAssertFalse(Invites.isUnsupported(APIError.http(status: 500, code: "internal", message: "")))
        XCTAssertFalse(Invites.isUnsupported(APIError.transport(.notConnectedToInternet)))
    }

    func testTheHostingLink() {
        XCTAssertEqual(AppConfig.hostingPrompt, "Pas encore de serveur ? Héberger le tien")
        XCTAssertEqual(AppConfig.hostingURL.absoluteString, "https://justinpar.github.io/bije/heberger.html")
    }
}

@MainActor
final class InviteSessionTests: XCTestCase {
    private var store: Store!
    private var api: FakeAPIClient!
    private var live: LiveSession!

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

    func testCreatingSendsTheSignUpsAndAnswersTheInvitation() async throws {
        let invite = try Fixture.decode(InviteDTO.self, "invite")
        api.createInviteHandler = { _ in invite }
        let created = try await live.createInvite(for: .several)
        XCTAssertEqual(created, invite)
        XCTAssertEqual(api.inviteRequests, [CreateInviteRequest(uses: 10)])
    }

    func testCreatingPastTwentyIsSaidAsSuch() async throws {
        api.createInviteHandler = { _ in
            throw APIError.http(status: 400, code: "bad_request", message: "too many active invitations (at most 20)")
        }
        do {
            _ = try await live.createInvite(for: .one)
            XCTFail("refused")
        } catch {
            XCTAssertEqual(error as? InviteFailure, .tooMany)
        }
    }

    func testAnOlderServerHasNoInvitations() async throws {
        let old = APIError.http(status: 404, code: "not_found", message: "")
        api.createInviteHandler = { _ in throw old }
        api.invitesResult = .failure(old)
        do {
            _ = try await live.createInvite(for: .one)
            XCTFail("older server")
        } catch {
            XCTAssertEqual(error as? InviteFailure, .unsupported)
        }
        do {
            _ = try await live.loadInvites()
            XCTFail("older server")
        } catch {
            XCTAssertEqual(error as? InviteFailure, .unsupported)
        }
        let supported = await live.invitesSupported()
        XCTAssertFalse(supported)
    }

    func testOfflineTheEntryStaysAndTheErrorIsTheNetworks() async throws {
        api.invitesResult = .failure(APIError.transport(.notConnectedToInternet))
        let supported = await live.invitesSupported()
        XCTAssertTrue(supported, "offered: the screen says what is wrong")
        do {
            _ = try await live.loadInvites()
            XCTFail("offline")
        } catch {
            XCTAssertNil(error as? InviteFailure)
        }
    }

    func testListingAndWithdrawing() async throws {
        let list = try Fixture.decode(InviteListResponse.self, "invite_list").invites
        api.invitesResult = .success(list)
        let loaded = try await live.loadInvites()
        XCTAssertEqual(loaded, list)
        let supported = await live.invitesSupported()
        XCTAssertTrue(supported)
        try await live.revokeInvite(code: "9f86d081884c7d65")
        XCTAssertTrue(api.calls.contains("revokeInvite:9f86d081884c7d65"))
        // Used up, expired or withdrawn elsewhere: gone all the same.
        api.voidResult = .failure(APIError.http(status: 404, code: "not_found", message: "not found"))
        try await live.revokeInvite(code: "2c26b46b68ffc68f")
        api.voidResult = .failure(APIError.transport(.notConnectedToInternet))
        do {
            try await live.revokeInvite(code: "2c26b46b68ffc68f")
            XCTFail("offline")
        } catch {}
    }
}
