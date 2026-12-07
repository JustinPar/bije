import Foundation

/// « Enregistrer la photo » (#93): which messages offer it, and the name of the saved file. The bytes
/// are those of `GET /media/{id}`: a JPEG, or the GIF or WebP kept as is (#13).
public enum SavedPhoto {
    /// `Bije-2026-10-12-163005.jpg`, `.gif` or `.webp` after the stored type (#13): the message's date in local
    /// time (the moment of saving for a profile photo, which has no message).
    public static func fileName(for date: Date, timeZone: TimeZone = .current, mime: String? = nil) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        let ext = switch mime ?? "" {
        case "image/gif": "gif"
        case "image/webp": "webp"
        default: "jpg"
        }
        return "Bije-\(formatter.string(from: date)).\(ext)"
    }

    /// The photo a message's menu can save: a photo message, not deleted, already uploaded.
    public static func mediaId(of message: MessageRecord) -> String? {
        guard message.kind == "image", !message.isDeleted else { return nil }
        return message.mediaId
    }
}

/// Why a photo could not be saved.
public enum SavedPhotoError: Error, Equatable, Sendable {
    /// `GET /media/{id}` failed (no network, photo gone).
    case download
    /// The iPhone's Photos access for adding was refused.
    case photosAccessDenied
}
