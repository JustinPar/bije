import BijeKit
import GRDB
import SwiftUI

/// « Réglages » › « Mes rappels » (#285): my pending reminders of the three kinds, soonest first, read from the
/// server each time (never kept on the device). Each row: the text, the conversation and when, who it is for, and a
/// button to cancel it.
struct MyRemindersView: View {
    @Environment(LiveSession.self) private var live
    @State private var reminders: [ReminderDTO]?
    /// Conversation id → its name, read once per load.
    @State private var titles: [String: String] = [:]
    @State private var failed = false
    @State private var error: String?

    var body: some View {
        Group {
            if let reminders {
                if reminders.isEmpty {
                    ContentUnavailableView("Aucun rappel en attente.", systemImage: "alarm")
                } else {
                    List {
                        ForEach(reminders) { reminder in
                            row(reminder)
                        }
                    }
                }
            } else if failed {
                ContentUnavailableView {
                    Label("Impossible de charger tes rappels.", systemImage: "exclamationmark.triangle")
                } actions: {
                    Button("Réessayer") { Task { await load() } }
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle("Mes rappels")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .errorAlert($error)
        .task { if reminders == nil { await load() } }
    }

    private func row(_ reminder: ReminderDTO) -> some View {
        HStack(alignment: .top, spacing: Theme.Spacing.m) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                Text(reminder.text)
                    .lineLimit(3)
                Text("\(titles[reminder.conversationId] ?? "Conversation") · \(DateLabels.due(reminder.dueAt))")
                    .font(.caption)
                    .foregroundStyle(Theme.Palette.secondaryText)
                let kind = SlashCommands.reminderKindLabel(reminder.kind)
                if !kind.isEmpty {
                    Text(kind)
                        .font(.caption)
                        .foregroundStyle(Theme.Palette.secondaryText)
                }
            }
            Spacer(minLength: 0)
            Button(role: .destructive) { delete(reminder) } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Supprimer le rappel")
            .accessibilityIdentifier("reminders.delete")
        }
        .accessibilityElement(children: .contain)
    }

    private func load() async {
        failed = false
        do {
            let loaded = try await live.loadReminders()
            let me = live.me
            var names: [String: String] = [:]
            for id in Set(loaded.map(\.conversationId)) {
                let title = (try? await live.store.reader.read { db in
                    try Queries.conversationDetails(db, conversationId: id, me: me)?.title
                }) ?? nil
                if let title { names[id] = title }
            }
            titles = names
            reminders = loaded
        } catch is CancellationError {
        } catch {
            failed = true
        }
    }

    private func delete(_ reminder: ReminderDTO) {
        Task {
            do {
                try await live.deleteReminder(id: reminder.id)
                reminders?.removeAll { $0.id == reminder.id }
            } catch {
                self.error = UserFacingError.message(for: error)
            }
        }
    }
}
