import BijeKit
import SwiftUI

/// The Agenda Bije: my secret calendar address, where the Bijoux I go to show up by themselves. The screen under
/// « Réglages » › « Agenda Bije » (it loads the address, « Changer de lien »). No sheet offers it after « Je participe »
/// any more (#253): the Bijou only offers to add itself to the calendar.
struct CalendarFeedView: View {
    @Environment(LiveSession.self) private var live
    @Environment(\.openURL) private var openURL
    @State private var feed: CalendarFeedDTO?
    @State private var failed = false
    @State private var copied = false
    @State private var confirmReset = false
    @State private var resetting = false
    @State private var error: String?

    static let help = "Tes Bijoux où tu participes apparaissent tout seuls dans ton agenda."
    static let googleHelp = "Dans Google Agenda sur ordinateur : Autres agendas › + › À partir de l'URL, puis colle le lien."

    var body: some View {
        settings
    }

    // MARK: Settings

    private var settings: some View {
        Group {
            if let feed {
                Form {
                    Section {
                        Label {
                            Text(Self.help)
                        } icon: {
                            Image(systemName: "calendar.badge.checkmark").foregroundStyle(Theme.Palette.accent)
                        }
                    }
                    Section {
                        buttons(feed)
                    } footer: {
                        Text(Self.googleHelp).foregroundStyle(Theme.Palette.secondaryText)
                    }
                    Section {
                        Button("Changer de lien", role: .destructive) { confirmReset = true }
                            .disabled(resetting)
                            .accessibilityIdentifier("calendarFeed.reset")
                    }
                }
            } else if failed {
                ContentUnavailableView {
                    Label("Impossible de charger ton agenda.", systemImage: "exclamationmark.triangle")
                } actions: {
                    Button("Réessayer") { Task { await load() } }
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle("Agenda Bije")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .confirmationDialog("L'ancien lien cessera de fonctionner. Il faudra te réabonner.", isPresented: $confirmReset,
                            titleVisibility: .visible) {
            Button("Changer de lien", role: .destructive) { reset() }
            Button("Annuler", role: .cancel) {}
        }
        .errorAlert($error)
        .task { if feed == nil { await load() } }
    }

    private func load() async {
        failed = false
        do {
            feed = try await live.loadCalendarFeed()
        } catch is CancellationError {
        } catch {
            failed = true
        }
    }

    private func reset() {
        resetting = true
        run(reportingTo: $error) {
            defer { resetting = false }
            feed = try await live.resetCalendarFeed()
            copied = false
        }
    }

    // MARK: Buttons

    @ViewBuilder private func buttons(_ feed: CalendarFeedDTO) -> some View {
        Button {
            openURL(BijouRules.googleSubscribeURL(webcal: feed.url))
        } label: {
            Label("Ajouter à Google Agenda", systemImage: "globe")
        }
        .accessibilityIdentifier("calendarFeed.google")
        if let webcal = URL(string: feed.url) {
            Button {
                openURL(webcal)
            } label: {
                Label("Ajouter à Calendrier", systemImage: "calendar")
            }
            .accessibilityIdentifier("calendarFeed.apple")
        }
        Button {
            Pasteboard.copy(feed.httpsUrl)
            copied = true
        } label: {
            Label(copied ? "Lien copié" : "Copier le lien", systemImage: copied ? "checkmark" : "doc.on.doc")
        }
        .accessibilityIdentifier("calendarFeed.copy")
    }
}

#Preview("Agenda Bije") {
    NavigationStack { CalendarFeedView() }
        .environment(PreviewData.session())
}
