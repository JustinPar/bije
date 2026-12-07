# Stats de réactions et roi de la conversation — design

Date : 2026-10-03. Validé en discussion avec Justin (brainstorming, approche 1 « le serveur calcule à la demande »).

## Intention

Rendre les réactions amusantes et visibles entre amis :

- **Public, par groupe** : une couronne 👑 sur le membre qui a reçu le plus de réactions depuis le début du groupe (sur les 7 derniers jours jusqu'au 2026-11-05), un classement dans les infos du groupe, et une ligne discrète quand la couronne change de tête.
- **Privé, par personne** : une page « Mes stats » avec ses chiffres, ses fans, ses emojis et son message star.

Critère de réussite : dans un groupe actif, chacun voit qui est le roi, peut consulter le classement, et retrouve ses propres stats ; les chiffres sont justes et rien de privé ne fuit vers les autres.

## Règles

- **Score** (couronne et classement) : nombre de réactions reçues sur ses messages, dans la conversation, depuis sa création (« depuis la nuit des temps »). Chaque réaction compte 1 (pas de pondération par emoji). Jusqu'au 2026-11-05, seules comptaient les réactions des 7 derniers jours glissants ; changé à la demande de Justin.
- Ne comptent pas : les réactions de l'auteur sur ses propres messages, les réactions sur les messages supprimés ou `system`, les réactions retirées (elles n'existent plus en base).
- **Couronne** : seulement dans les groupes (pas en conversation à deux). Le roi est le premier du classement s'il a au moins 1 réaction. L'IA (utilisateur `bot`) ne peut pas être roi ; ses réactions éventuelles comptent pour les autres.
- **Égalité** : le roi en place garde la couronne. Sans roi en place, la couronne va à celui qui a atteint ce score le premier (date de la dernière réaction qui l'a amené à ce score, la plus ancienne gagne).
- **Annonce** : quand le roi change vers un nouveau roi (pas quand il n'y a plus de roi), ligne `system` « 👑 X est le nouveau roi de la conversation », au plus une par 24 h et par conversation, jamais de push. Sans annonce dans les 24 h, le roi change quand même (seule l'annonce est limitée).
- Quelqu'un qui quitte le groupe sort du classement et perd la couronne au recalcul suivant (nouveau roi désigné sans annonce si dans la fenêtre de 24 h, sinon avec).
- Quelqu'un qui revient dans le groupe retrouve toutes ses réactions (rien n'est stocké à part : le score est recalculé depuis `reactions`). Décidé avec Justin le 2026-10-04.

## Serveur

### Données (migration additive)

- `conversations.king_user_id UUID NULL REFERENCES users(id) ON DELETE SET NULL`
- `conversations.king_announced_at TIMESTAMPTZ NULL`
- Index `reactions (created_at)` ; si utile pour les requêtes, index `messages (conversation_id, author_id)` (vérifier les index existants avant d'en ajouter).

Pas de table de compteurs : tout est calculé à la demande depuis `reactions` + `messages`.

### Module `stats`

Un seul module contient les règles ci-dessus (requêtes SQL) :

- `leaderboard(conversation_id) -> Vec<(user_id, score, reached_at)>` : membres humains actuels, triés par score décroissant puis `reached_at` croissant.
- `my_stats(user_id, period) -> MyStats` : chiffres de la période et de la période précédente de même longueur.

Périodes : `week` (7 jours glissants), `month` (mois calendaire en cours, période précédente = mois précédent), `all` (depuis le début, pas de période précédente).

### Routes

- `GET /conversations/{id}/leaderboard` : membres seulement (sinon 403 `not_member`, comme les autres routes de conversation via `authz::require_member`). Réponse : `{"since": …, "entries": [{"user_id", "score"}…], "king_user_id": … | null}` ; `since` est la date de création du groupe (avant le 2026-11-05 : maintenant moins 7 jours). Conversation à deux : 404 (pas de couronne en tête-à-tête ; l'app n'affiche pas la section). Décidé avec Justin le 2026-10-04.
- `GET /users/me/stats?period=week|month|all` : uniquement l'utilisateur courant. Réponse :
  - `received`, `given` (+ `received_previous`, `given_previous`, absents pour `all`) ;
  - `fans` : top 10 `{user_id, count}` des personnes qui réagissent le plus à mes messages (top 3 jusqu'au 2026-10-31) ;
  - `favorites` : top 10 `{user_id, count}` des personnes à qui je réagis le plus (idem) ;
  - `top_received_emoji`, `top_given_emoji` (ou null) ;
  - `star_message` : `{message_id, conversation_id, count}` ou null (mon message le plus réactionné sur la période) ;
  - `crowns` : liste des `conversation_id` où je suis roi.
  Toutes les conversations dont je suis membre comptent, y compris à deux. Les messages supprimés et `system` sont exclus.

### Couronne : tâche de fond

- Recalcul de la couronne d'un groupe : juste après chaque ajout ou retrait de réaction dans ce groupe (après commit), et une passe sur tous les groupes toutes les 15 minutes (un départ ou un message supprimé fait bouger les scores sans nouvelle réaction ; c'était aussi la fenêtre glissante avant le 2026-11-05). La passe reprend au démarrage du serveur.
- Dans une transaction : calcul du roi selon les règles ; si différent de `king_user_id`, mise à jour, événement `conversation.updated` (le DTO de conversation porte `king_user_id`), et si nouveau roi non nul et `king_announced_at` absent ou plus vieux que 24 h, insertion de la ligne `system` (même mécanisme que « X a rejoint », sans push) et mise à jour de `king_announced_at`.
- Rollback vers une release sans cette fonctionnalité : l'ancien binaire ignore les nouvelles colonnes, la couronne se fige, aucune erreur.

## App iPhone

- **Wire et stockage** : `king_user_id` décodé dans le DTO de conversation (absent = pas de roi) et stocké localement (migration GRDB additive), donc affiché hors ligne avec la dernière valeur connue.
- **Couronne** : petite 👑 en haut de l'avatar du roi à côté de ses messages dans le groupe, et à côté de son nom dans la liste des membres des infos du groupe.
- **Classement** : section « Classement — depuis le début » (« 7 derniers jours » avant le 2026-11-05) dans les infos du groupe, chargée à l'ouverture (indicateur de chargement ; « Classement indisponible hors ligne » sans réseau ; masquée si le serveur ne connaît pas la route).
- **Mes stats** : Réglages > « Mes stats ». Sélecteur 7 jours / Ce mois-ci / Depuis le début ; cartes « Reçues » / « Données » avec l'évolution (« +4 vs période précédente », vert/rouge) ; Tes fans et Tes coups de cœur (top 10 avec avatar, nom, nombre) ; emoji le plus reçu / le plus donné ; Ton message star (aperçu de bulle + nombre, nom de la conversation) ; Tes couronnes (liste des noms de groupes). Page en lecture seule : ni le message star ni les couronnes ne sont cliquables (décidé avec Justin le 2026-10-04, pour ne pas ajouter de navigation). État vide « Pas encore de réactions sur cette période ». Hors ligne ou serveur ancien : message clair.
- **Annonces** : rendues comme les autres lignes `system` (centrées, discrètes, sans menu).
- Une ancienne app affiche l'annonce comme une ligne normale et ignore `king_user_id`.

## Tests

Serveur :
- Score : auto-réactions exclues, messages supprimés et `system` exclus, réactions anciennes toujours comptées (pas de fenêtre), réactions retirées.
- Couronne : changement de roi, égalité (roi en place conservé ; sans roi, le premier arrivé), plus de roi quand plus aucune réaction, annonce limitée à 1 par 24 h, aucun push, membre parti qui perd la couronne, l'IA jamais roi, pas de couronne en conversation à deux.
- Mes stats : chaque période et sa période précédente, tops, emojis, message star, couronnes.
- Confidentialité : `/users/me/stats` ne renvoie que les stats de l'appelant ; le classement d'un groupe dont on n'est pas membre est refusé (403 `not_member`).

App :
- Décodage (y compris serveur sans ces champs), stockage du roi, logique d'affichage hors écran (qui porte la couronne, texte d'évolution, état vide).
- Captures simulateur : couronne, classement, Mes stats.

## Hors périmètre (v1)

Graphiques, stats par conversation dans « Mes stats », notification au nouveau roi, pondération des emojis, historique des rois.
