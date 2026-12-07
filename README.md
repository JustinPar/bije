<p align="center"><img src="docs/brand/bije-logo.svg" width="96" alt="Bije"></p>

# Bije

Messagerie auto-hébergée façon WhatsApp, pour la famille et les amis, avec une IA qui participe aux
conversations (`@ia`) et un résumé privé des messages non lus.

- **Serveur** Rust (axum, sqlx, PostgreSQL), hébergé chez alwaysdata : https://bije.pariente.org
- **App iPhone** SwiftUI (GRDB, Nuke), distribuée par TestFlight
- **IA** : Ollama sur un serveur à la maison (RTX 4090, modèle `gemma4:31b`), joint par Tailscale

Le repo s'appelle `bijsender`, l'app s'appelle **Bije**.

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
- [Organisation du repo](#organisation-du-repo)
- [Travailler sur le projet](#travailler-sur-le-projet)
- [Ce qui se passe quand on pousse sur `main`](#ce-qui-se-passe-quand-on-pousse-sur-main)
- [Lancer en local](#lancer-en-local)
- [Production](#production)
- [Inviter quelqu'un](#inviter-quelquun)
- [L'IA](#lia)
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
  d'écrire », notifications push (APNs).
- Fonctionne hors ligne : les messages sont stockés sur l'iPhone (SQLite) et envoyés au retour du réseau.
- Partager vers Bije depuis n'importe quelle app (iPhone et Android) : un lien, un texte, des photos, des vidéos ou
  des fichiers, vers la conversation choisie.
- `@ia` dans un groupe : l'IA lit les derniers messages et répond dans la conversation.
- Résumé des non-lus : l'IA résume pour toi seul ce que tu as manqué, par sujet.
- Ton propre agent IA (Claude, ChatGPT, Cursor…) se branche sur ton compte par MCP, à
  `https://bije.pariente.org/mcp` : il lit, cherche, fait le point sur tes non-lus et, si tu l'autorises, répond
  en ton nom. Voir [`server/README.md`](server/README.md#agents-ia-mcp).
- Pas d'inscription ouverte : on entre uniquement avec un lien d'invitation.

Liste complète, plateforme par plateforme : [docs/fonctionnalites.md](docs/fonctionnalites.md).

## Architecture

```
 iPhone (Bije)                        alwaysdata (compte moncompte)                  Maison
 ┌──────────────┐   HTTPS + WebSocket  ┌──────────────────────────────┐  Tailscale   ┌───────────────┐
 │ SwiftUI      │ ───────────────────▶ │ proxy alwaysdata (TLS)       │ ───────────▶ │ tourllm       │
 │ GRDB (local) │  bije.pariente.org   │   └▶ serveur Rust :8300      │  (proxy      │ Ollama :11434 │
 └──────────────┘                      │      PostgreSQL, médias      │   :8301)     │ gemma4:31b    │
        ▲                              └──────────────────────────────┘              └───────────────┘
        └──────────── notifications push (APNs) ◀───────┘
```

## Organisation du repo

| Dossier | Contenu |
|---|---|
| `server/` | Le serveur Rust : API, WebSocket, IA, push. Voir [`server/README.md`](server/README.md). |
| `ios/` | L'app iPhone. `ios/BijeKit/` (tout le code testable), `ios/Bije/` (écrans SwiftUI), projet généré par XcodeGen depuis `ios/project.yml`. Voir [`ios/README.md`](ios/README.md). |
| `android/` | L'app Android (Kotlin, Jetpack Compose). `android/kit/` (tout le code testable, l'équivalent de BijeKit), `android/app/` (écrans). Voir [`android/README.md`](android/README.md). |
| `deploy/` | Tout le déploiement : compilation, envoi, bascule, retour arrière, vérifications, invitations. Voir [`deploy/README.md`](deploy/README.md). |
| `contract/` | Exemples JSON de l'API partagés par le serveur et les apps, vérifiés par les tests des deux côtés. Voir [`contract/README.md`](contract/README.md). |
| `.github/workflows/` | CI/CD du serveur et de l'app Android (GitHub Actions). |
| `ios/ci_scripts/` | Scripts Xcode Cloud (CI/CD de l'app). |
| `docs/` | Design, plans d'implémentation, recherches, suivis, logo. |

## Travailler sur le projet

Deux branches longues :

- **`develop`** (branche par défaut) : le travail du quotidien. Rien n'y est déployé, les tests y tournent.
- **`main`** : la production. Tout ce qui y arrive part en ligne tout seul (serveur en quelques
  minutes, app sur TestFlight).

**Règle d'or : on passe par des pull requests, et on ne pousse jamais directement sur `main`.** Le
compte GitHub étant gratuit, rien ne l'interdit techniquement : c'est une règle d'équipe.

1. Pars de `develop` : `git switch develop && git pull && git switch -c ma-modif`
2. Code, puis lance les tests de la partie touchée (voir [Tests](#tests)).
3. Pousse et ouvre une PR vers `develop` (c'est la cible par défaut) : GitHub lance les tests du
   serveur et des scripts de déploiement.
4. Quand c'est vert et relu, on fusionne dans `develop`. Rien ne part en production.
5. **Sortie d'une version** : une petite PR vers `develop` date la section `## Prochaine version` de
   `docs/notes-de-version.md`, puis Justin ouvre une PR `develop → main` et la fusionne. Un seul déploiement
   serveur et un seul build TestFlight pour tout ce qui s'est accumulé ; les notes partent dans TestFlight, les
   releases GitHub et le groupe choisi par `deploy/release-group.sh`.

Les issues citées par `Closes #n` se ferment à la fusion dans `develop` (branche par défaut), donc
avant la sortie en production.

Conventions :

- Langue : échanges et docs en **français** ; code, identifiants et messages de commit en **anglais**.
- Messages de commit : `feat(server): …`, `fix(ios): …`, `docs(deploy): …`, `ci(server): …`
- **Base de données : migrations additives uniquement** (ajouter tables, colonnes nullables ou avec
  défaut, index). Jamais de `DROP`/`RENAME` dans la même release : en cas de retour arrière, l'ancienne
  version du serveur doit encore marcher sur le nouveau schéma.
- Avant de toucher à l'architecture, lire le design : `docs/superpowers/specs/2026-09-30-bijsender-design.md`.
- **Plusieurs clients** : une fonctionnalité visible arrive sur le serveur et sur tous les clients (iPhone, Mac,
  web, Android), ou une issue suit chaque client manquant. Tableau : [docs/fonctionnalites.md](docs/fonctionnalites.md).
  Règles complètes : `CLAUDE.md`, section « Règles multi-clients ».

## Ce qui se passe quand on pousse sur `main`

| Tu modifies… | Ce qui se déclenche | Résultat |
|---|---|---|
| `server/` ou `deploy/` | GitHub Actions (`server.yml`) : `cargo test` + tests des scripts, compilation Linux, release GitHub `server-<commit>` | Le serveur alwaysdata installe la release dans les 2 minutes qui suivent, vérifie `/health` et revient en arrière tout seul si ça ne répond pas. |
| `ios/` | Xcode Cloud (workflow « Default ») : archive, vérifications, envoi TestFlight | Nouveau build TestFlight. Testeurs internes : tout de suite. Groupe externe « Famille » : après la revue bêta d'Apple pour une nouvelle version. |
| `android/` | GitHub Actions (`android.yml`) : tests, APK signé, release GitHub `android-<n>` | L'APK se télécharge depuis la page des releases (repo privé : accès au repo nécessaire). Installation : [`android/README.md`](android/README.md). |
| autre chose (`docs/`, …) | rien | — |

Une PR lance seulement les tests (serveur, Android) : rien n'est publié tant que ce n'est pas arrivé sur
`main`. Un push sur `develop` (la fusion d'une PR déjà testée) ne relance rien.

Les jobs GitHub Actions (tests et releases) tournent sur les runners de GitHub (`ubuntu-24.04`), dans la limite
des minutes mensuelles du compte. Les runners de la tour (`self-hosted, Linux, X64`, utilisateur `github-runner`)
sont arrêtés depuis le 2026-11-02 : son processeur, défectueux, est en RMA ; y revenir après se fait par
`runs-on` dans `.github/workflows/`. Xcode Cloud : 25 h par mois (un build iOS ≈ 15 min).

## Lancer en local

### Prérequis (Mac)

- PostgreSQL (`brew install postgresql@16`), Rust via `rustup`
- Xcode 27 et `brew install xcodegen`
- Facultatif : Ollama, sinon `AI_PROVIDER=none` (tout marche, l'IA répond « indisponible »)

### Serveur

```bash
cd server
cp .env.example .env        # puis ajuster (AI_PROVIDER=none si pas d'Ollama)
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

En Debug, l'app vise `http://localhost:8080`. Lance-la dans le simulateur, colle le lien d'invitation
à l'accueil. Pour tester sur un vrai iPhone contre le serveur du Mac : voir
[`ios/README.md`](ios/README.md#tester-sur-un-iphone-contre-le-serveur-du-mac).

### App Mac

La même app, construite pour macOS : voir [`ios/README.md`](ios/README.md#app-mac) (signature locale,
sans compte Apple).

## Production

| Élément | Où |
|---|---|
| URL publique | https://bije.pariente.org (`/health` pour l'état : base, IA, version) |
| Serveur | alwaysdata, compte `moncompte`, Service « bije », dossier `~/bije` |
| Configuration | `~/bije/shared/.env` sur le serveur (jamais dans le repo) |
| Base | PostgreSQL alwaysdata `moncompte_bije`, sauvegardée chaque nuit par alwaysdata |
| Médias | `~/bije/shared/media` |
| IA | `tourllm` à la maison, via le Service Tailscale de l'hébergement |

Accès SSH : `ssh moncompte@ssh-moncompte.alwaysdata.net` (clé requise, demander à Justin).

### Déploiement automatique (le cas normal)

Rien à faire : fusionner sur `main` suffit. Pour suivre ou piloter :

```bash
# sur le serveur
tail -f ~/bije/autodeploy/autodeploy.log      # suivre un déploiement
touch ~/bije/autodeploy/disabled              # mettre en pause
rm ~/bije/autodeploy/disabled                 # reprendre
rm ~/bije/autodeploy/last-tag                 # retenter la dernière release (après un échec)
```

Une release qui échoue est annulée puis ignorée : seule une release plus récente est installée.
Le jeton GitHub du serveur (lecture seule) expire le 2027-10-03 : le renouveler avec
`deploy/autodeploy-setup.sh`.

### Déploiement manuel (secours)

Depuis le Mac, avec `deploy/deploy.env` rempli (copie de `deploy/deploy.env.example`) :

```bash
deploy/deploy.sh            # compile, envoie, bascule, vérifie, revient en arrière si besoin
ssh moncompte@ssh-moncompte.alwaysdata.net '~/bije/current/release.sh rollback'   # retour arrière à la main
```

Le déploiement manuel et l'automatique ne peuvent pas tourner en même temps (verrou commun).

### App iPhone

Le build TestFlight part tout seul de Xcode Cloud. En secours seulement : `ios/scripts/testflight.sh`
(et monter `MARKETING_VERSION` dans `ios/project.yml` ensuite, sinon Xcode Cloud ne peut plus envoyer
de build pour cette version).

## Inviter quelqu'un

1. **L'app** : envoyer le lien public TestFlight (App Store Connect > Bije > TestFlight > groupe
   « Famille » > Lien public). La personne installe l'app TestFlight puis Bije.
2. **Le compte Bije** : depuis le Mac,

   ```bash
   deploy/invite.sh 1 7        # 1 inscription, valable 7 jours
   ```

   affiche `https://bije.pariente.org/invite/<code>`. La personne colle ce lien (ou le code) sur
   l'écran d'accueil de Bije.

Il n'y a volontairement pas d'invitation depuis l'app.

## L'IA

- Modèle et réglages : variables `AI_*` de `~/bije/shared/.env` (modèle `gemma4:31b`, contexte 16384,
  une requête à la fois, 120 s maximum). Changer de modèle : modifier `AI_MODEL`, puis
  `~/bije/current/release.sh restart`.
- Prompts : `server/src/ai/context.rs`
  - `build_mention_request` : réponse à `@ia` (40 derniers messages, ton détendu, en français) ;
  - `summary_system` : résumé privé des non-lus (par sujet, qui a dit quoi, décisions, questions pour toi).
- Le serveur maison précharge le modèle au démarrage (`deploy/home/`). Si l'IA ne répond pas,
  `/health` affiche `"ai":"down"` et la messagerie continue de marcher.

## Tests

| Partie | Commande | Remarque |
|---|---|---|
| Serveur | `cd server && cargo test` | Postgres local requis (`TEST_DATABASE_URL`, défaut `postgres://localhost/postgres`) ; inclut `contract_test` (forme des réponses face à `contract/fixtures`) |
| Serveur (lint) | `cd server && cargo clippy --all-targets -- -D warnings` | |
| App (logique) | `cd ios/BijeKit && swift test` | Sur le Mac, sans simulateur |
| App (UI) | `xcodebuild test -project ios/Bije.xcodeproj -scheme Bije -destination 'platform=iOS Simulator,name=iPhone 18 Pro' -only-testing:BijeUITests` | Voir `ios/README.md` pour le test de fumée |
| Web (logique) | `cd web && npm test && npm run check` | Vitest (dont les exemples de `contract/fixtures`) et vérification des types |
| Web (parcours) | `cd server && cargo build` puis `cd web && npm run build && npm run e2e` | Playwright contre un serveur local et une base neuve (`bije_web_e2e`) ; installer le navigateur une fois : `npx playwright install chromium` ; Node ≥ 22.6 (`--experimental-strip-types`) |
| Android | `cd android && ./gradlew :kit:testDebugUnitTest :app:testDebugUnitTest` | JVM (Robolectric), sans émulateur ; JDK d'Android Studio, voir [`android/README.md`](android/README.md) |
| Scripts de déploiement | `deploy/tests/run.sh` | Ne touche rien à distance |
| Production, en direct | `deploy/verify.sh` (Mac, ~7 min) et `~/bije/current/verify-remote.sh` (serveur) | Crée puis supprime un utilisateur de test |

## Secrets : ce qui ne va jamais dans le repo

- `server/.env`, `deploy/deploy.env`, `~/bije/shared/.env`, `~/bije/shared/autodeploy.env`
- La clé APNs `.p8` (sur le Mac dans `~/.config/bije/`, sur le serveur dans `~/bije/shared/secrets/`)
- Mots de passe de base, jetons GitHub : jamais dans un message, un commit ou une ligne de commande.

Ces fichiers sont dans `.gitignore`. En cas de doute : `git status` avant chaque commit.

Le dépôt est destiné à devenir public : une adresse de serveur, un nom de compte d'hébergement ou une IP réelle n'y vont pas non plus. Dans la doc, utiliser `moncompte`, `example.org` et les adresses de documentation (`203.0.113.x`, `198.51.100.x`).

Une faille de sécurité se signale en privé : [`SECURITY.md`](SECURITY.md).

## Documentation détaillée

- Design : `docs/superpowers/specs/2026-09-30-bijsender-design.md`
- Serveur : [`server/README.md`](server/README.md) — configuration, limites, santé, IA, push
- App : [`ios/README.md`](ios/README.md) — build, tests, TestFlight, Xcode Cloud
- App Android : [`android/README.md`](android/README.md), outillage, émulateur, tests, publication de l'APK
- Héberger son propre serveur (Railway, Docker) : [`deploy/railway.md`](deploy/railway.md)
- Déploiement : [`deploy/README.md`](deploy/README.md) — hébergement alwaysdata, Tailscale, déploiement,
  sauvegardes et restauration, constats sur la plateforme
- Plans d'implémentation : `docs/superpowers/plans/` (terminés : `archive/`)
- Points connus à traiter : `docs/superpowers/followups/`

## Licence

Bije est un logiciel libre sous [licence MIT](LICENSE) : chacun peut l'utiliser, le modifier, le redistribuer et héberger son propre serveur, à condition de garder la mention de copyright et la licence.
