#if DEBUG
import BijeKit
import Foundation

/// `-BijeUITestBijoux`: the Bijou routes answer from memory, like the server would (answers, counts, cancel,
/// creation, edits, invitations, sharing, the « Qui est chaud ? » suggestion of « Famille », the Agenda Bije
/// address); every other route goes to `base` (no server: it fails). A card the server would post (creation from a
/// conversation) goes straight to `store`. `-BijeUITestBijouGone <id>`: that Bijou answers 404, as when I am no
/// longer invited.
final class UITestBijouxAPI: APIClient, @unchecked Sendable {
    private let base: APIClient
    private let me: String
    private let now: Date
    private let lock = NSLock()
    private var bijoux: [String: BijouDTO]
    private var feed = CalendarFeedDTO(url: "webcal://bije.example.org/agenda/uitest.ics",
                                       httpsUrl: "https://bije.example.org/agenda/uitest.ics", offered: false)
    private let gone = UserDefaults.standard.string(forKey: "BijeUITestBijouGone")
    private let store: Store?
    private var suggestions: [BijouSuggestionDTO]
    private var made = 0

    init(base: APIClient, me: String, now: Date, bijoux: [BijouDTO], store: Store? = nil,
         suggestions: [BijouSuggestionDTO] = []) {
        self.base = base
        self.me = me
        self.now = now
        self.bijoux = Dictionary(uniqueKeysWithValues: bijoux.map { ($0.id, $0) })
        self.store = store
        self.suggestions = suggestions
    }

    private static let notFound = APIError.http(status: 404, code: "not_found", message: "not found")

    private func visible(_ id: String) throws -> BijouDTO {
        guard id != gone, let bijou = bijoux[id] else { throw Self.notFound }
        return bijou
    }

    private func change(_ id: String, _ edit: (inout BijouDTO) throws -> Void) throws -> BijouDTO {
        try lock.withLock {
            var bijou = try visible(id)
            try edit(&bijou)
            bijou.updatedAt = now
            bijoux[id] = bijou
            return bijou
        }
    }

    func bijoux(when: BijouWhen, before: String?) async throws -> BijouPage {
        lock.withLock {
            let all = bijoux.values.filter { $0.id != gone && $0.isOver(now: now) == (when == .past) }
            return BijouPage(items: all.sorted { when == .past ? $0.startsAt > $1.startsAt : $0.startsAt < $1.startsAt })
        }
    }

    func bijou(id: String) async throws -> BijouDTO { try lock.withLock { try visible(id) } }

    /// The Bijoux born in that conversation, upcoming first (soonest first), then the past ones (latest first).
    func conversationBijoux(conversationId: String) async throws -> [BijouDTO] {
        lock.withLock {
            let born = bijoux.values.filter { $0.id != gone && $0.originConversationId == conversationId }
            let upcoming = born.filter { !$0.isOver(now: now) }.sorted { $0.startsAt < $1.startsAt }
            let past = born.filter { $0.isOver(now: now) }.sorted { $0.startsAt > $1.startsAt }
            return upcoming + past
        }
    }

    /// My row moves last (latest change) with its new status; the counts follow.
    func respond(bijouId: String, status: BijouStatus) async throws -> BijouDTO {
        try change(bijouId) { bijou in
            guard bijou.cancelledAt == nil, !bijou.isOver(now: now) else {
                throw APIError.http(status: 409, code: "bijou_closed", message: "closed")
            }
            guard status != .declined || bijou.ownerId != me else {
                throw APIError.http(status: 403, code: "forbidden", message: "owner")
            }
            let previous = bijou.responses.first { $0.userId == me }
            bijou.responses.removeAll { $0.userId == me }
            bijou.responses.append(BijouResponseDTO(userId: me, status: status, invitedBy: previous?.invitedBy))
            func count(_ s: BijouStatus?, _ delta: Int) {
                switch s {
                case .going: bijou.counts.going += delta
                case .maybe: bijou.counts.maybe += delta
                case .invited: bijou.counts.invited += delta
                case .declined, nil: break
                }
            }
            count(previous?.status, -1)
            count(status, 1)
            bijou.myStatus = status
            if status == .declined { bijou.organizerIds.removeAll { $0 == me } }
        }
    }

    func cancelBijou(id: String) async throws -> BijouDTO {
        try change(id) { bijou in bijou.cancelledAt = now }
    }

    func calendarFeed() async throws -> CalendarFeedDTO { lock.withLock { feed } }

    func resetCalendarFeed() async throws -> CalendarFeedDTO {
        lock.withLock {
            feed.url = "webcal://bije.example.org/agenda/uitest-2.ics"
            feed.httpsUrl = "https://bije.example.org/agenda/uitest-2.ics"
            return feed
        }
    }

    func bijouSuggestions() async throws -> [BijouSuggestionDTO] { lock.withLock { suggestions } }

    func dismissSuggestion(id: String) async throws { lock.withLock { suggestions.removeAll { $0.id == id } } }

    /// The Bijou, my « going » answer, the guests; from a conversation, its card there (« 💎 Tu as créé un Bijou »).
    func createBijou(_ form: BijouForm) async throws -> BijouDTO {
        let bijou: BijouDTO = lock.withLock {
            made += 1
            let id = "made-\(made)"
            var guests = form.inviteUserIds ?? []
            if form.inviteOriginMembers == true, let origin = form.originConversationId,
               let members = try? store?.reader.read({ db in
                   try Queries.conversationDetails(db, conversationId: origin, me: me)?.members
               }) {
                guests += members.filter { !$0.isBot && !$0.isSystem && $0.id != me }.map(\.id)
            }
            let unique = guests.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            let bijou = BijouDTO(id: id, conversationId: "bijou-\(id)", originConversationId: form.originConversationId,
                                 ownerId: me, organizerIds: [me], title: form.title ?? "", description: form.description,
                                 location: form.location, startsAt: form.startsAt ?? now, endsAt: form.endsAt,
                                 visibility: form.visibility ?? .private_, guestsCanInvite: form.guestsCanInvite ?? false,
                                 counts: BijouCounts(going: 1, maybe: 0, invited: unique.count),
                                 responses: [BijouResponseDTO(userId: me, status: .going)]
                                    + unique.map { BijouResponseDTO(userId: $0, status: .invited, invitedBy: me) },
                                 myStatus: .going, createdAt: now, updatedAt: now)
            bijoux[id] = bijou
            if let suggestion = form.suggestionId { suggestions.removeAll { $0.id == suggestion } }
            return bijou
        }
        if let origin = form.originConversationId {
            try? store?.insert(message: card(of: bijou, in: origin, header: "created"))
        }
        return bijou
    }

    func updateBijou(id: String, _ form: BijouForm) async throws -> BijouDTO {
        try change(id) { bijou in
            if let title = form.title { bijou.title = title }
            if let description = form.description { bijou.description = description }
            if form.clearing.contains(.description) { bijou.description = nil }
            if let location = form.location { bijou.location = location }
            if form.clearing.contains(.location) { bijou.location = nil }
            if let start = form.startsAt { bijou.startsAt = start }
            if let end = form.endsAt { bijou.endsAt = end }
            if form.clearing.contains(.endsAt) { bijou.endsAt = nil }
            if let visibility = form.visibility { bijou.visibility = visibility }
            if let guests = form.guestsCanInvite { bijou.guestsCanInvite = guests }
        }
    }

    func invite(bijouId: String, userIds: [String]) async throws -> BijouDTO {
        try change(bijouId) { bijou in
            for id in userIds where !bijou.responses.contains(where: { $0.userId == id }) {
                bijou.responses.append(BijouResponseDTO(userId: id, status: .invited, invitedBy: me))
                bijou.counts.invited += 1
            }
        }
    }

    /// Private: the row goes; public: it becomes « Non ». The counts follow.
    func uninvite(bijouId: String, userId: String) async throws -> BijouDTO {
        try change(bijouId) { bijou in
            guard bijou.cancelledAt == nil, !bijou.isOver(now: now) else {
                throw APIError.http(status: 409, code: "bijou_closed", message: "closed")
            }
            guard let index = bijou.responses.firstIndex(where: { $0.userId == userId }) else { throw Self.notFound }
            switch bijou.responses[index].status {
            case .going: bijou.counts.going -= 1
            case .maybe: bijou.counts.maybe -= 1
            case .invited: bijou.counts.invited -= 1
            case .declined: break
            }
            if bijou.visibility == .public_ {
                bijou.responses[index].status = .declined
            } else {
                bijou.responses.remove(at: index)
            }
        }
    }

    func shareBijou(id: String, conversationId: String, clientId: String, inviteMembers: Bool) async throws -> MessageDTO {
        let bijou = try lock.withLock { try visible(id) }
        return card(of: bijou, in: conversationId, header: "shared", clientId: clientId)
    }

    /// The card the server posts, as an answer made for me.
    private func card(of bijou: BijouDTO, in conversationId: String, header: String, clientId: String? = nil) -> MessageDTO {
        let seq = ((try? store?.reader.read { db in try Queries.latestSeq(db, conversationId: conversationId) }) ?? nil) ?? 0
        let going = Array(bijou.responses.filter { $0.status == .going }.prefix(3).map(\.userId))
        return MessageDTO(id: "card-\(bijou.id)-\(conversationId)", conversationId: conversationId, seq: seq + 1,
                          authorId: me, kind: "bijou", body: "💎 Bijou : \(bijou.title)", clientId: clientId,
                          createdAt: Date(),
                          bijou: BijouCardDTO(id: bijou.id, title: bijou.title, startsAt: bijou.startsAt,
                                              endsAt: bijou.endsAt, location: bijou.location, banner: bijou.banner,
                                              visibility: bijou.visibility, counts: bijou.counts, goingPreview: going,
                                              header: header, visible: true, myStatus: bijou.myStatus,
                                              hasMyStatus: true))
    }

    // Everything else: the real client (no server behind it).
    func register(_ request: RegisterRequest) async throws -> SessionResponse { try await base.register(request) }
    func login(_ request: LoginRequest) async throws -> SessionResponse { try await base.login(request) }
    func logout() async throws { try await base.logout() }
    func registerPushToken(_ request: PushTokenRequest) async throws { try await base.registerPushToken(request) }
    func me() async throws -> MeDTO { try await base.me() }
    func unregisterPushToken() async throws { try await base.unregisterPushToken() }
    func checkInvite(code: String) async throws -> InviteCheckDTO { try await base.checkInvite(code: code) }
    func serverInfo() async throws -> ServerInfoDTO { try await base.serverInfo() }
    func updateServerInfo(_ change: ServerInfoChange) async throws -> ServerInfoDTO { try await base.updateServerInfo(change) }
    func setServerIcon(mediaId: String) async throws -> ServerInfoDTO { try await base.setServerIcon(mediaId: mediaId) }
    func removeServerIcon() async throws -> ServerInfoDTO { try await base.removeServerIcon() }
    func devices() async throws -> [DeviceDTO] { try await base.devices() }
    func revokeDevice(id: String) async throws { try await base.revokeDevice(id: id) }
    func users() async throws -> [UserDTO] { try await base.users() }
    func updateProfile(_ request: UpdateProfileRequest) async throws -> UserDTO { try await base.updateProfile(request) }
    func deleteAccount(password: String) async throws { try await base.deleteAccount(password: password) }
    func acceptTerms() async throws { try await base.acceptTerms() }
    func blockUser(id: String) async throws { try await base.blockUser(id: id) }
    func unblockUser(id: String) async throws { try await base.unblockUser(id: id) }
    func reportMessage(id: String, reason: String?) async throws { try await base.reportMessage(id: id, reason: reason) }
    func createInvite(_ request: CreateInviteRequest) async throws -> InviteDTO { try await base.createInvite(request) }
    func invites() async throws -> [InviteDTO] { try await base.invites() }
    func revokeInvite(code: String) async throws { try await base.revokeInvite(code: code) }
    func sync(since: Int64) async throws -> SyncResponse { try await base.sync(since: since) }
    func createConversation(_ request: CreateConversationRequest) async throws -> ConversationWithMembers { try await base.createConversation(request) }
    func updateConversation(id: String, _ request: UpdateConversationRequest) async throws -> ConversationDTO { try await base.updateConversation(id: id, request) }
    func publicConversations() async throws -> PublicConversationsResponse { try await base.publicConversations() }
    func commands() async throws -> [SlashCommand] { try await base.commands() }
    func bijouDraft(text: String) async throws -> BijouDraftDTO { try await base.bijouDraft(text: text) }
    func scheduleReminder(conversationId: String, _ request: ReminderRequest) async throws -> ReminderDTO {
        try await base.scheduleReminder(conversationId: conversationId, request)
    }
    func reminders() async throws -> [ReminderDTO] { try await base.reminders() }
    func deleteReminder(id: String) async throws { try await base.deleteReminder(id: id) }
    func markPublicGroupsSeen(listedAt: String?) async throws { try await base.markPublicGroupsSeen(listedAt: listedAt) }
    func setConversationAutoSave(conversationId: String, value: Bool?) async throws {
        try await base.setConversationAutoSave(conversationId: conversationId, value: value)
    }
    func shared(conversationId: String, tab: SharedTab, before: Int64?, limit: Int) async throws -> SharedPageDTO {
        try await base.shared(conversationId: conversationId, tab: tab, before: before, limit: limit)
    }
    func searchMessages(query: String, conversationId: String?, includeBijoux: Bool, before: String?,
                        limit: Int) async throws -> SearchPageDTO {
        try await base.searchMessages(query: query, conversationId: conversationId, includeBijoux: includeBijoux,
                                      before: before, limit: limit)
    }
    func history(conversationId: String, before: Int64, limit: Int) async throws -> MessagesPageDTO {
        try await base.history(conversationId: conversationId, before: before, limit: limit)
    }
    func askAI(question: String, conversationId: String?) async throws -> AskAnswerDTO {
        try await base.askAI(question: question, conversationId: conversationId)
    }
    func translateMessage(id: String, lang: String?, locale: String?) async throws -> PrivateTranslationDTO {
        try await base.translateMessage(id: id, lang: lang, locale: locale)
    }
    func translationLanguages() async throws -> [TranslationLanguage] { try await base.translationLanguages() }
    func joinConversation(id: String) async throws -> ConversationWithMembers { try await base.joinConversation(id: id) }
    func addMember(conversationId: String, userId: String) async throws { try await base.addMember(conversationId: conversationId, userId: userId) }
    func removeMember(conversationId: String, userId: String) async throws { try await base.removeMember(conversationId: conversationId, userId: userId) }
    func setMemberRole(conversationId: String, userId: String, role: MemberRole) async throws { try await base.setMemberRole(conversationId: conversationId, userId: userId, role: role) }
    func transferOwner(conversationId: String, userId: String) async throws { try await base.transferOwner(conversationId: conversationId, userId: userId) }
    func mute(conversationId: String, until: Date?) async throws { try await base.mute(conversationId: conversationId, until: until) }
    func setNickname(conversationId: String, _ request: NicknameRequest) async throws {
        try await base.setNickname(conversationId: conversationId, request)
    }
    func sendMessage(conversationId: String, _ request: SendMessageRequest) async throws -> MessageDTO { try await base.sendMessage(conversationId: conversationId, request) }
    func editMessage(id: String, body: String) async throws -> MessageDTO { try await base.editMessage(id: id, body: body) }
    func deleteMessage(id: String) async throws -> MessageDTO { try await base.deleteMessage(id: id) }
    func markRead(conversationId: String, seq: Int64) async throws -> Int64 { try await base.markRead(conversationId: conversationId, seq: seq) }
    func markUnread(conversationId: String) async throws { try await base.markUnread(conversationId: conversationId) }
    func setReaction(messageId: String, emoji: String) async throws { try await base.setReaction(messageId: messageId, emoji: emoji) }
    func unsetReaction(messageId: String, emoji: String) async throws { try await base.unsetReaction(messageId: messageId, emoji: emoji) }
    func uploadMedia(_ jpeg: Data, purpose: MediaPurpose, progress: @escaping @Sendable (Double) -> Void) async throws -> UploadResponse { try await base.uploadMedia(jpeg, purpose: purpose, progress: progress) }
    func uploadFile(_ data: Data, name: String, mime: String, progress: @escaping @Sendable (Double) -> Void) async throws -> UploadResponse { try await base.uploadFile(data, name: name, mime: mime, progress: progress) }
    func uploadVideo(_ file: URL, poster: Data?, progress: @escaping @Sendable (Double) -> Void) async throws -> UploadResponse { try await base.uploadVideo(file, poster: poster, progress: progress) }
    func gifsTrending(page: Int) async throws -> GifPage { try await base.gifsTrending(page: page) }
    func gifsSearch(query: String, page: Int) async throws -> GifPage { try await base.gifsSearch(query: query, page: page) }
    func uploadGif(id: String) async throws -> UploadResponse { try await base.uploadGif(id: id) }
    func summary(conversationId: String) async throws -> SummaryResponse { try await base.summary(conversationId: conversationId) }
    func quickReactions() async throws -> QuickReactionsResponse { try await base.quickReactions() }
    func setQuickReactions(_ emojis: [String]?) async throws { try await base.setQuickReactions(emojis) }
    func setQuickReactions(_ emojis: [String]?, conversationId: String) async throws { try await base.setQuickReactions(emojis, conversationId: conversationId) }
    func setGroupQuickReactions(_ emojis: [String]?, conversationId: String) async throws -> ConversationDTO { try await base.setGroupQuickReactions(emojis, conversationId: conversationId) }
    func settings() async throws -> SettingsDTO { try await base.settings() }
    func updateSettings(_ change: UpdateSettingsRequest) async throws -> SettingsDTO { try await base.updateSettings(change) }
    func updateConversationSettings(conversationId: String, _ change: ConversationSettingsRequest) async throws -> SettingsDTO {
        try await base.updateConversationSettings(conversationId: conversationId, change)
    }
    func leaderboard(conversationId: String) async throws -> LeaderboardResponse { try await base.leaderboard(conversationId: conversationId) }
    func aiMemory(conversationId: String) async throws -> AiMemoryResponse { try await base.aiMemory(conversationId: conversationId) }
    func myStats(period: StatsPeriod) async throws -> MyStatsResponse { try await base.myStats(period: period) }
    func sendPoll(conversationId: String, clientId: String, poll: NewPollRequest) async throws -> MessageDTO { try await base.sendPoll(conversationId: conversationId, clientId: clientId, poll: poll) }
    func votePoll(messageId: String, optionIds: [String]) async throws -> MessageDTO { try await base.votePoll(messageId: messageId, optionIds: optionIds) }
    func addPollOption(messageId: String, text: String) async throws -> MessageDTO { try await base.addPollOption(messageId: messageId, text: text) }
    func closePoll(messageId: String) async throws -> MessageDTO { try await base.closePoll(messageId: messageId) }
}
#endif
