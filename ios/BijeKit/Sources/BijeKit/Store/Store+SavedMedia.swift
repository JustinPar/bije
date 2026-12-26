import Foundation
import GRDB

/// « Déjà enregistrée » (spec 2026-10-20-media-links-files-design.md): the photos and files saved on this device,
/// by media id. Never sent anywhere; kept through a `sync_reset`, gone at logout (`wipeAll`).
extension Store {
    /// A save succeeded (menu, viewer, swipe, « Médias, liens et fichiers », or on its own): the mark shows from now on.
    /// Throws `StoreError.wiped` (and writes nothing) when `generation` is given and no longer current.
    public func markSaved(mediaId: String, generation: Int? = nil, at date: Date = Date()) throws {
        try writer.write { db in
            try checkGeneration(generation)
            // Saved again: the first time stays (and nothing changes for the observations).
            try db.execute(sql: "INSERT OR IGNORE INTO saved_media (media_id, saved_at) VALUES (?, ?)",
                           arguments: [mediaId, date])
        }
    }

    public func isSaved(mediaId: String) throws -> Bool {
        try reader.read { db in try Queries.isSaved(db, mediaId: mediaId) }
    }
}

extension Queries {
    public static func isSaved(_ db: Database, mediaId: String) throws -> Bool {
        try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM saved_media WHERE media_id = ?)",
                          arguments: [mediaId]) ?? false
    }

    /// The media saved on this device: all of them, or only those among `mediaIds`. Read inside a
    /// `ValueObservation`, so a screen follows each new save.
    public static func savedMediaIds(_ db: Database, among mediaIds: [String]? = nil) throws -> Set<String> {
        guard let mediaIds else { return Set(try String.fetchAll(db, sql: "SELECT media_id FROM saved_media")) }
        return Set(try String.fetchAll(db, sql: """
            SELECT media_id FROM saved_media WHERE media_id IN (\(databaseQuestionMarks(count: mediaIds.count)))
            """, arguments: StatementArguments(mediaIds)))
    }

    /// Of others' messages that just arrived by the sync (`SyncEngine.setOnIncoming`, never a snapshot), the photos
    /// that save themselves (`SavePhotos.autoSave`), and the videos (`SavePhotos.autoSaveVideo`, only when the device
    /// is on a network not charged by use, `unmetered`): by my settings, read now, and the messages as stored now
    /// (deleted since?). Once each, in arrival order. Never those of someone I blocked (#3).
    public static func autoSavePhotos(_ db: Database, among messages: [MessageDTO], me: String,
                                      unmetered: Bool = false) throws -> [AutoSavePhoto] {
        let mine = try Queries.settings(db)
        let blocked = Set(mine.blockedUserIds)
        let saved = try Queries.savedMediaIds(db, among: messages.compactMap(\.mediaId))
        var seen = Set<String>()
        var photos: [AutoSavePhoto] = []
        for incoming in messages where !blocked.contains(incoming.authorId) {
            let stored = try MessageRecord.fetchOne(db, key: incoming.id)
            let item = stored.map { SavePhotos.Item($0, me: me) } ?? SavePhotos.Item(incoming, me: me)
            guard let mediaId = stored?.mediaId ?? incoming.mediaId, !seen.contains(mediaId) else { continue }
            let conversation = mine.autoSavePhotos(in: incoming.conversationId)
            let isVideo = item.kind == "video"
            let saves = isVideo
                ? SavePhotos.autoSaveVideo(item, account: mine.autoSavePhotos, videos: mine.autoSaveVideos,
                                           conversation: conversation, unmetered: unmetered, saved: saved.contains(mediaId))
                : SavePhotos.autoSave(item, account: mine.autoSavePhotos, conversation: conversation,
                                      saved: saved.contains(mediaId))
            guard saves else { continue }
            seen.insert(mediaId)
            photos.append(AutoSavePhoto(mediaId: mediaId, messageId: incoming.id, conversationId: incoming.conversationId,
                                        date: incoming.createdAt,
                                        mime: isVideo ? VideoMessage.mime : (stored?.image ?? incoming.image)?.mime,
                                        isVideo: isVideo))
        }
        return photos
    }
}

/// A photo (or a video, #358) that saves itself (`Queries.autoSavePhotos`): what the app needs to save it like
/// « Enregistrer la photo » (`SavedPhoto.fileName(for: date, mime: mime)`) or « Enregistrer la vidéo ».
public struct AutoSavePhoto: Equatable, Sendable {
    public var mediaId: String
    public var messageId: String
    public var conversationId: String
    /// The message's date, which names the file.
    public var date: Date
    /// nil from servers older than #13: a JPEG. `video/mp4` for a video.
    public var mime: String?
    /// A video message: downloaded to a file, then added to Photos as a video.
    public var isVideo: Bool

    public init(mediaId: String, messageId: String, conversationId: String, date: Date, mime: String? = nil,
                isVideo: Bool = false) {
        self.mediaId = mediaId
        self.messageId = messageId
        self.conversationId = conversationId
        self.date = date
        self.mime = mime
        self.isVideo = isVideo
    }
}
