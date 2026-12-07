# Cohérence entre les clients : design

Date : 2026-10-03
Statut : validé le 2026-10-04, mis à jour avec les livraisons des 3 et 4 octobre
Issues : #16 (Mac), #33 (Android)

## 1. Intention

Bije aura quatre clients : iPhone, Mac et Android en natif, et le web (ajouté le 2026-10-06, #68). Une fonctionnalité visible doit exister et être testée sur chacun, et le serveur doit rester compatible avec toutes les versions de client en circulation. Ce document fixe les règles et l'outillage minimal pour y arriver. Il s'applique avant le client Mac (#16) et le client Android (#33).

Constat de départ : les exemples JSON des tests iOS ont déjà dérivé du serveur. Le `UserDto` des exemples n'a pas les champs de style de bulle ajoutés en octobre, et l'événement `folders.changed` n'y figure pas. Les livraisons du 4 octobre ont creusé l'écart : ni `quick_reactions`, ni `king_user_id`, ni `quick_reactions.changed` n'y sont. Le contrat écrit (`docs/superpowers/research/2026-09-30-server-api.md`) a lui aussi dérivé : les routes `GET /conversations/{id}/leaderboard` et `GET /users/me/stats` et le champ `king_user_id`, livrés le 4 octobre, n'y figurent pas. Rien ne le signale aujourd'hui.

## 2. Les clients

| Client | Code | État |
|---|---|---|
| iPhone | `ios/`, SwiftUI | en production (TestFlight) |
| Mac | `ios/`, la même app SwiftUI | à faire (#16), voir `2026-10-03-macos-client-design.md` |
| Android | `android/`, Kotlin natif | v1 livrée (#33), voir `2026-10-06-android-client-design.md` ; rattrapage #74 |
| Web | `web/`, Svelte (navigateur d'ordinateur) | en cours (#68), voir `2026-10-06-web-client-design.md` |

L'iPhone et le Mac partagent leur code : une fonctionnalité Apple se code une fois, mais se vérifie sur les deux.
Pas d'app Windows ni Linux : le web les couvre (décision du 2026-10-06, qui remplace « ni de web »).

## 3. Règle de livraison

1. Une fonctionnalité visible est livrée sur le serveur et sur tous les clients existants, dans le même lot de travail (un plan d'implémentation, ou une PR quand il n'y a pas de plan).
2. Si un client ne peut pas suivre, on ouvre une issue par client manquant, citée dans la PR et dans le tableau (section 4).
3. Tant qu'un client n'existe pas, sa colonne renvoie à son issue de création (#16, #33) : pas d'issue par fonctionnalité. Le tableau sert alors de liste de rattrapage.
4. Une fonctionnalité sans objet sur une plateforme (l'appareil photo sur Mac, par exemple) est marquée « sans objet », avec une phrase d'explication.
5. Chaque client touché est testé avec ses commandes (README, section Tests).
6. Tout changement d'API met à jour, dans la même PR, le contrat écrit et les exemples de `contract/fixtures/` (section 5).

Ces règles vont dans `CLAUDE.md`, lu par les agents, et dans la section « Travailler sur le projet » du README.

## 4. Tableau des fonctionnalités

`docs/fonctionnalites.md` : une ligne par fonctionnalité visible, une colonne par partie (serveur, iPhone, Mac, web, Android). Valeurs :

- ✅ : livrée ;
- ❌ #n : manquante, suivie par l'issue n ;
- « sans objet », avec une note.

Contenu de départ : les issues et PR livrées, y compris les fonctionnalités livrées sans issue (réactions rapides, stats et roi de la conversation). « Ce que fait l'app » du README ne suffit pas : il ne cite ni la recherche, ni l'appareil photo, ni les stats. Il renverra désormais au tableau. Colonne Mac à ❌ #16, colonne Android à ❌ #33. Chaque PR qui ajoute ou modifie une fonctionnalité met le tableau à jour.

## 5. Contrat d'API

### 5.1 Exemples partagés

Nouveau dossier `contract/` à la racine :

- `contract/fixtures/` : un exemple JSON par format que lit un client. Les 7 exemples actuels quittent `ios/BijeKit/Tests/BijeKitTests/Fixtures/`, sont remis à jour et complétés, pour 19 au total :

| Exemple | Source | État |
|---|---|---|
| `session` | `POST /auth/register`, `POST /auth/login` | existe |
| `devices` | `GET /devices` | existe |
| `users` | `GET /users` | nouveau |
| `user` | `PATCH /users/me` | nouveau |
| `upload` | `POST /media` | existe |
| `conversation_with_members` | `POST /conversations` | nouveau |
| `conversation` | `PATCH /conversations/{id}`, avec `quick_reactions` et `king_user_id` | nouveau |
| `message` | `POST /conversations/{id}/messages`, `PATCH` et `DELETE /messages/{id}` | nouveau |
| `read` | `PUT /conversations/{id}/read` | nouveau |
| `summary` | `POST /conversations/{id}/ai/summary` | existe |
| `folders` | `GET /folders` | nouveau |
| `folder` | `POST /folders`, `PATCH /folders/{id}` | nouveau |
| `quick_reactions` | `GET /quick-reactions` | nouveau |
| `leaderboard` | `GET /conversations/{id}/leaderboard` | nouveau |
| `my_stats` | `GET /users/me/stats` | nouveau |
| `sync_snapshot` | `GET /sync?since=0` | existe, à mettre à jour |
| `sync_events` | `GET /sync?since=N`, un événement de chaque type (section 5 du contrat écrit, dont `folders.changed` et `quick_reactions.changed`) | existe, à compléter |
| `ws_frames` | trames serveur du WebSocket : `poke`, `pong`, `typing`, `presence` | nouveau |
| `error` | toute erreur | existe |

- `contract/README.md` : à quoi sert le dossier, les règles de la section 5.3, et le lien vers le contrat écrit `docs/superpowers/research/2026-09-30-server-api.md`. Ce dernier reste la référence lisible, déjà citée par les plans.

Les cas de robustesse (type d'événement inconnu, clé inconnue) ne sont pas des exemples du contrat : ils restent dans les tests de chaque client.

### 5.2 Vérification

- **Serveur** : `server/tests/contract_test.rs` produit chaque exemple avec le vrai serveur (même banc que les autres tests d'intégration) et compare la forme. Mêmes clés, mêmes types JSON ; `null` est accepté face à n'importe quel type (champs facultatifs) ; dans une liste d'événements ou de trames, la comparaison se fait par `type`, et le test doit produire chaque type présent dans l'exemple. Ajouter, renommer ou retirer un champ côté serveur sans mettre l'exemple à jour fait échouer le test.
- **Clients** : chaque client décode tous les exemples dans ses tests unitaires. `BijeKit` les lit directement dans `contract/fixtures/`, par un chemin relatif au fichier de test : il n'y a plus de copie dans le paquet. Android fait de même (chemin passé aux tests JVM par Gradle, `android/kit/build.gradle.kts`). Le web les lit depuis ses tests Vitest (`web/src/lib/api/fixtures.test.ts`, `web/src/lib/sync/data.test.ts`).
- **CI** : `server.yml` se déclenche aussi sur `contract/**`, dans les PR seulement : un push qui ne touche que `contract/` ne publie pas de nouvelle version du serveur. Les tests Apple restent sur le Mac du développeur : une minute macOS compte pour 10 dans GitHub Actions sur un repo privé.

### 5.3 Compatibilité

- L'API ne change que par ajout : nouveaux champs facultatifs ou nullables. Aucun champ retiré, renommé ou changé de type, aucune route retirée.
- Un client ignore les clés, types d'événements et valeurs qu'il ne connaît pas, avec un rendu neutre. C'est déjà le cas sur iOS.
- Nouveau serveur avec ancien client, nouveau client avec ancien serveur (une route absente, 404, masque la fonctionnalité) : les deux marchent. C'était la règle des « versions mélangées » des plans. Elle devient permanente et vaut pour tous les clients.
- Rien n'est retiré de l'API tant qu'on ne sait pas mesurer quelles versions de client sont encore utilisées.

## 6. Hors périmètre

- Générer le code des clients à partir d'une spec OpenAPI.
- Lancer les tests Apple en CI.
- Suivre les versions de client en circulation, imposer une version minimale.
- Le contenu des notifications push : il diffère entre APNs (Apple) et FCM (Android), il sera traité avec le client Android. Le web n'a que des notifications locales, onglet ouvert ; le Web Push est une issue à part.

## 7. Fichiers touchés

- `CLAUDE.md`, `README.md` : règles, organisation du repo, tests ; « Ce que fait l'app » renvoie au tableau.
- `docs/superpowers/research/2026-09-30-server-api.md` : ajout du classement, des stats et de `king_user_id`.
- `docs/fonctionnalites.md` : nouveau.
- `contract/README.md`, `contract/fixtures/` : nouveaux (exemples déplacés et complétés).
- `ios/BijeKit/Package.swift`, `ios/BijeKit/Tests/BijeKitTests/Support/Fixtures.swift` : lecture des exemples partagés.
- `server/tests/contract_test.rs` : nouveau.
- `.github/workflows/server.yml` : déclenchement sur `contract/**`.

## 8. Critères de fin

- `cargo test` passe avec le test de contrat. Renommer un champ d'un DTO du serveur le fait échouer (vérifié une fois à la main).
- `swift test` passe en lisant `contract/fixtures/`.
- `docs/fonctionnalites.md` liste toutes les fonctionnalités livrées, avec ou sans issue.
- Le contrat écrit décrit toutes les routes déclarées dans `server/src/app.rs`.
