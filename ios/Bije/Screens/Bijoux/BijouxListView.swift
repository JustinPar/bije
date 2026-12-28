import BijeKit
import GRDB
import SwiftUI

/// The Bijoux tab (iPhone) and the Mac's Bijoux sidebar: « À venir » under their headings, soonest first, or
/// « Passés », latest first. One agenda for every account (multi-server spec), each Bijou with its server's badge
/// when there are several. The cached list shows at once; the servers' first pages then replace it, and the last
/// row asks for the next pages.
struct BijouxListView: View {
    /// Opens a Bijou (a row, or the one just created with « + »), in its account.
    var onOpen: (BijouRoute) -> Void
    /// The Mac's sidebar: the Bijou open in the second column, highlighted.
    var selected: BijouRoute? = nil
    @Environment(AccountManager.self) private var accounts
    @State private var when: BijouWhen = .upcoming
    @State private var lists = UnifiedBijoux()
    /// `GET /bijoux` answered 404 on every server: servers older than the Bijoux.
    @State private var unsupported = false
    /// The first page failed (server error, offline) while nothing is cached: « Réessayer » rather than an empty list.
    @State private var failed = false
    @State private var loadingMore = false
    @State private var creating = false

    private var lives: [(account: Account, live: LiveSession)] { accounts.lives }
    private var now: Date { lives.first?.live.now() ?? Date() }
    private var bijoux: [BijouDTO] { lists.merged(when: when) }
    private var isOffline: Bool { lives.contains { $0.live.connectivity.isOffline } }

    private func badge(for bijou: BijouDTO) -> ServerBadge? {
        guard accounts.hasSeveralAccounts, let id = lists.accountId(of: bijou.id) else { return nil }
        return accounts.badges[id]
    }

    var body: some View {
        list
            .listStyle(.plain)
            // The headings' rows are as tall as their text.
            .environment(\.defaultMinListRowHeight, 0)
            .animation(.default, value: isOffline)
            .overlay {
                if lists.loaded && bijoux.isEmpty { emptyState }
            }
            .refreshable { await load() }
            .navigationTitle("Bijoux")
            .toolbar {
                ToolbarItem(placement: .trailingBar) {
                    Button { creating = true } label: {
                        Image(systemName: "plus").frame(minWidth: Theme.Size.minTapTarget,
                                                        minHeight: Theme.Size.minTapTarget)
                    }
                    .accessibilityLabel("Nouveau Bijou")
                    .accessibilityIdentifier("bijoux.new")
                    #if os(macOS)
                    .help("Nouveau Bijou")
                    #endif
                }
            }
            .task(id: TaskKey(when: when, accountIds: lives.map { $0.account.id })) {
                lists.follow(lives, when: when)
                await load()
            }
            .sheet(isPresented: $creating) {
                // Like « Nouveau groupe »: the filter's server, or « Sur quel serveur ? » first.
                AccountChoiceSheet(initialAccountId: UnifiedList.creationAccount(filter: accounts.filter,
                                                                                 accountIds: lives.map { $0.account.id }),
                                   title: "Nouveau Bijou") { accountId in
                    BijouComposerSheet(mode: .create(origin: nil, suggestion: nil)) {
                        onOpen(BijouRoute(accountId: accountId, bijouId: $0.id))
                    }
                }
                .macSheet(width: 480, height: 720)
            }
    }

    private struct TaskKey: Hashable {
        var when: BijouWhen
        var accountIds: [String]
    }

    @ViewBuilder private var list: some View {
        #if os(macOS)
        List(selection: Binding(get: { selected.map(\.tag) },
                                set: { tag in if let route = tag.flatMap(BijouRoute.init(tag:)) { onOpen(route) } })) { rows }
        #else
        List { rows }
        #endif
    }

    @ViewBuilder private var rows: some View {
        if isOffline {
            OfflineBanner(text: "Hors ligne")
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
        }
        Picker("Bijoux", selection: $when) {
            Text("À venir").tag(BijouWhen.upcoming)
            Text("Passés").tag(BijouWhen.past)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .accessibilityIdentifier("bijoux.when")
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: Theme.Spacing.xs, leading: Theme.Spacing.l,
                                  bottom: Theme.Spacing.s, trailing: Theme.Spacing.l))
        .selectionDisabled()
        switch when {
        case .upcoming:
            // Headings as rows: a plain list's section header leaves a blank band under the picker.
            ForEach(BijouRules.listSections(bijoux, now: now)) { section in
                Text(section.title)
                    .font(Theme.Typography.listPreview.weight(.semibold))
                    .foregroundStyle(Theme.Palette.secondaryText)
                    .accessibilityAddTraits(.isHeader)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: Theme.Spacing.m, leading: Theme.Spacing.l,
                                              bottom: 0, trailing: Theme.Spacing.l))
                    .selectionDisabled()
                ForEach(section.bijoux) { row($0) }
            }
        case .past:
            ForEach(bijoux) { row($0) }
        }
    }

    @ViewBuilder private func row(_ bijou: BijouDTO) -> some View {
        let accountId = lists.accountId(of: bijou.id) ?? lives.first?.account.id ?? ""
        let route = BijouRoute(accountId: accountId, bijouId: bijou.id)
        #if os(macOS)
        BijouRow(bijou: bijou, now: now, badge: badge(for: bijou))
            .environment(\.mediaBaseURL, accounts.live(for: accountId)?.serverURL)
            .tag(route.tag)
            .onAppear { loadMoreIfLast(bijou) }
        #else
        Button { onOpen(route) } label: { BijouRow(bijou: bijou, now: now, badge: badge(for: bijou)) }
            .buttonStyle(.plain)
            .environment(\.mediaBaseURL, accounts.live(for: accountId)?.serverURL)
            .listRowInsets(EdgeInsets(top: Theme.Spacing.s, leading: Theme.Spacing.l,
                                      bottom: Theme.Spacing.s, trailing: Theme.Spacing.l))
            .onAppear { loadMoreIfLast(bijou) }
        #endif
    }

    @ViewBuilder private var emptyState: some View {
        if unsupported {
            EmptyStateView(systemImage: "calendar", title: "Bijoux indisponibles",
                           message: "Le serveur ne gère pas encore les Bijoux.")
        } else if failed {
            ContentUnavailableView {
                Label("Impossible de charger les Bijoux.", systemImage: "exclamationmark.triangle")
            } actions: {
                Button("Réessayer") { Task { await load() } }
            }
        } else if when == .upcoming {
            EmptyStateView(systemImage: "calendar", title: "Aucun Bijou à venir",
                           message: "Touche + pour en organiser un.")
        } else {
            EmptyStateView(systemImage: "calendar", title: "Aucun Bijou passé",
                           message: "Les Bijoux terminés s'afficheront ici.")
        }
    }

    /// Every account's first page. Offline or a failed request: the cached list stays as it is, or « Réessayer »
    /// without one when every server failed.
    private func load() async {
        var unsupportedCount = 0
        var failedCount = 0
        for entry in lives {
            do {
                try await entry.live.loadBijoux(when)
            } catch is CancellationError {
                return
            } catch BijouError.unsupported {
                unsupportedCount += 1
            } catch {
                failedCount += 1
            }
        }
        unsupported = !lives.isEmpty && unsupportedCount == lives.count
        failed = !lives.isEmpty && failedCount + unsupportedCount == lives.count && !unsupported
    }

    /// The last row: the next page of every account that has one. A failed page changes nothing.
    private func loadMoreIfLast(_ bijou: BijouDTO) {
        guard bijou.id == bijoux.last?.id, !loadingMore else { return }
        let more = lives.filter { $0.live.bijouHasMore.contains(when) }.map { $0.live }
        guard !more.isEmpty else { return }
        loadingMore = true
        let when = when
        Task {
            for live in more { _ = try? await live.loadBijoux(when, more: true) }
            loadingMore = false
        }
    }
}

/// A Bijou of one account (multi-server).
struct BijouRoute: Hashable {
    var accountId: String
    var bijouId: String

    /// The Mac's row tag: account and Bijou in one string.
    var tag: String { accountId + "\u{1F}" + bijouId }

    init(accountId: String, bijouId: String) {
        self.accountId = accountId
        self.bijouId = bijouId
    }

    init?(tag: String) {
        let parts = tag.components(separatedBy: "\u{1F}")
        guard parts.count == 2 else { return nil }
        self.init(accountId: parts[0], bijouId: parts[1])
    }
}

/// Every account's cached Bijoux, observed in each database, merged into one agenda.
@MainActor
@Observable
final class UnifiedBijoux {
    private(set) var contents: [String: [BijouDTO]] = [:]
    private(set) var loaded = false
    /// The accounts in their order: equal times keep it.
    private var order: [String] = []
    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var followedWhen: BijouWhen?

    func follow(_ lives: [(account: Account, live: LiveSession)], when: BijouWhen) {
        if followedWhen != when {
            for task in tasks.values { task.cancel() }
            tasks = [:]
            contents = [:]
            loaded = false
            followedWhen = when
        }
        let ids = lives.map { $0.account.id }
        order = ids
        for (id, task) in tasks where !ids.contains(id) {
            task.cancel()
            tasks[id] = nil
            contents[id] = nil
        }
        for entry in lives where tasks[entry.account.id] == nil {
            let id = entry.account.id
            let live = entry.live
            let reader = live.store.reader
            tasks[id] = Task { [weak self] in
                let now = live.now
                let observation = ValueObservation.tracking { db in try Queries.bijoux(db, when: when, now: now()) }
                do {
                    for try await value in observation.values(in: reader) {
                        guard let self else { return }
                        self.contents[id] = value
                        self.loaded = ids.allSatisfy { self.contents[$0] != nil }
                    }
                } catch {}
            }
        }
        if lives.isEmpty { loaded = true }
    }

    /// One agenda: upcoming soonest first, past latest first.
    func merged(when: BijouWhen) -> [BijouDTO] {
        let all = order.flatMap { contents[$0] ?? [] }
        switch when {
        case .upcoming: return all.enumerated().sorted { lhs, rhs in
            lhs.element.startsAt != rhs.element.startsAt ? lhs.element.startsAt < rhs.element.startsAt : lhs.offset < rhs.offset
        }.map(\.element)
        case .past: return all.enumerated().sorted { lhs, rhs in
            lhs.element.startsAt != rhs.element.startsAt ? lhs.element.startsAt > rhs.element.startsAt : lhs.offset < rhs.offset
        }.map(\.element)
        }
    }

    func accountId(of bijouId: String) -> String? {
        order.first { contents[$0]?.contains { $0.id == bijouId } == true }
    }
}

/// A Bijou in the list: its tile with the date pill, its name, « Samedi, 21 h · 8 participent », and my tag.
struct BijouRow: View {
    let bijou: BijouDTO
    var now = Date()
    /// The server's badge, with two accounts or more.
    var badge: ServerBadge? = nil

    var body: some View {
        let past = bijou.isOver(now: now)
        let cancelled = bijou.cancelledAt != nil
        HStack(spacing: Theme.Spacing.m) {
            BijouBanner(banner: bijou.banner, startsAt: bijou.startsAt, height: Theme.Size.bijouThumbnail, seed: bijou.id)
                .frame(width: Theme.Size.bijouThumbnail)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                // On the corner, a little out, so the picture stays visible.
                .overlay(alignment: .topLeading) { BijouDatePill(startsAt: bijou.startsAt).offset(x: -4, y: -4) }
                .serverBadge(badge)
            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                Text(bijou.title)
                    .font(Theme.Typography.listTitle)
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                HStack(spacing: Theme.Spacing.s) {
                    Text(BijouRules.rowLabel(bijou.startsAt, going: bijou.counts.going, now: now))
                        .font(Theme.Typography.listPreview)
                        .foregroundStyle(Theme.Palette.secondaryText)
                        .lineLimit(1)
                    // The tag stays whole; the line gives way.
                    if let tag = BijouRules.tag(myStatus: bijou.myStatus, cancelled: cancelled, past: past) {
                        BijouTag(text: tag, tone: BijouRules.TagTone(myStatus: bijou.myStatus, cancelled: cancelled),
                                 struck: cancelled)
                            .layoutPriority(1)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("bijoux.row.\(bijou.id)")
    }
}

/// « À répondre » (pink), « ✓ J'y vais » (green), « Peut-être », « Annulé » (struck through).
struct BijouTag: View {
    let text: String
    let tone: BijouRules.TagTone
    var struck = false

    var body: some View {
        let color = Theme.Palette.bijouTag(tone)
        Text(text)
            .font(Theme.Typography.bijouTag)
            .lineLimit(1)
            .fixedSize()
            .strikethrough(struck)
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(BijouRules.TagTone.tintOpacity),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

#Preview("Bijoux") {
    NavigationStack {
        BijouxListView(onOpen: { _ in })
    }
    .environment(PreviewData.accounts())
}
