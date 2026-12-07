# Surnom et titre par conversation : plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** chacun se donne un surnom et un titre dans un groupe ; partout dans la conversation on lit `Le Baron @Rob`.

**Architecture:** deux colonnes facultatives sur `members`, une route `PUT /conversations/{id}/nickname`. Chaque
client a une seule fonction pure « nom dans cette conversation » et ajoute les surnoms à la détection des mentions
existante. Les cas partagés `contract/cases/nicknames.json` (déjà écrits, ne pas modifier sans raison) fixent les
valeurs pour tous.

**Tech Stack:** Rust (axum, sqlx, Postgres) ; Swift (BijeKit, GRDB, SwiftUI) ; Svelte 5 + TypeScript ; Kotlin
(Compose, Room ou équivalent du module `kit`).

**Spec:** `docs/superpowers/specs/2026-10-21-nickname-title-design.md`

**Exécution :** tâche 1 (serveur) et tâches 2 à 4 (un implémenteur par client) **en parallèle**, dans la même
copie de travail, chacun ne commite que son dossier. Le contrat de l'API est fixé ci-dessous, les clients n'attendent
pas le serveur pour coder. Pendant le travail, ne lancer que les tests touchés (filtre) ; une suite complète et un
build par plateforme à la fin seulement.

## Global Constraints

- API par ajout seulement. `MemberDto` gagne `nickname: string|null` et `title: string|null` (absents = null).
- Route : `PUT /conversations/{id}/nickname`, corps `{"nickname": string|null, "title": string|null}`, 204.
  Erreurs : 403 `not_member`, 400 `bad_request` (conversation à deux : « direct conversations have no
  nicknames » ; surnom pris ou réservé : « nickname already taken » ; autres : longueur, `@`, contrôle).
- Événements : `member.updated` ; si le surnom change, `message.new` d'une ligne système (+ `read.updated`).
- Texte des lignes système, exact : `Rob s'appelle maintenant « Le Baron » ici` et `Rob a retiré son surnom`
  (apostrophe typographique `’` si les autres lignes système du serveur l'utilisent ; sinon `'`. Vérifier
  `crate::messages::role_body` et suivre).
- Format texte : `<surnom> @<vrai nom>` ; sans surnom, `<vrai nom>`. Sous-titre de membre : `@<vrai nom> · <titre>`
  (chaque partie seulement si elle existe). Voir `display` dans les cas partagés.
- Mentions : noms = vrais noms des membres d'abord, puis leurs surnoms ; la plus longue gagne ; à longueur égale,
  le vrai nom gagne (tri **stable**, ou départage explicite). Une personne mentionnée une seule fois.
- Le menu « @ » écrit toujours `@<vrai nom>` ; il filtre sur le surnom et le vrai nom.
- Groupes seulement : aucune ligne « surnom » dans une conversation à deux.
- Langue des textes : français, tutoiement, guillemets « », pas de tiret cadratin.

## Review Focus

- Un membre parti : ses anciens messages s'affichent avec le vrai nom seul (résolution depuis les membres actuels).
- Le pire cas de longueur (32 + 40 + 30) passe à la ligne dans l'en-tête des bulles, rien n'est tronqué.
- Retirer son surnom (champ vidé) remet l'affichage d'avant, et poste « … a retiré son surnom ».
- Un surnom qui contient une espace est reconnu en mention partout (serveur et 3 clients).
- Une app à jour face à un serveur plus ancien (champs absents) : tout s'affiche comme aujourd'hui.

---

### Task 1: Serveur

**Files:**
- Create: `server/migrations/0032_member_nickname.sql`, `server/src/nicknames.rs`, `server/tests/nicknames_test.rs`
- Modify: `server/src/dto.rs` (`MemberDto`, `MEMBER_COLUMNS`), `server/src/app.rs` (route), `server/src/lib.rs`,
  `server/src/mentions.rs` ou ses appelants (`push/fanout.rs`, `ai/`), `server/src/push/fanout.rs` (titres),
  `server/src/ai/mod.rs` (`CONTEXT_COLUMNS` / `author_name`), `server/src/mcp/views.rs` + `mcp/tools.rs`,
  `docs/superpowers/research/2026-09-30-server-api.md`, `contract/fixtures/` (exemple de `MemberDto`)

**Interfaces:**
- Produces: la route et les champs ci-dessus ; `pub fn validate(me: Uuid, nickname: Option<&str>, title: Option<&str>, members: &[(Uuid, String, Option<String>)]) -> Result<(Option<String>, Option<String>), AppError>` dans `nicknames.rs` (logique pure, rejouée par les cas `validate`).

- [ ] **Step 1 : tests en échec.** Dans `nicknames_test.rs` (ou en test unitaire de `nicknames.rs` pour la partie pure) :
  - `validate_cases` : rejoue `validate` de `contract/cases/nicknames.json` avec `validate_members` (ids texte → Uuid fixes), `result` attendu ou erreur.
  - `mention_cases` : rejoue `mentions` avec `mentions_members` sur la fonction de détection utilisée par le push.
  - Route : `set_nickname_in_group` (204, `GET` snapshot/sync renvoie `nickname`/`title`, une ligne système « Rob s’appelle maintenant « Le Baron » ici ») ; `title_only_posts_nothing` ; `remove_posts_removed_line` ; `same_values_no_event` ; `direct_is_bad_request` ; `not_member_403` ; `taken_by_other_member_400`.
  - Push : `mention_by_nickname_notifies` (un message `@le baron` notifie Rob même en silence) ; `group_push_title_uses_nickname` (« Le Baron @Rob dans Famille »).
- [ ] **Step 2 :** `cargo test --test nicknames_test` → FAIL.
- [ ] **Step 3 : implémenter.** Migration (`ALTER TABLE members ADD COLUMN nickname text, ADD COLUMN title text`). Réserver via les fonctions existantes de `auth/routes.rs` (`personas::is_reserved_name`, `system_user::is_reserved_name`, « Compte supprimé »). Une transaction : verrou, validation contre les membres actuels, `UPDATE … RETURNING {MEMBER_COLUMNS}`, `member.updated`, ligne système via `insert_system_message` + `advance_read_if_caught_up` comme `post_admin_line`. Mentions : construire la liste vrais noms puis surnoms (même `Uuid` pour les deux), dédoublonner. Titres de push (APNs, FCM, Web Push passent par `build_alert`/`build_mention_title`) : auteur formaté `Le Baron @Rob` quand il a un surnom dans ce groupe. IA : auteur `Le Baron (@Rob)` dans l'historique (mention et résumé). MCP : `author_nickname` à côté de `author` quand il existe.
- [ ] **Step 4 :** `cargo test --test nicknames_test` et les tests unitaires touchés → PASS.
- [ ] **Step 5 : contrat.** Section de la route et champs de `MemberDto` dans le contrat ; exemple dans `contract/fixtures/` ; `cargo test --test contract_test` → PASS.
- [ ] **Step 6 : fin.** `cargo test` complet puis `cargo clippy --all-targets -- -D warnings` → verts. Commit `feat(server): per-conversation nickname and title (#261)`.

### Task 2: iPhone et Mac (BijeKit + app)

**Files:**
- Modify: `ios/BijeKit/Sources/BijeKit/Models/DTOs.swift`, `Models/Requests.swift`, `Store/Records.swift`, `Store/Schema.swift` (nouvelle migration GRDB), `Store/Queries.swift`, `Session/LiveSession+Actions.swift`, `Presentation/Mentions.swift`, `ios/Bije/Design/PreviewData.swift`
- Create: `ios/BijeKit/Sources/BijeKit/Presentation/MemberName.swift`, test `ios/BijeKit/Tests/BijeKitTests/MemberNameTests.swift`
- Modify (app) : en-tête des bulles, liste des membres + feuille, menu « @ » (`SuggestionMenu`), citation, « Qui a lu », réactions, « … écrit », aperçu de la liste des conversations, sondage non anonyme.

**Interfaces:**
- Produces: `public struct MemberName: Equatable { public let primary: String; public let real: String?; public let title: String?; public var text: String; public var memberSubtitle: String? }` et `public static func of(displayName: String, nickname: String?, title: String?) -> MemberName` ; `LiveSession.setNickname(conversationId: UUID, nickname: String?, title: String?) async throws`.

- [ ] **Step 1 :** `MemberNameTests` rejoue `display` ; `MentionsTests` rejoue `mentions` (avec `mentions_members`). `swift test --filter 'MemberNameTests|MentionsTests'` → FAIL.
- [ ] **Step 2 :** implémenter `MemberName`, les champs du membre (DTO, record, migration GRDB ajout seulement), l'action, et les noms des mentions (vrais noms d'abord, départage explicite à longueur égale : `sorted` n'est pas stable en Swift). → PASS.
- [ ] **Step 3 : app.** Remplacer la lecture directe de `displayName` par `MemberName` aux endroits listés (membre actuel de la conversation ; sinon vrai nom). En-tête des bulles : surnom (couleur), `@vrai nom` (gris), titre en étiquette comme « IA », retour à la ligne permis. Liste des membres : sa ligne en tête, sous-titre surnom/titre ou « Ajouter un surnom ou un titre » ; feuille « Toi dans « <titre du groupe> » » (Surnom, Titre « Ex. : Maman d'Albert », Annuler / Enregistrer), erreur « nickname already taken » → « Ce surnom est déjà pris dans ce groupe. », autre erreur → message d'erreur habituel. Champs limités à 32 et 30 caractères. Rien dans une conversation à deux.
- [ ] **Step 4 : fin.** `swift test` complet, build iOS et macOS (`xcodegen` puis `xcodebuild build`) verts. Une capture simulateur iPhone de la conversation et de la feuille, revue avec un œil de designer. Pas de test UI Mac (il pilote la souris). Commit `feat(ios): per-conversation nickname and title (#261)`.

### Task 3: Web

**Files:**
- Modify: `web/src/lib/api/types.ts`, `web/src/lib/api/client.ts`, `web/src/lib/session.svelte.ts`, `web/src/lib/logic/mentions.ts`, `web/src/ui/Bubble.svelte`, `ConversationInfo.svelte`, `SuggestionMenu.svelte` + `lib/logic/suggestionMenu.ts`, `ReadBy.svelte`, `ConversationView.svelte`, `ConversationList.svelte`, `PollCard.svelte`
- Create: `web/src/lib/logic/memberName.ts`, `web/src/lib/logic/memberName.test.ts`

**Interfaces:**
- Produces: `memberName(displayName: string, nickname: string | null, title: string | null): { primary: string; real: string | null; title: string | null; text: string; memberSubtitle: string | null }` ; `session.setNickname(conversationId: string, nickname: string | null, title: string | null): Promise<void>`.

- [ ] **Step 1 :** `memberName.test.ts` rejoue `display` ; `mentions.test.ts` ajoute `mentions`. `npx vitest run src/lib/logic/memberName.test.ts src/lib/logic/mentions.test.ts` → FAIL.
- [ ] **Step 2 :** implémenter → PASS.
- [ ] **Step 3 : interface**, mêmes règles et textes que la tâche 2, step 3 (la feuille : petite fenêtre modale dans le panneau d'infos).
- [ ] **Step 4 : fin.** `npm test`, `npm run check`, `npm run build` verts ; une capture Playwright de la conversation et de la fenêtre, revue. Commit `feat(web): per-conversation nickname and title (#261)`.

### Task 4: Android

**Files:**
- Modify: `android/kit/src/main/java/com/riento/bije/kit/model/Dtos.kt`, `model/Requests.kt`, `store/Db.kt` (migration), `store/Records.kt`, `store/Queries.kt`, `session/LiveSession.kt`, `presentation/Mentions.kt` ; écrans de l'app équivalents à la tâche 2
- Create: `android/kit/src/main/java/com/riento/bije/kit/presentation/MemberName.kt`, test `android/kit/src/test/.../MemberNameTest.kt`

**Interfaces:**
- Produces: `data class MemberName(val primary: String, val real: String?, val title: String?) { val text: String; val memberSubtitle: String? }`, `fun memberName(displayName: String, nickname: String?, title: String?): MemberName` ; `LiveSession.setNickname(conversationId: String, nickname: String?, title: String?)`.

- [ ] **Step 1 :** `MemberNameTest` rejoue `display`, le test des mentions ajoute `mentions`. `./gradlew :kit:testDebugUnitTest --tests '*MemberNameTest' --tests '*Mentions*'` → FAIL.
- [ ] **Step 2 :** implémenter → PASS.
- [ ] **Step 3 : interface**, mêmes règles et textes que la tâche 2, step 3 (feuille : `AlertDialog` avec deux champs).
- [ ] **Step 4 : fin.** `./gradlew test assembleDebug` vert ; une capture émulateur si l'émulateur démarre en deux essais au plus. Commit `feat(android): per-conversation nickname and title (#261)`.

### Task 5: Docs, revue, PR (coordinateur)

- [ ] `docs/fonctionnalites.md` : une ligne (espaces insécables U+00A0 avant `:`, comme le reste du fichier) ; `docs/notes-de-version.md` : une ligne sous « Prochaine version » ; `CLAUDE.md` : une ligne dans « État du projet ».
- [ ] Une revue par client + une revue de toute la branche, une seule vague de corrections.
- [ ] `git fetch` + merge `origin/develop`, retester les clients touchés, pousser, PR vers `develop` (« Closes #261 », blague BIJE, captures).
