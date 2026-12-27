import BijeKit
import GRDB
import SwiftUI

/// A Bijou's page (docs/superpowers/specs/2026-10-20-bijoux-design.md, « La fiche d'un Bijou »): the banner with the
/// date pill astride it, name, organizers, date, place (opens Plans), « 💬 Discussion Bijou », my answer with 📅 and
/// sharing, the description, the counters (who answered what) and the faces of those who go. An organizer also has
/// « Tu es l'organisateur de ce Bijou » under the organizers line, « ＋ Inviter », the read-only « Réglages du Bijou »,
/// and, while the Bijou is open, the 🖊 over the banner (the edit sheet holds « Gérer les organisateurs » and
/// « Annuler le Bijou »). On the Mac, the page is a centred column, the banner included.
/// The cached Bijou shows at once, then the server's. A Bijou I may no longer see (404) closes with « Ce Bijou n'est
/// plus disponible. »; a cancelled one stays, « Annulé », without answers.
struct BijouView: View {
    let bijouId: String
    /// The Mac's detail column clears its selection; the iPhone's stack pops (`dismiss`).
    var onClose: (() -> Void)?
    /// Pushed over a conversation (a card, the title of its discussion): « 💬 Discussion Bijou » goes through it
    /// (back to that conversation, or another one). Without it, the discussion opens from the list.
    var onOpenDiscussion: ((String) -> Void)?
    @Environment(LiveSession.self) private var live
    /// The Bijou's account (multi-server): its discussion opens in it.
    @Environment(\.accountId) private var accountId
    @Environment(AppNavigator.self) private var navigator
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var content = Content()
    @State private var loaded = false
    @State private var refreshFailed = false
    @State private var gone = false
    @State private var pastBanner = false
    @State private var goneAlert = false
    @State private var showPeople = false
    @State private var showDiscussionSettings = false
    @State private var waitingForDiscussion = false
    @State private var showEdit = false
    @State private var showShare = false
    @State private var showInvite = false
    @State private var calendarAsk = false
    @State private var calendarRefused = false
    @State private var calendarRemove = false
    @State private var error: String?

    /// The Mac's banner; the iPhone's is half as tall as the screen is wide (`bannerHeight(_:)`).
    static let macBannerHeight: CGFloat = 180
    /// The Mac's column in a wide window, banner included (a document's width, not the whole detail).
    static let macColumnWidth: CGFloat = 680

    /// What the page reads from the store.
    struct Content: Equatable {
        var bijou: BijouDTO?
        var users: [String: UserRecord] = [:]
        /// I am in the discussion (« Réglages de la discussion »).
        var member = false
        /// The discussion has reached this device (after an answer, it comes with the next sync).
        var hasConversation = false
        /// Added with 📅 on this device and followed (« Dans mon agenda »).
        var inCalendar = false
    }

    var body: some View {
        Group {
            if let bijou = content.bijou {
                page(bijou)
            } else if gone {
                EmptyStateView(systemImage: "calendar.badge.exclamationmark", title: "Bijou indisponible",
                               message: "Ce Bijou n'est plus disponible.")
            } else if loaded && refreshFailed {
                ContentUnavailableView {
                    Label("Impossible de charger ce Bijou.", systemImage: "exclamationmark.triangle")
                } actions: {
                    Button("Réessayer") { Task { await refresh() } }
                }
            } else {
                ProgressView()
            }
        }
        .alert("Ce Bijou n'est plus disponible.", isPresented: $goneAlert) {
            Button("OK") { close() }
        }
        // Shown once the page is on screen: an alert asked for during the push is dropped.
        .task(id: gone) {
            guard gone else { return }
            try? await Task.sleep(for: .milliseconds(400))
            goneAlert = true
        }
        .errorAlert($error)
        .task(id: bijouId) { await observe() }
        .task(id: bijouId) { await refresh() }
        .onChange(of: live.bijouUnavailable.contains(bijouId)) { _, unavailable in
            if unavailable { gone = true }
        }
        .onChange(of: content.hasConversation) { _, arrived in
            if arrived && waitingForDiscussion { openDiscussion() }
        }
        // Already in the calendar from another device sharing it (or the old 📅): « Dans mon agenda » at once.
        .onChange(of: content.bijou?.id, initial: true) { _, id in
            if id != nil, !content.inCalendar, let bijou = content.bijou { BijouCalendar.shared.attachExisting(bijou, accountId: accountId, live: live) }
        }
        .modifier(CalendarPrompts(ask: $calendarAsk, refused: $calendarRefused, remove: $calendarRemove,
                                  onAllow: { Task { await allowCalendar() } },
                                  onFrozen: { if let bijou = content.bijou { frozenCopy(bijou) } },
                                  onRemove: { error = BijouCalendar.shared.remove(bijouId: bijouId, accountId: accountId, live: live) }))
    }

    // MARK: Data

    private func observe() async {
        let id = bijouId
        let me = live.me
        let observation = ValueObservation.tracking { db -> Content in
            guard let bijou = try Queries.bijou(db, id: id) else { return Content() }
            let users = try UserRecord.fetchAll(db)
            let member = try MemberRecord.filter(Column("conversationId") == bijou.conversationId
                                                 && Column("userId") == me).fetchCount(db) > 0
            let hasConversation = try ConversationRecord.filter(key: bijou.conversationId).fetchCount(db) > 0
            let inCalendar = try Queries.calendarLink(db, bijouId: id) != nil
            return Content(bijou: bijou, users: Dictionary(users.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }),
                           member: member, hasConversation: hasConversation, inCalendar: inCalendar)
        }
        do {
            for try await value in observation.values(in: live.store.reader) {
                // Shown, then dropped from the cache: it went away for me.
                if content.bijou != nil && value.bijou == nil { gone = true }
                content = value
                loaded = true
            }
        } catch {}
    }

    /// A 404 drops it (the observation and `bijouUnavailable` close the page); offline keeps the cached copy.
    private func refresh() async {
        do {
            if try await live.refreshBijou(id: bijouId) == nil { gone = true }
            refreshFailed = false
        } catch is CancellationError {
        } catch {
            refreshFailed = true
        }
        loaded = true
    }

    private func close() {
        if let onClose { onClose() } else { dismiss() }
    }

    private var me: String { live.me }

    private func name(_ id: String) -> String { content.users[id]?.displayName ?? "Quelqu'un" }

    // MARK: Page

    private func page(_ bijou: BijouDTO) -> some View {
        let organizer = BijouRules.isOrganizer(bijou, me: me)
        let open = BijouRules.canRespond(bijou, now: live.now())
        let canEdit = BijouRules.canManage(bijou, me: me, now: live.now())
        return GeometryReader { outer in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    BijouBanner(banner: bijou.banner, startsAt: bijou.startsAt,
                                height: Self.bannerHeight(outer), showsPill: true, seed: bijou.id,
                                cornerRadius: Self.bannerRadius)
                    #if os(macOS)
                    .overlay(alignment: .topTrailing) { if canEdit { editButton } }
                    #endif
                    VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                        header(bijou, open: open)
                        discussionButton(bijou)
                        if open { actions(bijou, organizer: organizer) }
                        if let description = bijou.description?.trimmingCharacters(in: .whitespacesAndNewlines),
                           !description.isEmpty {
                            Text(description)
                                .font(.body)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        counters(bijou)
                        faces(bijou)
                        if content.member && !organizer { discussionSettingsRow }
                        if organizer { settingsBlock(bijou) }
                    }
                    .padding(.horizontal, Theme.Spacing.l)
                    .padding(.top, Theme.Spacing.s)
                    .padding(.bottom, Theme.Spacing.xl)
                    #if os(iOS)
                    .frame(maxWidth: 640, alignment: .leading)
                    #endif
                }
                #if os(macOS)
                // A wide window keeps a readable column in its middle rather than an empty strip on the right.
                .frame(maxWidth: Self.macColumnWidth)
                .padding([.horizontal, .top], Theme.Spacing.l)
                .frame(maxWidth: .infinity)
                #endif
            }
            #if os(iOS)
            .ignoresSafeArea(edges: .top)
            .modifier(BannerScrollTracker(threshold: Self.bannerHeight(outer) - Self.topInset(outer),
                                          scrolledPast: $pastBanner))
            #endif
        }
        #if os(iOS)
        // Clear over the banner; once it has scrolled away, the usual bar with the name, so the content no longer
        // runs under the back button.
        .toolbarBackground(pastBanner ? .visible : .hidden, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle(pastBanner ? bijou.title : "")
        // The 🖊 sits in the bar over the banner's top-right corner, a round glass button like « ‹ ».
        .toolbar {
            if canEdit { ToolbarItem(placement: .topBarTrailing) { editButton } }
        }
        #else
        .navigationTitle("")
        #endif
        .accessibilityIdentifier("bijou.page")
        .sheet(isPresented: $showPeople) {
            BijouPeopleSheet(bijou: bijou, users: content.users).macSheet(width: 380, height: 480)
        }
        .navigationDestination(isPresented: $showDiscussionSettings) {
            ConversationDetailsView(conversationId: bijou.conversationId)
        }
        .sheet(isPresented: $showEdit) {
            BijouComposerSheet(mode: .edit(bijou)).macSheet(width: 480, height: 640)
        }
        .sheet(isPresented: $showShare) {
            BijouShareSheet(bijou: bijou) { card in
                // The conversation opens on the card, like a notification's message.
                navigator.notifiedMessage = NotifiedMessage(conversationId: card.conversationId, messageId: card.id)
                if let onOpenDiscussion { onOpenDiscussion(card.conversationId) } else {
                    navigator.pendingAccountId = accountId
                    navigator.pendingConversationId = card.conversationId
                }
            }
            .macSheet(width: 420, height: 560)
        }
        .sheet(isPresented: $showInvite) {
            BijouInviteSheet(bijou: bijou).macSheet(width: 420, height: 560)
        }
    }

    /// Rounded on the Mac, where the banner heads a column; edge to edge on the iPhone.
    private static var bannerRadius: CGFloat {
        #if os(macOS)
        Theme.Radius.thumbnail
        #else
        0
        #endif
    }

    /// 🖊 « Modifier le Bijou » (an organizer, while the Bijou is open): the edit sheet, which also holds « Gérer les
    /// organisateurs » and « Annuler le Bijou ».
    @ViewBuilder private var editButton: some View {
        #if os(iOS)
        // The colour of « ‹ » beside it, not the accent's blue on a photo.
        Button { showEdit = true } label: { Image(systemName: "pencil").foregroundStyle(Color.primary) }
            .accessibilityLabel("Modifier le Bijou")
            .accessibilityIdentifier("bijou.edit")
        #else
        Button { showEdit = true } label: {
            Image(systemName: "pencil")
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(.black.opacity(0.35), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .padding(Theme.Spacing.m)
        .accessibilityLabel("Modifier le Bijou")
        .accessibilityIdentifier("bijou.edit")
        .help("Modifier le Bijou")
        #endif
    }

    /// The iPhone: the banner runs up under the status and navigation bars, half as tall as the screen is wide (about
    /// a quarter of the screen), and at least 64 pt below the bars.
    private static func bannerHeight(_ proxy: GeometryProxy) -> CGFloat {
        #if os(iOS)
        max(proxy.size.width / 2, topInset(proxy) + 64)
        #else
        macBannerHeight
        #endif
    }

    /// The status and navigation bars over the banner (iPhone).
    private static func topInset(_ proxy: GeometryProxy) -> CGFloat {
        #if os(iOS)
        proxy.safeAreaInsets.top
        #else
        0
        #endif
    }

    private func header(_ bijou: BijouDTO, open: Bool) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text(bijou.title)
                    .font(.title2.weight(.bold))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("bijou.title")
                Text(BijouRules.organizersLine(names: bijou.organizerIds.map(name), visibility: bijou.visibility))
                    .font(.subheadline)
                    .foregroundStyle(Theme.Palette.secondaryText)
            }
            if let callout = BijouRules.organizerCallout(bijou, me: me) { organizerCallout(callout) }
            if bijou.cancelledAt != nil {
                BijouTag(text: "Annulé", tone: .neutral, struck: true)
                    .accessibilityIdentifier("bijou.cancelled")
            } else if !open, let tag = BijouRules.tag(myStatus: bijou.myStatus, cancelled: false, past: true) {
                BijouTag(text: tag, tone: BijouRules.TagTone(myStatus: bijou.myStatus, cancelled: false))
            }
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.s) {
                    Label {
                        Text(BijouRules.dateLine(start: bijou.startsAt, end: bijou.endsAt, now: live.now()))
                    } icon: {
                        Image(systemName: "clock.fill").foregroundStyle(Theme.Palette.secondaryText)
                    }
                    // The organizer's action row has no room for 📅: it sits by the date.
                    if open && BijouRules.isOrganizer(bijou, me: me) {
                        Spacer(minLength: 0)
                        Button { calendarTapped(bijou) } label: {
                            Image(systemName: calendarIcon)
                                .font(.body.weight(.semibold))
                                .foregroundStyle(Theme.Palette.accent)
                                .frame(width: Theme.Size.minTapTarget, height: 28)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(calendarLabel)
                        .accessibilityIdentifier("bijou.calendar")
                        #if os(macOS)
                        .help(calendarLabel)
                        #endif
                    }
                }
                if let location = bijou.location?.trimmingCharacters(in: .whitespacesAndNewlines), !location.isEmpty {
                    Button {
                        openURL(BijouRules.mapsURL(location))
                    } label: {
                        Label {
                            Text(location).foregroundStyle(Theme.Palette.accent).multilineTextAlignment(.leading)
                        } icon: {
                            Image(systemName: "mappin.circle.fill").foregroundStyle(Theme.Palette.secondaryText)
                        }
                    }
                    .buttonStyle(.plain)
                    .linkCursor()
                    .accessibilityHint("Ouvre Plans")
                    .accessibilityIdentifier("bijou.location")
                }
            }
            .font(.callout)
        }
    }

    // MARK: Discussion

    @ViewBuilder private func discussionButton(_ bijou: BijouDTO) -> some View {
        let enabled = BijouRules.canOpenDiscussion(bijou.myStatus) || content.member
        VStack(spacing: Theme.Spacing.xs) {
            Button {
                if let onOpenDiscussion { onOpenDiscussion(bijou.conversationId) } else if content.hasConversation {
                    openDiscussion()
                } else {
                    waitForDiscussion()
                }
            } label: {
                HStack(spacing: Theme.Spacing.s) {
                    if waitingForDiscussion { ProgressView().controlSize(.small).tint(Theme.Palette.onBrand) }
                    Text("💬 Discussion Bijou")
                }
                .font(.headline)
                .foregroundStyle(enabled ? Theme.Palette.onBrand : Theme.Palette.secondaryText)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(enabled ? AnyShapeStyle(Theme.Palette.primary) : AnyShapeStyle(Theme.Palette.placeholder),
                            in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(!enabled || waitingForDiscussion)
            .accessibilityIdentifier("bijou.discussion")
            if !enabled && BijouRules.canRespond(bijou, now: live.now()) {
                Text("Réponds pour rejoindre la discussion")
                    .font(.footnote)
                    .foregroundStyle(Theme.Palette.secondaryText)
                    .accessibilityIdentifier("bijou.discussionHint")
            }
        }
    }

    private func openDiscussion() {
        guard let id = content.bijou?.conversationId else { return }
        waitingForDiscussion = false
        navigator.pendingAccountId = accountId
        navigator.pendingConversationId = id
    }

    /// Just answered: the discussion comes with the next sync, then opens (`onChange(of: hasConversation)`).
    private func waitForDiscussion() {
        waitingForDiscussion = true
        Task {
            _ = await live.syncNow()
            try? await Task.sleep(for: .seconds(10))
            guard waitingForDiscussion else { return }
            waitingForDiscussion = false
            error = "La discussion n'est pas encore arrivée. Réessaie dans un instant."
        }
    }

    private var discussionSettingsRow: some View {
        Button {
            showDiscussionSettings = true
        } label: {
            HStack {
                Label("Réglages de la discussion", systemImage: "bell.badge")
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
            }
            .font(.subheadline)
            .foregroundStyle(Theme.Palette.secondaryText)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("bijou.discussionSettings")
    }

    // MARK: Actions

    /// A guest: my answer, 📅 and ↗ (when sharing is allowed). An organizer: my answer, « ＋ Inviter » and
    /// « ↗ Partager » on one line (📅 sits by the date); on two lines when one does not fit (large text, narrow window).
    @ViewBuilder private func actions(_ bijou: BijouDTO, organizer: Bool) -> some View {
        if organizer {
            let response = BijouResponseButton(bijou: bijou, narrow: true)
            let invite = wideButton("＋ Inviter", id: "bijou.invite") { showInvite = true }
            let share = wideButton("↗ Partager", id: "bijou.share") { showShare = true }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.Spacing.s) { response.layoutPriority(1); invite; share }
                VStack(spacing: Theme.Spacing.s) {
                    response
                    HStack(spacing: Theme.Spacing.s) { invite; share }
                }
            }
        } else {
            HStack(spacing: Theme.Spacing.s) {
                BijouResponseButton(bijou: bijou)
                smallButton(systemImage: calendarIcon, label: calendarLabel, id: "bijou.calendar",
                            selected: content.inCalendar) { calendarTapped(bijou) }
                if BijouRules.canShare(bijou, me: me, now: live.now()) {
                    smallButton(systemImage: "arrow.up.right", label: "Partager", id: "bijou.share") { showShare = true }
                }
            }
        }
    }

    /// `selected`: tinted with the accent (📅 « Dans mon agenda »).
    private func smallButton(systemImage: String, label: String, id: String, selected: Bool = false,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.body.weight(.semibold))
                .foregroundStyle(selected ? Theme.Palette.accent : Color.primary)
                .frame(width: 48, height: Theme.Size.minTapTarget)
                .background(selected ? AnyShapeStyle(Theme.Palette.accent.opacity(Theme.Palette.tagTintOpacity))
                                     : AnyShapeStyle(Theme.Palette.placeholder),
                            in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
        #if os(macOS)
        .help(label)
        #endif
    }

    private func wideButton(_ title: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(Color.primary)
                .padding(.horizontal, Theme.Spacing.s)
                .frame(maxWidth: .infinity, minHeight: Theme.Size.minTapTarget)
                .background(Theme.Palette.placeholder,
                            in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }

    // MARK: Calendar

    private var calendarIcon: String { content.inCalendar ? "calendar.badge.checkmark" : "calendar.badge.plus" }
    private var calendarLabel: String { content.inCalendar ? "Dans mon agenda" : "Ajouter à mon agenda" }

    /// In the calendar: « Retirer de mon agenda ». Otherwise, with full access, written and followed; never asked,
    /// why first, then the system's prompt; refused, the frozen copy after a word that it will not follow.
    private func calendarTapped(_ bijou: BijouDTO) {
        if content.inCalendar {
            calendarRemove = true
            return
        }
        switch BijouCalendar.shared.access {
        case .full: addFollowed(bijou)
        case .ask: calendarAsk = true
        case .refused: calendarRefused = true
        }
    }

    private func allowCalendar() async {
        let granted = await BijouCalendar.shared.requestAccess()
        guard let bijou = content.bijou else { return }
        if granted { addFollowed(bijou) } else { calendarRefused = true }
    }

    private func addFollowed(_ bijou: BijouDTO) {
        if let failure = BijouCalendar.shared.add(bijou, accountId: accountId, live: live) { error = failure }
    }

    private func frozenCopy(_ bijou: BijouDTO) {
        error = BijouCalendar.shared.frozenCopy(BijouRules.calendarEvent(bijou, server: live.serverURL),
                                                uid: BijouRules.uid(bijouId: bijou.id, server: live.serverURL))
    }

    // MARK: People

    /// « 8 participent · 3 peut-être · 5 sans réponse », in three columns; a tap lists the people by answer.
    private func counters(_ bijou: BijouDTO) -> some View {
        let numbers = [bijou.counts.going, bijou.counts.maybe, bijou.counts.invited]
        let words = BijouRules.counterLabels(bijou.counts)
        return Button {
            showPeople = true
        } label: {
            HStack(spacing: 0) {
                ForEach(0..<3, id: \.self) { index in
                    if index > 0 { Divider().frame(height: 32) }
                    VStack(spacing: 0) {
                        Text("\(numbers[index])")
                            .font(.title3.weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(Color.primary)
                        Text(words[index])
                            .font(.caption)
                            .foregroundStyle(Theme.Palette.secondaryText)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, Theme.Spacing.s)
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .strokeBorder(Theme.Palette.placeholder, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(BijouRules.countsLine(bijou.counts))
        .accessibilityHint("Voir les réponses")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("bijou.counts")
    }

    @ViewBuilder private func faces(_ bijou: BijouDTO) -> some View {
        let ids = BijouRules.goingFaces(bijou)
        if !ids.isEmpty {
            HStack(spacing: Theme.Spacing.s) {
                HStack(spacing: -8) {
                    ForEach(ids, id: \.self) { id in
                        AvatarView(user: content.users[id], size: Theme.Size.bubbleAvatar)
                            .padding(1.5)
                            .background(Circle().fill(Theme.Palette.screen))
                    }
                }
                Text(BijouRules.namesLine(ids.map(name), total: bijou.counts.going, verb: .participate))
                    .font(.subheadline)
                    .foregroundStyle(Theme.Palette.secondaryText)
                    .lineLimit(2)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("bijou.faces")
        }
    }

    // MARK: Organizer

    /// « Tu es l'organisateur de ce Bijou » (or « co-organisateur »): a tinted pill with a crown.
    private func organizerCallout(_ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "crown.fill").imageScale(.small)
            Text(text)
        }
        .font(.footnote.weight(.semibold))
        .foregroundStyle(Theme.Palette.accent)
        .padding(.horizontal, Theme.Spacing.m)
        .padding(.vertical, 6)
        .background(Theme.Palette.accent.opacity(Theme.Palette.tagTintOpacity), in: Capsule())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("bijou.organizerCallout")
    }

    /// The read-only « Réglages du Bijou » (changed in the edit sheet).
    private func settingsBlock(_ bijou: BijouDTO) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Text("Réglages du Bijou".uppercased())
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.Palette.secondaryText)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                if bijou.visibility == .public_ {
                    Text("🌍 Public")
                } else {
                    Text("🔒 Privé, sur invitation")
                    Text(bijou.guestsCanInvite ? "👥 Les invités peuvent inviter" : "👥 Les invités ne peuvent pas inviter")
                }
            }
            .font(.subheadline)
            .foregroundStyle(Theme.Palette.secondaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Theme.Spacing.m)
            .background(Theme.Palette.placeholder.opacity(0.6),
                        in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("bijou.settingsBlock")
        }
    }
}

/// 📅's questions: why full access is asked (before the system's prompt), the frozen copy without it (or the
/// system's settings to grant it), and
/// « Retirer de mon agenda ».
private struct CalendarPrompts: ViewModifier {
    @Binding var ask: Bool
    @Binding var refused: Bool
    @Binding var remove: Bool
    let onAllow: () -> Void
    let onFrozen: () -> Void
    let onRemove: () -> Void

    func body(content: Content) -> some View {
        content
            .alert("Ajouter à mon agenda", isPresented: $ask) {
                Button("Continuer", action: onAllow)
                Button("Annuler", role: .cancel) {}
            } message: {
                Text(BijouCalendar.accessReason)
            }
            .alert("Ajouter à mon agenda", isPresented: $refused) {
                Button("Ajouter", action: onFrozen)
                Button("Ouvrir les Réglages") { BijouCalendar.shared.openSettings() }
                Button("Annuler", role: .cancel) {}
            } message: {
                Text(BijouCalendar.noAccessNotice)
            }
            .confirmationDialog("Dans mon agenda", isPresented: $remove, titleVisibility: .visible) {
                Button("Retirer de mon agenda", role: .destructive, action: onRemove)
                Button("Annuler", role: .cancel) {}
            }
    }
}

#if os(iOS)
/// Whether the page has scrolled past its banner (iOS 18 and later; iOS 17 keeps the clear bar).
private struct BannerScrollTracker: ViewModifier {
    let threshold: CGFloat
    @Binding var scrolledPast: Bool

    func body(content: Content) -> some View {
        if #available(iOS 18, *) {
            content.onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top > threshold
            } action: { _, past in
                scrolledPast = past
            }
        } else {
            content
        }
    }
}
#endif

#Preview("Bijou") {
    NavigationStack {
        BijouView(bijouId: "rob")
    }
    .environment(PreviewData.session())
    .environment(AppNavigator())
}
