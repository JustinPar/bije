# Cohérence entre les clients : plan d'implémentation

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Poser les règles de cohérence entre clients (consigne pour les agents, tableau fonctionnalités × plateformes) et un contrat d'API partagé, vérifié automatiquement par le serveur et par l'app Apple.

**Architecture:** Les exemples JSON quittent les tests iOS pour un dossier neutre `contract/fixtures/` à la racine. Un test d'intégration du serveur (`server/tests/contract_test.rs`) rejoue de vrais scénarios et compare la *forme* de chaque réponse à son exemple (mêmes clés, mêmes types JSON, `null` accepté partout). `BijeKit` lit ces mêmes fichiers dans ses tests de décodage. Les règles vont dans `CLAUDE.md`, le README et un nouveau `docs/fonctionnalites.md`.

**Tech Stack:** Rust (axum 0.8, sqlx 0.8 / Postgres, serde_json, reqwest, tokio-tungstenite pour les tests), Swift 6.4 en mode de langage 5, XCTest, SwiftPM.

**Spec:** `docs/superpowers/specs/2026-10-03-client-parity-design.md`

## Global Constraints

- Code, identifiants et messages de commit en anglais ; docs en français. Commits `type(scope): subject`, terminés par la ligne `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- Ajouter les fichiers par chemin, jamais `git add -A`.
- Branche `feat/client-parity` (partie de `develop`), PR vers `develop`. Ne jamais pousser sur `main`.
- Pas de tiret cadratin dans les docs. Les nouveaux fichiers en français (`contract/README.md`, `docs/fonctionnalites.md`) suivent les normes typographiques françaises (espace insécable avant `: ; ? !`, guillemets « »), appliquées par le script de l'étape prévue. Les ajouts dans `README.md` et `CLAUDE.md` gardent le style du fichier (espaces simples).
- Serveur : `cd server && cargo test` (Postgres requis : `TEST_DATABASE_URL`, défaut `postgres://localhost/postgres`) et `cargo clippy --all-targets -- -D warnings`.
- App : `cd ios/BijeKit && swift test`.
- Comparaison de forme (spec 5.2) : mêmes clés, mêmes types JSON ; `null` accepté face à tout type ; dans une liste dont les éléments ont une clé `type`, chaque exemple doit correspondre à au moins un élément produit du même type, et chaque type produit doit avoir son exemple.
- Les cas de robustesse (type d'événement inconnu, clé inconnue) restent dans les tests de chaque client, jamais dans `contract/fixtures/`.
- L'API ne change que par ajout (spec 5.3). Ce plan ne modifie aucun code de production du serveur ni de l'app.

## Review Focus

1. **Un exemple ajouté sans scénario serveur** ne serait jamais vérifié. Fixé par la Tâche 4 (`every_fixture_is_checked_against_the_server`).
2. **Un nouveau type d'événement émis par le serveur sans exemple** passerait inaperçu. Fixé par la Tâche 2 (`typed_items_must_be_produced_and_known`) et le scénario des événements de la Tâche 3.
3. **Une clé omise plutôt que `null`** (`received_previous` et `given_previous` absents pour `period=all`) : l'exemple est pris en `week`, et l'app doit lire la forme sans ces clés. Fixé par la Tâche 4 (`testStatsForAllHaveNoPreviousPeriod`), documenté par la Tâche 5.
4. **Un type d'événement inconnu** ne doit toujours pas casser la synchro alors que l'exemple `server.future_thing` quitte le contrat. Fixé par la Tâche 3 (`testUnknownEventTypeIsKeptAsUnknown`, `testUnknownEventIsSkippedAndTheCursorMoves`).
5. **Les tests Swift lancés depuis un autre dossier** (Xcode, autre répertoire courant) doivent trouver `contract/fixtures/`. Fixé par la Tâche 1 (`testFixturesComeFromTheSharedContract`, chemin tiré de `#filePath`).

---

### Task 0 : Prérequis du poste

Ce Mac n'a ni Rust ni PostgreSQL (constaté le 2026-10-04). **Demander l'accord de Jérémy avant d'installer quoi que ce soit.**

- [ ] **Step 1 : Vérifier**

Run: `cargo --version; psql --version; swift --version`
Expected : les trois répondent. Sinon, passer aux étapes 2 et 3 après accord.

- [ ] **Step 2 : Installer Rust et PostgreSQL (après accord)**

```bash
brew install rustup postgresql@16
rustup-init -y --default-toolchain stable --profile minimal --component clippy
source "$HOME/.cargo/env"
brew services start postgresql@16
```

- [ ] **Step 3 : Vérifier que les tests serveur existants passent**

Run: `cd server && cargo test --locked`
Expected : PASS. Un échec ici est antérieur au plan : le signaler, ne pas continuer.

---

### Task 1 : Dossier partagé `contract/`, lu par `BijeKit`

**Files:**
- Move: `ios/BijeKit/Tests/BijeKitTests/Fixtures/*.json` → `contract/fixtures/`
- Create: `contract/README.md`
- Modify: `ios/BijeKit/Package.swift` (retirer `resources: [.copy("Fixtures")]`)
- Modify: `ios/BijeKit/Tests/BijeKitTests/Support/Fixtures.swift`
- Test: `ios/BijeKit/Tests/BijeKitTests/DTODecodingTests.swift`

**Interfaces:**
- Produces : `Fixture.directory: URL` (`<repo>/contract/fixtures`), `Fixture.data(_ name: String) throws -> Data`, `Fixture.decode<T: Decodable>(_: T.Type, _ name: String) throws -> T` (mêmes signatures qu'avant, utilisées par les Tâches 3 et 4).

- [ ] **Step 1 : Écrire le test qui échoue**

Dans `DTODecodingTests.swift`, ajouter :

```swift
    func testFixturesComeFromTheSharedContract() throws {
        XCTAssertEqual(Array(Fixture.directory.pathComponents.suffix(2)), ["contract", "fixtures"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: Fixture.directory.appendingPathComponent("session.json").path))
    }
```

- [ ] **Step 2 : Vérifier l'échec**

Run: `cd ios/BijeKit && swift test --filter DTODecodingTests`
Expected : erreur de compilation, `Fixture` n'a pas de membre `directory`.

- [ ] **Step 3 : Déplacer les exemples et lire le dossier partagé**

```bash
mkdir -p contract/fixtures
git mv ios/BijeKit/Tests/BijeKitTests/Fixtures/*.json contract/fixtures/
```

Dans `ios/BijeKit/Package.swift`, la cible de test devient :

```swift
        .testTarget(
            name: "BijeKitTests",
            dependencies: ["BijeKit"]
        ),
```

Remplacer tout `ios/BijeKit/Tests/BijeKitTests/Support/Fixtures.swift` par :

```swift
import Foundation
import XCTest
@testable import BijeKit

/// JSON examples of the server API, shared by the server and every app: `contract/fixtures/` at the repo root.
/// The server checks it still produces these shapes (`server/tests/contract_test.rs`); here we check we can read them.
enum Fixture {
    /// `<repo>/contract/fixtures`, found from this file's path (`ios/BijeKit/Tests/BijeKitTests/Support/`),
    /// so it works whatever the working directory.
    static let directory: URL = {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<6 { url.deleteLastPathComponent() }
        return url.appendingPathComponent("contract/fixtures", isDirectory: true)
    }()

    static func data(_ name: String) throws -> Data {
        let url = directory.appendingPathComponent("\(name).json")
        guard FileManager.default.fileExists(atPath: url.path) else {
            XCTFail("missing fixture \(url.path)")
            throw CocoaError(.fileNoSuchFile)
        }
        return try Data(contentsOf: url)
    }

    static func decode<T: Decodable>(_ type: T.Type, _ name: String) throws -> T {
        try BijeJSON.decoder().decode(T.self, from: data(name))
    }
}
```

Créer `contract/README.md` :

```markdown
# Contrat d'API

Exemples JSON de ce que le serveur envoie aux apps, partagés par le serveur et par chaque client
(iPhone et Mac aujourd'hui, Android demain). Référence lisible : `docs/superpowers/research/2026-09-30-server-api.md`.

## Qui les vérifie

- Le serveur : `server/tests/contract_test.rs` rejoue de vrais scénarios et compare la forme de chaque réponse
  à son exemple. Mêmes clés, mêmes types JSON, `null` accepté face à n'importe quel type. Dans une liste
  d'événements ou de trames, la comparaison se fait par `type`.
- L'app Apple : les tests de `ios/BijeKit` décodent chaque exemple (`Support/Fixtures.swift`).
- Android, quand il existera : ses tests unitaires liront ce même dossier.

## Règles

- Un exemple par format qu'un client lit : réponse HTTP, événement de `/sync`, trame WebSocket.
- Tout changement d'API met à jour, dans la même PR, le contrat écrit et l'exemple concerné. Le test du serveur
  échoue tant que l'exemple ne correspond plus.
- L'API ne change que par ajout : nouveaux champs facultatifs ou nullables, aucun champ retiré, renommé ou
  changé de type, aucune route retirée.
- Un client ignore les clés, types d'événements et valeurs qu'il ne connaît pas. Ces cas de robustesse
  restent dans les tests de chaque client, pas ici.
```

- [ ] **Step 4 : Vérifier que tout passe**

Run: `cd ios/BijeKit && swift test`
Expected : PASS (tous les tests, y compris `testFixturesComeFromTheSharedContract`).

- [ ] **Step 5 : Commit**

```bash
git add contract/ ios/BijeKit/Package.swift ios/BijeKit/Tests/BijeKitTests/Support/Fixtures.swift ios/BijeKit/Tests/BijeKitTests/DTODecodingTests.swift
git commit -m "test(ios): read API fixtures from the shared contract folder"
```

---

### Task 2 : Comparateur de forme côté serveur

**Files:**
- Create: `server/tests/contract/mod.rs`
- Create: `server/tests/contract_test.rs`

**Interfaces:**
- Produces (dans `server/tests/contract/mod.rs`) :
  - `pub fn fixtures_dir() -> std::path::PathBuf`
  - `pub fn fixture(name: &str) -> serde_json::Value`
  - `pub fn shape_mismatches(expected: &Value, actual: &Value) -> Vec<String>` (lignes triées, sans doublon, vide si les formes correspondent)
  - `pub fn assert_matches_fixture(name: &str, actual: &Value)`

- [ ] **Step 1 : Écrire les tests qui échouent**

Créer `server/tests/contract_test.rs` :

```rust
//! The API contract shared with the apps (`contract/fixtures/`, see `contract/README.md`).

mod common;
mod contract;

use contract::shape_mismatches;
use serde_json::json;

fn lines(items: &[&str]) -> Vec<String> {
    items.iter().map(|s| s.to_string()).collect()
}

#[test]
fn same_shape_with_other_values_matches() {
    let expected = json!({"id": "a", "seq": 1, "ok": true, "tags": ["x"]});
    let actual = json!({"id": "b", "seq": 2.5, "ok": false, "tags": ["y", "z"]});
    assert!(shape_mismatches(&expected, &actual).is_empty());
}

#[test]
fn a_missing_or_extra_key_is_reported() {
    let problems = shape_mismatches(&json!({"id": "a", "title": "x"}), &json!({"id": "a", "name": "x"}));
    assert_eq!(problems, lines(&[
        "$.name: sent by the server, missing from the fixture",
        "$.title: in the fixture, not sent by the server",
    ]));
}

#[test]
fn a_changed_type_is_reported_and_null_matches_anything() {
    assert_eq!(shape_mismatches(&json!({"seq": 1}), &json!({"seq": "1"})),
               lines(&["$.seq: number in the fixture, string from the server"]));
    assert!(shape_mismatches(&json!({"a": null, "b": "x"}), &json!({"a": 3, "b": null})).is_empty());
}

#[test]
fn nested_lists_are_compared_item_by_item() {
    let expected = json!({"users": [{"id": "a", "kind": "bot"}]});
    let actual = json!({"users": [{"id": "a", "kind": "bot"}, {"id": "b"}]});
    assert_eq!(shape_mismatches(&expected, &actual), lines(&["$.users[].kind: in the fixture, not sent by the server"]));
}

#[test]
fn typed_items_match_any_item_of_the_same_type() {
    let expected = json!([
        {"type": "conversation.updated", "payload": {"conversation": {}}},
        {"type": "conversation.updated", "payload": {"conversation": {}, "members": []}},
    ]);
    let actual = json!([
        {"type": "conversation.updated", "payload": {"conversation": {}, "members": []}},
        {"type": "conversation.updated", "payload": {"conversation": {}}},
    ]);
    assert!(shape_mismatches(&expected, &actual).is_empty());
}

#[test]
fn typed_items_must_be_produced_and_known() {
    let problems = shape_mismatches(&json!([{"type": "poke"}, {"type": "pong"}]), &json!([{"type": "poke"}, {"type": "hello"}]));
    assert_eq!(problems, lines(&[
        "$[type=hello]: sent by the server, missing from the fixture",
        "$[type=pong]: in the fixture, not produced by the test scenario",
    ]));
}
```

Créer un `server/tests/contract/mod.rs` minimal pour que le fichier compile et que les tests échouent :

```rust
use serde_json::Value;

pub fn shape_mismatches(_expected: &Value, _actual: &Value) -> Vec<String> {
    vec!["not implemented".into()]
}
```

- [ ] **Step 2 : Vérifier l'échec**

Run: `cd server && cargo test --test contract_test`
Expected : FAIL, les 6 tests échouent (`not implemented`).

- [ ] **Step 3 : Écrire le comparateur**

Remplacer tout `server/tests/contract/mod.rs` par :

```rust
//! The API contract shared with the apps: `contract/fixtures/*.json` at the repo root.
//! A fixture is an example of a JSON the apps read. These helpers check that a real server answer has the
//! same shape: same keys, same JSON types. Values are not compared.
#![allow(dead_code)]

use std::path::PathBuf;

use serde_json::Value;

pub fn fixtures_dir() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../contract/fixtures")
}

pub fn fixture(name: &str) -> Value {
    let path = fixtures_dir().join(format!("{name}.json"));
    let text = std::fs::read_to_string(&path).unwrap_or_else(|e| panic!("read {}: {e}", path.display()));
    serde_json::from_str(&text).unwrap_or_else(|e| panic!("parse {}: {e}", path.display()))
}

/// Panics with every difference when `actual` (a server answer) no longer has the shape of the fixture.
pub fn assert_matches_fixture(name: &str, actual: &Value) {
    let problems = shape_mismatches(&fixture(name), actual);
    assert!(
        problems.is_empty(),
        "contract/fixtures/{name}.json no longer matches the server:\n  {}\nserver answer: {actual:#}",
        problems.join("\n  ")
    );
}

/// Differences between the shape of `expected` (a fixture) and `actual` (what the server sent), one readable
/// line each, sorted. Empty when the shapes match.
///
/// - `null` on either side matches anything (nullable fields);
/// - objects must have exactly the same keys;
/// - numbers match numbers (integer or not), strings strings, booleans booleans;
/// - in an array whose expected items all have a `"type"` key (events, WebSocket frames), each expected item
///   must match at least one actual item of the same type, and each actual type must have an expected item;
/// - in any other array, each expected item must match each actual item; an empty side proves nothing.
pub fn shape_mismatches(expected: &Value, actual: &Value) -> Vec<String> {
    let mut out = Vec::new();
    compare("$", expected, actual, &mut out);
    out.sort();
    out.dedup();
    out
}

fn kind(v: &Value) -> &'static str {
    match v {
        Value::Null => "null",
        Value::Bool(_) => "boolean",
        Value::Number(_) => "number",
        Value::String(_) => "string",
        Value::Array(_) => "array",
        Value::Object(_) => "object",
    }
}

fn compare(path: &str, expected: &Value, actual: &Value, out: &mut Vec<String>) {
    match (expected, actual) {
        (Value::Null, _) | (_, Value::Null) => {}
        (Value::Object(e), Value::Object(a)) => {
            for key in e.keys().filter(|k| !a.contains_key(*k)) {
                out.push(format!("{path}.{key}: in the fixture, not sent by the server"));
            }
            for key in a.keys().filter(|k| !e.contains_key(*k)) {
                out.push(format!("{path}.{key}: sent by the server, missing from the fixture"));
            }
            for (key, value) in e {
                if let Some(other) = a.get(key) {
                    compare(&format!("{path}.{key}"), value, other, out);
                }
            }
        }
        (Value::Array(e), Value::Array(a)) => compare_arrays(path, e, a, out),
        _ if kind(expected) == kind(actual) => {}
        _ => out.push(format!("{path}: {} in the fixture, {} from the server", kind(expected), kind(actual))),
    }
}

fn item_type(v: &Value) -> Option<&str> {
    v.get("type").and_then(Value::as_str)
}

fn compare_arrays(path: &str, expected: &[Value], actual: &[Value], out: &mut Vec<String>) {
    if expected.is_empty() || actual.is_empty() {
        return;
    }
    if expected.iter().all(|v| item_type(v).is_some()) {
        for ty in actual.iter().filter_map(item_type) {
            if !expected.iter().any(|v| item_type(v) == Some(ty)) {
                out.push(format!("{path}[type={ty}]: sent by the server, missing from the fixture"));
            }
        }
        for item in expected {
            let ty = item_type(item).unwrap_or_default();
            let item_path = format!("{path}[type={ty}]");
            let attempts: Vec<Vec<String>> = actual
                .iter()
                .filter(|v| item_type(v) == Some(ty))
                .map(|candidate| {
                    let mut found = Vec::new();
                    compare(&item_path, item, candidate, &mut found);
                    found
                })
                .collect();
            match attempts.iter().min_by_key(|found| found.len()) {
                None => out.push(format!("{item_path}: in the fixture, not produced by the test scenario")),
                Some(best) => out.extend(best.iter().cloned()),
            }
        }
        return;
    }
    let item_path = format!("{path}[]");
    for item in expected {
        for other in actual {
            compare(&item_path, item, other, out);
        }
    }
}
```

- [ ] **Step 4 : Vérifier que les tests passent**

Run: `cd server && cargo test --test contract_test && cargo clippy --all-targets -- -D warnings`
Expected : PASS (6 tests), clippy sans avertissement.

- [ ] **Step 5 : Commit**

```bash
git add server/tests/contract/mod.rs server/tests/contract_test.rs
git commit -m "test(server): shape comparison against the shared API fixtures"
```

---

### Task 3 : Les 7 exemples existants, remis à jour et vérifiés

**Files:**
- Modify: `contract/fixtures/session.json`, `contract/fixtures/sync_snapshot.json`, `contract/fixtures/sync_events.json`
- Modify: `server/tests/contract_test.rs` (scénarios)
- Modify: `ios/BijeKit/Tests/BijeKitTests/DTODecodingTests.swift`, `ios/BijeKit/Tests/BijeKitTests/StoreEventsTests.swift`

**Interfaces:**
- Consumes : `contract::assert_matches_fixture`, `common::{TestApp, Session, BOT_ID}`.
- Produces (dans `contract_test.rs`, réutilisés par la Tâche 4) : `struct World { app: TestApp, lea: Session, tom: Session, group: Uuid }`, `async fn world() -> World`, `async fn json_of(resp: reqwest::Response, status: u16) -> Value`, `async fn react(app: &TestApp, s: &Session, message: &Value, emoji: &str)`, `const LEA_STYLE` et `const COVERED: &[&str]`.

- [ ] **Step 1 : Écrire les scénarios serveur (ils échouent sur les exemples actuels)**

En tête de `server/tests/contract_test.rs`, remplacer les deux lignes `use` de la Tâche 2 par :

```rust
use common::{Session, TestApp, BOT_ID};
use contract::{assert_matches_fixture, shape_mismatches};
use serde_json::{json, Value};
use uuid::Uuid;
```

Puis ajouter à la fin du fichier :

```rust
/// Léa, Tom and their group « Famille » (with the bot), Léa admin.
struct World {
    app: TestApp,
    lea: Session,
    tom: Session,
    group: Uuid,
}

async fn world() -> World {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    let bot: Uuid = BOT_ID.parse().unwrap();
    let group = app.create_group(&lea, "Famille", &[tom.user_id, bot]).await;
    World { app, lea, tom, group }
}

async fn json_of(resp: reqwest::Response, status: u16) -> Value {
    assert_eq!(resp.status().as_u16(), status, "unexpected status for {}", resp.url());
    resp.json().await.unwrap()
}

async fn react(app: &TestApp, s: &Session, message: &Value, emoji: &str) {
    let id = message["id"].as_str().unwrap();
    let resp = app.auth_put(s, &format!("/messages/{id}/reactions/{emoji}")).send().await.unwrap();
    assert_eq!(resp.status(), 204, "react {emoji}");
}

fn png(width: u32, height: u32) -> Vec<u8> {
    let img = image::DynamicImage::ImageRgb8(image::RgbImage::from_pixel(width, height, image::Rgb([200, 120, 40])));
    let mut out = Vec::new();
    img.write_to(&mut std::io::Cursor::new(&mut out), image::ImageFormat::Png).unwrap();
    out
}

/// A message style, so that the style fields of `UserDto` are not null and their types get checked.
const LEA_STYLE: &str = r##"{"bubble_color": "#1E3A5F", "text_color": "#FFFFFF", "font": "rounded"}"##;

#[tokio::test]
async fn auth_media_summary_and_errors_match_the_contract() {
    let w = world().await;
    let app = &w.app;
    let code = app.create_invite(1).await;
    let session = app.post("/auth/register")
        .json(&json!({"invite_code": code, "display_name": "Max", "password": "correct horse", "device_name": "iPhone de Max"}))
        .send().await.unwrap();
    assert_matches_fixture("session", &json_of(session, 201).await);

    assert_matches_fixture("devices", &json_of(app.auth_get(&w.lea, "/devices").send().await.unwrap(), 200).await);

    let part = reqwest::multipart::Part::bytes(png(64, 48)).file_name("photo.png").mime_str("image/png").unwrap();
    let upload = app.auth_post(&w.lea, "/media").multipart(reqwest::multipart::Form::new().part("file", part)).send().await.unwrap();
    assert_matches_fixture("upload", &json_of(upload, 201).await);

    app.send_text(&w.tom, w.group, "Qui vient samedi ?").await;
    let summary = app.auth_post(&w.lea, &format!("/conversations/{}/ai/summary", w.group)).send().await.unwrap();
    assert_matches_fixture("summary", &json_of(summary, 200).await);

    let error = app.auth_get(&w.lea, "/sync?since=999999").send().await.unwrap();
    assert_matches_fixture("error", &json_of(error, 409).await);
}

#[tokio::test]
async fn sync_snapshot_and_every_event_type_match_the_contract() {
    let w = world().await;
    let app = &w.app;
    let group = w.group;
    let since = app.cursor(&w.lea).await;

    // user.updated, with the style fields set
    let style: Value = serde_json::from_str(LEA_STYLE).unwrap();
    json_of(app.auth_patch(&w.lea, "/users/me").json(&json!({"message_style": style})).send().await.unwrap(), 200).await;
    // conversation.updated (plain form), with a group quick-reaction list
    let patch = json!({"title": "Famille Martin", "quick_reactions": ["👍", "🎉"]});
    json_of(app.auth_patch(&w.lea, &format!("/conversations/{group}")).json(&patch).send().await.unwrap(), 200).await;
    // message.new and read.updated (the author's own read position moves)
    let first = app.send_text(&w.lea, group, "Qui vient samedi ?").await;
    let reply = json!({"client_id": Uuid::new_v4(), "kind": "text", "body": "Moi !", "reply_to_id": first["id"]});
    json_of(app.auth_post(&w.tom, &format!("/conversations/{group}/messages")).json(&reply).send().await.unwrap(), 201).await;
    // message.updated
    let id = first["id"].as_str().unwrap();
    json_of(app.auth_patch(&w.lea, &format!("/messages/{id}")).json(&json!({"body": "Qui vient dimanche ?"})).send().await.unwrap(), 200).await;
    // reaction.set, reaction.unset (and the crown moves to Léa: another conversation.updated)
    react(app, &w.tom, &first, "👍").await;
    react(app, &w.tom, &first, "🎉").await;
    assert_eq!(app.auth_delete(&w.tom, &format!("/messages/{id}/reactions/🎉")).send().await.unwrap().status(), 204);
    // member.added, the add-member bundle (conversation.updated) and the system line « Max a rejoint »
    let max = app.register("Max").await;
    let add = app.auth_post(&w.lea, &format!("/conversations/{group}/members")).json(&json!({"user_id": max.user_id})).send().await.unwrap();
    assert_eq!(add.status(), 204);
    // member.updated
    let mute = app.auth_put(&w.lea, &format!("/conversations/{group}/mute")).json(&json!({"muted_until": "2030-01-01T00:00:00Z"})).send().await.unwrap();
    assert_eq!(mute.status(), 204);
    // member.removed
    assert_eq!(app.auth_delete(&w.lea, &format!("/conversations/{group}/members/{}", max.user_id)).send().await.unwrap().status(), 204);
    // folders.changed and quick_reactions.changed (private events)
    json_of(app.auth_post(&w.lea, "/folders").json(&json!({"name": "Famille"})).send().await.unwrap(), 201).await;
    assert_eq!(app.auth_put(&w.lea, "/quick-reactions").json(&json!({"emojis": ["❤️"]})).send().await.unwrap().status(), 204);

    assert_matches_fixture("sync_events", &app.sync_from(&w.lea, since).await);
    assert_matches_fixture("sync_snapshot", &app.sync_from(&w.lea, 0).await);
}

/// Every fixture checked by a scenario of this file. A new file in `contract/fixtures/` without one fails
/// `every_fixture_is_checked_against_the_server`.
const COVERED: &[&str] = &["devices", "error", "session", "summary", "sync_events", "sync_snapshot", "upload"];

#[test]
fn every_fixture_is_checked_against_the_server() {
    let mut names: Vec<String> = std::fs::read_dir(contract::fixtures_dir())
        .unwrap()
        .map(|entry| entry.unwrap().path())
        .filter(|path| path.extension().is_some_and(|ext| ext == "json"))
        .map(|path| path.file_stem().unwrap().to_string_lossy().into_owned())
        .collect();
    names.sort();
    let mut covered: Vec<String> = COVERED.iter().map(|s| s.to_string()).collect();
    covered.sort();
    assert_eq!(names, covered, "contract/fixtures and COVERED differ");
}
```

- [ ] **Step 2 : Vérifier l'échec**

Run: `cd server && cargo test --test contract_test`
Expected : FAIL sur `auth_media_summary_and_errors_match_the_contract` (`$.user.bubble_color: sent by the server, missing from the fixture`, idem `font`, `text_color`) et sur `sync_snapshot_and_every_event_type_match_the_contract` (style, `quick_reactions`, `king_user_id`, `[type=folders.changed]` et `[type=quick_reactions.changed]` manquants, `[type=server.future_thing]` non produit).

- [ ] **Step 3 : Remettre les exemples à jour**

Remplacer tout `contract/fixtures/session.json` par :

```json
{"token":"4f9c2a7d0b6e1f3a8c5d9e2b7a4f1c6d3e8b5a2f9c6d3e0b7a4f1c8d5e2b9a6f","user":{"id":"8a1f7c2e-3b4d-4e5f-9a6b-7c8d9e0f1a2b","display_name":"Léa","avatar_media_id":null,"kind":"human","bubble_color":null,"text_color":null,"font":null},"device_id":"0c9e8d7f-6a5b-4c3d-8e2f-1a0b9c8d7e6f"}
```

Remplacer tout `contract/fixtures/sync_snapshot.json` par :

```json
{
  "events": [],
  "snapshot": {
    "users": [
      {"id":"00000000-0000-4000-8000-000000000001","display_name":"ia","avatar_media_id":null,"kind":"bot","bubble_color":null,"text_color":null,"font":null},
      {"id":"8a1f7c2e-3b4d-4e5f-9a6b-7c8d9e0f1a2b","display_name":"Léa","avatar_media_id":null,"kind":"human","bubble_color":"#1E3A5F","text_color":"#FFFFFF","font":"rounded"},
      {"id":"9b2a8d3f-4c5e-4f6a-8b7c-8d9e0f1a2b3c","display_name":"Tom","avatar_media_id":"6f5e4d3c-2b1a-4f0e-9d8c-7b6a5f4e3d2c","kind":"human","bubble_color":null,"text_color":null,"font":null}
    ],
    "conversations": [
      {"id":"c0000000-0000-4000-8000-00000000000a","kind":"group","title":"Famille","avatar_media_id":null,"last_seq":2,"created_at":"2026-09-28T10:00:00.000001Z","quick_reactions":["👍","🎉"],"king_user_id":"9b2a8d3f-4c5e-4f6a-8b7c-8d9e0f1a2b3c"},
      {"id":"c0000000-0000-4000-8000-00000000000b","kind":"direct","title":null,"avatar_media_id":null,"last_seq":1,"created_at":"2026-09-29T10:00:00Z","quick_reactions":null,"king_user_id":null}
    ],
    "members": [
      {"conversation_id":"c0000000-0000-4000-8000-00000000000a","user_id":"8a1f7c2e-3b4d-4e5f-9a6b-7c8d9e0f1a2b","role":"admin","joined_at":"2026-09-28T10:00:00.000001Z","last_read_seq":1,"muted_until":null},
      {"conversation_id":"c0000000-0000-4000-8000-00000000000a","user_id":"9b2a8d3f-4c5e-4f6a-8b7c-8d9e0f1a2b3c","role":"member","joined_at":"2026-09-28T10:00:00.000001Z","last_read_seq":2,"muted_until":"2026-10-01T10:00:00Z"},
      {"conversation_id":"c0000000-0000-4000-8000-00000000000a","user_id":"00000000-0000-4000-8000-000000000001","role":"member","joined_at":"2026-09-28T10:00:00.000001Z","last_read_seq":0,"muted_until":null},
      {"conversation_id":"c0000000-0000-4000-8000-00000000000b","user_id":"8a1f7c2e-3b4d-4e5f-9a6b-7c8d9e0f1a2b","role":"member","joined_at":"2026-09-29T10:00:00Z","last_read_seq":1,"muted_until":null},
      {"conversation_id":"c0000000-0000-4000-8000-00000000000b","user_id":"9b2a8d3f-4c5e-4f6a-8b7c-8d9e0f1a2b3c","role":"member","joined_at":"2026-09-29T10:00:00Z","last_read_seq":0,"muted_until":null}
    ],
    "messages": [
      {"id":"a0000000-0000-4000-8000-000000000001","conversation_id":"c0000000-0000-4000-8000-00000000000a","seq":1,"author_id":"8a1f7c2e-3b4d-4e5f-9a6b-7c8d9e0f1a2b","kind":"text","body":"Qui vient samedi ?","media_id":null,"reply_to_id":null,"client_id":"3f2e1d0c-9b8a-4765-8432-10fedcba9876","created_at":"2026-09-28T10:01:00.123Z","edited_at":null,"deleted_at":null},
      {"id":"a0000000-0000-4000-8000-000000000002","conversation_id":"c0000000-0000-4000-8000-00000000000a","seq":2,"author_id":"9b2a8d3f-4c5e-4f6a-8b7c-8d9e0f1a2b3c","kind":"image","body":"","media_id":"7a6b5c4d-3e2f-4a1b-9c8d-7e6f5a4b3c2d","reply_to_id":"a0000000-0000-4000-8000-000000000001","client_id":"4a3b2c1d-0e9f-4876-9543-210fedcba987","created_at":"2026-09-28T10:02:00Z","edited_at":"2026-09-28T10:03:00.5Z","deleted_at":null},
      {"id":"a0000000-0000-4000-8000-000000000003","conversation_id":"c0000000-0000-4000-8000-00000000000b","seq":1,"author_id":"9b2a8d3f-4c5e-4f6a-8b7c-8d9e0f1a2b3c","kind":"text","body":"","media_id":null,"reply_to_id":null,"client_id":null,"created_at":"2026-09-29T10:05:00Z","edited_at":null,"deleted_at":"2026-09-29T10:06:00Z"}
    ],
    "reactions": [
      {"message_id":"a0000000-0000-4000-8000-000000000001","user_id":"9b2a8d3f-4c5e-4f6a-8b7c-8d9e0f1a2b3c","emoji":"👍","created_at":"2026-09-28T10:04:00Z"}
    ]
  },
  "cursor": 57,
  "has_more": false
}
```

Remplacer tout `contract/fixtures/sync_events.json` par :

```json
{
  "events": [
    {"id":101,"conversation_id":"c0000000-0000-4000-8000-00000000000a","type":"message.new","payload":{"message":{"id":"a0000000-0000-4000-8000-000000000004","conversation_id":"c0000000-0000-4000-8000-00000000000a","seq":3,"author_id":"9b2a8d3f-4c5e-4f6a-8b7c-8d9e0f1a2b3c","kind":"text","body":"Moi !","media_id":null,"reply_to_id":null,"client_id":"5b4c3d2e-1f0a-4987-a654-3210fedcba98","created_at":"2026-09-30T14:03:22.123456Z","edited_at":null,"deleted_at":null}},"created_at":"2026-09-30T14:03:22.123456Z"},
    {"id":102,"conversation_id":"c0000000-0000-4000-8000-00000000000a","type":"message.updated","payload":{"message":{"id":"a0000000-0000-4000-8000-000000000001","conversation_id":"c0000000-0000-4000-8000-00000000000a","seq":1,"author_id":"8a1f7c2e-3b4d-4e5f-9a6b-7c8d9e0f1a2b","kind":"text","body":"","media_id":null,"reply_to_id":null,"client_id":"3f2e1d0c-9b8a-4765-8432-10fedcba9876","created_at":"2026-09-28T10:01:00.123Z","edited_at":null,"deleted_at":"2026-09-30T14:04:00Z"}},"created_at":"2026-09-30T14:04:00Z"},
    {"id":103,"conversation_id":"c0000000-0000-4000-8000-00000000000a","type":"reaction.set","payload":{"conversation_id":"c0000000-0000-4000-8000-00000000000a","message_id":"a0000000-0000-4000-8000-000000000002","user_id":"8a1f7c2e-3b4d-4e5f-9a6b-7c8d9e0f1a2b","emoji":"👨‍👩‍👧"},"created_at":"2026-09-30T14:05:00Z"},
    {"id":104,"conversation_id":"c0000000-0000-4000-8000-00000000000a","type":"reaction.unset","payload":{"conversation_id":"c0000000-0000-4000-8000-00000000000a","message_id":"a0000000-0000-4000-8000-000000000001","user_id":"9b2a8d3f-4c5e-4f6a-8b7c-8d9e0f1a2b3c","emoji":"👍"},"created_at":"2026-09-30T14:05:01Z"},
    {"id":105,"conversation_id":"c0000000-0000-4000-8000-00000000000a","type":"read.updated","payload":{"conversation_id":"c0000000-0000-4000-8000-00000000000a","user_id":"8a1f7c2e-3b4d-4e5f-9a6b-7c8d9e0f1a2b","seq":3},"created_at":"2026-09-30T14:05:02Z"},
    {"id":106,"conversation_id":"c0000000-0000-4000-8000-00000000000c","type":"conversation.updated","payload":{"conversation":{"id":"c0000000-0000-4000-8000-00000000000c","kind":"group","title":"Voisins","avatar_media_id":null,"last_seq":0,"created_at":"2026-09-30T14:06:00Z","quick_reactions":null,"king_user_id":null}},"created_at":"2026-09-30T14:06:00Z"},
    {"id":107,"conversation_id":"c0000000-0000-4000-8000-00000000000c","type":"member.added","payload":{"conversation_id":"c0000000-0000-4000-8000-00000000000c","member":{"conversation_id":"c0000000-0000-4000-8000-00000000000c","user_id":"8a1f7c2e-3b4d-4e5f-9a6b-7c8d9e0f1a2b","role":"member","joined_at":"2026-09-30T14:06:00Z","last_read_seq":0,"muted_until":null},"user":{"id":"8a1f7c2e-3b4d-4e5f-9a6b-7c8d9e0f1a2b","display_name":"Léa","avatar_media_id":null,"kind":"human","bubble_color":null,"text_color":null,"font":null}},"created_at":"2026-09-30T14:06:00Z"},
    {"id":108,"conversation_id":"c0000000-0000-4000-8000-00000000000c","type":"conversation.updated","payload":{"conversation":{"id":"c0000000-0000-4000-8000-00000000000c","kind":"group","title":"Voisins","avatar_media_id":null,"last_seq":0,"created_at":"2026-09-30T14:06:00Z","quick_reactions":null,"king_user_id":null},"members":[{"conversation_id":"c0000000-0000-4000-8000-00000000000c","user_id":"8a1f7c2e-3b4d-4e5f-9a6b-7c8d9e0f1a2b","role":"member","joined_at":"2026-09-30T14:06:00Z","last_read_seq":0,"muted_until":null}],"messages":[],"reactions":[]},"created_at":"2026-09-30T14:06:00Z"},
    {"id":109,"conversation_id":"c0000000-0000-4000-8000-00000000000a","type":"member.updated","payload":{"conversation_id":"c0000000-0000-4000-8000-00000000000a","member":{"conversation_id":"c0000000-0000-4000-8000-00000000000a","user_id":"9b2a8d3f-4c5e-4f6a-8b7c-8d9e0f1a2b3c","role":"admin","joined_at":"2026-09-28T10:00:00.000001Z","last_read_seq":2,"muted_until":null}},"created_at":"2026-09-30T14:07:00Z"},
    {"id":110,"conversation_id":"c0000000-0000-4000-8000-00000000000a","type":"member.removed","payload":{"conversation_id":"c0000000-0000-4000-8000-00000000000a","user_id":"9b2a8d3f-4c5e-4f6a-8b7c-8d9e0f1a2b3c"},"created_at":"2026-09-30T14:08:00Z"},
    {"id":111,"conversation_id":null,"type":"user.updated","payload":{"user":{"id":"9b2a8d3f-4c5e-4f6a-8b7c-8d9e0f1a2b3c","display_name":"Thomas","avatar_media_id":null,"kind":"human","bubble_color":null,"text_color":null,"font":null}},"created_at":"2026-09-30T14:09:00Z"},
    {"id":112,"conversation_id":null,"type":"folders.changed","payload":{},"created_at":"2026-09-30T14:10:00Z"},
    {"id":113,"conversation_id":null,"type":"quick_reactions.changed","payload":{},"created_at":"2026-09-30T14:11:00Z"}
  ],
  "snapshot": null,
  "cursor": 113,
  "has_more": true
}
```

- [ ] **Step 4 : Vérifier que le serveur passe**

Run: `cd server && cargo test --test contract_test`
Expected : PASS (9 tests). Si un écart reste, l'exemple est faux ou le serveur a changé : corriger l'exemple d'après `docs/superpowers/research/2026-09-30-server-api.md` et le code, jamais le serveur.

- [ ] **Step 5 : Adapter les tests Swift (ils échouent sur le nouveau `sync_events`)**

Run: `cd ios/BijeKit && swift test --filter "DTODecodingTests|StoreEventsTests"`
Expected : FAIL dans `testEveryEventType` (liste des types, curseur 112) et `testFixtureBatchAppliesInOneGo` (curseur 112).

Dans `DTODecodingTests.testEveryEventType`, remplacer `XCTAssertEqual(response.cursor, 112)` par `XCTAssertEqual(response.cursor, 113)`, la liste des types par :

```swift
        XCTAssertEqual(response.events.map(\.type), [
            "message.new", "message.updated", "reaction.set", "reaction.unset", "read.updated",
            "conversation.updated", "member.added", "conversation.updated", "member.updated",
            "member.removed", "user.updated", "folders.changed", "quick_reactions.changed",
        ])
```

et la dernière ligne (`XCTAssertEqual(response.events[11].payload, .unknown("server.future_thing"))`) par :

```swift
        XCTAssertEqual(response.events[11].payload, .foldersChanged)
        XCTAssertEqual(response.events[12].payload, .quickReactionsChanged)
```

Ajouter dans `DTODecodingTests` (le cas de robustesse quitte le contrat et vit ici) :

```swift
    func testUnknownEventTypeIsKeptAsUnknown() throws {
        let json = #"""
        {"events":[{"id":7,"conversation_id":null,"type":"server.future_thing","payload":{"anything":true},
        "created_at":"2026-09-30T14:10:00Z"}],"snapshot":null,"cursor":7,"has_more":false}
        """#
        let response = try BijeJSON.decoder().decode(SyncResponse.self, from: Data(json.utf8))
        XCTAssertEqual(response.events.first?.payload, .unknown("server.future_thing"))
    }
```

Dans `StoreEventsTests.testFixtureBatchAppliesInOneGo`, remplacer `XCTAssertEqual(try store.cursor(), 112)` par `XCTAssertEqual(try store.cursor(), 113)`, et ajouter dans `StoreEventsTests` :

```swift
    func testUnknownEventIsSkippedAndTheCursorMoves() throws {
        XCTAssertEqual(try apply([Make.event(11, .unknown("server.future_thing"), conversation: nil)]), .applied)
        XCTAssertEqual(try store.cursor(), 99)
    }
```

Vérifier dans le snapshot que le style et la couronne sont lus, en ajoutant à la fin de `DTODecodingTests.testSnapshot` :

```swift
        XCTAssertEqual(snapshot.users[1].font, "rounded")
        XCTAssertEqual(snapshot.conversations[0].quickReactions, ["👍", "🎉"])
        XCTAssertEqual(snapshot.conversations[0].kingUserId, "9b2a8d3f-4c5e-4f6a-8b7c-8d9e0f1a2b3c")
        XCTAssertNil(snapshot.conversations[1].kingUserId)
```

- [ ] **Step 6 : Vérifier que tout passe**

Run: `cd ios/BijeKit && swift test`
Expected : PASS.
Run: `cd server && cargo test && cargo clippy --all-targets -- -D warnings`
Expected : PASS.

- [ ] **Step 7 : Commit**

```bash
git add contract/fixtures/session.json contract/fixtures/sync_snapshot.json contract/fixtures/sync_events.json server/tests/contract_test.rs ios/BijeKit/Tests/BijeKitTests/DTODecodingTests.swift ios/BijeKit/Tests/BijeKitTests/StoreEventsTests.swift
git commit -m "test: pin sync, auth, media and summary answers to the shared fixtures"
```

---

### Task 4 : Les 12 nouveaux exemples

**Files:**
- Create: `contract/fixtures/users.json`, `user.json`, `conversation_with_members.json`, `conversation.json`, `message.json`, `read.json`, `folders.json`, `folder.json`, `quick_reactions.json`, `leaderboard.json`, `my_stats.json`, `ws_frames.json`
- Modify: `server/tests/contract_test.rs`
- Create: `ios/BijeKit/Tests/BijeKitTests/ContractFixturesTests.swift`

**Interfaces:**
- Consumes : `World`, `world()`, `json_of`, `react`, `LEA_STYLE`, `COVERED` (Tâche 3) ; `bijsender::stats::recompute_king(&AppState, Uuid) -> AppResult<()>`.
- Côté Swift : `UsersResponse`, `UserDTO`, `ConversationWithMembers`, `ConversationDTO`, `MessageDTO`, `ReadResponse`, `FoldersResponse`, `FolderDTO`, `QuickReactionsResponse`, `LeaderboardResponse`, `MyStatsResponse` (`ios/BijeKit/Sources/BijeKit/Models/DTOs.swift`), `ServerFrame.decode(_:) -> SocketEvent?` (`Network/SocketClient.swift`).

- [ ] **Step 1 : Écrire les scénarios serveur et étendre `COVERED`**

Remplacer `COVERED` par :

```rust
const COVERED: &[&str] = &[
    "conversation", "conversation_with_members", "devices", "error", "folder", "folders", "leaderboard", "message",
    "my_stats", "quick_reactions", "read", "session", "summary", "sync_events", "sync_snapshot", "upload", "user",
    "users", "ws_frames",
];
```

Ajouter :

```rust
#[tokio::test]
async fn profile_conversation_and_message_answers_match_the_contract() {
    let w = world().await;
    let app = &w.app;
    let group = w.group;
    assert_matches_fixture("users", &json_of(app.auth_get(&w.lea, "/users").send().await.unwrap(), 200).await);

    let style: Value = serde_json::from_str(LEA_STYLE).unwrap();
    let me = app.auth_patch(&w.lea, "/users/me").json(&json!({"message_style": style})).send().await.unwrap();
    assert_matches_fixture("user", &json_of(me, 200).await);

    let max = app.register("Max").await;
    let create = json!({"kind": "group", "title": "Voisins", "member_ids": [max.user_id]});
    let created = app.auth_post(&w.lea, "/conversations").json(&create).send().await.unwrap();
    assert_matches_fixture("conversation_with_members", &json_of(created, 201).await);

    let first = app.send_text(&w.lea, group, "Qui vient samedi ?").await;
    assert_matches_fixture("message", &first);
    react(app, &w.tom, &first, "👍").await;
    bijsender::stats::recompute_king(&app.state, group).await.unwrap(); // king_user_id set, so its type is checked
    let patch = json!({"quick_reactions": ["👍", "🎉"]});
    let patched = app.auth_patch(&w.lea, &format!("/conversations/{group}")).json(&patch).send().await.unwrap();
    let patched = json_of(patched, 200).await;
    assert_eq!(patched["king_user_id"], w.lea.user_id.to_string());
    assert_matches_fixture("conversation", &patched);

    let read = app.auth_put(&w.tom, &format!("/conversations/{group}/read")).json(&json!({"seq": 1})).send().await.unwrap();
    assert_matches_fixture("read", &json_of(read, 200).await);
}

#[tokio::test]
async fn folders_quick_reactions_and_stats_match_the_contract() {
    let w = world().await;
    let app = &w.app;
    let group = w.group;
    let folder = json_of(app.auth_post(&w.lea, "/folders").json(&json!({"name": "Famille"})).send().await.unwrap(), 201).await;
    assert_matches_fixture("folder", &folder);
    let file = app.auth_put(&w.lea, &format!("/conversations/{group}/folder")).json(&json!({"folder_id": folder["id"]})).send().await.unwrap();
    assert_eq!(file.status(), 204);
    assert_matches_fixture("folders", &json_of(app.auth_get(&w.lea, "/folders").send().await.unwrap(), 200).await);

    assert_eq!(app.auth_put(&w.lea, "/quick-reactions").json(&json!({"emojis": ["❤️", "😂"]})).send().await.unwrap().status(), 204);
    let own_list = app.auth_put(&w.lea, &format!("/conversations/{group}/quick-reactions")).json(&json!({"emojis": ["🎉"]})).send().await.unwrap();
    assert_eq!(own_list.status(), 204);
    assert_matches_fixture("quick_reactions", &json_of(app.auth_get(&w.lea, "/quick-reactions").send().await.unwrap(), 200).await);

    // Reactions both ways, so that every list and optional field of the stats is filled.
    let mine = app.send_text(&w.lea, group, "Je viens !").await;
    let theirs = app.send_text(&w.tom, group, "Moi aussi").await;
    react(app, &w.tom, &mine, "😂").await;
    react(app, &w.lea, &theirs, "❤️").await;
    bijsender::stats::recompute_king(&app.state, group).await.unwrap();
    let board = app.auth_get(&w.lea, &format!("/conversations/{group}/leaderboard")).send().await.unwrap();
    assert_matches_fixture("leaderboard", &json_of(board, 200).await);
    let stats = app.auth_get(&w.lea, "/users/me/stats?period=week").send().await.unwrap();
    assert_matches_fixture("my_stats", &json_of(stats, 200).await);
}

#[tokio::test]
async fn websocket_frames_match_the_contract() {
    let w = world().await;
    let app = &w.app;
    let mut lea = app.ws(&w.lea).await;
    let mut frames = Vec::new();
    lea.send_json(json!({"type": "ping"})).await;
    frames.push(lea.expect_type("pong", 2000).await);
    let mut tom = app.ws(&w.tom).await;
    frames.push(lea.expect_type("presence", 2000).await);
    tom.send_json(json!({"type": "typing", "conversation_id": w.group})).await;
    frames.push(lea.expect_type("typing", 2000).await);
    app.send_text(&w.tom, w.group, "Coucou").await;
    frames.push(lea.expect_type("poke", 2000).await);
    assert_matches_fixture("ws_frames", &Value::Array(frames));
    tom.close().await;
    lea.close().await;
}
```

- [ ] **Step 2 : Vérifier l'échec**

Run: `cd server && cargo test --test contract_test`
Expected : FAIL. `every_fixture_is_checked_against_the_server` liste 7 fichiers face à 19 noms, les 3 nouveaux scénarios paniquent sur `read contract/fixtures/<nom>.json`.

- [ ] **Step 3 : Écrire les 12 exemples**

`contract/fixtures/users.json` :

```json
{"users":[
  {"id":"00000000-0000-4000-8000-000000000001","display_name":"ia","avatar_media_id":null,"kind":"bot","bubble_color":null,"text_color":null,"font":null},
  {"id":"8a1f7c2e-3b4d-4e5f-9a6b-7c8d9e0f1a2b","display_name":"Léa","avatar_media_id":"6f5e4d3c-2b1a-4f0e-9d8c-7b6a5f4e3d2c","kind":"human","bubble_color":"#1E3A5F","text_color":"#FFFFFF","font":"rounded"},
  {"id":"9b2a8d3f-4c5e-4f6a-8b7c-8d9e0f1a2b3c","display_name":"Tom","avatar_media_id":null,"kind":"human","bubble_color":null,"text_color":null,"font":null}
]}
```

`contract/fixtures/user.json` :

```json
{"id":"8a1f7c2e-3b4d-4e5f-9a6b-7c8d9e0f1a2b","display_name":"Léa","avatar_media_id":"6f5e4d3c-2b1a-4f0e-9d8c-7b6a5f4e3d2c","kind":"human","bubble_color":"#1E3A5F","text_color":"#FFFFFF","font":"rounded"}
```

`contract/fixtures/conversation_with_members.json` :

```json
{"conversation":{"id":"c0000000-0000-4000-8000-00000000000c","kind":"group","title":"Voisins","avatar_media_id":null,"last_seq":0,"created_at":"2026-09-30T14:06:00Z","quick_reactions":null,"king_user_id":null},
 "members":[
  {"conversation_id":"c0000000-0000-4000-8000-00000000000c","user_id":"8a1f7c2e-3b4d-4e5f-9a6b-7c8d9e0f1a2b","role":"admin","joined_at":"2026-09-30T14:06:00Z","last_read_seq":0,"muted_until":null},
  {"conversation_id":"c0000000-0000-4000-8000-00000000000c","user_id":"9b2a8d3f-4c5e-4f6a-8b7c-8d9e0f1a2b3c","role":"member","joined_at":"2026-09-30T14:06:00Z","last_read_seq":0,"muted_until":null}
 ]}
```

`contract/fixtures/conversation.json` :

```json
{"id":"c0000000-0000-4000-8000-00000000000a","kind":"group","title":"Famille","avatar_media_id":"7b6a5f4e-3d2c-4b1a-9f0e-8d7c6b5a4f3e","last_seq":4,"created_at":"2026-09-28T10:00:00.000001Z","quick_reactions":["👍","🎉"],"king_user_id":"8a1f7c2e-3b4d-4e5f-9a6b-7c8d9e0f1a2b"}
```

`contract/fixtures/message.json` :

```json
{"id":"a0000000-0000-4000-8000-000000000005","conversation_id":"c0000000-0000-4000-8000-00000000000a","seq":4,"author_id":"8a1f7c2e-3b4d-4e5f-9a6b-7c8d9e0f1a2b","kind":"text","body":"Je viens !","media_id":null,"reply_to_id":"a0000000-0000-4000-8000-000000000001","client_id":"6c5d4e3f-2a1b-4c9d-8e7f-6a5b4c3d2e1f","created_at":"2026-09-30T15:00:00.25Z","edited_at":null,"deleted_at":null}
```

`contract/fixtures/read.json` :

```json
{"seq":4}
```

`contract/fixtures/folders.json` :

```json
{"folders":[{"id":"f0000000-0000-4000-8000-000000000001","name":"Famille","created_at":"2026-09-30T15:10:00Z"}],
 "items":[{"conversation_id":"c0000000-0000-4000-8000-00000000000a","folder_id":"f0000000-0000-4000-8000-000000000001"}]}
```

`contract/fixtures/folder.json` :

```json
{"id":"f0000000-0000-4000-8000-000000000001","name":"Famille","created_at":"2026-09-30T15:10:00Z"}
```

`contract/fixtures/quick_reactions.json` :

```json
{"global":["❤️","😂"],"conversations":[{"conversation_id":"c0000000-0000-4000-8000-00000000000a","emojis":["🎉"]}]}
```

`contract/fixtures/leaderboard.json` :

```json
{"since":"2026-09-23T15:20:00Z","entries":[{"user_id":"8a1f7c2e-3b4d-4e5f-9a6b-7c8d9e0f1a2b","score":3},{"user_id":"9b2a8d3f-4c5e-4f6a-8b7c-8d9e0f1a2b3c","score":1}],"king_user_id":"8a1f7c2e-3b4d-4e5f-9a6b-7c8d9e0f1a2b"}
```

`contract/fixtures/my_stats.json` :

```json
{"period":"week","received":3,"given":1,"received_previous":2,"given_previous":0,
 "fans":[{"user_id":"9b2a8d3f-4c5e-4f6a-8b7c-8d9e0f1a2b3c","count":3}],
 "favorites":[{"user_id":"9b2a8d3f-4c5e-4f6a-8b7c-8d9e0f1a2b3c","count":1}],
 "top_received_emoji":"😂","top_given_emoji":"❤️",
 "star_message":{"message_id":"a0000000-0000-4000-8000-000000000005","conversation_id":"c0000000-0000-4000-8000-00000000000a","count":2,"body":"Je viens !","kind":"text"},
 "crowns":["c0000000-0000-4000-8000-00000000000a"]}
```

`contract/fixtures/ws_frames.json` :

```json
[
  {"type":"pong"},
  {"type":"presence","user_id":"9b2a8d3f-4c5e-4f6a-8b7c-8d9e0f1a2b3c","online":true},
  {"type":"typing","conversation_id":"c0000000-0000-4000-8000-00000000000a","user_id":"9b2a8d3f-4c5e-4f6a-8b7c-8d9e0f1a2b3c"},
  {"type":"poke"}
]
```

- [ ] **Step 4 : Vérifier que le serveur passe**

Run: `cd server && cargo test --test contract_test && cargo clippy --all-targets -- -D warnings`
Expected : PASS (12 tests). En cas d'écart, corriger l'exemple d'après le code du serveur (`server/src/stats.rs`, `quick_reactions.rs`, `folders.rs`, `dto.rs`), jamais le serveur.

- [ ] **Step 5 : Écrire les tests de décodage Swift**

Créer `ios/BijeKit/Tests/BijeKitTests/ContractFixturesTests.swift` :

```swift
import XCTest
@testable import BijeKit

/// Every example of `contract/fixtures/` decodes into the app's types (the older ones are in DTODecodingTests).
final class ContractFixturesTests: XCTestCase {
    private let lea = "8a1f7c2e-3b4d-4e5f-9a6b-7c8d9e0f1a2b"
    private let tom = "9b2a8d3f-4c5e-4f6a-8b7c-8d9e0f1a2b3c"
    private let famille = "c0000000-0000-4000-8000-00000000000a"

    func testProfileAnswers() throws {
        let users = try Fixture.decode(UsersResponse.self, "users").users
        XCTAssertEqual(users.map(\.id), [BotUser.id, lea, tom])
        let me = try Fixture.decode(UserDTO.self, "user")
        XCTAssertEqual(me.bubbleColor, "#1E3A5F")
        XCTAssertEqual(me.font, "rounded")
    }

    func testConversationAndMessageAnswers() throws {
        let created = try Fixture.decode(ConversationWithMembers.self, "conversation_with_members")
        XCTAssertEqual(created.conversation.title, "Voisins")
        XCTAssertEqual(created.members.map(\.role), ["admin", "member"])
        let conversation = try Fixture.decode(ConversationDTO.self, "conversation")
        XCTAssertEqual(conversation.quickReactions, ["👍", "🎉"])
        XCTAssertEqual(conversation.kingUserId, lea)
        let message = try Fixture.decode(MessageDTO.self, "message")
        XCTAssertEqual(message.seq, 4)
        XCTAssertEqual(message.replyToId, "a0000000-0000-4000-8000-000000000001")
        XCTAssertEqual(try Fixture.decode(ReadResponse.self, "read").seq, 4)
    }

    func testFoldersAndQuickReactions() throws {
        let folders = try Fixture.decode(FoldersResponse.self, "folders")
        XCTAssertEqual(folders.folders.map(\.name), ["Famille"])
        XCTAssertEqual(folders.items.first?.conversationId, famille)
        XCTAssertEqual(try Fixture.decode(FolderDTO.self, "folder").name, "Famille")
        let quick = try Fixture.decode(QuickReactionsResponse.self, "quick_reactions")
        XCTAssertEqual(quick.global, ["❤️", "😂"])
        XCTAssertEqual(quick.conversations.first?.emojis, ["🎉"])
    }

    func testStats() throws {
        let board = try Fixture.decode(LeaderboardResponse.self, "leaderboard")
        XCTAssertEqual(board.entries.map(\.score), [3, 1])
        XCTAssertEqual(board.kingUserId, lea)
        let stats = try Fixture.decode(MyStatsResponse.self, "my_stats")
        XCTAssertEqual(stats.received, 3)
        XCTAssertEqual(stats.receivedPrevious, 2)
        XCTAssertEqual(stats.fans.first?.userId, tom)
        XCTAssertEqual(stats.starMessage?.body, "Je viens !")
        XCTAssertEqual(stats.crowns, [famille])
    }

    /// `period=all` omits the previous-period keys instead of sending null.
    func testStatsForAllHaveNoPreviousPeriod() throws {
        let json = #"""
        {"period":"all","received":3,"given":1,"fans":[],"favorites":[],"top_received_emoji":null,
        "top_given_emoji":null,"star_message":null,"crowns":[]}
        """#
        let stats = try BijeJSON.decoder().decode(MyStatsResponse.self, from: Data(json.utf8))
        XCTAssertNil(stats.receivedPrevious)
        XCTAssertNil(stats.givenPrevious)
    }

    func testWebSocketFrames() throws {
        let frames = try XCTUnwrap(try JSONSerialization.jsonObject(with: Fixture.data("ws_frames")) as? [[String: Any]])
        let decoded = try frames.map { frame in
            ServerFrame.decode(String(decoding: try JSONSerialization.data(withJSONObject: frame), as: UTF8.self))
        }
        XCTAssertEqual(decoded, [
            nil, // pong: answered at the socket level, no event
            .presence(userId: tom, online: true),
            .typing(conversationId: famille, userId: tom),
            .poke,
        ])
    }
}
```

- [ ] **Step 6 : Vérifier**

Run: `cd ios/BijeKit && swift test`
Expected : PASS. Si un test échoue sur un nom de champ, c'est le type Swift qui fait foi : ajuster l'assertion, pas le type.

- [ ] **Step 7 : Commit**

```bash
git add contract/fixtures server/tests/contract_test.rs ios/BijeKit/Tests/BijeKitTests/ContractFixturesTests.swift
git commit -m "test: shared fixtures for every JSON the apps read"
```

---

### Task 5 : Contrat écrit à jour et CI déclenchée par `contract/`

**Files:**
- Modify: `docs/superpowers/research/2026-09-30-server-api.md`
- Modify: `.github/workflows/server.yml:7,10`

- [ ] **Step 1 : Déclencher la CI serveur sur `contract/**`**

Dans `.github/workflows/server.yml`, les deux lignes `paths` (push et pull_request) deviennent :

```yaml
    paths: ["server/**", "deploy/**", "contract/**", ".github/workflows/server.yml"]
```

- [ ] **Step 2 : Documenter ce qui manque au contrat écrit**

Dans `docs/superpowers/research/2026-09-30-server-api.md` :

1. Sous le titre, après la ligne « Source of truth », ajouter :

```markdown
Shapes are pinned by the examples of `contract/fixtures/`, checked against the server by `server/tests/contract_test.rs`
and decoded by the apps' tests. Any change to a route or a payload updates this file and the matching example in the same PR.
```

2. Juste avant `### POST /conversations/{id}/messages`, ajouter :

```markdown
### Reaction stats and the conversation king
Score = reactions received on your messages in the conversation over the last 7 days (rolling). Not counted: reactions
on your own messages, on deleted or `system` messages; removed reactions no longer exist. The bot cannot be king.
- `GET /conversations/{id}/leaderboard` → 200 `{"since": ts, "entries": [{"user_id": uuid, "score": int}], "king_user_id": uuid|null}`.
  Current human members, highest score first. Members only: 403 `not_member`. Direct conversation: 404 (no crown between two people).
- `GET /users/me/stats?period=week|month|all` (default `week`, anything else 400 `bad_request`) → 200
  `{"period": string, "received": int, "given": int, "received_previous": int, "given_previous": int,
  "fans": [{"user_id": uuid, "count": int}], "favorites": [{"user_id": uuid, "count": int}],
  "top_received_emoji": string|null, "top_given_emoji": string|null,
  "star_message": {"message_id": uuid, "conversation_id": uuid, "count": int, "body": string, "kind": string}|null,
  "crowns": [uuid]}`. `fans` and `favorites` hold at most 3 people. **Exception to « all fields always present »**:
  `received_previous` and `given_previous` are omitted (not null) for `period=all`. `week` = 7 rolling days; `month` =
  current calendar month, previous = the month before. Every conversation I am in counts, direct ones included.
- The crown is recomputed after each reaction change in a group and every 15 minutes. A change emits
  `conversation.updated` (`{conversation}`, carrying `king_user_id`). A new king (not « no king ») is announced by a
  `system` line « 👑 X est le nouveau roi de la conversation », at most once per 24 h per conversation, never pushed.
```

3. Dans la ligne `ConversationDto`, ajouter `"king_user_id":uuid|null` après `"quick_reactions":[string]|null`, et dans la parenthèse : `king_user_id` is the group's current king (see « Reaction stats »), null when none or in a direct conversation.

4. Dans la ligne qui commence par ``- `kind: "system"` messages are server-generated lines (joins)``, remplacer `(joins)` par `(joins, new king announcements)`.

- [ ] **Step 3 : Vérifier**

Run: `grep -c "leaderboard\|users/me/stats\|king_user_id" docs/superpowers/research/2026-09-30-server-api.md && grep -n "contract/" .github/workflows/server.yml`
Expected : un compte d'au moins 4, et les deux lignes `paths` contiennent `contract/**`.
Run: `grep -oE '\.route\("[^"]+"' server/src/app.rs | sed 's/.route("//' | sort -u`
Expected : chaque route listée figure dans le contrat écrit (vérification à l'œil, `/health/live` comprise ; l'ajouter en une ligne si elle manque).

- [ ] **Step 4 : Commit**

```bash
git add docs/superpowers/research/2026-09-30-server-api.md .github/workflows/server.yml
git commit -m "docs(server): document stats, leaderboard and king_user_id; ci: test on contract changes"
```

---

### Task 6 : Les règles pour les agents et le tableau des fonctionnalités

**Files:**
- Create: `docs/fonctionnalites.md`
- Modify: `CLAUDE.md`, `README.md`, `ios/README.md`

- [ ] **Step 1 : Créer `docs/fonctionnalites.md`**

```markdown
# Fonctionnalités par plateforme

Une ligne par fonctionnalité visible. ✅ livrée, ❌ #n manquante (issue n), « sans objet » avec une note.
Règles : `docs/superpowers/specs/2026-10-03-client-parity-design.md`. Chaque PR qui ajoute ou modifie une
fonctionnalité met ce tableau à jour. Tant qu'un client n'existe pas, sa colonne renvoie à son issue de création.

Dernière mise à jour : 2026-10-04.

## Compte et appareils

| Fonctionnalité | Serveur | iPhone | Mac | Android | Note |
|---|---|---|---|---|---|
| Inscription par lien d'invitation | ✅ | ✅ | ❌ #16 | ❌ #33 | |
| Connexion, déconnexion | ✅ | ✅ | ❌ #16 | ❌ #33 | |
| Changer de serveur (URL) | sans objet | ✅ | ❌ #16 | ❌ #33 | réglage de l'app |
| Profil : nom et photo | ✅ | ✅ | ❌ #16 | ❌ #33 | |
| Appareils connectés, révocation | ✅ | ✅ | ❌ #16 | ❌ #33 | |

## Conversations

| Fonctionnalité | Serveur | iPhone | Mac | Android | Note |
|---|---|---|---|---|---|
| Conversations privées et groupes | ✅ | ✅ | ❌ #16 | ❌ #33 | |
| Gérer un groupe : renommer, ajouter, retirer, quitter | ✅ | ✅ | ❌ #16 | ❌ #33 | |
| Photo de groupe (#27) | ✅ | ✅ | ❌ #16 | ❌ #33 | |
| Sourdine par conversation | ✅ | ✅ | ❌ #16 | ❌ #33 | |
| Dossiers personnels, vue dossiers ou récence (#10) | ✅ | ✅ | ❌ #16 | ❌ #33 | |
| Recherche dans la liste : nom, membre, personne | sans objet | ✅ | ❌ #16 | ❌ #33 | sur les données locales ; la recherche dans les messages reste #31 |
| Message « X a rejoint la conversation » (#9) | ✅ | ✅ | ❌ #16 | ❌ #33 | |

## Messages

| Fonctionnalité | Serveur | iPhone | Mac | Android | Note |
|---|---|---|---|---|---|
| Texte et photos de la photothèque | ✅ | ✅ | ❌ #16 | ❌ #33 | |
| Photo prise avec l'appareil photo (#26) | sans objet | ✅ | sans objet | ❌ #33 | pas d'appareil photo à viser sur Mac |
| Répondre à un message (citation) | ✅ | ✅ | ❌ #16 | ❌ #33 | |
| Glisser un message pour y répondre (#25) | sans objet | ✅ | sans objet | ❌ #33 | geste tactile ; sur Mac, « Répondre » est dans le menu du message |
| Toucher une citation fait défiler jusqu'à l'original (#4) | sans objet | ✅ | ❌ #16 | ❌ #33 | |
| Modifier, supprimer ses messages | ✅ | ✅ | ❌ #16 | ❌ #33 | |
| Menu d'un message façon WhatsApp (#23) | sans objet | ✅ | ❌ #16 | ❌ #33 | appui long ; clic droit sur Mac |
| Réactions, n'importe quel emoji (#8) | ✅ | ✅ | ❌ #16 | ❌ #33 | |
| Réactions rapides personnalisables (moi, conversation, groupe) | ✅ | ✅ | ❌ #16 | ❌ #33 | livré sans issue |
| Voir qui a réagi (#29) | sans objet | ✅ | ❌ #16 | ❌ #33 | |
| Gras et italique (#7) | sans objet | ✅ | ❌ #16 | ❌ #33 | |
| Mentions @ (#12), « ia » en tête des suggestions (#24) | ✅ | ✅ | ❌ #16 | ❌ #33 | |
| Une couleur par personne pour les noms (#6) | sans objet | ✅ | ❌ #16 | ❌ #33 | |
| Style de ses bulles : couleurs, police (#11) | ✅ | ✅ | ❌ #16 | ❌ #33 | |
| Masquer les styles des autres (#32) | sans objet | ✅ | ❌ #16 | ❌ #33 | |
| Voir un avatar en grand (#28) | sans objet | ✅ | ❌ #16 | ❌ #33 | |

## Lecture, temps réel, notifications

| Fonctionnalité | Serveur | iPhone | Mac | Android | Note |
|---|---|---|---|---|---|
| Accusés de lecture | ✅ | ✅ | ❌ #16 | ❌ #33 | |
| « en train d'écrire » | ✅ | ✅ | ❌ #16 | ❌ #33 | |
| Barre « non lus » (#5) | sans objet | ✅ | ❌ #16 | ❌ #33 | |
| Bouton pour revenir au dernier message (#3) | sans objet | ✅ | ❌ #16 | ❌ #33 | |
| Notifications push | ✅ | ✅ | ❌ #16 | ❌ #33 | Android : FCM à ajouter côté serveur |
| Hors ligne : lecture du cache, envoi différé | sans objet | ✅ | ❌ #16 | ❌ #33 | |

## IA et stats

| Fonctionnalité | Serveur | iPhone | Mac | Android | Note |
|---|---|---|---|---|---|
| `@ia` dans les groupes | ✅ | ✅ | ❌ #16 | ❌ #33 | |
| Résumé privé des non-lus | ✅ | ✅ | ❌ #16 | ❌ #33 | |
| Roi de la conversation (couronne) et classement du groupe | ✅ | ✅ | ❌ #16 | ❌ #33 | livré sans issue |
| « Mes stats » dans les réglages | ✅ | ✅ | ❌ #16 | ❌ #33 | livré sans issue |
```

Appliquer les normes typographiques françaises aux deux nouveaux fichiers :

```bash
python3 - docs/fonctionnalites.md contract/README.md <<'EOF'
import re, sys
for path in sys.argv[1:]:
    out, fenced = [], False
    for line in open(path, encoding="utf-8"):
        if line.lstrip().startswith("```"):
            fenced = not fenced
        elif not fenced:
            parts = line.split("`")
            for i in range(0, len(parts), 2):
                parts[i] = re.sub(r" ([:;?!%»])", " \\1", parts[i]).replace("« ", "« ")
            line = "`".join(parts)
        out.append(line)
    open(path, "w", encoding="utf-8").write("".join(out))
EOF
```

- [ ] **Step 2 : Ajouter les règles à `CLAUDE.md`**

Dans « État du projet », après la ligne « Backlog », ajouter :

```markdown
- Clients multiples : `docs/superpowers/specs/2026-10-03-client-parity-design.md` (règles), `docs/superpowers/specs/2026-10-03-macos-client-design.md` (Mac, #16). Android : #33.
```

Ajouter en fin de fichier :

```markdown
## Règles multi-clients

- Clients : iPhone et Mac (une seule app SwiftUI dans `ios/`), Android (`android/`, à venir, #33). Pas de Windows, de Linux ni de web.
- Une fonctionnalité visible est livrée sur le serveur et sur tous les clients existants dans le même lot (plan, ou PR sans plan). Sinon, une issue par client manquant, citée dans la PR. Tant qu'un client n'existe pas, sa colonne du tableau renvoie à son issue de création.
- Chaque PR qui ajoute ou modifie une fonctionnalité met à jour `docs/fonctionnalites.md` (« sans objet » se justifie en une phrase).
- Tout changement d'API met à jour, dans la même PR, le contrat écrit (`docs/superpowers/research/2026-09-30-server-api.md`) et l'exemple de `contract/fixtures/`. L'API ne change que par ajout.
- Chaque client touché est testé avec ses commandes (README, section Tests).
```

- [ ] **Step 3 : Mettre à jour `README.md` et `ios/README.md`**

`README.md` :
- Fin de « Ce que fait l'app », ajouter : `Liste complète, plateforme par plateforme : [docs/fonctionnalites.md](docs/fonctionnalites.md).`
- Tableau « Organisation du repo », ajouter après la ligne `deploy/` : ``| `contract/` | Exemples JSON de l'API partagés par le serveur et les apps, vérifiés par les tests des deux côtés. Voir [`contract/README.md`](contract/README.md). |``
- Liste « Conventions » de « Travailler sur le projet », ajouter la puce :

```markdown
- **Plusieurs clients** : une fonctionnalité visible arrive sur le serveur et sur tous les clients (iPhone, Mac,
  Android), ou une issue suit chaque client manquant. Tableau : [docs/fonctionnalites.md](docs/fonctionnalites.md).
  Règles complètes : `CLAUDE.md`, section « Règles multi-clients ».
```

- Tableau « Tests », ligne « Serveur », colonne Remarque : ajouter à la fin le texte suivant :

```markdown
; inclut `contract_test` (forme des réponses face à `contract/fixtures`)
```

`ios/README.md`, section « Tests unitaires (BijeKit) », ajouter après la commande :

```markdown
Les exemples JSON de l'API lus par ces tests sont dans `contract/fixtures/` à la racine du repo, partagés avec le serveur.
```

- [ ] **Step 4 : Vérifier**

Run: `grep -c "❌ #16" docs/fonctionnalites.md && grep -n "Règles multi-clients" CLAUDE.md && grep -n "contract/" README.md ios/README.md && grep -c "—" docs/fonctionnalites.md contract/README.md`
Expected : au moins 30 lignes à ❌ #16, la section trouvée, `contract/` cité dans les deux README, 0 tiret cadratin.

- [ ] **Step 5 : Commit**

```bash
git add docs/fonctionnalites.md contract/README.md CLAUDE.md README.md ios/README.md
git commit -m "docs: multi-client rules for agents and the feature table"
```

---

### Task 7 : Vérification finale et PR

- [ ] **Step 1 : Tout relancer**

Run: `cd server && cargo test --locked && cargo clippy --all-targets -- -D warnings`
Expected : PASS.
Run: `cd ios/BijeKit && swift test`
Expected : PASS.

- [ ] **Step 2 : Vérifier qu'un changement d'API casse bien le test (à la main, sans commit)**

Dans `server/src/folders.rs`, renommer temporairement le champ `name` de `FolderDto` en `title` (et ses usages dans ce fichier s'il y en a), puis :
Run: `cd server && cargo test --test contract_test`
Expected : FAIL avec `$.title: sent by the server, missing from the fixture` et `$.name: in the fixture, not sent by the server`.
Puis annuler : `git checkout server/src/folders.rs`.

- [ ] **Step 3 : Pousser et ouvrir la PR**

```bash
git push -u origin feat/client-parity
gh pr create --base develop --title "Règles multi-clients et contrat d'API partagé" --body "$(cat <<'EOF'
## Résumé
- Règles multi-clients pour les agents (`CLAUDE.md`, README) et tableau `docs/fonctionnalites.md` (iPhone, Mac, Android).
- Contrat d'API partagé : `contract/fixtures/` (19 exemples), vérifié par `server/tests/contract_test.rs` (forme des réponses) et décodé par les tests de `BijeKit`.
- Contrat écrit complété : classement, stats, `king_user_id`. CI serveur déclenchée aussi par `contract/**`.
- Aucun code de production modifié.

Specs : `docs/superpowers/specs/2026-10-03-client-parity-design.md`, `docs/superpowers/specs/2026-10-03-macos-client-design.md`.

## Tests
- `cargo test`, `cargo clippy --all-targets -- -D warnings`
- `swift test` (BijeKit)
- Vérifié à la main : renommer un champ d'un DTO fait échouer `contract_test`.

🤖 Generated with [Claude Code](https://claude.com/claude-code)
EOF
)"
```

Expected : l'URL de la PR. La CI `server` tourne sur la PR (elle touche `server/` et `contract/`).
