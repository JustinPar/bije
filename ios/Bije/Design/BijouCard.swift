import BijeKit
import GRDB
import SwiftUI

/// What a Bijou card can do, given by the conversation; nil in previews and in the menu's copy (an inert card).
struct BijouCardActions {
    /// Opens the Bijou's page.
    var open: (String) -> Void
}

private struct BijouCardActionsKey: EnvironmentKey {
    static let defaultValue: BijouCardActions? = nil
}

extension EnvironmentValues {
    var bijouCardActions: BijouCardActions? {
        get { self[BijouCardActionsKey.self] }
        set { self[BijouCardActionsKey.self] = newValue }
    }
}

/// A Bijou in a conversation (spec, « La carte dans une conversation », layout B): the banner with the date pill
/// astride it and the header beside the pill, the name, « Samedi, 21 h · Le Perchoir », the faces of those who go,
/// then « Participer » (my answer once given). Cancelled or over: no answer (a cancelled one is tagged « Annulé »).
/// The banner or the name opens the Bijou, and on the Mac a double click anywhere on the card. A private Bijou I am
/// not invited to (`visible: false`): banner, name and date, « 🔒 Sur invitation »; a tap says to ask an organizer.
/// The card follows the cached Bijou (answers, counts) and fetches it when missing.
struct BijouCard: View {
    let card: BijouCardDTO
    let authorName: String
    let mine: Bool
    let createdAt: Date
    var isPreview = false

    @Environment(LiveSession.self) private var live
    @Environment(\.bijouCardActions) private var actions
    @State private var content = Content()
    @State private var askToBeInvited = false
    /// The fetch of an uncached Bijou in flight: a second caller (a tap during the first one) waits for it.
    @State private var fetchTask: Task<BijouDTO?, Error>?
    @State private var answering = false
    @State private var error: String?

    static let width: CGFloat = 280
    static let bannerHeight: CGFloat = 120

    struct Content: Equatable {
        var bijou: BijouDTO?
        var users: [String: UserRecord] = [:]
    }

    private var textColor: Color { Color.primary }
    private var metaColor: Color { Theme.Palette.incomingMeta }
    private var isOver: Bool { BijouRules.isPast(start: card.startsAt, end: card.endsAt, now: live.now()) }
    private var buttonSet: BijouRules.CardButtons {
        BijouRules.cardButtons(visible: card.visible, cancelled: card.cancelled, past: isOver)
    }
    /// The full card opens the Bijou (not the menu's copy).
    private var opens: Bool { buttonSet.open && !isPreview && actions != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            top
            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                Text(card.title)
                    .font(.headline)
                    .foregroundStyle(textColor)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    // Off on the reduced card, whose own tap asks to be invited.
                    .gesture(TapGesture().onEnded(open), including: opens ? .all : .none)
                    .accessibilityAddTraits(opens ? .isButton : [])
                Text(infoLine)
                    .font(.subheadline)
                    .foregroundStyle(metaColor)
                    .lineLimit(2)
                if card.cancelled {
                    BijouTag(text: "Annulé", tone: .neutral, struck: true).padding(.top, Theme.Spacing.xxs)
                } else if !card.visible {
                    Text("🔒 Sur invitation")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(metaColor)
                        .padding(.top, Theme.Spacing.xxs)
                        .accessibilityIdentifier("bijouCard.hidden")
                } else {
                    goingLine.padding(.top, Theme.Spacing.xxs)
                }
            }
            .padding(.horizontal, Theme.Spacing.m)
            .padding(.top, Theme.Spacing.xs)
            .padding(.bottom, Theme.Spacing.m)
            if buttonSet.answer { buttons }
        }
        .frame(width: Self.width, alignment: .leading)
        .background(Theme.Palette.bubbleIncoming, in: RoundedRectangle(cornerRadius: Theme.Radius.bubble, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.bubble, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.bubble, style: .continuous))
        // Only the reduced card answers a tap on itself; the full card's banner, name and buttons keep theirs.
        .gesture(TapGesture().onEnded { if !isPreview { askToBeInvited = true } },
                 including: card.visible ? .subviews : .all)
        #if os(macOS)
        // Simultaneous: « Participer » and its ▾ still answer the first click.
        .simultaneousGesture(TapGesture(count: 2).onEnded { open() }, including: opens ? .all : .subviews)
        #endif
        .alert("Demande à un organisateur de t'inviter", isPresented: $askToBeInvited) {
            Button("OK", role: .cancel) {}
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityText)
        .accessibilityIdentifier(isPreview ? "messageMenu.bubble" : "bijouCard.\(card.id)")
        .task(id: card.goingPreview + [card.id]) { if !isPreview { await observe() } }
        .errorAlert($error)
    }

    /// The banner with its header strip: a button opening the Bijou on a full card.
    @ViewBuilder private var top: some View {
        let banner = ZStack(alignment: .bottomLeading) {
            BijouBanner(banner: card.banner, startsAt: card.startsAt, height: Self.bannerHeight, showsPill: true,
                        seed: card.id)
            headerStrip
        }
        if opens {
            Button(action: open) { banner.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .linkCursor()
                .accessibilityLabel("Ouvrir le Bijou")
                .accessibilityIdentifier("bijouCard.open")
        } else {
            banner
        }
    }

    private func open() { actions?.open(card.id) }

    /// Beside the pill, under the banner: « 💎 Tony a créé un Bijou » and the time of the message.
    private var headerStrip: some View {
        HStack(spacing: Theme.Spacing.xs) {
            Text(BijouRules.cardHeader(header: card.header, authorName: authorName, mine: mine))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Spacer(minLength: Theme.Spacing.xs)
            Text(DateLabels.time(createdAt))
        }
        .font(Theme.Typography.messageMeta)
        .foregroundStyle(metaColor)
        .padding(.leading, Theme.Spacing.l + BijouDatePill.largeSize.width + Theme.Spacing.s)
        .padding(.trailing, Theme.Spacing.m)
        .frame(height: BijouDatePill.largeSize.height / 2)
    }

    private var infoLine: String {
        let when = BijouRules.whenLine(card.startsAt, now: live.now())
        guard card.visible, let place = card.location?.trimmingCharacters(in: .whitespacesAndNewlines), !place.isEmpty
        else { return when }
        return "\(when) · \(place)"
    }

    @ViewBuilder private var goingLine: some View {
        let going = card.counts?.going ?? 0
        let ids = card.goingPreview
        if going == 0 || ids.isEmpty {
            Text(BijouRules.goingLabel(going))
                .font(.footnote)
                .foregroundStyle(metaColor)
        } else {
            HStack(spacing: Theme.Spacing.s) {
                HStack(spacing: -6) {
                    ForEach(ids, id: \.self) { id in
                        AvatarView(user: content.users[id], size: 22)
                            .padding(1.5)
                            .background(Circle().fill(Theme.Palette.bubbleIncoming))
                    }
                }
                .accessibilityHidden(true)
                Text(BijouRules.namesLine(ids.map(name), total: going, verb: .participate))
                    .font(.footnote)
                    .foregroundStyle(metaColor)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// « Participer », or my answer with its ▾.
    @ViewBuilder private var buttons: some View {
        Group {
            if let bijou = content.bijou, !isPreview {
                BijouResponseButton(bijou: bijou, compact: true)
            } else {
                // Not cached yet (a public Bijou never answered): fetched, then « Je participe ».
                Button {
                    Task { await participate() }
                } label: {
                    HStack(spacing: Theme.Spacing.xs) {
                        if answering { ProgressView().controlSize(.small).tint(Theme.Palette.onBrand) }
                        Text(BijouRules.responseButton(card.myStatus)).lineLimit(1)
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.Palette.onBrand)
                    .frame(maxWidth: .infinity, minHeight: 34)
                    .background(Theme.Palette.primary, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(isPreview || answering)
                .accessibilityIdentifier("bijou.response")
            }
        }
        .padding(.horizontal, Theme.Spacing.m)
        .padding(.bottom, Theme.Spacing.m)
    }

    private var accessibilityText: String {
        var parts = [BijouRules.cardHeader(header: card.header, authorName: authorName, mine: mine), card.title, infoLine]
        if card.cancelled { parts.append("Annulé") } else if !card.visible { parts.append("Sur invitation") }
        return parts.joined(separator: ", ")
    }

    private func name(_ id: String) -> String { content.users[id]?.displayName ?? "Quelqu'un" }

    // MARK: Data

    private func observe() async {
        let id = card.id
        let people = card.goingPreview
        let observation = ValueObservation.tracking { db -> Content in
            let users = try UserRecord.fetchAll(db, keys: people)
            return Content(bijou: try Queries.bijou(db, id: id),
                           users: Dictionary(users.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }))
        }
        var askedServer = false
        do {
            for try await value in observation.values(in: live.store.reader) {
                content = value
                if value.bijou == nil, card.visible, !card.cancelled, !askedServer {
                    askedServer = true
                    Task { _ = try? await fetch() }
                }
            }
        } catch {}
    }

    /// The Bijou from the server (nil: 404, the card is reduced). One request at a time.
    private func fetch() async throws -> BijouDTO? {
        if let fetchTask { return try await fetchTask.value }
        let id = card.id
        let task = Task { try await live.refreshBijou(id: id) }
        fetchTask = task
        defer { fetchTask = nil }
        return try await task.value
    }

    /// « Participer » before the Bijou is cached: fetched (or the fetch in flight awaited), then « Je participe »
    /// (no Agenda Bije offer, #253). Errors show (closed, offline, gone).
    private func participate() async {
        guard !answering else { return }
        answering = true
        defer { answering = false }
        do {
            var bijou = content.bijou
            if bijou == nil { bijou = try await fetch() }
            guard let bijou else {
                error = UserFacingError.message(for: BijouError.unavailable)
                return
            }
            // Answered elsewhere meanwhile: the answers' menu shows now.
            guard bijou.myStatus == nil || bijou.myStatus == .invited else { return }
            try await live.respond(bijou, .going)
        } catch {
            self.error = UserFacingError.message(for: error)
        }
    }
}
