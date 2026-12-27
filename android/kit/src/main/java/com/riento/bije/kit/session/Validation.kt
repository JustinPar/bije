package com.riento.bije.kit.session

import com.riento.bije.kit.media.AnimatedImageException
import com.riento.bije.kit.net.ApiError
import com.riento.bije.kit.presentation.GifText
import com.riento.bije.kit.presentation.SavedPhotoError
import java.text.BreakIterator

/** Characters as a person counts them (Swift's `String.count`): grapheme clusters. */
fun String.graphemeCount(): Int {
    val it = BreakIterator.getCharacterInstance()
    it.setText(this)
    var count = 0
    while (it.next() != BreakIterator.DONE) count++
    return count
}

/** Client-side checks mirroring the server rules (API contract section 1), with a French message. */
object OnboardingValidation {
    fun displayNameError(name: String): String? {
        val trimmed = name.trim()
        return when {
            trimmed.isEmpty() -> "Choisis un nom."
            trimmed.graphemeCount() > 40 -> "40 caractères maximum pour le nom."
            trimmed.contains("@") -> "Le nom ne peut pas contenir « @ »."
            trimmed.any { Character.getType(it) == Character.CONTROL.toInt() } -> "Le nom contient un caractère invalide."
            else -> null
        }
    }

    fun passwordError(password: String): String? = if (password.graphemeCount() < 8) "8 caractères minimum pour le mot de passe." else null
}

sealed class OnboardingError(message: String) : Exception(message) {
    data object InvalidInvite : OnboardingError("invalid invite")

    /** The « Adresse du serveur » is not an `http(s)://host[:port]` address. */
    data object InvalidServerUrl : OnboardingError("invalid server url")

    /** No server: a login, or a bare invite code without « Adresse du serveur » (#5). */
    data object MissingServerUrl : OnboardingError("missing server url")
}

/** The server is older than the feature (mixed versions during a rollout). */
sealed class FeatureUnavailable(message: String) : Exception(message) {
    data object MessageStyle : FeatureUnavailable("message style")
    data object QuickReactions : FeatureUnavailable("quick reactions")
    data object GroupPhoto : FeatureUnavailable("group photo")
    data object GroupEmoji : FeatureUnavailable("group emoji")
    data object GroupAbout : FeatureUnavailable("group about")
    data object GroupVisibility : FeatureUnavailable("group visibility")
    data object GroupRoles : FeatureUnavailable("group roles")
    data object Stats : FeatureUnavailable("stats")
    data object Settings : FeatureUnavailable("settings")
    data object MarkUnread : FeatureUnavailable("mark unread")
    data object AiMemory : FeatureUnavailable("ai memory")
    data object SharedMedia : FeatureUnavailable("shared media")
    data object AgentsBlock : FeatureUnavailable("agents block")
    data object Nickname : FeatureUnavailable("nickname")
    data object MessageSearch : FeatureUnavailable("message search")
    data object AskAi : FeatureUnavailable("ask ai")
    data object Blocks : FeatureUnavailable("blocks")
}

class ImagePreparationException(val unreadable: Boolean) : Exception(if (unreadable) "unreadable" else "encoding failed")

/** French text for any error an action can throw. Branches on the stable `code`, never on the server's English message. */
object UserFacingError {
    fun message(error: Throwable): String = when (error) {
        is FeatureUnavailable -> when (error) {
            FeatureUnavailable.Stats -> "Ton serveur ne propose pas encore les stats."
            FeatureUnavailable.MarkUnread -> "Ton serveur ne propose pas encore « Marquer comme non lu »."
            FeatureUnavailable.SharedMedia -> "Ton serveur ne propose pas encore « Médias, liens et fichiers »."
            FeatureUnavailable.Nickname -> "Ton serveur ne propose pas encore les surnoms."
            FeatureUnavailable.MessageSearch -> com.riento.bije.kit.presentation.MessageSearch.UNAVAILABLE
            FeatureUnavailable.AskAi -> com.riento.bije.kit.presentation.AskAi.Failure.NOT_ON_SERVER.text
            FeatureUnavailable.Blocks -> com.riento.bije.kit.presentation.Blocking.UNAVAILABLE
            else -> "Le serveur ne gère pas encore ce réglage. Réessaie après sa mise à jour."
        }
        is OnboardingError -> when (error) {
            OnboardingError.InvalidInvite -> "Colle le lien d'invitation complet ou le code de 16 caractères."
            OnboardingError.InvalidServerUrl -> "Adresse du serveur invalide."
            OnboardingError.MissingServerUrl -> "Indique l'adresse du serveur."
        }
        is SavedPhotoError -> when (error) {
            SavedPhotoError.Download -> "Impossible de récupérer la photo. Vérifie ta connexion."
            SavedPhotoError.StorageDenied -> "Autorise Bije à enregistrer des photos dans les réglages, puis réessaie."
        }
        is ShareRefusal -> error.text
        is TranslationRefusal -> error.text
        is com.riento.bije.kit.accounts.AlreadyAddedException -> "Tu as déjà un compte sur ${error.account.serverName}"
        is com.riento.bije.kit.accounts.AccountLimitException ->
            "Tu as déjà ${com.riento.bije.kit.accounts.Accounts.LIMIT} serveurs. Retires-en un pour en ajouter un autre."
        is com.riento.bije.kit.accounts.InvalidInviteException -> com.riento.bije.kit.accounts.InvalidInviteException.TEXT
        is BijouError -> when (error) {
            BijouError.Closed -> com.riento.bije.kit.presentation.BijouRules.CLOSED
            BijouError.Ended -> com.riento.bije.kit.presentation.BijouRules.ENDED
            BijouError.Unavailable -> com.riento.bije.kit.presentation.BijouRules.UNAVAILABLE
            BijouError.Unsupported -> com.riento.bije.kit.presentation.BijouRules.UNSUPPORTED
        }
        is ImagePreparationException -> if (error.unreadable) "Impossible de lire cette photo." else "Impossible de préparer cette photo."
        is AnimatedImageException -> if (error.tooLarge) GifText.TOO_LARGE else GifText.TOO_WIDE
        is ApiError.Transport -> "Pas de connexion au serveur."
        is ApiError.Decoding -> "Réponse inattendue du serveur."
        is ApiError.Http -> when (error.code) {
            "invalid_invite" -> "Ce code d'invitation n'est pas valide ou a expiré."
            "invalid_credentials" -> "Nom ou mot de passe incorrect."
            "rate_limited" -> "Trop de tentatives. Réessaie dans une minute."
            "not_member" -> "Tu ne fais plus partie de cette conversation."
            "blocked" -> com.riento.bije.kit.presentation.Blocking.CANNOT_WRITE
            "not_admin" -> "Seul un administrateur du groupe peut faire ça."
            "forbidden" -> "Tu n'as pas le droit de faire ça."
            "not_author" -> "Tu ne peux modifier que tes propres messages."
            "media_too_large" -> "Photo trop lourde (20 Mo maximum)."
            "media_invalid" -> "Ce format de photo n'est pas accepté."
            "ai_unavailable" -> "L'IA est hors ligne."
            "ai_timeout" -> "L'IA a mis trop de temps à répondre."
            "bad_request" -> "Demande refusée par le serveur."
            else -> if (error.status >= 500) "Le serveur a un problème. Réessaie plus tard." else "Une erreur est survenue."
        }
        else -> "Une erreur est survenue."
    }

    /** The nickname sheet (#261): a taken or reserved nickname says so; the field limits prevent the other refusals. */
    fun nicknameMessage(error: Throwable): String =
        if (error is ApiError.Http && error.code == "bad_request" && error.serverMessage.contains("nickname already taken")) {
            "Ce surnom est déjà pris dans ce groupe."
        } else {
            message(error)
        }

    /** Registration: the only `bad_request` left after client-side checks is a taken name. */
    fun registrationMessage(error: Throwable): String =
        if (error is ApiError.Http && error.code == "bad_request") "Ce nom est déjà pris. Choisis-en un autre." else message(error)

    /**
     * Account deletion: the only 401 is a wrong password (the request goes without the session
     * hooks); a server older than the feature answers 405 (`PATCH /users/me` only).
     */
    fun deleteAccountMessage(error: Throwable): String = when {
        error is ApiError.Http && error.code == "invalid_credentials" -> "Mot de passe incorrect."
        error is ApiError.Http && error.status == 405 -> "Ton serveur ne permet pas encore de supprimer un compte. Réessaie après sa mise à jour."
        else -> message(error)
    }

    /** Message style: a `bad_request` is a refused style. */
    fun messageStyleMessage(error: Throwable): String =
        if (error is ApiError.Http && error.code == "bad_request") "Ces couleurs ne sont pas assez lisibles ensemble. Choisis-en d'autres."
        else message(error)
}
