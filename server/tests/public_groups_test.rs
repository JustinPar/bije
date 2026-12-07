//! Public and private groups (docs/superpowers/specs/2026-10-14-public-groups-design.md).

mod common;

use common::{assert_error, Session, TestApp, BOT_ID};
use serde_json::{json, Value};
use uuid::Uuid;

async fn create_public(app: &TestApp, admin: &Session, title: &str, member_ids: &[Uuid]) -> Uuid {
    let resp = app
        .auth_post(admin, "/conversations")
        .json(&json!({ "kind": "group", "title": title, "member_ids": member_ids, "visibility": "public" }))
        .send()
        .await
        .unwrap();
    assert_eq!(resp.status(), 201);
    let body: Value = resp.json().await.unwrap();
    assert_eq!(body["conversation"]["visibility"], "public");
    body["conversation"]["id"].as_str().unwrap().parse().unwrap()
}

async fn public_list(app: &TestApp, s: &Session) -> Vec<Value> {
    let resp = app.auth_get(s, "/conversations/public").send().await.unwrap();
    assert_eq!(resp.status(), 200);
    let body: Value = resp.json().await.unwrap();
    body["conversations"].as_array().unwrap().clone()
}

async fn join(app: &TestApp, s: &Session, conv: Uuid) -> reqwest::Response {
    app.auth_post(s, &format!("/conversations/{conv}/join")).send().await.unwrap()
}

async fn last_line(app: &TestApp, conv: Uuid) -> String {
    sqlx::query_scalar("SELECT body FROM messages WHERE conversation_id = $1 AND kind = 'system' ORDER BY seq DESC LIMIT 1")
        .bind(conv)
        .fetch_one(&app.db)
        .await
        .unwrap()
}

#[tokio::test]
async fn groups_are_private_by_default_and_directs_always_are() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;

    let resp = app.auth_post(&alice, "/conversations")
        .json(&json!({ "kind": "group", "title": "Famille", "member_ids": [bob.user_id] })).send().await.unwrap();
    let body: Value = resp.json().await.unwrap();
    assert_eq!(body["conversation"]["visibility"], "private");

    let resp = app.auth_post(&alice, "/conversations")
        .json(&json!({ "kind": "direct", "member_ids": [bob.user_id], "visibility": "private" })).send().await.unwrap();
    assert_eq!(resp.status(), 201);
    let body: Value = resp.json().await.unwrap();
    assert_eq!(body["conversation"]["visibility"], "private");

    let resp = app.auth_post(&alice, "/conversations")
        .json(&json!({ "kind": "direct", "member_ids": [bob.user_id], "visibility": "public" })).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
    let resp = app.auth_post(&alice, "/conversations")
        .json(&json!({ "kind": "group", "title": "X", "member_ids": [], "visibility": "everyone" })).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;

    // The database refuses a public direct conversation too.
    let direct = app.create_direct(&alice, bob.user_id).await;
    let refused = sqlx::query("UPDATE conversations SET visibility = 'public' WHERE id = $1").bind(direct).execute(&app.db).await;
    assert!(refused.is_err());
}

#[tokio::test]
async fn a_public_group_can_start_alone_and_is_listed_for_everyone() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let carol = app.register("Carol").await;
    let bot: Uuid = BOT_ID.parse().unwrap();

    let jardin = create_public(&app, &alice, "jardinage", &[bot]).await;
    let velo = create_public(&app, &bob, "Vélo", &[alice.user_id]).await;
    app.create_group(&alice, "Secret", &[bob.user_id]).await;
    app.auth_patch(&alice, &format!("/conversations/{jardin}")).json(&json!({ "description": "Graines et boutures", "avatar_emoji": "🌱" })).send().await.unwrap();

    let list = public_list(&app, &carol).await;
    let titles: Vec<&str> = list.iter().map(|c| c["title"].as_str().unwrap()).collect();
    assert_eq!(titles, ["jardinage", "Vélo"], "public groups only, by name ignoring case");
    assert_eq!(list[0]["id"], jardin.to_string());
    assert_eq!(list[0]["description"], "Graines et boutures");
    assert_eq!(list[0]["avatar_emoji"], "🌱");
    assert!(list[1]["avatar_emoji"].is_null());
    assert_eq!(list[0]["member_count"], 1, "the AI is not counted");
    assert_eq!(list[0]["is_member"], false);
    assert_eq!(list[1]["id"], velo.to_string());
    assert_eq!(list[1]["member_count"], 2);

    let list = public_list(&app, &alice).await;
    assert!(list.iter().all(|c| c["is_member"] == true));
}

#[tokio::test]
async fn joining_a_public_group_works_like_being_added() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = create_public(&app, &alice, "Vélo", &[]).await;
    app.send_text(&alice, conv, "Sortie dimanche ?").await;
    let alice_c0 = app.cursor(&alice).await;
    let bob_c0 = app.cursor(&bob).await;

    let resp = join(&app, &bob, conv).await;
    assert_eq!(resp.status(), 200);
    let body: Value = resp.json().await.unwrap();
    assert_eq!(body["conversation"]["id"], conv.to_string());
    let bob_m = body["members"].as_array().unwrap().iter().find(|m| m["user_id"] == bob.user_id.to_string()).unwrap().clone();
    assert_eq!(bob_m["role"], "admin", "the group's new_member_role, admin by default");
    assert_eq!(bob_m["last_read_seq"], body["conversation"]["last_seq"], "nothing unread for the newcomer");
    assert_eq!(last_line(&app, conv).await, "Bob a rejoint la conversation");

    // Bob's incremental sync brings the conversation and its messages (the bundle).
    let events = app.events_since(&bob, bob_c0).await;
    let bundle = events.iter().find(|e| e["type"] == "conversation.updated" && e["payload"]["messages"].is_array()).unwrap();
    let bodies: Vec<&str> = bundle["payload"]["messages"].as_array().unwrap().iter().map(|m| m["body"].as_str().unwrap()).collect();
    assert_eq!(bodies, ["Sortie dimanche ?", "Bob a rejoint la conversation"]);
    // Alice sees him arrive.
    let events = app.events_since(&alice, alice_c0).await;
    let types: Vec<&str> = events.iter().map(|e| e["type"].as_str().unwrap()).collect();
    assert!(types.starts_with(&["member.added", "message.new"]), "{types:?}");

    // Joining again: same answer, nothing happens.
    let c1 = app.cursor(&alice).await;
    let resp = join(&app, &bob, conv).await;
    assert_eq!(resp.status(), 200);
    assert!(app.events_since(&alice, c1).await.is_empty());
    let list = public_list(&app, &bob).await;
    assert_eq!(list[0]["is_member"], true);
    assert_eq!(list[0]["member_count"], 2);

    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    assert!(app.push.sent().is_empty(), "the join line never notifies");
}

#[tokio::test]
async fn only_public_groups_can_be_joined() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let carol = app.register("Carol").await;
    let private = app.create_group(&alice, "Secret", &[bob.user_id]).await;
    let direct = app.create_direct(&alice, bob.user_id).await;
    for id in [private, direct, Uuid::new_v4()] {
        assert_error(join(&app, &carol, id).await, 404, "not_found").await;
    }
    let count: i64 = sqlx::query_scalar("SELECT count(*) FROM members WHERE user_id = $1").bind(carol.user_id).fetch_one(&app.db).await.unwrap();
    assert_eq!(count, 0);
}

#[tokio::test]
async fn the_owner_switches_visibility_with_a_system_line() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let carol = app.register("Carol").await;
    let conv = app.create_group(&alice, "Famille", &[bob.user_id]).await;
    let path = format!("/conversations/{conv}");
    let resp = app.auth_patch(&alice, &format!("{path}/members/{}", bob.user_id)).json(&json!({ "role": "member" })).send().await.unwrap();
    assert_eq!(resp.status(), 204);

    assert_error(app.auth_patch(&bob, &path).json(&json!({ "visibility": "public" })).send().await.unwrap(), 403, "not_admin").await;
    assert_error(app.auth_patch(&carol, &path).json(&json!({ "visibility": "public" })).send().await.unwrap(), 403, "not_member").await;
    assert_error(app.auth_patch(&alice, &path).json(&json!({ "visibility": "open" })).send().await.unwrap(), 400, "bad_request").await;
    let direct = app.create_direct(&alice, bob.user_id).await;
    let resp = app.auth_patch(&alice, &format!("/conversations/{direct}")).json(&json!({ "visibility": "public" })).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;

    let c0 = app.cursor(&bob).await;
    let resp = app.auth_patch(&alice, &path).json(&json!({ "visibility": "public" })).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    let body: Value = resp.json().await.unwrap();
    assert_eq!(body["visibility"], "public");
    let events = app.events_since(&bob, c0).await;
    let line = events.iter().find(|e| e["type"] == "message.new").unwrap();
    assert_eq!(line["payload"]["message"]["body"], "Alice a rendu le groupe public");
    assert_eq!(line["payload"]["message"]["kind"], "system");
    let updated = events.iter().rev().find(|e| e["type"] == "conversation.updated").unwrap();
    assert_eq!(updated["payload"]["conversation"]["visibility"], "public");
    assert_eq!(public_list(&app, &carol).await.len(), 1);

    // Same value again: nothing announced. A rename leaves it alone.
    let c1 = app.cursor(&bob).await;
    app.auth_patch(&alice, &path).json(&json!({ "visibility": "public", "title": "Famille Martin" })).send().await.unwrap();
    assert!(app.events_since(&bob, c1).await.iter().all(|e| e["type"] != "message.new"));

    // Back to private: members stay, nobody else can find or join it.
    assert_eq!(join(&app, &carol, conv).await.status(), 200);
    let resp = app.auth_patch(&alice, &path).json(&json!({ "visibility": "private" })).send().await.unwrap();
    assert_eq!(resp.json::<Value>().await.unwrap()["visibility"], "private");
    assert_eq!(last_line(&app, conv).await, "Alice a rendu le groupe privé");
    assert!(public_list(&app, &carol).await.is_empty());
    let dave = app.register("Dave").await;
    assert_error(join(&app, &dave, conv).await, 404, "not_found").await;
    let snap = app.sync_from(&carol, 0).await;
    assert_eq!(snap["snapshot"]["conversations"][0]["visibility"], "private");
}

#[tokio::test]
async fn only_the_owner_changes_visibility() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_group(&alice, "Famille", &[bob.user_id]).await;
    let path = format!("/conversations/{conv}");
    let visibility = || async { sqlx::query_scalar::<_, String>("SELECT visibility FROM conversations WHERE id = $1").bind(conv).fetch_one(&app.db).await.unwrap() };

    // Bob is admin (the group's new member role), not owner: a real change is refused, the whole PATCH with it.
    let c0 = app.cursor(&alice).await;
    assert_error(app.auth_patch(&bob, &path).json(&json!({ "visibility": "public" })).send().await.unwrap(), 403, "forbidden").await;
    let resp = app.auth_patch(&bob, &path).json(&json!({ "visibility": "public", "title": "Ouvert" })).send().await.unwrap();
    assert_error(resp, 403, "forbidden").await;
    assert_eq!(visibility().await, "private");
    assert!(app.events_since(&alice, c0).await.is_empty());

    // The current value is no change: the rest of his edit goes through.
    let resp = app.auth_patch(&bob, &path).json(&json!({ "visibility": "private", "title": "Famille Martin" })).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    assert_eq!(resp.json::<Value>().await.unwrap()["title"], "Famille Martin");

    // Ownership moves: so does the switch.
    let resp = app.auth_put(&alice, &format!("{path}/owner")).json(&json!({ "user_id": bob.user_id })).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    assert_error(app.auth_patch(&alice, &path).json(&json!({ "visibility": "public" })).send().await.unwrap(), 403, "forbidden").await;
    assert_eq!(app.auth_patch(&bob, &path).json(&json!({ "visibility": "public" })).send().await.unwrap().status(), 200);
    assert_eq!(visibility().await, "public");
    assert_eq!(last_line(&app, conv).await, "Bob a rendu le groupe public");
}

fn member_of(body: &Value, user: Uuid) -> Value {
    body["members"].as_array().unwrap().iter().find(|m| m["user_id"] == user.to_string()).unwrap().clone()
}

#[tokio::test]
async fn joining_gives_the_groups_new_member_role() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let carol = app.register("Carol").await;
    let conv = create_public(&app, &alice, "Vélo", &[]).await;

    let body: Value = join(&app, &bob, conv).await.json().await.unwrap();
    assert_eq!(member_of(&body, bob.user_id)["role"], "admin");
    assert_eq!(body["conversation"]["owner_user_id"], alice.user_id.to_string(), "the owner stays");

    let resp = app.auth_patch(&alice, &format!("/conversations/{conv}")).json(&json!({ "new_member_role": "member" })).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    let body: Value = join(&app, &carol, conv).await.json().await.unwrap();
    assert_eq!(member_of(&body, carol.user_id)["role"], "member");
}

#[tokio::test]
async fn whoever_comes_back_to_an_abandoned_group_becomes_its_owner() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let bot: Uuid = BOT_ID.parse().unwrap();
    let conv = create_public(&app, &alice, "Vélo", &[bot]).await;
    let resp = app.auth_patch(&alice, &format!("/conversations/{conv}")).json(&json!({ "new_member_role": "member" })).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    let resp = app.auth_delete(&alice, &format!("/conversations/{conv}/members/{}", alice.user_id)).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    assert_eq!(public_list(&app, &bob).await[0]["member_count"], 0);
    let owner: Option<Uuid> = sqlx::query_scalar("SELECT owner_user_id FROM conversations WHERE id = $1").bind(conv).fetch_one(&app.db).await.unwrap();
    assert_eq!(owner, None, "a group without humans keeps no owner");

    let bob_c0 = app.cursor(&bob).await;
    let body: Value = join(&app, &bob, conv).await.json().await.unwrap();
    assert_eq!(member_of(&body, bob.user_id)["role"], "admin", "the owner is an admin, whatever new_member_role says");
    assert_eq!(body["conversation"]["owner_user_id"], bob.user_id.to_string());
    // His sync learns it too: the bundle carries the new owner.
    let events = app.events_since(&bob, bob_c0).await;
    let bundle = events.iter().rev().find(|e| e["type"] == "conversation.updated").unwrap();
    assert_eq!(bundle["payload"]["conversation"]["owner_user_id"], bob.user_id.to_string());

    let carol = app.register("Carol").await;
    let body: Value = join(&app, &carol, conv).await.json().await.unwrap();
    assert_eq!(member_of(&body, carol.user_id)["role"], "member");
    assert_eq!(body["conversation"]["owner_user_id"], bob.user_id.to_string());
}

#[tokio::test]
async fn simultaneous_joins_of_an_abandoned_group_make_a_single_owner() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let conv = create_public(&app, &alice, "Vélo", &[]).await;
    app.auth_patch(&alice, &format!("/conversations/{conv}")).json(&json!({ "new_member_role": "member" })).send().await.unwrap();
    app.auth_delete(&alice, &format!("/conversations/{conv}/members/{}", alice.user_id)).send().await.unwrap();

    let mut people = Vec::new();
    for i in 0..6 {
        people.push(app.register(&format!("P{i}")).await);
    }
    let answers = futures::future::join_all(people.iter().map(|p| join(&app, p, conv))).await;
    assert!(answers.iter().all(|r| r.status() == 200));

    let admins: Vec<Uuid> = sqlx::query_scalar("SELECT user_id FROM members WHERE conversation_id = $1 AND role = 'admin'")
        .bind(conv).fetch_all(&app.db).await.unwrap();
    assert_eq!(admins.len(), 1, "one owner, the only admin: {admins:?}");
    let owner: Option<Uuid> = sqlx::query_scalar("SELECT owner_user_id FROM conversations WHERE id = $1").bind(conv).fetch_one(&app.db).await.unwrap();
    assert_eq!(owner, Some(admins[0]));
}

// « Groupes publics » next to « Nouvelle conversation »: the dot and the activity
// (docs/superpowers/specs/2026-10-20-public-groups-discovery-design.md).

async fn seen(app: &TestApp, s: &Session) {
    let resp = app.auth_put(s, "/conversations/public/seen").send().await.unwrap();
    assert_eq!(resp.status(), 204);
}

fn new_titles(list: &[Value]) -> Vec<&str> {
    list.iter().filter(|c| c["is_new"] == true).map(|c| c["title"].as_str().unwrap()).collect()
}

async fn backdate(app: &TestApp, message: &Value, days: i64) {
    sqlx::query("UPDATE messages SET created_at = now() - make_interval(days => $2::int) WHERE id = $1")
        .bind(message["id"].as_str().unwrap().parse::<Uuid>().unwrap())
        .bind(days as i32)
        .execute(&app.db)
        .await
        .unwrap();
}

#[tokio::test]
async fn the_list_tells_how_alive_each_group_is() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let velo = create_public(&app, &alice, "Vélo", &[]).await;
    let calme = create_public(&app, &alice, "Calme", &[]).await;
    sqlx::query("UPDATE conversations SET created_at = now() - interval '100 days'").execute(&app.db).await.unwrap();

    // Oldest first, as they were written: one outside the 8 weeks, then weeks 1, 6 and 8 (twice).
    for days in [70, 50, 20, 3, 1] {
        let message = app.send_text(&alice, velo, "Sortie dimanche ?").await;
        backdate(&app, &message, days).await;
    }
    let deleted = app.send_text(&alice, velo, "oups").await;
    let id = deleted["id"].as_str().unwrap();
    assert_eq!(app.auth_delete(&alice, &format!("/messages/{id}")).send().await.unwrap().status(), 200);
    assert_eq!(join(&app, &bob, velo).await.status(), 200); // « Bob a rejoint la conversation »: a system line

    let list = public_list(&app, &bob).await;
    let velo_row = list.iter().find(|c| c["id"] == velo.to_string()).unwrap();
    assert_eq!(velo_row["activity"], json!([1, 0, 0, 0, 0, 1, 0, 2]), "neither deleted messages nor system lines");
    assert_eq!(velo_row["messages_per_month"], 2, "4 messages over 56 days");
    let last: String = sqlx::query_scalar(
        "SELECT to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS') FROM messages
         WHERE conversation_id = $1 AND kind = 'text' AND deleted_at IS NULL ORDER BY seq DESC LIMIT 1",
    )
    .bind(velo)
    .fetch_one(&app.db)
    .await
    .unwrap();
    assert!(velo_row["last_message_at"].as_str().unwrap().starts_with(&last), "the message of yesterday, not the deleted one");

    let calme_row = list.iter().find(|c| c["id"] == calme.to_string()).unwrap();
    assert_eq!(calme_row["activity"], json!([0, 0, 0, 0, 0, 0, 0, 0]));
    assert_eq!(calme_row["messages_per_month"], 0);
    assert_eq!(calme_row["last_message_at"], Value::Null);
}

#[tokio::test]
async fn a_young_group_counts_its_month_over_its_age() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let jeune = create_public(&app, &alice, "Jeune", &[]).await;
    sqlx::query("UPDATE conversations SET created_at = now() - interval '14 days'").execute(&app.db).await.unwrap();
    app.seed_messages(jeune, alice.user_id, 14, "m").await;
    let list = public_list(&app, &alice).await;
    assert_eq!(list[0]["messages_per_month"], 30, "14 messages in 14 days");
    assert_eq!(list[0]["activity"][7], 14);
}

#[tokio::test]
async fn new_groups_light_the_dot_until_my_next_visit() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let jardin = create_public(&app, &alice, "Jardin", &[]).await;

    // Never came: every public group I am not in is new. Mine never are.
    assert_eq!(new_titles(&public_list(&app, &bob).await), ["Jardin"]);
    assert!(new_titles(&public_list(&app, &alice).await).is_empty());

    seen(&app, &bob).await;
    assert!(new_titles(&public_list(&app, &bob).await).is_empty());

    // A group created public, and a private one made public, after my visit: new, and listed first.
    let velo = create_public(&app, &alice, "Vélo", &[]).await;
    let atelier = app.create_group(&alice, "Atelier", &[]).await;
    assert_eq!(app.auth_patch(&alice, &format!("/conversations/{atelier}")).json(&json!({ "visibility": "public" })).send().await.unwrap().status(), 200);
    let list = public_list(&app, &bob).await;
    let titles: Vec<&str> = list.iter().map(|c| c["title"].as_str().unwrap()).collect();
    assert_eq!(titles, ["Atelier", "Vélo", "Jardin"], "the new ones first, then by name");
    assert_eq!(new_titles(&list), ["Atelier", "Vélo"]);

    // Joining one is enough to make it not new; a visit takes care of the rest.
    assert_eq!(join(&app, &bob, velo).await.status(), 200);
    assert_eq!(new_titles(&public_list(&app, &bob).await), ["Atelier"]);
    seen(&app, &bob).await;
    assert!(new_titles(&public_list(&app, &bob).await).is_empty());
    assert_eq!(jardin, list[2]["id"].as_str().unwrap().parse::<Uuid>().unwrap());
}

#[tokio::test]
async fn everyone_hears_when_a_group_becomes_public_or_private() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let changed = |events: &[Value]| events.iter().filter(|e| e["type"] == "public_groups.changed").count();

    let since = app.cursor(&bob).await;
    app.create_group(&alice, "Secret", &[]).await;
    assert_eq!(changed(&app.events_since(&bob, since).await), 0, "a private group is nobody else's business");

    let since = app.cursor(&bob).await;
    let jardin = create_public(&app, &alice, "Jardin", &[]).await;
    let events = app.events_since(&bob, since).await;
    assert_eq!(changed(&events), 1);
    let event = events.iter().find(|e| e["type"] == "public_groups.changed").unwrap();
    assert_eq!(event["payload"], json!({}));
    assert_eq!(event["conversation_id"], Value::Null);

    let since = app.cursor(&bob).await;
    let patch = |v: &str| json!({ "visibility": v });
    app.auth_patch(&alice, &format!("/conversations/{jardin}")).json(&patch("public")).send().await.unwrap();
    assert_eq!(changed(&app.events_since(&bob, since).await), 0, "no change, no event");
    app.auth_patch(&alice, &format!("/conversations/{jardin}")).json(&patch("private")).send().await.unwrap();
    assert_eq!(changed(&app.events_since(&bob, since).await), 1);
}

#[tokio::test]
async fn my_visit_turns_the_dot_off_on_my_other_devices_only() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let bob_mac = app.second_device(&bob, "Bob").await;
    let changed = |events: &[Value]| events.iter().filter(|e| e["type"] == "public_groups.changed").count();
    create_public(&app, &alice, "Jardin", &[]).await;

    let since = app.cursor(&bob).await;
    seen(&app, &bob).await;
    assert_eq!(changed(&app.events_since(&bob_mac, since).await), 1);
    assert_eq!(changed(&app.events_since(&alice, since).await), 0, "private to me");
    assert!(new_titles(&public_list(&app, &bob_mac).await).is_empty(), "the same account on every device");

    // Nothing was new any more: nothing to tell.
    let since = app.cursor(&bob).await;
    seen(&app, &bob).await;
    assert_eq!(changed(&app.events_since(&bob_mac, since).await), 0);
}

async fn seen_at(app: &TestApp, s: &Session, listed_at: &str) {
    let resp = app.auth_put(s, "/conversations/public/seen").json(&json!({ "listed_at": listed_at })).send().await.unwrap();
    assert_eq!(resp.status(), 204);
}

async fn listed_at(app: &TestApp, s: &Session) -> String {
    let body: Value = app.auth_get(s, "/conversations/public").send().await.unwrap().json().await.unwrap();
    body["listed_at"].as_str().unwrap().to_string()
}

#[tokio::test]
async fn a_group_made_public_while_i_look_at_the_list_stays_new() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let bob_mac = app.second_device(&bob, "Bob").await;
    let changed = |events: &[Value]| events.iter().filter(|e| e["type"] == "public_groups.changed").count();
    create_public(&app, &alice, "Jardin", &[]).await;

    // Bob's list is read, then « Vélo » becomes public before his app records the visit.
    let listed = listed_at(&app, &bob).await;
    create_public(&app, &alice, "Vélo", &[]).await;
    let since = app.cursor(&bob).await;
    seen_at(&app, &bob, &listed).await;
    assert_eq!(new_titles(&public_list(&app, &bob).await), ["Vélo"], "not in the list Bob saw: still new");
    assert_eq!(changed(&app.events_since(&bob_mac, since).await), 1, "« Jardin » is no longer new");

    // An older list sent late does not bring « Jardin » back, and changes nothing: no event.
    let since = app.cursor(&bob).await;
    seen_at(&app, &bob, "2020-01-01T00:00:00Z").await;
    assert_eq!(new_titles(&public_list(&app, &bob).await), ["Vélo"]);
    assert_eq!(changed(&app.events_since(&bob_mac, since).await), 0);

    // A time to come counts as now; without a body, now as before.
    seen_at(&app, &bob, "2999-01-01T00:00:00Z").await;
    assert!(new_titles(&public_list(&app, &bob).await).is_empty());
    let future: bool = sqlx::query_scalar("SELECT public_groups_seen_at > now() FROM users WHERE id = $1")
        .bind(bob.user_id)
        .fetch_one(&app.db)
        .await
        .unwrap();
    assert!(!future, "never later than the time of the visit");
    create_public(&app, &alice, "Atelier", &[]).await;
    assert_eq!(new_titles(&public_list(&app, &bob).await), ["Atelier"]);
    seen(&app, &bob).await;
    assert!(new_titles(&public_list(&app, &bob).await).is_empty());
}
