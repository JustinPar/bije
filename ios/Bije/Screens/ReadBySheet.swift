import BijeKit
import SwiftUI

/// « Qui a lu » (spec 2026-10-14-read-by-design.md): who of a message's audience read it, then who has
/// not yet, avatar and name each. Opened by swiping a bubble left or from the message's menu. Live: a
/// read arriving moves its person to « Lu ». Closes itself once the message is gone or deleted.
struct ReadBySheet: View {
    /// nil: the message is gone (deleted, or left the store).
    let readBy: ReadBy?
    let me: String

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let readBy {
                    if readBy.audienceCount == 0 {
                        Text("Personne d'autre n'était dans la conversation quand ce message a été envoyé.")
                            .foregroundStyle(Theme.Palette.secondaryText)
                    }
                    section("Lu", readBy.read, identifier: "readBy.read")
                    section("Pas encore lu", readBy.unread, identifier: "readBy.unread")
                }
            }
            .navigationTitle("Qui a lu")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onChange(of: readBy == nil) { _, gone in if gone { dismiss() } }
    }

    @ViewBuilder private func section(_ title: String, _ rows: [MemberRow], identifier: String) -> some View {
        if !rows.isEmpty {
            Section {
                ForEach(rows) { row in
                    let name = row.id == me ? "Toi" : (row.user == nil ? "Quelqu'un" : row.name.text)
                    HStack(spacing: Theme.Spacing.m) {
                        AvatarView(user: row.user, size: 36)
                        Text(name).font(.body)
                    }
                    .frame(minHeight: Theme.Size.minTapTarget)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(name)
                    .accessibilityIdentifier(identifier)
                }
            } header: {
                Text("\(title) (\(rows.count))")
            }
        }
    }
}

#Preview("Qui a lu") {
    let rows = try! PreviewData.store().reader.read { db in
        try Queries.conversationDetails(db, conversationId: "famille", me: PreviewData.me)
    }?.members ?? []
    let message = MessageRecord(PreviewData.messages[1])
    ReadBySheet(readBy: ReadBy.of(message, members: rows, me: PreviewData.me), me: PreviewData.me)
}
