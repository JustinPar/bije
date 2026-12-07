# Recherche dans les messages (#31)

Deux recherches dans les messages, sur tout l'historique (les apps n'en gardent qu'une partie) :

1. **Recherche globale**, depuis la liste des conversations : une section « Messages » sous « Personnes » et « Groupes »
   de la recherche de la liste (#46).
2. **Recherche dans une conversation** : une loupe dans l'en-tête, une liste de résultats, puis la navigation d'un
   résultat à l'autre dans la conversation elle-même.

Toucher un résultat ouvre la conversation sur le message, surligné, comme toucher une citation. Pour un message trop
ancien pour être dans l'app, l'app charge l'historique jusqu'à lui (section « Aller à un message ancien »), ce qui sert
aussi aux citations et aux notifications.

La recherche « Personnes » et « Groupes » de la liste (#46) ne change pas.

## Règle de recherche (serveur, et apps pour surligner)

Un seul jeu de règles, cas partagés `contract/cases/message_search.json` (rejoués par le serveur et les 3 clients) :

- **Mots** : la requête est coupée aux espaces, les doublons retirés, les 10 premiers gardés. Un message est trouvé
  s'il contient **tous** les mots, dans n'importe quel ordre, n'importe où (« ann » trouve « année »).
- **Pliage** : la casse et les accents ne comptent pas (« cafe » trouve « Café »), ni l'apostrophe typographique des
  téléphones (« l'ami » trouve « l’ami »), ni « oe » face à « œ » (et « ae », « ss » face à « æ », « ß »). Chaque
  caractère est plié seul : minuscule, décomposé (NFD), signes U+0300 à U+036F retirés, ’ ‘ ʼ changés en ', puis
  œ → oe, æ → ae, ß → ss. Serveur : la fonction SQL `bije_fold` (migration `0037_message_search.sql`). Limite : son
  `lower()` dépend du ctype de la base ; avec un ctype `C`, les lettres non ASCII qui ne se décomposent pas (Ø, Ł,
  cyrillique, grec) ne sont pas mises en minuscules côté serveur (« Ø » ne trouve pas « ø »), alors que les apps le
  font pour surligner.
- **Où** : le texte d'un message (ou la légende d'une photo, d'un fichier), la transcription d'un message vocal (une
  fois faite), et pour un fichier « légende + espace + nom du fichier ». Le texte de repli d'un sondage
  (« 📊 Sondage : … », question et réponses) et d'une carte de Bijou est cherché comme un texte, sans sa dernière ligne
  « (Mets Bije à jour pour …) ». Jamais les messages supprimés ni les lignes
  `system`.
- **Ordre** : du plus récent au plus ancien.
- La requête fait de 2 à 100 caractères une fois débarrassée de ses espaces ; en dessous, les apps n'appellent pas le
  serveur. Un mot vide une fois plié (fait seulement d'accents combinants, « ́́ ») est écarté par le serveur : il
  trouverait tout ; s'il n'en reste aucun, 400 `bad_request`.

Les agents IA (MCP, `search_messages`) suivent la même règle depuis cette version (avant : la requête entière, casse
ignorée, accents comptés).

## Serveur

`GET /search/messages?q=<texte>&conversation_id=<uuid>&before=<id de message>&limit=<n>` (contrat écrit, section 2) :

- `conversation_id` absent : toutes mes conversations ; présent : celle-là (403 `not_member` sinon).
- Réponse : `{"messages": [MessageDto], "next_before": uuid | null}`, du plus récent au plus ancien, toute l'histoire
  (aussi ce qui a été dit avant que j'arrive, comme l'historique). `limit` de 1 à 50, 30 par défaut. `next_before` :
  l'`id` du dernier message de la page quand elle est pleine, à repasser en `before` pour la suivante.
- Ordre exact : `created_at`, puis `seq`, puis `id`, décroissants (un ordre total, même entre conversations).
- 60 recherches par personne et par minute (429 `rate_limited` au-delà ; les apps attendent 300 ms de pause dans la
  frappe).
- Performances : le texte plié est une colonne générée (`messages.search_text`), calculée à l'écriture. Mesuré sur
  PostgreSQL 16 : environ 0,25 s pour une recherche dans 200 000 messages, quelques ms dans une conversation de 5 000
  messages. Pas d'extension (`unaccent`, `pg_trgm`) : l'hébergeur ne les garantit pas. Si la base grossit au point que
  ce soit lent, un index trigramme sur `search_text` sera la suite.

## Ce que montrent les apps

### Ligne de résultat

- **Extrait** (cas partagés, section `excerpt`) : le premier texte non vide qui contient un des mots, parmi texte,
  transcription, nom de fichier ; espaces et retours à la ligne réduits à une espace ; si le premier mot trouvé
  commence après le 30ᵉ caractère, l'extrait commence au mot qui contient le 20ᵉ caractère avant lui, précédé de « … ».
  Deux lignes au plus, la fin coupée par l'affichage.
- **Mots trouvés en gras** (section `excerpt`, `highlights`) : toutes les occurrences, sans chevauchement, sur des
  caractères entiers.
- Devant l'extrait, le pictogramme du type de message, comme l'aperçu de la liste des conversations : 📷 photo, 🎤 vocal,
  📎 fichier, 📊 sondage, 💎 Bijou ; pas répété quand l'extrait commence déjà par lui (texte de repli d'un sondage ou
  d'une carte).
- Date à droite, au format de la liste des conversations.

### Recherche globale (liste des conversations)

- Même champ que la recherche de la liste. Dès 2 caractères, après 300 ms sans frappe, l'app demande la première page
  (`limit=30`) ; une nouvelle frappe abandonne la réponse attendue (une réponse pour une autre requête est ignorée).
- Une troisième section **« Messages »**, après « Personnes » et « Groupes ». Chaque ligne : photo de la conversation,
  titre de la conversation et date ; dessous, dans un groupe « Nom : extrait » (« Toi : » pour mes messages), dans une
  conversation directe l'extrait seul (« Toi : » devant les miens). Le nom est celui que montre la conversation
  (surnom compris, #261).
- Arrivé en bas, la page suivante (`before` = `next_before`).
- États de la section : « Recherche dans les messages… » tant que rien n'est arrivé ; « Aucun message » quand le
  serveur n'a rien trouvé ; « Impossible de chercher dans les messages. » avec « Réessayer » en cas d'erreur (réseau
  compris) ; « Trop de recherches, réessaie dans un instant. » sur 429, avec « Réessayer » aussi ; section absente sur 404 (serveur plus ancien).
  « Aucun résultat pour « … » » (#46) remplace les trois sections quand elles sont toutes vides, la recherche finie ;
  « Aucun message » n'apparaît donc que sous des personnes ou des groupes trouvés. Un résultat d'une conversation que
  l'app ne connaît pas (encore) est omis.
- Toucher une ligne ouvre la conversation sur le message, surligné (le chemin des notifications). La recherche de la
  liste reste telle quelle au retour.

### Recherche dans une conversation

- **Loupe** dans l'en-tête de la conversation (« Rechercher dans la conversation » pour l'accessibilité) : iPhone et
  Mac dans la barre d'outils, web à côté du titre, Android dans les actions de la barre du haut.
- **Mode recherche** : l'en-tête devient un champ « Rechercher dans la conversation », qui a le focus (clavier ouvert
  sur téléphone), et un bouton « Fermer » (Échap sur Mac et web, retour sur Android). Le champ de saisie est caché
  pendant tout le mode recherche (le brouillon reste).
- Dès 2 caractères, après 300 ms sans frappe : `GET /search/messages?q=…&conversation_id=…`. La **liste des
  résultats** couvre les messages : nom de l'auteur (« Toi » pour moi, surnom compris) et date, puis l'extrait.
  « Aucun message trouvé » ; mêmes états d'erreur que la recherche globale (404 : « La recherche n'est pas disponible
  sur ce serveur. »). Arrivé en bas, la page suivante.
- **Toucher un résultat** : la liste se cache (le champ et la requête restent), la conversation va au message et le
  surligne. À la place du champ de saisie, une barre : « 3 sur 12 » (« 3 sur 12+ » tant qu'il reste des pages),
  ↑ (« Plus ancien » : résultat suivant de la liste, la page suivante chargée au besoin), ↓ (« Plus récent »), et
  « Résultats » qui rouvre la liste. ↑ est grisé sur le dernier résultat, ↓ sur le premier. Modifier la requête rouvre
  la liste.
- **Fermer** rend l'en-tête et le champ de saisie ; la conversation reste où elle est.

### Aller à un message ancien

Pour un résultat, une citation ou une notification, quand le message n'est pas dans l'app :

- L'app charge l'historique plus ancien que son plus vieux message (`GET /conversations/{id}/messages?before=<seq>&limit=100`),
  le range comme quand on remonte la conversation, jusqu'à avoir le message, 30 pages au plus (3 000 messages). Pour
  un résultat, le `seq` est connu : l'app s'arrête dès que son plus vieux message est à ce `seq` ou avant.
- Pendant le chargement : « Chargement du message… ». Au-delà de 30 pages, ou en cas d'erreur : « Ce message est trop
  ancien pour être affiché. » (le texte actuel).
- iPhone et Mac ne chargeaient jamais l'historique du serveur (seulement ce qu'ils avaient reçu) : ils l'apprennent
  ici, pour ce saut seulement. Remonter la conversation au-delà de ce qui est dans l'app reste à faire (#346).
  Android et le web avaient déjà le chargement ; ils s'en servent maintenant aussi pour les citations et les
  notifications (le web : 30 pages de 100 au lieu de 20 de 50).

## Par client

| | Logique (cas partagés) | Appel | Écrans |
|---|---|---|---|
| iPhone et Mac | `BijeKit/Presentation/MessageSearch.swift` | `APIClient.searchMessages`, `APIClient.history` | `ConversationListView` (section), `ConversationView` (loupe, mode recherche, saut) |
| Web | `web/src/lib/logic/messageSearch.ts` | `Api.searchMessages` (`/search` ajouté à `proxyPaths.ts`) | `ConversationList.svelte`, `ConversationView.svelte` |
| Android | `kit/presentation/MessageSearch.kt` | `ApiClient.searchMessages` | `ConversationListScreen.kt`, `ConversationScreen.kt` |

Chaque client teste : les 3 sections de `message_search.json`, le décodage de `contract/fixtures/search_page.json`, la
pagination (suivre `next_before`) et la navigation ↑/↓ (logique pure).

## Hors de ce lot

- Recherche hors ligne dans les messages gardés par l'app.
- Filtres (par personne, par type, par date), recherche dans les titres des cartes de liens.
- Remonter une conversation au-delà de ce que l'iPhone et le Mac ont gardé (seul le saut charge l'historique).
