import Foundation

/// Reporting a message, blocking a person, the terms of use (#3, spec
/// docs/superpowers/specs/2026-12-26-report-block-design.md). A server older than the feature answers 404 on each
/// route: `FeatureUnavailable.moderation`.
extension LiveSession {
    /// « J'accepte » of the blocking sheet: `PUT /users/me/terms`, then my settings say so at once (the sheet goes
    /// without waiting for `settings.changed`).
    public func acceptTerms() async throws {
        do {
            try await api.acceptTerms()
        } catch let error as APIError where error.status == 404 {
            throw FeatureUnavailable.moderation
        }
        try store.setTermsAccepted(generation: generation)
    }

    /// Blocks (or unblocks) a person: shown at once (their messages hidden, the composer replaced), put back if the
    /// server refuses. `settings.changed` then brings my settings back from the server.
    public func setBlocked(_ blocked: Bool, userId: String) async throws {
        let previous = try await store.reader.read { db in try Queries.settings(db) }
        try store.setBlocked(userId, blocked, generation: generation)
        do {
            if blocked {
                try await api.blockUser(id: userId)
            } else {
                try await api.unblockUser(id: userId)
            }
        } catch {
            try? store.restoreSettings(previous, generation: generation)
            if let error = error as? APIError, error.status == 404 { throw FeatureUnavailable.moderation }
            throw error
        }
        // Unblocked: the composer of our direct conversation opens again, a refusal before is stale.
        if !blocked { writeRefusals.forgetAll() }
    }

    /// « Signaler »: the message goes to the server's operator with `reason` (trimmed, nil when blank, cut at 500
    /// code points); `alsoBlock` (« Bloquer aussi <nom> »), its author is blocked after. Throws only when the report
    /// itself failed: a block failing after it comes back in the outcome, so the report is never sent twice.
    @discardableResult
    public func report(messageId: String, reason: String, alsoBlock authorId: String?) async throws -> ReportOutcome {
        do {
            try await api.reportMessage(id: messageId, reason: Blocking.reason(reason))
        } catch let error as APIError where error.status == 404 {
            // Both a message the server no longer has and a route an older server lacks are `not_found`.
            throw ReportFailure.isMessageGone(error) ? ReportFailure.messageGone : FeatureUnavailable.moderation
        }
        guard let authorId else { return ReportOutcome() }
        do {
            try await setBlocked(true, userId: authorId)
            return ReportOutcome()
        } catch {
            return ReportOutcome(blockError: ReportOutcome.blockFailedText(UserFacingError.message(for: error)))
        }
    }
}
