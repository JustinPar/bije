import Foundation

/// What « Prendre une photo » does for the camera permission (mirrors `AVAuthorizationStatus`).
public enum CameraAccess: Equatable, Sendable {
    case notDetermined
    case authorized
    case denied
    case restricted

    public enum Step: Equatable, Sendable {
        /// Open the camera.
        case open
        /// Ask for the permission first (the system alert, with `NSCameraUsageDescription`).
        case ask
        /// Refused (by the user or a restriction): explain how to allow it, with a link to Réglages.
        case explainDenied
    }

    public static func step(for access: CameraAccess) -> Step {
        switch access {
        case .authorized: .open
        case .notDetermined: .ask
        case .denied, .restricted: .explainDenied
        }
    }
}
