import Foundation

public final class HTTPAPIClient: APIClient, @unchecked Sendable {
    /// The summary route waits for the LLM (server timeout 120 s per chunk, several chunks possible).
    public static let summaryTimeout: TimeInterval = 330
    /// « Demander à l'IA »: two AI calls, each after waiting up to 60 s for a free AI slot and up to 120 s for the AI
    /// (360 s), and a margin.
    public static let askTimeout: TimeInterval = 400
    public static let defaultTimeout: TimeInterval = 30
    public static let uploadTimeout: TimeInterval = 120
    /// `POST /commands/bijou-draft`: the composer waits for it before opening the Bijou screen.
    public static let draftTimeout: TimeInterval = 8
    /// `/traduire`, `/reecrire` and the private translation of a message: the server waits for the AI, up to 180 s
    /// (60 s for a free AI slot, then `AI_TIMEOUT_SECS`, 120 s), and a margin.
    public static let translationTimeout: TimeInterval = 200

    public let baseURL: URL
    private let tokens: TokenStore
    private let session: URLSession
    private let hooks: APIHooks

    public init(baseURL: URL, tokens: TokenStore, session: URLSession = .bijeNoCache, hooks: APIHooks = APIHooks()) {
        self.baseURL = baseURL
        self.tokens = tokens
        self.session = session
        self.hooks = hooks
    }

    // MARK: Routes

    public func register(_ request: RegisterRequest) async throws -> SessionResponse {
        try await send("POST", "/auth/register", body: request, authenticated: false)
    }

    public func login(_ request: LoginRequest) async throws -> SessionResponse {
        try await send("POST", "/auth/login", body: request, authenticated: false)
    }

    public func logout() async throws {
        try await sendNoContent("POST", "/auth/logout")
    }

    public func registerPushToken(_ request: PushTokenRequest) async throws {
        try await sendNoContent("POST", "/devices/push-token", body: request)
    }

    public func unregisterPushToken() async throws {
        try await sendNoContent("DELETE", "/devices/push-token")
    }

    public func checkInvite(code: String) async throws -> InviteCheckDTO {
        try await send("GET", "/auth/invite/\(Self.pathEncode(code))", authenticated: false)
    }

    public func me() async throws -> MeDTO {
        try await send("GET", "/users/me")
    }

    public func serverInfo() async throws -> ServerInfoDTO {
        try await send("GET", "/server/info", authenticated: false)
    }

    public func updateServerInfo(_ change: ServerInfoChange) async throws -> ServerInfoDTO {
        try await send("PATCH", "/server/info", body: change)
    }

    public func setServerIcon(mediaId: String) async throws -> ServerInfoDTO {
        try await send("PUT", "/server/icon", body: ServerIconRequest(mediaId: mediaId))
    }

    public func removeServerIcon() async throws -> ServerInfoDTO {
        try await send("DELETE", "/server/icon")
    }

    public func devices() async throws -> [DeviceDTO] {
        let response: DevicesResponse = try await send("GET", "/devices")
        return response.devices
    }

    public func revokeDevice(id: String) async throws {
        try await sendNoContent("DELETE", "/devices/\(id)")
    }

    public func users() async throws -> [UserDTO] {
        let response: UsersResponse = try await send("GET", "/users")
        return response.users
    }

    public func updateProfile(_ request: UpdateProfileRequest) async throws -> UserDTO {
        try await send("PATCH", "/users/me", body: request)
    }

    public func deleteAccount(password: String) async throws {
        try await sendNoContent("DELETE", "/users/me", body: DeleteAccountRequest(password: password))
    }

    public func acceptTerms() async throws {
        try await sendNoContent("PUT", "/users/me/terms")
    }

    public func blockUser(id: String) async throws {
        try await sendNoContent("PUT", "/users/\(id)/block")
    }

    public func unblockUser(id: String) async throws {
        try await sendNoContent("DELETE", "/users/\(id)/block")
    }

    public func reportMessage(id: String, reason: String?) async throws {
        try await sendNoContent("POST", "/messages/\(id)/report", body: ReportRequest(reason: reason))
    }

    public func createInvite(_ request: CreateInviteRequest) async throws -> InviteDTO {
        try await send("POST", "/invites", body: request)
    }

    public func invites() async throws -> [InviteDTO] {
        let response: InviteListResponse = try await send("GET", "/invites")
        return response.invites
    }

    public func revokeInvite(code: String) async throws {
        try await sendNoContent("DELETE", "/invites/\(Self.pathEncode(code))")
    }

    public func sync(since: Int64) async throws -> SyncResponse {
        try await send("GET", "/sync?since=\(since)")
    }

    public func createConversation(_ request: CreateConversationRequest) async throws -> ConversationWithMembers {
        try await send("POST", "/conversations", body: request)
    }

    public func updateConversation(id: String, _ request: UpdateConversationRequest) async throws -> ConversationDTO {
        try await send("PATCH", "/conversations/\(id)", body: request)
    }

    public func publicConversations() async throws -> PublicConversationsResponse {
        try await send("GET", "/conversations/public")
    }

    public func markPublicGroupsSeen(listedAt: String?) async throws {
        if let listedAt {
            try await sendNoContent("PUT", "/conversations/public/seen", body: PublicGroupsSeenRequest(listedAt: listedAt))
        } else {
            try await sendNoContent("PUT", "/conversations/public/seen")
        }
    }

    public func joinConversation(id: String) async throws -> ConversationWithMembers {
        try await send("POST", "/conversations/\(id)/join", body: Optional<EditMessageRequest>.none)
    }

    public func addMember(conversationId: String, userId: String) async throws {
        try await sendNoContent("POST", "/conversations/\(conversationId)/members", body: AddMemberRequest(userId: userId))
    }

    public func removeMember(conversationId: String, userId: String) async throws {
        try await sendNoContent("DELETE", "/conversations/\(conversationId)/members/\(userId)")
    }

    public func setMemberRole(conversationId: String, userId: String, role: MemberRole) async throws {
        try await sendNoContent("PATCH", "/conversations/\(conversationId)/members/\(userId)",
                                body: SetMemberRoleRequest(role: role))
    }

    public func transferOwner(conversationId: String, userId: String) async throws {
        try await sendNoContent("PUT", "/conversations/\(conversationId)/owner", body: TransferOwnerRequest(userId: userId))
    }

    public func mute(conversationId: String, until: Date?) async throws {
        try await sendNoContent("PUT", "/conversations/\(conversationId)/mute",
                                body: MuteRequest(mutedUntil: until.map(Timestamp.format)))
    }

    public func setNickname(conversationId: String, _ request: NicknameRequest) async throws {
        try await sendNoContent("PUT", "/conversations/\(conversationId)/nickname", body: request)
    }

    public func sendMessage(conversationId: String, _ request: SendMessageRequest) async throws -> MessageDTO {
        let translates = request.kind == "text" && SlashCommands.isTranslation(request.body ?? "")
        return try await send("POST", "/conversations/\(conversationId)/messages", body: request,
                              timeout: translates ? Self.translationTimeout : Self.defaultTimeout)
    }

    public func editMessage(id: String, body: String) async throws -> MessageDTO {
        try await send("PATCH", "/messages/\(id)", body: EditMessageRequest(body: body))
    }

    public func deleteMessage(id: String) async throws -> MessageDTO {
        try await send("DELETE", "/messages/\(id)")
    }

    public func sendPoll(conversationId: String, clientId: String, poll: NewPollRequest) async throws -> MessageDTO {
        try await send("POST", "/conversations/\(conversationId)/messages", body: SendPollRequest(clientId: clientId, poll: poll))
    }

    public func votePoll(messageId: String, optionIds: [String]) async throws -> MessageDTO {
        try await send("PUT", "/messages/\(messageId)/poll/votes", body: VotePollRequest(optionIds: optionIds))
    }

    public func addPollOption(messageId: String, text: String) async throws -> MessageDTO {
        try await send("POST", "/messages/\(messageId)/poll/options", body: AddPollOptionRequest(text: text))
    }

    public func closePoll(messageId: String) async throws -> MessageDTO {
        try await send("POST", "/messages/\(messageId)/poll/close")
    }

    public func bijoux(when: BijouWhen, before: String?) async throws -> BijouPage {
        var path = "/bijoux?when=\(when.rawValue)"
        if let before { path += "&before=\(Self.pathEncode(before))" }
        return try await send("GET", path)
    }

    public func bijou(id: String) async throws -> BijouDTO {
        try await send("GET", "/bijoux/\(id)")
    }

    public func conversationBijoux(conversationId: String) async throws -> [BijouDTO] {
        let page: BijouPage = try await send("GET", "/conversations/\(conversationId)/bijoux")
        return page.items
    }

    public func createBijou(_ form: BijouForm) async throws -> BijouDTO {
        try await send("POST", "/bijoux", body: form)
    }

    public func updateBijou(id: String, _ form: BijouForm) async throws -> BijouDTO {
        try await send("PATCH", "/bijoux/\(id)", body: form.forUpdate)
    }

    public func respond(bijouId: String, status: BijouStatus) async throws -> BijouDTO {
        try await send("PUT", "/bijoux/\(bijouId)/response", body: RespondBijouRequest(status: status))
    }

    public func invite(bijouId: String, userIds: [String]) async throws -> BijouDTO {
        try await send("POST", "/bijoux/\(bijouId)/invitations", body: InviteBijouRequest(userIds: userIds))
    }

    public func uninvite(bijouId: String, userId: String) async throws -> BijouDTO {
        try await send("DELETE", "/bijoux/\(bijouId)/invitations/\(userId)")
    }

    public func shareBijou(id: String, conversationId: String, clientId: String,
                           inviteMembers: Bool) async throws -> MessageDTO {
        try await send("POST", "/bijoux/\(id)/share",
                       body: ShareBijouRequest(conversationId: conversationId, clientId: clientId,
                                               inviteMembers: inviteMembers ? true : nil))
    }

    public func cancelBijou(id: String) async throws -> BijouDTO {
        try await send("POST", "/bijoux/\(id)/cancel")
    }

    public func commands() async throws -> [SlashCommand] {
        try await send("GET", "/commands")
    }

    public func bijouDraft(text: String) async throws -> BijouDraftDTO {
        // Short: the Bijou screen waits for it, and opens with the title alone without an answer.
        try await send("POST", "/commands/bijou-draft", body: BijouDraftRequest(text: text), timeout: Self.draftTimeout)
    }

    public func scheduleReminder(conversationId: String, _ request: ReminderRequest) async throws -> ReminderDTO {
        try await send("POST", "/conversations/\(conversationId)/reminders", body: request)
    }

    public func reminders() async throws -> [ReminderDTO] {
        try await send("GET", "/me/reminders")
    }

    public func deleteReminder(id: String) async throws {
        try await sendNoContent("DELETE", "/reminders/\(id)")
    }

    public func bijouSuggestions() async throws -> [BijouSuggestionDTO] {
        let response: BijouSuggestionsResponse = try await send("GET", "/bijoux/suggestions")
        return response.suggestions
    }

    public func dismissSuggestion(id: String) async throws {
        try await sendNoContent("DELETE", "/bijoux/suggestions/\(id)")
    }

    public func calendarFeed() async throws -> CalendarFeedDTO {
        try await send("GET", "/me/calendar-feed")
    }

    public func resetCalendarFeed() async throws -> CalendarFeedDTO {
        try await send("POST", "/me/calendar-feed/reset")
    }

    public func markRead(conversationId: String, seq: Int64) async throws -> Int64 {
        let response: ReadResponse = try await send("PUT", "/conversations/\(conversationId)/read",
                                                    body: ReadRequest(seq: seq))
        return response.seq
    }

    public func markUnread(conversationId: String) async throws {
        try await sendNoContent("PUT", "/conversations/\(conversationId)/unread")
    }

    public func setReaction(messageId: String, emoji: String) async throws {
        try await sendNoContent("PUT", "/messages/\(messageId)/reactions/\(Self.pathEncode(emoji))")
    }

    public func unsetReaction(messageId: String, emoji: String) async throws {
        try await sendNoContent("DELETE", "/messages/\(messageId)/reactions/\(Self.pathEncode(emoji))")
    }

    public func uploadMedia(_ jpeg: Data, purpose: MediaPurpose,
                            progress: @escaping @Sendable (Double) -> Void) async throws -> UploadResponse {
        try await upload(MultipartBody(file: jpeg, purpose: purpose), progress: progress)
    }

    public func uploadFile(_ data: Data, name: String, mime: String,
                           progress: @escaping @Sendable (Double) -> Void) async throws -> UploadResponse {
        try await upload(MultipartBody(file: data, purpose: .file, fileName: name, mimeType: mime), progress: progress)
    }

    /// The body is written to a file first (`MultipartFile`), then uploaded from it: up to 100 MB.
    public func uploadVideo(_ file: URL, poster: Data?,
                            progress: @escaping @Sendable (Double) -> Void) async throws -> UploadResponse {
        let multipart: MultipartFile
        do {
            multipart = try await Task.detached(priority: .utility) {
                try MultipartFile.video(file, poster: poster)
            }.value
        } catch {
            throw APIError.transport(.cannotOpenFile)
        }
        defer { multipart.remove() }
        var request = try makeRequest("POST", "/media", body: Optional<EditMessageRequest>.none,
                                      authenticated: true, timeout: Self.uploadTimeout)
        request.setValue(multipart.contentType, forHTTPHeaderField: "Content-Type")
        let delegate = UploadProgressDelegate(progress: progress)
        let (data, response) = try await perform(request) {
            try await self.session.upload(for: request, fromFile: multipart.url, delegate: delegate)
        }
        return try decode(UploadResponse.self, data: data, response: response)
    }

    public func gifsTrending(page: Int) async throws -> GifPage {
        try await send("GET", "/gifs/trending?page=\(page)")
    }

    public func gifsSearch(query: String, page: Int) async throws -> GifPage {
        try await send("GET", "/gifs/search?q=\(Self.pathEncode(query))&page=\(page)")
    }

    public func uploadGif(id: String) async throws -> UploadResponse {
        try await upload(MultipartBody(gifId: id), progress: { _ in })
    }

    private func upload(_ multipart: MultipartBody,
                        progress: @escaping @Sendable (Double) -> Void) async throws -> UploadResponse {
        var request = try makeRequest("POST", "/media", body: Optional<EditMessageRequest>.none,
                                      authenticated: true, timeout: Self.uploadTimeout)
        request.setValue(multipart.contentType, forHTTPHeaderField: "Content-Type")
        let delegate = UploadProgressDelegate(progress: progress)
        let (data, response) = try await perform(request) {
            try await self.session.upload(for: request, from: multipart.data, delegate: delegate)
        }
        return try decode(UploadResponse.self, data: data, response: response)
    }

    public func summary(conversationId: String) async throws -> SummaryResponse {
        try await send("POST", "/conversations/\(conversationId)/ai/summary",
                       body: Optional<EditMessageRequest>.none, timeout: Self.summaryTimeout)
    }

    public func leaderboard(conversationId: String) async throws -> LeaderboardResponse {
        try await send("GET", "/conversations/\(conversationId)/leaderboard")
    }

    public func aiMemory(conversationId: String) async throws -> AiMemoryResponse {
        try await send("GET", "/conversations/\(conversationId)/ai/memory")
    }

    public func myStats(period: StatsPeriod) async throws -> MyStatsResponse {
        try await send("GET", "/users/me/stats?period=\(period.rawValue)")
    }

    public func quickReactions() async throws -> QuickReactionsResponse {
        try await send("GET", "/quick-reactions")
    }

    public func setQuickReactions(_ emojis: [String]?) async throws {
        try await sendNoContent("PUT", "/quick-reactions", body: QuickReactionsRequest(emojis: emojis))
    }

    public func setQuickReactions(_ emojis: [String]?, conversationId: String) async throws {
        try await sendNoContent("PUT", "/conversations/\(conversationId)/quick-reactions",
                                body: QuickReactionsRequest(emojis: emojis))
    }

    public func setGroupQuickReactions(_ emojis: [String]?, conversationId: String) async throws -> ConversationDTO {
        try await send("PATCH", "/conversations/\(conversationId)", body: GroupQuickReactionsRequest(quickReactions: emojis))
    }

    public func settings() async throws -> SettingsDTO {
        try await send("GET", "/settings")
    }

    public func updateSettings(_ change: UpdateSettingsRequest) async throws -> SettingsDTO {
        try await send("PATCH", "/settings", body: change)
    }

    public func updateConversationSettings(conversationId: String,
                                           _ change: ConversationSettingsRequest) async throws -> SettingsDTO {
        try await send("PATCH", "/conversations/\(conversationId)/settings", body: change)
    }

    public func setConversationAutoSave(conversationId: String, value: Bool?) async throws {
        try await sendNoContent("PUT", "/conversations/\(conversationId)/auto-save-photos",
                                body: AutoSavePhotosRequest(autoSavePhotos: value))
    }

    public func shared(conversationId: String, tab: SharedTab, before: Int64?, limit: Int) async throws -> SharedPageDTO {
        var path = "/conversations/\(conversationId)/shared?tab=\(tab.rawValue)"
        if let before { path += "&before=\(before)" }
        return try await send("GET", path + "&limit=\(limit)")
    }

    public func searchMessages(query: String, conversationId: String?, includeBijoux: Bool, before: String?,
                               limit: Int) async throws -> SearchPageDTO {
        var path = "/search/messages?q=\(Self.pathEncode(query))"
        if let conversationId {
            path += "&conversation_id=\(Self.pathEncode(conversationId))"
            if includeBijoux { path += "&include_bijoux=true" }
        }
        if let before { path += "&before=\(Self.pathEncode(before))" }
        return try await send("GET", path + "&limit=\(limit)")
    }

    public func askAI(question: String, conversationId: String?) async throws -> AskAnswerDTO {
        try await send("POST", "/search/ask", body: AskRequest(question: question, conversationId: conversationId),
                       timeout: Self.askTimeout)
    }

    public func translateMessage(id: String, lang: String?, locale: String?) async throws -> PrivateTranslationDTO {
        try await send("POST", "/messages/\(id)/translation", body: PrivateTranslationRequest(lang: lang, locale: locale),
                       timeout: Self.translationTimeout)
    }

    public func translationLanguages() async throws -> [TranslationLanguage] {
        try await send("GET", "/translation/languages")
    }

    public func history(conversationId: String, before: Int64, limit: Int) async throws -> MessagesPageDTO {
        try await send("GET", "/conversations/\(conversationId)/messages?before=\(before)&limit=\(limit)")
    }

    // MARK: Plumbing

    /// Percent-encodes one path segment (emoji reactions), leaving nothing but unreserved characters.
    public static func pathEncode(_ segment: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return segment.addingPercentEncoding(withAllowedCharacters: allowed) ?? segment
    }

    func makeRequest<Body: Encodable>(_ method: String, _ path: String, body: Body?, authenticated: Bool,
                                      timeout: TimeInterval) throws -> URLRequest {
        guard let url = URL(string: baseURL.absoluteString + path) else { throw APIError.transport(.badURL) }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if authenticated, let token = tokens.token() {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.httpBody = try BijeJSON.encoder().encode(body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    private func send<Response: Decodable>(_ method: String, _ path: String, authenticated: Bool = true,
                                           timeout: TimeInterval = defaultTimeout) async throws -> Response {
        try await send(method, path, body: Optional<EditMessageRequest>.none, authenticated: authenticated, timeout: timeout)
    }

    private func send<Body: Encodable, Response: Decodable>(_ method: String, _ path: String, body: Body?,
                                                            authenticated: Bool = true,
                                                            timeout: TimeInterval = defaultTimeout) async throws -> Response {
        let request = try makeRequest(method, path, body: body, authenticated: authenticated, timeout: timeout)
        let (data, response) = try await perform(request) {
            try await self.session.data(for: request)
        }
        return try decode(Response.self, data: data, response: response)
    }

    private func sendNoContent(_ method: String, _ path: String) async throws {
        try await sendNoContent(method, path, body: Optional<EditMessageRequest>.none)
    }

    private func sendNoContent<Body: Encodable>(_ method: String, _ path: String, body: Body?) async throws {
        let request = try makeRequest(method, path, body: body, authenticated: true, timeout: Self.defaultTimeout)
        _ = try await perform(request) { try await self.session.data(for: request) }
    }

    /// The token a request was sent with (nil for unauthenticated routes such as login).
    private static func bearerToken(of request: URLRequest) -> String? {
        guard let header = request.value(forHTTPHeaderField: "Authorization"),
              header.hasPrefix("Bearer ") else { return nil }
        return String(header.dropFirst("Bearer ".count))
    }

    /// Runs the transfer, reports reachability, maps non-2xx answers to `APIError.http`.
    private func perform(_ request: URLRequest,
                         _ transfer: () async throws -> (Data, URLResponse)) async throws -> (Data, HTTPURLResponse) {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await transfer()
        } catch let error as URLError {
            if error.code != .cancelled { hooks.onNetworkResult(false) }
            throw APIError.transport(error.code)
        }
        hooks.onNetworkResult(true)
        guard let http = response as? HTTPURLResponse else { throw APIError.transport(.badServerResponse) }
        guard (200..<300).contains(http.statusCode) else {
            let envelope = try? BijeJSON.decoder().decode(ErrorEnvelope.self, from: data)
            let error = APIError.http(status: http.statusCode,
                                      code: envelope?.error.code ?? "http_\(http.statusCode)",
                                      message: envelope?.error.message ?? "")
            if http.statusCode == 401, let token = Self.bearerToken(of: request) { hooks.onUnauthorized(token) }
            throw error
        }
        return (data, http)
    }

    private func decode<T: Decodable>(_ type: T.Type, data: Data, response: HTTPURLResponse) throws -> T {
        do {
            return try BijeJSON.decoder().decode(T.self, from: data)
        } catch {
            throw APIError.decoding("\(T.self): \(error)")
        }
    }
}

/// Callbacks the session installs on the client.
public struct APIHooks: Sendable {
    /// true after any HTTP answer (even an error status), false after a transport failure.
    public var onNetworkResult: @Sendable (Bool) -> Void
    /// An authenticated request got 401: receives the token that request used, so the session
    /// can ignore a late 401 from a token it has already replaced.
    public var onUnauthorized: @Sendable (String) -> Void

    public init(onNetworkResult: @escaping @Sendable (Bool) -> Void = { _ in },
                onUnauthorized: @escaping @Sendable (String) -> Void = { _ in }) {
        self.onNetworkResult = onNetworkResult
        self.onUnauthorized = onUnauthorized
    }
}

private final class UploadProgressDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let progress: @Sendable (Double) -> Void

    init(progress: @escaping @Sendable (Double) -> Void) {
        self.progress = progress
    }

    /// Called as the body leaves, also for an upload from a file (a video, #355). An unknown total counts as 0
    /// (`VideoMessage.uploadPercent`).
    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        guard totalBytesExpectedToSend > 0 else {
            progress(0)
            return
        }
        progress(min(1, Double(max(0, totalBytesSent)) / Double(totalBytesExpectedToSend)))
    }
}
