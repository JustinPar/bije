import XCTest
@testable import BijeKit

final class HTTPAPIClientTests: XCTestCase {
    private let base = URL(string: "http://localhost:8080")!
    private var unauthorizedTokens: [String] = []
    private var networkResults: [Bool] = []

    override func setUp() {
        StubURLProtocol.reset()
        unauthorizedTokens = []
        networkResults = []
    }

    private func client(token: String? = "tok") -> HTTPAPIClient {
        HTTPAPIClient(baseURL: base, tokens: InMemoryTokenStore(token), session: StubURLProtocol.session(),
                      hooks: APIHooks(onNetworkResult: { [unowned self] in networkResults.append($0) },
                                      onUnauthorized: { [unowned self] in unauthorizedTokens.append($0) }))
    }

    private func respond(_ status: Int, _ json: String) {
        StubURLProtocol.handler = { _ in .init(status: status, body: Data(json.utf8)) }
    }

    func testAuthenticatedRequestCarriesBearerAndSnakeCaseBody() async throws {
        StubURLProtocol.handler = { _ in
            .init(status: 201, body: Data(#"{"id":"m1","conversation_id":"g","seq":1,"author_id":"me","kind":"text","body":"Salut","media_id":null,"reply_to_id":null,"client_id":"c1","created_at":"2026-09-30T14:03:22Z","edited_at":null,"deleted_at":null}"#.utf8))
        }
        let message = try await client().sendMessage(conversationId: "g", SendMessageRequest(
            clientId: "c1", kind: "text", body: "Salut", mediaId: nil, replyToId: nil))
        XCTAssertEqual(message.seq, 1)
        let request = try XCTUnwrap(StubURLProtocol.captured.first)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.absoluteString, "http://localhost:8080/conversations/g/messages")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer tok")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(String(decoding: request.httpBody ?? Data(), as: UTF8.self),
                       #"{"body":"Salut","client_id":"c1","kind":"text"}"#)
        XCTAssertEqual(networkResults, [true])
    }

    func testRegisterSendsNoToken() async throws {
        StubURLProtocol.handler = { _ in .init(status: 201, body: try Fixture.data("session")) }
        _ = try await client().register(RegisterRequest(inviteCode: "9f86d081884c7d65", displayName: "Léa",
                                                        password: "12345678", deviceName: nil))
        XCTAssertNil(StubURLProtocol.captured.first?.value(forHTTPHeaderField: "Authorization"))
    }

    func testErrorBodyBecomesTypedErrorAnd401FiresHook() async {
        respond(401, #"{"error":{"code":"invalid_credentials","message":"invalid or missing token"}}"#)
        do {
            _ = try await client().sync(since: 5)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? APIError, .http(status: 401, code: "invalid_credentials", message: "invalid or missing token"))
        }
        XCTAssertEqual(StubURLProtocol.captured.first?.url?.absoluteString, "http://localhost:8080/sync?since=5")
        XCTAssertEqual(unauthorizedTokens, ["tok"])
    }

    func testBadLoginDoesNotFireUnauthorizedHook() async {
        respond(401, #"{"error":{"code":"invalid_credentials","message":"invalid name or password"}}"#)
        _ = try? await client(token: nil).login(LoginRequest(displayName: "x", password: "y", deviceName: nil))
        XCTAssertEqual(unauthorizedTokens, [])
    }

    func testTransportFailureIsReported() async {
        StubURLProtocol.handler = nil   // the stub fails with notConnectedToInternet
        do {
            _ = try await client().users()
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? APIError, .transport(.notConnectedToInternet))
        }
        XCTAssertEqual(networkResults, [false])
    }

    func testSyncResetIs409WithCode() async {
        StubURLProtocol.handler = { _ in .init(status: 409, body: try Fixture.data("error")) }
        do {
            _ = try await client().sync(since: 3)
            XCTFail("expected an error")
        } catch let error as APIError {
            XCTAssertEqual(error.code, "sync_reset")
            XCTAssertTrue(error.isDefinitive)
        } catch {
            XCTFail("\(error)")
        }
    }

    func testEmojiIsPercentEncodedInPath() async throws {
        respond(204, "")
        try await client().setReaction(messageId: "m1", emoji: "👨‍👩‍👧")
        XCTAssertEqual(StubURLProtocol.captured.first?.url?.absoluteString,
                       "http://localhost:8080/messages/m1/reactions/%F0%9F%91%A8%E2%80%8D%F0%9F%91%A9%E2%80%8D%F0%9F%91%A7")
        XCTAssertEqual(StubURLProtocol.captured.first?.httpMethod, "PUT")
    }

    func testSummaryUsesLongTimeout() async throws {
        StubURLProtocol.handler = { _ in .init(status: 200, body: try Fixture.data("summary")) }
        let summary = try await client().summary(conversationId: "g")
        XCTAssertEqual(summary.toSeq, 58)
        let request = try XCTUnwrap(StubURLProtocol.captured.first)
        XCTAssertGreaterThanOrEqual(request.timeoutInterval, 300)
        XCTAssertEqual(request.url?.path, "/conversations/g/ai/summary")
    }

    /// `/traduire` waits for the AI on the server (up to 180 s): its send waits longer than an ordinary one.
    func testATranslationSendWaitsForTheAi() async throws {
        StubURLProtocol.handler = { _ in .init(status: 201, body: try Fixture.data("translated_message")) }
        let message = try await client().sendMessage(conversationId: "g", SendMessageRequest(
            clientId: "c1", kind: "text", body: "/traduire anglais On se voit samedi ?", mediaId: nil, replyToId: nil,
            locale: "fr-FR"))
        XCTAssertEqual(message.translation?.original, "On se voit samedi ?")
        _ = try await client().sendMessage(conversationId: "g", SendMessageRequest(
            clientId: "c2", kind: "text", body: "Salut", mediaId: nil, replyToId: nil))
        XCTAssertEqual(StubURLProtocol.captured.map(\.timeoutInterval), [200, 30])
    }

    /// « Traduire » (2026-11-07): the device's language as `locale`, no `lang`; « Traduire en… » sends the code; both
    /// wait for the AI like `/traduire`. The languages are a plain GET.
    func testPrivateTranslationRoutes() async throws {
        StubURLProtocol.handler = { request in
            request.httpMethod == "GET" ? .init(status: 200, body: try Fixture.data("translation_languages"))
                : .init(status: 200, body: try Fixture.data("private_translation"))
        }
        let translation = try await client().translateMessage(id: "m1", lang: nil, locale: "fr-FR")
        XCTAssertEqual(translation.text, "On se voit samedi ?")
        _ = try await client().translateMessage(id: "m1", lang: "es", locale: "fr-FR")
        let languages = try await client().translationLanguages()
        XCTAssertEqual(languages.map(\.code), ["fr", "en", "es"])
        let requests = StubURLProtocol.captured
        XCTAssertEqual(requests.map(\.httpMethod), ["POST", "POST", "GET"])
        XCTAssertEqual(requests.map { $0.url?.path }, ["/messages/m1/translation", "/messages/m1/translation",
                                                       "/translation/languages"])
        XCTAssertEqual(requests.map(\.timeoutInterval), [200, 200, 30])
        XCTAssertEqual(String(decoding: requests[0].httpBody ?? Data(), as: UTF8.self), #"{"locale":"fr-FR"}"#)
        XCTAssertEqual(String(decoding: requests[1].httpBody ?? Data(), as: UTF8.self), #"{"lang":"es","locale":"fr-FR"}"#)
    }

    /// Public groups (#15): the list, then joining one (no body, the creation's answer).
    func testPublicGroupsRoutes() async throws {
        StubURLProtocol.handler = { request in
            switch request.httpMethod {
            case "GET": .init(status: 200, body: try Fixture.data("public_conversations"))
            case "PUT": .init(status: 204, body: Data())
            default: .init(status: 200, body: try Fixture.data("conversation_with_members"))
            }
        }
        let page = try await client().publicConversations()
        XCTAssertEqual(page.conversations.map(\.memberCount), [2])
        XCTAssertEqual(page.conversations.map(\.isNew), [true])
        XCTAssertEqual(page.listedAt, "2026-10-20T09:15:02.123456Z")
        try await client().markPublicGroupsSeen(listedAt: nil)
        let joined = try await client().joinConversation(id: "c0000000-0000-4000-8000-00000000000c")
        XCTAssertEqual(joined.conversation.visibility, "public")
        XCTAssertEqual(StubURLProtocol.captured.map { "\($0.httpMethod ?? "") \($0.url?.path ?? "")" }, [
            "GET /conversations/public",
            "PUT /conversations/public/seen",
            "POST /conversations/c0000000-0000-4000-8000-00000000000c/join",
        ])
        XCTAssertNil(StubURLProtocol.captured[1].httpBody, "the visit has no body")
        XCTAssertNil(StubURLProtocol.captured.last?.httpBody)
    }

    /// The visit as of the list seen: its `listed_at` in the body.
    func testThePublicGroupsVisitSendsTheListedAt() async throws {
        respond(204, "")
        try await client().markPublicGroupsSeen(listedAt: "2026-10-20T09:15:02.123456Z")
        let request = try XCTUnwrap(StubURLProtocol.captured.first)
        XCTAssertEqual(request.httpMethod, "PUT")
        XCTAssertEqual(request.url?.path, "/conversations/public/seen")
        XCTAssertEqual(String(decoding: request.httpBody ?? Data(), as: UTF8.self),
                       #"{"listed_at":"2026-10-20T09:15:02.123456Z"}"#)
    }

    func testGroupRoleRoutes() async throws {
        respond(204, "")
        try await client().setMemberRole(conversationId: "g", userId: "tom", role: .admin)
        try await client().transferOwner(conversationId: "g", userId: "tom")
        XCTAssertEqual(StubURLProtocol.captured.map { "\($0.httpMethod ?? "") \($0.url?.path ?? "")" },
                       ["PATCH /conversations/g/members/tom", "PUT /conversations/g/owner"])
        XCTAssertEqual(StubURLProtocol.captured.map { String(decoding: $0.httpBody ?? Data(), as: UTF8.self) },
                       [#"{"role":"admin"}"#, #"{"user_id":"tom"}"#])
    }

    func testNewMemberRoleIsAConversationPatch() async throws {
        StubURLProtocol.handler = { _ in .init(status: 200, body: try Fixture.data("conversation")) }
        let conversation = try await client().updateConversation(id: "g", UpdateConversationRequest(newMemberRole: .member))
        XCTAssertEqual(conversation.newMemberRole, "member")
        let request = try XCTUnwrap(StubURLProtocol.captured.first)
        XCTAssertEqual(request.httpMethod, "PATCH")
        XCTAssertEqual(request.url?.path, "/conversations/g")
        XCTAssertEqual(String(decoding: request.httpBody ?? Data(), as: UTF8.self), #"{"new_member_role":"member"}"#)
    }

    func testMuteSendsRFC3339OrEmptyBody() async throws {
        respond(204, "")
        try await client().mute(conversationId: "g", until: Timestamp.parse("2026-10-01T10:00:00Z"))
        try await client().mute(conversationId: "g", until: nil)
        XCTAssertEqual(StubURLProtocol.captured.map { String(decoding: $0.httpBody ?? Data(), as: UTF8.self) },
                       [#"{"muted_until":"2026-10-01T10:00:00Z"}"#, "{}"])
    }

    func testDefinitiveErrorRule() {
        XCTAssertTrue(APIError.http(status: 400, code: "bad_request", message: "").isDefinitive)
        XCTAssertTrue(APIError.http(status: 413, code: "media_too_large", message: "").isDefinitive)
        XCTAssertFalse(APIError.http(status: 401, code: "invalid_credentials", message: "").isDefinitive)
        XCTAssertFalse(APIError.http(status: 429, code: "rate_limited", message: "").isDefinitive)
        XCTAssertFalse(APIError.http(status: 503, code: "ai_unavailable", message: "").isDefinitive)
        XCTAssertFalse(APIError.transport(.timedOut).isDefinitive)
    }

    func testMultipartBody() {
        let body = MultipartBody(file: Data([0xFF, 0xD8, 0xFF]), purpose: .avatar, boundary: "XYZ")
        XCTAssertEqual(body.contentType, "multipart/form-data; boundary=XYZ")
        let text = String(decoding: body.data, as: UTF8.self)
        XCTAssertTrue(text.hasPrefix("--XYZ\r\nContent-Disposition: form-data; name=\"purpose\"\r\n\r\navatar\r\n--XYZ\r\n"))
        XCTAssertTrue(text.contains("Content-Disposition: form-data; name=\"file\"; filename=\"photo.jpg\"\r\nContent-Type: image/jpeg\r\n\r\n"))
        XCTAssertTrue(text.hasSuffix("\r\n--XYZ--\r\n"))
    }

    func testMediaAuthOnlyForMediaPathsOnOurHost() {
        let media = URLRequest(url: MediaAuth.url(baseURL: base, mediaId: "abc", thumbnail: true))
        XCTAssertEqual(media.url?.absoluteString, "http://localhost:8080/media/abc/thumb")
        XCTAssertEqual(MediaAuth.authorize(media, baseURL: base, token: "tok").value(forHTTPHeaderField: "Authorization"),
                       "Bearer tok")
        let other = URLRequest(url: URL(string: "http://example.com/media/abc")!)
        XCTAssertNil(MediaAuth.authorize(other, baseURL: base, token: "tok").value(forHTTPHeaderField: "Authorization"))
        let sync = URLRequest(url: URL(string: "http://localhost:8080/sync")!)
        XCTAssertNil(MediaAuth.authorize(sync, baseURL: base, token: "tok").value(forHTTPHeaderField: "Authorization"))
    }

    func testUploadCarriesBearerMultipartAndBody() async throws {
        StubURLProtocol.handler = { _ in .init(status: 201, body: try Fixture.data("upload")) }
        _ = try await client().uploadMedia(Data([0xFF, 0xD8, 0xFF]), purpose: .avatar) { _ in }
        let request = try XCTUnwrap(StubURLProtocol.captured.first)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.path, "/media")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer tok")
        let contentType = try XCTUnwrap(request.value(forHTTPHeaderField: "Content-Type"))
        let prefix = "multipart/form-data; boundary="
        XCTAssertTrue(contentType.hasPrefix(prefix))
        let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
        XCTAssertTrue(body.contains("name=\"purpose\"\r\n\r\navatar\r\n"))
        XCTAssertTrue(body.contains("name=\"file\"; filename=\"photo.jpg\""))
        XCTAssertTrue(body.hasPrefix("--" + contentType.dropFirst(prefix.count)))
    }

    func testGifRoutes() async throws {
        StubURLProtocol.handler = { _ in .init(status: 200, body: try Fixture.data("gif_search")) }
        let trending = try await client().gifsTrending(page: 1)
        XCTAssertEqual(trending.items.count, 2)
        _ = try await client().gifsSearch(query: "chat qui danse & co", page: 3)
        XCTAssertEqual(StubURLProtocol.captured.map { $0.url?.absoluteString },
                       ["http://localhost:8080/gifs/trending?page=1",
                        "http://localhost:8080/gifs/search?q=chat%20qui%20danse%20%26%20co&page=3"])
        respond(503, #"{"error":{"code":"gifs_unavailable","message":"GIF search is not configured"}}"#)
        do {
            _ = try await client().gifsTrending(page: 1)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual((error as? APIError)?.code, "gifs_unavailable")
        }
    }

    func testUploadFileCarriesItsNameAndType() async throws {
        StubURLProtocol.handler = { _ in .init(status: 201, body: try Fixture.data("upload_file")) }
        let upload = try await client().uploadFile(Data([1, 2]), name: "Compte rendu été 2026.pdf", mime: "application/pdf") { _ in }
        XCTAssertEqual(upload.fileName, "Compte rendu été 2026.pdf")
        let request = try XCTUnwrap(StubURLProtocol.captured.first)
        XCTAssertEqual(request.url?.path, "/media")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer tok")
        let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
        XCTAssertTrue(body.contains("name=\"purpose\"\r\n\r\nfile\r\n"))
        XCTAssertTrue(body.contains("name=\"file_name\"\r\n\r\nCompte rendu été 2026.pdf\r\n"))
        XCTAssertTrue(body.contains("name=\"file\"; filename=\"Compte rendu _t_ 2026.pdf\"\r\nContent-Type: application/pdf\r\n"))
    }

    func testUploadTooLargeMapsToTypedError() async {
        respond(413, #"{"error":{"code":"media_too_large","message":"file too large"}}"#)
        do {
            _ = try await client().uploadMedia(Data([0xFF]), purpose: .avatar) { _ in }
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? APIError, .http(status: 413, code: "media_too_large", message: "file too large"))
        }
    }

    // MARK: Bijoux

    private func lastRequest() throws -> (method: String, url: String, body: String) {
        let request = try XCTUnwrap(StubURLProtocol.captured.last)
        return (request.httpMethod ?? "", request.url?.absoluteString ?? "",
                String(decoding: request.httpBody ?? Data(), as: UTF8.self))
    }

    func testBijouListAndReads() async throws {
        StubURLProtocol.handler = { _ in .init(status: 200, body: try Fixture.data("bijoux_page")) }
        let page = try await client().bijoux(when: .past, before: "a b=")
        XCTAssertEqual(page.items.count, 1)
        XCTAssertEqual(try lastRequest().url, "http://localhost:8080/bijoux?when=past&before=a%20b%3D")
        _ = try await client().bijoux(when: .upcoming, before: nil)
        XCTAssertEqual(try lastRequest().url, "http://localhost:8080/bijoux?when=upcoming")
        StubURLProtocol.handler = { _ in .init(status: 200, body: try Fixture.data("bijou")) }
        _ = try await client().bijou(id: "b1")
        XCTAssertEqual(try lastRequest().url, "http://localhost:8080/bijoux/b1")
    }

    /// Spec 2026-11-20-conversation-bijoux-design.md: the Bijoux born in a conversation, and its search with them.
    func testConversationBijouxAndTheSearchWithThem() async throws {
        StubURLProtocol.handler = { _ in .init(status: 200, body: try Fixture.data("conversation_bijoux")) }
        let bijoux = try await client().conversationBijoux(conversationId: "g")
        XCTAssertEqual(bijoux.map(\.title), ["Les 30 ans de Rob"])
        var sent = try lastRequest()
        XCTAssertEqual([sent.method, sent.url], ["GET", "http://localhost:8080/conversations/g/bijoux"])

        StubURLProtocol.handler = { _ in .init(status: 200, body: try Fixture.data("search_page")) }
        _ = try await client().searchMessages(query: "gare", conversationId: "g", includeBijoux: true, before: "a1",
                                              limit: 30)
        sent = try lastRequest()
        XCTAssertEqual([sent.method, sent.url],
                       ["GET", "http://localhost:8080/search/messages?q=gare&conversation_id=g&include_bijoux=true&before=a1&limit=30"])
        _ = try await client().searchMessages(query: "gare", conversationId: "g", includeBijoux: false, before: nil,
                                              limit: 30)
        XCTAssertEqual(try lastRequest().url, "http://localhost:8080/search/messages?q=gare&conversation_id=g&limit=30")
        _ = try await client().searchMessages(query: "gare", conversationId: nil, includeBijoux: true, before: nil,
                                              limit: 30)
        XCTAssertEqual(try lastRequest().url, "http://localhost:8080/search/messages?q=gare&limit=30",
                       "the global search covers every conversation already")
    }

    func testBijouWritesUseTheContractRoutes() async throws {
        StubURLProtocol.handler = { _ in .init(status: 200, body: try Fixture.data("bijou")) }
        let api = client()
        _ = try await api.createBijou(BijouForm(clientId: "c1", title: "Brunch",
                                                startsAt: try XCTUnwrap(Timestamp.parse("2026-10-24T19:00:00Z"))))
        var sent = try lastRequest()
        XCTAssertEqual([sent.method, sent.url], ["POST", "http://localhost:8080/bijoux"])
        XCTAssertEqual(sent.body, #"{"client_id":"c1","starts_at":"2026-10-24T19:00:00Z","title":"Brunch"}"#)
        _ = try await api.updateBijou(id: "b1", BijouForm(clientId: "ignored", title: "Brunch 2", inviteUserIds: ["u"],
                                                          clearing: [.description]))
        sent = try lastRequest()
        XCTAssertEqual([sent.method, sent.url], ["PATCH", "http://localhost:8080/bijoux/b1"])
        XCTAssertEqual(sent.body, #"{"description":null,"title":"Brunch 2"}"#)
        _ = try await api.respond(bijouId: "b1", status: .maybe)
        sent = try lastRequest()
        XCTAssertEqual([sent.method, sent.url, sent.body], ["PUT", "http://localhost:8080/bijoux/b1/response", #"{"status":"maybe"}"#])
        _ = try await api.invite(bijouId: "b1", userIds: ["u1", "u2"])
        sent = try lastRequest()
        XCTAssertEqual([sent.method, sent.url, sent.body],
                       ["POST", "http://localhost:8080/bijoux/b1/invitations", #"{"user_ids":["u1","u2"]}"#])
        _ = try await api.uninvite(bijouId: "b1", userId: "u2")
        sent = try lastRequest()
        XCTAssertEqual([sent.method, sent.url], ["DELETE", "http://localhost:8080/bijoux/b1/invitations/u2"])
        _ = try await api.cancelBijou(id: "b1")
        sent = try lastRequest()
        XCTAssertEqual([sent.method, sent.url], ["POST", "http://localhost:8080/bijoux/b1/cancel"])
    }

    func testShareBijouSendsInviteMembersOnlyWhenAsked() async throws {
        StubURLProtocol.handler = { _ in .init(status: 201, body: try Fixture.data("bijou_message")) }
        let message = try await client().shareBijou(id: "b1", conversationId: "g", clientId: "c1", inviteMembers: true)
        XCTAssertEqual(message.bijou?.header, "created")
        var sent = try lastRequest()
        XCTAssertEqual([sent.method, sent.url], ["POST", "http://localhost:8080/bijoux/b1/share"])
        XCTAssertEqual(sent.body, #"{"client_id":"c1","conversation_id":"g","invite_members":true}"#)
        _ = try await client().shareBijou(id: "b1", conversationId: "g", clientId: "c2", inviteMembers: false)
        sent = try lastRequest()
        XCTAssertEqual(sent.body, #"{"client_id":"c2","conversation_id":"g"}"#)
    }

    func testSuggestionsAndCalendarFeedRoutes() async throws {
        StubURLProtocol.handler = { _ in .init(status: 200, body: try Fixture.data("bijou_suggestion")) }
        let suggestions = try await client().bijouSuggestions()
        XCTAssertEqual(suggestions.map(\.title), ["Bière"])
        XCTAssertEqual(try lastRequest().url, "http://localhost:8080/bijoux/suggestions")
        StubURLProtocol.handler = { _ in .init(status: 204, body: Data()) }
        try await client().dismissSuggestion(id: "s1")
        var sent = try lastRequest()
        XCTAssertEqual([sent.method, sent.url], ["DELETE", "http://localhost:8080/bijoux/suggestions/s1"])
        StubURLProtocol.handler = { _ in .init(status: 200, body: try Fixture.data("calendar_feed")) }
        let feed = try await client().calendarFeed()
        XCTAssertTrue(feed.url.hasPrefix("webcal://"))
        XCTAssertEqual(try lastRequest().url, "http://localhost:8080/me/calendar-feed")
        _ = try await client().resetCalendarFeed()
        sent = try lastRequest()
        XCTAssertEqual([sent.method, sent.url], ["POST", "http://localhost:8080/me/calendar-feed/reset"])
    }

    func testBannerUploadIsAJpegPhoto() {
        XCTAssertEqual(MediaPurpose.banner.rawValue, "banner")
        XCTAssertEqual(MediaPurpose.banner.mimeType, "image/jpeg")
    }
}
