import BijeKit
import Nuke
import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import Photos
import UIKit
#endif

/// « Enregistrer la photo » (#93): the photo's bytes (`GET /media/{id}`, a JPEG, as sent) go to the
/// Photos library on the iPhone, and to a file the user places with a save panel on the Mac.
@MainActor
enum PhotoSaver {
    enum Outcome { case savedToPhotos, savedToFile, cancelled }

    /// The Mac's item opens a save panel, hence the ellipsis.
    #if os(iOS)
    static let actionTitle = "Enregistrer la photo"
    #else
    static let actionTitle = "Enregistrer la photo…"
    #endif
    static let systemImage = "square.and.arrow.down"

    static func save(mediaId: String, fileName: String, mime: String? = nil, baseURL: URL) async throws -> Outcome {
        #if os(iOS)
        let data = try await data(mediaId: mediaId, baseURL: baseURL)
        guard await requestAddAccess() else { throw SavedPhotoError.photosAccessDenied }
        try await addToPhotos(data, fileName: fileName, mime: mime)
        return .savedToPhotos
        #else
        let panel = NSSavePanel()
        panel.nameFieldStringValue = fileName
        panel.allowedContentTypes = [UTType(mimeType: mime ?? "image/jpeg") ?? .jpeg]
        panel.canCreateDirectories = true
        guard await panel.begin() == .OK, let url = panel.url else { return .cancelled }
        let data = try await data(mediaId: mediaId, baseURL: baseURL)
        try data.write(to: url, options: .atomic)
        return .savedToFile
        #endif
    }

    #if os(iOS)
    /// The permission to add to Photos: asked the first time (the system remembers the answer), then read. False
    /// when refused.
    static func requestAddAccess() async -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        return status == .authorized || status == .limited
    }

    /// « Enregistrer les photos reçues » (spec 2026-10-20-media-links-files-design.md): never asks for the
    /// permission; without it, nothing is saved. Returns whether the photo went to Photos.
    static func saveReceived(_ photo: AutoSavePhoto, baseURL: URL) async -> Bool {
        let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        guard status == .authorized || status == .limited else { return false }
        do {
            try await saveToPhotos(mediaId: photo.mediaId, fileName: SavedPhoto.fileName(for: photo.date, mime: photo.mime),
                                   mime: photo.mime, baseURL: baseURL)
            return true
        } catch {
            return false
        }
    }

    /// Downloads one photo and adds it to Photos, the permission already given (several photos saved at once ask
    /// for it once).
    static func saveToPhotos(mediaId: String, fileName: String, mime: String?, baseURL: URL) async throws {
        let data = try await data(mediaId: mediaId, baseURL: baseURL)
        try await addToPhotos(data, fileName: fileName, mime: mime)
    }

    private static func addToPhotos(_ data: Data, fileName: String, mime: String?) async throws {
        do {
            try await addToPhotos(data, fileName: fileName)
        } catch where mime == "image/webp" {
            // Photos may refuse an animated WebP: it goes as the animated GIF made from it (#13).
            guard let gif = AnimatedImageConverter.gif(fromAnimatedWebP: data) else { throw error }
            let name = (fileName as NSString).deletingPathExtension + ".gif"
            try await addToPhotos(gif, fileName: name)
        }
    }

    private static func addToPhotos(_ data: Data, fileName: String) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            let options = PHAssetResourceCreationOptions()
            options.originalFilename = fileName
            PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: options)
        }
    }
    #endif

    /// Through the image pipeline: its loader adds the token, and a photo already shown comes from the cache.
    nonisolated static func data(mediaId: String, baseURL: URL) async throws -> Data {
        let url = MediaAuth.url(baseURL: baseURL, mediaId: mediaId, thumbnail: false)
        do {
            return try await ImagePipeline.shared.data(for: ImageRequest(url: url)).0
        } catch {
            throw SavedPhotoError.download
        }
    }
}

#if os(macOS)
/// The type a dragged image is exported as: JPEG for a photo, GIF or WebP for an animated image (#13).
protocol DraggedImageKind { static var contentType: UTType { get } }
enum DraggedJPEG: DraggedImageKind { static var contentType: UTType { .jpeg } }
enum DraggedGIF: DraggedImageKind { static var contentType: UTType { .gif } }
enum DraggedWebP: DraggedImageKind { static var contentType: UTType { .webP } }

/// A photo dragged out of the app (Finder, desktop, another app) lands as `Bije-….jpg` (`.gif`, `.webp`).
struct DraggedPhoto<Kind: DraggedImageKind>: Transferable {
    let mediaId: String
    let fileName: String
    let baseURL: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: Kind.contentType) { photo in
            let data = try await PhotoSaver.data(mediaId: photo.mediaId, baseURL: photo.baseURL)
            // One folder per drag: the file keeps its name even when the same photo is dragged twice.
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent(photo.fileName)
            try data.write(to: file)
            return SentTransferredFile(file)
        }
        .suggestedFileName { $0.fileName }
    }
}
#endif

extension View {
    /// The Mac: the photo can be dragged out of the app, as the file it is. Nothing on the iPhone.
    @ViewBuilder func photoDrag(mediaId: String, date: Date?, mime: String? = nil, baseURL: URL?) -> some View {
        #if os(macOS)
        if let baseURL {
            let name = SavedPhoto.fileName(for: date ?? .now, mime: mime)
            let preview = MediaImage(mediaId: mediaId, contentMode: .fit).frame(maxWidth: 160, maxHeight: 160)
            switch mime {
            case "image/gif": draggable(DraggedPhoto<DraggedGIF>(mediaId: mediaId, fileName: name, baseURL: baseURL)) { preview }
            case "image/webp": draggable(DraggedPhoto<DraggedWebP>(mediaId: mediaId, fileName: name, baseURL: baseURL)) { preview }
            default: draggable(DraggedPhoto<DraggedJPEG>(mediaId: mediaId, fileName: name, baseURL: baseURL)) { preview }
            }
        } else {
            self
        }
        #else
        self
        #endif
    }

    /// « Photo enregistrée » at the bottom for two seconds after a photo went to the Photos library.
    func photoSavedBanner(_ isShown: Binding<Bool>) -> some View {
        savedBanner(Binding(get: { isShown.wrappedValue ? "Photo enregistrée" : nil },
                            set: { if $0 == nil { isShown.wrappedValue = false } }))
    }

    /// `text` at the bottom for two seconds (« Photo enregistrée », « 3 photos enregistrées », « ⏰ Rappel programmé
    /// pour … »), then cleared. Without `systemImage`, the text alone (it carries its own emoji).
    func savedBanner(_ text: Binding<String?>, systemImage: String? = "checkmark.circle.fill",
                     identifier: String = "photoSaved.banner") -> some View {
        overlay(alignment: .bottom) {
            if let shown = text.wrappedValue {
                Group {
                    if let systemImage {
                        Label(shown, systemImage: systemImage)
                    } else {
                        Text(shown)
                    }
                }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, Theme.Spacing.l)
                .padding(.vertical, Theme.Spacing.s)
                .background(.regularMaterial, in: Capsule())
                .padding(.bottom, Theme.Spacing.xl)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .accessibilityIdentifier(identifier)
                .task(id: shown) {
                    try? await Task.sleep(for: .seconds(2))
                    guard !Task.isCancelled else { return }
                    withAnimation { text.wrappedValue = nil }
                }
            }
        }
        .animation(.default, value: text.wrappedValue)
    }

    /// Turning on « Enregistrer les photos reçues » without the permission to add to Photos: the setting stays (it is
    /// the account's), nothing saves until it is allowed, and this says how. The iPhone only: the Mac never saves on
    /// its own.
    func photosAccessAlert(_ isPresented: Binding<Bool>) -> some View {
        #if os(iOS)
        alert("Accès à Photos refusé", isPresented: isPresented) {
            Button("Ouvrir les Réglages") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            Button("OK", role: .cancel) {}
        } message: {
            Text(SavePhotos.accessHint)
        }
        #else
        self
        #endif
    }
}
