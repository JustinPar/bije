import Foundation

/// The server itself (multi-server spec `2026-12-27-multi-server-design.md`): who I am there, its appearance, and
/// « Mon serveur » for its administrator.
extension LiveSession {
    /// `GET /users/me`: my profile and `server_admin`. Stores my user.
    public func loadMe() async throws -> MeDTO {
        let me = try await api.me()
        guard !stopped else { return me }
        try? store.save(users: [me.user], generation: generation)
        return me
    }

    /// `GET /server/info`; nil from a server older than it (404), which then has its host as name and no logo.
    public func loadServerInfo() async throws -> ServerInfoDTO? {
        do {
            return try await api.serverInfo()
        } catch let error as APIError where error.status == 404 {
            return nil
        }
    }

    /// « Mon serveur »: name, short name, colour. 403 `forbidden` when I am not (any more) its administrator.
    public func updateServerInfo(_ change: ServerInfoChange) async throws -> ServerInfoDTO {
        try await api.updateServerInfo(change)
    }

    /// « Choisir une photo »: cropped square, 512 px, uploaded as an avatar, then made the server's logo.
    public func setServerIcon(_ original: Data) async throws -> ServerInfoDTO {
        let prepared = try await Task.detached(priority: .userInitiated) {
            try ImagePreparer.prepareSquare(original, side: 512)
        }.value
        let upload = try await api.uploadMedia(prepared.jpeg, purpose: .avatar) { _ in }
        return try await api.setServerIcon(mediaId: upload.id)
    }

    /// « Retirer ».
    public func removeServerIcon() async throws -> ServerInfoDTO {
        try await api.removeServerIcon()
    }
}
