import Foundation

/// Why a voice message's audio could not be loaded.
public enum VoiceAudioError: Error, Equatable, Sendable {
    /// 410: the server deleted the file (`VOICE_AUDIO_RETENTION_DAYS`).
    case expired
    /// No network, or any other answer.
    case download
}

/// The audio of a voice message (#14): `GET /media/{id}` with the Bearer header, written once to
/// `cache` so that listening again needs no network. At most about 2 MB (5 minutes at 48 kbit/s).
public enum VoiceAudio {
    /// Where the files live by default: the caches directory (the system may reclaim it).
    public static var defaultCache: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("voice", isDirectory: true)
    }

    /// One server's files (one account per server, multi-server rule 13): its logout deletes only these.
    public static func cache(for server: URL) -> URL {
        defaultCache.appendingPathComponent(ServerKey.folderName(server), isDirectory: true)
    }

    /// Deletes every downloaded voice file: other people's voices must not outlive the session.
    public static func clearCache(_ cache: URL = defaultCache) {
        try? FileManager.default.removeItem(at: cache)
    }

    /// Server ids are UUIDs; anything else never reaches a file name or a URL.
    static func isValid(mediaId: String) -> Bool {
        !mediaId.isEmpty && mediaId.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }

    public static func load(mediaId: String, baseURL: URL, token: String?, cache: URL,
                            session: URLSession = .shared) async throws -> URL {
        guard isValid(mediaId: mediaId) else { throw VoiceAudioError.download }
        let file = cache.appendingPathComponent("\(mediaId).m4a")
        if FileManager.default.fileExists(atPath: file.path) { return file }
        let request = MediaAuth.authorize(URLRequest(url: MediaAuth.url(baseURL: baseURL, mediaId: mediaId, thumbnail: false)),
                                          baseURL: baseURL, token: token)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw VoiceAudioError.download
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 410 { throw VoiceAudioError.expired }
        guard (200..<300).contains(status), !data.isEmpty else { throw VoiceAudioError.download }
        do {
            try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
            #if os(iOS)
            try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            #else
            try data.write(to: file, options: .atomic)
            #endif
        } catch {
            throw VoiceAudioError.download
        }
        return file
    }
}
