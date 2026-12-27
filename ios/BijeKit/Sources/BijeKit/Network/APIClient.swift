import Foundation

/// Typed access to every HTTP route of the server (API contract section 2).
/// `HTTPAPIClient` is the real one; tests use a fake.
public protocol APIClient: Sendable {
    func register(_ request: RegisterRequest) async throws -> SessionResponse
    func login(_ request: LoginRequest) async throws -> SessionResponse
    func logout() async throws
    func registerPushToken(_ request: PushTokenRequest) async throws
    /// `DELETE /devices/push-token`: this device gets no more push from this server (« Notifications de ce serveur »
    /// turned off, multi-server rule 10); its push key goes too.
    func unregisterPushToken() async throws
    /// `GET /auth/invite/{code}` (public, multi-server rule 11): whether an invitation still works, and who sent it.
    /// 404 from an older server.
    func checkInvite(code: String) async throws -> InviteCheckDTO
    /// `GET /users/me` (multi-server): me, with `server_admin`; 405 from an older server.
    func me() async throws -> MeDTO
    /// `GET /server/info` (public): the server's name, short name, colour and logo; 404 from an older server.
    func serverInfo() async throws -> ServerInfoDTO
    /// `PATCH /server/info`, the administrator only (403 `forbidden`); 400 out of bounds or a colour off the palette.
    func updateServerInfo(_ change: ServerInfoChange) async throws -> ServerInfoDTO
    /// `PUT /server/icon` with a media uploaded as `purpose=avatar`; the administrator only.
    func setServerIcon(mediaId: String) async throws -> ServerInfoDTO
    /// `DELETE /server/icon`; the administrator only.
    func removeServerIcon() async throws -> ServerInfoDTO
    func devices() async throws -> [DeviceDTO]
    func revokeDevice(id: String) async throws
    func users() async throws -> [UserDTO]
    func updateProfile(_ request: UpdateProfileRequest) async throws -> UserDTO
    /// Deletes my account (#86); 401 `invalid_credentials` for a wrong password.
    func deleteAccount(password: String) async throws
    /// `PUT /users/me/terms` (#3): I accept the terms of use, once for the account; 404 from an older server.
    func acceptTerms() async throws
    /// `PUT /users/{id}/block` (#3), idempotent; 400 for myself or an account that is not a person's, 404 unknown.
    func blockUser(id: String) async throws
    /// `DELETE /users/{id}/block`, idempotent.
    func unblockUser(id: String) async throws
    /// `POST /messages/{id}/report` (#3): to the server's operator. 400 a system line, one of mine or a reason over
    /// 500 characters; 403 `not_member`; 404 `not_found` (and from an older server).
    func reportMessage(id: String, reason: String?) async throws
    /// `POST /invites` (spec 2026-12-27-one-click-server-design.md): a link for someone to create an account on this
    /// server. 400 `bad_request` out of bounds or past 20 active invitations; 404 from an older server.
    func createInvite(_ request: CreateInviteRequest) async throws -> InviteDTO
    /// `GET /invites`: my active invitations, the most recent first; 404 from an older server.
    func invites() async throws -> [InviteDTO]
    /// `DELETE /invites/{code}`: the link stops working; 404 `not_found` when it is not one of mine (or gone).
    func revokeInvite(code: String) async throws
    func sync(since: Int64) async throws -> SyncResponse
    func createConversation(_ request: CreateConversationRequest) async throws -> ConversationWithMembers
    func updateConversation(id: String, _ request: UpdateConversationRequest) async throws -> ConversationDTO
    /// Every public group of the server (#15), the new ones first, then by name.
    func publicConversations() async throws -> PublicConversationsResponse
    /// `GET /commands` (#267): the « / » menu, in display order; 404 from a server older than the commands.
    func commands() async throws -> [SlashCommand]
    /// `POST /commands/bijou-draft` (#319): the Bijou screen prefilled from the composer's text.
    func bijouDraft(text: String) async throws -> BijouDraftDTO
    /// `POST /conversations/{id}/reminders` (#285): `/rappel` or `/rappelperso`, no message created. 400 on a bad
    /// usage or past 50 pending reminders.
    func scheduleReminder(conversationId: String, _ request: ReminderRequest) async throws -> ReminderDTO
    /// `GET /me/reminders`: my pending reminders, soonest first.
    func reminders() async throws -> [ReminderDTO]
    /// `DELETE /reminders/{id}`; 404 once fired or gone.
    func deleteReminder(id: String) async throws
    /// `PUT /conversations/public/seen`: records my visit of the public groups as of `listedAt`, the `listed_at`
    /// of the list I saw (now without it): no group of that list is new any more.
    func markPublicGroupsSeen(listedAt: String?) async throws
    /// Joins a public group (#15); also answers when I already was a member. 404 `not_found` otherwise.
    func joinConversation(id: String) async throws -> ConversationWithMembers
    func addMember(conversationId: String, userId: String) async throws
    func removeMember(conversationId: String, userId: String) async throws
    /// Admins; never the owner's role (403 `forbidden`), never an AI's (400).
    func setMemberRole(conversationId: String, userId: String, role: MemberRole) async throws
    /// The owner hands the group to another human member, who becomes admin if needed.
    func transferOwner(conversationId: String, userId: String) async throws
    func mute(conversationId: String, until: Date?) async throws
    /// My nickname and title in a group (#261); 400 `bad_request` « nickname already taken » when another member uses it.
    func setNickname(conversationId: String, _ request: NicknameRequest) async throws
    func sendMessage(conversationId: String, _ request: SendMessageRequest) async throws -> MessageDTO
    func editMessage(id: String, body: String) async throws -> MessageDTO
    func deleteMessage(id: String) async throws -> MessageDTO
    func markRead(conversationId: String, seq: Int64) async throws -> Int64
    /// `PUT /conversations/{id}/unread`: « Marquer comme non lu ».
    func markUnread(conversationId: String) async throws
    func setReaction(messageId: String, emoji: String) async throws
    func unsetReaction(messageId: String, emoji: String) async throws
    func uploadMedia(_ jpeg: Data, purpose: MediaPurpose,
                     progress: @escaping @Sendable (Double) -> Void) async throws -> UploadResponse
    /// A file sent as is (`purpose=file`): `name` travels in its own part, in UTF-8, `mime` as the file's type.
    func uploadFile(_ data: Data, name: String, mime: String,
                    progress: @escaping @Sendable (Double) -> Void) async throws -> UploadResponse
    /// A video message's MP4 (`purpose=video`), read from disk, with its poster (a JPEG) when there is one.
    func uploadVideo(_ file: URL, poster: Data?,
                     progress: @escaping @Sendable (Double) -> Void) async throws -> UploadResponse
    /// `GET /gifs/trending?page=N` (#13).
    func gifsTrending(page: Int) async throws -> GifPage
    /// `GET /gifs/search?q=…&page=N`; `query` is already trimmed and at most 100 characters.
    func gifsSearch(query: String, page: Int) async throws -> GifPage
    /// `POST /media` `purpose=gif` with the Klipy id: the server fetches and stores the GIF.
    func uploadGif(id: String) async throws -> UploadResponse
    func summary(conversationId: String) async throws -> SummaryResponse
    func quickReactions() async throws -> QuickReactionsResponse
    /// My general list; nil removes it.
    func setQuickReactions(_ emojis: [String]?) async throws
    /// My own list for one conversation; nil removes it.
    func setQuickReactions(_ emojis: [String]?, conversationId: String) async throws
    /// The list for everyone in a group (admins); nil removes it.
    func setGroupQuickReactions(_ emojis: [String]?, conversationId: String) async throws -> ConversationDTO
    /// My settings, the same on all my devices.
    func settings() async throws -> SettingsDTO
    /// Changes only the fields set in `change`; answers all my settings after the change.
    func updateSettings(_ change: UpdateSettingsRequest) async throws -> SettingsDTO
    /// My own choice for one conversation (nil removes it); answers all my settings after the change.
    func updateConversationSettings(conversationId: String, _ change: ConversationSettingsRequest) async throws -> SettingsDTO
    /// « Enregistrer les photos reçues » in one conversation: true « Toujours », false « Jamais », nil follows the
    /// account's setting. Comes back in my settings (`autoSavePhotosOverrides`).
    func setConversationAutoSave(conversationId: String, value: Bool?) async throws
    /// A page of « Médias, liens et fichiers », newest first: the messages older than `before` (a seq; nil from the
    /// newest), at most `limit`.
    func shared(conversationId: String, tab: SharedTab, before: Int64?, limit: Int) async throws -> SharedPageDTO
    /// `GET /search/messages` (#31): a page of the messages holding every word of `query` (trimmed, 2 to 100
    /// characters), newest first; in every conversation of mine, or only `conversationId`'s. `includeBijoux` (with
    /// `conversationId` only, spec 2026-11-20-conversation-bijoux-design.md): also the discussions of the Bijoux born
    /// there that I am in, each result keeping its own `conversation_id` (an older server ignores it). `before`: the
    /// previous page's `next_before` (nil for the first). 404 from a server older than the search, 429 past 60 a minute.
    func searchMessages(query: String, conversationId: String?, includeBijoux: Bool, before: String?,
                        limit: Int) async throws -> SearchPageDTO
    /// `POST /search/ask`: « Demander à l'IA » (spec 2026-11-06-ask-ai-search-design.md), a question (trimmed, 2 to 300
    /// characters) answered from my messages, in every conversation of mine or only `conversationId`'s. Slow: two AI
    /// calls, the request waits `HTTPAPIClient.askTimeout`. 404 from a server older than it, 429 past 20 an hour,
    /// 503 `ai_unavailable`, 504 `ai_timeout`.
    func askAI(question: String, conversationId: String?) async throws -> AskAnswerDTO
    /// `POST /messages/{id}/translation` (2026-11-07): the message translated for me alone, nothing posted. `lang` nil
    /// (« Traduire »): the server reads `locale`, then French. Slow (the AI): waits `HTTPAPIClient.translationTimeout`.
    /// 400 `bad_request` (`unknown language`, `nothing to translate in this message`, `this message is already in
    /// <code>`), 403 `not_member`, 503 `ai_unavailable`, 504 `ai_timeout`; 404 from a server older than it.
    func translateMessage(id: String, lang: String?, locale: String?) async throws -> PrivateTranslationDTO
    /// `GET /translation/languages`: what « Traduire en… » offers, in the list's order; 404 from an older server.
    func translationLanguages() async throws -> [TranslationLanguage]
    /// `GET /conversations/{id}/messages`: the `limit` messages older than `before` (a seq), ascending, deleted ones
    /// included, with their reactions.
    func history(conversationId: String, before: Int64, limit: Int) async throws -> MessagesPageDTO
    /// The group's leaderboard since it began.
    func leaderboard(conversationId: String) async throws -> LeaderboardResponse
    /// What the AI remembers of a group (members); 404 from a server older than the feature.
    func aiMemory(conversationId: String) async throws -> AiMemoryResponse
    /// My own reaction stats for `period`.
    func myStats(period: StatsPeriod) async throws -> MyStatsResponse
    /// A poll message (docs/superpowers/specs/2026-10-17-polls-design.md); the answer carries my (empty) votes.
    func sendPoll(conversationId: String, clientId: String, poll: NewPollRequest) async throws -> MessageDTO
    /// Replaces my answers (empty: takes my vote back). `poll_closed` once the poll has ended.
    func votePoll(messageId: String, optionIds: [String]) async throws -> MessageDTO
    func addPollOption(messageId: String, text: String) async throws -> MessageDTO
    /// The author, or an admin of the group.
    func closePoll(messageId: String) async throws -> MessageDTO

    // Bijoux (docs/superpowers/specs/2026-10-20-bijoux-design.md). An invisible Bijou answers 404 on every route.
    func bijoux(when: BijouWhen, before: String?) async throws -> BijouPage
    func bijou(id: String) async throws -> BijouDTO
    /// `GET /conversations/{id}/bijoux` (spec 2026-11-20-conversation-bijoux-design.md): the Bijoux born in this
    /// conversation that I see, upcoming first (soonest first), then the past ones (latest first). 404 from an older
    /// server.
    func conversationBijoux(conversationId: String) async throws -> [BijouDTO]
    func createBijou(_ form: BijouForm) async throws -> BijouDTO
    /// Organizers; sends `form.forUpdate`.
    func updateBijou(id: String, _ form: BijouForm) async throws -> BijouDTO
    /// `going`, `maybe` or `declined` (never `invited`); 409 `bijou_closed` once over or cancelled.
    func respond(bijouId: String, status: BijouStatus) async throws -> BijouDTO
    /// At most 200 ids per call.
    func invite(bijouId: String, userIds: [String]) async throws -> BijouDTO
    /// Organizers (#271): private Bijou, the answer is deleted; public, it becomes `declined`. 404 when the person has
    /// no answer row (or already `declined` on a public Bijou).
    func uninvite(bijouId: String, userId: String) async throws -> BijouDTO
    /// Posts the card in a conversation I am in; `clientId` makes it idempotent.
    func shareBijou(id: String, conversationId: String, clientId: String, inviteMembers: Bool) async throws -> MessageDTO
    func cancelBijou(id: String) async throws -> BijouDTO
    func bijouSuggestions() async throws -> [BijouSuggestionDTO]
    func dismissSuggestion(id: String) async throws
    func calendarFeed() async throws -> CalendarFeedDTO
    /// A new address; the old one stops working.
    func resetCalendarFeed() async throws -> CalendarFeedDTO
}

extension APIClient {
    /// The search without the Bijoux' discussions.
    public func searchMessages(query: String, conversationId: String?, before: String?,
                               limit: Int) async throws -> SearchPageDTO {
        try await searchMessages(query: query, conversationId: conversationId, includeBijoux: false, before: before,
                                 limit: limit)
    }
}
