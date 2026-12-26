# Fiche App Store : textes à coller

Limites d'App Store Connect entre parenthèses.

## Sous-titre (30 caractères)

```
Messagerie privée avec une IA
```

## Texte promotionnel (170 caractères)

```
Tes conversations de famille et d'amis, sur invitation, sans pub ni pistage. Écris @ia dans un groupe, ou demande le résumé de ce que tu as manqué.
```

## Description (4000 caractères)

```
Bije est une messagerie privée pour ta famille et tes amis. On y entre uniquement sur invitation : pas d'inconnus, pas de publicité, pas de pistage.

LES CONVERSATIONS
• Conversations à deux et groupes, texte et photos
• Réponses à un message, réactions avec n'importe quel emoji
• Modifier ou supprimer ses messages
• Accusés de lecture, « en train d'écrire », présence en ligne
• Mentions @ et mise en forme (gras, italique)
• Ouverture directe sur le premier message non lu
• Fonctionne hors ligne : les messages partent au retour du réseau

UNE IA DANS LE GROUPE
• Écris @ia dans un groupe : elle lit les derniers messages et répond dans la conversation
• Résumé des non-lus : l'IA te résume, à toi seul, ce que tu as manqué, sujet par sujet
• L'IA de Bije tourne sur un serveur privé : ce qu'elle lit n'est envoyé à aucun fournisseur d'IA
• Si tu le veux, branche ton propre assistant (Claude, ChatGPT…) sur ton compte, et déconnecte-le quand tu veux

À TON STYLE
• Couleurs et police de tes bulles
• Réactions rapides personnalisables, pour toi, une conversation ou tout un groupe
• Tes statistiques et le classement du groupe

SUR TOUS TES APPAREILS
Bije existe sur iPhone et sur Mac, et dans le navigateur.

Bije fonctionne uniquement sur invitation : demande un lien à quelqu'un qui l'utilise déjà.
```

## Mots-clés (100 caractères, séparés par des virgules, sans espace)

```
messagerie,chat,famille,amis,groupe,ia,résumé,privé,photos,invitation,discussion
```

## Notes de relecture pour Apple (en anglais)

```
Bije is a private, invite-only messenger for a family and friends group. New accounts can only be created from an invitation link, so please use this demo account:

Server: {{DEMO_SERVER}}
Name: Apple Review
Password: {{DEMO_PASSWORD}}

On the sign-in screen, choose "J'ai déjà un compte", enter the server address and these credentials. Bije is open source and each community runs its own server; the app connects to the server you choose. This demo server only holds fictitious accounts.

What to try:
- Open the group "Les copains": it opens on the first unread message.
- Type "@ia" followed by a question: the AI member answers in the conversation after a few seconds.
- Tap the summary button to get a private summary of unread messages.
- Settings > Supprimer mon compte deletes the account.
- Long-press another person's message > "Signaler" reports it (optional reason, option to also block the author). Long-press > "Bloquer <name>", or the person in Conversation info, blocks a user: they can no longer write to you privately or add you to a group, and their group messages are hidden. Settings > "Personnes bloquées" lists and unblocks them.
- Every user accepts the terms of use ("Conditions d'utilisation") when signing up, or once at next launch for older accounts: zero tolerance for objectionable content or abusive users.

Moderation: each report is posted at once to the server operator's private moderation group (push notification). The operator reviews it within 24 hours, removes the content and, if needed, removes the offending account. Objectionable content is also limited by design: accounts are invitation-only, and blocking hides a user's content.

Bije's built-in AI runs on the server operator's own machine (self-hosted open-weight model): it sends no message to a third-party AI provider. Separately, a user may choose to connect their own AI assistant (Claude, ChatGPT...) to their account through the Model Context Protocol. This is opt-in, done outside the app (the assistant opens a web page of the server that asks for the user's password and shows what the assistant will be able to read and do), disclosed in the privacy policy, and the assistant then appears in Settings > Connected devices, where it can be disconnected. The app itself never sends data to a third-party AI.

Contact: https://justinpar.github.io/bije/support.html
```

« Settings > Supprimer mon compte » correspond à #86. Les lignes « Signaler » / « Bloquer » et la modération
décrivent #3, avec ses libellés réels.

À relire avant la prochaine soumission (agents IA, 2026-10-14) : la règle 5.1.2(i) d'Apple sur le partage de données
avec une IA tierce, et les étiquettes de confidentialité de la fiche. L'app ne partage rien elle-même ; c'est
l'utilisateur qui branche son assistant, depuis cet assistant, avec son mot de passe.

## Avant la prochaine soumission : la recherche de GIF (#13)

La recherche de GIF (Klipy) n'a aucun filtre de contenu (`content_filter=off`, voulu par l'admin) : elle peut
montrer du contenu pour adultes. Avant de soumettre la première version qui la contient :

- refaire le questionnaire de classification d'âge dans App Store Connect (probablement 17+ ou 18+) ;
- relire la règle 1.2 des App Review Guidelines (contenu venant de tiers), qui rejoint #87 (signaler et bloquer).
