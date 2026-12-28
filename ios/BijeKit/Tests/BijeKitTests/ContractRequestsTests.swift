import XCTest
@testable import BijeKit

/// Every request `HTTPAPIClient` can send, checked against the server's description (`contract/openapi.json`, generated
/// from the server's code, see `OpenAPIOracle`): its route, its query, its body, built by the request types as the app
/// builds them. The answers are checked elsewhere (`ContractFixturesTests`); here every call gets an empty 204.
final class ContractRequestsTests: XCTestCase {
    private struct Case {
        var method: String
        var call: (HTTPAPIClient) async throws -> Void
    }

    private static let c = "c0000000-0000-4000-8000-000000000001"
    private static let m = "a0000000-0000-4000-8000-000000000002"
    private static let u = "b0000000-0000-4000-8000-000000000003"
    private static let d = "d0000000-0000-4000-8000-000000000004"
    private static let b = "e0000000-0000-4000-8000-000000000005"
    private static let o = "f0000000-0000-4000-8000-000000000006"
    private static let s = "a1000000-0000-4000-8000-000000000007"
    private static let r = "a2000000-0000-4000-8000-000000000008"

    private func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

    private func cases() -> [Case] {
        let (c, m, u, d, b, o, s, r) = (Self.c, Self.m, Self.u, Self.d, Self.b, Self.o, Self.s, Self.r)
        let style = MessageStyle(bubble: RGB(red: 0.1, green: 0.2, blue: 0.3), text: RGB(red: 1, green: 1, blue: 1), typeface: .serif)
        let full = BijouForm(title: "Pique-nique", description: "Apportez à boire", location: "Parc",
                             startsAt: date("2026-12-05T11:00:00Z"), endsAt: date("2026-12-05T15:00:00Z"), bannerMediaId: m,
                             visibility: .public_, guestsCanInvite: true, originConversationId: c, inviteUserIds: [u],
                             inviteOriginMembers: true, suggestionId: s)
        let cleared = BijouForm(clientId: nil, title: "Pique-nique", clearing: [.description, .location, .endsAt, .bannerMediaId])
        return [
            Case(method: "register") { _ = try await $0.register(RegisterRequest(inviteCode: "INVITE", displayName: "Ana", password: "un mot de passe", deviceName: "iPhone")) },
            Case(method: "register") { _ = try await $0.register(RegisterRequest(inviteCode: "INVITE", displayName: "Ana", password: "un mot de passe", deviceName: nil)) },
            Case(method: "login") { _ = try await $0.login(LoginRequest(displayName: "Ana", password: "un mot de passe", deviceName: "Mac")) },
            Case(method: "logout") { try await $0.logout() },
            Case(method: "registerPushToken") { try await $0.registerPushToken(PushTokenRequest(apnsToken: "apns-token")) },
            Case(method: "registerPushToken") {
                try await $0.registerPushToken(PushTokenRequest(apnsToken: "apns-token", computesBadge: true,
                                                                pushKey: "mQKJY/+3Muj/R2bkFdMy6oykjipgFEv1lLx8fH/Nezg=",
                                                                keyId: "k1_A-b", apnsSandbox: true))
            },
            Case(method: "unregisterPushToken") { try await $0.unregisterPushToken() },
            Case(method: "checkInvite") { _ = try await $0.checkInvite(code: "9f86d081884c7d65") },
            Case(method: "me") { _ = try await $0.me() },
            Case(method: "serverInfo") { _ = try await $0.serverInfo() },
            Case(method: "updateServerInfo") { _ = try await $0.updateServerInfo(ServerInfoChange(name: "Asso du quartier", shortName: "Asso", color: .set("#7c3aed"))) },
            Case(method: "updateServerInfo") { _ = try await $0.updateServerInfo(ServerInfoChange(color: .remove)) },
            Case(method: "setServerIcon") { _ = try await $0.setServerIcon(mediaId: m) },
            Case(method: "removeServerIcon") { _ = try await $0.removeServerIcon() },
            Case(method: "devices") { _ = try await $0.devices() },
            Case(method: "revokeDevice") { try await $0.revokeDevice(id: d) },
            Case(method: "users") { _ = try await $0.users() },
            Case(method: "updateProfile") { _ = try await $0.updateProfile(UpdateProfileRequest(displayName: "Ana", avatar: .set(m), messageStyle: .set(style))) },
            Case(method: "updateProfile") { _ = try await $0.updateProfile(UpdateProfileRequest(avatar: .remove, messageStyle: .reset)) },
            Case(method: "deleteAccount") { try await $0.deleteAccount(password: "un mot de passe") },
            Case(method: "register") { _ = try await $0.register(RegisterRequest(inviteCode: "INVITE", displayName: "Ana", password: "un mot de passe", deviceName: "iPhone", acceptedTerms: true)) },
            Case(method: "acceptTerms") { try await $0.acceptTerms() },
            Case(method: "blockUser") { try await $0.blockUser(id: u) },
            Case(method: "unblockUser") { try await $0.unblockUser(id: u) },
            Case(method: "reportMessage") { try await $0.reportMessage(id: m, reason: "Insultes") },
            Case(method: "reportMessage") { try await $0.reportMessage(id: m, reason: nil) },
            Case(method: "createInvite") { _ = try await $0.createInvite(CreateInviteRequest(uses: 1)) },
            Case(method: "createInvite") { _ = try await $0.createInvite(Invites.Audience.several.request) },
            Case(method: "createInvite") { _ = try await $0.createInvite(CreateInviteRequest(uses: 20, days: 30)) },
            Case(method: "createInvite") { _ = try await $0.createInvite(CreateInviteRequest()) },
            Case(method: "invites") { _ = try await $0.invites() },
            Case(method: "revokeInvite") { try await $0.revokeInvite(code: "9f86d081884c7d65") },
            Case(method: "sync") { _ = try await $0.sync(since: 0) },
            Case(method: "sync") { _ = try await $0.sync(since: 1234) },
            Case(method: "createConversation") { _ = try await $0.createConversation(CreateConversationRequest(kind: "group", title: "Famille", memberIds: [u], visibility: "public")) },
            Case(method: "createConversation") { _ = try await $0.createConversation(CreateConversationRequest(kind: "direct", title: nil, memberIds: [u])) },
            Case(method: "updateConversation") {
                _ = try await $0.updateConversation(id: c, UpdateConversationRequest(title: "Famille", avatar: .set(m), avatarEmoji: .remove,
                                                                                    description: .set("Le groupe"), aiInstructions: .remove, visibility: "private"))
            },
            Case(method: "updateConversation") { _ = try await $0.updateConversation(id: c, UpdateConversationRequest(avatarEmoji: .set("🌻"), aiInstructions: .set("Tutoie"))) },
            Case(method: "updateConversation") { _ = try await $0.updateConversation(id: c, UpdateConversationRequest(newMemberRole: .admin)) },
            Case(method: "updateConversation") { _ = try await $0.updateConversation(id: c, UpdateConversationRequest(aiMemoryEnabled: true, aiMemoryBackfill: true)) },
            Case(method: "updateConversation") { _ = try await $0.updateConversation(id: c, UpdateConversationRequest(agentsBlocked: true)) },
            Case(method: "publicConversations") { _ = try await $0.publicConversations() },
            Case(method: "commands") { _ = try await $0.commands() },
            Case(method: "bijouDraft") { _ = try await $0.bijouDraft(text: "/bijou pique-nique samedi midi") },
            Case(method: "scheduleReminder") { _ = try await $0.scheduleReminder(conversationId: c, ReminderRequest(clientId: "client-1", text: "/rappel demain 9h", replyToId: m)) },
            Case(method: "scheduleReminder") { _ = try await $0.scheduleReminder(conversationId: c, ReminderRequest(clientId: "client-2", text: "/rappelperso dans 2 heures", replyToId: nil)) },
            Case(method: "reminders") { _ = try await $0.reminders() },
            Case(method: "deleteReminder") { try await $0.deleteReminder(id: r) },
            Case(method: "translateMessage") { _ = try await $0.translateMessage(id: m, lang: "anglais", locale: "fr-FR") },
            Case(method: "translateMessage") { _ = try await $0.translateMessage(id: m, lang: nil, locale: nil) },
            Case(method: "translationLanguages") { _ = try await $0.translationLanguages() },
            Case(method: "markPublicGroupsSeen") { try await $0.markPublicGroupsSeen(listedAt: nil) },
            Case(method: "markPublicGroupsSeen") { try await $0.markPublicGroupsSeen(listedAt: "2026-11-01T10:00:00Z") },
            Case(method: "joinConversation") { _ = try await $0.joinConversation(id: c) },
            Case(method: "addMember") { try await $0.addMember(conversationId: c, userId: u) },
            Case(method: "removeMember") { try await $0.removeMember(conversationId: c, userId: u) },
            Case(method: "setMemberRole") { try await $0.setMemberRole(conversationId: c, userId: u, role: .admin) },
            Case(method: "transferOwner") { try await $0.transferOwner(conversationId: c, userId: u) },
            Case(method: "mute") { try await $0.mute(conversationId: c, until: self.date("2026-12-01T00:00:00Z")) },
            Case(method: "mute") { try await $0.mute(conversationId: c, until: nil) },
            Case(method: "setNickname") { try await $0.setNickname(conversationId: c, NicknameRequest(nickname: "Nana", title: nil)) },
            Case(method: "sendMessage") { _ = try await $0.sendMessage(conversationId: c, SendMessageRequest(clientId: "client-3", kind: "text", body: "Salut", mediaId: nil, replyToId: m, locale: "pt-BR")) },
            Case(method: "sendMessage") { _ = try await $0.sendMessage(conversationId: c, SendMessageRequest(clientId: "client-4", kind: "image", body: nil, mediaId: m, replyToId: nil)) },
            Case(method: "editMessage") { _ = try await $0.editMessage(id: m, body: "Salut !") },
            Case(method: "deleteMessage") { _ = try await $0.deleteMessage(id: m) },
            Case(method: "markRead") { _ = try await $0.markRead(conversationId: c, seq: 42) },
            Case(method: "markUnread") { try await $0.markUnread(conversationId: c) },
            Case(method: "setReaction") { try await $0.setReaction(messageId: m, emoji: "👍🏽") },
            Case(method: "unsetReaction") { try await $0.unsetReaction(messageId: m, emoji: "❤️") },
            Case(method: "uploadMedia") { _ = try await $0.uploadMedia(Data([1, 2, 3]), purpose: .message, progress: { _ in }) },
            Case(method: "uploadMedia") { _ = try await $0.uploadMedia(Data([1, 2, 3]), purpose: .voice, progress: { _ in }) },
            Case(method: "uploadMedia") { _ = try await $0.uploadMedia(Data([1, 2, 3]), purpose: .avatar, progress: { _ in }) },
            Case(method: "uploadMedia") { _ = try await $0.uploadMedia(Data([1, 2, 3]), purpose: .banner, progress: { _ in }) },
            Case(method: "uploadFile") { _ = try await $0.uploadFile(Data([1, 2, 3]), name: "Compte rendu.pdf", mime: "application/pdf", progress: { _ in }) },
            Case(method: "uploadVideo") {
                let video = FileManager.default.temporaryDirectory.appendingPathComponent("contract-\(UUID().uuidString).mp4")
                try Data([1, 2, 3]).write(to: video)
                defer { try? FileManager.default.removeItem(at: video) }
                _ = try await $0.uploadVideo(video, poster: Data([4, 5, 6]), progress: { _ in })
            },
            Case(method: "gifsTrending") { _ = try await $0.gifsTrending(page: 2) },
            Case(method: "gifsSearch") { _ = try await $0.gifsSearch(query: "chat drôle", page: 1) },
            Case(method: "uploadGif") { _ = try await $0.uploadGif(id: "klipy-123") },
            Case(method: "summary") { _ = try await $0.summary(conversationId: c) },
            Case(method: "quickReactions") { _ = try await $0.quickReactions() },
            Case(method: "setQuickReactions") { try await $0.setQuickReactions(["👍", "😂"]) },
            Case(method: "setQuickReactions") { try await $0.setQuickReactions(nil) },
            Case(method: "setQuickReactions") { try await $0.setQuickReactions(["🔥"], conversationId: c) },
            Case(method: "setGroupQuickReactions") { _ = try await $0.setGroupQuickReactions(["🎉"], conversationId: c) },
            Case(method: "setGroupQuickReactions") { _ = try await $0.setGroupQuickReactions(nil, conversationId: c) },
            Case(method: "settings") { _ = try await $0.settings() },
            Case(method: "updateSettings") { _ = try await $0.updateSettings(UpdateSettingsRequest(showOthersStyles: false, autoSavePhotos: true)) },
            Case(method: "updateConversationSettings") { _ = try await $0.updateConversationSettings(conversationId: c, ConversationSettingsRequest(showOthersStyles: true)) },
            Case(method: "updateConversationSettings") { _ = try await $0.updateConversationSettings(conversationId: c, ConversationSettingsRequest(showOthersStyles: nil)) },
            Case(method: "setConversationAutoSave") { try await $0.setConversationAutoSave(conversationId: c, value: false) },
            Case(method: "setConversationAutoSave") { try await $0.setConversationAutoSave(conversationId: c, value: nil) },
            Case(method: "shared") { _ = try await $0.shared(conversationId: c, tab: .media, before: nil, limit: 50) },
            Case(method: "shared") { _ = try await $0.shared(conversationId: c, tab: .files, before: 300, limit: 20) },
            Case(method: "searchMessages") { _ = try await $0.searchMessages(query: "pique-nique", conversationId: nil, before: nil, limit: 30) },
            Case(method: "searchMessages") { _ = try await $0.searchMessages(query: "à demain", conversationId: c, before: m, limit: 10) },
            Case(method: "searchMessages") { _ = try await $0.searchMessages(query: "apéro", conversationId: c, includeBijoux: true, before: nil, limit: 30) },
            Case(method: "askAI") { _ = try await $0.askAI(question: "Qui vient samedi ?", conversationId: nil) },
            Case(method: "askAI") { _ = try await $0.askAI(question: "Qui vient samedi ?", conversationId: c) },
            Case(method: "history") { _ = try await $0.history(conversationId: c, before: 100, limit: 50) },
            Case(method: "leaderboard") { _ = try await $0.leaderboard(conversationId: c) },
            Case(method: "aiMemory") { _ = try await $0.aiMemory(conversationId: c) },
            Case(method: "myStats") { _ = try await $0.myStats(period: .week) },
            Case(method: "myStats") { _ = try await $0.myStats(period: .all) },
            Case(method: "sendPoll") {
                _ = try await $0.sendPoll(conversationId: c, clientId: "client-5", poll: NewPollRequest(
                    question: "Quand ?", options: ["Samedi", "Dimanche"], multiple: true, anonymous: false, allowAdd: true,
                    closesAt: self.date("2026-12-01T00:00:00Z")))
            },
            Case(method: "sendPoll") {
                _ = try await $0.sendPoll(conversationId: c, clientId: "client-6", poll: NewPollRequest(
                    question: "Qui ?", options: ["Moi", "Toi"], multiple: false, anonymous: true, allowAdd: false, closesAt: nil))
            },
            Case(method: "votePoll") { _ = try await $0.votePoll(messageId: m, optionIds: [o]) },
            Case(method: "votePoll") { _ = try await $0.votePoll(messageId: m, optionIds: []) },
            Case(method: "addPollOption") { _ = try await $0.addPollOption(messageId: m, text: "Lundi") },
            Case(method: "closePoll") { _ = try await $0.closePoll(messageId: m) },
            Case(method: "bijoux") { _ = try await $0.bijoux(when: .upcoming, before: nil) },
            Case(method: "bijoux") { _ = try await $0.bijoux(when: .past, before: "2026-10-01T00:00:00Z") },
            Case(method: "bijou") { _ = try await $0.bijou(id: b) },
            Case(method: "conversationBijoux") { _ = try await $0.conversationBijoux(conversationId: c) },
            Case(method: "createBijou") { _ = try await $0.createBijou(full) },
            Case(method: "createBijou") { _ = try await $0.createBijou(BijouForm(title: "Apéro", startsAt: self.date("2026-12-01T18:00:00Z"), visibility: .private_)) },
            Case(method: "updateBijou") { _ = try await $0.updateBijou(id: b, full) },
            Case(method: "updateBijou") { _ = try await $0.updateBijou(id: b, cleared) },
            Case(method: "respond") { _ = try await $0.respond(bijouId: b, status: .maybe) },
            Case(method: "invite") { _ = try await $0.invite(bijouId: b, userIds: [u]) },
            Case(method: "uninvite") { _ = try await $0.uninvite(bijouId: b, userId: u) },
            Case(method: "shareBijou") { _ = try await $0.shareBijou(id: b, conversationId: c, clientId: "client-7", inviteMembers: true) },
            Case(method: "cancelBijou") { _ = try await $0.cancelBijou(id: b) },
            Case(method: "bijouSuggestions") { _ = try await $0.bijouSuggestions() },
            Case(method: "dismissSuggestion") { try await $0.dismissSuggestion(id: s) },
            Case(method: "calendarFeed") { _ = try await $0.calendarFeed() },
            Case(method: "resetCalendarFeed") { _ = try await $0.resetCalendarFeed() },
        ]
    }

    override func setUp() {
        StubURLProtocol.reset()
        // The 204 does not decode into most answers: only the request matters here.
        StubURLProtocol.handler = { _ in .init(status: 204, body: Data()) }
    }

    func testEveryRequestIsOneTheServerDescribes() async throws {
        let oracle = try OpenAPIOracle.load()
        let client = HTTPAPIClient(baseURL: URL(string: "http://localhost:8080")!, tokens: InMemoryTokenStore("tok"),
                                   session: StubURLProtocol.session())
        var problems: [String] = []
        var used = Set<String>()
        for item in cases() {
            StubURLProtocol.captured = []
            _ = try? await item.call(client)
            guard StubURLProtocol.captured.count == 1, let request = StubURLProtocol.captured.first, let url = request.url,
                  let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
                problems.append("\(item.method): sent \(StubURLProtocol.captured.count) requests, not 1")
                continue
            }
            let verdict = oracle.check(
                method: request.httpMethod ?? "GET",
                percentEncodedPath: components.percentEncodedPath,
                query: (components.queryItems ?? []).map { ($0.name, $0.value) },
                contentType: request.value(forHTTPHeaderField: "Content-Type"),
                body: request.httpBody ?? Data(),
                authorized: request.value(forHTTPHeaderField: "Authorization") == "Bearer tok")
            if let operation = verdict.operation { used.insert(operation) }
            problems += verdict.problems.map { "\(item.method): \($0)" }
        }
        XCTAssert(problems.isEmpty, "requests the server's description does not allow:\n" + problems.joined(separator: "\n"))
        // Not a failure: the routes this app does not call (agents, OAuth, the web session…), for the record.
        print("Routes the Apple app does not call:\n" + oracle.operations.subtracting(used).sorted().map { "  \($0)" }.joined(separator: "\n"))
    }

    /// A method added to `APIClient` without a case here would go unchecked (read from the protocol's source).
    func testEveryMethodHasACase() throws {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<3 { url.deleteLastPathComponent() }
        let source = try String(contentsOf: url.appendingPathComponent("Sources/BijeKit/Network/APIClient.swift"), encoding: .utf8)
        let protocolBody = source.components(separatedBy: "public protocol APIClient")[1].components(separatedBy: "\n}\n")[0]
        let declared = Set(protocolBody.components(separatedBy: "func ").dropFirst().compactMap { $0.split(separator: "(").first.map(String.init) })
        XCTAssertGreaterThan(declared.count, 50)
        XCTAssertEqual(declared.subtracting(cases().map(\.method)).sorted(), [])
    }

    /// The oracle itself refuses what the server would not take.
    func testTheOracleRefusesWhatTheServerWouldNotTake() throws {
        let oracle = try OpenAPIOracle.load()
        func problems(_ method: String, _ path: String, body: String = "", query: [(String, String?)] = [], authorized: Bool = true) -> [String] {
            oracle.check(method: method, percentEncodedPath: path, query: query, contentType: body.isEmpty ? nil : "application/json",
                         body: Data(body.utf8), authorized: authorized).problems
        }
        let c = Self.c
        XCTAssertEqual(problems("PUT", "/conversations/\(c)/read", body: #"{"seq":3}"#), [])
        XCTAssertFalse(problems("GET", "/nope").isEmpty)
        XCTAssertFalse(problems("DELETE", "/sync").isEmpty)
        XCTAssertFalse(problems("GET", "/sync", query: [("since", "0"), ("after", "1")]).isEmpty)
        XCTAssertFalse(problems("GET", "/sync", query: [("since", "soon")]).isEmpty)
        XCTAssertFalse(problems("GET", "/sync").isEmpty)
        XCTAssertFalse(problems("PUT", "/conversations/\(c)/read", body: #"{"seq":3,"extra":true}"#).isEmpty)
        XCTAssertFalse(problems("PUT", "/conversations/\(c)/read", body: #"{"seq":"3"}"#).isEmpty)
        XCTAssertFalse(problems("PUT", "/conversations/\(c)/read", body: "{}").isEmpty)
        XCTAssertFalse(problems("POST", "/auth/logout", body: "{}").isEmpty)
        XCTAssertFalse(problems("GET", "/devices", authorized: false).isEmpty)
    }
}
