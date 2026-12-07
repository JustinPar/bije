//! Polls (docs/superpowers/specs/2026-10-17-polls-design.md): creation, votes, anonymity, added answers, closing.

mod common;

use bijsender::bijoux::detect::DETECT_INTRO;
use common::{assert_error, Session, TestApp, BOT_ID};
use serde_json::{json, Value};
use uuid::Uuid;

async fn create_poll(app: &TestApp, s: &Session, conv: Uuid, poll: Value) -> Value {
    let resp = app
        .auth_post(s, &format!("/conversations/{conv}/messages"))
        .json(&json!({ "client_id": Uuid::new_v4(), "kind": "poll", "poll": poll }))
        .send()
        .await
        .unwrap();
    assert_eq!(resp.status(), 201);
    resp.json().await.unwrap()
}

fn option(poll: &Value, i: usize) -> Value {
    poll["poll"]["options"][i]["id"].clone()
}

async fn vote(app: &TestApp, s: &Session, poll: &Value, options: Value) -> reqwest::Response {
    app.auth_put(s, &format!("/messages/{}/poll/votes", poll["id"].as_str().unwrap())).json(&json!({ "option_ids": options })).send().await.unwrap()
}

async fn vote_ok(app: &TestApp, s: &Session, poll: &Value, options: Value) -> Value {
    let resp = vote(app, s, poll, options).await;
    assert_eq!(resp.status(), 200);
    resp.json().await.unwrap()
}

#[tokio::test]
async fn a_poll_is_a_message_with_its_answers_and_a_fallback_body() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    let group = app.create_group(&lea, "Famille", &[tom.user_id]).await;
    let poll = create_poll(&app, &lea, group, json!({ "question": " Où dîner ? ", "options": ["Pizza", "", " Sushis "] })).await;
    assert_eq!(poll["kind"], "poll");
    assert_eq!(poll["body"], "📊 Sondage : Où dîner ?\n• Pizza\n• Sushis\n(Mets Bije à jour pour voter.)");
    assert_eq!(poll["poll"]["question"], "Où dîner ?");
    let texts: Vec<&str> = poll["poll"]["options"].as_array().unwrap().iter().map(|o| o["text"].as_str().unwrap()).collect();
    assert_eq!(texts, ["Pizza", "Sushis"]);
    assert_eq!(poll["poll"]["my_votes"], json!([]), "the creator's answer carries my_votes");
    assert_eq!(poll["poll"]["voter_count"], 0);
    // Tom's apps see it in their history, with his (empty) votes.
    let seen = app.messages(&tom, group).await;
    assert_eq!(seen.last().unwrap()["poll"]["question"], "Où dîner ?");

    for bad in [
        json!({ "question": "", "options": ["A", "B"] }),
        json!({ "question": "Q ?", "options": ["A"] }),
        json!({ "question": "Q ?", "options": ["A", "a"] }),
        json!({ "question": "Q ?", "options": ["A", "B"], "closes_at": "2020-01-01T00:00:00Z" }),
    ] {
        let resp = app
            .auth_post(&lea, &format!("/conversations/{group}/messages"))
            .json(&json!({ "client_id": Uuid::new_v4(), "kind": "poll", "poll": bad }))
            .send()
            .await
            .unwrap();
        assert_error(resp, 400, "bad_request").await;
    }
    let resp = app
        .auth_post(&lea, &format!("/conversations/{group}/messages"))
        .json(&json!({ "client_id": Uuid::new_v4(), "kind": "poll" }))
        .send()
        .await
        .unwrap();
    assert_error(resp, 400, "bad_request").await;
}

#[tokio::test]
async fn one_answer_or_several_changed_and_taken_back() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    let group = app.create_group(&lea, "Famille", &[tom.user_id]).await;
    let single = create_poll(&app, &lea, group, json!({ "question": "Où ?", "options": ["Pizza", "Sushis"] })).await;
    let voted = vote_ok(&app, &tom, &single, json!([option(&single, 0)])).await;
    assert_eq!(voted["poll"]["my_votes"], json!([option(&single, 0)]));
    assert_eq!(voted["poll"]["options"][0]["voters"], json!([tom.user_id]));
    // Moving the vote.
    let moved = vote_ok(&app, &tom, &single, json!([option(&single, 1)])).await;
    assert_eq!((moved["poll"]["options"][0]["votes"].clone(), moved["poll"]["options"][1]["votes"].clone()), (json!(0), json!(1)));
    assert_error(vote(&app, &tom, &single, json!([option(&single, 0), option(&single, 1)])).await, 400, "bad_request").await;
    // Taking it back.
    let none = vote_ok(&app, &tom, &single, json!([])).await;
    assert_eq!(none["poll"]["voter_count"], 0);
    assert_eq!(none["poll"]["my_votes"], json!([]));
    // An answer of another poll.
    let other = create_poll(&app, &lea, group, json!({ "question": "Quand ?", "options": ["Samedi", "Dimanche"], "multiple": true })).await;
    assert_error(vote(&app, &tom, &single, json!([option(&other, 0)])).await, 404, "not_found").await;

    let both = vote_ok(&app, &tom, &other, json!([option(&other, 0), option(&other, 1)])).await;
    assert_eq!(both["poll"]["voter_count"], 1, "people, not votes");
    let lea_vote = vote_ok(&app, &lea, &other, json!([option(&other, 1)])).await;
    assert_eq!(lea_vote["poll"]["voter_count"], 2);
    assert_eq!(lea_vote["poll"]["options"][1]["votes"], 2);

    let outsider = app.register("Zoé").await;
    assert_error(vote(&app, &outsider, &single, json!([option(&single, 0)])).await, 403, "not_member").await;
}

#[tokio::test]
async fn an_anonymous_poll_never_names_its_voters() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    let group = app.create_group(&lea, "Famille", &[tom.user_id]).await;
    let poll = create_poll(&app, &lea, group, json!({ "question": "Qui est le meilleur cuisinier ?", "options": ["Léa", "Tom"], "anonymous": true })).await;
    let since = app.cursor(&lea).await;
    let tom_since = app.cursor(&tom).await;
    let voted = vote_ok(&app, &tom, &poll, json!([option(&poll, 0)])).await;
    assert_eq!(voted["poll"]["options"][0]["voters"], Value::Null);
    assert_eq!(voted["poll"]["options"][0]["votes"], 1);
    assert_eq!(voted["poll"]["my_votes"], json!([option(&poll, 0)]), "Tom sees his own vote");

    // Léa (the author) gets the totals, never Tom's vote.
    let events = app.events_since(&lea, since).await;
    let updated = events.iter().find(|e| e["type"] == "message.updated").unwrap();
    assert_eq!(updated["payload"]["message"]["poll"]["options"][0]["voters"], Value::Null);
    assert!(updated["payload"]["message"]["poll"].get("my_votes").is_none(), "shared events carry no my_votes");
    assert!(events.iter().all(|e| e["type"] != "poll.voted"));
    assert!(!serde_json::to_string(&events).unwrap().contains(&tom.user_id.to_string()), "Tom's id appears nowhere");
    // Tom's other devices learn his vote privately.
    let tom_events = app.events_since(&tom, tom_since).await;
    let private = tom_events.iter().find(|e| e["type"] == "poll.voted").unwrap();
    assert_eq!(private["payload"]["option_ids"], json!([option(&poll, 0)]));
    // His history and snapshot carry it too, Léa's do not.
    let history = app.messages(&tom, group).await;
    assert_eq!(history.last().unwrap()["poll"]["my_votes"], json!([option(&poll, 0)]));
    let snapshot = app.sync_from(&lea, 0).await;
    let in_snapshot = snapshot["snapshot"]["messages"].as_array().unwrap().iter().find(|m| m["id"] == poll["id"]).unwrap().clone();
    assert_eq!(in_snapshot["poll"]["my_votes"], json!([]));
}

#[tokio::test]
async fn members_add_answers_only_when_allowed() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    let group = app.create_group(&lea, "Famille", &[tom.user_id]).await;
    let closed_list = create_poll(&app, &lea, group, json!({ "question": "Où ?", "options": ["Pizza", "Sushis"] })).await;
    let add = |poll: &Value, s: &Session, text: &str| {
        app.auth_post(s, &format!("/messages/{}/poll/options", poll["id"].as_str().unwrap())).json(&json!({ "text": text })).send()
    };
    assert_error(add(&closed_list, &tom, "Tacos").await.unwrap(), 403, "forbidden").await;

    let open = create_poll(&app, &lea, group, json!({ "question": "Où ?", "options": ["Pizza", "Sushis"], "allow_add": true })).await;
    let resp = add(&open, &tom, " Tacos ").await.unwrap();
    assert_eq!(resp.status(), 200);
    let added: Value = resp.json().await.unwrap();
    let last = added["poll"]["options"].as_array().unwrap().last().unwrap().clone();
    assert_eq!((last["text"].clone(), last["added_by"].clone()), (json!("Tacos"), json!(tom.user_id)));
    assert_error(add(&open, &tom, "tacos").await.unwrap(), 400, "bad_request").await;
    assert_error(add(&open, &tom, "  ").await.unwrap(), 400, "bad_request").await;
    for i in 0..17 {
        assert_eq!(add(&open, &lea, &format!("Idée {i}")).await.unwrap().status(), 200);
    }
    assert_error(add(&open, &lea, "Une de trop").await.unwrap(), 400, "bad_request").await;
}

#[tokio::test]
async fn the_author_or_an_admin_closes_and_the_result_is_posted() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    let max = app.register("Max").await;
    let group = app.create_group(&lea, "Famille", &[tom.user_id, max.user_id]).await;
    app.set_role(&lea, group, max.user_id, "member").await;
    app.set_role(&lea, group, tom.user_id, "member").await;
    let poll = create_poll(&app, &tom, group, json!({ "question": "Où dîner ?", "options": ["Pizza", "Sushis"] })).await;
    vote_ok(&app, &tom, &poll, json!([option(&poll, 0)])).await;
    vote_ok(&app, &max, &poll, json!([option(&poll, 0)])).await;
    let close = |s: &Session| app.auth_post(s, &format!("/messages/{}/poll/close", poll["id"].as_str().unwrap())).send();
    assert_error(close(&max).await.unwrap(), 403, "forbidden").await;
    // Léa is an admin of the group (its creator).
    let resp = close(&lea).await.unwrap();
    assert_eq!(resp.status(), 200);
    let closed: Value = resp.json().await.unwrap();
    assert!(closed["poll"]["closed_at"].is_string());
    let last = app.messages(&lea, group).await.last().unwrap().clone();
    assert_eq!((last["kind"].clone(), last["body"].clone()), (json!("system"), json!("Sondage terminé : « Où dîner ? » — Pizza l'emporte (2 votes)")));
    // Closing again changes nothing; voting is over.
    let count = app.messages(&lea, group).await.len();
    assert_eq!(close(&tom).await.unwrap().status(), 200);
    assert_eq!(app.messages(&lea, group).await.len(), count);
    assert_error(vote(&app, &max, &poll, json!([option(&poll, 1)])).await, 409, "poll_closed").await;
}

#[tokio::test]
async fn a_poll_past_its_date_refuses_votes_and_closes_on_its_own() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    let direct = app.create_direct(&lea, tom.user_id).await;
    let closes = (time::OffsetDateTime::now_utc() + time::Duration::hours(1)).format(&time::format_description::well_known::Rfc3339).unwrap();
    let poll = create_poll(&app, &lea, direct, json!({ "question": "Ciné ce soir ?", "options": ["Oui", "Non"], "closes_at": closes })).await;
    assert!(poll["poll"]["closes_at"].as_str().unwrap().ends_with('Z'));
    vote_ok(&app, &tom, &poll, json!([option(&poll, 0)])).await;
    sqlx::query("UPDATE polls SET closes_at = now() - interval '1 minute' WHERE message_id = $1")
        .bind(poll["id"].as_str().unwrap().parse::<Uuid>().unwrap())
        .execute(&app.db)
        .await
        .unwrap();
    // The task has not run yet: the vote is refused all the same.
    assert_error(vote(&app, &lea, &poll, json!([option(&poll, 1)])).await, 409, "poll_closed").await;
    assert_eq!(bijsender::polls::close_due(&app.state).await.unwrap(), 1);
    let last = app.messages(&tom, direct).await.last().unwrap().clone();
    assert_eq!(last["body"], "Sondage terminé : « Ciné ce soir ? » — Oui l'emporte (1 vote)");
    assert_eq!(last["author_id"], json!(lea.user_id), "the line is the poll author's");
    assert_eq!(bijsender::polls::close_due(&app.state).await.unwrap(), 0);
}

#[tokio::test]
async fn a_poll_is_not_edited_and_its_deletion_removes_the_votes() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    let group = app.create_group(&lea, "Famille", &[tom.user_id]).await;
    let poll = create_poll(&app, &lea, group, json!({ "question": "Où ?", "options": ["Pizza", "Sushis"] })).await;
    let id = poll["id"].as_str().unwrap();
    vote_ok(&app, &tom, &poll, json!([option(&poll, 0)])).await;
    let edit = app.auth_patch(&lea, &format!("/messages/{id}")).json(&json!({ "body": "autre" })).send().await.unwrap();
    assert_error(edit, 400, "not_editable").await;
    let deleted: Value = app.auth_delete(&lea, &format!("/messages/{id}")).send().await.unwrap().json().await.unwrap();
    assert_eq!(deleted["poll"], Value::Null);
    let votes: i64 = sqlx::query_scalar("SELECT count(*) FROM poll_votes").fetch_one(&app.db).await.unwrap();
    assert_eq!(votes, 0);
    assert_error(vote(&app, &tom, &poll, json!([option(&poll, 0)])).await, 404, "not_found").await;
}

#[tokio::test]
async fn the_ai_reads_the_totals_and_a_poll_never_calls_it() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    let bot = Uuid::parse_str(BOT_ID).unwrap();
    let group = app.create_group(&lea, "Famille", &[tom.user_id, bot]).await;
    let poll = create_poll(&app, &lea, group, json!({ "question": "@ia on mange où ?", "options": ["Pizza", "Sushis"], "anonymous": false })).await;
    vote_ok(&app, &tom, &poll, json!([option(&poll, 0)])).await;
    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    // The vote may have the poll read as a Bijou proposal (« Qui est chaud ? »), never answered in the group.
    let asked = || app.ai.calls().into_iter().filter(|r| !r.system.starts_with(DETECT_INTRO)).collect::<Vec<_>>();
    assert!(asked().is_empty(), "a poll's question is not a mention");
    app.send_text(&lea, group, "@ia qui gagne le sondage ?").await;
    app.wait_bot_messages(group, 1).await;
    let prompt = asked().last().unwrap().messages[0].content.clone();
    assert!(prompt.contains("[sondage] @ia on mange où ? — Pizza 1, Sushis 0"), "{prompt}");
    assert!(!prompt.contains("Tom: [sondage]") && !prompt.contains(&tom.user_id.to_string()));
}

#[tokio::test]
async fn an_agent_reads_the_totals_without_the_voters() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    let group = app.create_group(&lea, "Famille", &[tom.user_id]).await;
    let poll = create_poll(&app, &lea, group, json!({ "question": "Où ?", "options": ["Pizza", "Sushis"] })).await;
    vote_ok(&app, &tom, &poll, json!([option(&poll, 1)])).await;
    let token = app.agent_token(&lea, false).await;
    let out = app.tool_ok(&token, "read_messages", json!({ "conversation_id": group })).await;
    let shown = out["messages"].as_array().unwrap().iter().find(|m| m["id"] == poll["id"]).unwrap().clone();
    assert_eq!(shown["poll"]["options"], json!([{ "text": "Pizza", "votes": 0 }, { "text": "Sushis", "votes": 1 }]));
    assert!(shown.get("text").is_none(), "not the fallback body");
    assert!(!shown.to_string().contains(&tom.user_id.to_string()));
}

#[tokio::test]
async fn a_member_who_left_keeps_their_vote_but_cannot_vote_again() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    let group = app.create_group(&lea, "Famille", &[tom.user_id]).await;
    let poll = create_poll(&app, &lea, group, json!({ "question": "Où ?", "options": ["Pizza", "Sushis"] })).await;
    vote_ok(&app, &tom, &poll, json!([option(&poll, 0)])).await;
    let resp = app.auth_delete(&tom, &format!("/conversations/{group}/members/{}", tom.user_id)).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    assert_error(vote(&app, &tom, &poll, json!([option(&poll, 1)])).await, 403, "not_member").await;
    assert_error(vote(&app, &tom, &poll, json!([])).await, 403, "not_member").await;
    let kept = app.messages(&lea, group).await.into_iter().find(|m| m["id"] == poll["id"]).unwrap();
    assert_eq!(kept["poll"]["options"][0]["voters"], json!([tom.user_id]), "the vote stays");
}

#[tokio::test]
async fn added_answers_stop_at_twenty_and_never_repeat_the_creators() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    let group = app.create_group(&lea, "Famille", &[tom.user_id]).await;
    let options: Vec<String> = (0..10).map(|i| format!("Réponse {i}")).collect();
    let poll = create_poll(&app, &lea, group, json!({ "question": "Laquelle ?", "options": options, "allow_add": true })).await;
    let add = |text: String| app.auth_post(&tom, &format!("/messages/{}/poll/options", poll["id"].as_str().unwrap())).json(&json!({ "text": text })).send();
    // Case and spaces ignored, against the creator's answers too.
    assert_error(add("  réponse   0 ".into()).await.unwrap(), 400, "bad_request").await;
    assert_error(add("a".repeat(101)).await.unwrap(), 400, "bad_request").await;
    for i in 10..20 {
        assert_eq!(add(format!("Réponse {i}")).await.unwrap().status(), 200);
    }
    assert_error(add("Réponse 20".into()).await.unwrap(), 400, "bad_request").await;
    let count: i64 = sqlx::query_scalar("SELECT count(*) FROM poll_options WHERE message_id = $1")
        .bind(poll["id"].as_str().unwrap().parse::<Uuid>().unwrap())
        .fetch_one(&app.db)
        .await
        .unwrap();
    assert_eq!(count, 20);
}

#[tokio::test]
async fn in_a_direct_conversation_only_the_author_closes() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    let direct = app.create_direct(&lea, tom.user_id).await;
    let poll = create_poll(&app, &lea, direct, json!({ "question": "Ciné ?", "options": ["Oui", "Non"] })).await;
    let close = |s: &Session| app.auth_post(s, &format!("/messages/{}/poll/close", poll["id"].as_str().unwrap())).send();
    assert_error(close(&tom).await.unwrap(), 403, "forbidden").await;
    let open = app.messages(&tom, direct).await.into_iter().find(|m| m["id"] == poll["id"]).unwrap();
    assert!(open["poll"]["closed_at"].is_null());
    assert_eq!(close(&lea).await.unwrap().status(), 200);
}

#[tokio::test]
async fn a_public_group_poll_takes_votes_from_members_only() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    let resp = app
        .auth_post(&lea, "/conversations")
        .json(&json!({ "kind": "group", "title": "Voisins", "member_ids": [], "visibility": "public" }))
        .send()
        .await
        .unwrap();
    assert_eq!(resp.status(), 201);
    let body: Value = resp.json().await.unwrap();
    let group: Uuid = body["conversation"]["id"].as_str().unwrap().parse().unwrap();
    let poll = create_poll(&app, &lea, group, json!({ "question": "Fête des voisins ?", "options": ["Samedi", "Dimanche"], "allow_add": true })).await;
    // Tom can find the group but has not joined it.
    assert_error(vote(&app, &tom, &poll, json!([option(&poll, 0)])).await, 403, "not_member").await;
    let add = app.auth_post(&tom, &format!("/messages/{}/poll/options", poll["id"].as_str().unwrap())).json(&json!({ "text": "Lundi" })).send().await.unwrap();
    assert_error(add, 403, "not_member").await;
    let close = app.auth_post(&tom, &format!("/messages/{}/poll/close", poll["id"].as_str().unwrap())).send().await.unwrap();
    assert_error(close, 403, "not_member").await;
    // Once he joins, he votes.
    assert_eq!(app.auth_post(&tom, &format!("/conversations/{group}/join")).send().await.unwrap().status(), 200);
    vote_ok(&app, &tom, &poll, json!([option(&poll, 0)])).await;
}

#[tokio::test]
async fn an_agent_lists_a_poll_by_its_question() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    let group = app.create_group(&lea, "Famille", &[tom.user_id]).await;
    create_poll(&app, &lea, group, json!({ "question": "Où dîner ?", "options": ["Pizza", "Sushis"] })).await;
    let token = app.agent_token(&lea, false).await;
    let out = app.tool_ok(&token, "list_conversations", json!({})).await;
    let conv = out["conversations"].as_array().unwrap().iter().find(|c| c["id"] == json!(group)).unwrap().clone();
    assert_eq!(conv["last_message"]["excerpt"], "📊 Où dîner ?", "not the fallback body");
}
