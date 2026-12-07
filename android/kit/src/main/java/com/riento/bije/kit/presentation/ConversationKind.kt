package com.riento.bije.kit.presentation

import com.riento.bije.kit.model.Visibility

/**
 * The three sorts of conversation, as on Slack (#15): `#` before a public group's name in the list,
 * a lock before a private group's, nothing before a direct message (the person's avatar is enough).
 */
enum class ConversationKind(
    /** « Groupe public » in the group's info. */
    val label: String,
    /** What a screen reader says for the row: « groupe public », « groupe privé », « message direct ». */
    val spoken: String,
) {
    Direct("Message direct", "message direct"),
    PrivateGroup("Groupe privé", "groupe privé"),
    PublicGroup("Groupe public", "groupe public"),

    /** The discussion of a Bijou (`bijou_id`): a calendar icon instead of the lock, its title opens the Bijou. */
    Bijou("Discussion d'un Bijou", "discussion d'un Bijou");

    /** A private group and a Bijou's discussion have an icon before their name; the others are only said. */
    val hasIcon: Boolean get() = this == PrivateGroup || this == Bijou

    companion object {
        /** From the wire `kind`, `visibility` and `bijou_id`: only a group can be public or a Bijou's discussion. */
        fun of(kind: String, visibility: String, bijouId: String? = null): ConversationKind = when {
            kind != "group" -> Direct
            bijouId != null -> Bijou
            visibility == Visibility.PUBLIC -> PublicGroup
            else -> PrivateGroup
        }

        /** The sentence under the « Groupe public » switch and in the group's info. */
        fun visibilityHelp(isPublic: Boolean): String =
            if (isPublic) "Tout le monde sur Bije peut le trouver, le rejoindre et lire tout l'historique." else "Seules les personnes que tu ajoutes peuvent y entrer."

        /** In the group's info, for everyone but the owner. */
        const val VISIBILITY_OWNER_ONLY = "Seul le propriétaire du groupe peut changer sa visibilité."
    }
}
