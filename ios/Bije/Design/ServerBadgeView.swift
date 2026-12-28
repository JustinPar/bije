import BijeKit
import NukeUI
import SwiftUI

/// A server's little round mark (multi-server spec, « La pastille d'un serveur »): my image, else the server's logo,
/// else its letter on its colour. On conversations, filters, Bijoux, accounts and the conversation's header.
struct ServerBadgeView: View {
    let badge: ServerBadge
    var size: CGFloat = 18
    /// Absent in previews.
    @Environment(AccountManager.self) private var accounts: AccountManager?

    var body: some View {
        ZStack {
            switch badge.picture {
            case .custom:
                if let url = accounts?.customImageURL(accountId: badge.accountId),
                   let image = PlatformImage(contentsOfFile: url.path) {
                    Image(platformImage: image).resizable().scaledToFill()
                } else {
                    letter
                }
            case .logo(let url):
                // Public (`GET /server/icon`), cached by Nuke like the photos.
                LazyImage(url: url) { state in
                    if let image = state.image {
                        image.resizable().scaledToFill()
                    } else {
                        letter
                    }
                }
            case .letter:
                letter
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityLabel(badge.shortName)
    }

    private var letter: some View {
        ZStack {
            Circle().fill(Self.color(badge.color))
            Text(verbatim: badge.letter)
                .font(.system(size: size * 0.55, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .minimumScaleFactor(0.5)
        }
    }

    static func color(_ hex: String) -> Color {
        RGB(hex: hex).map { Color($0) } ?? Theme.Palette.primary
    }
}

/// The badge on the corner of an avatar, ringed by the list's background so it reads over any photo.
struct ServerBadgeCorner: ViewModifier {
    let badge: ServerBadge?
    var size: CGFloat = 20

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottomTrailing) {
            if let badge {
                ServerBadgeView(badge: badge, size: size)
                    .padding(2)
                    .background(Circle().fill(Theme.Palette.screen))
                    .offset(x: 4, y: 4)
                    .accessibilityHidden(true)
            }
        }
    }
}

extension View {
    /// With two accounts or more: the server's badge on the corner of a conversation's or a Bijou's picture.
    func serverBadge(_ badge: ServerBadge?, size: CGFloat = 20) -> some View {
        modifier(ServerBadgeCorner(badge: badge, size: size))
    }
}

/// The badge and the short name, small: under a conversation's title, before a search section.
struct ServerNameLabel: View {
    let badge: ServerBadge
    var font: Font = .caption

    var body: some View {
        HStack(spacing: Theme.Spacing.xs) {
            ServerBadgeView(badge: badge, size: 14)
            Text(badge.shortName).font(font).foregroundStyle(Theme.Palette.secondaryText).lineLimit(1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Serveur \(badge.shortName)")
    }
}
