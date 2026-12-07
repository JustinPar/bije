# Commandes « / » : plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** taper « / » ouvre la liste des commandes ; v1 `/qui`, `/rappel` (serveur), `/sondage`, `/bijou` (raccourcis).

**Architecture:** le serveur publie la liste (`GET /commands`) et exécute les commandes serveur à l'envoi d'un message.
Les apps affichent le menu, interceptent seulement les raccourcis, et rejouent les cas partagés
`contract/cases/commands.json` (déjà écrits).

**Tech Stack:** Rust (axum, sqlx) ; Swift (BijeKit, SwiftUI) ; Svelte 5 + TS ; Kotlin (Compose).

**Spec:** `docs/superpowers/specs/2026-10-21-slash-commands-design.md`

**Exécution :** tâches 1 à 4 en parallèle, même copie de travail, chacun ne commite que son dossier. Filtrer les
tests pendant le travail ; une suite complète et un build par plateforme à la fin.

## Global Constraints

- `GET /commands` → `[{"name","usage","description","kind":"server"|"app","aliases":[…]}]`, ordre `qui`, `rappel` (alias `remind`, usage `<délai ou date> <texte>`), `sondage`, `bijou`, textes exacts du spec.
- Commande reconnue : texte qui commence par `/` + nom connu (sans tenir compte des majuscules) + blanc ou fin. Sinon message normal. Cas `parse`.
- Menu : ouvert si le champ commence par `/` sans blanc ; filtre par début du nom. Cas `menu`.
- Erreur d'usage : 400 `bad_request` ; l'app affiche `Commande incomplète : /<nom> <usage>` et garde le texte.
- Textes de Bije : `🎯 Justin`, `⏰ Rappel de Rob, il y a 1 an`. Sous la bulle d'un message à rappel (`remind_at` non nul), à l'heure de l'appareil : `⏰ Reviendra le 22 octobre à 12 h 18` (année après le mois si ce n'est pas l'année en cours).
- Message de l'auteur pour `/qui <question>` : `Qui <question>`, pour `/qui` seul : `Qui ?` ; pour `/rappel` : le texte seul.
- Migration `0033_reminders.sql` (0031 → #251, 0032 → #266).
- Français, tutoiement, « », pas de tiret cadratin.

## Review Focus

- Un message en file d'envoi hors ligne `/rappel 2h …` : envoyé plus tard, exécuté une fois, `client_id` retrouvé (pas de doublon dans la conversation).
- `/qui` dans un groupe où il ne reste que l'auteur humain : il se tire lui-même, pas d'erreur.
- Un rappel dont le message a été supprimé : rien n'est posté.
- Deux instances de la boucle (redémarrage) : un rappel posté une seule fois.
- Un texte comme `/etc/hosts` ou `/quiz` part comme un message normal sur les 4 clients.

---

### Task 1: Serveur

**Files:**
- Create: `server/src/commands/mod.rs` (liste, `parse`, `menu` côté test), `server/src/commands/qui.rs`, `server/src/commands/remind.rs` (délai, `ago`, boucle de fond), `server/migrations/0033_reminders.sql`, `server/tests/commands_test.rs`
- Modify: `server/src/messages.rs` (exécution à l'envoi), `server/src/app.rs` (route, démarrage de la boucle comme pour `polls`), `server/src/lib.rs`, contrat `docs/superpowers/research/2026-09-30-server-api.md`, `contract/fixtures/`

**Interfaces:**
- Produces: `pub fn parse(text: &str) -> Option<(&'static Command, &str)>` ; `pub fn remind_delay(arg: &str, now: OffsetDateTime) -> Result<(Delay, &str), ()>` avec `enum Delay { Seconds(i64), Months(i32), Tomorrow9h, Date(Date) }` ; `pub fn ago(seconds: i64) -> String`.

- [ ] **Step 1 : tests en échec.** Unitaires qui rejouent `parse`, `remind_delay`, `remind_ago`. Intégration (`commands_test.rs`) : `list_commands` ; `qui_with_question` (message `Qui fait la vaisselle ?` de l'auteur + réponse de Bije citée `🎯 <un membre humain>`) ; `qui_alone` (message `Qui ?` de l'auteur avec le `client_id` de l'app + réponse de Bije citée) ; `qui_never_picks_ai` ; `remind_schedules` (message texte seul, `remind_at` = échéance) ; `remind_fires_once` (échéance forcée dans le passé, deux passes de la boucle → une seule réponse de Bije citée `⏰ Rappel de Rob, il y a …`) ; `remind_deleted_message_cancels` ; `remind_bad_usage_400` ; `remind_limit_50` ; `unknown_slash_is_plain_text` ; `agent_text_not_executed` ; `client_id_retry_no_duplicate`.
- [ ] **Step 2 :** `cargo test --test commands_test` → FAIL.
- [ ] **Step 3 : implémenter.** Analyse pure dans `commands/`. Dans l'envoi : kind `text`, pas `via_agent`, puis la commande serveur. Bije = `SYSTEM_USER_ID` via `post_message` (`reply_to_id` = message de l'auteur). Tirage avec `rand` (ou `random()` SQL) parmi les membres `kind = 'human'` non supprimés. Rappel : table `reminders(id, message_id, conversation_id, author_id, due_at, sent_at)`, index sur `due_at WHERE sent_at IS NULL` ; boucle de 60 s : `SELECT … FOR UPDATE SKIP LOCKED`, post + `sent_at` dans la même transaction (ou marquer d'abord puis poster avec un `client_id` `remind-<id>` déterministe, `post_message` ignorant les doublons). Dates en heure de Paris (`AT TIME ZONE 'Europe/Paris'`), mois en français.
- [ ] **Step 4 :** tests ciblés → PASS. Contrat (route, effets à l'envoi, nouveaux messages de Bije) + fixture ; `cargo test --test contract_test`.
- [ ] **Step 5 : fin.** `cargo test` complet, `cargo clippy --all-targets -- -D warnings`. Commit `feat(server): slash commands /qui and /remind (#267)`.

### Task 2: iPhone et Mac

**Files:**
- Create: `ios/BijeKit/Sources/BijeKit/Presentation/SlashCommands.swift` (+ test `SlashCommandsTests.swift`)
- Modify: `Models/DTOs.swift`, client API (`GET /commands`), session (chargement de la liste), `SuggestionMenuState` et la vue `SuggestionMenu`, le champ de saisie (interception des raccourcis, message d'erreur d'usage), ouverture des écrans sondage et Bijou avec le texte prérempli.

**Interfaces:**
- Produces: `public struct SlashCommand: Decodable, Equatable { name, usage, description, kind }` ; `public enum SlashCommands { static func parse(_ text: String) -> (name: String, arg: String)?; static func menu(_ text: String, commands: [SlashCommand]) -> [SlashCommand] }`.

- [ ] **Step 1 :** `SlashCommandsTests` rejoue `parse` et `menu` (avec la liste des 4 commandes du spec). `swift test --filter SlashCommandsTests` → FAIL.
- [ ] **Step 2 :** implémenter → PASS.
- [ ] **Step 3 : app.** Menu « / » dans `SuggestionMenu` (ligne : `/nom` gras, usage gris, description dessous) ; à l'envoi : `sondage`/`bijou` ouvrent leur écran prérempli et vident le champ ; le reste part normalement ; 400 sur une commande → texte remis dans le champ et alerte `Commande incomplète : /<nom> <usage>`. Mac : flèches et Entrée comme pour « @ ».
- [ ] **Step 4 : fin.** `swift test`, builds iOS et macOS. Une capture simulateur du menu ouvert (deux essais au plus). Pas de test UI Mac. Commit `feat(ios): slash command menu (#267)`.

### Task 3: Web

**Files:**
- Create: `web/src/lib/logic/slashCommands.ts` (+ `.test.ts`)
- Modify: `lib/api/types.ts`, `lib/api/client.ts`, `lib/session.svelte.ts`, `lib/logic/suggestionMenu.ts`, `ui/SuggestionMenu.svelte`, `ui/Composer.svelte`, ouverture de `PollComposer` et `BijouComposer` préremplis.

**Interfaces:**
- Produces: `parseCommand(text: string): { name: string; arg: string } | null` ; `commandMenu(text: string, commands: SlashCommand[]): SlashCommand[]`.

- [ ] **Step 1 :** `slashCommands.test.ts` rejoue `parse` et `menu`. `npx vitest run src/lib/logic/slashCommands.test.ts` → FAIL.
- [ ] **Step 2 :** implémenter → PASS.
- [ ] **Step 3 : interface**, mêmes règles que la tâche 2, step 3 (clavier : flèches, Entrée, Tab, Échap comme le menu « @ »).
- [ ] **Step 4 : fin.** `npm test`, `npm run check`, `npm run build` ; une capture Playwright du menu (clair et sombre). Commit `feat(web): slash command menu (#267)`.

### Task 4: Android

**Files:**
- Create: `android/kit/src/main/java/com/riento/bije/kit/presentation/SlashCommands.kt` (+ test)
- Modify: modèles et `ApiClient` (`GET /commands`), `LiveSession`, le menu de suggestions du champ de saisie, le champ (interception, erreur d'usage), ouverture des écrans sondage et Bijou préremplis.

**Interfaces:**
- Produces: `data class SlashCommand(name, usage, description, kind)` ; `object SlashCommands { fun parse(text: String): Pair<String, String>?; fun menu(text: String, commands: List<SlashCommand>): List<SlashCommand> }`.

- [ ] **Step 1 :** le test rejoue `parse` et `menu`. `./gradlew :kit:testDebugUnitTest --tests '*SlashCommands*'` → FAIL.
- [ ] **Step 2 :** implémenter → PASS.
- [ ] **Step 3 : interface**, mêmes règles que la tâche 2, step 3.
- [ ] **Step 4 : fin.** `./gradlew test assembleDebug` (JAVA_HOME du README) ; une capture émulateur si elle marche en deux essais. Commit `feat(android): slash command menu (#267)`.

### Task 5: Docs, revue, PR (coordinateur)

- [ ] `docs/fonctionnalites.md`, `docs/notes-de-version.md`, `CLAUDE.md`.
- [ ] Revue du serveur, revue de toute la branche, une vague de corrections.
- [ ] Merge `origin/develop`, tests touchés, push, PR vers `develop` (« Closes #267 », « Closes #260 », blague BIJE, captures).
