import BijeKit
import SwiftUI

/// What a poll card can do, given by the conversation; nil in previews (an inert card).
struct PollActions {
    let me: String
    /// Replaces my answers to the poll `messageId`; false when it failed (the error is shown).
    var vote: @MainActor (_ messageId: String, _ optionIds: [String]) async -> Bool
    /// Opens « Ajouter une réponse ».
    var addOption: (_ messageId: String) -> Void
    /// Opens « Votes »: who chose what.
    var showVotes: (_ messageId: String) -> Void
    /// A voter, members who left included.
    var user: (_ userId: String) -> UserRecord?
    /// Their name in this conversation (« Compte supprimé » when unknown).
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

/// A poll in its bubble (docs/superpowers/specs/2026-10-17-polls-design.md): one row per answer, filled up to its
/// share, my answers checked, with the voters' faces and the count. Touching a row votes at once (online).
struct PollCard: View {
    let messageId: String
    let poll: PollDTO
    let onOutgoing: Bool
    /// Text colour of a custom bubble style: every other colour follows it.
    var customColor: Color? = nil
    /// The message menu's actions, for VoiceOver on the question.
    var menuActions: [MessageMenuAction] = []
    var isPreview = false

    @Environment(\.pollActions) private var actions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var voting = PollVoting()

    private static let maxFaces = 3
    #if os(iOS)
    private static let rowHeight = Theme.Size.minTapTarget
    private static let faceSize: CGFloat = 20
    #else
    private static let rowHeight: CGFloat = 32
    private static let faceSize: CGFloat = 18
    #endif

    /// The stored poll with my last touches.
    private var shown: PollDTO { voting.shown(poll, me: actions?.me ?? "") }
    private var closed: Bool { PollRules.isClosed(poll) }
    private var canVote: Bool { !closed && !isPreview && actions != nil }

    // MARK: Colours

    private var textColor: Color { customColor ?? (onOutgoing ? Theme.Palette.onBrand : Color.primary) }
    private var metaColor: Color { customColor ?? (onOutgoing ? Theme.Palette.onBrand : Theme.Palette.incomingMeta) }
    /// My answers and the buttons. The accent is the outgoing bubble's own blue in light mode: white there.
    private var tint: Color { customColor ?? (onOutgoing ? Theme.Palette.onBrand : Theme.Palette.accent) }
    /// The rows' surface, as a link card's: darker on my bubble, raised on others', a tint of a custom style.
    private var surface: Color {
        if let customColor { return customColor.opacity(0.12) }
        return onOutgoing ? Color.black.opacity(0.16) : Theme.Palette.cardOnIncoming
    }
    /// Text stays AA over these fills on every surface above.
    private func fill(chosen: Bool) -> Color { chosen ? tint.opacity(0.16) : textColor.opacity(0.08) }

    // MARK: Body

    var body: some View {
        let shown = self.shown
        let results = PollRules.results(votes: shown.options.map(\.votes), closed: shown.closedAt != nil)
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                Label(header, systemImage: "chart.bar.fill")
                    .font(.caption)
                    .foregroundStyle(metaColor)
                    .accessibilityLabel(header)
                Text(shown.question)
                    .font(.headline)
                    .foregroundStyle(textColor)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityActions {
                        if !isPreview { ForEach(menuActions) { action in Button(action.title, action: action.perform) } }
                    }
            }
            VStack(spacing: Theme.Spacing.xs + Theme.Spacing.xxs) {
                ForEach(Array(shown.options.enumerated()), id: \.element.id) { index, option in
                    optionRow(option, chosen: shown.myVotes?.contains(option.id) == true, multiple: shown.multiple,
                              winner: results.winners.contains(index), width: results.widths[index])
                        .accessibilityIdentifier("poll.option.\(index)")
                }
                if shown.allowAdd && !closed && shown.options.count < PollRules.maxTotalOptions { addRow }
            }
            footer(shown)
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.3), value: shown)
        .frame(minWidth: 220, maxWidth: 320, alignment: .leading)
        // The whole poll, not my answers alone: another change must not leave my last touch on screen.
        .onChange(of: poll) { _, stored in voting.stored(stored.myVotes) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("poll.card")
    }

    private var header: String {
        "Sondage" + (poll.anonymous ? " · anonyme" : "") + (poll.multiple ? " · plusieurs choix" : "")
    }

    private func optionRow(_ option: PollOptionDTO, chosen: Bool, multiple: Bool, winner: Bool, width: Double) -> some View {
        Button {
            vote(option.id)
        } label: {
            HStack(spacing: Theme.Spacing.s) {
                Image(systemName: box(chosen: chosen, multiple: multiple))
                    .font(.title3)
                    .foregroundStyle(chosen ? tint : metaColor)
                    .contentTransition(.symbolEffect(.replace))
                Text(option.text)
                    .fontWeight(winner ? .semibold : .regular)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if winner { Image(systemName: "trophy.fill").font(.footnote).foregroundStyle(tint) }
                if let voters = option.voters, !voters.isEmpty, actions != nil { faces(voters) }
                Text("\(option.votes)")
                    .monospacedDigit()
                    .fontWeight(winner ? .semibold : .regular)
                    .contentTransition(.numericText(value: Double(option.votes)))
            }
            .font(Theme.Typography.messageBody)
            .foregroundStyle(textColor)
            .padding(.vertical, Theme.Spacing.xs)
            .padding(.horizontal, Theme.Spacing.s + Theme.Spacing.xxs)
            .frame(minHeight: Self.rowHeight)
            .background(alignment: .leading) {
                GeometryReader { geometry in
                    fill(chosen: chosen).frame(width: geometry.size.width * width)
                }
            }
            .background(surface)
        }
        .buttonStyle(PollRowStyle(highlight: textColor))
        .disabled(!canVote)
        .accessibilityLabel(option.text)
        .accessibilityValue(spokenVotes(option, winner: winner))
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    /// The first voters, overlapping; all of them in « Votes ».
    private func faces(_ voters: [String]) -> some View {
        HStack(spacing: -Theme.Spacing.xs - Theme.Spacing.xxs) {
            ForEach(voters.prefix(Self.maxFaces), id: \.self) { id in
                AvatarView(user: actions?.user(id), size: Self.faceSize)
                    .padding(1.5)
                    // Opaque: initials sit on a translucent tint, unreadable on a coloured bubble.
                    .background(Circle().fill(Theme.Palette.screen))
                    .foregroundStyle(Color.primary)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .accessibilityHidden(true)
    }

    private var addRow: some View {
        Button {
            actions?.addOption(messageId)
        } label: {
            HStack(spacing: Theme.Spacing.s) {
                Image(systemName: "plus.circle").font(.title3)
                Text("Ajouter une réponse").frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(Theme.Typography.messageBody)
            .foregroundStyle(tint)
            .padding(.vertical, Theme.Spacing.xs)
            .padding(.horizontal, Theme.Spacing.s + Theme.Spacing.xxs)
            .frame(minHeight: Self.rowHeight)
        }
        .buttonStyle(PollRowStyle(highlight: textColor))
        .disabled(!canVote)
        .accessibilityIdentifier("poll.add")
    }

    /// « 12 votants › », opening « Votes » in a poll that is not anonymous, then when it ends.
    private func footer(_ shown: PollDTO) -> some View {
        HStack(spacing: Theme.Spacing.xs) {
            if shown.voterCount > 0, !shown.anonymous {
                Button {
                    actions?.showVotes(messageId)
                } label: {
                    HStack(spacing: Theme.Spacing.xxs) {
                        Text(PollRules.votersLabel(shown.voterCount))
                        Image(systemName: "chevron.right").imageScale(.small)
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(tint)
                    .padding(.vertical, Theme.Spacing.xs)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .linkCursor()
                .disabled(isPreview || actions == nil)
                .accessibilityHint("Voir qui a voté quoi")
                .accessibilityIdentifier("poll.votes")
            } else {
                Text(PollRules.votersLabel(shown.voterCount))
            }
            if closed {
                Text("· Terminé")
            } else if let closesAt = shown.closesAt {
                Text("· " + PollRules.closesLabel(closesAt))
            }
        }
        .font(.caption)
        .foregroundStyle(metaColor)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    // MARK: Votes

    private func vote(_ optionId: String) {
        guard let actions else { return }
        Haptics.vote()
        // Nil: a request is on its way, the loop below sends this touch after it.
        guard let first = voting.touched(optionId, in: poll) else { return }
        Task { @MainActor in
            var next: [String]? = first
            while let votes = next {
                let ok = await actions.vote(messageId, votes)
                next = voting.finished(ok: ok)
            }
        }
    }

    private func box(chosen: Bool, multiple: Bool) -> String {
        if multiple { return chosen ? "checkmark.square.fill" : "square" }
        return chosen ? "checkmark.circle.fill" : "circle"
    }

    /// « 2 votes, Léa, Tom, gagnant ».
    private func spokenVotes(_ option: PollOptionDTO, winner: Bool) -> String {
        var parts = [PollRules.votesLabel(option.votes)]
        if let actions { parts += (option.voters ?? []).map { $0 == actions.me ? "toi" : actions.name($0) } }
        if winner { parts.append("gagnant") }
        return parts.joined(separator: ", ")
    }
}

/// A row that lights up under the finger, and under the pointer on the Mac. Never dimmed when it takes no touch: a
/// closed poll stays readable.
private struct PollRowStyle: ButtonStyle {
    let highlight: Color

    func makeBody(configuration: Configuration) -> some View {
        Row(configuration: configuration, highlight: highlight)
    }

    private struct Row: View {
        let configuration: ButtonStyleConfiguration
        let highlight: Color
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovered = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
            configuration.label
                .overlay(highlight.opacity(!isEnabled ? 0 : configuration.isPressed ? 0.12 : isHovered ? 0.06 : 0))
                .clipShape(shape)
                .contentShape(shape)
                #if os(macOS)
                .onHover { isHovered = $0 }
                #endif
        }
    }
}

#Preview("Poll") {
    let poll = PollDTO(question: "Où dîner samedi ?", allowAdd: true, voterCount: 3,
                       options: [PollOptionDTO(id: "a", text: "Pizza", votes: 2, voters: ["lea", "tom"]),
                                 PollOptionDTO(id: "b", text: "Sushis", votes: 1, voters: ["max"])],
                       myVotes: ["a"])
    VStack(spacing: 16) {
        PollCard(messageId: "p1", poll: poll, onOutgoing: false)
            .padding(12).background(Theme.Palette.bubbleIncoming, in: RoundedRectangle(cornerRadius: 18))
        PollCard(messageId: "p2", poll: poll, onOutgoing: true)
            .padding(12).background(Theme.Palette.bubbleOutgoing, in: RoundedRectangle(cornerRadius: 18))
    }
    .padding()
}
