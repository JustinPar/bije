import BijeKit
import SwiftUI

/// « Qui est chaud ? » (spec, « La suggestion »): above the composer, for the proposer only, « 💎 Créer un Bijou ? »
/// then « <titre> · <noms> » (« Justin, Gabou et Rom1 sont chauds »), « Créer » (the form, filled) and ✕.
struct BijouSuggestionBar: View {
    let suggestion: BijouSuggestionDTO
    /// The display names of those who said yes, in the suggestion's order.
    let names: [String]
    let onCreate: () -> Void
    let onDismiss: () -> Void

    private var detail: String {
        let who = BijouRules.namesLine(names, total: max(suggestion.yesUserIds.count, names.count), verb: .isKeen)
        return who.isEmpty ? suggestion.title : "\(suggestion.title) · \(who)"
    }

    var body: some View {
        HStack(spacing: Theme.Spacing.m) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                Text("💎 Créer un Bijou ?")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.primary)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(Theme.Palette.secondaryText)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("bijouSuggestion.text")
            Button(action: onCreate) {
                Text("Créer")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.Palette.onBrand)
                    .padding(.horizontal, Theme.Spacing.l)
                    .frame(minHeight: 34)
                    .background(Theme.Palette.primary, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("bijouSuggestion.create")
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.Palette.secondaryText)
                    .frame(width: Theme.Size.minTapTarget, height: Theme.Size.minTapTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Ignorer")
            .accessibilityIdentifier("bijouSuggestion.dismiss")
        }
        .padding(.leading, Theme.Spacing.m)
        .padding(.trailing, Theme.Spacing.xs)
        .padding(.vertical, Theme.Spacing.s)
        .background(Theme.Palette.bubbleIncoming, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .padding(.horizontal, Theme.Spacing.m)
        .padding(.vertical, Theme.Spacing.xs)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("bijouSuggestion")
    }
}

#Preview("Suggestion") {
    BijouSuggestionBar(suggestion: BijouSuggestionDTO(id: "s", conversationId: "famille", sourceMessageId: "m",
                                                      title: "Bière demain soir", yesUserIds: ["a", "b", "c"],
                                                      createdAt: Date()),
                       names: ["Justin", "Gabou", "Rom1"], onCreate: {}, onDismiss: {})
}
