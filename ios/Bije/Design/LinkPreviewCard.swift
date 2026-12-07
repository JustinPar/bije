import BijeKit
import SwiftUI

/// The card under a message that holds a link (#121): the page's image, then its site, title and
/// description. Drawn inside the bubble on a surface that follows the bubble's colours (mine, others',
/// a custom style), so it reads as part of the message. A tap opens the page.
struct LinkPreviewCard: View {
    let preview: LinkPreviewDTO
    let onOutgoing: Bool
    /// Text colour of a custom bubble style: the card's surface and secondary text follow it.
    var customColor: Color? = nil

    /// Widest card; a bubble holding one is this wide, its text wraps at this width.
    static let width: CGFloat = 260
    private static let maxImageHeight: CGFloat = 180
    /// Shortest image strip, so a banner-shaped image still shows something.
    private static let minImageHeight: CGFloat = 100
    /// OpenGraph's usual 1200 × 630, when the server could not tell.
    private static let defaultRatio: CGFloat = 1.91

    @Environment(\.openURL) private var openURL

    var body: some View {
        Button {
            if let url = preview.webURL { openURL(url) }
        } label: {
            card
        }
        .buttonStyle(.plain)
        .linkCursor()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(.isLink)
        .accessibilityIdentifier("linkPreview")
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let mediaId = preview.imageMediaId {
                Color.clear
                    .aspectRatio(imageRatio, contentMode: .fit)
                    .frame(maxWidth: .infinity)
                    .overlay { MediaImage(mediaId: mediaId, thumbnail: true, contentMode: .fill) }
                    .clipped()
            }
            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                if let site {
                    Text(verbatim: site).font(.caption).foregroundStyle(secondaryColor).lineLimit(1)
                }
                if let title = preview.title {
                    // The bubble's text colour, inherited.
                    Text(verbatim: title).font(.subheadline.weight(.semibold)).lineLimit(2)
                }
                if let description = preview.description, !description.isEmpty {
                    Text(verbatim: description).font(.caption).foregroundStyle(secondaryColor).lineLimit(2)
                }
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.Spacing.s + Theme.Spacing.xxs)
            .padding(.vertical, Theme.Spacing.s)
        }
        .frame(maxWidth: Self.width)
        .background(surface)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }

    /// Width over height, kept between the card's shortest and tallest image strips.
    private var imageRatio: CGFloat {
        var ratio = Self.defaultRatio
        if let width = preview.imageWidth, let height = preview.imageHeight, width > 0, height > 0 {
            ratio = CGFloat(width) / CGFloat(height)
        }
        return min(max(ratio, Self.width / Self.maxImageHeight), Self.width / Self.minImageHeight)
    }

    /// The site's name, else the link's host without « www. ».
    private var site: String? {
        if let name = preview.siteName, !name.isEmpty { return name }
        guard let host = URL(string: preview.url)?.host() else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// Solid colours, as the bubble's footer: AA on the card in every case.
    private var secondaryColor: Color {
        customColor ?? (onOutgoing ? Theme.Palette.onBrand : Theme.Palette.incomingMeta)
    }

    /// Mine: a darker blue (white text keeps its contrast). Others': a raised surface (white on the
    /// light grey bubble, a lighter grey on the dark one). Custom style: a tint of its text colour.
    private var surface: Color {
        if let customColor { return customColor.opacity(0.12) }
        return onOutgoing ? Color.black.opacity(0.16) : Theme.Palette.cardOnIncoming
    }

    /// « Lien : {titre}, {site} ».
    private var accessibilityLabel: String {
        let parts = [preview.title, site].compactMap { $0 }
        return parts.isEmpty ? "Lien" : "Lien : " + parts.joined(separator: ", ")
    }
}

#Preview("Link previews") {
    let preview = LinkPreviewDTO(url: "https://www.exemple.fr/article", siteName: "Exemple",
                                 title: "Un titre de page assez long pour tenir sur deux lignes",
                                 description: "Début de la description, coupée après deux lignes si elle est longue.",
                                 imageMediaId: "media", imageWidth: 1200, imageHeight: 630)
    VStack(spacing: 16) {
        LinkPreviewCard(preview: preview, onOutgoing: false)
            .padding(12).background(Theme.Palette.bubbleIncoming, in: RoundedRectangle(cornerRadius: 18))
        LinkPreviewCard(preview: preview, onOutgoing: true)
            .padding(12).foregroundStyle(.white)
            .background(Theme.Palette.bubbleOutgoing, in: RoundedRectangle(cornerRadius: 18))
    }
    .padding()
}
