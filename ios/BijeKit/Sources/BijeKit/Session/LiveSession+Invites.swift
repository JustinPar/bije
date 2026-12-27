import Foundation

/// « Inviter quelqu'un » (spec docs/superpowers/specs/2026-12-27-one-click-server-design.md): any person creates
/// links for others to join this server. Read from the server each time, never kept on the device. A server older
/// than the feature: `InviteFailure.unsupported`.
extension LiveSession {
    /// « Créer le lien »: 1 or 10 sign-ups, 7 days.
    public func createInvite(for audience: Invites.Audience) async throws -> InviteDTO {
        do {
            return try await api.createInvite(audience.request)
        } catch let error as APIError where error.status == 400 {
            throw InviteFailure.tooMany
        } catch let error where Invites.isUnsupported(error) {
            throw InviteFailure.unsupported
        }
    }

    /// « Invitations en cours »: my active invitations, the most recent first.
    public func loadInvites() async throws -> [InviteDTO] {
        do {
            return try await api.invites()
        } catch let error where Invites.isUnsupported(error) {
            throw InviteFailure.unsupported
        }
    }

    /// « Retirer »: the link stops working. One already used up, expired or gone (404) is gone all the same.
    public func revokeInvite(code: String) async throws {
        do {
            try await api.revokeInvite(code: code)
        } catch let error as APIError where error.status == 404 {
            return
        }
    }

    /// Whether « Réglages » offers « Inviter quelqu'un »: false only when the server answered that it has no
    /// invitations (offline or any other failure: offered, the screen says what is wrong).
    public func invitesSupported() async -> Bool {
        do {
            _ = try await api.invites()
            return true
        } catch {
            return !Invites.isUnsupported(error)
        }
    }
}
