# Blocage des agents IA externes : serveur (1/2)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** une conversation peut être rendue invisible à tous les agents MCP (drapeau de groupe posé par un admin, ou refus de l'un des deux dans une conversation à deux).

**Architecture:** deux colonnes (`conversations.agents_blocked`, `members.agents_blocked`), un état effectif calculé dans `CONVERSATION_COLUMNS`, le refus de chacun exposé dans `MemberDto`. `PATCH /conversations/{id}` écrit l'un ou l'autre. Côté MCP, un prédicat SQL et une fonction de contrôle uniques, utilisés par les sept outils.

**Tech Stack:** Rust, axum, sqlx, Postgres.

**Spec:** `docs/superpowers/specs/2026-10-20-conversation-settings-redesign-design.md` (partie 1). Issue #224.

## Global Constraints

- API par ajout seulement ; contrat `docs/superpowers/research/2026-09-30-server-api.md` et `contract/fixtures/` mis à jour dans la même PR.
- Défaut : `false` partout (agents autorisés).
- Textes des messages système, exacts : « {nom} a bloqué les agents IA externes » et « {nom} a autorisé les agents IA externes ».
- Conversation bloquée vue d'un agent : mêmes erreurs que pour une conversation dont on n'est pas membre (`ToolError` issu de `ErrorCode::NotMember` ; pour `react`, « Message not found, or not in one of your conversations. »).
- `@ia`, la mémoire, les apps : aucun changement de comportement.
- Docs en français, sans tiret cadratin, espace insécable (U+00A0) avant `:` dans `docs/fonctionnalites.md`.
- Tests : `cd server && cargo test` et `cargo clippy --all-targets -- -D warnings`.

## Review Focus

- Conversation à deux : B lève son refus alors que A refuse encore → toujours bloquée, aucun message système.
- Conversation à deux : A refuse deux fois de suite → un seul message système.
- Un admin qui envoie `agents_blocked` avec la même valeur qu'actuellement → aucun message système.
- `search_messages` sans `conversation_id` → aucun résultat venant d'une conversation bloquée (sous-requête propre, hors `memberships()`).
- `get_unread` sans `conversation_id` alors que la seule conversation non lue est bloquée → liste vide.

---

### Task 1 : colonnes, DTO, contrat

**Files:**
- Create: `server/migrations/0026_agents_blocked.sql`
- Modify: `server/src/dto.rs` (`ConversationDto`, `MemberDto`, `CONVERSATION_COLUMNS` l. 191-192, `MEMBER_COLUMNS` l. 193), `server/src/sync.rs:117-123` si la forme de la requête l'exige
- Modify: `contract/fixtures/conversation.json`, `conversation_with_members.json`, `sync_snapshot.json`, `sync_events.json`
- Modify: `docs/superpowers/research/2026-09-30-server-api.md` (ConversationDto l. 271, MemberDto l. 272)
- Test: `server/tests/contract_test.rs`, `server/tests/conversations_test.rs`

**Interfaces:**
- Produces: `ConversationDto.agents_blocked: bool` (effectif), `MemberDto.agents_blocked: bool` (refus du membre).

- [ ] **Step 1 : test qui échoue** dans `conversations_test.rs` : `agents_are_allowed_by_default`. Un groupe et une conversation à deux tout juste créés : la conversation renvoyée par `GET /conversations/{id}` (ou le sync) a `agents_blocked == false`, chaque membre a `agents_blocked == false`.
- [ ] **Step 2 :** `cargo test --test conversations_test agents_are_allowed_by_default` → FAIL (champ absent).
- [ ] **Step 3 : migration** (modèle `0017_marked_unread.sql`, en-tête « Additive only ») : `ALTER TABLE conversations ADD COLUMN agents_blocked BOOLEAN NOT NULL DEFAULT false;` et la même chose sur `members`.
- [ ] **Step 4 : DTO.** `CONVERSATION_COLUMNS` gagne l'état effectif :
  `(agents_blocked OR EXISTS (SELECT 1 FROM members x WHERE x.conversation_id = conversations.id AND x.agents_blocked)) AS agents_blocked`.
  Vérifier que l'expression est valable aux deux usages (`conversations.rs:114`, `sync.rs:121-122`) ; adapter l'alias si `sync.rs` en utilise un. `members.agents_blocked` n'est écrit que pour une conversation à deux (Task 2), donc pas de condition sur `kind`. `MEMBER_COLUMNS` gagne `agents_blocked`.
- [ ] **Step 5 : fixtures et contrat.** Ajouter `"agents_blocked":false` à chaque `ConversationDto` et à chaque `MemberDto` des quatre fixtures. Contrat : une phrase dans ConversationDto (« état effectif : drapeau du groupe, ou refus de l'un des deux dans une conversation à deux ») et dans MemberDto (« refus de ce membre dans une conversation à deux ; toujours false dans un groupe »).
- [ ] **Step 6 :** `cargo test` → tout passe (dont `contract_test`).
- [ ] **Step 7 : commit** `feat(server): agents_blocked on conversations and members (#224)`.

### Task 2 : PATCH `agents_blocked`

**Files:**
- Modify: `server/src/conversations.rs` (`UpdateConversationReq` l. 234-260, `update` l. 269-314), `server/src/messages.rs` (près de `memory_switch_body` l. 282)
- Modify: contrat, `### PATCH /conversations/{id}` l. 121-129 (nouveau paragraphe sur le modèle de « AI memory » l. 128)
- Test: `server/tests/agents_blocked_test.rs` (nouveau)

**Interfaces:**
- Consumes: colonnes de Task 1.
- Produces: `pub fn agents_blocked_body(display_name: &str, blocked: bool) -> String` dans `messages.rs` ; `async fn set_agents_blocked(conn: &mut PgConnection, id: Uuid, actor: Uuid, is_group: bool, blocked: bool) -> AppResult<bool>` dans `conversations.rs` (renvoie `true` si l'état effectif a changé).

- [ ] **Step 1 : tests qui échouent** (`agents_blocked_test.rs`, aides `TestApp::spawn`, `register`, `create_group`, `set_role`, `create_direct`, `auth_patch`, `messages`, `assert_error`) :
  - `admin_blocks_agents_with_a_system_line` : PATCH `{"agents_blocked":true}` → 200, `agents_blocked == true`, dernier message `kind == "system"`, corps « Alice a bloqué les agents IA externes ». Puis `false` → « Alice a autorisé les agents IA externes ».
  - `same_value_posts_nothing` : deux PATCH `true` d'affilée → un seul message système.
  - `member_cannot_block_a_group` : un membre non admin → `assert_error(resp, 403, "not_admin")`.
  - `either_side_blocks_a_direct_conversation` : A envoie `true` → conversation `agents_blocked == true`, membre A `agents_blocked == true`, membre B `false`, une ligne système de A.
  - `only_the_refuser_lifts_it` : A et B refusent (une seule ligne système, celle de A). B envoie `false` → toujours `agents_blocked == true`, aucune nouvelle ligne. A envoie `false` → `false`, ligne « A a autorisé… ».
  - `direct_rejects_group_fields_with_agents_blocked` : `{"agents_blocked":true,"description":"x"}` sur une conversation à deux → 400 `bad_request`, rien n'est écrit.
  - `blocking_emits_updates` : après le PATCH dans une conversation à deux, `events_since` contient `conversation.updated` avec `agents_blocked == true` et `member.updated` pour A.
- [ ] **Step 2 :** `cargo test --test agents_blocked_test` → FAIL.
- [ ] **Step 3 : implémenter.**
  - `UpdateConversationReq` : `#[serde(default)] pub agents_blocked: Option<bool>`.
  - `update` : si la requête ne porte que `agents_blocked` (tous les autres champs `None`), contrôle `authz::require_member` puis, pour un groupe, exiger `is_admin()` (`ErrorCode::NotAdmin`). Sinon garder `require_group_admin` tel quel (une conversation à deux avec un autre champ reste refusée en 400).
  - `set_agents_blocked` : lire l'état effectif avant ; écrire `conversations.agents_blocked` (groupe) ou `members.agents_blocked` de l'appelant (conversation à deux) ; relire l'état effectif ; s'il a changé, `post_admin_line(conn, id, actor, &agents_blocked_body(&name, blocked))` (l. 540) et renvoyer `true`.
  - Conversation à deux : émettre aussi `member.updated` pour la ligne de l'appelant, comme le fait le changement de `muted_until` (chercher l'émission existante et la réutiliser).
- [ ] **Step 4 : contrat.** Paragraphe PATCH : qui peut envoyer `agents_blocked`, ce qu'il écrit, message système seulement si l'état effectif change, erreurs.
- [ ] **Step 5 :** `cargo test` et `cargo clippy --all-targets -- -D warnings` → verts.
- [ ] **Step 6 : commit** `feat(server): admins and either side of a direct conversation block agents (#224)`.

### Task 3 : filtrage MCP

**Files:**
- Modify: `server/src/mcp/tools.rs` (`memberships` l. 259, `get_unread` l. 344, `read_messages` l. 418, `search_messages` l. 449-464, `send_message` l. 537, `react` l. 584-614, `mark_read` l. 620)
- Modify: contrat, section 10 (`### POST /mcp`, l. 470) : une phrase sur les conversations bloquées
- Test: `server/tests/mcp_test.rs`

**Interfaces:**
- Consumes: colonnes de Task 1, PATCH de Task 2 (pour les tests).
- Produces, dans `tools.rs` :
  - `const AGENT_VISIBLE: &str = "NOT c.agents_blocked AND NOT EXISTS (SELECT 1 FROM members x WHERE x.conversation_id = c.id AND x.agents_blocked)";` (suppose l'alias `c` pour `conversations`).
  - `async fn require_agent_member(state: &AppState, conversation_id: Uuid, user_id: Uuid) -> Result<authz::Membership, ToolError>` : `authz::require_member`, puis si la conversation est bloquée, la même erreur que `ErrorCode::NotMember`.

- [ ] **Step 1 : tests qui échouent** dans `mcp_test.rs` (aides `agent_token`, `mcp_tool`, `tool_ok`) :
  - `blocked_group_is_invisible_to_agents` : groupe avec un message non lu, bloqué par l'admin. Pour un agent d'un autre membre :
    - `list_conversations` : le groupe est absent et `total` ne le compte pas ;
    - `get_unread` sans id : absent ; avec son id : erreur contenant « not a member » ;
    - `search_messages` sans id, sur un mot du message : aucun résultat ; avec son id : erreur ;
    - `read_messages`, `send_message`, `mark_read` : erreur contenant « not a member » ;
    - `react` sur l'id du message : erreur « Message not found, or not in one of your conversations. ».
    Puis l'admin réautorise : `list_conversations` le montre de nouveau et `read_messages` répond.
  - `direct_blocked_by_the_other_side` : A refuse, l'agent de B ne voit plus la conversation dans `list_conversations` ni par `read_messages`.
  - `blocking_does_not_touch_apps` : après blocage, `GET /conversations/{id}/messages` par l'app du même membre répond 200.
- [ ] **Step 2 :** `cargo test --test mcp_test blocked` → FAIL.
- [ ] **Step 3 : implémenter.** `AGENT_VISIBLE` dans la clause `WHERE` de `memberships()`, de la sous-requête de `search_messages` (l. 462, à réécrire en jointure sur `conversations c` si besoin) et du SQL de `react` (l. 592-599, jointure `conversations c`). `require_agent_member` à la place de `authz::require_member` dans `get_unread`, `read_messages`, `search_messages`, `send_message`, et appelé en tête de `mark_read` avant `messages::mark_read_up_to`. Aucun appel direct à `authz::require_member` ne doit rester dans `tools.rs` (vérifier par `grep`).
- [ ] **Step 4 :** `cargo test` et clippy → verts.
- [ ] **Step 5 : commit** `feat(mcp): blocked conversations are invisible to agents (#224)`.

### Task 4 : textes de confidentialité et docs

**Files:**
- Modify: `web/public/confidentialite.html:63`, `server/src/oauth/page.rs:160`
- Modify: `docs/fonctionnalites.md` (nouvelle ligne après « Connecter son propre agent IA… »), `docs/notes-de-version.md` (sous `## Prochaine version`)

- [ ] **Step 1 :** confidentialité : « l'agent d'un autre membre peut lire ce que tu écris dans vos conversations communes, sauf dans celles qui bloquent les agents IA externes (réglage d'un admin, ou de l'un de vous deux) ». Page OAuth : « Tes conversations et leurs messages, y compris ceux des autres membres (sauf celles qui bloquent les agents IA externes), tes non-lus et la recherche. » Si un test serveur vérifie ce texte, l'adapter.
- [ ] **Step 2 :** `fonctionnalites.md` : ligne « Bloquer les agents IA externes dans une conversation » : serveur ✅, clients « à venir (plan 2/2) » avec #224. Notes de version : une ligne pour les utilisateurs du MCP.
- [ ] **Step 3 :** `cargo test` → vert. Commit `docs: privacy and feature table for the agent block (#224)`.
- [ ] **Step 4 :** merger `origin/develop` dans la branche, relancer `cargo test`, ouvrir la PR vers `develop` (`Refs #224`, phrase BIJE). Ne pas fusionner.
