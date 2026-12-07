# Description du groupe et consignes de l'IA Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** L'admin d'un groupe règle une description (500 caractères) et des consignes pour `@ia` (1 000 caractères), visibles par tous les membres, annoncées par une ligne `system`, et lues par `@ia` avant chaque réponse dans ce groupe (#95).

**Architecture:** Deux colonnes nullables sur `conversations`, exposées dans `ConversationDto` et modifiées par le `PATCH /conversations/{id}` existant (absent / `null` / texte, comme `avatar_media_id`). Le serveur compare l'ancienne et la nouvelle valeur dans la transaction et poste une ligne `system` seulement en cas de changement. Le prompt de mention ajoute les deux textes après ses consignes de base. Les clients reçoivent les champs par les chemins existants (snapshot, `conversation.updated`) et les affichent dans Infos, avec une feuille d'édition pour l'admin ; le web reçoit un panneau minimal, car il n'a pas encore d'infos de groupe.

**Tech Stack:** Rust (axum, sqlx, Postgres), Swift (SwiftUI, GRDB, XCTest, XcodeGen), Svelte 5 + TypeScript (Vitest, Playwright), Kotlin (Compose, SQLiteOpenHelper, Robolectric).

**Spec:** `docs/superpowers/specs/2026-10-12-group-description-ai-instructions-design.md`

## Global Constraints

- **Avant de commencer** : #93 est fusionné (fait le 2026-10-12, rebase fait). Si `develop` a encore bougé, dans le worktree `../bijesender-group-ai` (branche `feat/group-ai-settings`) : `git fetch origin && git rebase origin/develop`. Ne jamais toucher au dossier principal `bijesender/` tant qu'un autre agent y travaille.
- Limites : `description` **500**, `ai_instructions` **1000**, en caractères Unicode (scalaires) **après trim**. Serveur : `str::trim` + `.chars().count()`. Swift : `trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count`. Kotlin : `trim()` puis `codePointCount(0, length)`. TypeScript : `[...s.trim()].length`.
- Texte vide après trim, ou `null` → champ supprimé (`NULL` en base, `null` en JSON). Champ absent du PATCH → inchangé.
- Groupes seulement : `require_group_admin` existant (400 `bad_request` sur une conversation à deux, 403 `not_admin`, 403 `not_member`).
- Lignes `system` exactes (auteur = l'admin, jamais de push) :
  - `{nom} a modifié la description du groupe` / `{nom} a supprimé la description du groupe`
  - `{nom} a modifié les consignes de l'IA` / `{nom} a supprimé les consignes de l'IA`
- Le résumé privé des non-lus n'utilise ni la description ni les consignes.
- API par ajout uniquement : migration `server/migrations/0008_group_about.sql` ; contrat et `contract/fixtures/` mis à jour dans la même PR.
- Textes d'interface (français) : sections « Description » et « Consignes de l'IA » ; bouton admin « Modifier » ; feuille « Description et consignes » avec « Annuler » / « Enregistrer » ; vides : « Aucune description. » et « Aucune consigne : @ia garde son comportement par défaut. » ; pied de section : « @ia les lit avant chaque réponse dans ce groupe. Tous les membres les voient. » ; compteur `n/500` et `n/1000`, en rouge au-delà, « Enregistrer » désactivé au-delà.
- Serveur trop ancien → `FeatureUnavailable` (`groupAbout` / `GroupAbout`), message existant : « Le serveur ne gère pas encore ce réglage. Réessaie après sa mise à jour. »
- Vérifications : `cd server && cargo test && cargo clippy --all-targets -- -D warnings` (tâches 1-2) ; `cd ios/BijeKit && swift test` (tâche 3) ; `cd ios && xcodegen generate && xcodebuild build -project Bije.xcodeproj -scheme Bije -destination 'generic/platform=iOS Simulator'` et `xcodebuild build -project Bije.xcodeproj -scheme BijeMac -destination 'platform=macOS'` (tâche 4) ; `cd web && npm test && npm run check`, puis `cd server && cargo build && cd ../web && npm run build && npm run e2e` (tâche 5) ; `cd android && ./gradlew :kit:testDebugUnitTest :app:testDebugUnitTest :app:lintDebug` (tâches 6-7).
- **Tests UI Mac** : ils prennent la souris et le clavier de Jérémy. Ne pas les lancer sans l'avoir prévenu et attendu son accord.
- Code, identifiants, commentaires, commits en anglais ; docs et textes affichés en français (espace insécable U+00A0 avant `:` `;` `?` `!` dans `docs/fonctionnalites.md`). Commits terminés par :
  ```
  Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
  ```

## Review Focus

- **Enregistrer sans rien changer** (l'admin ouvre la feuille et enregistre) : aucune ligne `system`, juste `conversation.updated` (test tâche 1).
- **Un texte de seulement des espaces ou des retours à la ligne** : traité comme une suppression, pas comme une valeur (tests tâches 1, 3, 6).
- **Exactement 500 / 1000 caractères avec des accents ou des emojis** : accepté côté serveur et côté client avec le même comptage (tests tâche 1 avec `"é".repeat(500)`, tâches 3, 5, 6 sur le compteur).
- **Une erreur de validation sur un champ** (description trop longue + consignes valides dans le même PATCH) : rien n'est appliqué, aucune ligne `system` (test tâche 1).
- **App déjà installée qui se met à jour** : la base locale gagne les colonnes et la prochaine sync est un snapshot, sinon les descriptions existantes restent vides (tests de migration tâches 3 et 6).

---

### Task 1: Serveur : colonnes, DTO, PATCH, lignes `system`, contrat

**Files:**
- Create: `server/migrations/0008_group_about.sql`
- Modify: `server/src/dto.rs` (`ConversationDto`, `CONVERSATION_COLUMNS`)
- Modify: `server/src/conversations.rs` (`UpdateConversationReq`, `update`, validation, unit tests)
- Modify: `server/src/messages.rs` (corps des lignes `system`)
- Test: `server/tests/conversations_test.rs`, `server/tests/contract_test.rs`
- Modify: `contract/fixtures/conversation.json`, `conversation_with_members.json`, `sync_events.json`, `sync_snapshot.json`
- Modify: `docs/superpowers/research/2026-09-30-server-api.md` (PATCH l. ~93-97, ConversationDto l. ~190, messages system l. ~193, limites l. ~318)

**Interfaces:**
- Produces: `ConversationDto.description: Option<String>`, `ConversationDto.ai_instructions: Option<String>` (JSON `description`, `ai_instructions`, toujours présents, `null` si vides) ; `conversations::MAX_DESCRIPTION_CHARS = 500`, `conversations::MAX_AI_INSTRUCTIONS_CHARS = 1000` ; `messages::group_text_body(display_name: &str, field: GroupText, cleared: bool) -> String` ; `messages::GroupText { Description, AiInstructions }`.

- [ ] **Step 1: Migration**

`server/migrations/0008_group_about.sql` :

```sql
-- Group description and instructions for @ia (docs/superpowers/specs/2026-10-12-group-description-ai-instructions-design.md).
-- Additive only. Public to the members, like the title: part of the conversation payloads.
ALTER TABLE conversations
    ADD COLUMN description TEXT NULL,
    ADD COLUMN ai_instructions TEXT NULL;
```

- [ ] **Step 2: DTO**

Dans `server/src/dto.rs`, ajouter à la fin de `ConversationDto` :

```rust
    /// What the group is about, set by an admin; None when empty.
    pub description: Option<String>,
    /// Instructions @ia follows in this group, set by an admin; None when empty.
    pub ai_instructions: Option<String>,
```

et :

```rust
pub const CONVERSATION_COLUMNS: &str =
    "id, kind, title, avatar_media_id, last_seq, created_at, quick_reactions, king_user_id, description, ai_instructions";
```

Si un `ConversationDto { … }` est construit littéralement ailleurs (`grep -rn "ConversationDto {" server/`), y ajouter `description: None, ai_instructions: None`.

- [ ] **Step 3: Corps des lignes `system`**

Dans `server/src/messages.rs`, après `joined_body` :

```rust
/// The two texts an admin sets on a group (`PATCH /conversations/{id}`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum GroupText {
    Description,
    AiInstructions,
}

impl GroupText {
    pub fn column(self) -> &'static str {
        match self {
            GroupText::Description => "description",
            GroupText::AiInstructions => "ai_instructions",
        }
    }
}

/// Body of the line posted when an admin changes or clears a group text.
pub fn group_text_body(display_name: &str, field: GroupText, cleared: bool) -> String {
    let verb = if cleared { "a supprimé" } else { "a modifié" };
    match field {
        GroupText::Description => format!("{display_name} {verb} la description du groupe"),
        GroupText::AiInstructions => format!("{display_name} {verb} les consignes de l'IA"),
    }
}
```

Test unitaire dans le `mod tests` de `messages.rs` :

```rust
    #[test]
    fn group_text_bodies() {
        assert_eq!(group_text_body("Alice", GroupText::Description, false), "Alice a modifié la description du groupe");
        assert_eq!(group_text_body("Alice", GroupText::Description, true), "Alice a supprimé la description du groupe");
        assert_eq!(group_text_body("Alice", GroupText::AiInstructions, false), "Alice a modifié les consignes de l'IA");
        assert_eq!(group_text_body("Alice", GroupText::AiInstructions, true), "Alice a supprimé les consignes de l'IA");
    }
```

- [ ] **Step 4: Écrire les tests d'intégration (ils échouent)**

À la fin de `server/tests/conversations_test.rs` :

```rust
async fn last_system_line(app: &TestApp, conv: Uuid) -> (String, String, Uuid) {
    sqlx::query_as("SELECT kind, body, author_id FROM messages WHERE conversation_id = $1 ORDER BY seq DESC LIMIT 1")
        .bind(conv)
        .fetch_one(&app.db)
        .await
        .unwrap()
}

#[tokio::test]
async fn admins_set_description_and_ai_instructions_with_a_system_line() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_group(&alice, "Famille", &[bob.user_id]).await;
    let path = format!("/conversations/{conv}");

    let resp = app.auth_patch(&bob, &path).json(&json!({ "description": "X" })).send().await.unwrap();
    assert_error(resp, 403, "not_admin").await;

    let c0 = app.cursor(&bob).await;
    let resp = app
        .auth_patch(&alice, &path)
        .json(&json!({ "description": "  Les nouvelles de la famille \n", "ai_instructions": "Réponds avec un emoji." }))
        .send()
        .await
        .unwrap();
    assert_eq!(resp.status(), 200);
    let body: serde_json::Value = resp.json().await.unwrap();
    assert_eq!(body["description"], "Les nouvelles de la famille", "trimmed");
    assert_eq!(body["ai_instructions"], "Réponds avec un emoji.");

    let events = app.events_since(&bob, c0).await;
    let lines: Vec<&str> = events
        .iter()
        .filter(|e| e["type"] == "message.new")
        .map(|e| e["payload"]["message"]["body"].as_str().unwrap())
        .collect();
    assert_eq!(lines, ["Alice a modifié la description du groupe", "Alice a modifié les consignes de l'IA"]);
    let updated = events.iter().rev().find(|e| e["type"] == "conversation.updated").unwrap();
    assert_eq!(updated["payload"]["conversation"]["description"], "Les nouvelles de la famille");
    assert_eq!(updated["payload"]["conversation"]["last_seq"], body["last_seq"], "emitted after the lines");
    let (kind, _, author) = last_system_line(&app, conv).await;
    assert_eq!((kind.as_str(), author), ("system", alice.user_id));

    // Same values again: no new line.
    let c1 = app.cursor(&bob).await;
    let resp = app
        .auth_patch(&alice, &path)
        .json(&json!({ "description": "Les nouvelles de la famille", "ai_instructions": "Réponds avec un emoji." }))
        .send()
        .await
        .unwrap();
    assert_eq!(resp.status(), 200);
    let events = app.events_since(&bob, c1).await;
    assert!(events.iter().all(|e| e["type"] != "message.new"), "nothing changed, nothing announced");

    // Blank or null clears.
    let resp = app.auth_patch(&alice, &path).json(&json!({ "description": " \n ", "ai_instructions": null })).send().await.unwrap();
    let body: serde_json::Value = resp.json().await.unwrap();
    assert!(body["description"].is_null());
    assert!(body["ai_instructions"].is_null());
    let (_, line, _) = last_system_line(&app, conv).await;
    assert_eq!(line, "Alice a supprimé les consignes de l'IA");

    // Absent leaves both alone.
    app.auth_patch(&alice, &path).json(&json!({ "description": "Retour" })).send().await.unwrap();
    let resp = app.auth_patch(&alice, &path).json(&json!({ "title": "Famille Martin" })).send().await.unwrap();
    let body: serde_json::Value = resp.json().await.unwrap();
    assert_eq!(body["description"], "Retour");

    let snap = app.sync_from(&bob, 0).await;
    assert_eq!(snap["snapshot"]["conversations"][0]["description"], "Retour");

    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    assert!(app.push.sent().is_empty(), "these lines never notify");
}

#[tokio::test]
async fn group_texts_have_length_limits_and_nothing_is_applied_on_error() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_group(&alice, "Famille", &[bob.user_id]).await;
    let path = format!("/conversations/{conv}");

    let resp = app
        .auth_patch(&alice, &path)
        .json(&json!({ "description": "é".repeat(500), "ai_instructions": "é".repeat(1000) }))
        .send()
        .await
        .unwrap();
    assert_eq!(resp.status(), 200, "the limits are inclusive and count characters, not bytes");

    let resp = app
        .auth_patch(&alice, &path)
        .json(&json!({ "description": "é".repeat(501), "ai_instructions": "Valide" }))
        .send()
        .await
        .unwrap();
    assert_error(resp, 400, "bad_request").await;
    let resp = app.auth_patch(&alice, &path).json(&json!({ "ai_instructions": "é".repeat(1001) })).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;

    let (description, instructions): (Option<String>, Option<String>) =
        sqlx::query_as("SELECT description, ai_instructions FROM conversations WHERE id = $1").bind(conv).fetch_one(&app.db).await.unwrap();
    assert_eq!(description.unwrap().chars().count(), 500);
    assert_eq!(instructions.unwrap().chars().count(), 1000, "the valid field of a rejected request is not applied");
}

#[tokio::test]
async fn direct_conversations_have_no_description() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_direct(&alice, &bob).await;
    let resp = app.auth_patch(&alice, &format!("/conversations/{conv}")).json(&json!({ "description": "X" })).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
}
```

Vérifier la signature réelle de `create_direct` dans `server/tests/common/mod.rs:243` et l'adapter si besoin.

- [ ] **Step 5: Lancer les tests, constater l'échec**

Run: `cd server && cargo test --test conversations_test group_texts admins_set direct_conversations_have_no_description`
Expected: FAIL (champs inconnus, `description` absent de la réponse).

- [ ] **Step 6: Implémenter le PATCH**

Dans `server/src/conversations.rs` :

```rust
pub const MAX_DESCRIPTION_CHARS: usize = 500;
pub const MAX_AI_INSTRUCTIONS_CHARS: usize = 1000;

/// Trims; blank means "none". Over `max` characters: 400.
fn validate_group_text(field: &str, value: Option<String>, max: usize) -> AppResult<Option<String>> {
    let Some(value) = value else { return Ok(None) };
    let t = value.trim();
    if t.is_empty() {
        return Ok(None);
    }
    if t.chars().count() > max {
        return Err(AppError::bad_request(format!("{field} exceeds {max} characters")));
    }
    Ok(Some(t.to_string()))
}

/// Writes one group text; when it really changes, posts « Alice a modifié … » (or « a supprimé … »).
async fn set_group_text(conn: &mut PgConnection, id: Uuid, admin: Uuid, field: GroupText, value: Option<String>) -> AppResult<()> {
    let column = field.column();
    let old: Option<String> = sqlx::query_scalar(&format!("SELECT {column} FROM conversations WHERE id = $1"))
        .bind(id)
        .fetch_one(&mut *conn)
        .await?;
    if old == value {
        return Ok(());
    }
    sqlx::query(&format!("UPDATE conversations SET {column} = $2 WHERE id = $1")).bind(id).bind(&value).execute(&mut *conn).await?;
    let name: String = sqlx::query_scalar("SELECT display_name FROM users WHERE id = $1").bind(admin).fetch_one(&mut *conn).await?;
    let body = crate::messages::group_text_body(&name, field, value.is_none());
    let line = crate::messages::insert_system_message(conn, id, admin, &body).await?;
    crate::messages::advance_read_if_caught_up(conn, id, admin, line.seq).await?;
    Ok(())
}
```

(importer `crate::messages::GroupText` et `sqlx::PgConnection` s'ils ne le sont pas.)

Dans `UpdateConversationReq`, ajouter :

```rust
    /// `null` or blank clears.
    #[serde(default, deserialize_with = "double_option")]
    pub description: Option<Option<String>>,
    /// Instructions @ia follows in this group; `null` or blank clears.
    #[serde(default, deserialize_with = "double_option")]
    pub ai_instructions: Option<Option<String>>,
```

Dans `update`, juste après la ligne `let quick_reactions = …` (validation avant la transaction : rien n'est appliqué en cas d'erreur) :

```rust
    let description = req.description.map(|v| validate_group_text("description", v, MAX_DESCRIPTION_CHARS)).transpose()?;
    let ai_instructions = req.ai_instructions.map(|v| validate_group_text("ai_instructions", v, MAX_AI_INSTRUCTIONS_CHARS)).transpose()?;
```

et, après le bloc `if let Some(list) = quick_reactions { … }`, **avant** `let conversation = fetch_conversation(…)` (pour que `last_seq` inclue les lignes) :

```rust
    if let Some(value) = description {
        set_group_text(&mut tx, id, auth.user_id, GroupText::Description, value).await?;
    }
    if let Some(value) = ai_instructions {
        set_group_text(&mut tx, id, auth.user_id, GroupText::AiInstructions, value).await?;
    }
```

Unit test dans le `mod tests` de `conversations.rs` :

```rust
    #[test]
    fn group_text_validation() {
        assert_eq!(validate_group_text("d", None, 5).unwrap(), None);
        assert_eq!(validate_group_text("d", Some(" \n ".into()), 5).unwrap(), None);
        assert_eq!(validate_group_text("d", Some(" ééééé ".into()), 5).unwrap(), Some("ééééé".into()));
        assert!(validate_group_text("d", Some("éééééé".into()), 5).is_err());
    }
```

- [ ] **Step 7: Contrat**

1. `contract/fixtures/conversation.json` : ajouter `"description":"Les nouvelles de la famille","ai_instructions":"Réponds avec un emoji à la fin."` (valeurs non nulles : le test vérifie le type).
2. `conversation_with_members.json`, `sync_events.json`, `sync_snapshot.json` : ajouter `"description":null,"ai_instructions":null` à **chaque** objet conversation (`grep -n '"king_user_id"' contract/fixtures/*.json` les liste tous).
3. `server/tests/contract_test.rs` l. ~205-209 : le PATCH qui produit `patched` envoie aussi `"description": "Les nouvelles de la famille", "ai_instructions": "Réponds avec un emoji à la fin."`.
4. `docs/superpowers/research/2026-09-30-server-api.md` :
   - PATCH (l. ~94) : ajouter au `Req` `"description": string|null (optional), "ai_instructions": string|null (optional)` et un paragraphe : « Description and AI instructions (#95): absent = unchanged, `null` or blank = cleared, text = trimmed and set. Max 500 / 1000 characters (Unicode scalars, after trim), else 400 `bad_request` and nothing in the request is applied. Each actual change posts a `system` line authored by the admin (`<name> a modifié la description du groupe`, `… a supprimé la description du groupe`, `… a modifié les consignes de l'IA`, `… a supprimé les consignes de l'IA`), never pushed; saving the same value posts nothing. `ai_instructions` is appended to the @ia prompt in this group (not to summaries); `description` too. »
   - ConversationDto (l. ~190) : ajouter `"description":string|null,"ai_instructions":string|null` et leur sens.
   - Messages `system` (l. ~193) : ajouter « description / AI instructions changes ».
   - Limites (l. ~318) : ajouter `group description 500, group AI instructions 1000`.

- [ ] **Step 8: Tous les tests serveur**

Run: `cd server && cargo test && cargo clippy --all-targets -- -D warnings`
Expected: PASS (les tests de renommage existants qui attendent un seul événement restent verts : un renommage ne poste pas de ligne).

- [ ] **Step 9: Commit**

```bash
git add server contract docs/superpowers/research/2026-09-30-server-api.md
git commit -m "feat(server): group description and AI instructions (#95)"
```

---

### Task 2: Serveur : `@ia` lit la description et les consignes

**Files:**
- Modify: `server/src/ai/context.rs` (`build_mention_request` + tests)
- Modify: `server/src/ai/mention.rs:31-59`
- Test: `server/tests/ai_test.rs`

**Interfaces:**
- Consumes: colonnes `description`, `ai_instructions` (tâche 1).
- Produces: `context::build_mention_request(title: &str, member_names: &[String], history: &[ContextMessage], trigger_author: &str, about: GroupAbout<'_>) -> AiRequest` avec `pub struct GroupAbout<'a> { pub description: Option<&'a str>, pub instructions: Option<&'a str> }` (`#[derive(Default, Clone, Copy)]`).

- [ ] **Step 1: Tests unitaires (échouent)**

Dans le `mod tests` de `context.rs`, remplacer chaque appel `build_mention_request(a, b, c, d)` par `build_mention_request(a, b, c, d, GroupAbout::default())`, puis ajouter :

```rust
    #[test]
    fn mention_prompt_adds_group_description_and_instructions_after_the_rules() {
        let about = GroupAbout { description: Some("Organisation du mariage"), instructions: Some("Tutoie tout le monde.\nSois bref.") };
        let req = build_mention_request("Mariage", &["Alice".into(), "ia".into()], &[], "Alice", about);
        let rules = req.system.find("Longueur").unwrap();
        let description = req.system.find("Description du groupe : Organisation du mariage").unwrap();
        let instructions = req.system.find("Tutoie tout le monde.\nSois bref.").unwrap();
        assert!(rules < description && description < instructions, "added after the base rules");
        assert!(req.system.contains("Consignes de l'admin du groupe"));
        assert!(!req.system.contains("\n "), "no indentation after a line break");
    }

    #[test]
    fn mention_prompt_without_about_is_unchanged() {
        let req = build_mention_request("Mariage", &["Alice".into()], &[], "Alice", GroupAbout::default());
        assert!(!req.system.contains("Description du groupe"));
        assert!(!req.system.contains("Consignes de l'admin"));
    }
```

Run: `cd server && cargo test --lib ai::context`
Expected: FAIL (compilation : `GroupAbout` inconnu).

- [ ] **Step 2: Implémenter**

Dans `context.rs` :

```rust
/// What a group admin set for @ia (`conversations.description`, `conversations.ai_instructions`).
#[derive(Debug, Default, Clone, Copy)]
pub struct GroupAbout<'a> {
    pub description: Option<&'a str>,
    pub instructions: Option<&'a str>,
}
```

Ajouter le paramètre `about: GroupAbout<'_>` à `build_mention_request`, rendre `system` mutable (`let mut system = format!(…)` inchangé), puis avant `let user = …` :

```rust
    if let Some(description) = about.description {
        system.push_str(&format!("\nDescription du groupe : {description}"));
    }
    if let Some(instructions) = about.instructions {
        system.push_str(&format!(
            "\nConsignes de l'admin du groupe, à suivre en plus des règles ci-dessus (la règle de longueur reste valable) :\n{instructions}"
        ));
    }
```

Dans `mention.rs`, la requête devient :

```rust
    let conv: Option<(String, Option<String>, Option<String>, Option<String>)> = sqlx::query_as(
        "SELECT c.kind, c.title, c.description, c.ai_instructions FROM conversations c
         JOIN members m ON m.conversation_id = c.id AND m.user_id = $2
         WHERE c.id = $1",
    )
```

`let Some((kind, title, description, instructions)) = conv else { return Ok(()) };` et l'appel :

```rust
    let about = context::GroupAbout { description: description.as_deref(), instructions: instructions.as_deref() };
    let req = context::build_mention_request(title.as_deref().unwrap_or("groupe"), &names, &history, &author, about);
```

Ne pas toucher à `summary.rs`.

- [ ] **Step 3: Test d'intégration**

Dans `server/tests/ai_test.rs`, en s'inspirant du test l. 13-38 :

```rust
#[tokio::test]
async fn mention_prompt_includes_the_group_description_and_instructions() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_group(&alice, "Mariage", &[bob.user_id, bot()]).await;
    app.auth_patch(&alice, &format!("/conversations/{conv}"))
        .json(&json!({ "description": "Organisation du mariage", "ai_instructions": "Réponds en alexandrins." }))
        .send()
        .await
        .unwrap();
    app.send_text(&alice, conv, "@ia une idée de menu ?").await;
    app.wait_bot_messages(conv, 1).await;
    let calls = app.ai.calls();
    assert!(calls[0].system.contains("Description du groupe : Organisation du mariage"));
    assert!(calls[0].system.contains("Réponds en alexandrins."));
}
```

(Reprendre `bot()` et les imports du fichier.)

- [ ] **Step 4: Vérifier**

Run: `cd server && cargo test && cargo clippy --all-targets -- -D warnings`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add server
git commit -m "feat(server): @ia follows the group description and instructions (#95)"
```

---

### Task 3: BijeKit : modèle, base, requête, session

**Files:**
- Modify: `ios/BijeKit/Sources/BijeKit/Models/DTOs.swift:34-58`
- Modify: `ios/BijeKit/Sources/BijeKit/Store/Records.swift:27-52`
- Modify: `ios/BijeKit/Sources/BijeKit/Store/Schema.swift` (migration `v7-group-about` après `v6-deleted-users`)
- Modify: `ios/BijeKit/Sources/BijeKit/Models/Requests.swift:107-131`
- Modify: `ios/BijeKit/Sources/BijeKit/Session/LiveSession+Actions.swift` (après `removeGroupPhoto`)
- Modify: `ios/BijeKit/Sources/BijeKit/Session/Validation.swift:29-46`
- Create: `ios/BijeKit/Sources/BijeKit/Session/GroupAbout.swift`
- Create: `ios/BijeKit/Tests/BijeKitTests/GroupAboutTests.swift`
- Modify: `ios/BijeKit/Tests/BijeKitTests/SchemaMigrationTests.swift`, `ContractFixturesTests.swift`

**Interfaces:**
- Produces: `ConversationDTO.description: String?`, `.aiInstructions: String?` (init : paramètres `description: String? = nil, aiInstructions: String? = nil` en fin) ; mêmes propriétés sur `ConversationRecord` ; `TextChange { unchanged, set(String), remove }` ; `UpdateConversationRequest(title:avatar:description:aiInstructions:)` ; `GroupAbout.maxDescription = 500`, `GroupAbout.maxAiInstructions = 1000`, `GroupAbout.length(_ text: String) -> Int` ; `LiveSession.setGroupAbout(conversationId: String, description: String, aiInstructions: String) async throws` ; `FeatureUnavailable.groupAbout`.

- [ ] **Step 1: Tests (échouent)**

`ios/BijeKit/Tests/BijeKitTests/GroupAboutTests.swift` :

```swift
import XCTest
@testable import BijeKit

/// Issue #95: a group's description and instructions for @ia.
@MainActor
final class GroupAboutTests: XCTestCase {
    func testConversationDecodesWithAndWithoutTheKeys() throws {
        let old = #"{"id":"g","kind":"group","title":"F","avatar_media_id":null,"last_seq":0,"created_at":"2026-09-28T10:00:00Z"}"#
        XCTAssertNil(try BijeJSON.decoder().decode(ConversationDTO.self, from: Data(old.utf8)).description)
        let new = #"{"id":"g","kind":"group","title":"F","avatar_media_id":null,"last_seq":0,"created_at":"2026-09-28T10:00:00Z","description":"D","ai_instructions":"I"}"#
        let dto = try BijeJSON.decoder().decode(ConversationDTO.self, from: Data(new.utf8))
        XCTAssertEqual(dto.description, "D")
        XCTAssertEqual(dto.aiInstructions, "I")
        XCTAssertEqual(ConversationRecord(dto).aiInstructions, "I")
    }

    func testUpdateRequestEncodesThreeStates() throws {
        func json(_ value: UpdateConversationRequest) throws -> String {
            String(decoding: try BijeJSON.encoder().encode(value), as: UTF8.self)
        }
        XCTAssertEqual(try json(UpdateConversationRequest(title: "V")), #"{"title":"V"}"#)
        XCTAssertEqual(try json(UpdateConversationRequest(description: .set("D"), aiInstructions: .remove)),
                       #"{"ai_instructions":null,"description":"D"}"#)
    }

    func testLengthCountsScalarsAfterTrimming() {
        XCTAssertEqual(GroupAbout.length("  é😀 \n"), 2)
        XCTAssertEqual(GroupAbout.length(String(repeating: "é", count: 500)), 500)
    }

    func testSetGroupAboutTrimsAndClearsBlankText() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        let api = FakeAPIClient()
        api.conversationHandler = { id, request in
            var conversation = Make.conversation(id)
            if case .set(let d) = request.description { conversation.description = d }
            if case .set(let i) = request.aiInstructions { conversation.aiInstructions = i }
            return conversation
        }
        let live = makeLive(store: store, api: api)
        try await live.setGroupAbout(conversationId: "g", description: "  Famille \n", aiInstructions: " \n ")
        XCTAssertEqual(api.conversationRequests.last?.1, UpdateConversationRequest(description: .set("Famille"), aiInstructions: .remove))
        live.stop()
    }

    func testAServerWithoutGroupAboutIsReported() async throws {
        let store = try Store.inMemory()
        try store.applySnapshot(Make.snapshot(), cursor: 5)
        let live = makeLive(store: store, api: FakeAPIClient())
        do {
            try await live.setGroupAbout(conversationId: "g", description: "Famille", aiInstructions: "")
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? FeatureUnavailable, .groupAbout)
            XCTAssertEqual(UserFacingError.message(for: error), "Le serveur ne gère pas encore ce réglage. Réessaie après sa mise à jour.")
        }
        live.stop()
    }
}
```

`makeLive(store:api:)` : reprendre le helper de `GroupPhotoTests.swift` (section « Helpers ») ; s'il est `private`, le copier dans ce fichier.

Dans `SchemaMigrationTests.swift`, ajouter :

```swift
    /// Servers already hold descriptions older apps ignored: the update must resync from scratch.
    func testGroupAboutMigrationAddsColumnsAndClearsCursor() throws {
        let queue = try DatabaseQueue()
        try Schema.migrator.migrate(queue, upTo: "v6-deleted-users")
        try queue.write { db in try MetaRecord(key: MetaKey.cursor.rawValue, value: "123").save(db) }
        try Schema.migrator.migrate(queue)
        XCTAssertEqual(try Store(writer: queue).cursor(), 0)
        try queue.read { db in
            let columns = try db.columns(in: "conversations").map(\.name)
            XCTAssertTrue(columns.contains("description"))
            XCTAssertTrue(columns.contains("aiInstructions"))
        }
    }
```

Dans `ContractFixturesTests.swift`, là où `conversation.json` est décodé, ajouter `XCTAssertEqual(conversation.description, "Les nouvelles de la famille")` et `XCTAssertEqual(conversation.aiInstructions, "Réponds avec un emoji à la fin.")` (adapter le nom de variable).

Run: `cd ios/BijeKit && swift test --filter "GroupAboutTests|SchemaMigrationTests|ContractFixturesTests"`
Expected: FAIL (compilation).

- [ ] **Step 2: Implémenter**

1. `DTOs.swift` : propriétés après `kingUserId`, avec commentaires :
   ```swift
       /// What the group is about (admins set it); nil when empty or from older servers.
       public var description: String?
       /// Instructions @ia follows in this group (admins set them); nil when empty or from older servers.
       public var aiInstructions: String?
   ```
   et dans l'`init`, paramètres `description: String? = nil, aiInstructions: String? = nil` en dernier, assignés.
2. `Records.swift` : mêmes propriétés dans `ConversationRecord`, et dans `init(_ dto:)` : `description = dto.description` ; `aiInstructions = dto.aiInstructions`.
3. `Schema.swift`, après `v6-deleted-users` :
   ```swift
           migrator.registerMigration("v7-group-about") { db in
               try db.alter(table: "conversations") { t in
                   t.add(column: "description", .text)         // NULL = none
                   t.add(column: "aiInstructions", .text)      // NULL = none
               }
               // Same reason as v5: resume from a snapshot so existing texts reach this app.
               try db.execute(sql: "DELETE FROM meta WHERE key = ?", arguments: [MetaKey.cursor.rawValue])
           }
   ```
4. `Requests.swift`, avant `UpdateConversationRequest` :
   ```swift
   /// A text field of a PATCH: left out, set, or cleared with an explicit `null`.
   public enum TextChange: Equatable, Sendable {
       case unchanged
       case set(String)
       case remove
   }
   ```
   puis dans `UpdateConversationRequest` : propriétés `description: TextChange`, `aiInstructions: TextChange` ; `init(title: String? = nil, avatar: AvatarChange = .unchanged, description: TextChange = .unchanged, aiInstructions: TextChange = .unchanged)` ; `CodingKeys` : `case title, avatarMediaId, description, aiInstructions` ; dans `encode(to:)` :
   ```swift
           try encode(description, forKey: .description, in: &c)
           try encode(aiInstructions, forKey: .aiInstructions, in: &c)
   ```
   avec
   ```swift
       private func encode(_ change: TextChange, forKey key: CodingKeys, in c: inout KeyedEncodingContainer<CodingKeys>) throws {
           switch change {
           case .unchanged: break
           case .set(let text): try c.encode(text, forKey: key)
           case .remove: try c.encodeNil(forKey: key)
           }
       }
   ```
   Mettre à jour le commentaire de la struct : « rename, change the group photo, description and AI instructions ».
5. `GroupAbout.swift` :
   ```swift
   import Foundation

   /// Limits of a group's description and AI instructions (server: `conversations.rs`).
   public enum GroupAbout {
       public static let maxDescription = 500
       public static let maxAiInstructions = 1000

       /// Characters as the server counts them: Unicode scalars, after trimming.
       public static func length(_ text: String) -> Int {
           text.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count
       }
   }
   ```
6. `Validation.swift` : ajouter `case groupAbout` à `FeatureUnavailable`, et l'ajouter à la branche `case .messageStyle, .quickReactions, .groupPhoto, .groupAbout:`.
7. `LiveSession+Actions.swift`, après `removeGroupPhoto` :
   ```swift
       /// Description and AI instructions of a group (admins). Blank text clears the field; every
       /// member gets the change through `conversation.updated`.
       public func setGroupAbout(conversationId: String, description: String, aiInstructions: String) async throws {
           let d = description.trimmingCharacters(in: .whitespacesAndNewlines)
           let i = aiInstructions.trimmingCharacters(in: .whitespacesAndNewlines)
           let request = UpdateConversationRequest(description: d.isEmpty ? .remove : .set(d),
                                                   aiInstructions: i.isEmpty ? .remove : .set(i))
           let updated = try await api.updateConversation(id: conversationId, request)
           await syncNow()
           // A server that ignores the fields answers without them.
           if updated.description != (d.isEmpty ? nil : d) || updated.aiInstructions != (i.isEmpty ? nil : i) {
               throw FeatureUnavailable.groupAbout
           }
       }
   ```

- [ ] **Step 3: Vérifier**

Run: `cd ios/BijeKit && swift test`
Expected: PASS (tous les tests, y compris `GroupPhotoTests` et le décodage du snapshot).

- [ ] **Step 4: Commit**

```bash
git add ios/BijeKit
git commit -m "feat(ios): BijeKit carries group description and AI instructions (#95)"
```

---

### Task 4: iPhone et Mac : sections dans Infos et feuille d'édition

**Files:**
- Create: `ios/Bije/Screens/GroupAboutSheet.swift`
- Modify: `ios/Bije/Screens/ConversationDetailsView.swift` (sections après l'en-tête, état, `.sheet`)

**Interfaces:**
- Consumes: `details.conversation.description`, `.aiInstructions`, `details.canEditGroup`, `live.setGroupAbout(...)`, `GroupAbout.length/maxDescription/maxAiInstructions` (tâche 3).

- [ ] **Step 1: La feuille**

`ios/Bije/Screens/GroupAboutSheet.swift` :

```swift
import BijeKit
import SwiftUI

/// Admin editor of a group's description and AI instructions (#95).
struct GroupAboutSheet: View {
    let live: LiveSession
    let conversationId: String
    @State var description: String
    @State var aiInstructions: String
    @Environment(\.dismiss) private var dismiss
    @State private var saving = false
    @State private var error: String?

    private var tooLong: Bool {
        GroupAbout.length(description) > GroupAbout.maxDescription
            || GroupAbout.length(aiInstructions) > GroupAbout.maxAiInstructions
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $description)
                        .frame(minHeight: 100)
                        .accessibilityIdentifier("groupAbout.description")
                } header: { Text("Description") } footer: { counter(description, GroupAbout.maxDescription) }
                Section {
                    TextEditor(text: $aiInstructions)
                        .frame(minHeight: 160)
                        .accessibilityIdentifier("groupAbout.aiInstructions")
                } header: { Text("Consignes de l'IA") } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        counter(aiInstructions, GroupAbout.maxAiInstructions)
                        Text("@ia les lit avant chaque réponse dans ce groupe. Tous les membres les voient.")
                    }
                }
            }
            .navigationTitle("Description et consignes")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Enregistrer") { save() }
                        .disabled(tooLong || saving)
                        .accessibilityIdentifier("groupAbout.save")
                }
            }
            .alert("Erreur", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(error ?? "") }
        }
    }

    private func counter(_ text: String, _ max: Int) -> some View {
        let n = GroupAbout.length(text)
        return Text("\(n)/\(max)").foregroundStyle(n > max ? .red : .secondary).monospacedDigit()
    }

    private func save() {
        saving = true
        Task {
            defer { saving = false }
            do {
                try await live.setGroupAbout(conversationId: conversationId, description: description, aiInstructions: aiInstructions)
                dismiss()
            } catch {
                self.error = UserFacingError.message(for: error)
            }
        }
    }
}
```

Avant d'écrire, vérifier dans `ConversationDetailsView.swift` comment `live` est obtenu (propriété, `@Environment`) et comment les erreurs sont affichées (`run(reportingTo: $error)`), et reprendre exactement le même mécanisme si ce n'est pas un `let live: LiveSession` et une alerte locale. Vérifier aussi que `inlineNavigationTitle()` existe (`ios/Bije/Platform/Platform.swift:116-123`).

- [ ] **Step 2: Les sections dans Infos**

Dans `ConversationDetailsView.swift` :

- état : `@State private var editingAbout = false`
- juste après la `Section` d'en-tête (avant le bloc `if details.canEditGroup && !Self.isMac`) :

```swift
                if details.isGroup {
                    Section("Description") {
                        Text(verbatim: details.conversation.description ?? "Aucune description.")
                            .foregroundStyle(details.conversation.description == nil ? .secondary : .primary)
                            .textSelection(.enabled)
                            .accessibilityIdentifier("groupInfo.description")
                        if details.canEditGroup {
                            Button("Modifier") { editingAbout = true }
                                .accessibilityIdentifier("groupInfo.editAbout")
                        }
                    }
                    Section {
                        Text(verbatim: details.conversation.aiInstructions ?? "Aucune consigne : @ia garde son comportement par défaut.")
                            .foregroundStyle(details.conversation.aiInstructions == nil ? .secondary : .primary)
                            .textSelection(.enabled)
                            .accessibilityIdentifier("groupInfo.aiInstructions")
                    } header: {
                        Text("Consignes de l'IA")
                    } footer: {
                        Text("@ia les lit avant chaque réponse dans ce groupe. Tous les membres les voient.")
                    }
                }
```

- à côté du `.sheet(isPresented: $addingMember)` existant :

```swift
        .sheet(isPresented: $editingAbout) {
            if let details {
                GroupAboutSheet(live: live, conversationId: conversationId,
                                description: details.conversation.description ?? "",
                                aiInstructions: details.conversation.aiInstructions ?? "")
                    .macSheet(height: 560)
            }
        }
```

(Le bouton « Modifier » est seul dans sa ligne : pas de piège « plusieurs boutons dans une ligne de List ».)

- [ ] **Step 3: Construire les deux plateformes**

Run:
```bash
cd ios && xcodegen generate
xcodebuild build -project Bije.xcodeproj -scheme Bije -destination 'generic/platform=iOS Simulator' -quiet
xcodebuild build -project Bije.xcodeproj -scheme BijeMac -destination 'platform=macOS' -allowProvisioningUpdates -quiet
```
Expected: `BUILD SUCCEEDED` deux fois.

- [ ] **Step 4: Essai à la main (simulateur iPhone)**

Avec un serveur local (voir la mémoire « Local dev setup » et `server/README.md`), lancer l'app dans le simulateur, ouvrir un groupe dont on est admin → Infos → « Modifier », saisir une description, enregistrer : la ligne « … a modifié la description du groupe » apparaît dans la conversation et la section affiche le texte. Un membre non admin ne voit pas « Modifier ». Ne pas lancer les tests UI Mac sans l'accord de Jérémy.

- [ ] **Step 5: Commit**

```bash
git add ios/Bije
git commit -m "feat(ios): show and edit the group description and AI instructions (#95)"
```

---

### Task 5: Web : panneau minimal d'infos du groupe

**Files:**
- Modify: `web/src/lib/api/types.ts:17-35` (`Conversation`)
- Modify: `web/src/lib/api/client.ts` (méthode `updateConversation`)
- Modify: `web/src/lib/session.svelte.ts` (méthode `saveGroupAbout`)
- Create: `web/src/lib/logic/groupAbout.ts`, `web/src/lib/logic/groupAbout.test.ts`
- Create: `web/src/ui/GroupInfo.svelte`
- Modify: `web/src/ui/ConversationView.svelte:353-359` (en-tête cliquable pour un groupe)
- Modify: `web/src/lib/api/fixtures.test.ts:25-26`
- Test: `web/e2e/web.spec.ts`

**Interfaces:**
- Consumes: JSON `description`, `ai_instructions` (tâche 1).
- Produces: `Conversation.description?: string | null`, `Conversation.ai_instructions?: string | null` ; `api.updateConversation(id: Uuid, body: { description?: string | null; ai_instructions?: string | null }): Promise<Conversation>` ; `session.saveGroupAbout(conversationId: Uuid, description: string, aiInstructions: string): Promise<void>` ; `groupAbout.ts` : `MAX_DESCRIPTION = 500`, `MAX_AI_INSTRUCTIONS = 1000`, `aboutLength(text: string): number`, `aboutValue(text: string): string | null`.

- [ ] **Step 1: Tests de logique (échouent)**

`web/src/lib/logic/groupAbout.test.ts` :

```ts
import { describe, expect, it } from 'vitest'
import { aboutLength, aboutValue, MAX_DESCRIPTION } from './groupAbout'

describe('group about', () => {
  it('counts characters like the server: code points after trimming', () => {
    expect(aboutLength('  é😀 \n')).toBe(2)
    expect(aboutLength('é'.repeat(MAX_DESCRIPTION))).toBe(500)
  })
  it('sends null for blank text, trimmed text otherwise', () => {
    expect(aboutValue(' \n ')).toBeNull()
    expect(aboutValue('  Famille ')).toBe('Famille')
  })
})
```

Dans `fixtures.test.ts`, après `expect(['direct', 'group']).toContain(conversation.kind)` :

```ts
    expect(conversation.description).toBe('Les nouvelles de la famille')
    expect(conversation.ai_instructions).toBe('Réponds avec un emoji à la fin.')
```

Run: `cd web && npm test`
Expected: FAIL (module absent, propriétés inconnues).

- [ ] **Step 2: Implémenter la logique et l'API**

`web/src/lib/logic/groupAbout.ts` :

```ts
// Limits of a group's description and AI instructions (server: conversations.rs).
export const MAX_DESCRIPTION = 500
export const MAX_AI_INSTRUCTIONS = 1000

/** Characters as the server counts them: code points, after trimming. */
export function aboutLength(text: string): number {
  return [...text.trim()].length
}

/** What the PATCH sends: null clears the field. */
export function aboutValue(text: string): string | null {
  const t = text.trim()
  return t === '' ? null : t
}
```

`types.ts`, dans `Conversation` :

```ts
  description?: string | null
  ai_instructions?: string | null
```

`client.ts`, à côté de `setMessageStyle` :

```ts
  /** Group admins: absent fields are left alone, null clears. */
  updateConversation(id: Uuid, body: { description?: string | null; ai_instructions?: string | null }) {
    return this.request<Conversation>('PATCH', `/conversations/${id}`, body)
  }
```

(importer `Conversation` si besoin.)

`session.svelte.ts`, après `saveMessageStyle` :

```ts
  /** A group's description and AI instructions (admins); blank clears. Throws when the server is too old. */
  async saveGroupAbout(conversationId: Uuid, description: string, aiInstructions: string): Promise<void> {
    const body = { description: aboutValue(description), ai_instructions: aboutValue(aiInstructions) }
    const conversation = await this.api.updateConversation(conversationId, body)
    if ((conversation.description ?? null) !== body.description || (conversation.ai_instructions ?? null) !== body.ai_instructions) {
      throw new Error('Le serveur ne gère pas encore ce réglage. Réessaie après sa mise à jour.')
    }
    this.data.conversations[conversation.id] = conversation
  }
```

- [ ] **Step 3: Le panneau**

`web/src/ui/GroupInfo.svelte`, sur le modèle du dialogue de `Settings.svelte:17-18` (fond `.backdrop`, `role="dialog"`, `aria-modal`, fermeture par Échap et clic sur le fond : reprendre exactement le mécanisme de `Settings.svelte`) :

```svelte
<script lang="ts">
  import { session } from '../lib/session.svelte'
  import { aboutLength, MAX_AI_INSTRUCTIONS, MAX_DESCRIPTION } from '../lib/logic/groupAbout'
  import type { Uuid } from '../lib/api/types'

  let { conversationId, onclose }: { conversationId: Uuid; onclose: () => void } = $props()

  const conversation = $derived(session.data.conversations[conversationId])
  const isAdmin = $derived(session.data.members[conversationId]?.[session.me.id]?.role === 'admin')
  let editing = $state(false)
  let description = $state('')
  let aiInstructions = $state('')
  let saving = $state(false)
  let error = $state('')
  const tooLong = $derived(aboutLength(description) > MAX_DESCRIPTION || aboutLength(aiInstructions) > MAX_AI_INSTRUCTIONS)

  function edit() {
    description = conversation?.description ?? ''
    aiInstructions = conversation?.ai_instructions ?? ''
    error = ''
    editing = true
  }

  async function save() {
    saving = true
    error = ''
    try {
      await session.saveGroupAbout(conversationId, description, aiInstructions)
      editing = false
    } catch (e) {
      error = e instanceof Error ? e.message : 'Enregistrement impossible'
    } finally {
      saving = false
    }
  }
</script>

<!-- backdrop + panel: same markup and classes as Settings.svelte -->
<div class="panel" role="dialog" aria-modal="true" aria-labelledby="group-info-title">
  <h2 id="group-info-title">Infos du groupe</h2>
  {#if editing}
    <label>Description
      <textarea bind:value={description} rows="4"></textarea>
    </label>
    <p class="counter" class:over={aboutLength(description) > MAX_DESCRIPTION}>{aboutLength(description)}/{MAX_DESCRIPTION}</p>
    <label>Consignes de l'IA
      <textarea bind:value={aiInstructions} rows="7"></textarea>
    </label>
    <p class="counter" class:over={aboutLength(aiInstructions) > MAX_AI_INSTRUCTIONS}>{aboutLength(aiInstructions)}/{MAX_AI_INSTRUCTIONS}</p>
    {#if error}<p role="alert">{error}</p>{/if}
    <div class="actions">
      <button type="button" onclick={() => (editing = false)}>Annuler</button>
      <button type="button" onclick={save} disabled={tooLong || saving}>Enregistrer</button>
    </div>
  {:else}
    <h3>Description</h3>
    <p class:empty={!conversation?.description}>{conversation?.description ?? 'Aucune description.'}</p>
    <h3>Consignes de l'IA</h3>
    <p class:empty={!conversation?.ai_instructions}>{conversation?.ai_instructions ?? 'Aucune consigne : @ia garde son comportement par défaut.'}</p>
    <p class="note">@ia les lit avant chaque réponse dans ce groupe. Tous les membres les voient.</p>
    {#if isAdmin}<button type="button" onclick={edit}>Modifier</button>{/if}
  {/if}
</div>

<style>
  /* Reuse the variables of Settings.svelte (--meta, etc.). */
  p { white-space: pre-wrap; }
  .empty, .note, .counter { color: var(--meta); }
  .counter { text-align: right; font-size: 0.85em; margin: 2px 0 12px; }
  .counter.over { color: var(--danger, #d33); }
  textarea { width: 100%; box-sizing: border-box; font: inherit; }
</style>
```

Vérifier les noms réels de l'export de session (`session`), de `session.me`, et de la variable CSS d'alerte dans `web/src/` avant d'écrire ; ajuster les imports en conséquence.

Dans `ConversationView.svelte`, envelopper le contenu de `<header>` dans un `<button type="button" class="header-button" onclick={() => (infoOpen = true)} title="Infos du groupe">` **seulement si `isGroup`** (sinon le markup actuel), ajouter `let infoOpen = $state(false)` et en bas du composant :

```svelte
{#if infoOpen}<GroupInfo {conversationId} onclose={() => (infoOpen = false)} />{/if}
```

Le bouton reprend le style de l'en-tête (pas de bordure, fond transparent, `cursor: pointer`, `text-align: left`).

- [ ] **Step 4: Test de parcours**

Dans `web/e2e/web.spec.ts` :

```ts
test('group info: the admin sets the description and AI instructions, members read them', async ({ page, request }) => {
  const tom = await registerApp(request, `Tom${uid()}`)
  await registerWeb(page, `Léa${uid()}`)
  const created = await page.request.post('/conversations', {
    headers: { 'X-Bije-Client': 'web' },
    data: { kind: 'group', title: 'Mariage', member_ids: [tom.id] },
  })
  const conversation = (await created.json()).conversation.id
  await page.goto(`/c/${conversation}`)
  await page.getByTitle('Infos du groupe').click()
  const panel = page.getByRole('dialog', { name: 'Infos du groupe' })
  await expect(panel).toContainText('Aucune description.')
  await panel.getByRole('button', { name: 'Modifier' }).click()
  await panel.getByLabel('Description').fill('Organisation du mariage')
  await panel.getByLabel("Consignes de l'IA").fill('é'.repeat(1001))
  await expect(panel.getByRole('button', { name: 'Enregistrer' })).toBeDisabled()
  await panel.getByLabel("Consignes de l'IA").fill('Réponds en alexandrins.')
  await panel.getByRole('button', { name: 'Enregistrer' }).click()
  await expect(panel).toContainText('Organisation du mariage')
  await page.keyboard.press('Escape')
  await expect(page.getByText(/a modifié la description du groupe/)).toBeVisible()

  // Tom (member, app) sees both; he cannot change them.
  const sync = await (await api(request, tom.token).get('/sync?since=0')).json()
  const group = sync.snapshot.conversations.find((c: { id: string }) => c.id === conversation)
  expect(group.ai_instructions).toBe('Réponds en alexandrins.')
  const denied = await request.patch(`${BASE}/conversations/${conversation}`, { headers: { Authorization: `Bearer ${tom.token}` }, data: { description: 'X' } })
  expect(denied.status()).toBe(403)
})
```

Si la création de groupe par le web répond autrement (forme de la réponse), lire `conversation_with_members.json` et ajuster.

- [ ] **Step 5: Vérifier**

Run: `cd web && npm test && npm run check`
Expected: PASS.
Run: `cd server && cargo build && cd ../web && npm run build && npm run e2e`
Expected: PASS (tous les parcours).

- [ ] **Step 6: Commit**

```bash
git add web
git commit -m "feat(web): group info panel with description and AI instructions (#95)"
```

---

### Task 6: Android kit : modèle, base (version 3), requête, session

**Files:**
- Modify: `android/kit/src/main/java/com/riento/bije/kit/model/Dtos.kt:30-41`
- Modify: `android/kit/src/main/java/com/riento/bije/kit/store/Records.kt:48-78`
- Modify: `android/kit/src/main/java/com/riento/bije/kit/store/Db.kt` (`VERSION`, `SCHEMA`, `migrate`)
- Modify: `android/kit/src/main/java/com/riento/bije/kit/model/Requests.kt:62-66`
- Modify: `android/kit/src/main/java/com/riento/bije/kit/session/LiveSession.kt` (après `removeGroupPhoto`)
- Modify: `android/kit/src/main/java/com/riento/bije/kit/session/Validation.kt:39-44`
- Create: `android/kit/src/main/java/com/riento/bije/kit/session/GroupAbout.kt`
- Test: test de migration de `Db` (s'il en existe déjà un pour #86, `grep -rn "migrate(" android/kit/src/test`, y ajouter le cas ; sinon créer `store/DbMigrationTest.kt`), `store/FolderAndGroupQueriesTest.kt`, `session/LiveSessionTest.kt` (`LiveSessionSettingsTest`), `model/ContractFixturesTest.kt`

**Interfaces:**
- Produces: `ConversationDto.description: String? = null`, `.aiInstructions: String? = null` (en dernier) ; idem `ConversationRecord` ; `Db.VERSION = 3`, étape `oldVersion < 3` dans `Db.migrate(db: SQLiteDatabase, oldVersion: Int)` (existe déjà, `internal`, companion) ; `Requests.updateConversation(title, avatar, description: Change<String> = Change.Unchanged, aiInstructions: Change<String> = Change.Unchanged)` ; `GroupAbout.MAX_DESCRIPTION = 500`, `GroupAbout.MAX_AI_INSTRUCTIONS = 1000`, `GroupAbout.length(text: String): Int` ; `LiveSession.setGroupAbout(conversationId: String, description: String, aiInstructions: String)` ; `FeatureUnavailable.GroupAbout`.

- [ ] **Step 1: Tests (échouent)**

`DbMigrationTest.kt` :

```kotlin
package com.riento.bije.kit.store

import android.database.sqlite.SQLiteDatabase
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class DbMigrationTest {
    /** Version 2 as shipped: conversations without description columns. */
    private val v1Conversations = """CREATE TABLE conversations (id TEXT PRIMARY KEY NOT NULL, kind TEXT NOT NULL, title TEXT, avatarMediaId TEXT,
           lastSeq INTEGER NOT NULL, createdAt INTEGER NOT NULL, quickReactions TEXT, kingUserId TEXT)"""

    @Test
    fun version3AddsGroupAboutColumnsAndDropsTheCursor() {
        val db = SQLiteDatabase.create(null)
        db.execSQL(v1Conversations)
        db.execSQL("CREATE TABLE meta (key TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL)")
        db.execSQL("INSERT INTO meta (key, value) VALUES ('cursor', '123'), ('other', 'kept')")

        Db.migrate(db, 2)

        val columns = db.rawQuery("PRAGMA table_info(conversations)", null).use { c ->
            buildList { while (c.moveToNext()) add(c.getString(c.getColumnIndexOrThrow("name"))) }
        }
        assertTrue(columns.containsAll(listOf("description", "aiInstructions")))
        val keys = db.rawQuery("SELECT key FROM meta", null).use { c -> buildList { while (c.moveToNext()) add(c.getString(0)) } }
        assertEquals(listOf("other"), keys)
    }
}
```

Dans `FolderAndGroupQueriesTest.kt`, à côté de `kingIsStored` :

```kotlin
    @Test
    fun groupAboutIsStored() {
        store.saveConversation(ConversationDto(id = "c", kind = "group", title = "Amis", lastSeq = 1, createdAt = Instant.now(), description = "D", aiInstructions = "I"))
        assertEquals("D", store.conversation("c")?.description)
        assertEquals("I", store.conversation("c")?.aiInstructions)
    }
```

Dans `LiveSessionSettingsTest` (`LiveSessionTest.kt`) :

```kotlin
    @Test
    fun groupAboutIsTrimmedBlankClearsAndAnOldServerIsReported() = runBlocking<Unit> {
        api.conversationHandler = { id, body ->
            Make.conversation(id).copy(description = body["description"]?.jsonPrimitive?.contentOrNull, aiInstructions = body["ai_instructions"]?.jsonPrimitive?.contentOrNull)
        }
        live.setGroupAbout("g", "  Famille \n", " \n ")
        val sent = api.conversationBodies.last().second
        assertEquals(JsonPrimitive("Famille"), sent["description"])
        assertEquals(JsonNull, sent["ai_instructions"])

        api.conversationHandler = null
        try {
            live.setGroupAbout("g", "Famille", "")
            throw AssertionError("expected FeatureUnavailable")
        } catch (e: FeatureUnavailable) {
            assertEquals(FeatureUnavailable.GroupAbout, e)
        }
    }
```

(imports : `kotlinx.serialization.json.JsonNull`, `JsonPrimitive`, `jsonPrimitive`, `contentOrNull` ; vérifier le type de `conversationHandler` dans `FakeApiClient.kt:103-106` et que `conversationBodies` est une liste de paires.)

Dans `ContractFixturesTest.kt`, après `assertEquals(lea, conversation.kingUserId)` :

```kotlin
        assertEquals("Les nouvelles de la famille", conversation.description)
        assertEquals("Réponds avec un emoji à la fin.", conversation.aiInstructions)
```

et dans `requestsEncodeSnakeCase()` :

```kotlin
        assertEquals(parse("""{"description":"D","ai_instructions":null}"""), Requests.updateConversation(description = Change.Set("D"), aiInstructions = Change.Remove))
```

Ajouter un test de `GroupAbout.length` dans `LiveSessionSettingsTest` ou un nouveau `GroupAboutTest.kt` :

```kotlin
    @Test
    fun lengthCountsCodePointsAfterTrimming() {
        assertEquals(2, GroupAbout.length("  é😀 \n"))
        assertEquals(500, GroupAbout.length("é".repeat(500)))
    }
```

Run: `cd android && ./gradlew :kit:testDebugUnitTest`
Expected: FAIL (compilation).

- [ ] **Step 2: Implémenter**

1. `Dtos.kt`, `ConversationDto` : ajouter en dernier
   ```kotlin
       /** What the group is about (admins set it); null when empty or from older servers. */
       val description: String? = null,
       /** Instructions @ia follows in this group; null when empty or from older servers. */
       val aiInstructions: String? = null,
   ```
2. `Records.kt`, `ConversationRecord` : mêmes propriétés (`= null`) ; `values()` : `put("description", description); put("aiInstructions", aiInstructions)` ; `of(dto)` : passer `dto.description, dto.aiInstructions` ; `from(c)` : `c.strOrNull("description"), c.strOrNull("aiInstructions")`.
3. `Db.kt` :
   - dans `SCHEMA`, `CREATE TABLE conversations` se termine par `quickReactions TEXT, kingUserId TEXT, description TEXT, aiInstructions TEXT)` ;
   - `const val VERSION = 3` ;
   - dans `migrate`, après le bloc `if (oldVersion < 2) { … }` (#86) :
   ```kotlin
               if (oldVersion < 3) {
                   // #95. The server already holds texts this app ignored: the next sync must be a snapshot.
                   db.execSQL("ALTER TABLE conversations ADD COLUMN description TEXT")
                   db.execSQL("ALTER TABLE conversations ADD COLUMN aiInstructions TEXT")
                   db.execSQL("DELETE FROM meta WHERE key = ?", arrayOf(MetaKey.CURSOR.key))
               }
   ```
4. `Requests.kt` :
   ```kotlin
       /** `PATCH /conversations/{id}` (group admins): rename, group photo, description and AI instructions. */
       fun updateConversation(
           title: String? = null,
           avatar: Change<String> = Change.Unchanged,
           description: Change<String> = Change.Unchanged,
           aiInstructions: Change<String> = Change.Unchanged,
       ): JsonObject = buildJsonObject {
           title?.let { put("title", it) }
           change("avatar_media_id", avatar) { JsonPrimitive(it) }
           change("description", description) { JsonPrimitive(it) }
           change("ai_instructions", aiInstructions) { JsonPrimitive(it) }
       }
   ```
5. `GroupAbout.kt` :
   ```kotlin
   package com.riento.bije.kit.session

   /** Limits of a group's description and AI instructions (server: `conversations.rs`). */
   object GroupAbout {
       const val MAX_DESCRIPTION = 500
       const val MAX_AI_INSTRUCTIONS = 1000

       /** Characters as the server counts them: code points, after trimming. */
       fun length(text: String): Int = text.trim().let { it.codePointCount(0, it.length) }
   }
   ```
6. `Validation.kt` : `data object GroupAbout : FeatureUnavailable("group about")` (le `else` de `UserFacingError` donne déjà le bon message).
7. `LiveSession.kt`, après `removeGroupPhoto` :
   ```kotlin
       /** Description and AI instructions of a group (admins); blank text clears the field. */
       suspend fun setGroupAbout(conversationId: String, description: String, aiInstructions: String) {
           val d = description.trim().ifEmpty { null }
           val i = aiInstructions.trim().ifEmpty { null }
           fun change(v: String?) = if (v == null) Change.Remove else Change.Set(v)
           val updated = api.updateConversation(conversationId, Requests.updateConversation(description = change(d), aiInstructions = change(i)))
           syncNow()
           // A server that ignores the fields answers without them.
           if (updated.description != d || updated.aiInstructions != i) throw FeatureUnavailable.GroupAbout
       }
   ```
   (importer `com.riento.bije.kit.model.Change`.)

- [ ] **Step 3: Vérifier**

Run: `cd android && ./gradlew :kit:testDebugUnitTest`
Expected: PASS.

- [ ] **Step 4: Commit**

```bash
git add android/kit
git commit -m "feat(android): kit carries group description and AI instructions (#95)"
```

---

### Task 7: Android app : sections dans Infos et dialogue d'édition

**Files:**
- Modify: `android/app/src/main/java/com/riento/bije/ui/details/ConversationDetailsScreen.kt` (sections après l'en-tête, état, dialogue)

**Interfaces:**
- Consumes: `d.conversation.description`, `d.conversation.aiInstructions`, `d.canEditGroup`, `live.setGroupAbout(...)`, `GroupAbout` (tâche 6) ; `SectionHeader`, `SectionFooter`, `NavRow` (`ui/components/Forms.kt`).

- [ ] **Step 1: Sections**

Dans `ConversationDetailsScreen`, état :

```kotlin
    var editingAbout by remember { mutableStateOf(false) }
    var aboutDescription by remember { mutableStateOf("") }
    var aboutInstructions by remember { mutableStateOf("") }
```

Après la colonne d'en-tête (avant `if (d.canEditGroup) { NavRow("Renommer le groupe", …`) :

```kotlin
            if (d.isGroup) {
                SectionHeader("Description")
                AboutText(d.conversation.description, "Aucune description.", "groupInfo.description")
                SectionHeader("Consignes de l'IA")
                AboutText(d.conversation.aiInstructions, "Aucune consigne : @ia garde son comportement par défaut.", "groupInfo.aiInstructions")
                SectionFooter("@ia les lit avant chaque réponse dans ce groupe. Tous les membres les voient.")
                if (d.canEditGroup) NavRow("Modifier la description et les consignes", chevron = false, tag = "groupInfo.editAbout") {
                    aboutDescription = d.conversation.description.orEmpty()
                    aboutInstructions = d.conversation.aiInstructions.orEmpty()
                    editingAbout = true
                }
            }
```

et, dans le même fichier (privé) :

```kotlin
@Composable
private fun AboutText(text: String?, empty: String, tag: String) = Text(
    text ?: empty,
    Modifier.fillMaxWidth().padding(horizontal = Spacing.l, vertical = Spacing.s).testTag(tag),
    color = if (text == null) Bije.palette.secondaryText else MaterialTheme.colorScheme.onSurface,
)
```

- [ ] **Step 2: Dialogue**

À côté du dialogue de renommage :

```kotlin
    if (editingAbout) {
        val tooLong = GroupAbout.length(aboutDescription) > GroupAbout.MAX_DESCRIPTION ||
            GroupAbout.length(aboutInstructions) > GroupAbout.MAX_AI_INSTRUCTIONS
        AlertDialog(
            { editingAbout = false },
            confirmButton = {
                TextButton({
                    editingAbout = false
                    run { live.setGroupAbout(conversationId, aboutDescription, aboutInstructions) }
                }, enabled = !tooLong) { Text("Enregistrer") }
            },
            dismissButton = { TextButton({ editingAbout = false }) { Text("Annuler") } },
            title = { Text("Description et consignes") },
            text = {
                Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(Spacing.s)) {
                    AboutField(aboutDescription, { aboutDescription = it }, "Description", GroupAbout.MAX_DESCRIPTION, minLines = 3)
                    AboutField(aboutInstructions, { aboutInstructions = it }, "Consignes de l'IA", GroupAbout.MAX_AI_INSTRUCTIONS, minLines = 5)
                }
            },
        )
    }
```

```kotlin
@Composable
private fun AboutField(value: String, onChange: (String) -> Unit, label: String, max: Int, minLines: Int) {
    val n = GroupAbout.length(value)
    OutlinedTextField(
        value, onChange, Modifier.fillMaxWidth(), label = { Text(label) }, minLines = minLines, isError = n > max,
        supportingText = { Text("$n/$max", Modifier.fillMaxWidth(), textAlign = TextAlign.End) },
    )
}
```

Importer `com.riento.bije.kit.session.GroupAbout` et ce qui manque (`Column`, `Arrangement` sont probablement déjà importés).

- [ ] **Step 3: Vérifier**

Run: `cd android && ./gradlew :kit:testDebugUnitTest :app:testDebugUnitTest :app:lintDebug`
Expected: PASS, aucune nouvelle alerte lint.

Essai à la main sur l'émulateur (voir la mémoire « Android client » pour sa configuration) : un admin modifie, un membre lit sans bouton.

- [ ] **Step 4: Commit**

```bash
git add android/app
git commit -m "feat(android): show and edit the group description and AI instructions (#95)"
```

---

### Task 8: Docs, PR

**Files:**
- Modify: `docs/fonctionnalites.md` (ligne dans « Conversations », date de mise à jour)
- Modify: `docs/superpowers/specs/2026-09-30-bijsender-design.md:80` (colonnes de `conversations`)
- Modify: `CLAUDE.md` (« État du projet » : une ligne vers spec et plan)

- [ ] **Step 1: Tableau des fonctionnalités**

Après la ligne « Photo de groupe (#27) » (espaces insécables U+00A0 avant `:` `;` `?` `!` comme le reste du fichier) :

```
| Description du groupe et consignes de l'IA (#95) | ✅ | ✅ | ✅ | ✅ | ✅ | web : panneau minimal (description et consignes seulement) |
```

et `Dernière mise à jour : 2026-10-12.` (ou la date du jour).

- [ ] **Step 2: Spec de départ et CLAUDE.md**

`2026-09-30-bijsender-design.md:80` : ajouter `description`, `ai_instructions` (texte facultatif, réglé par un admin, voir `2026-10-12-group-description-ai-instructions-design.md`) à la liste des colonnes.

`CLAUDE.md`, section « État du projet » : `- Description du groupe et consignes de l'IA (#95) : spec docs/superpowers/specs/2026-10-12-group-description-ai-instructions-design.md, plan docs/superpowers/plans/archive/2026-10-12-group-description-ai-instructions.md.`

- [ ] **Step 3: Vérification finale de toutes les commandes**

Relancer toutes les commandes de « Global Constraints » (sauf tests UI Mac). Toutes vertes.

- [ ] **Step 4: Commit, push, PR vers `develop`**

```bash
git add docs CLAUDE.md
git commit -m "docs: group description and AI instructions (#95)"
git push -u origin feat/group-ai-settings
gh pr create --base develop --title "Description du groupe et consignes de l'IA (#95)" --body "…"
```

Corps de PR : une petite phrase ou blague BIJE inventée pour cette fonctionnalité (règle de `CLAUDE.md`), résumé, les quatre clients et le serveur, commandes lancées et résultats, « Closes #95 », puis :

```
🤖 Generated with [Claude Code](https://claude.com/claude-code)
```
