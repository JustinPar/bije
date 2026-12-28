//! An outside AI service reads a group only once one of its admins allowed that very service, and never a direct
//! conversation (docs/superpowers/specs/2026-12-28-ai-providers-design.md, « Accord »).
mod common;

use bijsender::ai::{
    memory::{job::{self, Outcome}, prompt},
    AiError, AiRequest,
};
use common::{assert_error, Session, TestApp, BOT_ID};
use serde_json::{json, Value};
use uuid::Uuid;

fn bot() -> Uuid {
    BOT_ID.parse().unwrap()
}

/// Léa (admin) and Tom in « Famille » with ia, on a server whose AI is Anthropic's.
async fn family() -> (TestApp, Session, Session, Uuid) {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    let conv = app.create_group(&lea, "Famille", &[tom.user_id, bot()]).await;
    app.ai.set_service("anthropic", "Anthropic");
    (app, lea, tom, conv)
}

async fn patch(app: &TestApp, s: &Session, conv: Uuid, service: Value) -> reqwest::Response {
    app.auth_patch(s, &format!("/conversations/{conv}")).json(&json!({ "ai_cloud_provider": service })).send().await.unwrap()
}

async fn allow(app: &TestApp, admin: &Session, conv: Uuid) {
    assert_eq!(patch(app, admin, conv, json!("anthropic")).await.status(), 200);
}

async fn system_lines(app: &TestApp, conv: Uuid) -> Vec<String> {
    sqlx::query_scalar("SELECT body FROM messages WHERE conversation_id = $1 AND kind = 'system' AND body LIKE '%IA%' ORDER BY seq")
        .bind(conv)
        .fetch_all(&app.db)
        .await
        .unwrap()
}

#[tokio::test]
async fn a_group_admin_allows_and_withdraws_in_front_of_everyone() {
    let (app, lea, tom, conv) = family().await;
    app.set_role(&lea, conv, tom.user_id, "member").await;
    assert_error(patch(&app, &tom, conv, json!("anthropic")).await, 403, "not_admin").await;
    for wrong in ["openai", "Anthropic", ""] {
        assert_error(patch(&app, &lea, conv, json!(wrong)).await, 400, "bad_request").await;
    }
    assert!(system_lines(&app, conv).await.is_empty());

    let body: Value = patch(&app, &lea, conv, json!("anthropic")).await.json().await.unwrap();
    assert_eq!(body["ai_cloud_provider"], "anthropic");
    // Twice: one line.
    allow(&app, &lea, conv).await;
    let seen = app.sync_from(&tom, 0).await;
    assert_eq!(seen["snapshot"]["conversations"][0]["ai_cloud_provider"], "anthropic", "every member sees it");
    let body: Value = patch(&app, &lea, conv, Value::Null).await.json().await.unwrap();
    assert_eq!(body["ai_cloud_provider"], Value::Null);
    assert_eq!(
        system_lines(&app, conv).await,
        [
            "Léa a autorisé l'IA à lire ce groupe avec Anthropic, un service extérieur",
            "Léa n'autorise plus l'IA à lire ce groupe avec un service extérieur",
        ]
    );
}

#[tokio::test]
async fn a_direct_conversation_can_never_be_allowed() {
    let (app, lea, tom, _) = family().await;
    let direct = app.create_direct(&lea, tom.user_id).await;
    assert_error(patch(&app, &lea, direct, json!("anthropic")).await, 400, "bad_request").await;
    app.send_text(&tom, direct, "Un secret").await;
    // Even written in the database.
    sqlx::query("UPDATE conversations SET ai_cloud_provider = 'anthropic' WHERE id = $1").bind(direct).execute(&app.db).await.unwrap();
    let resp = app.auth_post(&lea, &format!("/conversations/{direct}/ai/summary")).send().await.unwrap();
    assert_error(resp, 403, "ai_cloud_disabled").await;
    assert!(app.ai.calls().is_empty());
}

#[tokio::test]
async fn a_mention_in_a_group_that_has_not_allowed_it_says_what_to_do_and_sends_nothing() {
    let (app, lea, tom, conv) = family().await;
    app.enable_memory(conv, 0).await;
    app.send_text(&tom, conv, "@ia oublie que je pars au Japon").await;
    let replies = app.wait_bot_messages(conv, 1).await;
    assert!(replies[0].0.contains("Anthropic") && replies[0].0.contains("admin du groupe"), "{}", replies[0].0);
    assert!(app.ai.calls().is_empty(), "neither the reply nor the memory");
    let logged: i64 = sqlx::query_scalar("SELECT count(*) FROM ai_requests").fetch_one(&app.db).await.unwrap();
    assert_eq!(logged, 0);

    allow(&app, &lea, conv).await;
    app.send_text(&tom, conv, "@ia et maintenant ?").await;
    assert_eq!(app.wait_bot_messages(conv, 2).await[1].0, "Réponse de test");
    let call = &app.ai.calls()[0];
    assert_eq!(call.consent.as_deref(), Some("anthropic"));
    assert!(call.tools, "a mention may use the internet");
}

#[tokio::test]
async fn another_service_needs_a_new_consent() {
    let (app, lea, tom, conv) = family().await;
    allow(&app, &lea, conv).await;
    app.ai.set_service("openai", "OpenAI");
    app.send_text(&tom, conv, "un message").await;
    let summary = || app.auth_post(&lea, &format!("/conversations/{conv}/ai/summary")).send();
    assert_error(summary().await.unwrap(), 403, "ai_cloud_disabled").await;
    // Withdrawing the old one is still possible.
    assert_eq!(patch(&app, &lea, conv, Value::Null).await.status(), 200);
    assert_eq!(patch(&app, &lea, conv, json!("openai")).await.status(), 200);
    assert_eq!(summary().await.unwrap().status(), 200);
}

#[tokio::test]
async fn a_translation_needs_the_consent_too() {
    let (app, lea, _tom, conv) = family().await;
    app.ai.set_response(Ok(json!({ "source": "fr", "text": "See you?" }).to_string()));
    let send = |id: &str| {
        let body = json!({ "client_id": id, "kind": "text", "body": "/traduire anglais On se voit ?" });
        app.auth_post(&lea, &format!("/conversations/{conv}/messages")).json(&body).send()
    };
    assert_error(send("c1").await.unwrap(), 403, "ai_cloud_disabled").await;
    assert!(app.ai.calls().is_empty());
    allow(&app, &lea, conv).await;
    assert_eq!(send("c1").await.unwrap().status(), 201);
}

#[tokio::test]
async fn a_question_reads_only_the_groups_that_allowed_it() {
    let (app, lea, tom, conv) = family().await;
    let friends = app.create_group(&lea, "Amis", &[tom.user_id]).await;
    let direct = app.create_direct(&lea, tom.user_id).await;
    app.send_text(&tom, conv, "L'anniv de Léa c'est le 12").await;
    app.send_text(&tom, friends, "L'anniv de Zoé c'est le 20").await;
    app.send_text(&tom, direct, "Mon anniv secret c'est le 30").await;
    app.ai.set_responder(|req: &AiRequest| {
        let queries = req.format.as_ref().is_some_and(|f| f["properties"].get("queries").is_some());
        Some(Ok(if queries { json!({ "queries": ["anniv"] }) } else { json!({ "answer": "Le 12.", "sources": [] }) }.to_string()))
    });
    let ask = |body: Value| app.auth_post(&lea, "/search/ask").json(&body).send();

    let nothing: Value = ask(json!({ "question": "C'est quand l'anniv ?" })).await.unwrap().json().await.unwrap();
    assert_eq!((&nothing["partial"], &nothing["sources"]), (&json!(true), &json!([])));
    assert!(nothing["answer"].as_str().unwrap().contains("dans les groupes que l'IA peut lire"));

    allow(&app, &lea, conv).await;
    let some: Value = ask(json!({ "question": "C'est quand l'anniv ?" })).await.unwrap().json().await.unwrap();
    assert_eq!((&some["answer"], &some["partial"]), (&json!("Le 12."), &json!(true)));
    let calls = app.ai.calls();
    let extracts = &calls.last().unwrap().messages[0].content;
    assert_eq!(calls.last().unwrap().conversations, [conv], "its consent is read again when the request leaves");
    assert!(extracts.contains("Léa c'est le 12") && !extracts.contains("Zoé") && !extracts.contains("secret"), "{extracts}");

    let before = calls.len();
    assert_error(ask(json!({ "question": "C'est quand ?", "conversation_id": direct })).await.unwrap(), 403, "ai_cloud_disabled").await;
    assert_error(ask(json!({ "question": "C'est quand ?", "conversation_id": friends })).await.unwrap(), 403, "ai_cloud_disabled").await;
    assert_eq!(app.ai.calls().len(), before);
    let one: Value = ask(json!({ "question": "C'est quand ?", "conversation_id": conv })).await.unwrap().json().await.unwrap();
    assert_eq!((&one["answer"], &one["partial"]), (&json!("Le 12."), &json!(false)));
}

#[tokio::test]
async fn the_memory_waits_for_the_consent_then_catches_up() {
    let (app, lea, tom, conv) = family().await;
    app.seed_messages(conv, tom.user_id, 10, "message ").await;
    app.enable_memory(conv, 0).await;
    app.ai.set_responder(|req| req.system.starts_with(prompt::UPDATE_INTRO).then(|| Ok(json!({ "operations": [] }).to_string())));
    assert_eq!(job::update_once(&app.state, conv, None).await.unwrap(), Outcome::Off);
    assert!(app.ai.calls().is_empty());
    assert_eq!(app.memory_seq(conv).await, 0, "nothing is skipped");
    allow(&app, &lea, conv).await;
    assert!(matches!(job::update_once(&app.state, conv, None).await.unwrap(), Outcome::Updated { .. }));
}

/// A request the provider rejects for our settings (a model that takes no schema…), or an empty answer, says nothing of
/// the messages: they are read later, never skipped.
#[tokio::test]
async fn a_wrong_setting_never_makes_the_memory_skip_messages() {
    use bijsender::ai::bridge::FailureKind;
    let (app, lea, tom, conv) = family().await;
    allow(&app, &lea, conv).await;
    app.seed_messages(conv, tom.user_id, 5, "message ").await;
    app.enable_memory(conv, 0).await;
    for error in [AiError::Provider(FailureKind::Rejected), AiError::Malformed("empty".into())] {
        app.ai.set_responder(move |req| req.system.starts_with(prompt::UPDATE_INTRO).then(|| Err(error.clone())));
        for _ in 0..10 {
            assert_eq!(job::update_once(&app.state, conv, None).await.unwrap(), Outcome::Failed);
        }
    }
    assert_eq!(app.memory_seq(conv).await, 0);
}

/// The provider's rules refuse a block again and again: it gets smaller, then the memory reads on.
#[tokio::test]
async fn a_block_the_provider_refuses_does_not_stop_the_memory_for_ever() {
    use bijsender::ai::bridge::FailureKind;
    let (app, lea, tom, conv) = family().await;
    allow(&app, &lea, conv).await;
    app.seed_messages(conv, tom.user_id, 5, "message ").await;
    app.enable_memory(conv, 0).await;
    app.ai.set_responder(|req| req.system.starts_with(prompt::UPDATE_INTRO).then_some(Err(AiError::Provider(FailureKind::Refused))));
    let mut last = Outcome::Failed;
    for _ in 0..10 {
        last = job::update_once(&app.state, conv, None).await.unwrap();
        if last != Outcome::Failed {
            break;
        }
    }
    assert!(matches!(last, Outcome::Updated { .. }), "{last:?}");
    assert!(app.memory_rows(conv).await.is_empty());
}

#[tokio::test]
async fn a_voice_message_gets_its_transcript_but_no_summary_without_consent() {
    let (app, lea, _tom, conv) = family().await;
    for allowed in [false, true] {
        if allowed {
            allow(&app, &lea, conv).await;
        }
        let upload = app.upload_voice(&lea).await;
        let media: Uuid = upload["id"].as_str().unwrap().parse().unwrap();
        sqlx::query("UPDATE media SET duration_ms = 90000 WHERE id = $1").bind(media).execute(&app.db).await.unwrap();
        let sent: Value = app.send_voice(&lea, conv, media).await.json().await.unwrap();
        assert!(bijsender::transcription::worker::run_once(&app.state).await.unwrap());
        let (status, summary): (String, Option<String>) = sqlx::query_as("SELECT status, summary FROM voice_transcripts WHERE message_id = $1")
            .bind(sent["id"].as_str().unwrap().parse::<Uuid>().unwrap())
            .fetch_one(&app.db)
            .await
            .unwrap();
        assert_eq!((status.as_str(), summary.is_some()), ("done", allowed));
    }
}

#[tokio::test]
async fn a_proposal_is_not_read_for_a_bijou_without_consent() {
    let (app, lea, tom, conv) = family().await;
    let baseline = TestApp::alive_tasks();
    app.send_text(&lea, conv, "Une bière ce soir ?").await;
    app.send_text(&tom, conv, "chaud").await;
    app.tasks_back_to(baseline).await;
    let candidates: i64 = sqlx::query_scalar("SELECT count(*) FROM bijou_suggestions").fetch_one(&app.db).await.unwrap();
    assert_eq!((candidates, app.ai.calls().len()), (0, 0));
}
