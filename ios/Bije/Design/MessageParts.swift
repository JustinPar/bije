import BijeKit
import SwiftUI

/// Delivery state of my own bubbles: clock (pending), red exclamation with retry (failed),
/// check (sent), filled check (read by everyone), "Lu par n" (read by some in a group).
/// The bubble combines its children for VoiceOver and carries `bubble-<status>` as identifier.
struct DeliveryStateView: View {
    let status: DeliveryStatus
    var receipt: ReadReceipt?
    var onRetry: () -> Void = {}

    var body: some View {
        switch status {
        case .pending:
            Image(systemName: "clock").accessibilityLabel("En cours d'envoi")
        case .sent:
            if let receipt, receipt.readByAll {
                Image(systemName: "checkmark.circle.fill").accessibilityLabel("Lu")
            } else if let receipt, receipt.readers > 0 {
                Text("Lu par \(receipt.readers)")
            } else {
                Image(systemName: "checkmark").accessibilityLabel("Envoyé")
            }
        case .failed:
            Button(action: onRetry) {
                // White disc with a dark-red mark: readable on the blue outgoing bubble (BrandColorTests).
                Image(systemName: "exclamationmark.circle.fill")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(Theme.Palette.failure, Theme.Palette.onBrand)
                    // 44 pt hit area that does not grow the bubble.
                    .padding(14)
                    .contentShape(Rectangle())
                    .padding(-14)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Échec de l'envoi, toucher pour réessayer")
        }
    }
}

/// Quoted message inside a bubble, with a colored side bar.
struct ReplyQuote: View {
    let reply: ReplyPreview
    let onOutgoing: Bool
    /// Text colour of a custom bubble style: the bar and the tint follow it.
    var customColor: Color? = nil

    var body: some View {
        HStack(spacing: Theme.Spacing.s) {
            RoundedRectangle(cornerRadius: 2)
                .fill(customColor?.opacity(0.8) ?? (onOutgoing ? Theme.Palette.onBrand.opacity(0.8) : Theme.Palette.secondary))
                .frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                if !reply.authorName.isEmpty {
                    Text(reply.authorName).font(Theme.Typography.author)
                }
                Text(reply.text).font(.footnote).lineLimit(2)
            }
        }
        .padding(Theme.Spacing.xs)
        .background((customColor ?? (onOutgoing ? Color.white : Color.primary)).opacity(0.08),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("En réponse à \(reply.authorName) : \(reply.text)")
    }
}

/// Reactions as small capsules under the bubble (on the screen background, whatever the bubble's
/// style); mine are outlined in the primary blue. Each shows its emoji then, up to
/// `ReactionSummary.avatarLimit` reactors, their overlapping mini avatars (me first), else the count.
/// Each capsule has its own touches (Telegram style): a tap puts my reaction with the same emoji on, or
/// takes it off when it is mine (`ReactionSummary.tapRemoves`); a long press opens the « Réactions »
/// sheet with everyone's reactions. The « +N » capsule opens the sheet at the first tap. Where the
/// message takes no reaction (deleted), a tap opens the sheet too.
/// Always one line: at most `maxCapsules`, fewer if they do not fit, the rest in a « +N » capsule.
struct ReactionCapsules: View {
    let reactions: [ReactionSummary]
    /// My user id, for « toi » in the VoiceOver label.
    var me: String = ""
    /// What a tap on a capsule does: true takes my reaction off, false puts it on, nil opens the sheet.
    var tapRemoves: (ReactionSummary) -> Bool? = { _ in nil }
    /// Puts my reaction with this emoji on (`removes` false) or takes it off.
    var onToggle: (_ emoji: String, _ removes: Bool) -> Void = { _, _ in }
    /// The « Réactions » sheet: long press on a capsule, tap on « +N ».
    var onShowDetails: () -> Void = {}

    static let avatarSize: CGFloat = 18
    static let maxCapsules = 4
    /// Like the bubble's long press (`MessageBubble.legacyBubble`).
    static let longPressDuration = 0.35

    var body: some View {
        // The widest row that fits on one line.
        ViewThatFits(in: .horizontal) {
            ForEach(Array((1...Self.maxCapsules).reversed()), id: \.self) { limit in
                row(ReactionSummary.capsules(reactions, limit: limit))
            }
        }
    }

    private func row(_ split: (shown: [ReactionSummary], hidden: Int)) -> some View {
        HStack(spacing: Theme.Spacing.xs) {
            ForEach(split.shown) { touchable($0) }
            if split.hidden > 0 {
                more(split.hidden, Array(reactions.dropFirst(split.shown.count)))
            }
        }
        .fixedSize()
    }

    /// A tap reacts like this capsule (or opens the sheet), a long press opens the sheet. Gestures rather
    /// than a `Button`: a button would also fire when the long press is released.
    private func touchable(_ reaction: ReactionSummary) -> some View {
        let removes = tapRemoves(reaction)
        let tap: () -> Void = {
            if let removes {
                Haptics.bubbleReactionToggled()
                onToggle(reaction.emoji, removes)
            } else {
                onShowDetails()
            }
        }
        let showDetails: () -> Void = {
            Haptics.menu()
            onShowDetails()
        }
        return capsule(reaction)
            .frame(minHeight: Theme.Size.minTapTarget)
            .contentShape(Rectangle())
            .onTapGesture(perform: tap)
            .onLongPressGesture(minimumDuration: Self.longPressDuration, perform: showDetails)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(ReactionDetails.accessibilityLabel([reaction], me: me))
            .accessibilityAddTraits(.isButton)
            .accessibilityAddTraits(reaction.includesMe ? .isSelected : [])
            .accessibilityHint(Self.hint(removes: removes, emoji: reaction.emoji))
            .accessibilityAction { tap() }
            .accessibilityAction(named: "Voir qui a réagi") { onShowDetails() }
            .accessibilityIdentifier("message.reactions")
    }

    private static func hint(removes: Bool?, emoji: String) -> String {
        switch removes {
        case true?: return "Touche pour retirer ton \(emoji)."
        case false?: return "Touche pour réagir \(emoji) toi aussi."
        case nil: return "Touche pour voir qui a réagi."
        }
    }

    /// « +N »: the reactions that do not fit, named for VoiceOver; a tap opens the sheet.
    private func more(_ count: Int, _ hidden: [ReactionSummary]) -> some View {
        Button(action: onShowDetails) {
            Text("+\(count)")
                .font(Theme.Typography.messageMeta.monospacedDigit())
                .foregroundStyle(Color.primary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .frame(minHeight: 26)
                .background(Theme.Palette.bubbleIncoming, in: Capsule())
                .frame(minHeight: Theme.Size.minTapTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(count) autres : \(ReactionDetails.accessibilityLabel(hidden, me: me))")
        .accessibilityHint("Touche pour voir qui a réagi.")
        .accessibilityIdentifier("message.reactions")
    }

    private func capsule(_ reaction: ReactionSummary) -> some View {
        HStack(spacing: 3) {
            Text(reaction.emoji)
            if reaction.showsAvatars {
                HStack(spacing: -5) {
                    ForEach(Array(reaction.reactors.enumerated()), id: \.element.userId) { index, reactor in
                        AvatarView(user: reactor.user, size: Self.avatarSize)
                            // Opaque under the tinted initials, so overlapping avatars do not blend.
                            .background(Circle().fill(Theme.Palette.bubbleIncoming))
                            // A ring of the capsule's colour separates the overlapping avatars.
                            .overlay(Circle().stroke(Theme.Palette.bubbleIncoming, lineWidth: 1.5))
                            .zIndex(Double(-index))
                    }
                }
            } else {
                Text("\(reaction.count)").font(Theme.Typography.messageMeta.monospacedDigit())
                    .foregroundStyle(Color.primary)
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Theme.Palette.bubbleIncoming, in: Capsule())
        .overlay(Capsule().stroke(reaction.includesMe ? Theme.Palette.primary : Color.clear, lineWidth: 1.5))
    }
}

/// "Aujourd'hui", "Hier", "Lundi 28 septembre".
struct DaySeparator: View {
    let label: String

    var body: some View {
        Text(label)
            .font(Theme.Typography.daySeparator)
            .foregroundStyle(.secondary)
            .padding(.horizontal, Theme.Spacing.m)
            .padding(.vertical, Theme.Spacing.xs)
            .background(Theme.Palette.bubbleIncoming, in: Capsule())
            .frame(maxWidth: .infinity)
            .padding(.vertical, Theme.Spacing.s)
            .accessibilityAddTraits(.isHeader)
    }
}

/// « 3 messages non lus » bar above the first unread message.
struct UnreadSeparator: View {
    let label: String

    var body: some View {
        Text(label)
            .font(Theme.Typography.daySeparator)
            .foregroundStyle(Theme.Palette.secondaryText)
            .frame(maxWidth: .infinity)
            .padding(.vertical, Theme.Spacing.xs)
            .background(Theme.Palette.bubbleIncoming)
            .padding(.vertical, Theme.Spacing.s)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("conversation.unreadSeparator")
    }
}

/// Server line such as « Léa a rejoint la conversation »: centred, small, no bubble, no menu.
struct SystemMessageRow: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(Theme.Typography.daySeparator)
            .foregroundStyle(Theme.Palette.secondaryText)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, Theme.Spacing.xl)
            .padding(.vertical, Theme.Spacing.s)
            .accessibilityIdentifier("conversation.system")
    }
}

/// Upload progress over a pending photo.
struct ProgressRing: View {
    let fraction: Double
    /// VoiceOver; a photo's by default.
    var label: String? = nil

    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.35), lineWidth: 4)
            Circle()
                .trim(from: 0, to: max(0.02, fraction))
                .stroke(Color.white, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 36, height: 36)
        .padding(Theme.Spacing.s)
        .background(.black.opacity(0.35), in: Circle())
        .animation(.linear(duration: 0.2), value: fraction)
        .accessibilityLabel(label ?? "Envoi de la photo, \(Int(fraction * 100)) %")
    }
}

/// "Léa écrit…", "ia réfléchit…".
struct TypingIndicator: View {
    let text: String

    var body: some View {
        HStack(spacing: Theme.Spacing.xs) {
            Image(systemName: "ellipsis.bubble")
            Text(text)
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Theme.Spacing.l)
        .padding(.vertical, Theme.Spacing.xs)
    }
}

/// Round « ↓ » button over the message list, with the new-message count as a badge.
struct JumpToLatestButton: View {
    let newCount: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.down")
                .font(.body.weight(.semibold))
                .foregroundStyle(Theme.Palette.accent)
                .frame(width: Theme.Size.minTapTarget, height: Theme.Size.minTapTarget)
                .background(.regularMaterial, in: Circle())
                .overlay(alignment: .topTrailing) {
                    if newCount > 0 {
                        UnreadBadge(count: Int64(newCount)).offset(x: 6, y: -6)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(newCount > 0 ? "Aller aux derniers messages, \(newCount) \(newCount == 1 ? "nouveau message" : "nouveaux messages")" : "Aller aux derniers messages")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("conversation.jumpToLatest")
    }
}

/// Members offered after « @ » in the composer: people first, then the AI personas folded under one
/// « IA (n) » row (`MentionComposer.rows`). The list scrolls past `MentionComposer.visibleSuggestions` rows.
struct MentionSuggestions: View {
    let rows: [MentionComposer.Row]
    /// Real name → nickname (#261): such a member shows the nickname, `@real name` below (what is written).
    var nicknames: [String: String] = [:]
    /// The highlighted row: what Tab or Return would take (the Mac), or the first one (the iPhone).
    var selected = 0
    /// The Mac: the pointer moved over a row.
    var onSelect: (Int) -> Void = { _ in }
    /// A name, or the « IA (n) » row (it folds or unfolds the personas).
    let onPick: (MentionComposer.Row) -> Void

    var body: some View {
        SuggestionMenu(count: rows.count, selected: selected, visibleRows: MentionComposer.visibleSuggestions,
                       rowLabel: label, onSelect: onSelect, onPick: { onPick(rows[$0]) }) { index in
            switch rows[index] {
            case let .name(name, ai):
                HStack(spacing: Theme.Spacing.s) {
                    Image(systemName: ai ? "sparkles" : "at")
                        .foregroundStyle(Theme.Palette.accent)
                    if let nickname = nicknames[name] {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(nickname).foregroundStyle(Color.primary)
                            Text(verbatim: "@" + name).font(.caption).foregroundStyle(Theme.Palette.secondaryText)
                        }
                        .lineLimit(1)
                    } else {
                        Text(name).foregroundStyle(Color.primary)
                    }
                }
                .padding(.leading, ai ? Theme.Spacing.l : 0)
            case let .fold(count, unfolded):
                HStack(spacing: Theme.Spacing.s) {
                    Image(systemName: "sparkles").foregroundStyle(Theme.Palette.accent)
                    Text("IA (\(count))").foregroundStyle(.secondary)
                    Image(systemName: unfolded ? "chevron.down" : "chevron.right").foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityIdentifier("composer.mentions")
    }

    private func label(_ index: Int) -> String {
        switch rows[index] {
        case let .name(name, _): "Mentionner \(nicknames[name].map { "\($0) @\(name)" } ?? name)"
        case let .fold(count, unfolded): "IA (\(count)), \(unfolded ? "dépliées" : "repliées")"
        }
    }
}

/// Emojis offered after « :nom » in the composer (#160): the emoji, then its `:code:` in grey.
struct EmojiSuggestions: View {
    let suggestions: [EmojiSuggestion]
    /// The highlighted row: what Tab or Return would take (the Mac), or the first one (the iPhone).
    var selected = 0
    /// The Mac: the pointer moved over a row.
    var onSelect: (Int) -> Void = { _ in }
    let onPick: (EmojiSuggestion) -> Void

    var body: some View {
        SuggestionMenu(count: suggestions.count, selected: selected,
                       rowLabel: { "Insérer :\(suggestions[$0].code):" },
                       onSelect: onSelect, onPick: { onPick(suggestions[$0]) }) { index in
            let suggestion = suggestions[index]
            HStack(spacing: Theme.Spacing.s) {
                Text(suggestion.emoji)
                    .font(.title3)
                    .frame(minWidth: 28)
                Text(":\(suggestion.code):")
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .accessibilityIdentifier("composer.emojis")
    }
}

/// The « / » commands (#267): `/name` in bold and its usage in grey, the description under them.
struct CommandSuggestions: View {
    let commands: [SlashCommand]
    /// The highlighted row: what Tab or Return would take (the Mac), or the first one (the iPhone).
    var selected = 0
    /// The Mac: the pointer moved over a row.
    var onSelect: (Int) -> Void = { _ in }
    let onPick: (SlashCommand) -> Void

    var body: some View {
        SuggestionMenu(count: commands.count, selected: selected,
                       rowLabel: { "/\(commands[$0].name) \(commands[$0].usage), \(commands[$0].description)" },
                       onSelect: onSelect, onPick: { onPick(commands[$0]) }) { index in
            let command = commands[index]
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.xs) {
                    Text("/\(command.name)")
                        .fontWeight(.semibold)
                        .foregroundStyle(Color.primary)
                    Text(command.usage)
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                Text(command.description)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.vertical, Theme.Spacing.xxs)
        }
        .accessibilityIdentifier("composer.commands")
    }
}

/// A menu the composer opens above itself while a trigger is typed (« @ » mentions, « : » emojis):
/// the rows, the selected one highlighted. The keys stay in the composer (`SuggestionMenuState`).
struct SuggestionMenu<Row: View>: View {
    let count: Int
    let selected: Int
    /// Past this many rows the list scrolls, keeping the selected row in sight; nil: every row shows.
    var visibleRows: Int?
    /// Each row's accessibility label (the rows are buttons).
    let rowLabel: (Int) -> String
    var onSelect: (Int) -> Void = { _ in }
    let onPick: (Int) -> Void
    @ViewBuilder let row: (Int) -> Row

    var body: some View {
        if let visibleRows, count > visibleRows {
            ScrollViewReader { proxy in
                ScrollView { rows }
                    .frame(height: CGFloat(visibleRows) * Self.rowHeight + 2 * Theme.Spacing.xs)
                    .onChange(of: selected) { _, index in proxy.scrollTo(index) }
            }
        } else {
            rows
        }
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(0..<count, id: \.self) { index in
                Button { onPick(index) } label: {
                    HStack(spacing: 0) {
                        row(index)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, Theme.Spacing.s)
                    .frame(minHeight: Self.rowHeight)
                    .background(index == selected ? Theme.Palette.accent.opacity(Self.selectedOpacity) : .clear,
                                in: RoundedRectangle(cornerRadius: Self.rowRadius, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(rowLabel(index))
                .accessibilityAddTraits(index == selected ? .isSelected : [])
                .id(index)
                #if os(macOS)
                .onContinuousHover { phase in
                    if case .active = phase, index != selected { onSelect(index) }
                }
                #endif
            }
        }
        .padding(.horizontal, Theme.Spacing.s)
        .padding(.vertical, Theme.Spacing.xs)
    }

    #if os(macOS)
    private static var rowHeight: CGFloat { 30 }
    private static var rowRadius: CGFloat { 6 }
    #else
    private static var rowHeight: CGFloat { Theme.Size.minTapTarget }
    private static var rowRadius: CGFloat { Theme.Radius.card }
    #endif
    /// Light enough for the text to stay readable, in light and dark.
    private static var selectedOpacity: Double { Theme.Palette.tagTintOpacity }
}

#Preview("Message parts") {
    VStack(alignment: .leading, spacing: 16) {
        HStack {
            DeliveryStateView(status: .pending)
            DeliveryStateView(status: .sent)
            DeliveryStateView(status: .sent, receipt: ReadReceipt(readers: 1, audience: 3))
            DeliveryStateView(status: .sent, receipt: ReadReceipt(readers: 3, audience: 3))
            DeliveryStateView(status: .failed)
        }
        ReplyQuote(reply: ReplyPreview(messageId: "1", authorName: "Léa", text: "On se retrouve où ?"), onOutgoing: false)
        ReactionCapsules(reactions: [
            ReactionSummary(emoji: "👍", reactors: [Reactor(userId: "me", reactedAt: .now),
                                                   Reactor(userId: "lea", reactedAt: .now)], includesMe: true),
            ReactionSummary(emoji: "😂", reactors: (1...5).map { Reactor(userId: "u\($0)", reactedAt: .now) },
                            includesMe: false),
        ], me: "me")
        DaySeparator(label: "Aujourd'hui")
        ProgressRing(fraction: 0.4).background(Color.gray)
        TypingIndicator(text: "ia réfléchit…")
    }
    .padding()
}
