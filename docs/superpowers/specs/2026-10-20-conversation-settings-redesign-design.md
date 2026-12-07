# Réglages d'une conversation revus, et blocage des agents IA externes

Date : 2026-10-20. Issue #224. Suite de `2026-10-14-mcp-agents-design.md` (agents branchés par MCP) et de
`2026-10-15-ai-memory-design.md` (mémoire de l'IA). Maquettes validées pendant la séance :
`.superpowers/brainstorm/…/content/settings-layout.html` et `settings-member-dm.html` (non versionnées, décrites
ci-dessous).

## Pourquoi

1. **Blocage des agents** : depuis le MCP, l'agent (Claude, ChatGPT…) d'un membre lit tout ce qui se dit dans
   ses conversations et l'envoie chez son fournisseur. Certains groupes ne le veulent pas : Gerard attend ce
   réglage pour utiliser le MCP lui-même (« Improve Bije », message 842). Il faut pouvoir dire, conversation
   par conversation : « aucun agent externe ici ».
2. **Réglages illisibles** : l'écran d'infos d'une conversation empile une douzaine de sections (description,
   consignes, lien « Modifier », visibilité, mémoire, liens « Renommer » / « Changer la photo », notifications,
   réactions, classement, membres, rôle, quitter). On le réorganise autour de ce qu'on fait vraiment, avec
   modification en place.

## Objectifs

- Un interrupteur « Agents IA externes » par conversation, qui rend la conversation invisible à tous les
  agents MCP de tous les membres.
- Un écran d'infos plus court : en-tête modifiable en place, rangée de boutons d'action, une seule zone IA,
  une zone Groupe, les membres, quitter.

## Hors sujet

- Bloquer l'IA de Bije (`@ia`), la mémoire de l'IA ou les suggestions de réponse calculées sur l'appareil :
  elles ne sortent pas de chez nous ou de l'appareil, le réglage ne les touche pas.
- Bloquer un agent précis ou un membre précis : c'est tout ou rien.
- Prévenir les agents qu'une conversation existe mais est bloquée : elle n'existe pas pour eux.
- Recherche dans la conversation, appels, médias partagés dans la rangée de boutons : pas maintenant.

## Ce qui serait un échec

- Un agent qui voit encore un bout de la conversation bloquée par un chemin oublié (non-lus, recherche,
  liste, `mark_read`, `react`…).
- Un membre qui ne comprend pas pourquoi son agent ne voit pas un groupe : l'état doit être lisible dans les
  infos, avec qui l'a changé (message système).
- Un écran réorganisé où l'on ne retrouve plus une fonction qui existait.

## Partie 1 : blocage des agents IA externes

### Règles (décidées avec Gerard)

- **Qui** : dans un groupe, les admins (même droit que la mémoire de l'IA) ; l'état est celui du groupe. Dans
  une conversation à deux, chacun des deux a **son propre refus** : la conversation est bloquée tant que l'un
  des deux refuse, et seul celui qui a refusé peut lever son refus. B ne peut pas annuler le refus de A.
- **Défaut** : autorisé, pour toutes les conversations existantes et nouvelles (comportement d'aujourd'hui).
- **Effet** : pour tout jeton d'agent (`devices.kind = 'agent'`), la conversation n'existe pas :
  - absente de `list_conversations` (et de son `total`), de `get_unread`, de `search_messages` ;
  - `read_messages`, `send_message`, `react`, `mark_read` sur son id répondent exactement comme pour une
    conversation dont on n'est pas membre (même erreur, même texte), sans dire qu'elle est bloquée.
  - Effet immédiat, sans cache : le prochain appel de l'agent est déjà filtré.
- **Pas d'effet** sur les apps, `@ia`, la mémoire, les suggestions locales, les notifications.
- **Trace** : chaque changement poste un message système dans la conversation, comme les autres changements
  de réglage : « Gerard a bloqué les agents IA externes » / « Gerard a autorisé les agents IA externes ».

### Serveur

- Migration `0026_agents_blocked.sql` (ajout seulement) : `conversations.agents_blocked boolean NOT NULL
  DEFAULT false` (groupes) et `members.agents_blocked boolean NOT NULL DEFAULT false` (refus de chacun dans une
  conversation à deux).
- `ConversationDto`, nouveau champ `agents_blocked` (bool, état effectif : le drapeau du groupe, ou l'un des
  deux refus dans une conversation à deux, calculé dans `CONVERSATION_COLUMNS`). Le DTO reste sans champ
  propre à celui qui regarde (contrat : « no per-viewer fields »).
- `MemberDto`, nouveau champ `agents_blocked` (bool) : le refus de ce membre, comme `muted_until` et
  `marked_unread`. Dans une conversation à deux, mon interrupteur lit ma propre ligne de membre ; toujours
  `false` dans un groupe. Le changement d'un refus émet `member.updated` en plus de `conversation.updated`.
- Modification : `PATCH /conversations/{id}` accepte `agents_blocked`. Dans un groupe, réservé aux admins
  (`require_group_admin`, comme aujourd'hui) et écrit le drapeau du groupe. Dans une conversation à deux,
  ouvert à chacun des deux pour ce champ seul, et écrit le refus de l'appelant. Une requête qui mélange ce
  champ et un champ réservé aux groupes sur une conversation à deux est refusée comme aujourd'hui. *(Choix
  du constructeur : une route dédiée est acceptable si elle est plus simple, tant que le contrat est écrit.)*
- Message système : seulement quand l'état effectif change (dans une conversation à deux, le second refus ne
  change rien et ne poste rien ; lever son refus alors que l'autre refuse encore non plus).
- Événement `conversation_updated` comme pour les autres réglages ; message système dans la même transaction.
- MCP (`server/src/mcp/tools.rs`) : un seul point de filtrage partagé par tous les outils (la requête des
  adhésions et la vérification de membre utilisée par `read_messages` et l'écriture), pour qu'aucun outil ne
  puisse l'oublier. Tests dans `server/tests/mcp_test.rs` : chaque outil, conversation bloquée puis
  réautorisée ; conversation à deux bloquée par l'autre membre.
- Page de confidentialité (`web/public/confidentialite.html`, l. 63) : la phrase « l'agent d'un autre membre
  peut lire ce que tu écris dans vos conversations communes » gagne « , sauf dans celles qui bloquent les
  agents IA externes (réglage d'un admin, ou de l'un de vous deux) ». Page d'autorisation OAuth
  (`server/src/oauth/page.rs`, l. 160, « Tes conversations et leurs messages… ») : ajouter « , sauf celles qui
  bloquent les agents IA externes ». *(Formulation exacte : choix du constructeur.)*
- Contrat (`docs/superpowers/research/2026-09-30-server-api.md`) et fixture `contract/fixtures/` mis à jour.

## Partie 2 : écran d'infos d'une conversation

Même ordre et mêmes règles sur iPhone, Mac (panneau latéral), web et Android. Les sections vides sont masquées.

### Groupe, vue admin

1. **En-tête**
   - Photo : un toucher (un clic sur Mac et web) ouvre le menu existant (prendre une photo, photothèque,
     fichier sur Mac, voir, **retirer la photo**). Petit badge 📷 sur la photo pour signaler qu'elle se
     change. Les lignes « Renommer le groupe », « Changer la photo du groupe », « Retirer la photo » sous
     l'en-tête disparaissent.
   - Nom avec un ✎ à côté : ouvre le renommage existant (alerte ou champ).
   - Sous-titre : « Groupe privé · 13 membres » (ou « Groupe public · … »).
   - Description sous le sous-titre, avec un ✎ : ouvre un champ de modification de la description seule.
     Sans description : « Ajouter une description » (admin uniquement).
   - **Rangée de boutons** (façon WhatsApp) : **Silence** (ouvre les choix de silence existants ; l'étiquette
     dit l'état, par exemple « En silence »), **Classement** (ouvre une page dédiée), **Ajouter** (ajout d'un
     membre, admin uniquement).
2. **IA**
   - Consigne de `@ia` : le texte, avec un ✎ qui ouvre un champ de modification de la consigne seule. Sans
     consigne : « Ajouter une consigne ».
   - Interrupteur Mémoire de l'IA (comportement inchangé : confirmation, relecture de l'historique).
   - « Ce que retient l'IA › » si la mémoire est active.
   - Interrupteur **Agents IA externes**, avec en pied : « Désactivé : les agents (Claude, ChatGPT…) branchés
     par les membres ne voient plus cette conversation. @ia n'est pas concernée. »
3. **Groupe** : interrupteur Groupe public (propriétaire, inchangé), Rôle des nouveaux membres, **Réactions
   rapides ›**, puis **Styles des autres** (menu à trois choix, mon choix pour cette conversation : spec
   `2026-10-20-others-styles-per-conversation-design.md`), avec en pied « Les couleurs et la police que les
   autres choisissent pour leurs bulles. Personne d'autre ne voit ce choix. »
4. **Membres** (titre « 13 membres ») : la ligne « Ajouter un membre » de cette section disparaît, remplacée
   par le bouton Ajouter de la rangée (ses identifiants de tests UI passent au bouton). Le reste est inchangé.
5. **Quitter le groupe**.

La feuille actuelle qui modifiait ensemble description et consignes (« Modifier la description et les
consignes ») est remplacée par deux modifications séparées.

### Groupe, vue membre

Même squelette, sans ✎, sans badge 📷, sans bouton Ajouter. La consigne se lit. « Ce que retient l'IA » si la
mémoire est active. Agents IA externes : l'état en texte (« Autorisés » / « Bloqués »), pied « Bloqués par un
admin : les agents branchés par les membres ne voient pas cette conversation. » Zone Groupe : Réactions
rapides et Styles des autres seulement (et l'état public/privé reste dans le sous-titre).

### Conversation à deux

En-tête (photo et nom de l'autre personne, non modifiables), bouton **Silence** seul. Zone IA : l'interrupteur
Agents IA externes seul, qui montre **mon** refus (`agents_blocked` de ma ligne de membre). Pied selon l'état :
- personne ne refuse : « Désactivé : ni ton agent ni celui de <nom> ne verront cette conversation. » ;
- je refuse : « Ni ton agent ni celui de <nom> ne voient cette conversation. » ;
- seul l'autre refuse (mon interrupteur reste activé) : « <nom> a bloqué les agents IA externes : ni ton
  agent ni le sien ne voient cette conversation. » Zone Conversation : Réactions rapides, puis Styles des
  autres. Pas de classement, de consigne ni de mémoire (comme aujourd'hui).

### Classement

Il quitte la liste et devient une page ouverte par le bouton Classement : même contenu qu'aujourd'hui
(7 derniers jours, message vide, indisponible hors ligne). Web : le composant `Leaderboard.svelte` existant,
dans une vue dédiée.

### Réactions rapides

Une seule entrée « Réactions rapides › » au lieu de deux. La page montre « Mes réactions rapides ici » et, pour
un admin de groupe, « Réactions rapides du groupe » (les deux éditeurs existants, l'un sous l'autre ou en deux
lignes qui poussent chacune leur éditeur ; au choix du constructeur).

### Serveur plus ancien

Si `agents_blocked` manque dans la réponse, l'interrupteur et l'état ne s'affichent pas (comme la mémoire de
l'IA aujourd'hui). De même, la ligne « Styles des autres » ne s'affiche pas tant que `GET /settings` n'a pas
répondu, ni quand sa réponse n'a pas le champ `conversations` (serveur plus ancien que le choix par
conversation). Une zone Groupe ou Conversation sans aucune ligne est masquée.

## Livraison

- Serveur et les quatre clients dans le même lot (règle multi-clients). Partie 1 côté serveur peut partir
  seule en premier (elle ne change rien pour les apps tant qu'elles n'affichent pas l'interrupteur).
- `docs/fonctionnalites.md` : nouvelle ligne « Bloquer les agents IA externes dans une conversation », et
  mise à jour des lignes touchées par le nouvel écran (renommer, photo, description, consigne, classement,
  réactions rapides).
- `docs/notes-de-version.md` : une ligne pour chaque partie.
- Captures de l'écran sur chaque client avant de montrer (vues admin, membre, conversation à deux).

## Laissé au constructeur

- Rendu exact des ✎, du badge 📷 et des boutons d'action selon chaque plateforme (SF Symbols, Material, web),
  tant que l'ordre et les règles ci-dessus sont tenus.
- Champ de modification : feuille, alerte ou édition en ligne, selon ce qui existe déjà sur la plateforme.
- Identifiants d'accessibilité et de tests UI : garder les existants quand l'élément survit, en ajouter pour les
  nouveaux.
