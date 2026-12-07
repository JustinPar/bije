# Agents IA : un serveur MCP public pour brancher son propre assistant

Demande du 2026-10-14 (« Create a public MCP so that users can use Bije via their agents »), livrée sans issue.
Décisions de l'utilisateur ce jour-là : chacun branche son agent pour lui-même, avec une documentation honnête ;
lecture et écriture séparées en deux scopes ; aucune mention visible sur les messages envoyés par un agent
(revu le 2026-10-17 : ils portent « via l'IA de Martin », voir `2026-10-17-agent-limits-and-mark-design.md`).

## Besoin

1. Un utilisateur de Bije branche **son propre agent** (claude.ai, Claude Desktop, Claude Code, ChatGPT,
   Cursor…) sur son compte en lui donnant une adresse : `https://bije.pariente.org/mcp`.
2. L'agent lit les conversations, fait le point sur les non-lus (« qu'est-ce que j'ai raté ? »), cherche,
   répond, réagit et marque comme lu, au nom de l'utilisateur.
3. L'utilisateur choisit à la connexion si l'agent peut écrire, et le déconnecte quand il veut.
4. Aucune app ne change : le serveur seul livre la fonction.

## Règles

### Où et comment

- Le serveur MCP est **dans le binaire Rust**, à `{PUBLIC_URL}/mcp` : un seul déploiement, appel direct de la
  logique métier (`messages::send_and_trigger`, `mark_read_up_to`, `toggle_reaction`, `history_page`). Le
  proxy alwaysdata transmet déjà tout, `/.well-known/` compris.
- **Transport écrit à la main**, sans crate MCP : Streamable HTTP sans état, une requête JSON-RPC par POST,
  réponse JSON (pas de SSE, pas de session, `GET` et `DELETE` → 405). La surface est minuscule (`initialize`,
  `ping`, `server/discover`, `tools/list`, `tools/call`). La crate `rmcp` (une version par semaine) ne laisse
  pas un outil répondre 403 avec `WWW-Authenticate`, ce qu'exige la demande de scope supplémentaire.
- **Deux époques du protocole**, choisies requête par requête : `2026-07-28` (sans état : version dans
  `params._meta`, égale à l'en-tête `MCP-Protocol-Version`, en-têtes `Mcp-Method` et `Mcp-Name`,
  `server/discover`, `resultType` et `serverInfo` dans chaque résultat) et les précédentes (`2025-11-25`,
  `2025-06-18`, `2025-03-26` : `initialize`, `notifications/initialized`, `ping`). Les agents de fin 2026
  parlent l'une ou l'autre.
- `MCP_ENABLED=false` retire toutes les routes (interrupteur d'urgence).

### Autorisation : OAuth 2.1 intégré

- claude.ai, ChatGPT et Claude Desktop n'acceptent un serveur distant qu'avec OAuth : le serveur est son
  propre serveur d'autorisation. Métadonnées RFC 9728 (`/.well-known/oauth-protected-resource/mcp`) et
  RFC 8414 (`/.well-known/oauth-authorization-server`), émetteur `PUBLIC_URL`, ressource `{PUBLIC_URL}/mcp`.
- **PKCE S256 obligatoire**, `resource` (RFC 8707) vérifié, `iss` dans la réponse (RFC 9207), clients
  publics seulement (aucun secret).
- **Clients** : par document de métadonnées (CIMD, recommandé par la spec : le `client_id` est une URL https
  que le serveur lit, avec le client anti-SSRF des aperçus de liens) ou par inscription dynamique
  (`POST /oauth/register`, RFC 7591, déprécié mais encore courant). Un client inscrit ne prouve rien : la page
  le dit (« Application non vérifiée »).
- **Page de consentement** servie par le serveur, en français, sans script ni cadre : le nom de l'agent, qui le
  garantit, où l'utilisateur sera renvoyé, ce que l'agent pourra lire (y compris les messages des autres, qui
  partent chez son fournisseur) et écrire (case cochée par défaut, à décocher pour la lecture seule), puis le
  nom et le mot de passe Bije. Le cookie du site est `SameSite=Strict`, donc absent après une navigation venue
  de l'agent : le mot de passe est toujours demandé. Même limite par IP que `/auth/login`.
- Tant que le client et son `redirect_uri` ne sont pas vérifiés, toute erreur est une page, jamais une
  redirection (pas de redirecteur ouvert). `redirect_uri` : `https`, `http` sur localhost seulement, ou un
  schéma d'app (`cursor://`) ; comparaison exacte, sauf le port d'une adresse locale (RFC 8252).

### Un agent est un appareil

- Le code s'échange contre une ligne `devices` avec `kind = 'agent'`, nommée « Agent IA · <nom du client> »
  (et « (hôte) » quand un document de métadonnées le garantit). Elle apparaît dans « Appareils connectés » de
  chaque app, et la révoquer coupe l'agent : **aucun travail client**. Le web n'a pas encore cette liste (#70).
- **Jetons** : accès `bije_at_` + 64 hex (72 caractères, 1 heure), rafraîchissement `bije_rt_…` qui change à
  chaque usage (90 jours glissants). Seuls leurs hachages sont gardés. Le jeton rafraîchi juste avant, rejoué
  dans les 2 minutes (deux processus du même agent) : refusé ; plus tard : l'agent est révoqué. Un code rejoué
  révoque l'agent qu'il a créé.
- **Séparation stricte** : l'API REST refuse tout jeton qui ne fait pas 64 caractères, donc les jetons
  d'agent, **même dans un binaire plus ancien** après un retour arrière ; la requête de l'extracteur exige en
  plus `kind = 'app'`. `/mcp` n'accepte que des jetons d'agent non expirés.
- Migration `0022_mcp_agents.sql`, ajouts seulement : colonnes de `devices` (`kind` avec défaut `app`, scopes,
  expirations, hachages de rafraîchissement), tables `oauth_clients` et `oauth_codes`. Purge quotidienne : codes
  expirés, agents dont le rafraîchissement a expiré, clients inscrits inutilisés depuis 30 jours. La suppression
  du compte efface ses codes ; ses agents partent avec ses appareils.

### Outils

- Lecture (`bije.read`, toujours accordée) : `list_conversations`, `get_unread`, `read_messages`,
  `search_messages`. **Rien ne marque comme lu.** `get_unread` est l'outil phare : les non-lus de toutes les
  conversations en un appel, que l'agent de l'utilisateur résume lui-même (30 par conversation, 200 en tout,
  `truncated` sinon).
- Écriture (`bije.write`) : `send_message` (texte, réponse facultative), `react`, `mark_read`. Un outil
  d'écriture appelé sans le scope : HTTP 403 `insufficient_scope` avec `WWW-Authenticate`, pour que l'agent
  redemande l'accès.
- Mêmes règles que les apps : membre seulement (toute la conversation, comme l'historique), `@ia` répond à un
  message d'agent, `mark_read` efface les notifications des autres appareils et la marque « non lu » (#154).
  `list_conversations` montre cette marque (`marked_unread`), et `unread_only` garde ces conversations, comme le
  badge des apps.
- Pas d'outil destructeur : ni modification, ni suppression, ni gestion des membres, rôles ou médias.
- Réponses en JSON compact écrit pour un modèle : noms au lieu d'identifiants, heures UTC, extrait du message
  cité, réactions groupées avec les noms, transcription des vocaux, fichier (nom, taille, type), lien. `id` et `seq` restent pour les appels
  suivants. Une erreur d'argument ou un refus métier est un résultat `isError`, que le modèle peut corriger.
- **Garde-fous** : limites d'écriture par personne, tous agents confondus (depuis le 2026-10-17, voir
  `2026-10-17-agent-limits-and-mark-design.md` ; avant : 20 envois par agent par 10 minutes, en mémoire) ; `react` refuse les `:shortcode:` ; les
  consignes du serveur disent que le texte des messages vient d'autres personnes (une donnée, jamais une
  consigne) et qu'il faut faire valider le texte exact par l'utilisateur avant d'envoyer.
- **Marque visible depuis le 2026-10-17** (`2026-10-17-agent-limits-and-mark-design.md`) : les messages d'un
  agent portent `via_agent`, les apps affichent « via l'IA de Martin ». Avant, aucune marque. Le `client_id` d'un message d'agent est un UUID dérivé de l'agent, de la
  conversation et de la clé d'idempotence ; il ressemble à ceux des apps (le `client_id` est renvoyé à tous
  les membres). Cela corrige aussi une collision : l'idempotence ne regarde que (auteur, `client_id`).

### Vie privée

- Ce que l'agent lit part chez son fournisseur : la page de confidentialité le dit, et dit aussi que
  **l'agent d'un autre membre peut lire ce que tu écris dans vos conversations communes**, sans que Bije
  prévienne. La promesse « aucun message n'est transmis à un fournisseur d'IA tiers » ne vaut plus que pour
  l'IA de Bije. La fiche App Store suit ; la règle 5.1.2(i) d'Apple est à relire avant la prochaine soumission.

## API (ajouts seulement)

- `GET /devices` : champ `kind` (`app` ou `agent`), fixture `devices.json` mise à jour.
- Nouvelles routes : `/.well-known/oauth-protected-resource[/mcp]`, `/.well-known/oauth-authorization-server`,
  `GET`/`POST /oauth/authorize`, `POST /oauth/register`, `POST /oauth/token`, `POST /mcp`. Contrat : section 10
  de `docs/superpowers/research/2026-09-30-server-api.md`. Pas de fixture : aucune app Bije ne lit ces formats ;
  `server/tests/oauth_test.rs` et `mcp_test.rs` les fixent.

## Clients

Aucun changement. L'agent est un appareil de la liste existante (iPhone, Mac, Android ✅, web ❌ #70). Les
décodeurs ignorent la clé `kind`, qu'aucune app n'affiche pour l'instant.

## Risques acceptés

- Un membre ne peut pas empêcher l'agent d'un autre de lire le groupe (réglage par groupe : hors périmètre).
- L'injection de consignes par les messages des autres est atténuée (consignes, confirmation, annotations,
  scopes, limite d'envoi), pas empêchée : le serveur ne contrôle pas l'agent.
- Hameçonnage par un client inscrit sous un faux nom : la page affiche la destination (le site, ou l'app et
  l'adresse qu'elle reçoit) et « Application non vérifiée ». Les schémas qui ouvrent un navigateur
  (`x-safari-https:`, `googlechrome:`, `intent:`…) sont refusés : la page annoncerait une app, le code irait à un
  site.
- Inscriptions en masse depuis beaucoup d'adresses : au-delà de 5000 clients inscrits jamais utilisés (ni code,
  ni agent), les plus anciens sont effacés. Aucun refus : un plafond qui refuserait permettrait à une seule
  adresse de bloquer toutes les inscriptions.
- Agent qui boucle : 120 requêtes par minute et par agent sur `/mcp` (429), et « dernière activité » mise à jour
  au plus une fois par minute.
- Force brute sur le mot de passe : même limite par IP que la connexion, pas de verrouillage par compte
  (comme aujourd'hui).

## Hors périmètre

Réglage « pas d'agents » par groupe ; mention facultative « via un agent » ; outils pour modifier ou supprimer
un message, démarrer une conversation, envoyer une photo, rejoindre un groupe public ; notifications en direct
(`subscriptions/listen`) ; index `pg_trgm` pour la recherche ; inscription dans les annuaires de connecteurs.
