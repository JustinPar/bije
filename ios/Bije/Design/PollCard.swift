import BijeKit
import SwiftUI

/// What a poll card can do, given by the conversation; nil in previews and in the menu's copy (an inert card).
struct PollActions {
    /// Replaces my answers to the poll `messageId`; false when it failed (the error is shown).
    var vote: @MainActor (_ messageId: String, _ optionIds: [String]) async -> Bool
    var addOption: (_ messageId: String, _ text: String) -> Void
    /// A voter's display name, members who left included (« Compte supprimé » when unknown).
    var name: (_ userId: String) -> String
}

private struct PollActionsKey: EnvironmentKey {
    static let defaultValue: PollActions? = nil
}

extension EnvironmentValues {
    var pollActions: PollActions? {
        get { self[PollActionsKey.self] }
        set { self[PollActionsKey.self] = newValue }
    }
}

/// A poll in its bubble (docs/superpowers/specs/2026-10-17-polls-design.md): one row per answer with its bar
/// and count, my answers checked; touching an answer votes at once (online).
struct PollCard: View {
    let messageId: String
    let poll: PollDTO
    let textColor: Color
    let metaColor: Color
    var isPreview = false

    @Environment(\.pollActions) private var actions
    @State private var adding = false
    @State private var newOption = ""
    @State private var shownVoters: String?
    /// My answers as last touched, shown at once and kept until the stored poll catches up (`onChange`).
    @State private var pendingVotes: [String]?
    /// A vote is on its way: the rows wait for it, since the server replaces all my answers and a second touch
    /// must start from the first one's.
    @State private var voting = false

    private var closed: Bool { PollRules.isClosed(poll) }
    private var results: (winners: [Int], widths: [Double]) {
        PollRules.results(votes: poll.options.map(\.votes), closed: poll.closedAt != nil)
    }
    private var myVotes: [String] { pendingVotes ?? poll.myVotes ?? [] }
    private var canVote: Bool { !closed && !isPreview && actions != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Text(header).font(Theme.Typography.messageMeta).foregroundStyle(metaColor)
            Text(poll.question).font(Theme.Typography.messageBody.bold()).foregroundStyle(textColor)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(Array(poll.options.enumerated()), id: \.element.id) { index, option in
                optionRow(option, index: index)
            }
            .onChange(of: poll.myVotes) { pendingVotes = nil }
            if poll.allowAdd && canVote { addRow }
            Text(footer).font(Theme.Typography.messageMeta).foregroundStyle(metaColor)
        }
        .frame(minWidth: 220, maxWidth: 320, alignment: .leading)
        .accessibilityIdentifier("poll.card")
    }

    private var header: String {
        "📊 Sondage" + (poll.anonymous ? " · anonyme" : "") + (poll.multiple ? " · plusieurs choix" : "")
    }

    private var footer: String {
        var text = PollRules.votersLabel(poll.voterCount)
        if closed {
            text += " · Terminé"
        } else if let closesAt = poll.closesAt {
            text += " · " + PollRules.closesLabel(closesAt)
        }
        return text
    }

    @ViewBuilder private func optionRow(_ option: PollOptionDTO, index: Int) -> some View {
        let chosen = myVotes.contains(option.id)
        let winner = results.winners.contains(index)
        VStack(alignment: .leading, spacing: 2) {
            Button {
                vote(option.id)
            } label: {
                HStack(spacing: Theme.Spacing.s) {
                    Image(systemName: box(chosen: chosen))
                        .foregroundStyle(chosen ? Theme.Palette.accent : metaColor)
                    Text((winner ? "🏆 " : "") + option.text)
                        .fontWeight(winner ? .bold : .regular)
                        .foregroundStyle(textColor)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: Theme.Spacing.s)
                    Text("\(option.votes)").monospacedDigit().foregroundStyle(textColor)
                }
                .font(Theme.Typography.messageBody)
                .padding(.vertical, 6)
                .padding(.horizontal, Theme.Spacing.s)
                .background(alignment: .leading) {
                    GeometryReader { geometry in
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(chosen ? Theme.Palette.accent.opacity(0.3) : textColor.opacity(0.12))
                            .frame(width: geometry.size.width * results.widths[index])
                    }
                }
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(textColor.opacity(0.25)))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canVote || voting)
            .accessibilityLabel("\(option.text), \(option.votes) vote\(option.votes > 1 ? "s" : "")")
            .accessibilityAddTraits(chosen ? .isSelected : [])
            if let voters = option.voters, !voters.isEmpty, let actions {
                Button {
                    shownVoters = shownVoters == option.id ? nil : option.id
                } label: {
                    Text(votersLine(voters, names: actions.name, all: shownVoters == option.id))
                        .font(Theme.Typography.messageMeta)
                        .foregroundStyle(metaColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .buttonStyle(.plain)
                .padding(.leading, Theme.Spacing.l)
                .accessibilityLabel("Votants pour \(option.text)")
            }
        }
    }

    private func vote(_ optionId: String) {
        guard let actions, !voting else { return }
        let votes = PollRules.toggled(myVotes, optionId: optionId, multiple: poll.multiple)
        pendingVotes = votes
        voting = true
        Task { @MainActor in
            // A failure shows the stored answers again.
            if await !actions.vote(messageId, votes) { pendingVotes = nil }
            voting = false
        }
    }

    private func box(chosen: Bool) -> String {
        if poll.multiple { return chosen ? "checkmark.square.fill" : "square" }
        return chosen ? "checkmark.circle.fill" : "circle"
    }

    /// « Léa, Tom » ; past 5 names, « Léa, Tom, Max, Zoé, Ana +3 » until touched.
    private func votersLine(_ voters: [String], names: (String) -> String, all: Bool) -> String {
        let shown = all ? voters : Array(voters.prefix(5))
        let rest = voters.count - shown.count
        return shown.map(names).joined(separator: ", ") + (rest > 0 ? " +\(rest)" : "")
    }

    @ViewBuilder private var addRow: some View {
        if adding {
            HStack(spacing: Theme.Spacing.s) {
                TextField("Nouvelle réponse", text: $newOption)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(add)
                Button("Ajouter", action: add)
                    .disabled(!PollRules.canAdd(newOption, to: poll))
            }
        } else {
            Button("+ Ajouter une réponse") { adding = true }
                .font(Theme.Typography.messageMeta)
                .foregroundStyle(textColor)
                .buttonStyle(.plain)
        }
    }

    private func add() {
        guard PollRules.canAdd(newOption, to: poll) else { return }
        actions?.addOption(messageId, newOption.trimmingCharacters(in: .whitespacesAndNewlines))
        newOption = ""
        adding = false
    }
}

#Preview("Poll") {
    PollCard(messageId: "p1",
             poll: PollDTO(question: "Où dîner samedi ?", allowAdd: true, voterCount: 3,
                           options: [PollOptionDTO(id: "a", text: "Pizza", votes: 2, voters: ["lea", "tom"]),
                                     PollOptionDTO(id: "b", text: "Sushis", votes: 1, voters: ["max"])],
                           myVotes: ["a"]),
             textColor: .primary, metaColor: .secondary)
        .padding()
}
