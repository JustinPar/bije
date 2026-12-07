import BijeKit
import SwiftUI

/// « Participer » until I answer: one tap is « Je participe », and a small ▾ beside it (« Autres réponses ») offers
/// « Peut-être » or « Non » without joining. Then « ✓ Je participe ▾ », « Peut-être ▾ » or « Non ▾ »: a menu of the
/// answers (« Non » left out for the owner). An organizer who is not the owner confirms « Non » (the role goes with it). No
/// Agenda Bije offer follows « Je participe » (#253). Disabled while the answer is sent (a double tap sends one). The
/// detail page and the card (`compact`) share it.
struct BijouResponseButton: View {
    let bijou: BijouDTO
    var compact = false
    /// The organizer's row on the page: the page's height, a smaller font, sharing the line with two buttons.
    var narrow = false
    @Environment(LiveSession.self) private var live
    @State private var sending = false
    @State private var confirmDecline = false
    @State private var error: String?

    var body: some View {
        let status = bijou.myStatus
        Group {
            if status == nil || status == .invited {
                HStack(spacing: 2) {
                    Button { choose(.going) } label: { label(status) }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("bijou.response")
                    menu(status) {
                        Image(systemName: "chevron.down")
                            .font((compact ? Font.footnote : Font.subheadline).weight(.bold))
                            .foregroundStyle(Theme.Palette.onBrand)
                            .frame(width: compact ? 34 : 40, height: compact ? 34 : Theme.Size.minTapTarget)
                            .background(Theme.Palette.primary,
                                        in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                    }
                    .accessibilityLabel("Autres réponses")
                    .accessibilityIdentifier("bijou.response.more")
                }
            } else {
                menu(status) { label(status) }
                    .accessibilityIdentifier("bijou.response")
            }
        }
        .disabled(sending)
        .confirmationDialog("Tu ne seras plus organisateur de ce Bijou.", isPresented: $confirmDecline,
                            titleVisibility: .visible) {
            Button("Répondre Non", role: .destructive) { send(.declined) }
            Button("Annuler", role: .cancel) {}
        }
        .errorAlert($error)
    }

    /// The answers, mine checked.
    private func menu<Label: View>(_ status: BijouStatus?, @ViewBuilder label: () -> Label) -> some View {
        Menu {
            ForEach(BijouRules.responseChoices(bijou, me: live.me), id: \.self) { choice in
                Button {
                    choose(choice)
                } label: {
                    if choice == status {
                        SwiftUI.Label(BijouRules.choiceLabel(choice), systemImage: "checkmark")
                    } else {
                        Text(BijouRules.choiceLabel(choice))
                    }
                }
            }
        } label: {
            label()
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        #if os(macOS)
        .menuIndicator(.hidden)
        #endif
    }

    private func label(_ status: BijouStatus?) -> some View {
        let unanswered = status == nil || status == .invited
        let tone = Self.tone(status)
        return HStack(spacing: Theme.Spacing.xs) {
            if sending { ProgressView().controlSize(.small) }
            Text(BijouRules.responseButton(status))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .font(compact || narrow ? .subheadline.weight(.semibold) : .body.weight(.semibold))
        .foregroundStyle(unanswered ? Theme.Palette.onBrand : tone)
        .frame(maxWidth: .infinity, minHeight: compact ? 34 : Theme.Size.minTapTarget)
        .padding(.horizontal, narrow || compact ? Theme.Spacing.s : Theme.Spacing.m)
        .background(unanswered ? AnyShapeStyle(Theme.Palette.primary) : AnyShapeStyle(tone.opacity(BijouRules.TagTone.tintOpacity)),
                    in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }

    /// Green once I go, grey for « Peut-être » and « Non » (the list tags' colours).
    private static func tone(_ status: BijouStatus?) -> Color {
        Theme.Palette.bijouTag(status == .going ? .going : .neutral)
    }

    private func choose(_ choice: BijouStatus) {
        guard choice != bijou.myStatus else { return }
        if choice == .declined, BijouRules.declineNeedsConfirmation(bijou, me: live.me) {
            confirmDecline = true
        } else {
            send(choice)
        }
    }

    private func send(_ status: BijouStatus) {
        guard !sending else { return }
        sending = true
        Task {
            defer { sending = false }
            do {
                try await live.respond(bijou, status)
            } catch BijouError.unavailable {
                // The page closes itself with its own message (`LiveSession.bijouUnavailable`); a card says it here.
                if compact { self.error = UserFacingError.message(for: BijouError.unavailable) }
            } catch {
                self.error = UserFacingError.message(for: error)
            }
        }
    }
}
