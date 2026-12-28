<p align="center"><img src="docs/brand/bije-logo.svg" width="96" alt="Bije"></p>

# Bije

Messagerie auto-hébergée façon WhatsApp, pour la famille et les amis, avec une IA qui participe aux
conversations (`@ia`) et un résumé privé des messages non lus.

- **Serveur** en Rust (axum, sqlx, PostgreSQL), qui sert aussi l'app web. Chaque communauté peut héberger le sien.
- **Apps** : iPhone et Mac (SwiftUI), Android (Kotlin, Jetpack Compose), web (Svelte).
- **IA** facultative, au choix de l'administrateur du serveur : Anthropic, OpenAI, Google, Mistral, OpenRouter, Vercel AI
  Gateway, ou un modèle à soi avec [Ollama](https://ollama.com) ou tout serveur compatible OpenAI.

Le code garde le nom `bijsender` (crates, identifiants) ; l'app s'appelle **Bije**.

Pourquoi « Bije » ?

Dans la vie, on dit : bije, ça veut dire cool, mais encore plus que cool. Vraiment bije.

Mais en poésie, on dit :

> Un rire au bout du fil, un soleil sur la tige,  
> Un message qui tombe à pic, comme un prodige,  
> Un bon présage au réveil, léger comme une voltige :  
> Ça, c'est bije.
>
> Mais gare au revers, celui qui nous fatigue,  
> Le colis égaré, l'embrouille, l'intrigue,  
> Le dossier qui s'enlise et que rien n'endigue :  
> Ça, c'est la gigue.
>
> Alors ici, entre nous, une seule règle oblige :  
> Chasser la gigue, et semer du bije.

## Sommaire

- [Ce que fait l'app](#ce-que-fait-lapp)
- [Architecture](#architecture)
- [Héberger son serveur](#héberger-son-serveur)
- [Organisation du repo](#organisation-du-repo)
- [Contribuer](#contribuer)
- [Lancer en local](#lancer-en-local)
- [Tests](#tests)
- [Secrets : ce qui ne va jamais dans le repo](#secrets--ce-qui-ne-va-jamais-dans-le-repo)
- [Documentation détaillée](#documentation-détaillée)
- [Licence](#licence)

## Ce que fait l'app

- Conversations privées et groupes, texte, photos et fichiers (25 Mo au plus), réponses, réactions, modification et
  suppression.
- Groupes publics ou privés, comme les canaux de Slack : un groupe public se trouve et se rejoint seul, un groupe
  privé sur invitation d'un admin. La liste montre `#` devant un groupe public, un cadenas devant un groupe privé.
- Les emojis du menu de réaction se personnalisent : par utilisateur, par conversation, et pour tout un groupe par ses admins (chaque niveau se réinitialise vers le suivant).
- Accusés de lecture, « Qui a lu » sur chaque message (glisser vers la gauche ou clic droit), indicateur « en train
  d'écrire », notifications push.
- Fonctionne hors ligne : les messages sont gardés sur l'appareil (SQLite) et envoyés au retour du réseau.
- Partager vers Bije depuis n'importe quelle app (iPhone et Android) : un lien, un texte, des photos, des vidéos ou
  des fichiers, vers la conversation choisie ; tes conversations y sont aussi proposées directement.
- `@ia` dans un groupe : l'IA lit les derniers messages et répond dans la conversation. Elle peut chercher sur internet et
  faire des calculs en exécutant du code, selon le fournisseur.
- Un service d'IA extérieur ne lit un groupe que si l'un de ses admins l'a autorisé, et jamais une conversation à deux.
- Résumé des non-lus : l'IA résume pour toi seul ce que tu as manqué, par sujet.
- Ton propre agent IA (Claude, ChatGPT, Cursor…) se branche sur ton compte par MCP, à
  `https://<ton-serveur>/mcp` : il lit, cherche, fait le point sur tes non-lus et, si tu l'autorises, répond
  en ton nom. Voir [`server/README.md`](server/README.md#agents-ia-mcp).
- Pas d'inscription ouverte : on entre uniquement avec un lien d'invitation.

Liste complète, plateforme par plateforme : [docs/fonctionnalites.md](docs/fonctionnalites.md).

## Architecture

```
 Apps (iPhone, Mac,            Serveur Bije                      IA (facultative)
 Android, web)
 ┌──────────────────┐ HTTPS + ┌────────────────────────┐  HTTP   ┌──────────────────┐
 │ base locale      │ Web-    │ Rust : API, temps réel │ ──────▶ │ Un fournisseur,  │
 │ (SQLite), envoi  │ Socket  │ PostgreSQL, médias     │         │ ou son Ollama    │
 │ hors ligne       │ ──────▶ │ site web               │         └──────────────────┘
 └──────────────────┘         └────────────────────────┘
          ▲                               │
          └── notifications push (APNs, FCM, Web Push)
```

Le design complet : `docs/superpowers/specs/2026-09-30-bijsender-design.md`. La description de l'API est générée
depuis le code (OpenAPI 3.1) : chaque serveur la sert à `/openapi.json` et la met en page à `/docs/api`.

## Héberger son serveur

Chaque communauté peut avoir son serveur : ses comptes, ses conversations et, si elle veut, son IA. Le serveur tourne
avec une base PostgreSQL et un dossier pour les médias ; il sert aussi l'app web.

[![Deploy on Railway](https://railway.com/button.svg)](https://railway.com/deploy/_aT9gZ?referralCode=t3ZYlw)

- Sans terminal : le bouton ci-dessus, expliqué sur la page [Héberger ton serveur](https://chat.bije.dev/heberger.html) (deux champs, puis le premier compte depuis le navigateur avec le code d'installation `SETUP_CODE`).
- Railway à la main, Docker, publication du modèle Railway : [`deploy/railway.md`](deploy/railway.md).
- Configuration : [`server/README.md`](server/README.md).

Pas d'inscription ouverte : chaque compte invite depuis l'app (Réglages › « Inviter quelqu'un »), et l'exploitant
peut aussi taper `server invite <inscriptions> <jours>`, qui affiche un lien. Le premier compte d'un serveur neuf
reçoit le groupe « Modération », où arrivent les signalements. Les apps se connectent à n'importe quel serveur
(section « Serveur » de l'écran d'accueil).

## Organisation du repo

| Dossier | Contenu |
|---|---|
| `server/` | Le serveur Rust : API, WebSocket, IA, push. Voir [`server/README.md`](server/README.md). |
| `ai/` | Le programme qui parle aux fournisseurs d'IA (AI SDK de Vercel, Node), lancé par le serveur. Voir [`ai/README.md`](ai/README.md). |
| `ios/` | L'app iPhone. `ios/BijeKit/` (tout le code testable), `ios/Bije/` (écrans SwiftUI), projet généré par XcodeGen depuis `ios/project.yml`. Voir [`ios/README.md`](ios/README.md). |
| `android/` | L'app Android (Kotlin, Jetpack Compose). `android/kit/` (tout le code testable, l'équivalent de BijeKit), `android/app/` (écrans). Voir [`android/README.md`](android/README.md). |
| `web/` | L'app web (Svelte), servie par le serveur. |
| `relay/` | Le relais des notifications iPhone, Mac et Android (`bije-relay`), commun à tous les serveurs. Voir [`relay/README.md`](relay/README.md). |
| `push-core/` | L'envoi vers Apple (APNs) et Google (FCM), partagé par le serveur et le relais. |
| `deploy/` | Le déploiement : image Docker, scripts de l'instance de référence (compilation, bascule, retour arrière, sauvegardes). Voir [`deploy/README.md`](deploy/README.md). |
| `contract/` | Exemples JSON de l'API partagés par le serveur et les apps, vérifiés par les tests des deux côtés. Voir [`contract/README.md`](contract/README.md). |
| `.github/workflows/` | CI/CD du serveur et de l'app Android (GitHub Actions). |
| `ios/ci_scripts/` | Scripts Xcode Cloud (CI/CD de l'app). |
| `docs/` | Design, plans d'implémentation, recherches, suivis, logo. |

## Contribuer

Deux branches longues :

- **`develop`** (branche par défaut) : le travail du quotidien. Rien n'y est déployé, les tests y tournent.
- **`main`** : les versions publiées. Tout ce qui y arrive part sur l'instance de référence et sur TestFlight
  ([`docs/exploitation.md`](docs/exploitation.md)).

**Règle d'or : on passe par des pull requests, et on ne pousse jamais directement sur `main`.**

1. Pars de `develop` : `git switch develop && git pull && git switch -c ma-modif`
2. Code, puis lance les tests de la partie touchée (voir [Tests](#tests)).
3. Pousse et ouvre une PR vers `develop` (c'est la cible par défaut) : GitHub lance les tests du
   serveur, du web, des scripts de déploiement et d'Android. Depuis un fork, un mainteneur approuve d'abord
   leur lancement.
4. Quand c'est vert et relu, on fusionne dans `develop`. Rien ne part en production.
5. **Sortie d'une version** : une petite PR vers `develop` date la section `## Prochaine version` de
   `docs/notes-de-version.md`, puis un mainteneur ouvre une PR `develop → main` et la fusionne. Un seul déploiement
   serveur et un seul build TestFlight pour tout ce qui s'est accumulé ; les notes partent dans TestFlight, les
   releases GitHub et le groupe choisi par `deploy/release-group.sh`.

Les issues citées par `Closes #n` se ferment à la fusion dans `develop` (branche par défaut), donc
avant la sortie en production.

Conventions :

- Langue : échanges et docs en **français** ; code, identifiants et messages de commit en **anglais**.
- Une adresse de serveur, un nom de compte d'hébergement ou une IP réelle ne vont jamais dans le dépôt : dans la
  doc, `moncompte`, `example.org` et les adresses de documentation (`203.0.113.x`, `198.51.100.x`).
- Messages de commit : `feat(server): …`, `fix(ios): …`, `docs(deploy): …`, `ci(server): …`
- **Base de données : migrations additives uniquement** (ajouter tables, colonnes nullables ou avec
  défaut, index). Jamais de `DROP`/`RENAME` dans la même release : en cas de retour arrière, l'ancienne
  version du serveur doit encore marcher sur le nouveau schéma.
- Avant de toucher à l'architecture, lire le design : `docs/superpowers/specs/2026-09-30-bijsender-design.md`.
- **Plusieurs clients** : une fonctionnalité visible arrive sur le serveur et sur tous les clients (iPhone, Mac,
  web, Android), ou une issue suit chaque client manquant. Tableau : [docs/fonctionnalites.md](docs/fonctionnalites.md).
  Règles complètes : `CLAUDE.md`, section « Règles multi-clients ».

## Lancer en local

### Prérequis (Mac)

- PostgreSQL (`brew install postgresql@16`), Rust via `rustup`
- Xcode 27 et `brew install xcodegen`
- Facultatif, pour l'IA : Node 22.13 ou plus, et la clé d'un fournisseur ou un Ollama ; sinon `AI_PROVIDER=none` (tout
  marche, l'IA répond « indisponible »)

### Serveur

```bash
(cd ai && npm ci && npm run build)   # facultatif : l'IA
cd server
cp .env.example .env        # puis ajuster
createdb bijsender
cargo run                   # migrations au démarrage, écoute sur 127.0.0.1:8080
cargo run -- invite 1 7     # une invitation : 1 inscription, 7 jours
```

### App iPhone

```bash
cd ios
xcodegen generate           # après chaque modification de project.yml ou ajout de fichier
open Bije.xcodeproj
```

En Debug, l'app vise `http://localhost:8080` ; la section « Serveur » de l'écran d'accueil permet d'en choisir
un autre. Lance-la dans le simulateur, colle le lien d'invitation
à l'accueil. Pour tester sur un vrai iPhone contre le serveur du Mac : voir
[`ios/README.md`](ios/README.md#tester-sur-un-iphone-contre-le-serveur-du-mac).

### App Mac

La même app, construite pour macOS : voir [`ios/README.md`](ios/README.md#app-mac) (signature locale,
sans compte Apple).

## Tests

| Partie | Commande | Remarque |
|---|---|---|
| IA | `cd ai && npm ci && npm test && npm run check && npm run build` | De faux fournisseurs, sans clé. À lancer avant les tests du serveur, dont un lance ce programme |
| Serveur | `cd server && cargo test` | Postgres local requis (`TEST_DATABASE_URL`, défaut `postgres://localhost/postgres`) ; inclut `contract_test` (forme des réponses face à `contract/fixtures`) |
| Relais | `cd relay && cargo test && cargo test -p bije-push` | sans base ; faux Apple et Google |
| Serveur (lint) | `cd server && cargo clippy --all-targets -- -D warnings` | |
| App (logique) | `cd ios/BijeKit && swift test` | Sur le Mac, sans simulateur |
| App (UI) | `xcodebuild test -project ios/Bije.xcodeproj -scheme Bije -destination 'platform=iOS Simulator,name=iPhone 18 Pro' -only-testing:BijeUITests` | Voir `ios/README.md` pour le test de fumée |
| Web (logique) | `cd web && npm test && npm run check` | Vitest (dont les exemples de `contract/fixtures`) et vérification des types |
| Web (parcours) | `cd ai && npm run build`, `cd server && cargo build` puis `cd web && npm run build && npm run e2e` | Playwright contre un serveur local et une base neuve (`bije_web_e2e`) ; installer le navigateur une fois : `npx playwright install chromium` ; Node ≥ 22.6 (`--experimental-strip-types`) |
| Android | `cd android && ./gradlew :kit:testDebugUnitTest :app:testDebugUnitTest` | JVM (Robolectric), sans émulateur ; JDK d'Android Studio, voir [`android/README.md`](android/README.md) |
| Scripts de déploiement | `deploy/tests/run.sh` | Ne touche rien à distance |
| Instance de référence, en direct | `deploy/verify.sh` et `~/bije/current/verify-remote.sh` | Voir [`docs/exploitation.md`](docs/exploitation.md) |

## Secrets : ce qui ne va jamais dans le repo

- `server/.env`, `deploy/deploy.env`, et sur un serveur son `.env` et `autodeploy.env`.
- Les clés de push (APNs `.p8`, compte de service Firebase), les clés de signature (`.jks`), les mots de passe de
  base, les jetons : jamais dans un fichier suivi, un message, un commit ou une ligne de commande.

Ces fichiers sont dans `.gitignore`, et GitHub refuse un push qui contient un secret reconnu. En cas de doute :
`git status` avant chaque commit.

Une faille de sécurité se signale en privé : [`SECURITY.md`](SECURITY.md).

## Documentation détaillée

- Design : `docs/superpowers/specs/2026-09-30-bijsender-design.md`
- Fonctionnalités, client par client : [`docs/fonctionnalites.md`](docs/fonctionnalites.md)
- Serveur : [`server/README.md`](server/README.md) — configuration, limites, santé, IA, push, agents (MCP)
- Apps iPhone et Mac : [`ios/README.md`](ios/README.md) — build, tests, TestFlight, Xcode Cloud
- App Android : [`android/README.md`](android/README.md) — outillage, tests, publication de l'APK
- Héberger son propre serveur (Railway, Docker) : [`deploy/railway.md`](deploy/railway.md)
- Contrat de l'API : [`contract/README.md`](contract/README.md)
- Exploitation de l'instance de référence : [`docs/exploitation.md`](docs/exploitation.md) et
  [`deploy/README.md`](deploy/README.md)
- Notes de version : [`docs/notes-de-version.md`](docs/notes-de-version.md)

## Licence

Bije est un logiciel libre sous [licence MIT](LICENSE) : chacun peut l'utiliser, le modifier, le redistribuer et héberger son propre serveur, à condition de garder la mention de copyright et la licence.
