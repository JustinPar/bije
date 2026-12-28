# Sondages dans les conversations

Date : 2026-10-17. Statut : décidé avec Straussette (« Ok avec tout. C'est le créateur du sondage qui décide s'il est
anonyme ou non »), à relire avant le code. Serveur et quatre clients dans une même PR. Les sondages étaient « Dehors »
dans le design v1 (`2026-09-30-bijsender-design.md`).

## Objectif

Poser une question au groupe et laisser chacun voter, avec les résultats en direct dans la conversation.

Décisions :

1. Un sondage est un **message** d'un nouveau type `poll` : il a sa place dans le fil, se cite, reçoit des réactions,
   se supprime comme les autres.
2. **Le créateur choisit tout** à la création : choix unique ou multiple, vote anonyme ou nominatif, date de clôture
   facultative, réponses ajoutées par les membres ou non. Rien de ces réglages ne change ensuite.
3. **L'IA ne crée pas de sondage et ne vote pas.** Elle lit la question et les totaux. Les agents MCP lisent aussi,
   sans voter (hors périmètre pour l'instant).
4. Groupes et messages directs.

## Ce que voient les utilisateurs

### Créer

Le menu du bouton « + » gagne une entrée **« Sondage »** (iPhone, Mac, web, Android). Elle ouvre une feuille :

- **Question** (obligatoire, 300 caractères au plus) ;
- **Réponses** : 2 au départ, « Ajouter une réponse » jusqu'à 10 ; chacune de 1 à 100 caractères, sans doublon
  (casse et espaces ignorés) ; une réponse vide est ignorée ;
- **Plusieurs réponses possibles** (interrupteur, éteint par défaut) ;
- **Vote anonyme** (interrupteur, éteint par défaut) : « Personne ne verra qui a voté quoi, seulement les totaux. » ;
- **Les membres peuvent ajouter des réponses** (interrupteur, éteint par défaut) ;
- **Clôture** : « Jamais » (défaut), « Dans 1 heure », « Ce soir » (21 h), « Demain », « Dans une semaine », ou une
  date et une heure choisies (entre 5 minutes et 90 jours).

« Envoyer » reste grisé tant que la question et deux réponses manquent. Le sondage part comme un message (en attente,
puis envoyé, comme une photo) ; le texte tapé dans le champ n'est pas touché.

### La bulle

Une carte dans la bulle de l'auteur :

- en tête « 📊 Sondage » (« · anonyme », « · plusieurs choix »), puis la question en gras ;
- une ligne par réponse : case (ronde en choix unique, carrée en choix multiple), texte, nombre de votes, et une barre
  proportionnelle au plus grand total ; ma ou mes réponses sont cochées et la barre est à la couleur de l'accent ;
- en nominatif, sous chaque réponse, les noms des votants (jusqu'à 5, puis « +3 ») ; toucher la ligne montre tous
  les noms ;
- en pied : « 12 votants » (personnes, pas votes), puis « Se termine demain à 21 h », « Terminé » ou rien ;
- « + Ajouter une réponse » si l'auteur l'a permis et que le sondage est ouvert (même règles que ci-dessus, 20 réponses
  en tout au plus).

Voter : toucher une réponse. En choix unique, toucher une autre réponse déplace le vote, toucher la mienne le retire.
En choix multiple, chaque toucher coche ou décoche. Pas de bouton « Valider » : le vote part tout de suite (en ligne seulement :
hors ligne, une erreur s'affiche et rien n'est mis en attente). Les totaux bougent en direct pour tout le monde.

Sondage terminé : plus de vote, la ou les réponses gagnantes en gras avec 🏆, les cases grisées.

### Fermer, supprimer, modifier

- **Fermer** : dans le menu de la bulle, « Terminer le sondage », pour l'auteur et les admins du groupe (l'auteur
  seulement dans un message direct). La date de clôture ferme aussi le sondage tout seul.
- À la fermeture, une ligne système : « Sondage terminé : « Où dîner ? » — Pizza l'emporte (5 votes) », ou
  « — égalité entre Pizza et Sushis (4 votes) », ou « — aucun vote ».
- **Supprimer** : comme un message (auteur), le sondage et ses votes disparaissent (pierre tombale habituelle).
- **Modifier** : non. Ni la question, ni les réponses, ni les réglages.

### Notifications et aperçus

- Nouveau sondage : « Léa dans Famille » / « 📊 Où dîner ? » (sourdine et mentions comme un message).
- Un vote ne notifie personne. La ligne de fin ne notifie personne (ligne système).
- Aperçu dans la liste des conversations et réponse citée : « 📊 Où dîner ? ».

## Règles

- **Anonyme** : le serveur garde qui a voté (pour un seul vote par personne et pouvoir le changer) mais ne l'expose
  jamais, ni aux membres, ni à l'auteur, ni à l'IA, ni aux agents. Chacun ne reçoit que ses propres votes.
- **Nominatif** : tout membre voit qui a voté quoi.
- Seuls les membres votent ; un membre arrivé après la création vote aussi. Un membre qui quitte le groupe garde ses
  votes ; un compte supprimé aussi (« Compte supprimé » parmi les votants nominatifs).
- Vote sur un sondage fermé, supprimé, ou réponse d'un autre sondage : refusé (`poll_closed`, `not_found`).
- Choix unique : au plus une réponse. Choix multiple : n'importe quel sous-ensemble.
- La clôture planifiée est faite par une tâche du serveur chaque minute, et vérifiée à chaque vote (un vote après
  l'heure est refusé même si la tâche n'est pas encore passée).

## API (ajouts seulement)

### Créer

`POST /conversations/{id}/messages` accepte `kind: "poll"` avec un champ `poll` (le reste comme un message texte,
`client_id` pour l'idempotence, `body` ignoré) :

```json
{"client_id":"…","kind":"poll","poll":{"question":"Où dîner ?","options":["Pizza","Sushis"],
 "multiple":false,"anonymous":false,"allow_add":true,"closes_at":"2026-10-18T19:00:00Z"}}
```

Le serveur met dans `body` un texte de repli pour les apps plus anciennes et les recherches :
`📊 Sondage : Où dîner ?` puis une ligne par réponse (`• Pizza`), puis `(Mets Bije à jour pour voter.)`.
Erreurs : 400 `bad_request` (question, nombre ou longueur des réponses, doublons, date hors bornes).

### MessageDto

Nouveau champ `poll` (`null` pour les autres types et pour un sondage supprimé ; absent d'un serveur plus ancien) :

```json
"poll":{"question":"Où dîner ?","multiple":false,"anonymous":false,"allow_add":true,
 "closes_at":"2026-10-18T19:00:00Z","closed_at":null,"voter_count":3,
 "options":[{"id":"…","text":"Pizza","votes":2,"voters":["uuid","uuid"],"added_by":null},
            {"id":"…","text":"Sushis","votes":1,"voters":["uuid"],"added_by":null}],
 "my_votes":["…"]}
```

- `voters` : `null` en anonyme.
- `my_votes` : les réponses de celui qui lit, dans les réponses faites pour lui (historique, instantané de sync,
  `POST`, `PUT …/votes`) ; **absent** des événements partagés (`message.updated`), où l'app garde ce qu'elle sait.
- `added_by` : l'auteur d'une réponse ajoutée par un membre, `null` pour celles du créateur.

### Voter, ajouter, fermer

- `PUT /messages/{id}/poll/votes` `{"option_ids":["…"]}` (liste vide = retirer son vote). 200 : MessageDto (avec
  `my_votes`). Émet `message.updated` (totaux) et, pour le votant seul, `poll.voted`
  `{"message_id":…,"option_ids":[…]}` (ses autres appareils suivent, même en anonyme).
- `POST /messages/{id}/poll/options` `{"text":"Tacos"}` : 200 MessageDto. Refusé si non permis (403 `forbidden`),
  fermé (409 `poll_closed`), doublon ou 20 réponses atteintes (400). Émet `message.updated`.
- `POST /messages/{id}/poll/close` : auteur ou admin du groupe (403 `forbidden` sinon) ; déjà fermé : 200 sans
  événement. Émet `message.updated` puis la ligne système (`message.new`).
- `PATCH /messages/{id}` sur un sondage : 400 `not_editable` (comme un vocal). `DELETE` : comme les autres messages.

### Contrat et fixtures

Section des messages du contrat écrit ; fixtures `poll_message.json` (nominatif, ouvert, une réponse ajoutée),
`poll_message_anonymous.json` (anonyme, plusieurs choix, fermé) ; `sync_events.json` gagne un `poll.voted` ; `poll: null`
sur les autres messages. Cas de test partagés
`contract/cases/polls.json` : validation à la création (question, réponses, doublons, dates), texte de repli, ligne de
fin (gagnant, égalité, aucun vote), libellés de pied (« 12 votants », « Se termine demain à 21 h »).

## Serveur

- Migration `0025_polls.sql` (0023 et 0024 sont celles des PR #209 et #214) : `messages.kind` accepte
  `poll` ; tables `polls` (message, question, réglages, `closes_at`, `closed_at`, `closed_by`), `poll_options`
  (id, message, position, texte, `added_by`) et `poll_votes` (réponse, votant, date ; clé (réponse, votant)).
- Fonction SQL `message_poll(kind, id)` pour `MESSAGE_COLUMNS`, comme `message_file` ; `my_votes` est ajouté en Rust
  (`polls::attach_my_votes`) dans les réponses faites pour un lecteur, jamais dans les événements partagés.
- Code : `server/src/polls.rs` (validation, texte de repli, ligne de fin, routes, clôture planifiée chaque minute).
- **IA** (`ai/context.rs`) : un sondage entre dans l'historique comme `[sondage] Où dîner ? — Pizza 2, Sushis 1
  (terminé)`, sans noms, même en nominatif. Le résumé des non-lus fait de même. Un message `poll` n'appelle jamais
  `@ia` (la question n'est pas lue comme une mention).
- **MCP** : `read_messages`, `get_unread`, `search_messages` montrent `poll: {question, options: [{text, votes}],
  closed}` ; aucun outil de vote.
- Notification : `build_alert` gagne le corps « 📊 <question> ».

## Clients

| | iPhone et Mac | web | Android |
|---|---|---|---|
| Menu « + » | entrée « Sondage » | entrée « Sondage » | entrée « Sondage » |
| Création | feuille `PollComposerSheet` | dialogue `PollComposer.svelte` | écran `PollFormScreen` |
| Bulle | `PollCard` | `PollCard.svelte` | `PollCard` |
| Logique partagée | `BijeKit/Presentation/Poll.swift` | `lib/logic/poll.ts` | `kit/presentation/Poll.kt` |
| Stockage | GRDB : colonne `poll` (JSON) sur `messages`, `my_votes` gardé à part au fil des événements | en mémoire et cache | base locale : colonne `poll` |
| Vote et création hors ligne | non : erreur affichée | non : erreur affichée | non : erreur affichée |

Écart à la première version de ce spec : ni le vote ni la création ne passent par la file d'attente des messages,
sur aucun client. Le serveur renvoie le message à jour, que chaque client range dans sa base ; la file d'envoi
hors ligne reste réservée aux messages ordinaires. Migrations locales : iOS `v18-polls`, Android `Db.VERSION` 14,
après celles de la PR #209 (`v17-via-agent`, version 13).

La logique partagée (validation, texte des pieds, gagnants, proportions des barres) suit `contract/cases/polls.json`
dans les trois kits.

## Composants natifs (2026-12-27)

La première version dessinait la même carte partout. Sur iPhone, Mac et Android, elle suit maintenant les composants et
les gestes du système. Ce qui suit remplace « Créer » et « La bulle » pour ces clients ; les règles, l'API et le web (sauf
la couleur, ci-dessous) ne changent pas.

- **Couleur de mes réponses** : le blanc du texte sur ma bulle, la couleur du texte avec un style personnel, l'accent
  sinon. En clair, l'accent est le bleu de ma bulle : ma réponse cochée y était invisible, sur les quatre clients.
- **Vote** : la case, la barre et le total bougent au toucher, sans attendre le serveur (`PollRules.applying`, cas
  `my_vote` de `polls.json`). Une seule requête à la fois, puis la dernière sélection (`PollVoting`) : plusieurs réponses
  se cochent à la suite. Un refus remet les réponses enregistrées.
- **Ligne** : 44 pt de haut sur iPhone, 32 sur Mac, 48 dp sur Android, et plus si le texte est long. iPhone et Mac : ligne
  remplie jusqu'à sa part, survol sur Mac. Android : `RadioButton` ou `Checkbox`, et `LinearProgressIndicator` sous le
  texte ; un appui long ouvre le menu du message. Un sondage terminé n'est pas grisé, il reste lisible. Icônes du système
  au lieu de 📊 et 🏆.
- **Votants** : trois visages au plus dans la ligne, au lieu des noms dessous. « 3 votants › » en pied ouvre « Votes »
  (toutes les personnes, réponse par réponse, comme « Qui a lu »). Rien de tel en anonyme.
- **« Ajouter une réponse »** : feuille sur iPhone et Mac, boîte de dialogue sur Android, au lieu d'un champ dans la bulle.
- **Création** : Entrée (« Suivant » sur le clavier) passe au champ suivant. Un champ vide est toujours là pour la
  prochaine réponse, jusqu'à 10 (`PollDraft`), sans bouton « Ajouter ». Mac : Entrée n'envoie jamais, ⌘↩ envoie. iPhone :
  glisser pour supprimer. Android : un écran comme « Nouveau Bijou », et non plus un tiroir ; clôture dans un menu.
- **VoiceOver et TalkBack** : chaque réponse est un élément à part, avec son état, ses votes et ses votants.

## Hors périmètre

Voter ou créer par un agent MCP ; modifier un sondage ; rouvrir un sondage fermé ; sondages programmés ; export des
résultats ; ordre des réponses par popularité ; images dans les réponses.
