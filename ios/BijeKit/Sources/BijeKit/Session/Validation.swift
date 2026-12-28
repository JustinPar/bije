import Foundation

/// Client-side checks mirroring the server rules (API contract section 1), so the user gets a
/// French message before any request.
public enum OnboardingValidation {
    public static func displayNameError(_ name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "Choisis un nom." }
        if trimmed.count > 40 { return "40 caractères maximum pour le nom." }
        if trimmed.contains("@") { return "Le nom ne peut pas contenir « @ »." }
        if trimmed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) {
            return "Le nom contient un caractère invalide."
        }
        return nil
    }

    public static func passwordError(_ password: String) -> String? {
        password.count < 8 ? "8 caractères minimum pour le mot de passe." : nil
    }
}

public enum OnboardingError: Error, Equatable {
    case invalidInvite
    /// The « Adresse du serveur » field is not an `http(s)://host[:port]` address (see `AppConfig`).
    case invalidServerURL
    /// No server (#5): a login, or a bare invite code, with the « Adresse du serveur » field empty.
    case missingServerURL
    /// I already have an account on that server (multi-server rule 1), refused before any request.
    case alreadyHaveAccount(serverName: String)
    /// 8 accounts already (multi-server rule 11).
    case accountLimit

    public static let accountLimitText = "Tu as déjà 8 serveurs. Retires-en un pour en ajouter un autre."

    public static func alreadyHaveAccountText(_ serverName: String) -> String {
        "Tu as déjà un compte sur \(serverName)"
    }
}

/// The server is older than the feature (mixed versions during a rollout).
public enum FeatureUnavailable: Error, Equatable, Sendable {
    case messageStyle
    case quickReactions
    case groupPhoto
    /// A group's emoji in place of a photo (2026-10-30).
    case groupEmoji
    case groupAbout
    /// Public groups (#15): the server created or left the group private.
    case visibility
    /// Admin and owner roles, and the role of new members (spec 2026-10-14-group-owner-roles-design.md).
    case groupRoles
    case settings
    case stats
    /// The AI memory (2026-10-15).
    case aiMemory
    /// « Médias, liens et fichiers » (2026-10-20).
    case sharedMedia
    /// Blocking external AI agents in a conversation (2026-10-20).
    case agentsBlock
    /// Message search (#31, 2026-11-05).
    case messageSearch
    /// « Demander à l'IA » in the search (2026-11-06).
    case askAI
    /// Reporting a message, blocking a person, the terms of use (#3, 2026-12-26).
    case moderation
}

/// French text for any error an action can throw. Branches on the stable `code`, never on the
/// server's English `message`.
public enum UserFacingError {
    public static func message(for error: Error) -> String {
        if let error = error as? FeatureUnavailable {
            switch error {
            case .messageStyle, .quickReactions, .groupPhoto, .groupEmoji, .groupAbout, .visibility, .groupRoles, .settings,
                 .aiMemory, .agentsBlock:
                return "Le serveur ne gère pas encore ce réglage. Réessaie après sa mise à jour."
            case .stats:
                return "Ton serveur ne propose pas encore les stats."
            case .sharedMedia:
                return "Ton serveur ne propose pas encore cette page. Réessaie après sa mise à jour."
            case .messageSearch:
                return MessageSearch.unavailable
            case .askAI:
                return AskAI.Failure.notSupported.text
            case .moderation:
                return "Ton serveur ne gère pas encore cette fonction. Réessaie après sa mise à jour."
            }
        }
        if let error = error as? OnboardingError {
            switch error {
            case .invalidInvite: return "Colle le lien d'invitation complet ou le code de 16 caractères."
            case .invalidServerURL: return "Adresse du serveur invalide."
            case .missingServerURL: return "Indique l'adresse de ton serveur Bije."
            case .alreadyHaveAccount(let name): return OnboardingError.alreadyHaveAccountText(name)
            case .accountLimit: return OnboardingError.accountLimitText
            }
        }
        if let error = error as? ShareRefusal {
            return error.text
        }
        if let error = error as? ReportFailure {
            return error.text
        }
        if let error = error as? InviteFailure {
            return error.text
        }
        if let error = error as? ImagePreparationError {
            return error == .unreadable ? "Impossible de lire cette photo." : "Impossible de préparer cette photo."
        }
        if let error = error as? AnimatedImageError {
            return error == .tooLarge ? GifText.tooLarge : GifText.tooWide
        }
        if let error = error as? FileAttachmentError {
            switch error {
            case .tooLarge: return "Ce fichier est trop gros : 25 Mo au plus."
            case .empty: return "Ce fichier est vide."
            case .unreadable: return "Impossible de lire ce fichier."
            }
        }
        if let error = error as? VideoMessageError {
            switch error {
            case .tooLong: return "Cette vidéo est trop longue : 5 minutes au plus."
            case .unreadable: return "Impossible de lire cette vidéo."
            case .tooLarge: return "Cette vidéo est trop lourde : 100 Mo au plus."
            case .preparationFailed: return "Impossible de préparer cette vidéo."
            }
        }
        if let error = error as? SavedPhotoError {
            switch error {
            case .download: return "Impossible de récupérer la photo. Vérifie ta connexion."
            case .photosAccessDenied: return "Autorise Bije à ajouter des photos dans Réglages, puis réessaie."
            }
        }
        if let error = error as? BijouError {
            switch error {
            case .closed: return "Ce Bijou n'accepte plus de réponses."
            case .ended: return "Ce Bijou est terminé ou annulé."
            case .unavailable: return "Ce Bijou n'est plus disponible."
            case .unsupported: return "Le serveur ne gère pas encore les Bijoux."
            }
        }
        guard let error = error as? APIError else { return "Une erreur est survenue." }
        switch error {
        case .transport:
            return "Pas de connexion au serveur."
        case .decoding:
            return "Réponse inattendue du serveur."
        case .http(let status, let code, _):
            switch code {
            case "invalid_invite": return "Ce code d'invitation n'est pas valide ou a expiré."
            case "invalid_credentials": return "Nom ou mot de passe incorrect."
            case "rate_limited": return "Trop de tentatives. Réessaie dans une minute."
            case "not_member": return "Tu ne fais plus partie de cette conversation."
            case "not_admin": return "Seul un administrateur du groupe peut faire ça."
            case "not_author": return "Tu ne peux modifier que tes propres messages."
            case "forbidden": return "Tu n'as pas le droit de faire ça."
            case "media_too_large": return "Photo trop lourde (20 Mo maximum)."
            case "media_invalid": return "Ce format de photo n'est pas accepté."
            case "ai_unavailable": return "L'IA est hors ligne."
            case "ai_timeout": return "L'IA a mis trop de temps à répondre."
            case "bad_request": return "Demande refusée par le serveur."
            // A direct conversation where one of us blocked the other (#3): never says who.
            case "blocked": return Blocking.cannotWriteText
            default: return status >= 500 ? "Le serveur a un problème. Réessaie plus tard." : "Une erreur est survenue."
            }
        }
    }

    /// Account deletion: the only 401 is a wrong password (the request goes without the session
    /// hooks); a server older than the feature answers 405 (`PATCH /users/me` only).
    public static func deleteAccountMessage(for error: Error) -> String {
        if let error = error as? APIError {
            if error.code == "invalid_credentials" { return "Mot de passe incorrect." }
            if error.status == 405 { return "Ton serveur ne permet pas encore de supprimer un compte. Réessaie après sa mise à jour." }
        }
        return message(for: error)
    }

    /// Registration: the only `bad_request` left after client-side checks is a taken name.
    public static func registrationMessage(for error: Error) -> String {
        if let error = error as? APIError, error.code == "bad_request" {
            return "Ce nom est déjà pris. Choisis-en un autre."
        }
        return message(for: error)
    }

    /// Adding a member (#3): 403 `blocked` when that person blocked me, said without telling it.
    public static func addMemberMessage(for error: Error) -> String {
        if let error = error as? APIError, error.code == "blocked" {
            return Blocking.cannotAddText
        }
        return message(for: error)
    }

    /// Joining a public group: 404 when it is no longer public (or no longer exists).
    public static func joinMessage(for error: Error) -> String {
        if let error = error as? APIError, error.status == 404 { return "Ce groupe n'est plus public." }
        return message(for: error)
    }

    /// Message style: the request carries nothing but the style, so a `bad_request` is a refused
    /// style, whether unreadable (400) or malformed (422, the server's JSON extractor).
    public static func messageStyleMessage(for error: Error) -> String {
        if let error = error as? APIError, error.code == "bad_request" {
            return "Ces couleurs ne sont pas assez lisibles ensemble. Choisis-en d'autres."
        }
        return message(for: error)
    }
}
