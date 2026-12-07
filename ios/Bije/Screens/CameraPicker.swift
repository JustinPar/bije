import BijeKit
import SwiftUI
#if os(iOS)
import AVFoundation
import UIKit
import UniformTypeIdentifiers

/// The system camera (`UIImagePickerController`, source `.camera`), presented full screen. Calls
/// `onCapture` with the photo taken (« Utiliser la photo »), then closes; « Annuler » just closes.
/// With `onVideo`, the camera also films (spec 2026-11-12-video-messages-design.md): up to 5 minutes, the film handed
/// over as a file of the app's temporary folder, which the receiver owns.
/// Closes through the presenter's binding (`isPresented = false`).
struct CameraPicker: UIViewControllerRepresentable {
    @Binding var isPresented: Bool
    let onCapture: (UIImage) -> Void
    var onVideo: ((URL) -> Void)? = nil

    /// False on a device without a camera (and on simulators that report none).
    static var isAvailable: Bool {
        #if DEBUG
        if let forced = UITestHooks.cameraAvailability { return forced }
        #endif
        return UIImagePickerController.isSourceTypeAvailable(.camera)
    }

    static var access: CameraAccess {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: .authorized
        case .notDetermined: .notDetermined
        case .restricted: .restricted
        default: .denied
        }
    }

    static func requestAccess() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .video)
    }

    /// « Appareil photo » (« Prendre une photo » in the group's info): `open` once allowed (asked on first use; refused at the system prompt:
    /// nothing more to say), `explainDenied` once refused before.
    @MainActor static func requestOpen(open: @escaping @MainActor () -> Void, explainDenied: () -> Void) {
        // UI tests can show the menu without a camera (`-BijeUITestCamera YES`): never open a missing camera.
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else { return }
        switch CameraAccess.step(for: access) {
        case .open:
            open()
        case .ask:
            Task { @MainActor in
                if await requestAccess() { open() }
            }
        case .explainDenied:
            explainDenied()
        }
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        if onVideo != nil, UIImagePickerController.availableMediaTypes(for: .camera)?.contains(UTType.movie.identifier) == true {
            picker.mediaTypes = [UTType.image.identifier, UTType.movie.identifier]
            picker.videoQuality = .typeHigh
            // 5 minutes; `VideoMessage.maxMs` keeps a margin for rounding.
            picker.videoMaximumDuration = 300
        }
        picker.cameraCaptureMode = .photo
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        private let parent: CameraPicker

        init(_ parent: CameraPicker) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let movie = info[.mediaURL] as? URL, let onVideo = parent.onVideo {
                // The system deletes its file once the picker is gone: it is moved out first.
                if let kept = Self.keep(movie) { onVideo(kept) }
            } else if let image = info[.originalImage] as? UIImage {
                parent.onCapture(image)
            }
            parent.isPresented = false
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.isPresented = false
        }

        /// The film moved (else copied) to a file of its own in the app's temporary folder; nil when it cannot be.
        private static func keep(_ movie: URL) -> URL? {
            let ext = movie.pathExtension.isEmpty ? "mov" : movie.pathExtension
            let kept = FileManager.default.temporaryDirectory
                .appendingPathComponent("Captured-\(UUID().uuidString.lowercased()).\(ext)", isDirectory: false)
            do {
                try FileManager.default.moveItem(at: movie, to: kept)
            } catch {
                guard (try? FileManager.default.copyItem(at: movie, to: kept)) != nil else { return nil }
            }
            return kept
        }
    }
}

extension View {
    /// The camera full screen (`isPresented`) and the « refused » explanation (`denied`), shared by
    /// the composer and the group info.
    /// `onVideo`: the camera also films (the composer), and hands the film over.
    func cameraCapture(isPresented: Binding<Bool>, denied: Binding<Bool>,
                       onCapture: @escaping (UIImage) -> Void, onVideo: ((URL) -> Void)? = nil) -> some View {
        fullScreenCover(isPresented: isPresented) {
            CameraPicker(isPresented: isPresented, onCapture: onCapture, onVideo: onVideo)
                .ignoresSafeArea()
        }
        .alert("Accès à l'appareil photo refusé", isPresented: denied) {
            Button("Ouvrir les Réglages") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Pour prendre une photo, autorise Bije à utiliser l'appareil photo dans Réglages > Bije > Appareil photo.")
        }
    }
}
#else

/// The Mac has no camera picker: « Appareil photo » is never offered there.
enum CameraPicker {
    static var isAvailable: Bool { false }
    @MainActor static func requestOpen(open: @escaping @MainActor () -> Void, explainDenied: () -> Void) {}
}

extension View {
    func cameraCapture(isPresented: Binding<Bool>, denied: Binding<Bool>,
                       onCapture: @escaping (PlatformImage) -> Void, onVideo: ((URL) -> Void)? = nil) -> some View {
        self
    }
}
#endif
