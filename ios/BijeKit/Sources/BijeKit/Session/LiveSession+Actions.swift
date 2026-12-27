import Foundation

public enum SummaryOutcome: Equatable, Sendable {
    case summary(SummaryResponse)
    /// 400: no unread message.
    case nothingToSummarize
    /// 503 `ai_unavailable`: « L'IA est hors ligne ».
    case aiOffline
    /// 504 `ai_timeout` or client timeout: offer to retry.
    case timedOut
    case failed(String)
}

/// Everything a view can ask for. Mutations go to the server (or the outbox), then a sync pulls
/// the resulting events so the store, which the views observe, reflects them.
extension LiveSession {
    // MARK: Messages

    public func sendText(_ text: String, in conversationId: String, replyTo replyToId: String?) {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return }
        do {
            _ = try store.enqueueText(conversationId: conversationId, body: body, replyToId: replyToId, authorId: me,
                                      generation: generation)
        } catch {
            Log.outbox.error("text not queued: \(String(describing: error))")
        }
        flushOutbox()
    }

    /// The picker's page (#13): the trends without text, else the search (text trimmed, at most 100 characters).
    public func gifs(query: String, page: Int) async throws -> GifPage {
        let text = GifQuery.normalized(query)
        return text.isEmpty ? try await api.gifsTrending(page: page) : try await api.gifsSearch(query: text, page: page)
    }

    /// A GIF touched in the picker (#13): shown at once, sent by its id, with the reply under way.
    public func sendGif(_ item: GifItem, in conversationId: String, replyTo replyToId: String?) throws {
        try store.enqueueGif(conversationId: conversationId, gifId: item.id, width: item.width, height: item.height,
                             replyToId: replyToId, authorId: me, generation: generation)
        flushOutbox()
    }

    /// An animated GIF or WebP leaves as is (#13), after the size checks; anything else is converted off the
    /// main thread (HEIC → JPEG sRGB ≤ 2048 px). Then queued like a text.
    public func sendPhoto(_ original: Data, caption: String, in conversationId: String, replyTo replyToId: String?) async throws {
        let trimmed = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        if let animated = AnimatedImageSniffer.sniff(original) {
            try AnimatedImageSniffer.check(original, animated)
            try store.enqueueImage(conversationId: conversationId, jpeg: original, caption: trimmed,
                                   replyToId: replyToId, authorId: me,
                                   image: ImageDTO(mime: animated.mime, width: animated.width,
                                                   height: animated.height, animated: true),
                                   generation: generation)
        } else {
            let prepared = try await Self.prepareOffMain(original)
            try store.enqueueImage(conversationId: conversationId, jpeg: prepared.jpeg, caption: trimmed,
                                   replyToId: replyToId, authorId: me, generation: generation)
        }
        flushOutbox()
    }

    /// A recorded voice message (#14), m4a AAC, at least `Voice.minMs` long: queued like a photo.
    public func sendVoice(_ audio: Data, durationMs: Int, in conversationId: String, replyTo replyToId: String?) throws {
        try store.enqueueVoice(conversationId: conversationId, audio: audio, durationMs: durationMs,
                               replyToId: replyToId, authorId: me, generation: generation)
        flushOutbox()
    }

    /// A chosen file, sent as is: its staged copy moves into the outbox and is queued like a photo, with
    /// the draft as its caption.
    public func sendFile(_ staged: StagedFile, caption: String, in conversationId: String, replyTo replyToId: String?) throws {
        try store.enqueueFile(conversationId: conversationId, staged: staged,
                              caption: caption.trimmingCharacters(in: .whitespacesAndNewlines),
                              replyToId: replyToId, authorId: me, generation: generation)
        staged.discard()   // its folder, now empty
        flushOutbox()
    }

    /// A prepared video (spec 2026-11-12-video-messages-design.md): its MP4 moves into the outbox with its poster,
    /// queued like a file, with the draft as its caption.
    public func sendVideo(_ staged: StagedVideo, caption: String, in conversationId: String, replyTo replyToId: String?) throws {
        try store.enqueueVideo(conversationId: conversationId, staged: staged,
                               caption: caption.trimmingCharacters(in: .whitespacesAndNewlines),
                               replyToId: replyToId, authorId: me, generation: generation)
        staged.discard()   // its folder, now empty
        flushOutbox()
    }

    public func retry(clientId: String) {
        do { try store.retryOutbox(clientId: clientId, generation: generation) } catch {
            Log.outbox.error("retry not queued: \(String(describing: error))")
        }
        flushOutbox()
    }

    public func discard(clientId: String) {
        do { try store.discardOutbox(clientId: clientId, generation: generation) } catch {
            Log.outbox.error("discard failed: \(String(describing: error))")
        }
    }

    public func edit(messageId: String, body: String) async throws {
        try store.save(message: try await api.editMessage(id: messageId, body: body), generation: generation)
    }

    public func delete(messageId: String) async throws {
        try store.save(message: try await api.deleteMessage(id: messageId), generation: generation)
    }

    /// Sends a poll (online only, not through the outbox); the answer is stored at once.
    public func sendPoll(conversationId: String, poll: NewPollRequest) async throws {
        let clientId = UUID().uuidString.lowercased()
        try store.insert(message: try await api.sendPoll(conversationId: conversationId, clientId: clientId, poll: poll),
                         generation: generation)
    }

    /// My answers to a poll (empty: no vote). Online only; the answer, with my votes, is stored at once.
    public func votePoll(messageId: String, optionIds: [String]) async throws {
        try store.save(message: try await api.votePoll(messageId: messageId, optionIds: optionIds), generation: generation)
    }

    public func addPollOption(messageId: String, text: String) async throws {
        try store.save(message: try await api.addPollOption(messageId: messageId, text: text), generation: generation)
    }

    /// « Terminer le sondage »: the author or an admin of the group.
    public func closePoll(messageId: String) async throws {
        try store.save(message: try await api.closePoll(messageId: messageId), generation: generation)
    }

    public func toggleReaction(messageId: String, emoji: String, isMine: Bool) async throws {
        if isMine {
            try await api.unsetReaction(messageId: messageId, emoji: emoji)
        } else {
            try await api.setReaction(messageId: messageId, emoji: emoji)
        }
        await syncNow()
    }

    /// The newest message of `conversationId` is on screen at `seq`. `unmark`: the conversation was
    /// marked « non lu » when the screen opened, so this read goes out even with nothing new.
    public func markSeen(conversationId: String, seq: Int64, unmark: Bool = false) {
        offeredReads[conversationId] = max(offeredReads[conversationId] ?? seq, seq)
        if unmark { unmarkOnRead.insert(conversationId) }
        // In the background (on the Mac: another app is frontmost) nothing is read; the position is
        // offered again when the app comes back (`enterForeground` → `reofferOpenConversationRead`).
        guard mayMarkRead else {
            heldReads.insert(conversationId)
            return
        }
        sendRead(conversationId: conversationId, seq: seq)
    }

    /// « Non lu » (leading swipe or menu of the conversation list): my own mark, my read position
    /// does not move. Cleared by the next read, here or on another device.
    public func markUnread(conversationId: String) async throws {
        try await api.markUnread(conversationId: conversationId)
        try store.setMarkedUnread(conversationId: conversationId, userId: me, generation: generation)
    }

    /// « Lu » (leading swipe or menu of the conversation list): everything read, the mark cleared.
    public func markAllRead(conversationId: String) async throws {
        let lastSeq = try await store.reader.read { db in try ConversationRecord.fetchOne(db, key: conversationId)?.lastSeq }
        guard let lastSeq else { return }
        let stored = try await api.markRead(conversationId: conversationId, seq: lastSeq)
        try store.applyReadAnswer(conversationId: conversationId, userId: me, seq: stored, generation: generation)
    }

    public func userIsTyping(in conversationId: String) {
        if typingThrottle.shouldSend(conversationId: conversationId, now: Date()) {
            socketSendTyping(conversationId)
        }
    }

    // MARK: AI

    public func summarize(conversationId: String) async -> SummaryOutcome {
        do {
            return .summary(try await api.summary(conversationId: conversationId))
        } catch let error as APIError {
            switch (error.status, error.code) {
            case (400?, _): return .nothingToSummarize
            case (_, "ai_unavailable"?): return .aiOffline
            case (_, "ai_timeout"?): return .timedOut
            default:
                if case .transport(.timedOut) = error { return .timedOut }
                return .failed(UserFacingError.message(for: error))
            }
        } catch {
            return .failed(UserFacingError.message(for: error))
        }
    }

    // MARK: Conversations

    /// Direct: `memberIds` is the one other person (creating twice returns the same conversation).
    /// A public group (#15) may have no other member: others will join it.
    /// Returns the conversation id, already saved locally so the screen can open it.
    public func createConversation(kind: String, title: String?, memberIds: [String],
                                   isPublic: Bool = false) async throws -> String {
        let created = try await api.createConversation(
            CreateConversationRequest(kind: kind, title: title, memberIds: memberIds,
                                      visibility: isPublic ? GroupVisibility.public : nil))
        try store.save(conversation: created, generation: generation)
        await syncNow()
        // A server older than public groups ignores the field and creates a private group.
        if isPublic, created.conversation.visibility != GroupVisibility.public { throw FeatureUnavailable.visibility }
        return created.conversation.id
    }

    /// The public groups of the server (#15), read online each time: they are not kept locally.
    /// The answer's `listedAt` goes back to `markPublicGroupsSeen` once the list is shown.
    public func publicGroups() async throws -> PublicConversationsResponse {
        try await api.publicConversations()
    }

    /// The list of public groups has loaded: my visit is recorded on the server as of `listedAt`, the list's
    /// `listed_at` (its groups are no longer new for me, on any device; one made public after it stays new),
    /// and the dot goes out at once. Fire and forget: a server older than the feature refuses it, and a
    /// failure only leaves the groups new until the next visit.
    public func markPublicGroupsSeen(listedAt: String? = nil) {
        hasNewPublicGroups = false
        newPublicGroupsDue = false
        newPublicGroupsReads += 1
        let api = api
        Task { try? await api.markPublicGroupsSeen(listedAt: listedAt) }
    }

    /// Joins a public group (#15). Saved like a creation's answer, so the screen can open it at once;
    /// returns its id.
    public func joinPublicGroup(id: String) async throws -> String {
        let joined = try await api.joinConversation(id: id)
        try store.save(conversation: joined, generation: generation)
        await syncNow()
        return joined.conversation.id
    }

    /// Makes a group public or private again (the owner); every member gets it through `conversation.updated`.
    public func setVisibility(conversationId: String, isPublic: Bool) async throws {
        let value = GroupVisibility.value(isPublic: isPublic)
        let updated = try await api.updateConversation(id: conversationId, UpdateConversationRequest(visibility: value))
        await syncNow()
        // A server that ignores the field answers without it (read as private) or with the old value.
        if updated.visibility != value { throw FeatureUnavailable.visibility }
    }

    /// `GET /users` into the store (registrations emit no event, so the directory is refreshed
    /// when the "Nouvelle conversation" screen opens).
    public func refreshDirectory() async throws {
        try store.save(users: try await api.users(), generation: generation)
    }

    public func rename(conversationId: String, title: String) async throws {
        _ = try await api.updateConversation(id: conversationId, UpdateConversationRequest(title: title))
        await syncNow()
    }

    /// The group's photo (same rights as renaming). Uploaded like a profile photo (square thumb),
    /// then set; every member gets it through `conversation.updated`.
    public func setGroupPhoto(conversationId: String, _ original: Data) async throws {
        let prepared = try await Self.prepareOffMain(original)
        let upload = try await api.uploadMedia(prepared.jpeg, purpose: .avatar) { _ in }
        let updated = try await api.updateConversation(id: conversationId, UpdateConversationRequest(avatar: .set(upload.id)))
        await syncNow()
        // A server that ignores the field answers without the photo.
        if updated.avatarMediaId != upload.id { throw FeatureUnavailable.groupPhoto }
    }

    /// The group's emoji in place of a photo (same rights as the photo); the server removes the photo. Every
    /// member gets it through `conversation.updated`.
    public func setGroupEmoji(conversationId: String, emoji: String) async throws {
        let updated = try await api.updateConversation(id: conversationId, UpdateConversationRequest(avatarEmoji: .set(emoji)))
        await syncNow()
        // A server that ignores the field answers without the emoji.
        if updated.avatarEmoji == nil { throw FeatureUnavailable.groupEmoji }
    }

    /// Back to the group icon: removes the photo or the emoji, whichever is set (a server older than the
    /// emoji ignores its `null`).
    public func removeGroupPhoto(conversationId: String) async throws {
        _ = try await api.updateConversation(id: conversationId, UpdateConversationRequest(avatar: .remove, avatarEmoji: .remove))
        await syncNow()
    }

    /// Description and AI instructions of a group (admins). Blank text clears the field; every
    /// member gets the change through `conversation.updated`. Only a field that differs from what the
    /// editor opened with (`was…`) is sent, so another admin's change to the other field stays.
    public func setGroupAbout(conversationId: String, description: String, aiInstructions: String,
                              wasDescription: String?, wasAiInstructions: String?) async throws {
        let d = Self.groupAboutChange(description, was: wasDescription)
        let i = Self.groupAboutChange(aiInstructions, was: wasAiInstructions)
        if d == .unchanged && i == .unchanged { return }
        let updated = try await api.updateConversation(id: conversationId,
                                                       UpdateConversationRequest(description: d, aiInstructions: i))
        await syncNow()
        // A server that ignores the fields answers without them.
        if !Self.groupAboutApplied(d, updated.description) || !Self.groupAboutApplied(i, updated.aiInstructions) {
            throw FeatureUnavailable.groupAbout
        }
    }

    nonisolated static func groupAboutChange(_ text: String, was: String?) -> TextChange {
        let new = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let old = (was ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if new == old { return .unchanged }
        return new.isEmpty ? .remove : .set(new)
    }

    nonisolated static func groupAboutApplied(_ change: TextChange, _ value: String?) -> Bool {
        switch change {
        case .unchanged: true
        case .set(let text): value == text
        case .remove: value == nil
        }
    }

    public func addMember(conversationId: String, userId: String) async throws {
        try await api.addMember(conversationId: conversationId, userId: userId)
        await syncNow()
    }

    public func removeMember(conversationId: String, userId: String) async throws {
        try await api.removeMember(conversationId: conversationId, userId: userId)
        await syncNow()
    }

    public func leave(conversationId: String) async throws {
        try await api.removeMember(conversationId: conversationId, userId: me)
        await syncNow()
    }

    /// The owner leaves while other humans stay: the server wants the group handed over first
    /// (`ConversationDetails.leaveNeedsNewOwner`), so this transfers to `newOwner`, then leaves.
    public func leave(conversationId: String, newOwner: String) async throws {
        try await transferOwner(conversationId: conversationId, to: newOwner)
        try await leave(conversationId: conversationId)
    }

    // MARK: Group roles

    /// Gives or takes the admin role (admins; an admin may take their own). Everyone gets the change
    /// through `member.updated`, and the server posts the system line.
    public func setMemberRole(conversationId: String, userId: String, role: MemberRole) async throws {
        do {
            try await api.setMemberRole(conversationId: conversationId, userId: userId, role: role)
        } catch {
            throw await groupRolesError(error, conversationId: conversationId)
        }
        await syncNow()
    }

    /// The owner hands the group to another human member; the former owner stays admin.
    public func transferOwner(conversationId: String, to userId: String) async throws {
        do {
            try await api.transferOwner(conversationId: conversationId, userId: userId)
        } catch {
            throw await groupRolesError(error, conversationId: conversationId)
        }
        await syncNow()
    }

    /// Role of the people added to the group from now on (admins). Members already there keep theirs.
    public func setNewMemberRole(conversationId: String, role: MemberRole) async throws {
        let updated = try await api.updateConversation(id: conversationId, UpdateConversationRequest(newMemberRole: role))
        await syncNow()
        // A server that ignores the field answers without it.
        if updated.newMemberRole != role.rawValue { throw FeatureUnavailable.groupRoles }
    }

    // MARK: AI memory

    /// Switches the group's AI memory (admins). On: `backfill` makes it read the last 2,000 messages first. Off: it
    /// forgets everything. A server that ignores the field answers without it.
    public func setAiMemory(conversationId: String, enabled: Bool, backfill: Bool) async throws {
        let request = UpdateConversationRequest(aiMemoryEnabled: enabled, aiMemoryBackfill: enabled && backfill ? true : nil)
        let updated = try await api.updateConversation(id: conversationId, request)
        await syncNow()
        if updated.aiMemoryEnabled != enabled { throw FeatureUnavailable.aiMemory }
    }

    /// Hides the conversation from external AI agents, or shows it again: the group's flag (admins), my own
    /// refusal in a direct conversation.
    public func setAgentsBlocked(conversationId: String, blocked: Bool) async throws {
        let updated = try await api.updateConversation(id: conversationId, UpdateConversationRequest(agentsBlocked: blocked))
        await syncNow()
        if updated.agentsBlocked == nil { throw FeatureUnavailable.agentsBlock }
    }

    /// What the AI remembers of a group; a server without the route (404) is too old.
    public func aiMemory(conversationId: String) async throws -> AiMemoryResponse {
        do {
            return try await api.aiMemory(conversationId: conversationId)
        } catch let error as APIError where error.status == 404 {
            throw FeatureUnavailable.aiMemory
        }
    }

    /// A server older than the roles has no such routes: PATCH on a member answers 405 (only DELETE
    /// exists there), PUT on the owner 404. A newer server also answers 404 (`not_found`) for someone
    /// who already left, but it sends the owner: with one in the store, the 404 is kept.
    private func groupRolesError(_ error: Error, conversationId: String) async -> Error {
        guard let status = (error as? APIError)?.status else { return error }
        if status == 405 { return FeatureUnavailable.groupRoles }
        if status == 404 {
            let owner = try? await store.reader.read { db in try ConversationRecord.fetchOne(db, key: conversationId)?.ownerUserId }
            if owner == nil { return FeatureUnavailable.groupRoles }
        }
        return error
    }

    /// My nickname and title in a group (#261): the full state, blank or nil removes one. The `member.updated` event
    /// (and the system line of a new nickname) follow; the sync brings them now.
    public func setNickname(conversationId: String, nickname: String?, title: String?) async throws {
        func clean(_ value: String?) -> String? {
            guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
            return trimmed
        }
        try await api.setNickname(conversationId: conversationId, NicknameRequest(nickname: clean(nickname), title: clean(title)))
        await syncNow()
    }

    /// nil unmutes.
    public func mute(conversationId: String, until: Date?) async throws {
        try await api.mute(conversationId: conversationId, until: until)
        await syncNow()
    }

    // MARK: Quick reactions

    /// Sets the list of `scope`; nil removes it, so the next level applies again. A list with no
    /// valid emoji left is ignored (see `QuickReactions.change`). My own lists are written to the
    /// store before the request (the menus follow at once) and restored if it fails.
    public func setQuickReactions(_ emojis: [String]?, scope: QuickReactions.Scope) async throws {
        guard let change = QuickReactions.change(emojis) else { return }
        let list = change.emojis
        var previous: QuickReactionsResponse?
        if case .group = scope {} else {
            previous = try await store.reader.read { db in try Queries.quickReactionPrefs(db) }
            try store.setQuickReactionPref(list, scope: scope, generation: generation)
        }
        do {
            switch scope {
            case .mine:
                try await api.setQuickReactions(list)
            case .mineIn(let conversationId):
                try await api.setQuickReactions(list, conversationId: conversationId)
            case .group(let conversationId):
                // The row changes through `conversation.updated` (synced below, in event order), like a rename.
                let conversation = try await api.setGroupQuickReactions(list, conversationId: conversationId)
                // A server older than the feature ignores the field and answers without it.
                if list != nil, conversation.quickReactions == nil {
                    await syncNow()
                    throw FeatureUnavailable.quickReactions
                }
            }
        } catch {
            if let previous { try? store.restoreQuickReactionPrefs(previous, generation: generation) }
            if let error = error as? APIError, error.status == 404 { throw FeatureUnavailable.quickReactions }
            throw error
        }
        await syncNow()
    }

    // MARK: Settings

    /// Changes my settings (`PATCH /settings` with only those fields): written to the store before
    /// the request (every screen follows at once), replaced by the server's answer, restored if it
    /// fails. My other devices follow through `settings.changed`.
    public func updateSettings(_ change: UpdateSettingsRequest) async throws {
        guard !change.isEmpty else { return }
        let previous = try await store.reader.read { db in try Queries.settings(db) }
        try store.setSettings(change, generation: generation)
        do {
            try store.replaceSettings(try await api.updateSettings(change), generation: generation)
        } catch {
            try? store.restoreSettings(previous, generation: generation)
            if let error = error as? APIError, error.status == 404 { throw FeatureUnavailable.settings }
            throw error
        }
    }

    /// My own choice of others' styles for one conversation (`PATCH /conversations/{id}/settings`); nil
    /// removes it, so my general setting applies there again. Shown at once, like `updateSettings`.
    public func setShowOthersStyles(_ show: Bool?, conversationId: String) async throws {
        let change = ConversationSettingsRequest(showOthersStyles: show)
        let previous = try await store.reader.read { db in try Queries.settings(db) }
        try store.setConversationSettings(change, conversationId: conversationId, generation: generation)
        do {
            try store.replaceSettings(try await api.updateConversationSettings(conversationId: conversationId, change),
                                      generation: generation)
        } catch {
            try? store.restoreSettings(previous, generation: generation)
            // A server older than the per-conversation choice (2026-10-20) has no such route.
            if let error = error as? APIError, error.status == 404 { throw FeatureUnavailable.settings }
            throw error
        }
    }

    /// « Enregistrer les photos reçues » in one conversation: true « Toujours », false « Jamais », nil « Par défaut »
    /// (the account's). Private to me, like my settings: written to the store before the request (the screens follow
    /// at once), restored if it fails. The server answers 204; `settings.changed` brings my settings back, here and
    /// on my other devices.
    public func setConversationAutoSave(conversationId: String, value: Bool?) async throws {
        let previous = try await store.reader.read { db in try Queries.settings(db) }
        try store.setAutoSavePhotos(value, conversationId: conversationId, generation: generation)
        do {
            try await api.setConversationAutoSave(conversationId: conversationId, value: value)
        } catch {
            try? store.restoreSettings(previous, generation: generation)
            if let error = error as? APIError, error.status == 404 { throw FeatureUnavailable.settings }
            throw error
        }
    }

    // MARK: Media, links and files

    /// A page of « Médias, liens et fichiers », newest first, read online each time (the app keeps only part of
    /// the history): the messages older than `before` (a seq; nil from the newest). A server older than the
    /// feature answers 404: `FeatureUnavailable.sharedMedia`.
    public func sharedPage(conversationId: String, tab: SharedTab, before: Int64?) async throws -> SharedPageDTO {
        do {
            return try await api.shared(conversationId: conversationId, tab: tab, before: before,
                                        limit: SharedMedia.pageSize)
        } catch let error as APIError where error.status == 404 {
            throw FeatureUnavailable.sharedMedia
        }
    }

    // MARK: Message search

    /// A page of message search results (#31), newest first, read online (the app keeps only part of the history): in
    /// every conversation of mine, or only `conversationId`'s (with `includeBijoux`, also the discussions of the
    /// Bijoux born there, spec 2026-11-20-conversation-bijoux-design.md). `query` is `MessageSearch.query`'s; `before`
    /// the previous page's `next_before`. A server older than the search answers 404:
    /// `FeatureUnavailable.messageSearch`, remembered for the session (`searchAvailability`).
    public func searchMessages(query: String, conversationId: String?, includeBijoux: Bool = false,
                               before: String?) async throws -> SearchPageDTO {
        do {
            return try await api.searchMessages(query: query, conversationId: conversationId,
                                                includeBijoux: includeBijoux, before: before,
                                                limit: MessageSearch.pageSize)
        } catch let error as APIError where error.status == 404 {
            searchAvailability.markMessagesUnsupported()
            throw FeatureUnavailable.messageSearch
        }
    }

    /// « Demander à l'IA » (spec 2026-11-06-ask-ai-search-design.md): `question` (`AskAI.question`'s) answered from my
    /// messages, in every conversation of mine or only `conversationId`'s; nothing is stored. A server older than it
    /// answers 404: `FeatureUnavailable.askAI`, remembered for the session (`searchAvailability`).
    public func askAI(question: String, conversationId: String?) async throws -> AskAnswerDTO {
        do {
            return try await api.askAI(question: question, conversationId: conversationId)
        } catch let error as APIError where error.status == 404 {
            searchAvailability.markAskAIUnsupported()
            throw FeatureUnavailable.askAI
        }
    }

    /// A jump to a message the app does not have (a search result, a quote, a notification, #31): the history older
    /// than the oldest message here, `MessageSearch.historyPageSize` at a time, stored like the snapshot's, until the
    /// message is in the store; `MessageSearch.historyMaxPages` pages at most. `seq` (a search result's): stops once
    /// the oldest message here is at that seq or before. Returns whether the store has the message now.
    /// A known `seq` newer than every message here (sent since the last sync): a sync first, like Android. Within the
    /// messages here but missing (a gap a snapshot left, it holds only the newest ones): the page ending at it, once.
    public func loadHistory(conversationId: String, reaching messageId: String, seq: Int64? = nil) async throws -> Bool {
        var position = try await historyPosition(conversationId: conversationId, messageId: messageId)
        if position.hasMessage { return true }
        if let seq, position.newestSeq.map({ seq > $0 }) ?? true {
            await syncNow()
            position = try await historyPosition(conversationId: conversationId, messageId: messageId)
            if position.hasMessage { return true }
        }
        if let seq, let oldest = position.oldestSeq, oldest <= seq {
            let page = try await api.history(conversationId: conversationId, before: seq + 1,
                                             limit: MessageSearch.historyPageSize)
            try store.applyHistory(page, generation: generation)
            return try await historyPosition(conversationId: conversationId, messageId: messageId).hasMessage
        }
        for _ in 0..<MessageSearch.historyMaxPages {
            let position = try await historyPosition(conversationId: conversationId, messageId: messageId)
            if position.hasMessage { return true }
            if let seq, let oldest = position.oldestSeq, oldest <= seq { return false }
            guard let before = position.nextBefore else { return false }
            let page = try await api.history(conversationId: conversationId, before: before,
                                             limit: MessageSearch.historyPageSize)
            try store.applyHistory(page, generation: generation)
            // A short page reached the conversation's first message.
            if page.messages.count < MessageSearch.historyPageSize { break }
        }
        return try await historyPosition(conversationId: conversationId, messageId: messageId).hasMessage
    }

    private func historyPosition(conversationId: String, messageId: String) async throws -> HistoryPosition {
        try await store.reader.read { db in
            try Queries.historyPosition(db, conversationId: conversationId, messageId: messageId)
        }
    }

    // MARK: Reaction stats

    /// A server older than the feature answers 404: `FeatureUnavailable.stats`.
    public func leaderboard(conversationId: String) async throws -> LeaderboardResponse {
        do { return try await api.leaderboard(conversationId: conversationId) } catch { throw Self.statsError(error) }
    }

    public func myStats(period: StatsPeriod) async throws -> MyStatsResponse {
        do { return try await api.myStats(period: period) } catch { throw Self.statsError(error) }
    }

    private static func statsError(_ error: Error) -> Error {
        if let error = error as? APIError, error.status == 404 { return FeatureUnavailable.stats }
        return error
    }

    // MARK: Profile and devices

    public func updateDisplayName(_ name: String) async throws {
        try store.save(users: [try await api.updateProfile(UpdateProfileRequest(displayName: name))], generation: generation)
    }

    public func setAvatar(_ original: Data) async throws {
        let prepared = try await Self.prepareOffMain(original)
        let upload = try await api.uploadMedia(prepared.jpeg, purpose: .avatar) { _ in }
        try store.save(users: [try await api.updateProfile(UpdateProfileRequest(avatar: .set(upload.id)))],
                       generation: generation)
    }

    public func removeAvatar() async throws {
        try store.save(users: [try await api.updateProfile(UpdateProfileRequest(avatar: .remove))], generation: generation)
    }

    /// nil goes back to the default bubbles. Everyone sees the change through `user.updated`.
    public func setMessageStyle(_ style: MessageStyle?) async throws {
        let change: MessageStyleChange = style.map { .set($0) } ?? .reset
        let user = try await api.updateProfile(UpdateProfileRequest(messageStyle: change))
        try store.save(users: [user], generation: generation)
        // A server older than styles ignores the field and answers without it.
        if style != nil, user.bubbleColor == nil { throw FeatureUnavailable.messageStyle }
    }

    public func devices() async throws -> [DeviceDTO] {
        try await api.devices()
    }

    /// Revoking this very device ends the session.
    public func revoke(device: DeviceDTO) async throws {
        try await api.revokeDevice(id: device.id)
        if device.current { onUnauthorized() }
    }

    /// `POST /devices/push-token`, with what the account manager adds (badge computed by the app, the account's push
    /// key, the sandbox). A failure is logged: the next launch posts again.
    public func registerPushToken(_ request: PushTokenRequest) async {
        do {
            try await api.registerPushToken(request)
        } catch {
            Log.push.error("push token not registered: \(String(describing: error))")
        }
    }

    /// « Notifications de ce serveur » turned off: `DELETE /devices/push-token` on this server (its push key goes too).
    public func unregisterPushToken() async throws {
        try await api.unregisterPushToken()
    }

    // MARK: Helpers

    private func flushOutbox() {
        let outbox = outbox
        Task { await outbox.flush() }
    }

    /// ImageIO work is too heavy for the main actor.
    static func prepareOffMain(_ original: Data) async throws -> PreparedImage {
        try await Task.detached(priority: .userInitiated) { try ImagePreparer.prepare(original) }.value
    }
}
