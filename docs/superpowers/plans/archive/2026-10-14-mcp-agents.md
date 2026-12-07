# Agents IA (MCP) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Un utilisateur branche son propre agent IA (claude.ai, Claude Code, ChatGPT, Cursor…) sur son compte Bije en ajoutant `https://bije.pariente.org/mcp` : l'agent lit, cherche, fait le point sur les non-lus, répond, réagit et marque comme lu, au nom de l'utilisateur.

**Architecture:** Dans le binaire Rust. Un serveur d'autorisation OAuth 2.1 (`server/src/oauth/`) délivre, après une page de consentement, un appareil `devices.kind = 'agent'` et ses jetons (`bije_at_…`, 72 caractères, que l'API REST refuse). `POST /mcp` (`server/src/mcp/`) parle MCP en JSON-RPC sans état, deux époques du protocole, et expose sept outils qui appellent la logique métier existante.

**Tech Stack:** Rust (axum 0.8, sqlx 0.8, reqwest 0.12, sha2, base64), sans nouvelle dépendance.

**Spec:** `docs/superpowers/specs/2026-10-14-mcp-agents-design.md`.

## Global Constraints

- Branche `claude/brave-noether-8n9mqs` depuis `develop`, PR vers `develop`.
- API par ajout : migration `server/migrations/0022_mcp_agents.sql` (après `0021_web_push.sql`) ; champ `kind` de `GET /devices` dans `contract/fixtures/devices.json` ; section 10 du contrat d'API.
- Config : `MCP_ENABLED` (défaut `true`) ; `oauth_allow_insecure_clients` dans `Config`, sans variable (tests seulement, documents de métadonnées en `http://127.0.0.1`).
- Constantes : accès 1 h, code 5 min, rafraîchissement 90 jours glissants, rejeu toléré 2 min ; 20 envois par agent par 10 min ; `read_messages` 30 (max 100), `get_unread` 30 par conversation et 200 en tout, recherche 20 (max 50) ; document de métadonnées 10 Kio, cache 10 min.
- Code, commentaires, commits en anglais ; docs en français. Commits terminés par `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- Vérifications : `cd server && cargo test --locked && cargo clippy --all-targets -- -D warnings` ; `cd web && npm test && npm run check` (fixture partagée) ; `bash -n deploy/verify.sh`.

## Review Focus

- Jamais de redirection vers un `redirect_uri` non vérifié ; jamais de jeton d'agent accepté par l'API REST (y compris par un binaire plus ancien) ni de jeton d'app par `/mcp`.
- Page de consentement : tout échappé, pas de cadre, pas de `form-action` (Chrome bloquerait la redirection vers l'agent).
- Rejeu d'un code ou d'un vieux jeton de rafraîchissement : l'agent est révoqué ; deux processus qui rafraîchissent en même temps : refus sans révocation.
- Les outils de lecture ne déplacent jamais la position de lecture ; `send_message` passe par le même chemin que l'app (`@ia`, push, aperçu des liens).

---

### Task 1: Schéma et garde REST

**Files:** Create `server/migrations/0022_mcp_agents.sql`. Modify `server/src/auth/extractor.rs`, `server/src/auth/routes.rs`, `contract/fixtures/devices.json`, `server/tests/migrate_test.rs`.

- [x] Colonnes de `devices` (`kind`, `oauth_client_id`, `scopes`, expirations, hachages de rafraîchissement) avec une contrainte qui les exige pour un agent ; tables `oauth_clients` et `oauth_codes`.
- [x] Extracteur REST : `AND kind = 'app'`. `DeviceRow.kind`. `delete_me` purge `oauth_codes`.
- [x] Test : un appareil d'avant la migration devient `app` ; un agent sans ses colonnes est refusé.

### Task 2: Logique métier réutilisable

**Files:** Modify `server/src/messages.rs`.

- [x] `history_page` et `reactions_of` (sortis de `history`), `mark_read_up_to` (de `mark_read`), `send_and_trigger` (`send_message` + `ai::mention::maybe_spawn`, utilisé par `send`), `toggle_reaction` en `pub(crate)`. Tests existants verts.

### Task 3: Serveur d'autorisation

**Files:** Create `server/src/oauth/{mod,metadata,clients,register,authorize,token,page}.rs`. Modify `server/src/link_preview/fetch.rs` (`json_document`), `server/src/config.rs`, `state.rs`, `main.rs`, `app.rs`, `ws.rs`, `tests/common/mod.rs`.

- [x] Métadonnées RFC 9728 et RFC 8414.
- [x] Clients : document de métadonnées (anti-SSRF, sans redirection, cache) et inscription dynamique ; règles des `redirect_uri`.
- [x] `/oauth/authorize` : page HTML (échappement, en-têtes), décision, mot de passe, code haché ; erreurs en page avant vérification, en redirection après.
- [x] `/oauth/token` : code + PKCE → appareil agent ; rafraîchissement avec rotation et détection du rejeu.
- [x] `app.rs` : routes derrière `MCP_ENABLED`, `/oauth/authorize` et `/oauth/register` dans le routeur limité (429 en HTML), `json_errors` laisse passer le HTML, purge quotidienne.

### Task 4: Transport et outils MCP

**Files:** Create `server/src/mcp/{mod,auth,tools,views}.rs`.

- [x] Contrôles dans l'ordre : `Origin` (403), jeton (401 + `WWW-Authenticate`), JSON-RPC (lot refusé, notifications en 202), époque et en-têtes (-32020, -32022), dispatch.
- [x] Sept outils, définitions dans un ordre stable, annotations, consignes du serveur ; limite d'envoi ; 403 `insufficient_scope`.
- [x] Vues : noms, titres des conversations (règle des apps), réponses, réactions, vocaux, liens.

### Task 5: Tests d'intégration

**Files:** Create `server/tests/oauth_test.rs`, `server/tests/mcp_test.rs`.

- [x] OAuth : découverte, interrupteur, inscription, flux complet, rotation et rejeu, PKCE, `redirect_uri`, port local, mot de passe faux, refus, échappement, document de métadonnées, limite de débit, révocation, suppression du compte, purge.
- [x] MCP : authentification, époque ancienne et nouvelle, transport, chaque outil (cas normal et refus), `@ia`, idempotence, limite d'envoi, montée de scope.

### Task 6: Docs et PR

**Files:** Modify `docs/superpowers/research/2026-09-30-server-api.md`, `docs/fonctionnalites.md`, `server/README.md`, `server/.env.example`, `deploy/README.md`, `deploy/verify.sh`, `web/public/confidentialite.html`, `docs/app-store/fiche.md`, `CLAUDE.md`.

- [x] Contrat d'API (section 10, `kind`, exceptions au format d'erreur), tableau des fonctionnalités, READMEs, interrupteur d'urgence, vérification en direct.
- [x] Page de confidentialité et fiche App Store réécrites honnêtement.
- [x] PR brouillon vers `develop`, avec sa phrase BIJE.
