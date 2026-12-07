mod common;

use common::{assert_error, Session, TestApp, BOT_ID};
use serde_json::Value;
use uuid::Uuid;

fn id_of(message: &Value) -> Uuid {
    message["id"].as_str().unwrap().parse().unwrap()
}

async fn react(app: &TestApp, s: &Session, message: &Value, emoji: &str) {
    let id = id_of(message);
    let resp = app.auth_put(s, &format!("/messages/{id}/reactions/{emoji}")).send().await.unwrap();
    assert_eq!(resp.status(), 204, "react {emoji}");
}

async fn unreact(app: &TestApp, s: &Session, message: &Value, emoji: &str) {
    let id = id_of(message);
    let resp = app.auth_delete(s, &format!("/messages/{id}/reactions/{emoji}")).send().await.unwrap();
    assert_eq!(resp.status(), 204, "unreact {emoji}");
}

/// Moves every reaction of `message` `days` days into the past.
async fn age_reactions(app: &TestApp, message: &Value, days: i32) {
    sqlx::query("UPDATE reactions SET created_at = now() - make_interval(days => $2) WHERE message_id = $1")
        .bind(id_of(message)).bind(days).execute(&app.db).await.unwrap();
}

async fn leaderboard(app: &TestApp, s: &Session, conv: Uuid) -> Value {
    let resp = app.auth_get(s, &format!("/conversations/{conv}/leaderboard")).send().await.unwrap();
    assert_eq!(resp.status(), 200, "leaderboard");
    resp.json().await.unwrap()
}

fn scores(board: &Value) -> Vec<(String, i64)> {
    board["entries"].as_array().unwrap().iter()
        .map(|e| (e["user_id"].as_str().unwrap().to_string(), e["score"].as_i64().unwrap()))
        .collect()
}

/// Alice (admin), Bob, Carol in « Amis ».
async fn three_friends(app: &TestApp) -> (Session, Session, Session, Uuid) {
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let carol = app.register("Carol").await;
    let conv = app.create_group(&alice, "Amis", &[bob.user_id, carol.user_id]).await;
    (alice, bob, carol, conv)
}

#[tokio::test]
async fn leaderboard_counts_reactions_received_since_the_beginning() {
    let app = TestApp::spawn().await;
    let (alice, bob, carol, conv) = three_friends(&app).await;
    let from_bob = app.send_text(&bob, conv, "Bob parle").await;
    let from_alice = app.send_text(&alice, conv, "Alice parle").await;
    react(&app, &alice, &from_bob, "👍").await;
    react(&app, &carol, &from_bob, "❤️").await;
    react(&app, &bob, &from_bob, "😂").await; // own message: not counted
    react(&app, &bob, &from_alice, "👍").await;

    let board = leaderboard(&app, &carol, conv).await;
    assert_eq!(scores(&board), vec![(bob.user_id.to_string(), 2), (alice.user_id.to_string(), 1)]);
    let created: time::OffsetDateTime = sqlx::query_scalar("SELECT created_at FROM conversations WHERE id = $1")
        .bind(conv).fetch_one(&app.db).await.unwrap();
    let since = time::OffsetDateTime::parse(board["since"].as_str().unwrap(), &time::format_description::well_known::Rfc3339).unwrap();
    assert_eq!(since, created, "since = the group's creation");

    // Old reactions still count: no window.
    age_reactions(&app, &from_bob, 400).await;
    assert_eq!(scores(&leaderboard(&app, &carol, conv).await), vec![(bob.user_id.to_string(), 2), (alice.user_id.to_string(), 1)]);
}

#[tokio::test]
async fn leaderboard_skips_deleted_and_system_messages_and_the_bot() {
    let app = TestApp::spawn().await;
    let (alice, bob, carol, conv) = three_friends(&app).await;
    let bot: Uuid = BOT_ID.parse().unwrap();
    sqlx::query("INSERT INTO members (conversation_id, user_id, role) VALUES ($1, $2, 'member')")
        .bind(conv).bind(bot).execute(&app.db).await.unwrap();
    let deleted = app.send_text(&bob, conv, "effacé").await;
    react(&app, &alice, &deleted, "👍").await;
    sqlx::query("UPDATE messages SET deleted_at = now(), body = '' WHERE id = $1")
        .bind(id_of(&deleted)).execute(&app.db).await.unwrap();
    app.seed_messages(conv, bot, 1, "ia").await;
    let bot_message: Uuid = sqlx::query_scalar("SELECT id FROM messages WHERE author_id = $1").bind(bot).fetch_one(&app.db).await.unwrap();
    sqlx::query("INSERT INTO reactions (message_id, user_id, emoji) VALUES ($1, $2, '👍')")
        .bind(bot_message).bind(alice.user_id).execute(&app.db).await.unwrap();
    // A `system` line written by Carol, reacted to by Alice: not counted.
    let system = Uuid::new_v4();
    sqlx::query(
        "WITH s AS (UPDATE conversations SET last_seq = last_seq + 1 WHERE id = $1 RETURNING last_seq)
         INSERT INTO messages (id, conversation_id, seq, author_id, kind, body)
         SELECT $3, $1, (SELECT last_seq FROM s), $2, 'system', 'ligne'",
    )
    .bind(conv).bind(carol.user_id).bind(system).execute(&app.db).await.unwrap();
    sqlx::query("INSERT INTO reactions (message_id, user_id, emoji) VALUES ($1, $2, '🎉')")
        .bind(system).bind(alice.user_id).execute(&app.db).await.unwrap();
    // The bot's own reaction counts for Carol.
    let from_carol = app.send_text(&carol, conv, "Carol parle").await;
    sqlx::query("INSERT INTO reactions (message_id, user_id, emoji) VALUES ($1, $2, '🔥')")
        .bind(id_of(&from_carol)).bind(bot).execute(&app.db).await.unwrap();

    assert_eq!(scores(&leaderboard(&app, &alice, conv).await), vec![(carol.user_id.to_string(), 1)]);
}

#[tokio::test]
async fn leaderboard_is_for_members_of_groups_only() {
    let app = TestApp::spawn().await;
    let (alice, bob, _carol, conv) = three_friends(&app).await;
    let dave = app.register("Dave").await;
    let resp = app.auth_get(&dave, &format!("/conversations/{conv}/leaderboard")).send().await.unwrap();
    assert_error(resp, 403, "not_member").await;
    let direct = app.create_direct(&alice, bob.user_id).await;
    let resp = app.auth_get(&alice, &format!("/conversations/{direct}/leaderboard")).send().await.unwrap();
    assert_error(resp, 404, "not_found").await;
}

#[tokio::test]
async fn conversation_carries_king_user_id() {
    let app = TestApp::spawn().await;
    let (alice, _bob, _carol, conv) = three_friends(&app).await;
    let snapshot = app.sync_from(&alice, 0).await;
    let c = snapshot["snapshot"]["conversations"].as_array().unwrap().iter().find(|c| c["id"] == conv.to_string()).unwrap().clone();
    assert!(c.get("king_user_id").is_some(), "the key is always present");
    assert!(c["king_user_id"].is_null());
}

async fn king(app: &TestApp, conv: Uuid) -> Option<Uuid> {
    sqlx::query_scalar("SELECT king_user_id FROM conversations WHERE id = $1").bind(conv).fetch_one(&app.db).await.unwrap()
}

async fn announcements(app: &TestApp, conv: Uuid) -> Vec<String> {
    sqlx::query_scalar("SELECT body FROM messages WHERE conversation_id = $1 AND kind = 'system' AND body LIKE '👑%' ORDER BY seq")
        .bind(conv).fetch_all(&app.db).await.unwrap()
}

#[tokio::test]
async fn a_reaction_crowns_the_most_reacted_member_once_without_push() {
    let app = TestApp::spawn().await;
    let (alice, bob, _carol, conv) = three_friends(&app).await;
    let from_bob = app.send_text(&bob, conv, "Bob parle").await;
    let pushes = app.push.sent().len();
    let c0 = app.cursor(&alice).await;

    react(&app, &alice, &from_bob, "👍").await;
    assert_eq!(king(&app, conv).await, Some(bob.user_id));
    assert_eq!(announcements(&app, conv).await, vec!["👑 Bob est le nouveau roi de la conversation".to_string()]);
    assert_eq!(app.push.sent().len(), pushes, "a crown is never pushed");
    let events = app.events_since(&alice, c0).await;
    let updated = events.iter().find(|e| e["type"] == "conversation.updated").expect("conversation.updated");
    assert_eq!(updated["payload"]["conversation"]["king_user_id"], bob.user_id.to_string());
    assert_eq!(leaderboard(&app, &alice, conv).await["king_user_id"], bob.user_id.to_string());

    // Same king again: nothing new.
    react(&app, &alice, &from_bob, "❤️").await;
    assert_eq!(announcements(&app, conv).await.len(), 1);
}

#[tokio::test]
async fn the_king_keeps_the_crown_on_a_tie_and_announcements_wait_24_hours() {
    let app = TestApp::spawn().await;
    let (alice, bob, carol, conv) = three_friends(&app).await;
    let from_bob = app.send_text(&bob, conv, "Bob parle").await;
    let from_carol = app.send_text(&carol, conv, "Carol parle").await;
    react(&app, &alice, &from_bob, "👍").await;
    react(&app, &alice, &from_carol, "👍").await;
    assert_eq!(king(&app, conv).await, Some(bob.user_id), "tie: Bob stays king");

    react(&app, &bob, &from_carol, "❤️").await;
    assert_eq!(king(&app, conv).await, Some(carol.user_id), "Carol overtakes");
    assert_eq!(announcements(&app, conv).await.len(), 1, "second change within 24 h: not announced");

    sqlx::query("UPDATE conversations SET king_announced_at = now() - interval '25 hours' WHERE id = $1")
        .bind(conv).execute(&app.db).await.unwrap();
    react(&app, &carol, &from_bob, "❤️").await;
    react(&app, &alice, &from_bob, "😂").await;
    assert_eq!(king(&app, conv).await, Some(bob.user_id));
    assert_eq!(
        announcements(&app, conv).await,
        vec!["👑 Bob est le nouveau roi de la conversation".to_string(), "👑 Bob est le nouveau roi de la conversation".to_string()]
    );
}

#[tokio::test]
async fn removing_the_last_reaction_removes_the_king_silently() {
    let app = TestApp::spawn().await;
    let (alice, bob, _carol, conv) = three_friends(&app).await;
    let from_bob = app.send_text(&bob, conv, "Bob parle").await;
    react(&app, &alice, &from_bob, "👍").await;
    unreact(&app, &alice, &from_bob, "👍").await;
    assert_eq!(king(&app, conv).await, None);
    assert_eq!(announcements(&app, conv).await.len(), 1, "no line when the crown just goes");
}

#[tokio::test]
async fn a_king_who_leaves_loses_the_crown_at_once() {
    let app = TestApp::spawn().await;
    let (alice, bob, carol, conv) = three_friends(&app).await;
    let from_bob = app.send_text(&bob, conv, "Bob parle").await;
    let from_carol = app.send_text(&carol, conv, "Carol parle").await;
    react(&app, &alice, &from_bob, "👍").await;
    react(&app, &carol, &from_bob, "❤️").await;
    react(&app, &alice, &from_carol, "👍").await;
    assert_eq!(king(&app, conv).await, Some(bob.user_id));

    // Bob leaves on his own: Carol is crowned right away, without waiting for the periodic pass.
    let resp = app.auth_delete(&bob, &format!("/conversations/{conv}/members/{}", bob.user_id)).send().await.unwrap();
    assert!(resp.status().is_success(), "Bob leaves");
    assert_eq!(king(&app, conv).await, Some(carol.user_id));

    // Carol removed by the admin: no one left with reactions, no king.
    let resp = app.auth_delete(&alice, &format!("/conversations/{conv}/members/{}", carol.user_id)).send().await.unwrap();
    assert!(resp.status().is_success(), "Carol removed");
    assert_eq!(king(&app, conv).await, None);
}

#[tokio::test]
async fn the_periodic_pass_follows_departures_and_keeps_old_reactions() {
    let app = TestApp::spawn().await;
    let (alice, bob, carol, conv) = three_friends(&app).await;
    let from_bob = app.send_text(&bob, conv, "Bob parle").await;
    let from_carol = app.send_text(&carol, conv, "Carol parle").await;
    react(&app, &alice, &from_bob, "👍").await;
    react(&app, &carol, &from_bob, "❤️").await;
    react(&app, &alice, &from_carol, "👍").await;
    assert_eq!(king(&app, conv).await, Some(bob.user_id));

    // Bob leaves: the next pass crowns Carol.
    let resp = app.auth_delete(&alice, &format!("/conversations/{conv}/members/{}", bob.user_id)).send().await.unwrap();
    assert!(resp.status().is_success(), "remove Bob");
    bijsender::stats::recompute_all_kings(&app.state).await.unwrap();
    assert_eq!(king(&app, conv).await, Some(carol.user_id));

    // Old reactions keep the crown: there is no window.
    age_reactions(&app, &from_carol, 400).await;
    bijsender::stats::recompute_all_kings(&app.state).await.unwrap();
    assert_eq!(king(&app, conv).await, Some(carol.user_id));

    // Carol's only reacted message is deleted: no king left.
    sqlx::query("UPDATE messages SET deleted_at = now(), body = '' WHERE id = $1")
        .bind(id_of(&from_carol)).execute(&app.db).await.unwrap();
    bijsender::stats::recompute_all_kings(&app.state).await.unwrap();
    assert_eq!(king(&app, conv).await, None);
}

#[tokio::test]
async fn direct_conversations_never_have_a_king() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    let from_bob = app.send_text(&bob, conv, "salut").await;
    react(&app, &alice, &from_bob, "👍").await;
    bijsender::stats::recompute_all_kings(&app.state).await.unwrap();
    assert_eq!(king(&app, conv).await, None);
    assert!(announcements(&app, conv).await.is_empty());
}

async fn my_stats(app: &TestApp, s: &Session, period: &str) -> Value {
    let resp = app.auth_get(s, &format!("/users/me/stats?period={period}")).send().await.unwrap();
    assert_eq!(resp.status(), 200, "stats {period}");
    resp.json().await.unwrap()
}

#[tokio::test]
async fn my_stats_count_received_and_given_with_tops() {
    let app = TestApp::spawn().await;
    let (alice, bob, carol, conv) = three_friends(&app).await;
    let star = app.send_text(&bob, conv, "Le message star").await;
    let other = app.send_text(&bob, conv, "Un autre").await;
    let from_alice = app.send_text(&alice, conv, "Alice parle").await;
    let direct = app.create_direct(&bob, carol.user_id).await;
    let in_direct = app.send_text(&bob, direct, "en privé").await;
    react(&app, &alice, &star, "👍").await;
    react(&app, &carol, &star, "👍").await;
    react(&app, &carol, &other, "❤️").await;
    react(&app, &carol, &in_direct, "😂").await;
    react(&app, &bob, &star, "🔥").await; // own: never counted
    react(&app, &bob, &from_alice, "🎉").await;

    let s = my_stats(&app, &bob, "week").await;
    assert_eq!(s["period"], "week");
    assert_eq!(s["received"], 4);
    assert_eq!(s["given"], 1);
    assert_eq!(s["received_previous"], 0);
    assert_eq!(s["given_previous"], 0);
    assert_eq!(s["fans"], serde_json::json!([
        {"user_id": carol.user_id, "count": 3}, {"user_id": alice.user_id, "count": 1}
    ]));
    assert_eq!(s["favorites"], serde_json::json!([{"user_id": alice.user_id, "count": 1}]));
    assert_eq!(s["top_received_emoji"], "👍");
    assert_eq!(s["top_given_emoji"], "🎉");
    assert_eq!(s["star_message"]["message_id"], star["id"]);
    assert_eq!(s["star_message"]["count"], 2);
    assert_eq!(s["star_message"]["body"], "Le message star");
    assert_eq!(s["star_message"]["kind"], "text");
    assert_eq!(s["crowns"], serde_json::json!([conv]));
}

#[tokio::test]
async fn my_stats_keep_the_top_10_fans_and_favorites() {
    let app = TestApp::spawn().await;
    let bob = app.register("Bob").await;
    let mut friends = Vec::new();
    for i in 0..11 {
        friends.push(app.register(&format!("Ami {i}")).await);
    }
    let ids: Vec<Uuid> = friends.iter().map(|f| f.user_id).collect();
    let conv = app.create_group(&bob, "Bande", &ids).await;
    let from_bob = app.send_text(&bob, conv, "Bob parle").await;
    for (i, friend) in friends.iter().enumerate() {
        let theirs = app.send_text(friend, conv, "Je parle").await;
        // Ami 0 reacts and is reacted to once, the ten others twice: Ami 0 is 11th both ways.
        let emojis: &[&str] = if i == 0 { &["👍"] } else { &["👍", "❤️"] };
        for emoji in emojis {
            react(&app, friend, &from_bob, emoji).await;
            react(&app, &bob, &theirs, emoji).await;
        }
    }

    let s = my_stats(&app, &bob, "week").await;
    for top in [&s["fans"], &s["favorites"]] {
        let top = top.as_array().unwrap();
        assert_eq!(top.len(), 10);
        assert!(top.iter().all(|p| p["count"] == 2), "{top:?}");
        assert!(top.iter().all(|p| p["user_id"] != serde_json::json!(friends[0].user_id)), "{top:?}");
    }
}

#[tokio::test]
async fn my_stats_previous_week_all_time_and_empty_periods() {
    let app = TestApp::spawn().await;
    let (alice, bob, _carol, conv) = three_friends(&app).await;
    let old = app.send_text(&bob, conv, "Vieux").await;
    react(&app, &alice, &old, "👍").await;
    age_reactions(&app, &old, 10).await;

    let week = my_stats(&app, &bob, "week").await;
    assert_eq!(week["received"], 0);
    assert_eq!(week["received_previous"], 1);
    assert_eq!(week["fans"], serde_json::json!([]));
    assert!(week["top_received_emoji"].is_null());
    assert!(week["star_message"].is_null());

    let all = my_stats(&app, &bob, "all").await;
    assert_eq!(all["received"], 1);
    assert!(all.get("received_previous").is_none(), "no previous period for all");

    let month = my_stats(&app, &bob, "month").await;
    assert!(month["received_previous"].is_number());

    let resp = app.auth_get(&bob, "/users/me/stats").send().await.unwrap();
    assert_eq!(resp.status(), 200, "week by default");
    let resp = app.auth_get(&bob, "/users/me/stats?period=year").send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
}

#[tokio::test]
async fn my_stats_ignore_conversations_i_left() {
    let app = TestApp::spawn().await;
    let (alice, bob, _carol, conv) = three_friends(&app).await;
    let from_bob = app.send_text(&bob, conv, "Bob parle").await;
    react(&app, &alice, &from_bob, "👍").await;
    let resp = app.auth_delete(&alice, &format!("/conversations/{conv}/members/{}", bob.user_id)).send().await.unwrap();
    assert!(resp.status().is_success());
    let s = my_stats(&app, &bob, "week").await;
    assert_eq!(s["received"], 0);
    assert_eq!(s["crowns"], serde_json::json!([]));
}
