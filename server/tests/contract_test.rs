//! The API contract shared with the apps (`contract/fixtures/`, see `contract/README.md`).

mod common;
mod contract;

use bijsender::bijoux::detect::DETECT_INTRO;
use common::{Session, TestApp, ANIMATED_WEBP, BOT_ID, VOICE_M4A};
use contract::{assert_matches_fixture, shape_mismatches};
use serde_json::{json, Value};
use uuid::Uuid;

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
    // quick_reactions.changed and settings.changed (private events)
    assert_eq!(app.auth_put(&w.lea, "/quick-reactions").json(&json!({"emojis": ["❤️"]})).send().await.unwrap().status(), 204);
    assert_eq!(app.auth_patch(&w.lea, "/settings").json(&json!({"show_others_styles": true})).send().await.unwrap().status(), 200);

    // poll.voted (private to the voter), with the poll's message.new and message.updated
    let poll = json!({"client_id": Uuid::new_v4(), "kind": "poll", "poll": {"question": "Où dîner ?", "options": ["Pizza", "Sushis"]}});
    let poll = json_of(app.auth_post(&w.lea, &format!("/conversations/{group}/messages")).json(&poll).send().await.unwrap(), 201).await;
    let pizza = poll["poll"]["options"][0]["id"].clone();
    let vote = app.auth_put(&w.lea, &format!("/messages/{}/poll/votes", poll["id"].as_str().unwrap())).json(&json!({"option_ids": [pizza]})).send().await.unwrap();
    json_of(vote, 200).await;

    // ai_memory.changed (with its system line, a message.new); the group's emoji, so the snapshot checks its type
    let memory = json!({"ai_memory_enabled": true, "avatar_emoji": "👨‍👩‍👧"});
    let memory = app.auth_patch(&w.lea, &format!("/conversations/{group}")).json(&memory).send().await.unwrap();
    assert_eq!(memory.status(), 200);

    // bijou.changed (Léa creates a Bijou, Tom invited) and bijou_suggestion.changed (Tom says yes to Léa's proposal)
    let in_days = |d: i64| (time::OffsetDateTime::now_utc() + time::Duration::days(d)).format(&time::format_description::well_known::Rfc3339).unwrap();
    let bijou = json!({"client_id": Uuid::new_v4(), "title": "Les 30 ans de Rob", "starts_at": in_days(5), "invite_user_ids": [w.tom.user_id]});
    json_of(app.auth_post(&w.lea, "/bijoux").json(&bijou).send().await.unwrap(), 201).await;
    propose_a_bijou(&w).await;
    // public_groups.changed (to everyone): Tom starts a public group alone, Léa only hears that the list changed
    let voisins = json!({"kind": "group", "title": "Voisins", "member_ids": [], "visibility": "public"});
    json_of(app.auth_post(&w.tom, "/conversations").json(&voisins).send().await.unwrap(), 201).await;
    // server.updated (to everyone): Léa, the server's first account, names it
    json_of(app.auth_patch(&w.lea, "/server/info").json(&json!({"name": "Famille Martin"})).send().await.unwrap(), 200).await;

    assert_matches_fixture("sync_events", &app.sync_from(&w.lea, since).await);
    assert_matches_fixture("sync_snapshot", &app.sync_from(&w.lea, 0).await);
}

/// The fake Gemma reads Tom's « chaud » as a yes to Léa's proposal: a suggestion for Léa (and its private event).
async fn propose_a_bijou(w: &World) {
    let app = &w.app;
    let tomorrow = (time::OffsetDateTime::now_utc() + time::Duration::days(1)).date();
    let day = tomorrow.format(time::macros::format_description!("[year]-[month]-[day]")).unwrap();
    app.ai.set_responder(move |req| {
        if !req.system.starts_with(DETECT_INTRO) {
            return None;
        }
        let user = &req.messages[0].content;
        let target = user.split("Message cible : [seq ").nth(1)?.split(']').next()?.parse::<i64>().ok()?;
        let answer = json!({"is_outing": true, "title": "Bière", "starts_at": format!("{day}T20:00"), "location": "Le Perchoir", "yes_seqs": [target]});
        Some(Ok(answer.to_string()))
    });
    app.send_text(&w.lea, w.group, "Qui est chaud pour une bière demain soir ?").await;
    app.send_text(&w.tom, w.group, "chaud").await;
    app.eventually("suggestion ready", || async {
        let ready: i64 = sqlx::query_scalar("SELECT count(*) FROM bijou_suggestions WHERE ready_at IS NOT NULL").fetch_one(&app.db).await.unwrap();
        ready == 1
    })
    .await;
}

/// Every fixture is checked by a scenario of this file: a new file in `contract/fixtures/` without an
/// `assert_matches_fixture("<name>", …)` call here fails.
#[test]
fn every_fixture_is_checked_against_the_server() {
    let source = include_str!("contract_test.rs");
    let unchecked: Vec<String> = std::fs::read_dir(contract::fixtures_dir())
        .unwrap()
        .map(|entry| entry.unwrap().path())
        .filter(|path| path.extension().is_some_and(|ext| ext == "json"))
        .map(|path| path.file_stem().unwrap().to_string_lossy().into_owned())
        .filter(|name| !source.contains(&format!("assert_matches_fixture(\"{name}\"")))
        .collect();
    assert!(unchecked.is_empty(), "fixtures without a scenario in contract_test.rs: {unchecked:?}");
}

#[tokio::test]
async fn profile_conversation_and_message_answers_match_the_contract() {
    let w = world().await;
    let app = &w.app;
    let group = w.group;
    assert_matches_fixture("users", &json_of(app.auth_get(&w.lea, "/users").send().await.unwrap(), 200).await);

    let style: Value = serde_json::from_str(LEA_STYLE).unwrap();
    let me = app.auth_patch(&w.lea, "/users/me").json(&json!({"message_style": style})).send().await.unwrap();
    assert_matches_fixture("user", &json_of(me, 200).await);
    assert_matches_fixture("user", &json_of(app.auth_get(&w.lea, "/users/me").send().await.unwrap(), 200).await);

    // The server's appearance, with a colour and an icon so that their types get checked.
    let icon = reqwest::multipart::Part::bytes(png(512, 512)).file_name("logo.png").mime_str("image/png").unwrap();
    let icon = app.auth_post(&w.lea, "/media").multipart(reqwest::multipart::Form::new().text("purpose", "avatar").part("file", icon));
    let icon = json_of(icon.send().await.unwrap(), 201).await;
    json_of(app.auth_put(&w.lea, "/server/icon").json(&json!({"media_id": icon["id"]})).send().await.unwrap(), 200).await;
    let server = app.auth_patch(&w.lea, "/server/info").json(&json!({"name": "Asso du quartier", "short_name": "Asso", "color": "#7c3aed"}));
    assert_matches_fixture("server_info", &json_of(server.send().await.unwrap(), 200).await);
    assert_matches_fixture("server_info", &json_of(app.get("/server/info").send().await.unwrap(), 200).await);

    let max = app.register("Max").await;
    let create = json!({"kind": "group", "title": "Voisins", "member_ids": [max.user_id], "visibility": "public"});
    let created = json_of(app.auth_post(&w.lea, "/conversations").json(&create).send().await.unwrap(), 201).await;
    assert_matches_fixture("conversation_with_members", &created);
    // The list of public groups as someone outside sees it, then joining (same answer as a creation).
    let voisins = created["conversation"]["id"].as_str().unwrap();
    let photo = app.insert_media(w.lea.user_id).await;
    let about = json!({"avatar_media_id": photo, "description": "Entraide et apéros de l'immeuble"});
    json_of(app.auth_patch(&w.lea, &format!("/conversations/{voisins}")).json(&about).send().await.unwrap(), 200).await;
    assert_matches_fixture("public_conversations", &json_of(app.auth_get(&w.tom, "/conversations/public").send().await.unwrap(), 200).await);
    let joined = app.auth_post(&w.tom, &format!("/conversations/{voisins}/join")).send().await.unwrap();
    assert_matches_fixture("conversation_with_members", &json_of(joined, 200).await);

    let first = app.send_text(&w.lea, group, "Qui vient samedi ?").await;
    assert_matches_fixture("message", &first);
    react(app, &w.tom, &first, "👍").await;
    bijsender::stats::recompute_king(&app.state, group).await.unwrap(); // king_user_id set, so its type is checked
    let patch = json!({"quick_reactions": ["👍", "🎉"], "description": "Les nouvelles de la famille", "ai_instructions": "Réponds avec un emoji à la fin."});
    let patched = app.auth_patch(&w.lea, &format!("/conversations/{group}")).json(&patch).send().await.unwrap();
    let patched = json_of(patched, 200).await;
    assert_eq!(patched["king_user_id"], w.lea.user_id.to_string());
    assert_matches_fixture("conversation", &patched);

    let read = app.auth_put(&w.tom, &format!("/conversations/{group}/read")).json(&json!({"seq": 1})).send().await.unwrap();
    assert_matches_fixture("read", &json_of(read, 200).await);
}

#[tokio::test]
async fn quick_reactions_settings_and_stats_match_the_contract() {
    let w = world().await;
    let app = &w.app;
    let group = w.group;
    assert_eq!(app.auth_put(&w.lea, "/quick-reactions").json(&json!({"emojis": ["❤️", "😂"]})).send().await.unwrap().status(), 204);
    let own_list = app.auth_put(&w.lea, &format!("/conversations/{group}/quick-reactions")).json(&json!({"emojis": ["🎉"]})).send().await.unwrap();
    assert_eq!(own_list.status(), 204);
    assert_matches_fixture("quick_reactions", &json_of(app.auth_get(&w.lea, "/quick-reactions").send().await.unwrap(), 200).await);
    let choice = app.auth_put(&w.lea, &format!("/conversations/{group}/auto-save-photos")).json(&json!({"auto_save_photos": false})).send().await.unwrap();
    assert_eq!(choice.status(), 204);
    let settings = app.auth_patch(&w.lea, "/settings").json(&json!({"show_others_styles": false, "auto_save_photos": true})).send().await.unwrap();
    assert_matches_fixture("settings", &json_of(settings, 200).await);
    let here = app.auth_patch(&w.lea, &format!("/conversations/{group}/settings")).json(&json!({"show_others_styles": true})).send().await.unwrap();
    let here = json_of(here, 200).await;
    assert_eq!(here["conversations"].as_array().map(Vec::len), Some(1));
    assert_matches_fixture("settings", &here);
    assert_matches_fixture("settings", &json_of(app.auth_get(&w.lea, "/settings").send().await.unwrap(), 200).await);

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

#[test]
fn every_actual_item_of_a_type_is_checked() {
    let expected = json!([{"type": "message.new", "id": "a"}]);
    let actual = json!([{"type": "message.new", "id": "b"}, {"type": "message.new", "id": "c", "extra": 1}]);
    assert_eq!(shape_mismatches(&expected, &actual), lines(&["$[type=message.new].extra: sent by the server, missing from the fixture"]));
}

#[test]
fn an_item_without_a_type_in_a_typed_list_is_reported() {
    let problems = shape_mismatches(&json!([{"type": "poke"}]), &json!([{"type": "poke"}, {"kind": "weird"}]));
    assert_eq!(problems, lines(&["$[]: item without a type, sent by the server"]));
}

#[test]
fn every_variant_of_the_fixture_must_be_produced() {
    let expected = json!([{"type": "conversation.updated", "a": 1}, {"type": "conversation.updated", "a": 1, "members": []}]);
    let actual = json!([{"type": "conversation.updated", "a": 2}]);
    assert_eq!(shape_mismatches(&expected, &actual),
               lines(&["$[type=conversation.updated]: a variant of the fixture is not produced by the test scenario"]));
}

#[tokio::test]
async fn commands_match_the_contract() {
    let w = world().await;
    assert_matches_fixture("commands", &json_of(w.app.auth_get(&w.lea, "/commands").send().await.unwrap(), 200).await);
}

#[tokio::test]
async fn web_push_key_matches_the_contract() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("web-push-vapid.pem");
    let app = TestApp::spawn_with(move |c| c.web_push_key_path = Some(path)).await;
    let lea = app.register("Léa").await;
    assert_matches_fixture("web_push_key", &json_of(app.auth_get(&lea, "/devices/web-push-key").send().await.unwrap(), 200).await);
}

#[tokio::test]
async fn auth_setup_and_invites_match_the_contract() {
    let app = TestApp::spawn_with(|c| c.setup_code = Some(bijsender::config::Secret::new("setup-code-0123456789"))).await;
    assert_matches_fixture("auth_setup", &json_of(app.get("/auth/setup").send().await.unwrap(), 200).await);
    let lea = app.register("Léa").await;
    let invite = app.auth_post(&lea, "/invites").json(&json!({"uses": 10})).send().await.unwrap();
    assert_matches_fixture("invite", &json_of(invite, 201).await);
    app.auth_post(&lea, "/invites").json(&json!({})).send().await.unwrap();
    assert_matches_fixture("invite_list", &json_of(app.auth_get(&lea, "/invites").send().await.unwrap(), 200).await);
    let code = json_of(app.auth_post(&lea, "/invites").json(&json!({})).send().await.unwrap(), 201).await["code"].as_str().unwrap().to_string();
    assert_matches_fixture("invite_info", &json_of(app.get(&format!("/auth/invite/{code}")).send().await.unwrap(), 200).await);
}

#[tokio::test]
async fn web_session_and_history_match_the_contract() {
    let w = world().await;
    let app = &w.app;
    let token = app.web_login("Léa").await;
    let session = app.get("/auth/web/session").header("Cookie", TestApp::web_cookie(&token)).send().await.unwrap();
    assert_matches_fixture("web_session", &json_of(session, 200).await);

    let message = app.send_text(&w.lea, w.group, "Bonjour").await;
    react(app, &w.tom, &message, "👍").await;
    let before = message["seq"].as_i64().unwrap() + 1;
    let page = app.auth_get(&w.lea, &format!("/conversations/{}/messages?before={before}", w.group)).send().await.unwrap();
    assert_matches_fixture("messages_page", &json_of(page, 200).await);

    let upload = reqwest::multipart::Part::bytes(png(16, 12)).file_name("chalet.png").mime_str("image/png").unwrap();
    let form = reqwest::multipart::Form::new().text("purpose", "message").part("file", upload);
    let media = json_of(app.auth_post(&w.tom, "/media").multipart(form).send().await.unwrap(), 201).await;
    let photo = json!({"client_id": Uuid::new_v4(), "kind": "image", "media_id": media["id"], "body": "La vue depuis le chalet"});
    json_of(app.auth_post(&w.tom, &format!("/conversations/{}/messages", w.group)).json(&photo).send().await.unwrap(), 201).await;
    let shared = json_of(app.auth_get(&w.lea, &format!("/conversations/{}/shared?tab=media", w.group)).send().await.unwrap(), 200).await;
    assert_eq!(shared["messages"].as_array().unwrap().len(), 1);
    assert_matches_fixture("shared_page", &shared);
}

#[tokio::test]
async fn message_search_matches_the_contract() {
    let w = world().await;
    let app = &w.app;
    app.send_text(&w.tom, w.group, "On se retrouve au Café de la gare ?").await;
    app.send_text(&w.tom, w.group, "La gare, à 8 h").await;
    let page = json_of(app.auth_get(&w.lea, "/search/messages?q=gare&limit=1").send().await.unwrap(), 200).await;
    assert!(page["next_before"].is_string(), "{page}");
    assert_matches_fixture("search_page", &page);
}

#[tokio::test]
async fn the_server_ai_matches_the_contract() {
    use bijsender::ai::{bridge::{Failure, FailureKind}, AiProvider, AiRequest};
    let w = world().await;
    let app = &w.app;
    let mistral = json!({"provider": "mistral", "model": "mistral-medium-latest", "api_key": "sk", "web": true, "code": true});
    app.ai_engine.set_answer(|_, _| Err(Failure { kind: FailureKind::Quota, status: Some(402), detail: Some("Insufficient credits".into()) }));
    let tried = json_of(app.auth_post(&w.lea, "/server/ai/test").json(&mistral).send().await.unwrap(), 200).await;
    assert_matches_fixture("server_ai_test", &tried);
    json_of(app.auth_put(&w.lea, "/server/ai").json(&mistral).send().await.unwrap(), 200).await;
    // A failed call, so that its type gets checked too.
    app.state.ai_service.complete(AiRequest { consent: Some("mistral".into()), ..Default::default() }).await.unwrap_err();
    let settings = json_of(app.auth_get(&w.lea, "/server/ai").send().await.unwrap(), 200).await;
    assert!(settings["last_failure"].is_object(), "{settings}");
    assert_matches_fixture("server_ai", &settings);
}

#[tokio::test]
async fn ask_ai_matches_the_contract() {
    let w = world().await;
    let app = &w.app;
    app.send_text(&w.tom, w.group, "Pour l'anniv de Léa on fait comment ?").await;
    app.send_text(&w.tom, w.group, "On fait ça le 12 chez Tom").await;
    app.ai.set_responder(|req| {
        Some(Ok(if req.format.as_ref().is_some_and(|f| f["properties"].get("queries").is_some()) {
            json!({"queries": ["anniv"]}).to_string()
        } else {
            json!({"answer": "Le 12, chez Tom.", "sources": [1, 2]}).to_string()
        }))
    });
    let resp = json_of(app.auth_post(&w.lea, "/search/ask").json(&json!({"question": "anniv de Léa ?"})).send().await.unwrap(), 200).await;
    assert!(!resp["sources"].as_array().unwrap().is_empty(), "{resp}");
    assert_matches_fixture("search_ask", &resp);
}

#[tokio::test]
async fn voice_upload_and_messages_match_the_contract() {
    let w = world().await;
    let app = &w.app;
    let part = reqwest::multipart::Part::bytes(VOICE_M4A.to_vec()).file_name("vocal.m4a").mime_str("audio/mp4").unwrap();
    let form = reqwest::multipart::Form::new().text("purpose", "voice").part("file", part);
    let upload = json_of(app.auth_post(&w.lea, "/media").multipart(form).send().await.unwrap(), 201).await;
    assert_matches_fixture("upload_voice", &upload);
    let media_id: Uuid = upload["id"].as_str().unwrap().parse().unwrap();
    // Over a minute, so that a summary is made and its type checked.
    sqlx::query("UPDATE media SET duration_ms = 90000 WHERE id = $1").bind(media_id).execute(&app.db).await.unwrap();

    let send = json!({"client_id": Uuid::new_v4(), "kind": "voice", "media_id": media_id});
    let sent = json_of(app.auth_post(&w.lea, &format!("/conversations/{}/messages", w.group)).json(&send).send().await.unwrap(), 201).await;
    assert_matches_fixture("voice_message_pending", &sent);

    app.whisper.set_response(Ok("Je serai là samedi vers 19h avec les desserts.".into()));
    app.ai.set_response(Ok("Léa arrive samedi vers 19h avec les desserts.".into()));
    assert!(bijsender::transcription::worker::run_once(&app.state).await.unwrap());
    let done = app.messages(&w.tom, w.group).await.last().unwrap().clone();
    assert_eq!(done["voice"]["status"], "done");
    assert!(done["voice"]["summary"].is_string());
    assert_matches_fixture("voice_message", &done);
}

#[tokio::test]
async fn video_upload_and_message_match_the_contract() {
    let w = world().await;
    let app = &w.app;
    let video = include_bytes!("fixtures/video-2s.mp4").to_vec();
    let mut poster = Vec::new();
    image::DynamicImage::ImageRgb8(image::RgbImage::new(32, 18))
        .write_to(&mut std::io::Cursor::new(&mut poster), image::ImageFormat::Jpeg)
        .unwrap();
    let form = reqwest::multipart::Form::new()
        .text("purpose", "video")
        .part("poster", reqwest::multipart::Part::bytes(poster).file_name("poster.jpg").mime_str("image/jpeg").unwrap())
        .part("file", reqwest::multipart::Part::bytes(video).file_name("clip.mp4").mime_str("video/mp4").unwrap());
    let upload = json_of(app.auth_post(&w.lea, "/media").multipart(form).send().await.unwrap(), 201).await;
    assert_matches_fixture("upload_video", &upload);

    let send = json!({"client_id": Uuid::new_v4(), "kind": "video", "media_id": upload["id"], "body": "Le premier pas de Jules"});
    let sent = json_of(app.auth_post(&w.lea, &format!("/conversations/{}/messages", w.group)).json(&send).send().await.unwrap(), 201).await;
    assert_matches_fixture("video_message", &sent);
}

#[tokio::test]
async fn file_upload_and_message_match_the_contract() {
    let w = world().await;
    let app = &w.app;
    let part = reqwest::multipart::Part::bytes(b"%PDF-1.7 compte rendu".to_vec()).file_name("compte-rendu.pdf").mime_str("application/pdf").unwrap();
    let form = reqwest::multipart::Form::new().text("purpose", "file").text("file_name", "Compte rendu été 2026.pdf").part("file", part);
    let upload = json_of(app.auth_post(&w.lea, "/media").multipart(form).send().await.unwrap(), 201).await;
    assert_matches_fixture("upload_file", &upload);

    let send = json!({"client_id": Uuid::new_v4(), "kind": "file", "media_id": upload["id"], "body": "Le compte rendu de la réunion"});
    let sent = json_of(app.auth_post(&w.lea, &format!("/conversations/{}/messages", w.group)).json(&send).send().await.unwrap(), 201).await;
    assert_matches_fixture("file_message", &sent);
}

#[tokio::test]
async fn the_ai_memory_matches_the_contract() {
    let w = world().await;
    let app = &w.app;
    app.seed_messages(w.group, w.tom.user_id, 5, "m").await;
    // The tower stays busy: the backfill is pending, so `backfill` is not null.
    app.ai.set_idle_busy(true);
    let on = json!({"ai_memory_enabled": true, "ai_memory_backfill": true});
    json_of(app.auth_patch(&w.lea, &format!("/conversations/{}", w.group)).json(&on).send().await.unwrap(), 200).await;
    app.insert_memory(w.group, "people", Some(w.tom.user_id), "Tom est végétarien.", &[1]).await;
    app.insert_memory(w.group, "topics", None, "Week-end à Lyon en préparation.", &[2]).await;
    app.insert_memory(w.group, "dynamics", None, "Débat récurrent sur les vacances.", &[3]).await;
    let memory = app.auth_get(&w.tom, &format!("/conversations/{}/ai/memory", w.group)).send().await.unwrap();
    assert_matches_fixture("ai_memory", &json_of(memory, 200).await);
}

#[tokio::test]
async fn poll_messages_match_the_contract() {
    let w = world().await;
    let app = &w.app;
    let closes = (time::OffsetDateTime::now_utc() + time::Duration::days(2)).format(&time::format_description::well_known::Rfc3339).unwrap();
    let send = json!({"client_id": Uuid::new_v4(), "kind": "poll", "poll": {
        "question": "Où dîner samedi ?", "options": ["Pizza", "Sushis"], "allow_add": true, "closes_at": closes}});
    let poll = json_of(app.auth_post(&w.lea, &format!("/conversations/{}/messages", w.group)).json(&send).send().await.unwrap(), 201).await;
    let id = poll["id"].as_str().unwrap().to_string();
    let added = app.auth_post(&w.tom, &format!("/messages/{id}/poll/options")).json(&json!({"text": "Tacos"})).send().await.unwrap();
    json_of(added, 200).await;
    let pizza = poll["poll"]["options"][0]["id"].clone();
    json_of(app.auth_put(&w.tom, &format!("/messages/{id}/poll/votes")).json(&json!({"option_ids": [pizza]})).send().await.unwrap(), 200).await;
    let voted = json_of(app.auth_put(&w.lea, &format!("/messages/{id}/poll/votes")).json(&json!({"option_ids": [pizza]})).send().await.unwrap(), 200).await;
    assert_matches_fixture("poll_message", &voted);

    let send = json!({"client_id": Uuid::new_v4(), "kind": "poll", "poll": {
        "question": "Quelles dates pour les vacances ?", "options": ["Juillet", "Août"], "multiple": true, "anonymous": true}});
    let poll = json_of(app.auth_post(&w.tom, &format!("/conversations/{}/messages", w.group)).json(&send).send().await.unwrap(), 201).await;
    let id = poll["id"].as_str().unwrap().to_string();
    let both: Vec<Value> = poll["poll"]["options"].as_array().unwrap().iter().map(|o| o["id"].clone()).collect();
    json_of(app.auth_put(&w.tom, &format!("/messages/{id}/poll/votes")).json(&json!({"option_ids": both})).send().await.unwrap(), 200).await;
    let closed = json_of(app.auth_post(&w.tom, &format!("/messages/{id}/poll/close")).send().await.unwrap(), 200).await;
    assert_matches_fixture("poll_message_anonymous", &closed);
}

#[tokio::test]
async fn translated_message_matches_the_contract() {
    let w = world().await;
    w.app.ai.set_response(Ok(json!({ "source": "fr", "text": "See you Saturday?" }).to_string()));
    let send = json!({"client_id": Uuid::new_v4(), "kind": "text", "body": "/traduire anglais On se voit samedi ?", "locale": "fr-FR"});
    let sent = json_of(w.app.auth_post(&w.lea, &format!("/conversations/{}/messages", w.group)).json(&send).send().await.unwrap(), 201).await;
    assert_eq!(sent["translation"]["original"], "On se voit samedi ?");
    assert_matches_fixture("translated_message", &sent);
}

#[tokio::test]
async fn private_translation_matches_the_contract() {
    let w = world().await;
    let sent = w.app.send_text(&w.lea, w.group, "See you Saturday?").await;
    w.app.ai.set_response(Ok(json!({ "source": "en", "text": "On se voit samedi ?" }).to_string()));
    let path = format!("/messages/{}/translation", sent["id"].as_str().unwrap());
    let translated = json_of(w.app.auth_post(&w.lea, &path).json(&json!({ "lang": "fr" })).send().await.unwrap(), 200).await;
    assert_matches_fixture("private_translation", &translated);
    assert_matches_fixture("translation_languages", &json_of(w.app.auth_get(&w.lea, "/translation/languages").send().await.unwrap(), 200).await);
}

#[tokio::test]
async fn gif_message_matches_the_contract() {
    let w = world().await;
    let app = &w.app;
    let part = reqwest::multipart::Part::bytes(ANIMATED_WEBP.to_vec()).file_name("chat.webp").mime_str("image/webp").unwrap();
    let form = reqwest::multipart::Form::new().part("file", part);
    let upload = json_of(app.auth_post(&w.lea, "/media").multipart(form).send().await.unwrap(), 201).await;
    let send = json!({"client_id": Uuid::new_v4(), "kind": "image", "media_id": upload["id"]});
    let sent = json_of(app.auth_post(&w.lea, &format!("/conversations/{}/messages", w.group)).json(&send).send().await.unwrap(), 201).await;
    assert_eq!(sent["image"]["animated"], true);
    assert_matches_fixture("gif_message", &sent);
}

#[tokio::test]
async fn gif_search_and_upload_match_the_contract() {
    let klipy = common::klipy::FakeKlipy::start().await;
    let app = TestApp::spawn_with(|c| klipy.configure(c)).await;
    let lea = app.register("Léa").await;
    let search = json_of(app.auth_get(&lea, "/gifs/search?q=chat").send().await.unwrap(), 200).await;
    assert_matches_fixture("gif_search", &search);
    let id = search["items"][0]["id"].as_str().unwrap().to_string();
    let form = reqwest::multipart::Form::new().text("purpose", "gif").text("gif_id", id);
    let upload = json_of(app.auth_post(&lea, "/media").multipart(form).send().await.unwrap(), 201).await;
    assert_matches_fixture("upload_gif", &upload);
}

#[tokio::test]
async fn bijoux_match_the_contract() {
    let w = world().await;
    let app = &w.app;
    let in_days = |d: i64| (time::OffsetDateTime::now_utc() + time::Duration::days(d)).format(&time::format_description::well_known::Rfc3339).unwrap();

    let part = reqwest::multipart::Part::bytes(png(1800, 900)).file_name("banner.png").mime_str("image/png").unwrap();
    let form = reqwest::multipart::Form::new().part("file", part).text("purpose", "banner");
    let banner = json_of(app.auth_post(&w.lea, "/media").multipart(form).send().await.unwrap(), 201).await;
    assert_eq!(banner["width"], 1600);

    let public = json!({
        "client_id": Uuid::new_v4(), "title": "Les 30 ans de Rob", "description": "Apportez un gâteau.", "location": "Le Perchoir",
        "starts_at": in_days(5), "ends_at": in_days(6), "banner_media_id": banner["id"], "visibility": "public",
        "origin_conversation_id": w.group, "invite_user_ids": [w.tom.user_id],
    });
    let created = json_of(app.auth_post(&w.lea, "/bijoux").json(&public).send().await.unwrap(), 201).await;
    assert_matches_fixture("bijou", &created);
    let card = app.messages(&w.lea, w.group).await.pop().unwrap();
    assert_matches_fixture("bijou_message", &card);

    // A private Bijou shared in « Famille »: Tom, not invited, reads the reduced card.
    let private = json!({"client_id": Uuid::new_v4(), "title": "Surprise pour Rob", "starts_at": in_days(7), "origin_conversation_id": w.group});
    json_of(app.auth_post(&w.lea, "/bijoux").json(&private).send().await.unwrap(), 201).await;
    let hidden = app.messages(&w.tom, w.group).await.pop().unwrap();
    assert_eq!(hidden["bijou"]["visible"], false);
    assert_matches_fixture("bijou_message_hidden", &hidden);

    assert_matches_fixture("bijoux_page", &json_of(app.auth_get(&w.lea, "/bijoux").send().await.unwrap(), 200).await);
    let of_group = json_of(app.auth_get(&w.lea, &format!("/conversations/{}/bijoux", w.group)).send().await.unwrap(), 200).await;
    assert_eq!(of_group["bijoux"].as_array().unwrap().len(), 2);
    assert_matches_fixture("conversation_bijoux", &of_group);
    assert_matches_fixture("calendar_feed", &json_of(app.auth_get(&w.lea, "/me/calendar-feed").send().await.unwrap(), 200).await);

    propose_a_bijou(&w).await;
    assert_matches_fixture("bijou_suggestion", &json_of(app.auth_get(&w.lea, "/bijoux/suggestions").send().await.unwrap(), 200).await);
}

#[tokio::test]
async fn reminders_match_the_contract() {
    let w = world().await;
    let quoted: Value = json_of(
        w.app.auth_post(&w.lea, &format!("/conversations/{}/messages", w.group)).json(&json!({ "client_id": "q", "kind": "text", "body": "/rappelatous 1 an Le PSG gagne la LDC" })).send().await.unwrap(),
        201,
    )
    .await;
    let reply_to: Uuid = quoted["id"].as_str().unwrap().parse().unwrap();
    let shared = json_of(
        w.app.auth_post(&w.lea, &format!("/conversations/{}/reminders", w.group)).json(&json!({ "client_id": "s", "text": "/rappel demain Acheter le gâteau", "reply_to_id": reply_to })).send().await.unwrap(),
        201,
    )
    .await;
    assert_matches_fixture("reminder", &shared);
    w.app.auth_post(&w.lea, &format!("/conversations/{}/reminders", w.group)).json(&json!({ "client_id": "p", "text": "/rappelperso lundi Appeler le plombier" })).send().await.unwrap();
    let list = json_of(w.app.auth_get(&w.lea, "/me/reminders").send().await.unwrap(), 200).await;
    assert_eq!(list.as_array().unwrap().len(), 3);
    assert_matches_fixture("reminders", &list);
}

#[tokio::test]
async fn bijou_draft_matches_the_contract() {
    let w = world().await;
    let draft = json_of(w.app.auth_post(&w.lea, "/commands/bijou-draft").json(&json!({ "text": "Soirée chez Max /bijou samedi 21h" })).send().await.unwrap(), 200).await;
    assert_matches_fixture("bijou_draft", &draft);
}

/// A request to every operation of `contract/openapi.json`, without credentials: the routes it says need a device token
/// answer 401 `invalid_credentials`, the agents' `/mcp` a 401, and the public routes never ask for a token.
#[tokio::test]
async fn the_api_description_says_which_routes_need_a_token() {
    let app = TestApp::spawn().await;
    let spec: Value = bijsender::openapi::description();
    let mut problems = Vec::new();
    for (path, operations) in spec["paths"].as_object().unwrap() {
        let url = path
            .replace("{emoji}", "%F0%9F%91%8D")
            .replace("{file}", &format!("{}.ics", "0".repeat(64)))
            .replace("{id}", &Uuid::new_v4().to_string())
            .replace("{user_id}", &Uuid::new_v4().to_string())
            .replace("{device_id}", &Uuid::new_v4().to_string());
        for (method, operation) in operations.as_object().unwrap() {
            let security = operation.get("security").unwrap_or(&spec["security"]);
            let mut request = app.http.request(method.to_uppercase().parse().unwrap(), format!("{}{url}", app.base));
            if method != "get" {
                request = request.header("Content-Type", "application/json").body("{}");
            }
            let resp = request.send().await.unwrap();
            let status = resp.status().as_u16();
            let code = resp.json::<Value>().await.ok().and_then(|b| b["error"]["code"].as_str().map(str::to_string));
            let asks_for_a_token = status == 401 && code.as_deref() == Some("invalid_credentials");
            let schemes: Vec<&str> =
                security.as_array().unwrap().iter().flat_map(|s| s.as_object().unwrap().keys().map(String::as_str)).collect();
            let fine = if schemes.is_empty() {
                !asks_for_a_token
            } else if schemes.contains(&"bearerAuth") {
                asks_for_a_token
            } else {
                status == 401
            };
            if !fine {
                problems.push(format!("{method} {path} ({schemes:?}): {status} {code:?}"));
            }
        }
    }
    assert!(problems.is_empty(), "routes whose authentication differs from contract/openapi.json:\n{}", problems.join("\n"));
}

#[tokio::test]
async fn the_api_description_is_served_with_this_server_and_its_examples() {
    let app = TestApp::spawn().await;
    let resp = app.get("/openapi.json").send().await.unwrap();
    assert_eq!(resp.status(), 200);
    assert_eq!(resp.headers()["content-type"], "application/json");
    assert_eq!(resp.headers()["access-control-allow-origin"], "*");
    assert_eq!(resp.headers()["cache-control"], "no-cache");
    let spec: Value = resp.json().await.unwrap();
    assert_eq!(spec["openapi"], "3.1.0");
    assert_eq!(spec["servers"], json!([{ "url": "http://localhost" }]));
    assert_eq!(spec["components"]["examples"]["session"]["value"]["user"]["display_name"], "Léa");

    let resp = app.get("/docs/api").send().await.unwrap();
    assert_eq!(resp.status(), 200);
    assert_eq!(resp.headers()["content-type"], "text/html; charset=utf-8");
    assert!(resp.headers()["content-security-policy"].to_str().unwrap().starts_with("default-src 'none'"));
    assert_eq!(resp.headers()["x-content-type-options"], "nosniff");
    let html = resp.text().await.unwrap();
    assert!(html.contains("id=\"op-sendMessage\""));
    assert!(html.contains("<a href=\"/openapi.json\">"));
}
