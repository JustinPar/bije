# Voir qui a lu un message (« Qui a lu »)

Demande du 2026-10-14, sans issue : sur chaque message, le mien comme ceux des autres, voir qui l'a lu.
Glisser vers la gauche sur un téléphone, clic droit sur un ordinateur.

## 1. Gestes et entrées

| Client | Ouvrir « Qui a lu » |
|---|---|
| iPhone | glisser la bulle vers la gauche ; ou appui long, puis « Qui a lu » dans le menu |
| Android | glisser la bulle vers la gauche ; ou appui long, puis « Qui a lu » dans le menu |
| Mac | clic droit, puis « Qui a lu » dans le menu |
| Web | clic droit (ou appui long, ou bouton « ⋯ » de la barre au survol), puis « Qui a lu » dans le menu |

Glisser vers la droite reste « Répondre » (#25), comme sur WhatsApp. Le geste vers la gauche suit les mêmes règles
que vers la droite : direction décidée sur les premiers points, un départ plutôt vertical (défilement) ne bouge
jamais la bulle, seuil de 50 points, un retour haptique au franchissement, la bulle revient en place au lâcher.
Pendant le geste, un œil apparaît côté droit de la bulle (la flèche de réponse côté gauche).

Messages concernés : ceux qui acceptent une réponse, c'est-à-dire envoyés au serveur (avec un `seq`), ni
supprimés ni lignes système. Un message en cours d'envoi ou en échec n'a pas « Qui a lu ».

## 2. Qui compte

Aucun changement d'API : tout se calcule à partir des positions de lecture que chaque client reçoit déjà
(`last_read_seq` de chaque membre, mis à jour par `read.updated`). La règle, la même partout :

- **Public du message** : les membres actuels de la conversation, humains seulement (pas les IA), sauf
  l'auteur du message, arrivés au plus tard à l'envoi (`joined_at <= created_at` du message, comparés comme
  des instants). C'est la règle des destinataires du push côté serveur. Un membre dont l'utilisateur n'est pas
  encore connu de l'appareil compte comme humain.
- **Lu** : ceux du public dont `last_read_seq >= seq`. **Pas encore lu** : les autres.
- Sur le message d'un autre, je fais partie du public : « Toi » apparaît dans l'une des deux listes.
- Ordre dans chaque liste : moi d'abord, puis par nom (`display_name` en minuscules, comparaison simple), puis par
  `user_id` à nom égal.

Pourquoi `joined_at` : le serveur fait démarrer un nouveau membre à la fin de la conversation
(`last_read_seq = last_seq`). Sans ce filtre, quelqu'un qui rejoint un groupe public apparaîtrait comme ayant lu
tout l'historique. Conséquence assumée : quelqu'un qui a quitté puis rejoint le groupe n'apparaît plus pour les
messages d'avant son retour.

**L'accusé de lecture sous mes bulles (« Lu », « Lu par n ») suit désormais la même règle** : avant, un
membre arrivé après le message comptait comme lecteur. Ainsi « Lu par 2 » sous la bulle et la feuille
« Qui a lu » disent toujours la même chose.

Cas de test partagés : `contract/cases/read_by.json`, lus par les tests des trois clients (BijeKit, web, kit
Android). Chaque cas donne `me`, le message (`author_id`, `seq`, `created_at`), les membres (`user_id`,
`display_name`, `kind`, `last_read_seq`, `joined_at`) et les deux listes attendues, dans l'ordre d'affichage.

## 3. La feuille « Qui a lu »

- Titre « Qui a lu ».
- Section « Lu (n) », puis « Pas encore lu (n) » ; une section vide n'est pas affichée.
- Une ligne par personne : avatar et nom (« Toi » pour moi).
- Public vide (seul humain de la conversation, ou tous arrivés après) : « Personne d'autre n'était dans la
  conversation quand ce message a été envoyé. »
- La feuille suit les lectures en direct (une personne passe de « Pas encore lu » à « Lu » sous les yeux) et se
  ferme si le message disparaît (supprimé).

## 4. Hors périmètre

- L'heure de lecture par personne (« Lu à 14:32 » de WhatsApp) : le serveur ne garde que la position de lecture
  courante, pas son historique. Il faudrait une table des avancées de lecture et un ajout d'API.
- « Distribué à » : le serveur ne suit pas la remise par appareil.
- Le web n'a pas de geste de glissement (navigateur d'ordinateur) : le menu suffit, comme pour « Répondre ».
