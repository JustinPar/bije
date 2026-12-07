import BijeKit
import SwiftUI

/// A file message inside its bubble: a card with a document icon, the file's name (two lines at most, cut in
/// the middle) and « PDF · 1,2 Mo ». A tap downloads the file and opens it in Quick Look (`FileOpener`); an
/// activity indicator stands in for the icon meanwhile. While my file is being sent, a bar shows the upload.
/// The caption is drawn under the card by the bubble, like a text. The card follows the bubble's colours,
/// like a link's.
struct FileMessageView: View {
    let message: MessageRecord
    let onOutgoing: Bool
    /// Text colour of a custom bubble style: the card's surface and secondary text follow it.
    var customColor: Color? = nil
    /// Upload progress of my file being sent, 0...1; nil otherwise.
    var uploadFraction: Double? = nil
    /// The conversation's opener; absent in previews.
    @Environment(FileOpener.self) private var opener: FileOpener?
    /// The message menu's copy of the bubble: inert.
    var isPreview = false

    /// Widest card; a bubble holding one is this wide, its caption wraps at this width.
    static let width: CGFloat = LinkPreviewCard.width
    private static let minWidth: CGFloat = 200

    private var name: String { message.file?.name ?? FileAttachment.defaultName }
    private var detail: String? { message.file.map { FileAttachment.detail(name: $0.name, size: $0.size) } }
    private var isDownloading: Bool { message.mediaId != nil && opener?.loadingId == message.mediaId }

    var body: some View {
        // Not uploaded yet, or the menu's copy: the tap does nothing, and the card is not dimmed.
        Button(action: open) { card }
            .buttonStyle(.plain)
            .linkCursor()
            .accessibilityIdentifier("bubble.file")
    }

    private var card: some View {
        HStack(spacing: Theme.Spacing.s) {
            Group {
                if isDownloading {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "doc.fill").font(.title2)
                }
            }
            .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                // The bubble's text colour, inherited.
                Text(verbatim: name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                    .truncationMode(.middle)
                if let detail {
                    Text(verbatim: detail).font(.caption).foregroundStyle(secondaryColor)
                }
                if let uploadFraction {
                    ProgressView(value: min(max(uploadFraction, 0), 1))
                        .tint(secondaryColor)
                }
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Theme.Spacing.s + Theme.Spacing.xxs)
        .padding(.vertical, Theme.Spacing.s)
        .frame(minWidth: Self.minWidth, maxWidth: Self.width, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }

    private func open() {
        guard !isPreview, let mediaId = message.mediaId else { return }
        opener?.open(mediaId: mediaId, name: name)
    }

    /// Solid colours, as the bubble's footer: AA on the card in every case (same rules as `LinkPreviewCard`).
    private var secondaryColor: Color {
        customColor ?? (onOutgoing ? Theme.Palette.onBrand : Theme.Palette.incomingMeta)
    }

    private var surface: Color {
        if let customColor { return customColor.opacity(0.12) }
        return onOutgoing ? Color.black.opacity(0.16) : Theme.Palette.cardOnIncoming
    }
}

#Preview("File messages") {
    let file = FileDTO(name: "Compte rendu de la réunion de famille de l'été 2026.pdf", size: 1_234_567, mime: "application/pdf")
    let message = MessageRecord(MessageDTO(id: "f1", conversationId: "famille", seq: 1, authorId: "lea", kind: "file",
                                           body: "", mediaId: "file-1", createdAt: .now, file: file))
    VStack(spacing: 16) {
        FileMessageView(message: message, onOutgoing: false)
            .padding(12).background(Theme.Palette.bubbleIncoming, in: RoundedRectangle(cornerRadius: 18))
        FileMessageView(message: message, onOutgoing: true, uploadFraction: 0.4)
            .padding(12).foregroundStyle(.white)
            .background(Theme.Palette.bubbleOutgoing, in: RoundedRectangle(cornerRadius: 18))
    }
    .padding()
}
