import Foundation

/// Saving photos (spec 2026-10-20-media-links-files-design.md): which photos save themselves as they arrive (the
/// phones only), what the message menu and the left swipe offer, and the texts of the settings. « Déjà
/// enregistrée » is this device's own (`Store.markSaved`). Shared cases: `contract/cases/save_photos.json`.
public enum SavePhotos {
    /// What the rules read of a message.
    public struct Item: Equatable, Sendable {
        public var kind: String
        public var fromMe: Bool
        public var deleted: Bool
        /// Uploaded: a photo still being sent has nothing to save yet.
        public var hasMedia: Bool
        /// A GIF or an animated WebP (#13); false for a photo, and when `image` is absent.
        public var animated: Bool

        public init(kind: String, fromMe: Bool, deleted: Bool, hasMedia: Bool, animated: Bool) {
            self.kind = kind
            self.fromMe = fromMe
            self.deleted = deleted
            self.hasMedia = hasMedia
            self.animated = animated
        }

        public init(_ message: MessageRecord, me: String) {
            self.init(kind: message.kind, fromMe: message.authorId == me, deleted: message.isDeleted,
                      hasMedia: message.mediaId != nil, animated: message.image?.animated == true)
        }

        public init(_ message: MessageDTO, me: String) {
            self.init(kind: message.kind, fromMe: message.authorId == me, deleted: message.deletedAt != nil,
                      hasMedia: message.mediaId != nil, animated: message.image?.animated == true)
        }
    }

    /// What swiping a bubble to the left does (iPhone).
    public enum SwipeLeft: Equatable, Sendable {
        /// Saves the photo (the download arrow).
        case save
        /// « Qui a lu » (the eye), as on every other bubble.
        case readers
    }

    /// `save_offer`: « Enregistrer la photo » in the message menu, and the left swipe.
    public struct Offer: Equatable, Sendable {
        public var menu: Bool
        public var swipeLeft: SwipeLeft

        public init(menu: Bool, swipeLeft: SwipeLeft) {
            self.menu = menu
            self.swipeLeft = swipeLeft
        }
    }

    /// `auto_save`: the conversation's choice (`conversation`) when I made one, else the account's; then a photo (not
    /// a GIF) from someone else, still there, uploaded, not already saved on this device (`saved`).
    public static func autoSave(_ item: Item, account: Bool, conversation: Bool?, saved: Bool) -> Bool {
        guard conversation ?? account else { return false }
        return item.kind == "image" && !item.deleted && item.hasMedia && !item.animated && !item.fromMe && !saved
    }

    /// `auto_save` of `contract/cases/videos.json` (#358): the photos' choice (the conversation's, else the
    /// account's) says yes, **and** the account's « Enregistrer aussi les vidéos (en Wi-Fi) » is on, **and** the
    /// device is on a network not charged by use (`unmetered`) as the video arrives; then a video from someone else,
    /// still there, uploaded, not already saved on this device. Off the Wi-Fi it is not saved later.
    public static func autoSaveVideo(_ item: Item, account: Bool, videos: Bool, conversation: Bool?, unmetered: Bool,
                                     saved: Bool) -> Bool {
        guard conversation ?? account, videos, unmetered else { return false }
        return item.kind == "video" && !item.deleted && item.hasMedia && !item.fromMe && !saved
    }

    /// `save_offer`. The menu: a photo or a GIF, still there, uploaded, not already saved on this device (the viewer
    /// keeps its button: saving again stays possible). The left swipe saves a photo the menu offers that someone else
    /// sent; on mine, « Qui a lu » stays the most useful.
    public static func offer(_ item: Item, saved: Bool) -> Offer {
        let menu = item.kind == "image" && !item.deleted && item.hasMedia && !saved
        return Offer(menu: menu, swipeLeft: menu && !item.fromMe ? .save : .readers)
    }

    // MARK: Texts

    /// The account's switch (Réglages) and the conversation's row (Infos): iPhone and Android only.
    public static let settingTitle = "Enregistrer les photos reçues"
    public static let settingHelp = "Les photos que les autres t'envoient vont dans Photos dès qu'elles arrivent. "
        + "Pas les GIF. Chaque conversation peut faire autrement, dans ses infos."
    /// The account's second switch, under the photos' (iPhone and Android only, #358).
    public static let videoSettingTitle = "Enregistrer aussi les vidéos (en Wi-Fi)"
    /// Turning it on without the permission to add to Photos: the setting stays, nothing saves until allowed.
    public static let accessHint = "Autorise Bije à ajouter des photos dans Réglages."
    /// The mark on a photo (bubble, « Médias ») and on a file (« Fichiers »).
    public static let savedPhotoLabel = "Déjà enregistrée"
    public static let savedFileLabel = "Déjà enregistré"

    /// The conversation's choice: the account's (nil), « Toujours » (true), « Jamais » (false).
    public enum Choice: Hashable, CaseIterable, Sendable {
        case account
        case always
        case never

        public init(_ value: Bool?) {
            if let value {
                self = value ? .always : .never
            } else {
                self = .account
            }
        }

        /// What `PUT /conversations/{id}/auto-save-photos` sends.
        public var value: Bool? {
            switch self {
            case .account: return nil
            case .always: return true
            case .never: return false
            }
        }

        /// « Par défaut (Non) » or « Par défaut (Oui) » after the account's setting, « Toujours », « Jamais ».
        public func title(account: Bool) -> String {
            switch self {
            case .account: account ? "Par défaut (Oui)" : "Par défaut (Non)"
            case .always: "Toujours"
            case .never: "Jamais"
            }
        }
    }
}

extension MessageRow {
    /// What the menu and the left swipe offer to save on this bubble (`SavePhotos.offer`).
    public var saveOffer: SavePhotos.Offer {
        SavePhotos.offer(SavePhotos.Item(kind: message.kind, fromMe: isMine, deleted: message.isDeleted,
                                         hasMedia: message.mediaId != nil, animated: message.image?.animated == true),
                         saved: isSaved)
    }
}
