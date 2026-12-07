import BijeKit
import SwiftUI

/// Small "IA" tag next to the bot's name.
struct BotTag: View {
    var body: some View {
        Text("IA")
            .font(Theme.Typography.tag)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .foregroundStyle(Color.primary)
            .background(Theme.Palette.secondary.opacity(Theme.Palette.tagTintOpacity), in: Capsule())
            .accessibilityLabel("intelligence artificielle")
    }
}

/// Small "Bije" tag next to the system account `bije_app` (#213), which is not an AI.
struct SystemTag: View {
    var body: some View {
        Text("Bije")
            .font(Theme.Typography.tag)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .foregroundStyle(Color.primary)
            .background(Theme.Palette.secondary.opacity(Theme.Palette.tagTintOpacity), in: Capsule())
            .accessibilityLabel("application Bije")
    }
}

/// « Nouveau » next to a public group that became public since my last visit of the list.
struct NewTag: View {
    var body: some View {
        Text("Nouveau")
            .font(Theme.Typography.tag)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .foregroundStyle(Color.primary)
            .background(Theme.Palette.secondary.opacity(Theme.Palette.tagTintOpacity), in: Capsule())
            .fixedSize()
            .accessibilityLabel("nouveau")
    }
}

/// Something new behind a toolbar button (« Groupes publics »): a red dot, ringed with the bar's colour so it
/// reads over the icon. No number: an invitation, not a count. The button's label says it.
struct NewDot: View {
    var body: some View {
        Circle()
            .fill(Theme.Palette.newDot)
            .frame(width: 9, height: 9)
            .padding(2)
            .background(Theme.Palette.barBackground, in: Circle())
            .accessibilityHidden(true)
    }
}

/// Unread count, primary blue capsule.
struct UnreadBadge: View {
    let count: Int64

    var body: some View {
        Text(count > 99 ? "99+" : "\(count)")
            .font(Theme.Typography.badge)
            .foregroundStyle(Theme.Palette.onBrand)
            .padding(.horizontal, 7)
            .frame(minWidth: 22, minHeight: 22)
            .background(Theme.Palette.primary, in: Capsule())
            .accessibilityLabel(count == 1 ? "1 non lu" : "\(count) non lus")
    }
}

/// A conversation marked « non lu » with nothing to read: a dot in place of the count.
struct UnreadDot: View {
    var body: some View {
        Circle()
            .fill(Theme.Palette.primary)
            .frame(width: 14, height: 14)
            .frame(minWidth: 22, minHeight: 22)
            .accessibilityLabel("marquée comme non lue")
    }
}

/// « Déjà enregistrée » (spec 2026-10-20-media-links-files-design.md): a small white download arrow in a dark
/// translucent disc, top right of a photo saved on this device (bubble, « Médias »), at the end of a file's row.
struct SavedBadge: View {
    var label = SavePhotos.savedPhotoLabel

    var body: some View {
        Image(systemName: "arrow.down")
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 20, height: 20)
            .background(.black.opacity(0.55), in: Circle())
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityIdentifier("savedBadge")
    }
}

#Preview("Badges") {
    HStack {
        Text("ia")
        BotTag()
        SystemTag()
        UnreadBadge(count: 3)
        UnreadBadge(count: 128)
        UnreadDot()
        SavedBadge()
        NewTag()
        Image(systemName: "person.3").overlay(alignment: .topTrailing) { NewDot().offset(x: 6, y: -4) }
    }
    .padding()
}

/// A member's title in a group (#261), next to the name in a bubble header: same look as « IA ».
struct TitleTag: View {
    let title: String

    var body: some View {
        Text(title)
            .font(Theme.Typography.tag)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .foregroundStyle(Color.primary)
            .background(Theme.Palette.secondary.opacity(Theme.Palette.tagTintOpacity), in: Capsule())
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The name over the first bubble of a run in a group (#261): the nickname in the member's colour, `@real name` in
/// grey, then the title and the « IA » or « Bije » tag. Too long for one line, it wraps: never cut.
struct AuthorHeader: View {
    let name: MemberName
    let color: Color
    var isBot = false
    var isSystem = false

    var body: some View {
        WrapLayout(spacing: Theme.Spacing.xs, lineSpacing: 2) {
            Text(names).font(Theme.Typography.author)
                .fixedSize(horizontal: false, vertical: true)
            if let title = name.title { TitleTag(title: title) }
            if isBot { BotTag() } else if isSystem { SystemTag() }
        }
        .accessibilityElement(children: .combine)
    }

    /// One text, so a long nickname and its `@real name` wrap word by word.
    private var names: AttributedString {
        var primary = AttributedString(name.primary)
        primary.foregroundColor = color
        guard let real = name.real else { return primary }
        var rest = AttributedString(" " + real)
        rest.foregroundColor = Theme.Palette.secondaryText
        rest.font = Theme.Typography.authorReal
        return primary + rest
    }
}

/// Lays its views out left to right, starting a new line when the next one does not fit; a view wider than the
/// line gets the line's width (a text wraps). Each line's views are centred vertically.
struct WrapLayout: Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (index, frame) in arrange(width: bounds.width, subviews: subviews).frames.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                                  proposal: ProposedViewSize(frame.size))
        }
    }

    private func arrange(width: CGFloat?, subviews: Subviews) -> (size: CGSize, frames: [CGRect]) {
        let limit = width ?? .infinity
        var frames: [CGRect] = []
        var lines: [(range: Range<Int>, height: CGFloat)] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineStart = 0
        var lineHeight: CGFloat = 0
        var usedWidth: CGFloat = 0
        for (index, subview) in subviews.enumerated() {
            var size = subview.sizeThatFits(.unspecified)
            if size.width > limit { size = subview.sizeThatFits(ProposedViewSize(width: limit, height: nil)) }
            if x > 0 && x + size.width > limit {
                lines.append((lineStart..<index, lineHeight))
                y += lineHeight + lineSpacing
                x = 0
                lineStart = index
                lineHeight = 0
            }
            frames.append(CGRect(x: x, y: y, width: min(size.width, limit), height: size.height))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
            usedWidth = max(usedWidth, min(x - spacing, limit))
        }
        lines.append((lineStart..<subviews.count, lineHeight))
        for line in lines {
            for index in line.range { frames[index].origin.y += (line.height - frames[index].height) / 2 }
        }
        return (CGSize(width: usedWidth, height: y + lineHeight), frames)
    }
}
