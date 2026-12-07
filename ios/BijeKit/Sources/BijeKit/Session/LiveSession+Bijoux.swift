import Foundation

/// What a Bijou route says that the app tells apart.
public enum BijouError: Error, Equatable, Sendable {
    /// 409 `bijou_closed` on an answer: over or cancelled, no more answers.
    case closed
    /// 409 `bijou_closed` on any other action (share, invite, edit, cancel): over or cancelled.
    case ended
    /// 404: the Bijou does not exist or I may not see it any more (the cache dropped it).
    case unavailable
    /// 404 on the list: a server older than the Bijoux.
    case unsupported
}

/// What an edit does to the banner.
public enum BannerChange: Sendable {
    case keep
    case remove
    case set(Data)
}

private let inviteChunkSize = 200

extension LiveSession {
    // MARK: Loading

    /// The first page of a list (it replaces the cached page) or the next one. Returns whether more pages follow.
    /// A server older than the Bijoux throws `BijouError.unsupported`.
    @discardableResult
    public func loadBijoux(_ when: BijouWhen, more: Bool = false) async throws -> Bool {
        let cursor: String?
        if more {
            guard let next = bijouCursors[when] else { return false }
            cursor = next
        } else {
            cursor = nil
        }
        let page: BijouPage
        do {
            page = try await api.bijoux(when: when, before: cursor)
        } catch let error as APIError where error.status == 404 {
            throw BijouError.unsupported
        }
        guard !stopped else { return false }
        try store.saveFetched(page.items, replacing: more ? nil : when, now: now(), generation: generation)
        bijouCursors[when] = page.nextBefore
        if page.nextBefore != nil { bijouHasMore.insert(when) } else { bijouHasMore.remove(when) }
        bijouUnavailable.subtract(page.items.map(\.id))
        refreshBijouBadge()
        return page.nextBefore != nil
    }

    /// The Bijoux born in a conversation (spec 2026-11-20-conversation-bijoux-design.md), for its Infos: the server's
    /// order (upcoming first, soonest first, then the past ones, latest first). Nothing is stored. A server older than
    /// the route answers 404: `BijouError.unsupported`.
    public func conversationBijoux(conversationId: String) async throws -> [BijouDTO] {
        do {
            return try await api.conversationBijoux(conversationId: conversationId)
        } catch let error as APIError where error.status == 404 {
            throw BijouError.unsupported
        }
    }

    /// Opening a session and every reconnection: the upcoming Bijoux (badge) and the suggestions. Errors are ignored.
    func loadBijouxInBackground() async {
        _ = try? await loadBijoux(.upcoming)
        await reloadSuggestions()
    }

    /// One Bijou from the server. 404: it is gone for me, the cached copy and the cards of it are reduced.
    @discardableResult
    public func refreshBijou(id: String) async throws -> BijouDTO? {
        do {
            let bijou = try await api.bijou(id: id)
            guard !stopped else { return nil }
            try store.saveFetched([bijou], generation: generation)
            bijouUnavailable.remove(id)
            refreshBijouBadge()
            return bijou
        } catch let error as APIError where error.status == 404 {
            guard !stopped else { return nil }
            try dropBijou(id)
            return nil
        }
    }

    /// The events: Bijoux that changed, and cards that came reduced. Errors are ignored (the next event retries).
    func refreshBijoux(ids: [String]) async {
        for id in ids { _ = try? await refreshBijou(id: id) }
    }

    func refreshBijouBadge() {
        let now = now()
        guard let upcoming = try? store.bijoux(when: .upcoming, now: now) else { return }
        bijouBadge = BijouRules.badgeCount(upcoming, now: now)
    }

    private func dropBijou(_ id: String) throws {
        try store.removeBijouAndHideCards(id: id, generation: generation)
        bijouUnavailable.insert(id)
        refreshBijouBadge()
    }

    /// Closed and invisible, for the routes of one Bijou. A 409 reads « closed » for an answer, « ended » for the
    /// other actions.
    private func bijouRoute<T>(_ id: String, closed: BijouError = .ended,
                               _ call: () async throws -> T) async throws -> T {
        do {
            return try await call()
        } catch let error as APIError where error.status == 409 && error.code == "bijou_closed" {
            throw closed
        } catch let error as APIError where error.status == 404 {
            try dropBijou(id)
            throw BijouError.unavailable
        }
    }

    private func keep(_ bijou: BijouDTO) throws {
        try store.saveFetched([bijou], generation: generation)
        bijouUnavailable.remove(bijou.id)
        refreshBijouBadge()
    }

    // MARK: Create, edit

    /// The banner goes up first (`purpose=banner`), then the Bijou. A form carries its `client_id`: sending the same
    /// form twice (double tap, retry) makes one Bijou.
    @discardableResult
    public func createBijou(_ form: BijouForm, banner: Data?) async throws -> BijouDTO {
        var form = form
        if form.clientId == nil { form.clientId = BijouForm.newClientId() }
        if let banner {
            // Once per form: a retry (or a double tap) reuses the media already uploaded for this client id.
            if let clientId = form.clientId, let done = bannerUploads[clientId], done.data == banner {
                form.bannerMediaId = done.mediaId
            } else {
                form.bannerMediaId = try await uploadBanner(banner)
                if let clientId = form.clientId { bannerUploads[clientId] = (banner, form.bannerMediaId ?? "") }
            }
        }
        let bijou = try await api.createBijou(form)
        if let clientId = form.clientId { bannerUploads[clientId] = nil }
        try keep(bijou)
        if let suggestion = form.suggestionId { suggestions.removeAll { $0.id == suggestion } }
        Task { await syncNow() }
        return bijou
    }

    @discardableResult
    public func updateBijou(id: String, _ form: BijouForm, banner: BannerChange = .keep) async throws -> BijouDTO {
        var form = form.forUpdate
        switch banner {
        case .keep: break
        case .remove:
            form.bannerMediaId = nil
            form.clearing.insert(.bannerMediaId)
        case .set(let data): form.bannerMediaId = try await uploadBanner(data)
        }
        let bijou = try await bijouRoute(id) { try await api.updateBijou(id: id, form) }
        try keep(bijou)
        return bijou
    }

    private func uploadBanner(_ original: Data) async throws -> String {
        let prepared = try await Self.prepareOffMain(original)
        return try await api.uploadMedia(prepared.jpeg, purpose: .banner) { _ in }.id
    }

    // MARK: Answer, invite, share, cancel

    /// Records my answer everywhere (the Bijou, its cards, the badge). No Agenda Bije offer follows (#253): the
    /// Bijou only offers to add itself to the calendar, the subscription lives in the settings.
    public func respond(_ bijou: BijouDTO, _ status: BijouStatus) async throws {
        let answered = try await bijouRoute(bijou.id, closed: .closed) {
            try await api.respond(bijouId: bijou.id, status: status)
        }
        try keep(answered)
        try store.applyMyBijouStatus(bijouId: bijou.id, status: status, generation: generation)
        refreshBijouBadge()
    }

    /// At most 200 ids per call, as many calls as needed.
    @discardableResult
    public func invite(_ bijouId: String, userIds: [String]) async throws -> BijouDTO? {
        var last: BijouDTO?
        var rest = userIds[...]
        while !rest.isEmpty {
            let chunk = Array(rest.prefix(inviteChunkSize))
            rest = rest.dropFirst(chunk.count)
            let bijou = try await bijouRoute(bijouId) { try await api.invite(bijouId: bijouId, userIds: chunk) }
            try keep(bijou)
            last = bijou
        }
        return last
    }

    /// « Désinviter » (#271), kept like an invitation. A 404 may mean the person had already gone, not the Bijou: it
    /// is read again (and dropped only if that read says 404 too).
    @discardableResult
    public func uninvite(_ bijouId: String, userId: String) async throws -> BijouDTO? {
        let bijou: BijouDTO
        do {
            bijou = try await api.uninvite(bijouId: bijouId, userId: userId)
        } catch let error as APIError where error.status == 409 && error.code == "bijou_closed" {
            throw BijouError.ended
        } catch let error as APIError where error.status == 404 {
            return try await refreshBijou(id: bijouId)
        }
        try keep(bijou)
        return bijou
    }

    /// Posts the card in a conversation; the rendered message is stored at once (the event follows).
    /// `clientId` makes a repeated call the same share.
    @discardableResult
    public func shareBijou(_ bijouId: String, to conversationId: String, inviteMembers: Bool,
                           clientId: String = BijouForm.newClientId()) async throws -> MessageDTO {
        let message = try await closedOnly {
            try await api.shareBijou(id: bijouId, conversationId: conversationId, clientId: clientId,
                                     inviteMembers: inviteMembers)
        }
        try store.insert(message: message, generation: generation)
        return message
    }

    /// `closed` only: a 404 here can be the conversation as well as the Bijou.
    private func closedOnly<T>(_ call: () async throws -> T) async throws -> T {
        do {
            return try await call()
        } catch let error as APIError where error.status == 409 && error.code == "bijou_closed" {
            throw BijouError.ended
        }
    }

    @discardableResult
    public func cancelBijou(_ id: String) async throws -> BijouDTO {
        let bijou = try await bijouRoute(id) { try await api.cancelBijou(id: id) }
        try keep(bijou)
        return bijou
    }

    // MARK: Suggestions

    /// Errors keep what is shown (an older server has no suggestions).
    public func reloadSuggestions() async {
        guard let fresh = try? await api.bijouSuggestions(), !stopped else { return }
        suggestions = fresh
    }

    /// Gone at once; back if the server could not be reached.
    public func dismissSuggestion(_ suggestion: BijouSuggestionDTO) async throws {
        guard let index = suggestions.firstIndex(where: { $0.id == suggestion.id }) else { return }
        suggestions.remove(at: index)
        do {
            try await api.dismissSuggestion(id: suggestion.id)
        } catch let error as APIError where error.status == 404 {
            return
        } catch {
            suggestions.insert(suggestion, at: min(index, suggestions.count))
            throw error
        }
    }

    // MARK: Agenda Bije

    @discardableResult
    public func loadCalendarFeed() async throws -> CalendarFeedDTO {
        let feed = try await api.calendarFeed()
        calendarFeed = feed
        return feed
    }

    /// A new address; the old one stops working.
    @discardableResult
    public func resetCalendarFeed() async throws -> CalendarFeedDTO {
        let feed = try await api.resetCalendarFeed()
        calendarFeed = feed
        return feed
    }
}
