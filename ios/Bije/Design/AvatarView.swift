import BijeKit
import SwiftUI

/// Round avatar: photo if any, else a group's emoji, else initials; groups get a people symbol, the bot `sparkles`.
struct AvatarView: View {
    enum Kind: Equatable {
        case person(name: String)
        case group
        case bot
    }

    let kind: Kind
    var mediaId: String?
    /// A group's emoji in place of a photo, drawn on the placeholder's tinted circle.
    var emoji: String?
    var size: CGFloat = Theme.Size.listAvatar

    var body: some View {
        ZStack {
            if kind == .bot {
                Circle().fill(Theme.Palette.secondary)
                Image(systemName: "sparkles")
                    .font(.system(size: size * 0.45, weight: .semibold))
                    .foregroundStyle(Theme.Palette.onBrand)
            } else if let mediaId {
                MediaImage(mediaId: mediaId)
            } else if let emoji {
                Circle().fill(Theme.Palette.primary.opacity(Theme.Palette.avatarTintOpacity))
                // One line, shrunk to fit: the server accepts up to 16 characters, not only one emoji.
                Text(verbatim: emoji)
                    .font(.system(size: size * 0.55))
                    .lineLimit(1)
                    .minimumScaleFactor(0.3)
            } else {
                Circle().fill(Theme.Palette.primary.opacity(Theme.Palette.avatarTintOpacity))
                switch kind {
                case .person(let name):
                    Text(Self.initials(name))
                        .font(.system(size: size * 0.4, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.primary)
                default:
                    Image(systemName: "person.2.fill")
                        .font(.system(size: size * 0.38))
                        .foregroundStyle(Color.primary)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }

    static func initials(_ name: String) -> String {
        let words = name.split(separator: " ").prefix(2)
        let letters = words.compactMap(\.first).map(String.init).joined()
        return letters.isEmpty ? "?" : letters.uppercased()
    }

    init(kind: Kind, mediaId: String? = nil, emoji: String? = nil, size: CGFloat = Theme.Size.listAvatar) {
        self.kind = kind
        self.mediaId = mediaId
        self.emoji = emoji
        self.size = size
    }

    init(user: UserRecord?, size: CGFloat) {
        if user?.isBot == true {
            self.init(kind: .bot, size: size)
        } else {
            self.init(kind: .person(name: user?.displayName ?? "?"), mediaId: user?.avatarMediaId, size: size)
        }
    }
}

extension View {
    /// With a photo, touching this avatar calls `open` with it; without one, the avatar stays inert.
    @ViewBuilder func opensPhoto(_ mediaId: String?, label: String, open: @escaping (String) -> Void) -> some View {
        if let mediaId {
            Button { open(mediaId) } label: { self }
                .buttonStyle(.borderless)
                .accessibilityLabel(label)
                .accessibilityIdentifier("avatar.photo")
        } else {
            self
        }
    }
}

#Preview("Avatars") {
    HStack {
        AvatarView(kind: .person(name: "Léa Martin"))
        AvatarView(kind: .group)
        AvatarView(kind: .group, emoji: "🏡")
        AvatarView(kind: .bot)
        AvatarView(kind: .person(name: "tom"), size: Theme.Size.bubbleAvatar)
    }
    .padding()
}
