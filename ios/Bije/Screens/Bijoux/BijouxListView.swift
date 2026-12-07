import BijeKit
import GRDB
import SwiftUI

/// The Bijoux tab (iPhone) and the Mac's Bijoux sidebar: « À venir » under their headings, soonest first, or
/// « Passés », latest first. The cached list shows at once; the server's first page then replaces it, and the last
/// row asks for the next page.
struct BijouxListView: View {
    /// Opens a Bijou (a row, or the one just created with « + »).
    var onOpen: (String) -> Void
    /// The Mac's sidebar: the Bijou open in the second column, highlighted.
    var selectedId: String? = nil
    @Environment(LiveSession.self) private var live
    @State private var when: BijouWhen = .upcoming
    @State private var bijoux: [BijouDTO] = []
    @State private var loaded = false
    /// `GET /bijoux` answered 404: a server older than the Bijoux.
    @State private var unsupported = false
    /// The first page failed (server error, offline) while nothing is cached: « Réessayer » rather than an empty list.
    @State private var failed = false
    @State private var loadingMore = false
    @State private var creating = false

    var body: some View {
        list
            .listStyle(.plain)
            // The headings' rows are as tall as their text.
            .environment(\.defaultMinListRowHeight, 0)
            .animation(.default, value: live.connectivity.isOffline)
            .overlay {
                if loaded && bijoux.isEmpty { emptyState }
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
            .task(id: when) {
                let when = when
                let now = live.now
                let observation = ValueObservation.tracking { db in try Queries.bijoux(db, when: when, now: now()) }
                do {
                    for try await value in observation.values(in: live.store.reader) {
                        bijoux = value
                        loaded = true
                    }
                } catch {}
            }
            .task(id: when) { await load() }
            .sheet(isPresented: $creating) {
                BijouComposerSheet(mode: .create(origin: nil, suggestion: nil)) { onOpen($0.id) }
                    .macSheet(width: 480, height: 720)
            }
    }

    @ViewBuilder private var list: some View {
        #if os(macOS)
        List(selection: Binding(get: { selectedId }, set: { id in if let id { onOpen(id) } })) { rows }
        #else
        List { rows }
        #endif
    }

    @ViewBuilder private var rows: some View {
        if live.connectivity.isOffline {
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
            ForEach(BijouRules.listSections(bijoux, now: live.now())) { section in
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
        #if os(macOS)
        BijouRow(bijou: bijou, now: live.now())
            .tag(bijou.id)
            .onAppear { loadMoreIfLast(bijou) }
        #else
        Button { onOpen(bijou.id) } label: { BijouRow(bijou: bijou, now: live.now()) }
            .buttonStyle(.plain)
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

    /// The first page. Offline or a failed request: the cached list stays as it is, or « Réessayer » without one.
    private func load() async {
        do {
            try await live.loadBijoux(when)
            unsupported = false
            failed = false
        } catch is CancellationError {
            return
        } catch BijouError.unsupported {
            unsupported = true
        } catch {
            failed = true
        }
    }

    /// A failed next page changes nothing: the rows shown stay, and the last one asks again when it reappears.
    private func loadMoreIfLast(_ bijou: BijouDTO) {
        guard bijou.id == bijoux.last?.id, live.bijouHasMore.contains(when), !loadingMore else { return }
        loadingMore = true
        let when = when
        Task {
            _ = try? await live.loadBijoux(when, more: true)
            loadingMore = false
        }
    }
}

/// A Bijou in the list: its tile with the date pill, its name, « Samedi, 21 h · 8 participent », and my tag.
struct BijouRow: View {
    let bijou: BijouDTO
    var now = Date()

    var body: some View {
        let past = bijou.isOver(now: now)
        let cancelled = bijou.cancelledAt != nil
        HStack(spacing: Theme.Spacing.m) {
            BijouBanner(banner: bijou.banner, startsAt: bijou.startsAt, height: Theme.Size.bijouThumbnail, seed: bijou.id)
                .frame(width: Theme.Size.bijouThumbnail)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                // On the corner, a little out, so the picture stays visible.
                .overlay(alignment: .topLeading) { BijouDatePill(startsAt: bijou.startsAt).offset(x: -4, y: -4) }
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
    .environment(PreviewData.session())
}
