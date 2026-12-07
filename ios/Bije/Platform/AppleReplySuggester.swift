import BijeKit
#if os(macOS) && canImport(FoundationModels)
import FoundationModels
#endif

/// The on-device model behind reply suggestions (Mac only, macOS 26 with Apple Intelligence).
/// Nil / false everywhere else, the iPhone included.
enum LocalReplyModel {
    static var isAvailable: Bool {
        #if os(macOS) && canImport(FoundationModels)
        if #available(macOS 26, *) { return SystemLanguageModel.default.availability == .available }
        #endif
        return false
    }

    static func makeSuggester() -> ReplySuggester? {
        #if os(macOS) && canImport(FoundationModels)
        if #available(macOS 26, *), isAvailable { return AppleReplySuggester() }
        #endif
        return nil
    }

    @MainActor private static var center: ReplySuggestionCenter?

    /// The app's one suggestion center, shared by every conversation (its cache and dismissals outlive the
    /// conversation view), made on first use. Nil without the on-device model, so never on the iPhone.
    @MainActor static func sharedCenter() -> ReplySuggestionCenter? {
        if let center { return center }
        guard let suggester = makeSuggester() else { return nil }
        let made = ReplySuggestionCenter(suggester: suggester)
        center = made
        return made
    }
}

#if os(macOS) && canImport(FoundationModels)
@available(macOS 26, *)
@Generable
private struct Reply {
    @Guide(description: "La réponse, une phrase")
    var text: String
}

/// A fresh session per request; any error (guardrails, context too long) is rethrown, the center swallows it.
@available(macOS 26, *)
struct AppleReplySuggester: ReplySuggester {
    func suggest(instructions: String, prompt: String) async throws -> String {
        let session = LanguageModelSession(instructions: instructions)
        let response = try await session.respond(to: prompt, generating: Reply.self)
        return response.content.text
    }
}
#endif
