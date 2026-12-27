import BijeKit
import ImageIO
import SwiftUI
#if os(iOS)
import UIKit
typealias PlatformImage = UIImage
#else
import AppKit
typealias PlatformImage = NSImage
#endif

/// « Envoyer à… »: what leaves, the text, the search and the conversations. On the iPhone « Envoyer » sits at the
/// bottom, above the keyboard: iOS hides the navigation bar while the search is active (#273).
struct ShareView: View {
    @Bindable var model: ShareModel

    /// The app's brand blue (`BrandPrimary`): the extension has no asset catalog of its own.
    static let brand = Color(red: 0x1F / 255, green: 0x4F / 255, blue: 1)

    var body: some View {
        #if os(iOS)
        NavigationStack {
            content
                .navigationTitle("Envoyer à…")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Annuler") { model.cancel() }
                    }
                }
                .safeAreaInset(edge: .bottom) {
                    if model.phase == .ready && model.selected != nil { bottomSendBar }
                }
        }
        .tint(Self.brand)
        #else
        // The Mac shows the extension in a sheet of its own, without a toolbar: the bar is drawn here (#193).
        VStack(spacing: 0) {
            HStack {
                Button("Annuler") { model.cancel() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Text("Envoyer à…").font(.headline)
                Spacer()
                sendButton
                    .keyboardShortcut(.defaultAction)
            }
            .padding(12)
            Divider()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 440, height: 560)
        .tint(Self.brand)
        #endif
    }

    #if os(macOS)
    /// The Mac sheet's own bar.
    @ViewBuilder private var sendButton: some View {
        if model.sending {
            ProgressView(value: model.progress)
                .progressViewStyle(.circular)
                .controlSize(.small)
                .accessibilityLabel("Envoi")
        } else {
            Button("Envoyer") { model.send() }
                .bold()
                .disabled(!model.canSend)
        }
    }
    #endif

    #if os(iOS)
    /// « Envoyer à Léa », full width, once a conversation is chosen.
    private var bottomSendBar: some View {
        Button { model.send() } label: {
            HStack(spacing: 8) {
                if model.sending {
                    ProgressView(value: model.progress).progressViewStyle(.circular).tint(.white)
                } else {
                    Image(systemName: "paperplane.fill")
                }
                Text(model.selectedTitle.map { "Envoyer à \($0)" } ?? "Envoyer").lineLimit(1)
            }
            .font(.body.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 50)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        // Kept bright while sending: `send()` ignores a second tap.
        .disabled(!model.canSend && !model.sending)
        .accessibilityLabel(model.sending ? "Envoi" : "Envoyer")
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.bar)
    }
    #endif

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .loading:
            ProgressView()
        case .signedOut:
            ContentUnavailableView("Connecte-toi dans Bije pour partager.", systemImage: "person.crop.circle.badge.exclamationmark",
                                   description: Text("Ouvre l'app Bije, connecte-toi, puis partage à nouveau."))
        case .ready:
            List {
                Section {
                    if !model.content.items.isEmpty { SharedItemsStrip(items: model.content.items) }
                    TextField(model.content.items.isEmpty ? "Ajouter un message" : "Légende", text: $model.text, axis: .vertical)
                        .lineLimit(1...4)
                        .disabled(model.sending || model.resumesOnly)
                    if let message = model.message {
                        Text(message.text)
                            .font(.footnote)
                            .foregroundStyle(message.isProblem ? Color.red : Color.secondary)
                    }
                }
                Section {
                    #if os(macOS)
                    // No search bar in the Mac's sheet: a field at the top of the list.
                    TextField("Rechercher", text: $model.query)
                        .textFieldStyle(.roundedBorder)
                    #endif
                    if model.rows.isEmpty {
                        Text("Aucune conversation. Ouvre Bije pour en commencer une.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(model.conversations) { row in
                        ConversationRow(conversation: row.conversation, isSelected: model.selected == row.id,
                                        serverURL: row.serverURL, tokens: row.tokens, badge: row.badge) {
                            model.toggle(row.id)
                        }
                        .disabled(model.sending || model.resumesOnly)
                    }
                }
            }
            #if os(iOS)
            .searchable(text: $model.query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Rechercher")
            #endif
        }
    }
}

/// Photos as thumbnails, a video or a file as a card (icon, name, « MOV · 12 Mo »).
private struct SharedItemsStrip: View {
    let items: [ShareSender.Item]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(items, id: \.url) { item in
                    if item.kind == .photo {
                        PhotoThumbnail(url: item.url)
                            .frame(width: 72, height: 72)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .accessibilityLabel("Photo \(item.name)")
                    } else {
                        HStack(spacing: 8) {
                            Image(systemName: item.kind == .video ? "film" : "doc.fill")
                                .font(.title2)
                                .foregroundStyle(ShareView.brand)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.name).font(.subheadline.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                                Text(FileAttachment.detail(name: item.name, size: item.size))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .padding(8)
                        .frame(width: 220, alignment: .leading)
                        .background(ShareView.brand.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }
}

/// A small copy of the photo, decoded by ImageIO at its size only (the extension has little memory).
private struct PhotoThumbnail: View {
    let url: URL
    @State private var image: PlatformImage?

    var body: some View {
        ZStack {
            Color.secondary.opacity(0.15)
            if let image { Image(platformImage: image).resizable().scaledToFill() }
        }
        .task(id: url) { image = await Self.thumbnail(url) }
    }

    static func thumbnail(_ url: URL) async -> PlatformImage? {
        let task = Task.detached(priority: .userInitiated) { () -> CGImage? in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 216,
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }
        #if os(iOS)
        return await task.value.map(UIImage.init(cgImage:))
        #else
        return await task.value.map { NSImage(cgImage: $0, size: .zero) }
        #endif
    }
}

/// Avatar, `#` or lock before a group (#15), name, and a check on the chosen one.
private struct ConversationRow: View {
    let conversation: ShareTargets.Conversation
    let isSelected: Bool
    let serverURL: URL?
    let tokens: TokenStore
    /// The server's badge, with two accounts or more: its letter on its colour.
    let badge: ServerBadge?
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                RemoteAvatar(name: conversation.title, isGroup: conversation.conversationKind.isGroup,
                             mediaId: conversation.avatarMediaId, emoji: conversation.avatarEmoji,
                             serverURL: serverURL, tokens: tokens)
                    .overlay(alignment: .bottomTrailing) {
                        if let badge { ServerLetter(badge: badge).offset(x: 3, y: 3) }
                    }
                if let glyph = conversation.conversationKind.systemImage {
                    Image(systemName: glyph).font(.footnote).foregroundStyle(.secondary)
                }
                Text(conversation.title).lineLimit(1).foregroundStyle(Color.primary)
                Spacer(minLength: 8)
                if isSelected {
                    Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(ShareView.brand)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(conversation.title), \(conversation.conversationKind.accessibilityLabel)")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

/// A server's letter on its colour, small, on the corner of a conversation's avatar.
private struct ServerLetter: View {
    let badge: ServerBadge

    var body: some View {
        let rgb = RGB(hex: badge.color) ?? RGB(red: 0.14, green: 0.31, blue: 1)
        ZStack {
            Circle().fill(Color(.sRGB, red: rgb.red, green: rgb.green, blue: rgb.blue))
            Text(verbatim: badge.letter).font(.system(size: 9, weight: .bold, design: .rounded)).foregroundStyle(.white)
        }
        .frame(width: 16, height: 16)
        .accessibilityLabel(badge.shortName)
    }
}

/// The conversation's photo (`GET /media/{id}/thumb`, with the token), else the group's emoji, else initials or the
/// group symbol.
private struct RemoteAvatar: View {
    let name: String
    let isGroup: Bool
    let mediaId: String?
    let emoji: String?
    let serverURL: URL?
    let tokens: TokenStore
    @State private var image: PlatformImage?

    private let size: CGFloat = 40

    var body: some View {
        ZStack {
            Circle().fill(ShareView.brand.opacity(0.15))
            if let image {
                Image(platformImage: image).resizable().scaledToFill()
            } else if isGroup, let emoji {
                // One line, shrunk to fit: the server accepts up to 16 characters, not only one emoji.
                Text(verbatim: emoji).font(.system(size: size * 0.55)).lineLimit(1).minimumScaleFactor(0.3)
            } else if isGroup {
                Image(systemName: "person.2.fill").font(.system(size: size * 0.38))
            } else {
                Text(Self.initials(name)).font(.system(size: size * 0.4, weight: .semibold, design: .rounded))
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
        .task(id: mediaId) { await load() }
    }

    private func load() async {
        guard let mediaId, let serverURL else { return }
        let request = MediaAuth.authorize(URLRequest(url: MediaAuth.url(baseURL: serverURL, mediaId: mediaId, thumbnail: true)),
                                          baseURL: serverURL, token: tokens.token())
        guard let (data, response) = try? await URLSession.bijeNoCache.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return }
        image = PlatformImage(data: data)
    }

    static func initials(_ name: String) -> String {
        let letters = name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined()
        return letters.isEmpty ? "?" : letters.uppercased()
    }
}

extension Image {
    init(platformImage: PlatformImage) {
        #if os(iOS)
        self.init(uiImage: platformImage)
        #else
        self.init(nsImage: platformImage)
        #endif
    }
}
