import BijeKit
import SwiftUI

/// « Mes stats »: my reaction numbers over a period. Read-only: nothing here opens another screen.
struct MyStatsView: View {
    @Environment(LiveSession.self) private var live
    @State private var period: StatsPeriod = .week
    @State private var stats: MyStatsResponse?
    @State private var users: [String: UserRecord] = [:]
    @State private var titles: [String: String] = [:]
    @State private var failure: String?

    var body: some View {
        container
            .navigationTitle("Mes stats")
            .inlineNavigationTitle()
            .task(id: period) { await load() }
    }

    /// A grouped form on the Mac, like the settings it opens from; the iPhone's list.
    @ViewBuilder private var container: some View {
        #if os(macOS)
        Form { rows }.formStyle(.grouped)
        #else
        List { rows }
        #endif
    }

    @ViewBuilder private var rows: some View {
        Section {
            Picker("Période", selection: $period) {
                Text("7 jours").tag(StatsPeriod.week)
                Text("Ce mois-ci").tag(StatsPeriod.month)
                Text("Depuis le début").tag(StatsPeriod.all)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("myStats.period")
            .listRowBackground(Color.clear)
        }
        if let failure {
            Text(failure).foregroundStyle(.secondary)
        } else if let stats {
            content(stats)
        } else {
            ProgressView().frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder private func content(_ stats: MyStatsResponse) -> some View {
        if stats.received == 0 && stats.given == 0 {
            Text("Pas encore de réactions sur cette période.").foregroundStyle(.secondary)
                .accessibilityIdentifier("myStats.empty")
        }
        Section {
            count("Reçues", stats.received, previous: stats.receivedPrevious, id: "myStats.received")
            count("Données", stats.given, previous: stats.givenPrevious, id: "myStats.given")
        }
        if let star = stats.starMessage {
            Section("Ton message star") {
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    Text(ReactionStats.starText(kind: star.kind, body: star.body)).lineLimit(4)
                    Text("\(titles[star.conversationId] ?? "Conversation") · \(star.count) réaction\(star.count > 1 ? "s" : "")")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        if !stats.fans.isEmpty { people("Tes fans", stats.fans) }
        if !stats.favorites.isEmpty { people("Tes coups de cœur", stats.favorites) }
        if stats.topReceivedEmoji != nil || stats.topGivenEmoji != nil {
            Section("Emojis") {
                if let emoji = stats.topReceivedEmoji { LabeledContent("Le plus reçu", value: emoji) }
                if let emoji = stats.topGivenEmoji { LabeledContent("Le plus donné", value: emoji) }
            }
        }
        if !stats.crowns.isEmpty {
            Section("Tes couronnes 👑") {
                ForEach(stats.crowns, id: \.self) { Text(titles[$0] ?? "Groupe") }
            }
        }
    }

    private func count(_ title: String, _ value: Int, previous: Int?, id: String) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
            HStack {
                Text(title)
                Spacer()
                Text("\(value)").font(.title3.weight(.semibold)).monospacedDigit().accessibilityIdentifier(id)
            }
            if let evolution = ReactionStats.evolution(current: value, previous: previous) {
                Text(evolution).font(.caption)
                    .foregroundStyle(previous.map { value >= $0 } ?? true ? Color.green : Color.red)
            }
        }
    }

    private func people(_ title: String, _ list: [PersonCount]) -> some View {
        Section(title) {
            ForEach(list) { person in
                let user = users[person.userId]
                HStack(spacing: Theme.Spacing.m) {
                    AvatarView(user: user, size: 28)
                    Text(ReactionStats.displayName(user))
                    Spacer()
                    Text("\(person.count)").monospacedDigit().foregroundStyle(.secondary)
                }
            }
        }
    }

    private func load() async {
        failure = nil
        stats = nil
        do {
            let result: MyStatsResponse
            #if DEBUG
            if UITestHooks.usesFixtures {
                guard UITestHooks.statsFixtures else { throw URLError(.notConnectedToInternet) }
                result = UITestHooks.myStatsFixture(period)
            } else {
                result = try await live.myStats(period: period)
            }
            #else
            result = try await live.myStats(period: period)
            #endif
            let (people, names) = await resolveNames(result)
            // A newer period replaced this task: never overwrite its state.
            guard !Task.isCancelled else { return }
            users = people
            titles = names
            stats = result
        } catch is CancellationError {
            return
        } catch let error as URLError where error.code == .cancelled {
            return
        } catch FeatureUnavailable.stats {
            guard !Task.isCancelled else { return }
            failure = "Ton serveur ne propose pas encore les stats."
        } catch {
            guard !Task.isCancelled else { return }
            failure = "Stats indisponibles hors ligne."
        }
    }

    /// Names of the people and conversations, from the local base.
    private func resolveNames(_ stats: MyStatsResponse) async -> ([String: UserRecord], [String: String]) {
        let userIds = (stats.fans + stats.favorites).map(\.userId)
        let conversationIds = stats.crowns + (stats.starMessage.map { [$0.conversationId] } ?? [])
        let me = live.me
        let loaded: ([UserRecord], [String: String])? = try? await live.store.reader.read { db in
            let people = try UserRecord.fetchAll(db, keys: userIds)
            var names: [String: String] = [:]
            for id in conversationIds {
                names[id] = try Queries.conversationDetails(db, conversationId: id, me: me)?.title
            }
            return (people, names)
        }
        let (people, names) = loaded ?? ([], [:])
        return (Dictionary(uniqueKeysWithValues: people.map { ($0.id, $0) }), names)
    }
}
