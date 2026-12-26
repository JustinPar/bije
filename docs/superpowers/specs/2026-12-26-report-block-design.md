# Signaler un message, bloquer une personne, conditions d'utilisation

Date : 2026-12-26. Statut : livré (écarts et précisions en fin de document). Issue #3, bloquante pour l'App Store (règle 1.2 d'Apple, contenu créé par
les utilisateurs ; dossier `docs/app-store/README.md`). Serveur et quatre clients dans une même PR.

## Objectif

Apple demande, pour une app où les utilisateurs publient du contenu :

1. des conditions d'utilisation acceptées par chacun, sans tolérance pour les contenus inacceptables ni les
   comportements abusifs ;
2. un moyen de signaler un contenu, traité sous 24 h ;
3. un moyen de bloquer une personne ;
4. un moyen pour l'exploitant d'agir : retirer le contenu, exclure son auteur.

Bije n'a pas de rôle d'administrateur du serveur : l'exploitant agit par la ligne de commande (`server invite`,
`server alert-group`). On garde ce principe.

## Décisions

### 1. Conditions d'utilisation

- Une page **`conditions.html`**, servie par chaque serveur comme `confidentialite.html` (`web/public/`). Elle
  reprend la section « Contenus et comportements interdits » de `confidentialite.html`, et dit :
  - les contenus interdits (haine, harcèlement, menaces, contenus sexuels non consentis ou impliquant des mineurs,
    illégaux, spam) ;
  - aucune tolérance : un message signalé est examiné sous 24 h, retiré s'il enfreint les règles, et son auteur peut
    être exclu ;
  - comment signaler et bloquer.

  Le nom et le contact de l'exploitant deviendront configurables avec les autres pages légales (#5).
- **Inscription** : `POST /auth/register` (et `/web/auth/register`) accepte `accepted_terms: true`. Le serveur enregistre
  `users.terms_accepted_at`. Les apps affichent une case « J'accepte les conditions d'utilisation » (lien vers la page),
  et le bouton d'inscription reste grisé tant qu'elle n'est pas cochée.
  - L'API ne change que par ajout : le serveur **ne refuse pas** une inscription sans le champ (anciennes apps).
    Le compte a alors `terms_accepted_at` vide, comme les comptes existants, et passe par l'acceptation ci-dessous.
- **Comptes existants** : `GET /settings` et l'événement `settings.changed` ajoutent `terms_accepted: bool`. S'il est faux,
  l'app affiche une feuille bloquante « Conditions d'utilisation » (résumé, lien, bouton « J'accepte »), qui appelle
  `PUT /users/me/terms` et ne revient plus. Une seule acceptation par compte, valable sur tous ses appareils.
  - Pas de version des conditions pour l'instant : si le texte change beaucoup, on ajoutera une version.

### 2. Signaler un message

- Dans le menu d'un message, **« Signaler »**, pour tout message d'un autre, sauf les messages système (lignes
  « X a rejoint le groupe »). Les messages de l'IA et des agents se signalent aussi.
- Une feuille demande une raison facultative (500 caractères au plus) et propose **« Bloquer aussi <nom> »**
  (case, décochée), pour un auteur humain seulement.
- `POST /messages/{id}/report` `{ "reason": "…" | null }` → 204. Membre de la conversation obligatoire. Signaler deux
  fois le même message ne crée qu'un signalement (la raison est remplacée), toujours 204. Refusé (400) pour un message
  système ou un de mes messages.
- Table `reports` : `id`, `message_id`, `reporter_id`, `reason`, `created_at`, `resolved_at` ; unique
  (`message_id`, `reporter_id`).
- **Prévenir l'exploitant** : `bije_app` poste dans le **groupe de modération**, choisi par
  `server moderation-group <nom du groupe>` (mécanisme `group_setting`, comme `alert-group`). Ce groupe ne doit
  contenir que l'exploitant (et ses modérateurs) : le choisir fait partie de l'installation. Sans lui, le
  signalement est seulement enregistré et écrit dans les logs (`warn`), et le serveur le rappelle au démarrage.
  Pas de repli sur le groupe d'alerte, qui peut contenir d'autres personnes.
  - Le message : « 🚩 Signalement : Léa signale un message de Max dans « Les cousins » : « extrait… » (raison :
    « … »). Message n° `<id>`. » L'extrait fait 200 caractères au plus ; pour une photo, une vidéo ou un fichier,
    son type. Dans une conversation à deux : « … dans leur conversation à deux : … ». Un second signalement du
    même message par la même personne ne reposte rien.
  - Les membres de ce groupe reçoivent la notification habituelle : c'est le moyen de tenir les 24 h.
  - Le texte d'un message privé arrive ainsi chez l'exploitant : la politique de confidentialité le dit (« un message
    signalé est transmis à l'exploitant pour examen »).
- L'app confirme « Merci, le message a été signalé. » Le message reste affiché (sauf si l'auteur est bloqué).

### 3. Bloquer une personne

- **Où** : dans le menu d'un message (« Bloquer <nom> »), sur la fiche d'une personne (infos d'une conversation à
  deux, membre d'un groupe), et dans la feuille de signalement. Débloquer : même endroit, et Réglages → « Personnes
  bloquées » (liste, « Débloquer »).
- Seulement un compte humain qui n'est pas moi. L'IA, ses personnalités, `bije_app` et les agents ne se bloquent pas :
  pour eux, il existe déjà « Agents IA externes » et le choix de ne pas mentionner `@ia`.
- `PUT /users/{id}/block` et `DELETE /users/{id}/block` → 204, idempotents. Table `blocks` (`blocker_id`,
  `blocked_id`, `created_at`), clé (`blocker_id`, `blocked_id`).
- Les réglages (`GET /settings`, événement `settings.changed`) ajoutent `blocked_user_ids: [uuid]`, privé, sur tous mes
  appareils. La liste n'est jamais montrée à la personne bloquée.
- **Effets côté serveur** :
  - **Conversation à deux** : aucun des deux ne peut plus y écrire tant que le blocage dure, dans un sens comme dans
    l'autre. `POST /conversations/{id}/messages` répond 403 `blocked`. Mettre une réaction
    est refusé de la même façon (retirer une réaction déjà mise reste possible). L'historique reste.
    - Le message d'erreur ne dit pas qui a bloqué qui : chez l'un, l'app affiche « Tu as bloqué <nom>. » et un
      bouton « Débloquer » ; chez l'autre, « Tu ne peux pas écrire dans cette conversation. »
    - Créer la conversation à deux (`POST /conversations`, `direct`) reste possible : elle renvoie la conversation
      existante, où l'on ne peut pas écrire.
  - **Groupes** : le serveur ne change rien à ce que reçoit chacun : les autres membres voient toujours les deux
    personnes. Mais il **ne m'envoie plus de notification** pour les messages, réactions et mentions de quelqu'un que
    j'ai bloqué.
  - **Ajouter à un groupe** : quelqu'un que j'ai bloqué ne peut pas m'ajouter à un groupe (403 `blocked` sur
    l'ajout de membre ; à la création d'un groupe, je ne suis pas ajouté et la réponse le dit dans `skipped_member_ids`).
- **Effets côté app** :
  - Dans un groupe, un message d'une personne bloquée est remplacé par une ligne grise « Message d'une personne
    bloquée ». Un toucher l'affiche une fois, sans débloquer.
  - Ses réactions ne sont pas montrées, et elle n'apparaît plus dans la liste des personnes pour une nouvelle
    conversation ni dans les suggestions de mention.
  - La conversation à deux reste dans la liste. Sa zone de saisie est remplacée par le message ci-dessus et un bouton
    « Débloquer » (chez celui qui a bloqué).
  - Les compteurs de non-lus comptent encore ses messages de groupe. C'est un défaut connu, accepté pour cette
    version.

### 4. Agir pour l'exploitant

Trois commandes, à côté de `server invite` :

- `server reports` : les signalements non traités, du plus ancien au plus récent (date, qui signale, auteur,
  conversation, extrait, id du message).
- `server delete-message <id>` : retire le message comme s'il était effacé par son auteur (« Message supprimé »), et
  marque traités ses signalements.
- `server remove-user <nom>` (ou son id) : supprime le compte comme `DELETE /users/me` (appareils déconnectés, compte
  affiché « Compte supprimé », nom libéré). Les signalements en cours de ses messages sont marqués traités.

Ces commandes tournent dans un processus à part du serveur : elles écrivent en base et envoient les notifications
push (la commande attend leur envoi), mais ne réveillent pas les WebSocket du serveur en marche. Les apps ouvertes
voient le message retiré ou le compte supprimé à leur prochaine synchronisation.

`bije_app` confirme chaque action dans le groupe de modération (« ✅ Message n° … retiré. »). Une modération depuis
l'app (rôle d'exploitant) est hors sujet ici : elle viendra si un serveur auto-hébergé en a besoin.

## API

Ajouts seulement :

| Route | Corps | Réponse |
|---|---|---|
| `POST /auth/register`, `POST /web/auth/register` | `accepted_terms: bool` (facultatif) | inchangée |
| `PUT /users/me/terms` | aucun | 204 |
| `POST /messages/{id}/report` | `{ "reason": string \| null }` | 204 ; 400 message système ou à moi ; 403 `not_member` |
| `PUT /users/{id}/block`, `DELETE /users/{id}/block` | aucun | 204 ; 400 moi ou compte non humain ; 404 inconnu |
| `GET /settings` et événement `settings.changed` | `terms_accepted: bool`, `blocked_user_ids: [uuid]` | |
| Envoi, réaction, ajout de membre | | 403 avec le nouveau code d'erreur `blocked` |
| `POST /conversations` (`group`) | | `skipped_member_ids: [uuid]` |

Migration `0043_reports_blocks.sql` : `users.terms_accepted_at`, tables `reports` et `blocks`.

Contrat écrit, `contract/fixtures/` (`settings` et `conversation_with_members` avec les nouveaux champs) et
`contract/openapi.json` régénéré. Pas d'exemple `report` : la route répond 204, sans corps.

## Tests

- Serveur : signalement (doublon, message système, mon message, non-membre, message posté dans le groupe de
  modération, rien sans lui), blocage (403 `blocked` dans les deux sens en conversation à deux,
  rien de changé dans un groupe, pas de notification au bloqueur, ajout à un groupe refusé), acceptation des
  conditions (inscription avec et sans le champ, `PUT /users/me/terms`), les trois commandes.
- Clients : logique pure en TDD (masquage des messages et réactions d'une personne bloquée, filtre des listes de
  personnes, état de la zone de saisie), plus la feuille de signalement et la case d'inscription.

## Hors sujet

- Modération depuis l'app, rôle d'exploitant du serveur.
- Filtre automatique des contenus.
- Versions successives des conditions d'utilisation.
- Envoi d'un e-mail à l'exploitant (le serveur n'envoie pas d'e-mail ; le groupe de modération et ses notifications
  en tiennent lieu).

## Écarts et précisions (relecture du 2026-12-26)

Textes et comportements, identiques sur iPhone et Mac, web et Android :

- **Avis d'écriture refusée** : un refus `blocked` sans blocage de ma part affiche « Tu ne peux pas écrire dans
  cette conversation. » au-dessus d'une zone de saisie qui reste utilisable. L'app ne sait pas quand l'autre
  débloque : l'avis s'efface au prochain envoi réussi ou quand mes réglages changent.
- **`skipped_member_ids`** est lu mais jamais affiché : le montrer révélerait le blocage. Créer un groupe jetable
  permet tout de même de le deviner ; c'est accepté.
- **Personnes bloquées retirées de toutes les listes de personnes** : nouvelle conversation, ajout de membre,
  recherche de la liste des conversations, invités d'un Bijou (par personne et par groupe), mentions. Elles restent
  dans la liste des membres des infos, pour « Débloquer ».
- Pas de notification locale (navigateur, Mac) ni d'enregistrement automatique dans la galerie pour un message
  d'une personne bloquée.
- « Signaler » n'est proposé ni sur un message supprimé, ni sur un message pas encore envoyé.
- Bloquer depuis le menu ou les infos demande une confirmation (« Bloquer <nom> ? »). Le nom est le nom
  d'affichage du compte, pas le surnom du groupe.
- Face à un serveur trop ancien, les apps ne proposent ni Signaler, ni Bloquer, ni la feuille des conditions.

Serveur :

- Le blocage d'une conversation à deux couvre aussi la modification d'un message, le vote à un sondage, les rappels
  partagés (programmation et envoi) et les cartes Bijou qui y seraient postées. Retirer une réaction déjà mise, ou
  son vote, reste possible ; ajouter une option à un sondage est refusé. `/rappelperso` reste permis (il part dans
  « Toi »). Dans la discussion d'un Bijou, le refus `blocked` à l'ajout d'un membre n'est donné qu'à qui a le droit
  d'inviter (sinon `forbidden`).
- Les invités d'un Bijou qui ont bloqué son auteur sont ignorés sans rien dire, comme `skipped_member_ids`. Le push
  d'un rappel posté par bije_app au nom de quelqu'un ne va pas à ceux qui l'ont bloqué.
- Un compte supprimé ne se bloque pas (le déblocage reste possible).
- Pas d'exemple `report` dans `contract/fixtures/` : la route répond 204, sans corps.
- `server remove-user` accepte aussi l'id du compte. `delete-message` et `remove-user` tournent dans un processus
  séparé : les apps ouvertes voient le changement à leur prochaine synchronisation, pas instantanément. Un échec du
  message de confirmation n'annule pas l'action.

Limites connues : pas de limite de débit sur les signalements ; les non-lus comptent encore les messages de groupe
d'une personne bloquée.

