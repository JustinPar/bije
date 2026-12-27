import BijeKit
import SwiftUI

/// One entry of a message's menu: a row of the overlay's card, and an accessibility action of the bubble.
struct MessageMenuAction: Identifiable {
    enum Kind: Hashable { case retry, reply, copy, translate, translateTo, hideTranslation, save, readers, closePoll, report, block, edit, delete, react }
    let kind: Kind
    let title: String
    let systemImage: String
    var isDestructive = false
    let perform: () -> Void
    var id: Kind { kind }

    /// The copy item's title; the Mac's right click on a selected bubble text finds the item by it.
    static let copyTitle = "Copier"
}

/// The message a long press opened the menu on, with its bubble's frame on screen at that moment and
/// the visible message list (below the header and banners, above the composer).
struct MessageMenuTarget: Identifiable {
    let row: MessageRow
    let position: BubblePosition
    let frame: CGRect
    let content: CGRect
    var id: String { row.id }
}

/// One emoji of the reaction bar; `isMine`: I already reacted with it (a tap removes it).
struct QuickReaction: Identifiable {
    let emoji: String
    let isMine: Bool
    var id: String { emoji }
}

/// WhatsApp-style long-press menu, presented over the whole screen (outside the flipped list, so it
/// is upright): the screen dimmed, the message drawn where it was at the same size (truncated when
/// very tall), a reaction bar against it and the action card on the other side, all inside the
/// visible list (`ReactionOverlayLayout`): a message partly under the header or the composer slides
/// in as the overlay opens and back as it closes. Choosing anything closes the overlay, then runs.
struct MessageMenuOverlay: View {
    let target: MessageMenuTarget
    let isGroup: Bool
    let mentionNames: [String]
    /// nil: no reaction bar (failed message).
    let reactions: [QuickReaction]?
    let actions: [MessageMenuAction]
    let onReact: (QuickReaction) -> Void
    let onMoreReactions: () -> Void
    /// Called once the closing animation is over, with the action to run after the overlay is gone.
    let onClose: ((() -> Void)?) -> Void

    @State private var shown = false
    @State private var closing = false
    @Environment(\.scenePhase) private var scenePhase

    private static let cardWidth: CGFloat = 250
    private static let dimOpacity = 0.38

    var body: some View {
        GeometryReader { proxy in
            let origin = proxy.frame(in: .global).origin
            ZStack(alignment: .topLeading) {
                Color.black.opacity(shown ? Self.dimOpacity : 0)
                    .contentShape(Rectangle())
                    .onTapGesture { close() }
                    .accessibilityElement()
                    .accessibilityLabel("Fermer le menu")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { close() }
                MessageMenuLayout(content: target.content.offsetBy(dx: -origin.x, dy: -origin.y),
                                  screenHeight: proxy.size.height,
                                  bubble: target.frame.offsetBy(dx: -origin.x, dy: -origin.y),
                                  isMine: target.row.isMine, isOpen: shown) {
                    bubbleCopy
                    bar(metrics: ReactionOverlayLayout.barMetrics(screenWidth: target.content.width,
                                                                  itemCount: (reactions?.count ?? 0) + 1))
                    card
                }
            }
        }
        .ignoresSafeArea()
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { close() }
        .accessibilityIdentifier("messageMenu")
        .onAppear { withAnimation(.spring(duration: 0.25)) { shown = true } }
        // Leaving the app (or a system sheet over it) closes the menu, as a tap outside would.
        .onChange(of: scenePhase) { _, phase in if phase != .active { close() } }
    }

    // MARK: Parts

    /// Same width as on screen, so the text wraps the same. Takes the height the layout gives it: a
    /// very tall message is cut there and fades out.
    private var bubbleCopy: some View {
        MessageBubble(row: target.row, position: target.position, isGroup: isGroup,
                      mentionNames: mentionNames, isPreview: true)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: target.frame.width)
            .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
            .clipped()
            .mask {
                GeometryReader { geometry in
                    VStack(spacing: 0) {
                        Color.black
                        if geometry.size.height < target.frame.height - 0.5 {
                            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                                .frame(height: 40)
                        }
                    }
                }
            }
            .shadow(color: .black.opacity(shown ? 0.2 : 0), radius: 10, y: 3)
            .allowsHitTesting(false)
    }

    @ViewBuilder private func bar(metrics: ReactionOverlayLayout.BarMetrics) -> some View {
        if let reactions {
            HStack(spacing: 0) {
                ForEach(reactions) { reaction in
                    Button { close { onReact(reaction) } } label: {
                        Text(reaction.emoji)
                            .font(.system(size: metrics.emojiSize))
                            .frame(width: metrics.itemSide, height: metrics.itemSide)
                            .background(Circle().fill(reaction.isMine ? Theme.Palette.selectedFill : .clear))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(reaction.emoji)
                    .accessibilityAddTraits(reaction.isMine ? .isSelected : [])
                    .accessibilityHint(reaction.isMine ? "Retirer ta réaction" : "Réagir")
                    .accessibilityIdentifier("messageMenu.reaction")
                }
                Button { close(then: onMoreReactions) } label: {
                    Image(systemName: "plus")
                        .font(.system(size: metrics.emojiSize * 0.55, weight: .semibold))
                        .foregroundStyle(Theme.Palette.secondaryText)
                        .frame(width: metrics.itemSide, height: metrics.itemSide)
                        .background(Circle().fill(Theme.Palette.placeholder).padding(metrics.itemSide * 0.1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Autre emoji")
                .accessibilityIdentifier("messageMenu.more")
            }
            .padding(ReactionOverlayLayout.barPadding)
            .background(.thickMaterial, in: Capsule())
            .shadow(color: .black.opacity(0.15), radius: 12, y: 4)
            .scaleEffect(shown ? 1 : 0.6)
            .opacity(shown ? 1 : 0)
        } else {
            Color.clear.frame(width: 0, height: 0)
        }
    }

    /// Its rows, or the same rows scrolling when the layout gives it less than their height (a squeezed list).
    private var card: some View {
        ViewThatFits(in: .vertical) {
            cardRows
            ScrollView { cardRows }.scrollBounceBehavior(.basedOnSize)
        }
        .frame(width: Self.cardWidth)
        .background(.thickMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.15), radius: 12, y: 4)
        .scaleEffect(shown ? 1 : 0.8)
        .opacity(shown ? 1 : 0)
    }

    private var cardRows: some View {
        VStack(spacing: 0) {
            ForEach(Array(actions.enumerated()), id: \.element.id) { index, action in
                if index > 0 { Divider() }
                Button { close(then: action.perform) } label: {
                    HStack(spacing: Theme.Spacing.m) {
                        Image(systemName: action.systemImage)
                            .frame(width: 24)
                        Text(action.title)
                        Spacer(minLength: 0)
                    }
                    .font(.body)
                    .foregroundStyle(action.isDestructive ? Color.red : Color.primary)
                    .padding(.horizontal, Theme.Spacing.l)
                    .padding(.vertical, Theme.Spacing.m)
                    .frame(minHeight: Theme.Size.minTapTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("messageMenu.action")
            }
        }
        .frame(width: Self.cardWidth)
    }

    private func close(then action: (() -> Void)? = nil) {
        guard !closing else { return }
        closing = true
        withAnimation(.spring(duration: 0.2)) { shown = false } completion: { onClose(action) }
    }
}

/// Places the message copy, the bar and the card (in that order) where `ReactionOverlayLayout` says,
/// measuring the bar and the card first. Closed (`isOpen` false), the whole group sits so that the
/// copy covers the message in the list: opening and closing slide it between the two.
private struct MessageMenuLayout: Layout {
    let content: CGRect
    let screenHeight: CGFloat
    let bubble: CGRect
    let isMine: Bool
    let isOpen: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 3 else { return }
        let result = ReactionOverlayLayout.layout(
            content: content, screenHeight: screenHeight, bubble: bubble,
            barSize: subviews[1].sizeThatFits(.unspecified), cardSize: subviews[2].sizeThatFits(.unspecified),
            isMine: isMine)
        let dy = isOpen ? 0 : bubble.minY - result.bubble.minY
        for (subview, rect) in zip(subviews, [result.bubble, result.bar, result.card]) {
            subview.place(at: CGPoint(x: bounds.minX + rect.minX, y: bounds.minY + rect.minY + dy),
                          anchor: .topLeading, proposal: ProposedViewSize(rect.size))
        }
    }
}
