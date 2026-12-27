import Foundation
@testable import BijeKit

/// Scriptable APIClient. Unscripted calls throw a 500 so a test never passes by accident.
final class FakeAPIClient: APIClient, @unchecked Sendable {
    private let lock = NSLock()
    private var _calls: [String] = []
    var calls: [String] { lock.withLock { _calls } }

    // Scripts
    var syncResults: [Result<SyncResponse, Error>] = []
    /// Runs inside `sync(since:)` before it answers, as if while the request is in flight.
    var syncInFlight: ((Int64) -> Void)?
    var sendHandler: ((String, SendMessageRequest) throws -> MessageDTO)?
    var uploadHandler: ((Data, MediaPurpose) throws -> UploadResponse)?
    /// `uploadFile`: the bytes, the name and the type.
    var fileUploadHandler: ((Data, String, String) throws -> UploadResponse)?
    /// `uploadVideo`: the file's bytes and the poster.
    var videoUploadHandler: ((Data, Data?) throws -> UploadResponse)?
    /// GIF pages by request: "trending:<page>" or "search:<query>:<page>".
    var gifPages: [String: Result<GifPage, Error>] = [:]
    /// `uploadGif`: the Klipy id.
    var gifUploadHandler: ((String) throws -> UploadResponse)?
    var readHandler: ((String, Int64) throws -> Int64)?
    var summaryResult: Result<SummaryResponse, Error> = .failure(FakeAPIClient.unscripted)
    var sessionResult: Result<SessionResponse, Error> = .failure(FakeAPIClient.unscripted)
    var createResult: Result<ConversationWithMembers, Error> = .failure(FakeAPIClient.unscripted)
    var publicResult: Result<[PublicConversationDTO], Error> = .failure(FakeAPIClient.unscripted)
    var publicSeenResult: Result<Void, Error> = .success(())
    /// `GET /commands` answers, in order; past the last one, the last again (default: 404, an older server).
    var commandsResults: [Result<[SlashCommand], Error>] = []
    /// `POST /commands/bijou-draft`'s answer.
    var bijouDraftResult: Result<BijouDraftDTO, Error> = .failure(FakeAPIClient.unscripted)
    /// `POST /conversations/{id}/reminders`: the conversation and the request (default: unscripted).
    var reminderHandler: ((String, ReminderRequest) throws -> ReminderDTO)?
    var remindersResult: Result<[ReminderDTO], Error> = .failure(FakeAPIClient.unscripted)
    /// The `listed_at` of every list answered.
    var publicListedAt: String?
    /// The `listed_at` of each recorded visit, in order.
    var publicSeenListedAt: [String?] = []
    /// Awaited inside `publicConversations()` before it answers, as if while the request is in flight.
    var publicInFlight: (@Sendable () async -> Void)?
    var joinResult: Result<ConversationWithMembers, Error> = .failure(FakeAPIClient.unscripted)
    var usersResult: [UserDTO] = []
    var messageResult: Result<MessageDTO, Error> = .failure(FakeAPIClient.unscripted)
    var voidResult: Result<Void, Error> = .success(())
    /// Runs inside the quick-reaction requests before they answer, as if while in flight.
    var voidHandler: (() -> Void)?
    var leaderboardResult: Result<LeaderboardResponse, Error> = .failure(FakeAPIClient.unscripted)
    var aiMemoryResult: Result<AiMemoryResponse, Error> = .failure(FakeAPIClient.unscripted)
    var myStatsResult: Result<MyStatsResponse, Error> = .failure(FakeAPIClient.unscripted)
    var quickReactionsResults: [Result<QuickReactionsResponse, Error>] = []
    /// `GET /settings` answers, in order (default: the defaults).
    var settingsResults: [Result<SettingsDTO, Error>] = []
    /// What the server answers to `PATCH /settings` (default: the change applied to the defaults).
    var updateSettingsHandler: ((UpdateSettingsRequest) throws -> SettingsDTO)?
    /// What the server answers to `PATCH /conversations/{id}/settings` (default: the change applied to the defaults).
    var updateConversationSettingsHandler: ((String, ConversationSettingsRequest) throws -> SettingsDTO)?
    /// What the server answers to a group list change (default: the list that was sent).
    var groupQuickReactionsHandler: ((String, [String]?) throws -> ConversationDTO)?
    /// Runs inside `setConversationAutoSave` before it answers (`voidResult`), as if while in flight.
    var autoSaveInFlight: (() -> Void)?
    /// `shared` pages by request: "<conversation>:<tab>:<before or nil>".
    var sharedPages: [String: Result<SharedPageDTO, Error>] = [:]
    /// `searchMessages` pages by request: "<query>:<conversation or nil>:<before or nil>".
    var searchPages: [String: Result<SearchPageDTO, Error>] = [:]
    /// `history` pages by request: "<conversation>:<before>".
    var historyPages: [String: Result<MessagesPageDTO, Error>] = [:]
    /// `askAI`'s answer (recorded as "ask:<question>:<conversation or nil>").
    var askResult: Result<AskAnswerDTO, Error> = .failure(FakeAPIClient.unscripted)
    /// `translateMessage`'s answer, given the message id and the language (recorded as
    /// "translate:<id>:<lang or nil>:<locale or nil>"); default: unscripted.
    var translateHandler: ((String, String?) throws -> PrivateTranslationDTO)?
    /// `GET /translation/languages` (recorded as "languages"); default: unscripted.
    var languagesResult: Result<[TranslationLanguage], Error> = .failure(FakeAPIClient.unscripted)
    var profileHandler: ((UpdateProfileRequest) -> UserDTO)?
    /// Thrown by `updateConversation` when set (a refusal such as 403 `not_admin`).
    var updateConversationError: Error?
    var conversationHandler: ((String, UpdateConversationRequest) -> ConversationDTO)?
    /// Bijoux: the answer of every route that returns one, the pages of `bijoux(when:before:)` in order,
    /// the suggestions and the calendar address.
    var bijouResult: Result<BijouDTO, Error> = .failure(FakeAPIClient.unscripted)
    /// `uninvite`'s answer; nil answers `bijouResult`.
    var uninviteResult: Result<BijouDTO, Error>?
    var bijouPages: [Result<BijouPage, Error>] = []
    /// `GET /conversations/{id}/bijoux` by conversation id (default: unscripted).
    var conversationBijouxResults: [String: Result<[BijouDTO], Error>] = [:]
    var suggestionsResult: Result<[BijouSuggestionDTO], Error> = .failure(FakeAPIClient.unscripted)
    var calendarFeedResult: Result<CalendarFeedDTO, Error> = .failure(FakeAPIClient.unscripted)
    /// `POST /invites`'s answer, given the request (default: unscripted).
    var createInviteHandler: ((CreateInviteRequest) throws -> InviteDTO)?
    /// `GET /invites`'s answer (default: unscripted).
    var invitesResult: Result<[InviteDTO], Error> = .failure(FakeAPIClient.unscripted)

    // Recordings
    private(set) var syncSinces: [Int64] = []
    private(set) var sentRequests: [SendMessageRequest] = []
    private(set) var reads: [(String, Int64)] = []
    private(set) var registerRequests: [RegisterRequest] = []
    private(set) var profileRequests: [UpdateProfileRequest] = []
    private(set) var conversationRequests: [(String, UpdateConversationRequest)] = []
    private(set) var createRequests: [CreateConversationRequest] = []
    private(set) var settingsRequests: [UpdateSettingsRequest] = []
    private(set) var conversationSettingsRequests: [(String, ConversationSettingsRequest)] = []
    private(set) var bijouForms: [BijouForm] = []
    private(set) var reminderRequests: [ReminderRequest] = []
    private(set) var bijouDraftTexts: [String] = []
    private(set) var inviteRequests: [CreateInviteRequest] = []

    static let unscripted = APIError.http(status: 500, code: "internal", message: "not scripted")

    /// Runs at the start of every call, with its recorded name, as if while that request is in flight
    /// (a logout and another login meanwhile, #305).
    var inFlight: ((String) -> Void)?

    private func record(_ name: String) {
        lock.withLock { _calls.append(name) }
        inFlight?(name)
    }

    func register(_ request: RegisterRequest) async throws -> SessionResponse {
        record("register")
        lock.withLock { registerRequests.append(request) }
        return try sessionResult.get()
    }

    func login(_ request: LoginRequest) async throws -> SessionResponse {
        record("login")
        return try sessionResult.get()
    }

    func logout() async throws { record("logout"); try voidResult.get() }
    /// Every `POST /devices/push-token` body, in order.
    private(set) var pushTokenRequests: [PushTokenRequest] = []
    func registerPushToken(_ request: PushTokenRequest) async throws {
        record("pushToken:\(request.apnsToken)")
        lock.withLock { pushTokenRequests.append(request) }
        try voidResult.get()
    }
    func unregisterPushToken() async throws { record("deletePushToken"); try voidResult.get() }
    /// `GET /auth/invite/{code}` (default: unscripted).
    var inviteCheckResult: Result<InviteCheckDTO, Error> = .failure(FakeAPIClient.unscripted)
    func checkInvite(code: String) async throws -> InviteCheckDTO { record("checkInvite:\(code)"); return try inviteCheckResult.get() }
    /// `GET /users/me` (default: unscripted).
    var meResult: Result<MeDTO, Error> = .failure(FakeAPIClient.unscripted)
    func me() async throws -> MeDTO { record("me"); return try meResult.get() }
    /// `GET /server/info` answers, in order; past the last one, the last again (default: unscripted).
    var serverInfoResults: [Result<ServerInfoDTO, Error>] = []
    func serverInfo() async throws -> ServerInfoDTO {
        record("serverInfo")
        let result: Result<ServerInfoDTO, Error>? = lock.withLock {
            serverInfoResults.count > 1 ? serverInfoResults.removeFirst() : serverInfoResults.first
        }
        return try (result ?? .failure(FakeAPIClient.unscripted)).get()
    }
    /// The answer of `PATCH /server/info` and of the icon routes (default: unscripted).
    var serverInfoChangeResult: Result<ServerInfoDTO, Error> = .failure(FakeAPIClient.unscripted)
    private(set) var serverInfoChanges: [ServerInfoChange] = []
    func updateServerInfo(_ change: ServerInfoChange) async throws -> ServerInfoDTO {
        record("updateServerInfo")
        lock.withLock { serverInfoChanges.append(change) }
        return try serverInfoChangeResult.get()
    }
    func setServerIcon(mediaId: String) async throws -> ServerInfoDTO {
        record("setServerIcon:\(mediaId)")
        return try serverInfoChangeResult.get()
    }
    func removeServerIcon() async throws -> ServerInfoDTO {
        record("removeServerIcon")
        return try serverInfoChangeResult.get()
    }
    func devices() async throws -> [DeviceDTO] { record("devices"); return [] }
    func revokeDevice(id: String) async throws { record("revoke:\(id)"); try voidResult.get() }
    func users() async throws -> [UserDTO] { record("users"); return usersResult }

    private(set) var deletePasswords: [String] = []
    func deleteAccount(password: String) async throws {
        record("deleteAccount")
        lock.withLock { deletePasswords.append(password) }
        try voidResult.get()
    }

    func acceptTerms() async throws { record("acceptTerms"); try voidResult.get() }
    /// The answer of `blockUser` when set, else `voidResult` (#3: a report going through, its block refused).
    var blockResult: Result<Void, Error>?
    func blockUser(id: String) async throws { record("block:\(id)"); try (blockResult ?? voidResult).get() }
    func unblockUser(id: String) async throws { record("unblock:\(id)"); try voidResult.get() }
    /// The reasons of `reportMessage`, in order.
    private(set) var reportReasons: [String?] = []
    func reportMessage(id: String, reason: String?) async throws {
        record("report:\(id)")
        lock.withLock { reportReasons.append(reason) }
        try voidResult.get()
    }

    func updateProfile(_ request: UpdateProfileRequest) async throws -> UserDTO {
        record("updateProfile")
        lock.withLock { profileRequests.append(request) }
        return profileHandler?(request) ?? Make.user(Make.me, request.displayName ?? "Moi")
    }

    func sync(since: Int64) async throws -> SyncResponse {
        record("sync:\(since)")
        let next: Result<SyncResponse, Error> = lock.withLock {
            syncSinces.append(since)
            return syncResults.isEmpty ? .success(SyncResponse(cursor: max(since, 1))) : syncResults.removeFirst()
        }
        syncInFlight?(since)
        return try next.get()
    }

    func createConversation(_ request: CreateConversationRequest) async throws -> ConversationWithMembers {
        record("create:\(request.kind)")
        lock.withLock { createRequests.append(request) }
        return try createResult.get()
    }

    func publicConversations() async throws -> PublicConversationsResponse {
        record("publicConversations")
        await publicInFlight?()
        return PublicConversationsResponse(conversations: try publicResult.get(), listedAt: publicListedAt)
    }

    func markPublicGroupsSeen(listedAt: String?) async throws {
        lock.withLock { publicSeenListedAt.append(listedAt) }
        record("publicGroupsSeen")
        try publicSeenResult.get()
    }

    func joinConversation(id: String) async throws -> ConversationWithMembers {
        record("join:\(id)")
        return try joinResult.get()
    }

    /// Unscripted: answers like a server that ignores `avatar_media_id` (the title is applied, no photo).
    func updateConversation(id: String, _ request: UpdateConversationRequest) async throws -> ConversationDTO {
        record("updateConversation:\(id)")
        lock.withLock { conversationRequests.append((id, request)) }
        if let updateConversationError { throw updateConversationError }
        return conversationHandler?(id, request) ?? Make.conversation(id, title: request.title ?? "Groupe")
    }

    func addMember(conversationId: String, userId: String) async throws { record("add:\(userId)"); try voidResult.get() }
    func removeMember(conversationId: String, userId: String) async throws { record("remove:\(userId)"); try voidResult.get() }

    func setMemberRole(conversationId: String, userId: String, role: MemberRole) async throws {
        record("role:\(userId):\(role.rawValue)")
        try voidResult.get()
    }

    func transferOwner(conversationId: String, userId: String) async throws {
        record("owner:\(userId)")
        try voidResult.get()
    }
    func mute(conversationId: String, until: Date?) async throws { record("mute"); try voidResult.get() }
    func setNickname(conversationId: String, _ request: NicknameRequest) async throws { record("setNickname"); try voidResult.get() }

    func sendMessage(conversationId: String, _ request: SendMessageRequest) async throws -> MessageDTO {
        record("send:\(request.clientId)")
        lock.withLock { sentRequests.append(request) }
        guard let sendHandler else { throw Self.unscripted }
        return try sendHandler(conversationId, request)
    }

    func editMessage(id: String, body: String) async throws -> MessageDTO { record("edit:\(id)"); return try messageResult.get() }
    func deleteMessage(id: String) async throws -> MessageDTO { record("delete:\(id)"); return try messageResult.get() }
    func sendPoll(conversationId: String, clientId: String, poll: NewPollRequest) async throws -> MessageDTO {
        record("poll:\(conversationId):\(poll.question)"); return try messageResult.get()
    }
    func votePoll(messageId: String, optionIds: [String]) async throws -> MessageDTO {
        record("vote:\(messageId):\(optionIds.joined(separator: ","))"); return try messageResult.get()
    }
    func addPollOption(messageId: String, text: String) async throws -> MessageDTO {
        record("pollOption:\(messageId):\(text)"); return try messageResult.get()
    }
    func closePoll(messageId: String) async throws -> MessageDTO { record("closePoll:\(messageId)"); return try messageResult.get() }

    func bijoux(when: BijouWhen, before: String?) async throws -> BijouPage {
        record("bijoux:\(when.rawValue):\(before ?? "")")
        return try lock.withLock { bijouPages.isEmpty ? .failure(Self.unscripted) : bijouPages.removeFirst() }.get()
    }
    func bijou(id: String) async throws -> BijouDTO { record("bijou:\(id)"); return try bijouResult.get() }
    func conversationBijoux(conversationId: String) async throws -> [BijouDTO] {
        record("conversationBijoux:\(conversationId)")
        guard let result = conversationBijouxResults[conversationId] else { throw Self.unscripted }
        return try result.get()
    }
    func createBijou(_ form: BijouForm) async throws -> BijouDTO {
        record("createBijou:\(form.title ?? "")")
        lock.withLock { bijouForms.append(form) }
        return try bijouResult.get()
    }
    func updateBijou(id: String, _ form: BijouForm) async throws -> BijouDTO {
        record("updateBijou:\(id)")
        lock.withLock { bijouForms.append(form.forUpdate) }
        return try bijouResult.get()
    }
    func respond(bijouId: String, status: BijouStatus) async throws -> BijouDTO {
        record("respond:\(bijouId):\(status.rawValue)"); return try bijouResult.get()
    }
    func invite(bijouId: String, userIds: [String]) async throws -> BijouDTO {
        record("invite:\(bijouId):\(userIds.joined(separator: ","))"); return try bijouResult.get()
    }
    func uninvite(bijouId: String, userId: String) async throws -> BijouDTO {
        record("uninvite:\(bijouId):\(userId)"); return try (uninviteResult ?? bijouResult).get()
    }
    func shareBijou(id: String, conversationId: String, clientId: String, inviteMembers: Bool) async throws -> MessageDTO {
        record("shareBijou:\(id):\(conversationId):\(inviteMembers)"); return try messageResult.get()
    }
    func cancelBijou(id: String) async throws -> BijouDTO { record("cancelBijou:\(id)"); return try bijouResult.get() }
    func commands() async throws -> [SlashCommand] {
        record("commands")
        let result = lock.withLock { commandsResults.count > 1 ? commandsResults.removeFirst() : commandsResults.first }
        return try (result ?? .failure(APIError.http(status: 404, code: "not_found", message: "not found"))).get()
    }
    func bijouDraft(text: String) async throws -> BijouDraftDTO {
        record("bijouDraft")
        lock.withLock { bijouDraftTexts.append(text) }
        return try bijouDraftResult.get()
    }
    func scheduleReminder(conversationId: String, _ request: ReminderRequest) async throws -> ReminderDTO {
        record("reminder:\(conversationId)")
        lock.withLock { reminderRequests.append(request) }
        guard let reminderHandler else { throw Self.unscripted }
        return try reminderHandler(conversationId, request)
    }
    func createInvite(_ request: CreateInviteRequest) async throws -> InviteDTO {
        record("createInvite")
        lock.withLock { inviteRequests.append(request) }
        guard let createInviteHandler else { throw Self.unscripted }
        return try createInviteHandler(request)
    }
    func invites() async throws -> [InviteDTO] { record("invites"); return try invitesResult.get() }
    func revokeInvite(code: String) async throws { record("revokeInvite:\(code)"); try voidResult.get() }
    func reminders() async throws -> [ReminderDTO] { record("reminders"); return try remindersResult.get() }
    func deleteReminder(id: String) async throws { record("deleteReminder:\(id)"); try voidResult.get() }
    func bijouSuggestions() async throws -> [BijouSuggestionDTO] { record("suggestions"); return try suggestionsResult.get() }
    func dismissSuggestion(id: String) async throws { record("dismissSuggestion:\(id)"); try voidResult.get() }
    func calendarFeed() async throws -> CalendarFeedDTO { record("calendarFeed"); return try calendarFeedResult.get() }
    func resetCalendarFeed() async throws -> CalendarFeedDTO { record("resetCalendarFeed"); return try calendarFeedResult.get() }

    func markRead(conversationId: String, seq: Int64) async throws -> Int64 {
        record("read:\(conversationId):\(seq)")
        lock.withLock { reads.append((conversationId, seq)) }
        return try readHandler?(conversationId, seq) ?? seq
    }

    func markUnread(conversationId: String) async throws { record("unread:\(conversationId)"); try voidResult.get() }

    func setReaction(messageId: String, emoji: String) async throws { record("react:\(emoji)"); try voidResult.get() }
    func unsetReaction(messageId: String, emoji: String) async throws { record("unreact:\(emoji)"); try voidResult.get() }

    func uploadMedia(_ jpeg: Data, purpose: MediaPurpose,
                     progress: @escaping @Sendable (Double) -> Void) async throws -> UploadResponse {
        record("upload:\(purpose.rawValue)")
        guard let uploadHandler else { throw Self.unscripted }
        let response = try uploadHandler(jpeg, purpose)
        progress(0.5)
        progress(1)
        return response
    }

    func gifsTrending(page: Int) async throws -> GifPage {
        record("gifs:trending:\(page)")
        guard let result = gifPages["trending:\(page)"] else { throw Self.unscripted }
        return try result.get()
    }

    func gifsSearch(query: String, page: Int) async throws -> GifPage {
        record("gifs:search:\(query):\(page)")
        guard let result = gifPages["search:\(query):\(page)"] else { throw Self.unscripted }
        return try result.get()
    }

    func uploadGif(id: String) async throws -> UploadResponse {
        record("upload:gif:\(id)")
        guard let gifUploadHandler else { throw Self.unscripted }
        return try gifUploadHandler(id)
    }

    func uploadVideo(_ file: URL, poster: Data?,
                     progress: @escaping @Sendable (Double) -> Void) async throws -> UploadResponse {
        record("upload:video")
        guard let videoUploadHandler else { throw Self.unscripted }
        let response = try videoUploadHandler(try Data(contentsOf: file), poster)
        progress(0.5)
        progress(1)
        return response
    }

    func uploadFile(_ data: Data, name: String, mime: String,
                    progress: @escaping @Sendable (Double) -> Void) async throws -> UploadResponse {
        record("upload:file")
        guard let fileUploadHandler else { throw Self.unscripted }
        let response = try fileUploadHandler(data, name, mime)
        progress(0.5)
        progress(1)
        return response
    }

    func summary(conversationId: String) async throws -> SummaryResponse {
        record("summary")
        return try summaryResult.get()
    }

    func leaderboard(conversationId: String) async throws -> LeaderboardResponse {
        record("leaderboard:\(conversationId)")
        return try leaderboardResult.get()
    }

    func aiMemory(conversationId: String) async throws -> AiMemoryResponse {
        record("aiMemory:\(conversationId)")
        return try aiMemoryResult.get()
    }

    func myStats(period: StatsPeriod) async throws -> MyStatsResponse {
        record("myStats:\(period.rawValue)")
        return try myStatsResult.get()
    }

    func quickReactions() async throws -> QuickReactionsResponse {
        record("quickReactions")
        let next: Result<QuickReactionsResponse, Error> = lock.withLock {
            quickReactionsResults.isEmpty ? .success(QuickReactionsResponse()) : quickReactionsResults.removeFirst()
        }
        return try next.get()
    }

    func setQuickReactions(_ emojis: [String]?) async throws {
        record("setQuickReactions:\(emojis?.joined() ?? "nil")")
        voidHandler?()
        try voidResult.get()
    }

    func setQuickReactions(_ emojis: [String]?, conversationId: String) async throws {
        record("setQuickReactions:\(conversationId):\(emojis?.joined() ?? "nil")")
        try voidResult.get()
    }

    func setGroupQuickReactions(_ emojis: [String]?, conversationId: String) async throws -> ConversationDTO {
        record("setGroupQuickReactions:\(conversationId):\(emojis?.joined() ?? "nil")")
        try voidResult.get()
        if let groupQuickReactionsHandler { return try groupQuickReactionsHandler(conversationId, emojis) }
        var conversation = Make.conversation(conversationId)
        conversation.quickReactions = emojis
        return conversation
    }

    func settings() async throws -> SettingsDTO {
        record("settings")
        let next: Result<SettingsDTO, Error> = lock.withLock {
            settingsResults.isEmpty ? .success(SettingsDTO()) : settingsResults.removeFirst()
        }
        return try next.get()
    }

    func updateSettings(_ change: UpdateSettingsRequest) async throws -> SettingsDTO {
        record("updateSettings")
        lock.withLock { settingsRequests.append(change) }
        if let updateSettingsHandler { return try updateSettingsHandler(change) }
        return change.applied(to: SettingsDTO())
    }

    func updateConversationSettings(conversationId: String, _ change: ConversationSettingsRequest) async throws -> SettingsDTO {
        record("updateConversationSettings:\(conversationId)")
        lock.withLock { conversationSettingsRequests.append((conversationId, change)) }
        if let updateConversationSettingsHandler { return try updateConversationSettingsHandler(conversationId, change) }
        return change.applied(to: SettingsDTO(), conversationId: conversationId)
    }

    func setConversationAutoSave(conversationId: String, value: Bool?) async throws {
        record("autoSave:\(conversationId):\(value.map { String($0) } ?? "nil")")
        autoSaveInFlight?()
        try voidResult.get()
    }

    func shared(conversationId: String, tab: SharedTab, before: Int64?, limit: Int) async throws -> SharedPageDTO {
        let key = "\(conversationId):\(tab.rawValue):\(before.map { String($0) } ?? "nil")"
        record("shared:\(key):\(limit)")
        guard let result = sharedPages[key] else { throw Self.unscripted }
        return try result.get()
    }

    /// Recorded `search:<query>:<conversation>:<before>:<limit>`, then `:bijoux` with `includeBijoux`; the page is
    /// `searchPages["<query>:<conversation>:<before>"]` either way.
    func searchMessages(query: String, conversationId: String?, includeBijoux: Bool, before: String?,
                        limit: Int) async throws -> SearchPageDTO {
        let key = "\(query):\(conversationId ?? "nil"):\(before ?? "nil")"
        record("search:\(key):\(limit)" + (includeBijoux ? ":bijoux" : ""))
        guard let result = searchPages[key] else { throw Self.unscripted }
        return try result.get()
    }

    func askAI(question: String, conversationId: String?) async throws -> AskAnswerDTO {
        record("ask:\(question):\(conversationId ?? "nil")")
        return try askResult.get()
    }

    func translateMessage(id: String, lang: String?, locale: String?) async throws -> PrivateTranslationDTO {
        record("translate:\(id):\(lang ?? "nil"):\(locale ?? "nil")")
        guard let translateHandler else { throw Self.unscripted }
        return try translateHandler(id, lang)
    }

    func translationLanguages() async throws -> [TranslationLanguage] {
        record("languages")
        return try languagesResult.get()
    }

    func history(conversationId: String, before: Int64, limit: Int) async throws -> MessagesPageDTO {
        let key = "\(conversationId):\(before)"
        record("history:\(key):\(limit)")
        guard let result = historyPages[key] else { throw Self.unscripted }
        return try result.get()
    }
}
