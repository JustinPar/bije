import BijeKit
import SwiftUI

/// Full-resolution photo (`GET /media/{id}`) of a message or an avatar: pinch to zoom where the fingers
/// are (#151), double tap, swipe down to close, « Enregistrer la photo » (#93); on the Mac the photo can
/// also be dragged out.
struct PhotoViewer: View {
    let mediaId: String
    /// The message's date, for the saved file's name; nil for a profile photo (the moment of saving).
    var date: Date?
    /// An animated image plays here and is saved as is (#13); nil for a photo or an avatar.
    var image: ImageDTO? = nil
    /// A message's photo was saved (to Photos, or to a file on the Mac): « Déjà enregistrée » (spec
    /// 2026-10-20-media-links-files-design.md). nil for a profile photo. The button stays: saving again is allowed.
    var onSaved: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.mediaBaseURL) private var baseURL
    @State private var error: String?
    @State private var saved = false
    /// The Mac gives the photo the focus at opening, so no button looks selected; Tab then
    /// walks to « Enregistrer » and « Fermer », drawn with a round ring (`ViewerButtonStyle`).
    @FocusState private var focus: Focus?
    private enum Focus { case photo, save, close }
    /// The photo's size once loaded, for the zoom.
    @State private var imageSize: CGSize?

    var body: some View {
        // The black fills behind the status bar but stays out of the layout: as a child of a stack
        // it stretched it under the Dynamic Island, where the buttons could not be reached.
        // Zoom where the fingers are, kept when they lift (#151); a pull down at ×1 closes.
        // The hosted photo does not inherit the environment: the media URL is passed on.
        ZoomableView(contentSize: imageSize, onPullDown: { dismiss() }) {
            Group {
                if image?.animated == true, let baseURL {
                    // A GIF always plays here, even with « Réduire les animations » (#13).
                    AnimatedImageView(source: .url(MediaAuth.url(baseURL: baseURL, mediaId: mediaId, thumbnail: false)),
                                      playing: true, contentMode: .fit, onImageSize: { imageSize = $0 }) {
                        MediaImage(mediaId: mediaId, thumbnail: true, contentMode: .fit)
                    }
                } else {
                    MediaImage(mediaId: mediaId, thumbnail: false, contentMode: .fit, onImageSize: { imageSize = $0 })
                }
            }
                .photoDrag(mediaId: mediaId, date: date, mime: image?.mime, baseURL: baseURL)
                .environment(\.mediaBaseURL, baseURL)
                .accessibilityLabel(image?.animated == true ? GifText.badge : "Photo")
                .accessibilityIdentifier("photoViewer.photo")
        }
            #if os(macOS)
            .focusable()
            .focusEffectDisabled()
            .focused($focus, equals: .photo)
            .defaultFocus($focus, .photo)
            #endif
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black.ignoresSafeArea())
            .overlay(alignment: .top) {
                HStack {
                    if baseURL != nil {
                        Button(action: save) { Image(systemName: PhotoSaver.systemImage) }
                            .buttonStyle(ViewerButtonStyle(isFocused: focus == .save))
                            .focused($focus, equals: .save)
                            .accessibilityLabel(PhotoSaver.actionTitle)
                            .accessibilityIdentifier("photoViewer.save")
                    }
                    Spacer()
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .buttonStyle(ViewerButtonStyle(isFocused: focus == .close))
                        .focused($focus, equals: .close)
                        .accessibilityLabel("Fermer")
                        .accessibilityIdentifier("photoViewer.close")
                }
                .focusEffectDisabled()
                .padding(.horizontal, Theme.Spacing.s)
                .padding(.top, Theme.Spacing.s)
            }
            .photoSavedBanner($saved)
            .errorAlert($error)
    }

    private func save() {
        guard let baseURL else { return }
        let fileName = SavedPhoto.fileName(for: date ?? .now, mime: image?.mime)
        run(reportingTo: $error) {
            let outcome = try await PhotoSaver.save(mediaId: mediaId, fileName: fileName, mime: image?.mime, baseURL: baseURL)
            if outcome != .cancelled { onSaved?() }
            if outcome == .savedToPhotos { saved = true }
        }
    }
}

#Preview("Photo") {
    PhotoViewer(mediaId: "media")
}

/// The viewers' round buttons (photos, videos): a white icon on a dark disc with a light ring, readable on a light
/// photo as on the black background; darker and brighter under the pointer (Mac) or the finger.
struct ViewerButtonStyle: ButtonStyle {
    var isFocused = false

    func makeBody(configuration: Configuration) -> some View {
        Label(configuration: configuration, isFocused: isFocused)
    }

    private struct Label: View {
        let configuration: ButtonStyleConfiguration
        let isFocused: Bool
        @State private var hovering = false

        var body: some View {
            let strong = hovering || configuration.isPressed
            configuration.label
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(Circle().fill(.black.opacity(strong ? 0.85 : 0.55)))
                .overlay(Circle().strokeBorder(.white.opacity(strong ? 0.8 : 0.35), lineWidth: 1))
                // Keyboard focus (Mac): a ring hugging the disc, instead of the system's square.
                .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: 2).padding(-3).opacity(isFocused ? 1 : 0))
                .scaleEffect(strong ? 1.08 : 1)
                .frame(width: Theme.Size.minTapTarget, height: Theme.Size.minTapTarget)
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.12), value: strong)
        }
    }
}
