# Client web : design

Date : 2026-10-06
Statut : validé le 2026-10-06. Rattrapage des fonctionnalités hors socle : #70
Issue : #68. S'appuie sur `2026-10-03-client-parity-design.md` (règles de cohérence entre clients), modifié par ce lot pour accueillir le web.

## 1. Intention

Pouvoir discuter sur Bije depuis un **ordinateur qui n'a pas l'app Mac** : PC Windows ou Linux, ordinateur du travail. On lève la règle « Pas de web » : le web devient un client à part entière, soumis aux mêmes règles de parité que l'iPhone, le Mac et Android.

Critères de réussite de la v1 :
- Depuis Chrome, Firefox, Edge ou Safari récents sur ordinateur, on se connecte (ou on s'inscrit avec un lien d'invitation) et on lit et écrit dans ses conversations.
- Les messages arrivent en temps réel, sans recharger la page.
- On est prévenu d'un nouveau message quand l'onglet est ouvert mais pas au premier plan.
- L'iPhone et le Mac ne changent pas : le serveur n'évolue que par ajout, leurs tests restent verts.
- Chaque ligne de `docs/fonctionnalites.md` a une colonne Web : ✅, « sans objet » justifié, ou ❌ avec son issue.

## 2. Décisions

| Sujet | Décision |
|---|---|
| Écran | Ordinateur uniquement (fenêtre de 1024 px de large ou plus). Pas d'affichage mobile : Android reste couvert par #33. Sur un téléphone (écran tactile dont le petit côté fait moins de 600 px), le site affiche seulement une page qui renvoie vers l'app, avec le lien d'invitation à copier s'il vient d'une invitation (ajout du 2026-10-06). |
| Stack | Svelte 5, Vite, TypeScript, dans `web/`. |
| Hébergement | Le serveur Rust sert le site sur `bije.pariente.org`, même origine que l'API : pas de CORS. |
| Authentification | Cookie de session, pas de jeton dans le JavaScript (section 4). |
| Données | En mémoire, alimentées par `/sync` et le WebSocket. Pas de stockage local en v1 : recharger la page resynchronise. Depuis #70 : une copie des données et des envois en attente est gardée dans le navigateur (IndexedDB, `web/src/lib/store/cache.ts`), affichée dès le rechargement et effacée à la déconnexion. |
| Périmètre | Socle d'abord (section 6), puis une seule issue « rattrapage web » pour tout le reste, redécoupée plus tard si besoin. |
| Notifications | Onglet ouvert seulement (API Notification). Web Push (onglet fermé) dans une issue à part. |

## 3. Architecture

```
navigateur ── https://bije.pariente.org ──► proxy alwaysdata ──► serveur Rust (127.0.0.1:8300)
                                                                  ├─ API JSON, /sync, /media, /ws (inchangés + ajouts)
                                                                  └─ fichiers du site (web/dist), repli sur index.html
```

Le site est une application d'une seule page. Le serveur sert `web/dist` (`tower-http` `ServeDir`) pour toute route qui n'est pas une route de l'API, avec repli sur `index.html` : `/`, `/invite/{code}`, `/c/{conversation_id}` s'ouvrent dans l'app. Les réponses du site portent une politique de sécurité de contenu stricte (scripts et styles de la même origine seulement, `connect-src 'self'`, `img-src 'self' blob:`).

Code du client, par unités qui se testent seules :
- `api/` : appels HTTP (fetch, cookie envoyé automatiquement), erreurs du contrat (section 8 du contrat).
- `sync/` : le moteur de synchronisation. Applique un snapshot puis les événements, gère `has_more` et `sync_reset`. Pur : entrée JSON, sortie état. C'est l'équivalent de `SyncEngine` dans BijeKit.
- `live/` : le WebSocket (ping toutes les 30 s, reconnexion avec attente croissante, `poke` qui déclenche `/sync`, `typing`, `presence`).
- `outbox/` : les envois en attente (messages, photos), avec `client_id` réutilisé à chaque réessai comme le veut le contrat.
- `logic/` : la logique de présentation réécrite depuis BijeKit en TypeScript (Markdown, mentions, regroupement des bulles, textes des notifications `LocalAlert`).
- `ui/` : les composants Svelte.

## 4. Serveur : ajouts

Le serveur n'évolue que par ajout. Le contrat écrit (`docs/superpowers/research/2026-09-30-server-api.md`) et `contract/fixtures/` sont mis à jour dans la même PR.

### 4.1 Session par cookie

Un navigateur ne peut pas envoyer l'en-tête `Authorization` sur un WebSocket ni sur une balise `<img>`. Le web utilise donc un cookie :
- `POST /auth/web/login` et `POST /auth/web/register` : mêmes corps et mêmes règles que `/auth/login` et `/auth/register` (limite de débit comprise). Réponse 200 ou 201 `{"user": UserDto, "device_id": uuid}`, sans jeton dans le corps, et `Set-Cookie: bije_session=<jeton>; HttpOnly; Secure; SameSite=Strict; Path=/; Max-Age=31536000`. Le jeton est le même que celui d'un appareil natif (un appareil créé par connexion, jeton stocké haché).
- L'extracteur d'authentification accepte le cookie `bije_session` quand il n'y a pas d'en-tête `Authorization`. L'en-tête reste prioritaire : les clients natifs ne changent pas.
- `POST /auth/logout` efface aussi le cookie (`Max-Age=0`).
- Protection contre les requêtes forgées depuis un autre site : `SameSite=Strict`, plus une exigence pour toute requête authentifiée par cookie qui n'est pas un `GET` : l'en-tête `X-Bije-Client: web` doit être présent, sinon 403 `forbidden` (nouveau code d'erreur, ajouté au contrat). Un autre site ne peut pas l'ajouter sans autorisation CORS, que le serveur ne donne jamais.
- `GET /ws` authentifié par cookie : l'en-tête `Origin` doit être celui de `PUBLIC_URL`, sinon 403 `forbidden`.
- `GET /auth/web/session` : 200 `{"user": UserDto, "device_id": uuid}` si le cookie est valide, 401 sinon. Le site s'en sert au chargement pour savoir s'il affiche la connexion.

### 4.2 Historique plus ancien

Le snapshot ne contient que les 50 derniers messages de chaque conversation, et aucune route ne sert l'historique plus ancien (contrat, section 4). L'iPhone garde ce qu'il a reçu ; le web, sans stockage, perdrait tout au rechargement. Ajout :
- `GET /conversations/{id}/messages?before=<seq>&limit=<n>` : 200 `{"messages": [MessageDto], "reactions": [ReactionDto]}`, les `n` messages (50 par défaut, 100 au plus) de `seq` strictement inférieur à `before`, par `seq` croissant, supprimés compris (comme le snapshot). 403 `not_member` si l'appelant n'est pas membre. Le web le demande quand on remonte en haut de la conversation. Les clients natifs pourront s'en servir plus tard.

### 4.3 Servir le site

- Fonction `fs` de `tower-http`. Dossier configurable par la variable `WEB_DIR` (par défaut `web/dist` à côté du binaire dans le paquet). Si le dossier n'existe pas, le serveur démarre quand même et `/` répond 404 comme aujourd'hui.
- Les fichiers à nom haché (`/assets/*`) sont servis avec `Cache-Control: public, max-age=31536000, immutable`, `index.html` avec `no-cache`.
- Les routes de l'API gardent la priorité : le site n'est qu'un repli.

## 5. Écrans

Même organisation que le Mac (`2026-10-03-macos-client-design.md`, section 4) :
- **Connexion** : nom et mot de passe. **Inscription** sur `/invite/{code}` : nom, mot de passe, code pris dans l'adresse.
- **Fenêtre principale** à deux colonnes : liste des conversations à gauche (nom, dernier message, heure, pastille de non-lus, recherche par nom), conversation à droite.
- **Conversation** : en-tête (photo, nom, membres ou « en ligne »), messages en bulles regroupées comme sur l'iPhone, champ de saisie (Entrée envoie, Maj+Entrée va à la ligne), bouton photo, indicateur « écrit… ». Remonter en haut charge l'historique plus ancien (4.2).
- **Panneau d'infos** à droite : membres et sourdine, en lecture seule en v1.
- **Plusieurs onglets** : le serveur ne garde qu'une connexion temps réel par appareil, et tous les onglets d'un navigateur partagent le même appareil. Un seul onglet est actif : les autres affichent « Bije est ouvert dans un autre onglet » avec un bouton « Utiliser ici » (`BroadcastChannel`).

## 6. Socle v1

| Fonctionnalité | Détail |
|---|---|
| Connexion, inscription par invitation, déconnexion | 4.1 et section 5 |
| Liste des conversations avec non-lus | tri par dernier message, recherche par nom |
| Messages texte | Markdown affiché comme sur l'iPhone, mentions surlignées |
| Photos | affichage (miniature, plein écran au clic), envoi depuis un fichier, par glisser-déposer ou en collant une image ; conversion en JPEG dans le navigateur avant l'envoi (le serveur n'accepte que JPEG et PNG) |
| Répondre à un message | citation dans la bulle, clic sur la citation pour remonter à l'original |
| Réactions | ajouter ou retirer une réaction parmi les réactions rapides, voir qui a réagi |
| Lu et non-lu | `PUT /conversations/{id}/read` quand la conversation est à l'écran et l'onglet visible ; « Lu par n » sur mes messages |
| Temps réel | `poke`, « écrit… », présence |
| Notifications | section 7 |

Tout le reste du tableau (modifier ou supprimer un message, dossiers, styles de bulles, résumé IA, stats, réactions rapides personnalisées, profil et photo de profil, création de groupes, etc.) passe à ❌ à la sortie de la v1, avec **une seule issue** « Web : rattrapage des fonctionnalités », qui liste les lignes manquantes en cases à cocher. On la redécoupe plus tard si besoin, sans jamais dépasser trois issues pour ce rattrapage. C'est une exception à la règle « une issue par client manquant » (règle de livraison, point 2), décidée par Jérémy le 2026-10-06 : 30 issues d'un coup noieraient le backlog.

## 7. Notifications

- Permission demandée par un bouton « Activer les notifications » (les navigateurs refusent une demande sans geste de l'utilisateur), pas au chargement.
- Quand l'onglet n'est pas visible (`document.visibilityState`), chaque nouveau message reçu par `/sync` passe par la même règle que le Mac (`LocalAlert`) : pas mes messages, pas les lignes système, rien de plus vieux que 120 s, sourdine respectée sauf mention. Titre et texte identiques au push.
- Clic sur la notification : l'onglet passe au premier plan sur la conversation.
- Le titre de l'onglet affiche le nombre de non-lus : `(3) Bije`.
- Le serveur ne pousse rien vers l'appareil web (il n'a pas de jeton APNs) ; les autres appareils de la personne ne changent pas.

## 8. Tests

- **Logique (Vitest)** : moteur de synchronisation, outbox, Markdown, mentions, regroupement, notifications. Chaque exemple de `contract/fixtures/` est décodé par les tests du web, comme par ceux de l'iPhone.
- **Parcours (Playwright)**, contre un serveur local et sa base Postgres de test : connexion, inscription par invitation, envoi d'un texte et d'une photo, réception en temps réel depuis un second utilisateur, réaction, réponse, historique plus ancien, notification avec l'onglet masqué.
- **Serveur (`cargo test`)** : cookie (connexion, session, déconnexion, priorité de l'en-tête, en-tête `X-Bije-Client` exigé, origine du WebSocket), historique (4.2), service du site (repli, priorité de l'API, cache).
- Commandes ajoutées à la section Tests du README.

## 9. Mise en ligne

- `deploy/build.sh` construit aussi `web/` (`npm ci && npm run build`) ; `deploy/package.sh` ajoute `web/dist` au paquet ; `autodeploy.sh` l'installe avec le binaire. Un push sur `main` touchant `web/` déclenche la publication, comme `server/`.
- Vérifier l'espace disque du compte alwaysdata avant la première mise en ligne : il est presque plein (`deploy/README.md`).
- `deploy/verify.sh` vérifie que `/` sert le site et que `/health` répond toujours en JSON.

## 10. Règles et docs

Mis à jour dans ce lot :
- `CLAUDE.md` et `2026-10-03-client-parity-design.md` : « Pas de Windows, de Linux ni de web » devient « Pas de Windows ni de Linux natifs : le web les couvre » ; le web entre dans la liste des clients, la règle de livraison, le décodage des exemples et la note sur les notifications.
- `2026-09-30-bijsender-design.md` : le web sort de la liste « Dehors ».
- `README.md` : liste des clients, section Tests.
- `docs/fonctionnalites.md` : colonne Web. Tant que la v1 n'est pas en ligne, elle renvoie à #68 ; à la sortie, les lignes hors socle renvoient à l'issue de rattrapage (section 6).

Ce changement de règle concerne le repo de Justin : il le valide en relisant la PR.

## 11. Effet sur l'iPhone et le Mac

Aucun changement à faire dans les apps, et rien ne change pour elles :
- Elles envoient toujours l'en-tête `Authorization`, qui reste prioritaire sur le cookie ; l'en-tête `X-Bije-Client` et le contrôle d'origine ne s'appliquent qu'aux requêtes authentifiées par cookie.
- Les nouvelles routes (`/auth/web/*`, historique plus ancien) sont des ajouts qu'elles n'appellent pas. Le code d'erreur `forbidden` ne peut pas leur être renvoyé.
- Effets visibles, voulus : une session web apparaît dans la liste « Appareils » de la personne (et se déconnecte de là), et une personne connectée sur le web apparaît « en ligne » pour les autres.
- Les push vers l'iPhone ne changent pas : la règle « appareil actif » vaut appareil par appareil.

## 12. Hors périmètre de la v1

- Affichage mobile, application installable (PWA).
- Web Push (notifications onglet fermé) : service worker côté navigateur, envoi push côté serveur, nouvelle route d'abonnement. Issue à part.
- Stockage local et hors ligne (livré ensuite, #70 : copie IndexedDB des données et des envois en attente ; sans service worker, une page rechargée sans réseau ne se charge pas).
- Toutes les fonctionnalités hors socle (section 6).

## 13. Critères de fin de la v1

- Les tests Vitest, Playwright et `cargo test` sont verts ; l'iPhone et le Mac passent leurs tests sans changement.
- Le site est en ligne sur `bije.pariente.org`, vérifié à la main par Jérémy sur Chrome et Firefox au moins.
- `docs/fonctionnalites.md` a sa colonne Web à jour et l'issue de rattrapage est ouverte.
