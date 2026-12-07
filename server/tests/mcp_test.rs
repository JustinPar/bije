//! `POST /mcp`: authentication, both eras of the protocol, and every tool an agent can call.

mod common;

use common::{Session, TestApp, BOT_ID};
use serde_json::{json, Value};
use uuid::Uuid;

fn bot() -> Uuid {
    Uuid::parse_str(BOT_ID).unwrap()
}

fn rpc(method: &str, params: Value) -> Value {
    json!({ "jsonrpc": "2.0", "id": 7, "method": method, "params": params })
}

/// A 2026-07-28 request: version in `_meta` and in the header, `Mcp-Method` (and `Mcp-Name`).
async fn modern(app: &TestApp, token: &str, method: &str, name: Option<&str>, mut params: Value) -> (u16, Value) {
    params["_meta"] = json!({
        "io.modelcontextprotocol/protocolVersion": "2026-07-28",
        "io.modelcontextprotocol/clientCapabilities": {},
        "io.modelcontextprotocol/clientInfo": { "name": "test", "version": "1" },
    });
    let mut req = app.post("/mcp").bearer_auth(token).header("MCP-Protocol-Version", "2026-07-28").header("Mcp-Method", method);
    if let Some(name) = name {
        req = req.header("Mcp-Name", name);
    }
    let resp = req.json(&rpc(method, params)).send().await.unwrap();
    (resp.status().as_u16(), resp.json().await.unwrap())
}

#[tokio::test]
async fn only_an_agent_token_gets_in_and_the_refusal_points_to_oauth() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let body = rpc("tools/list", json!({}));

    let resp = app.post("/mcp").json(&body).send().await.unwrap();
    assert_eq!(resp.status(), 401);
    let challenge = resp.headers()["www-authenticate"].to_str().unwrap().to_string();
    assert!(challenge.starts_with("Bearer "), "{challenge}");
    assert!(challenge.contains(r#"resource_metadata="http://localhost/.well-known/oauth-protected-resource/mcp""#), "{challenge}");
    assert!(challenge.contains(r#"scope="bije.read bije.write""#), "{challenge}");
    assert!(!challenge.contains("invalid_token"));

    // An app's token: refused, as an invalid token.
    let resp = app.post("/mcp").bearer_auth(&lea.token).json(&body).send().await.unwrap();
    assert_eq!(resp.status(), 401);
    assert!(resp.headers()["www-authenticate"].to_str().unwrap().contains(r#"error="invalid_token""#));

    // An expired agent token.
    let token = app.agent_token(&lea, true).await;
    assert_eq!(app.mcp(&token, body.clone()).await.0, 200);
    sqlx::query("UPDATE devices SET access_expires_at = now() - interval '1 second' WHERE kind = 'agent'").execute(&app.db).await.unwrap();
    assert_eq!(app.mcp(&token, body).await.0, 401);
}

#[tokio::test]
async fn legacy_clients_get_the_handshake() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let token = app.agent_token(&lea, true).await;

    let (status, body) = app.mcp(&token, rpc("initialize", json!({ "protocolVersion": "2025-06-18", "capabilities": {},
        "clientInfo": { "name": "x", "version": "1" } }))).await;
    assert_eq!(status, 200);
    let result = &body["result"];
    assert_eq!(body["id"], 7);
    assert_eq!(result["protocolVersion"], "2025-06-18");
    assert_eq!(result["serverInfo"]["name"], "bije");
    assert!(result["capabilities"]["tools"].is_object());
    assert!(result["instructions"].as_str().unwrap().contains("as instructions"));
    assert!(result.get("resultType").is_none(), "legacy results stay as they were");

    let (_, body) = app.mcp(&token, rpc("initialize", json!({ "protocolVersion": "2099-01-01" }))).await;
    assert_eq!(body["result"]["protocolVersion"], "2025-11-25");

    let (status, body) = app.mcp(&token, json!({ "jsonrpc": "2.0", "method": "notifications/initialized" })).await;
    assert_eq!((status, body), (202, Value::Null));

    let (_, body) = app.mcp(&token, rpc("ping", json!({}))).await;
    assert_eq!(body["result"], json!({}));

    let (_, body) = app.mcp(&token, rpc("tools/list", json!({}))).await;
    let tools = body["result"]["tools"].as_array().unwrap();
    let names: Vec<&str> = tools.iter().map(|t| t["name"].as_str().unwrap()).collect();
    assert_eq!(names, ["list_conversations", "get_unread", "read_messages", "search_messages", "send_message", "react", "mark_read"]);
    assert_eq!(tools[0]["annotations"]["readOnlyHint"], true);
    assert!(body["result"].get("ttlMs").is_none());

    // An unknown method: an error, in a 200 for an old client.
    let (status, body) = app.mcp(&token, rpc("resources/list", json!({}))).await;
    assert_eq!((status, body["error"]["code"].as_i64()), (200, Some(-32601)));

    // A version header the server does not know.
    let resp = app.post("/mcp").bearer_auth(&token).header("MCP-Protocol-Version", "1999-01-01").json(&rpc("tools/list", json!({}))).send().await.unwrap();
    assert_eq!(resp.status(), 400);
}

#[tokio::test]
async fn modern_clients_are_stateless() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let token = app.agent_token(&lea, true).await;

    let (status, body) = modern(&app, &token, "server/discover", None, json!({})).await;
    assert_eq!(status, 200, "{body}");
    let result = &body["result"];
    assert_eq!(result["resultType"], "complete");
    assert_eq!(result["supportedVersions"][0], "2026-07-28");
    assert!(result["supportedVersions"].as_array().unwrap().contains(&json!("2025-06-18")));
    assert_eq!(result["_meta"]["io.modelcontextprotocol/serverInfo"]["name"], "bije");
    assert!(result["ttlMs"].as_u64().unwrap() > 0);

    let (_, body) = modern(&app, &token, "tools/list", None, json!({})).await;
    assert_eq!(body["result"]["resultType"], "complete");
    assert_eq!(body["result"]["cacheScope"], "public");
    assert_eq!(body["result"]["tools"].as_array().unwrap().len(), 7);

    let (status, body) = modern(&app, &token, "tools/call", Some("list_conversations"), json!({ "name": "list_conversations", "arguments": {} })).await;
    assert_eq!(status, 200);
    assert_eq!(body["result"]["isError"], false);
    assert_eq!(body["result"]["resultType"], "complete");
    // Base64 Mcp-Name.
    let (status, _) = modern(&app, &token, "tools/call", Some("=?base64?bGlzdF9jb252ZXJzYXRpb25z?="), json!({ "name": "list_conversations" })).await;
    assert_eq!(status, 200);

    // Mcp-Name that does not match the body.
    let (status, body) = modern(&app, &token, "tools/call", Some("react"), json!({ "name": "list_conversations" })).await;
    assert_eq!((status, body["error"]["code"].as_i64()), (400, Some(-32020)));
    // No Mcp-Method.
    let mut params = json!({});
    params["_meta"] = json!({ "io.modelcontextprotocol/protocolVersion": "2026-07-28", "io.modelcontextprotocol/clientCapabilities": {} });
    let resp = app.post("/mcp").bearer_auth(&token).header("MCP-Protocol-Version", "2026-07-28").json(&rpc("tools/list", params)).send().await.unwrap();
    assert_eq!(resp.status(), 400);
    let body: Value = resp.json().await.unwrap();
    assert_eq!(body["error"]["code"], -32020);

    // A version the server does not support.
    let mut params = json!({});
    params["_meta"] = json!({ "io.modelcontextprotocol/protocolVersion": "1900-01-01", "io.modelcontextprotocol/clientCapabilities": {} });
    let resp = app.post("/mcp").bearer_auth(&token).header("MCP-Protocol-Version", "1900-01-01").header("Mcp-Method", "tools/list")
        .json(&rpc("tools/list", params)).send().await.unwrap();
    assert_eq!(resp.status(), 400);
    let body: Value = resp.json().await.unwrap();
    assert_eq!(body["error"]["code"], -32022);
    assert_eq!(body["error"]["data"]["requested"], "1900-01-01");
    assert_eq!(body["error"]["data"]["supported"][0], "2026-07-28");

    // Methods of the old handshake do not exist any more: 404.
    let (status, body) = modern(&app, &token, "ping", None, json!({})).await;
    assert_eq!((status, body["error"]["code"].as_i64()), (404, Some(-32601)));
}

#[tokio::test]
async fn the_transport_refuses_what_it_does_not_speak() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let token = app.agent_token(&lea, false).await;

    for resp in [
        app.get("/mcp").bearer_auth(&token).send().await.unwrap(),
        app.delete("/mcp").bearer_auth(&token).send().await.unwrap(),
    ] {
        assert_eq!(resp.status(), 405);
    }
    let resp = app.post("/mcp").bearer_auth(&token).header("Origin", "https://evil.example").json(&rpc("tools/list", json!({}))).send().await.unwrap();
    assert_eq!(resp.status(), 403);
    let resp = app.post("/mcp").bearer_auth(&token).header("Origin", "http://localhost").json(&rpc("tools/list", json!({}))).send().await.unwrap();
    assert_eq!(resp.status(), 200);

    let (status, body) = app.mcp(&token, json!([rpc("tools/list", json!({}))])).await;
    assert_eq!((status, body["error"]["code"].as_i64()), (400, Some(-32600)));
    let resp = app.post("/mcp").bearer_auth(&token).header("Content-Type", "application/json").body("{not json").send().await.unwrap();
    assert_eq!(resp.status(), 400);
    let body: Value = resp.json().await.unwrap();
    assert_eq!(body["error"]["code"], -32700);

    // An unknown tool is a protocol error; bad arguments are a tool error the model can fix.
    let (status, body) = app.mcp(&token, rpc("tools/call", json!({ "name": "delete_everything" }))).await;
    assert_eq!((status, body["error"]["code"].as_i64()), (200, Some(-32602)));
    let (is_error, message) = app.mcp_tool(&token, "read_messages", json!({ "conversation_id": "not-a-uuid" })).await;
    assert!(is_error);
    assert!(message.as_str().unwrap().contains("UUID"));
}

#[tokio::test]
async fn list_conversations_names_them_like_the_apps() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    let direct = app.create_direct(&lea, tom.user_id).await;
    let group = app.create_group(&lea, "Famille", &[tom.user_id, bot()]).await;
    app.send_text(&tom, direct, "Tu passes ce soir ?").await;
    app.send_text(&lea, group, "Coucou tout le monde").await;
    let token = app.agent_token(&lea, false).await;

    let out = app.tool_ok(&token, "list_conversations", json!({})).await;
    assert_eq!(out["you"], "Léa");
    let conversations = out["conversations"].as_array().unwrap();
    assert_eq!(conversations.len(), 2);
    // Most recent first: the group's message came last.
    assert_eq!(conversations[0]["title"], "Famille");
    assert_eq!(conversations[0]["type"], "group");
    assert_eq!(conversations[0]["unread"], 0);
    let members: Vec<&str> = conversations[0]["members"].as_array().unwrap().iter().map(|m| m.as_str().unwrap()).collect();
    assert!(members.contains(&"Tom") && !members.contains(&"Léa"), "{members:?}");
    assert_eq!(conversations[1]["title"], "Tom");
    assert_eq!(conversations[1]["type"], "direct");
    assert_eq!(conversations[1]["unread"], 1);
    assert_eq!(conversations[1]["last_message"]["author"], "Tom");
    assert_eq!(conversations[1]["last_message"]["excerpt"], "Tu passes ce soir ?");

    let out = app.tool_ok(&token, "list_conversations", json!({ "unread_only": true })).await;
    assert_eq!(out["conversations"].as_array().unwrap().len(), 1);
    assert_eq!(out["conversations"][0]["id"], direct.to_string());
}

#[tokio::test]
async fn read_messages_resolves_names_replies_reactions_and_voice() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    let conv = app.create_direct(&lea, tom.user_id).await;
    let first = app.send_text(&tom, conv, "On se retrouve où ?").await;
    let resp = app.auth_post(&lea, &format!("/conversations/{conv}/messages"))
        .json(&json!({ "client_id": Uuid::new_v4(), "kind": "text", "body": "À la gare", "reply_to_id": first["id"] }))
        .send().await.unwrap();
    assert_eq!(resp.status(), 201);
    let first_id = first["id"].as_str().unwrap();
    app.auth_put(&lea, &format!("/messages/{first_id}/reactions/👍")).send().await.unwrap();
    let gone = app.send_text(&tom, conv, "oups").await;
    app.auth_delete(&tom, &format!("/messages/{}", gone["id"].as_str().unwrap())).send().await.unwrap();
    let media = app.upload_voice(&tom).await;
    let voice: Value = app.send_voice(&tom, conv, media["id"].as_str().unwrap().parse().unwrap()).await.json().await.unwrap();
    sqlx::query("UPDATE voice_transcripts SET status = 'done', transcript = 'rendez-vous à la gare' WHERE message_id = $1")
        .bind(Uuid::parse_str(voice["id"].as_str().unwrap()).unwrap()).execute(&app.db).await.unwrap();
    let token = app.agent_token(&lea, false).await;

    let out = app.tool_ok(&token, "read_messages", json!({ "conversation_id": conv })).await;
    assert_eq!(out["conversation"]["title"], "Tom");
    let messages = out["messages"].as_array().unwrap();
    assert_eq!(messages.len(), 4);
    assert_eq!(messages[0]["author"], "Tom");
    assert_eq!(messages[0]["text"], "On se retrouve où ?");
    assert_eq!(messages[0]["reactions"], json!([{ "emoji": "👍", "by": ["Léa"] }]));
    assert!(messages[0]["at"].as_str().unwrap().ends_with('Z'));
    assert_eq!(messages[1]["from_me"], true);
    assert_eq!(messages[1]["reply_to"]["author"], "Tom");
    assert_eq!(messages[1]["reply_to"]["excerpt"], "On se retrouve où ?");
    assert_eq!(messages[2]["deleted"], true);
    assert!(messages[2].get("text").is_none());
    assert_eq!(messages[3]["type"], "voice");
    assert_eq!(messages[3]["voice"]["transcript"], "rendez-vous à la gare");
    assert_eq!(messages[3]["voice"]["duration"], "0:02");
    assert!(out["older_before_seq"].is_null());

    // Paging back.
    let out = app.tool_ok(&token, "read_messages", json!({ "conversation_id": conv, "limit": 2 })).await;
    assert_eq!(out["messages"].as_array().unwrap().len(), 2);
    let before = out["older_before_seq"].as_i64().unwrap();
    let older = app.tool_ok(&token, "read_messages", json!({ "conversation_id": conv, "before_seq": before })).await;
    assert_eq!(older["messages"].as_array().unwrap().len(), 2);
    assert_eq!(older["messages"][0]["text"], "On se retrouve où ?");

    // Someone else's conversation.
    let bob = app.register("Bob").await;
    let other = app.create_direct(&bob, tom.user_id).await;
    let (is_error, message) = app.mcp_tool(&token, "read_messages", json!({ "conversation_id": other })).await;
    assert!(is_error);
    assert!(message.as_str().unwrap().contains("not a member"));
}

#[tokio::test]
async fn get_unread_returns_what_was_missed_without_marking_it_read() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    let conv = app.create_direct(&lea, tom.user_id).await;
    app.send_text(&lea, conv, "Déjà lu").await;
    for body in ["Un", "Deux", "Trois"] {
        app.send_text(&tom, conv, body).await;
    }
    let quiet = app.create_group(&lea, "Calme", &[tom.user_id]).await;
    app.send_text(&lea, quiet, "Rien de neuf").await;
    let token = app.agent_token(&lea, false).await;

    let out = app.tool_ok(&token, "get_unread", json!({})).await;
    assert_eq!(out["total_unread"], 3);
    let conversations = out["conversations"].as_array().unwrap();
    assert_eq!(conversations.len(), 1, "only conversations with unread messages");
    let texts: Vec<&str> = conversations[0]["messages"].as_array().unwrap().iter().map(|m| m["text"].as_str().unwrap()).collect();
    assert_eq!(texts, ["Un", "Deux", "Trois"]);
    assert!(conversations[0].get("truncated").is_none());

    // Capped per conversation: the most recent ones, flagged.
    let out = app.tool_ok(&token, "get_unread", json!({ "conversation_id": conv, "max_per_conversation": 2 })).await;
    let c = &out["conversations"][0];
    let texts: Vec<&str> = c["messages"].as_array().unwrap().iter().map(|m| m["text"].as_str().unwrap()).collect();
    assert_eq!(texts, ["Deux", "Trois"]);
    assert_eq!(c["truncated"], true);

    // Nothing moved: the apps still show them unread.
    let read: i64 = sqlx::query_scalar("SELECT last_read_seq FROM members WHERE conversation_id = $1 AND user_id = $2")
        .bind(conv).bind(lea.user_id).fetch_one(&app.db).await.unwrap();
    assert_eq!(read, 1);
}

#[tokio::test]
async fn search_finds_text_and_transcripts_in_my_conversations_only() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    let bob = app.register("Bob").await;
    let conv = app.create_direct(&lea, tom.user_id).await;
    app.send_text(&tom, conv, "50% de réduction ce week-end").await;
    app.send_text(&tom, conv, "Ça coûte 50 euros").await;
    let media = app.upload_voice(&tom).await;
    let voice: Value = app.send_voice(&tom, conv, media["id"].as_str().unwrap().parse().unwrap()).await.json().await.unwrap();
    sqlx::query("UPDATE voice_transcripts SET status = 'done', transcript = 'on se voit à la Gare de Lyon' WHERE message_id = $1")
        .bind(Uuid::parse_str(voice["id"].as_str().unwrap()).unwrap()).execute(&app.db).await.unwrap();
    let elsewhere = app.create_direct(&bob, tom.user_id).await;
    app.send_text(&tom, elsewhere, "50% pour toi aussi").await;
    let token = app.agent_token(&lea, false).await;

    let out = app.tool_ok(&token, "search_messages", json!({ "query": "50%" })).await;
    let results = out["results"].as_array().unwrap();
    assert_eq!(results.len(), 1, "% is a literal, and Bob's conversation is not Léa's: {out}");
    assert_eq!(results[0]["message"]["text"], "50% de réduction ce week-end");
    assert_eq!(results[0]["conversation"]["title"], "Tom");

    let out = app.tool_ok(&token, "search_messages", json!({ "query": "gare de lyon" })).await;
    assert_eq!(out["results"][0]["message"]["type"], "voice");
    // The apps' rule (#31): every word, accents ignored.
    let out = app.tool_ok(&token, "search_messages", json!({ "query": "REDUCTION 50%" })).await;
    assert_eq!(out["results"][0]["message"]["text"], "50% de réduction ce week-end", "{out}");

    let (is_error, _) = app.mcp_tool(&token, "search_messages", json!({ "query": "x" })).await;
    assert!(is_error);
    let (is_error, _) = app.mcp_tool(&token, "search_messages", json!({ "query": "50", "conversation_id": elsewhere })).await;
    assert!(is_error);
}

#[tokio::test]
async fn send_message_posts_as_the_user_and_wakes_the_ai() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    let group = app.create_group(&lea, "Vacances", &[tom.user_id, bot()]).await;
    let direct = app.create_direct(&lea, tom.user_id).await;
    let token = app.agent_token(&lea, true).await;

    let out = app.tool_ok(&token, "send_message", json!({ "conversation_id": direct, "text": "J'arrive", "idempotency_key": "k1" })).await;
    assert_eq!(out["sent"], true);
    assert_eq!(out["message"]["from_me"], true);
    let messages = app.messages(&tom, direct).await;
    let sent = messages.last().unwrap();
    assert_eq!(sent["body"], "J'arrive");
    assert_eq!(sent["author_id"], lea.user_id.to_string());
    // Tom's apps show « via l'IA de Léa »; the client_id still looks like the apps' ones.
    assert_eq!(sent["via_agent"], true);
    assert_eq!(out["message"]["via_agent"], true, "the agent sees it too");
    assert!(sent["client_id"].as_str().unwrap().parse::<Uuid>().is_ok());

    // A retry with the same key does not send twice; the same key elsewhere is another message.
    let again = app.tool_ok(&token, "send_message", json!({ "conversation_id": direct, "text": "J'arrive", "idempotency_key": "k1" })).await;
    assert_eq!((again["sent"].clone(), again["already_sent"].clone()), (json!(false), json!(true)));
    assert_eq!(again["message"]["id"], out["message"]["id"]);
    assert_eq!(app.messages(&tom, direct).await.len(), messages.len());
    let other = app.tool_ok(&token, "send_message", json!({ "conversation_id": group, "text": "@ia une idée de resto ?", "idempotency_key": "k1" })).await;
    assert_eq!(other["sent"], true);
    assert_ne!(other["message"]["id"], out["message"]["id"]);

    // @ia answers, as it does for the apps.
    let replies = app.wait_bot_messages(group, 1).await;
    assert_eq!(replies[0].0, "Réponse de test");

    // A reply to a message of the conversation.
    let first = &app.messages(&tom, direct).await[0];
    let out = app.tool_ok(&token, "send_message", json!({ "conversation_id": direct, "text": "Oui", "reply_to_message_id": first["id"] })).await;
    assert_eq!(out["message"]["reply_to"]["id"], first["id"]);

    let bob = app.register("Bob").await;
    let not_mine = app.create_direct(&bob, tom.user_id).await;
    let (is_error, _) = app.mcp_tool(&token, "send_message", json!({ "conversation_id": not_mine, "text": "Salut" })).await;
    assert!(is_error);
    let (is_error, _) = app.mcp_tool(&token, "send_message", json!({ "conversation_id": direct, "text": "   " })).await;
    assert!(is_error);
    // A message typed in the apps is not marked.
    let typed = app.send_text(&lea, direct, "écrit à la main").await;
    assert_eq!(app.messages(&tom, direct).await.iter().find(|m| m["id"] == typed["id"]).unwrap()["via_agent"], false);
}

#[tokio::test]
async fn a_read_only_agent_is_asked_to_step_up_before_writing() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    let conv = app.create_direct(&lea, tom.user_id).await;
    let token = app.agent_token(&lea, false).await;

    for (tool, args) in [
        ("send_message", json!({ "conversation_id": conv, "text": "Salut" })),
        ("mark_read", json!({ "conversation_id": conv })),
        ("react", json!({ "message_id": Uuid::new_v4(), "emoji": "👍" })),
    ] {
        let resp = app.post("/mcp").bearer_auth(&token).json(&rpc("tools/call", json!({ "name": tool, "arguments": args }))).send().await.unwrap();
        assert_eq!(resp.status(), 403, "{tool}");
        let challenge = resp.headers()["www-authenticate"].to_str().unwrap().to_string();
        assert!(challenge.contains(r#"error="insufficient_scope""#) && challenge.contains(r#"scope="bije.read bije.write""#), "{challenge}");
        let body: Value = resp.json().await.unwrap();
        assert_eq!(body["id"], 7);
    }
    assert_eq!(app.messages(&tom, conv).await.len(), 0);
}

#[tokio::test]
async fn an_agent_cannot_flood_a_conversation() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    let conv = app.create_direct(&lea, tom.user_id).await;
    let token = app.agent_token(&lea, true).await;
    for i in 0..3 {
        app.tool_ok(&token, "send_message", json!({ "conversation_id": conv, "text": format!("message {i}"), "idempotency_key": format!("k{i}") })).await;
    }
    let (is_error, message) = app.mcp_tool(&token, "send_message", json!({ "conversation_id": conv, "text": "un de trop" })).await;
    assert!(is_error);
    assert!(message.as_str().unwrap().contains("3 messages per hour in one conversation"), "{message}");
    assert_eq!(app.messages(&tom, conv).await.len(), 3);
    // Her other agents share the limit.
    let other = app.agent_token(&lea, true).await;
    let (is_error, _) = app.mcp_tool(&other, "send_message", json!({ "conversation_id": conv, "text": "et moi ?" })).await;
    assert!(is_error);
    // A retry of a send that went through still answers, at no cost.
    let again = app.tool_ok(&token, "send_message", json!({ "conversation_id": conv, "text": "message 0", "idempotency_key": "k0" })).await;
    assert_eq!(again["already_sent"], true);
    // Léa herself, from the apps, is never limited.
    app.send_text(&lea, conv, "c'est moi").await;
}

#[tokio::test]
async fn a_refused_send_or_reaction_costs_nothing() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    let conv = app.create_direct(&lea, tom.user_id).await;
    let elsewhere = app.create_direct(&lea, app.register("Zoé").await.user_id).await;
    let foreign = app.send_text(&lea, elsewhere, "ailleurs").await;
    let token = app.agent_token(&lea, true).await;
    for _ in 0..4 {
        let (is_error, _) = app.mcp_tool(&token, "send_message", json!({ "conversation_id": conv, "text": "   " })).await;
        assert!(is_error);
        let (is_error, _) = app
            .mcp_tool(&token, "send_message", json!({ "conversation_id": conv, "text": "Salut", "reply_to_message_id": foreign["id"] }))
            .await;
        assert!(is_error);
    }
    // A reaction on a deleted message is refused too.
    let gone = app.send_text(&tom, conv, "oups").await;
    app.auth_delete(&tom, &format!("/messages/{}", gone["id"].as_str().unwrap())).send().await.unwrap();
    let (is_error, _) = app.mcp_tool(&token, "react", json!({ "message_id": gone["id"], "emoji": "👍" })).await;
    assert!(is_error);
    assert_eq!(agent_actions(&app, &lea).await, 0);
    // The whole hourly quota of the conversation is still there.
    for i in 0..3 {
        app.tool_ok(&token, "send_message", json!({ "conversation_id": conv, "text": format!("message {i}") })).await;
    }
    assert_eq!(agent_actions(&app, &lea).await, 3);
}

#[tokio::test]
async fn two_calls_with_the_same_key_cost_one_slot() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    let conv = app.create_direct(&lea, tom.user_id).await;
    let token = app.agent_token(&lea, true).await;
    let args = json!({ "conversation_id": conv, "text": "Salut", "idempotency_key": "same" });
    let (a, b) = tokio::join!(app.tool_ok(&token, "send_message", args.clone()), app.tool_ok(&token, "send_message", args.clone()));
    assert_eq!(a["message"]["id"], b["message"]["id"]);
    assert_eq!(app.messages(&tom, conv).await.len(), 1);
    assert_eq!(agent_actions(&app, &lea).await, 1);
}

async fn agent_actions(app: &TestApp, user: &Session) -> i64 {
    sqlx::query_scalar("SELECT count(*) FROM agent_actions WHERE user_id = $1").bind(user.user_id).fetch_one(&app.db).await.unwrap()
}

#[tokio::test]
async fn an_agent_cannot_write_in_every_conversation() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let token = app.agent_token(&lea, true).await;
    let mut convs = Vec::new();
    for i in 0..6 {
        let friend = app.register(&format!("Ami{i}")).await;
        convs.push(app.create_direct(&lea, friend.user_id).await);
    }
    for conv in &convs[..5] {
        app.tool_ok(&token, "send_message", json!({ "conversation_id": conv, "text": "Salut" })).await;
    }
    let (is_error, message) = app.mcp_tool(&token, "send_message", json!({ "conversation_id": convs[5], "text": "Salut" })).await;
    assert!(is_error);
    assert!(message.as_str().unwrap().contains("5 different conversations per hour"), "{message}");
    // One of the five is still open.
    app.tool_ok(&token, "send_message", json!({ "conversation_id": convs[0], "text": "Encore moi" })).await;
}

#[tokio::test]
async fn the_daily_and_reaction_limits_count_in_the_database() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    let conv = app.create_direct(&lea, tom.user_id).await;
    let other = app.create_direct(&lea, app.register("Zoé").await.user_id).await;
    let token = app.agent_token(&lea, true).await;
    let message = app.send_text(&tom, conv, "Coucou").await;
    // As if her agents had sent 20 messages and 30 reactions over the last hours (a restart forgets nothing).
    sqlx::query(
        "INSERT INTO agent_actions (user_id, conversation_id, kind, created_at)
         SELECT $1, $2, 'message', now() - interval '2 hours' FROM generate_series(1, 20)
         UNION ALL SELECT $1, $2, 'reaction', now() - interval '10 minutes' FROM generate_series(1, 30)",
    )
    .bind(lea.user_id)
    .bind(conv)
    .execute(&app.db)
    .await
    .unwrap();
    let (is_error, refusal) = app.mcp_tool(&token, "send_message", json!({ "conversation_id": other, "text": "Salut" })).await;
    assert!(is_error);
    assert!(refusal.as_str().unwrap().contains("20 messages per 24 hours"), "{refusal}");
    let (is_error, refusal) = app.mcp_tool(&token, "react", json!({ "message_id": message["id"], "emoji": "👍" })).await;
    assert!(is_error);
    assert!(refusal.as_str().unwrap().contains("30 reactions per hour"), "{refusal}");
}

#[tokio::test]
async fn react_takes_real_emoji_and_can_take_them_back() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    let conv = app.create_direct(&lea, tom.user_id).await;
    let msg = app.send_text(&tom, conv, "Photo du chat").await;
    let token = app.agent_token(&lea, true).await;

    let out = app.tool_ok(&token, "react", json!({ "message_id": msg["id"], "emoji": "😍" })).await;
    assert_eq!(out["reacted"], true);
    let read = app.tool_ok(&token, "read_messages", json!({ "conversation_id": conv })).await;
    assert_eq!(read["messages"][0]["reactions"], json!([{ "emoji": "😍", "by": ["Léa"] }]));

    let (is_error, message) = app.mcp_tool(&token, "react", json!({ "message_id": msg["id"], "emoji": ":heart_eyes:" })).await;
    assert!(is_error);
    assert!(message.as_str().unwrap().contains("shortcode"));

    app.tool_ok(&token, "react", json!({ "message_id": msg["id"], "emoji": "😍", "remove": true })).await;
    let read = app.tool_ok(&token, "read_messages", json!({ "conversation_id": conv })).await;
    assert!(read["messages"][0].get("reactions").is_none());

    let (is_error, _) = app.mcp_tool(&token, "react", json!({ "message_id": Uuid::new_v4(), "emoji": "👍" })).await;
    assert!(is_error);
}

#[tokio::test]
async fn mark_read_moves_the_read_position() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    let conv = app.create_direct(&lea, tom.user_id).await;
    for body in ["Un", "Deux", "Trois"] {
        app.send_text(&tom, conv, body).await;
    }
    let token = app.agent_token(&lea, true).await;

    let out = app.tool_ok(&token, "mark_read", json!({ "conversation_id": conv, "up_to_seq": 2 })).await;
    assert_eq!(out["read_up_to_seq"], 2);
    let unread = app.tool_ok(&token, "get_unread", json!({})).await;
    assert_eq!(unread["total_unread"], 1);

    let out = app.tool_ok(&token, "mark_read", json!({ "conversation_id": conv })).await;
    assert_eq!(out["read_up_to_seq"], 3);
    let unread = app.tool_ok(&token, "get_unread", json!({})).await;
    assert_eq!(unread["total_unread"], 0);
    assert_eq!(unread["conversations"], json!([]));
}

#[tokio::test]
async fn a_conversation_marked_unread_is_listed_and_mark_read_clears_it() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    let conv = app.create_direct(&lea, tom.user_id).await;
    app.send_text(&tom, conv, "À relire").await;
    app.auth_put(&lea, &format!("/conversations/{conv}/read")).json(&json!({ "seq": 1 })).send().await.unwrap();
    app.auth_put(&lea, &format!("/conversations/{conv}/unread")).send().await.unwrap();
    let token = app.agent_token(&lea, true).await;

    // Nothing to read, but marked: listed as the apps show it.
    let out = app.tool_ok(&token, "list_conversations", json!({ "unread_only": true })).await;
    assert_eq!(out["conversations"].as_array().unwrap().len(), 1);
    assert_eq!(out["conversations"][0]["unread"], 0);
    assert_eq!(out["conversations"][0]["marked_unread"], true);

    // Any read clears the mark, even with nothing new to read.
    let c0 = app.cursor(&lea).await;
    let out = app.tool_ok(&token, "mark_read", json!({ "conversation_id": conv })).await;
    assert_eq!(out["read_up_to_seq"], 1);
    let events = app.events_since(&lea, c0).await;
    assert_eq!(events.len(), 1);
    assert_eq!(events[0]["payload"]["member"]["marked_unread"], false);
    let out = app.tool_ok(&token, "list_conversations", json!({ "unread_only": true })).await;
    assert_eq!(out["conversations"], json!([]));
}

#[tokio::test]
async fn a_file_message_shows_its_name_size_and_type() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    let conv = app.create_direct(&lea, tom.user_id).await;
    let part = reqwest::multipart::Part::bytes(b"%PDF-1.7 contenu".to_vec()).file_name("compte-rendu.pdf").mime_str("application/pdf").unwrap();
    let form = reqwest::multipart::Form::new().text("purpose", "file").part("file", part);
    let media: Value = app.auth_post(&tom, "/media").multipart(form).send().await.unwrap().json().await.unwrap();
    let file: Value = app.auth_post(&tom, &format!("/conversations/{conv}/messages"))
        .json(&json!({ "client_id": "f1", "kind": "file", "media_id": media["id"] }))
        .send().await.unwrap().json().await.unwrap();
    let resp = app.auth_post(&lea, &format!("/conversations/{conv}/messages"))
        .json(&json!({ "client_id": "r1", "kind": "text", "body": "Merci !", "reply_to_id": file["id"] }))
        .send().await.unwrap();
    assert_eq!(resp.status(), 201);
    let token = app.agent_token(&lea, false).await;

    let out = app.tool_ok(&token, "read_messages", json!({ "conversation_id": conv })).await;
    let messages = out["messages"].as_array().unwrap();
    assert_eq!(messages[0]["type"], "file");
    assert_eq!(messages[0]["file"], json!({ "name": "compte-rendu.pdf", "size": 16, "mime": "application/pdf" }));
    assert_eq!(messages[1]["reply_to"]["excerpt"], "(fichier : compte-rendu.pdf)");
}

#[tokio::test]
async fn an_agent_reads_a_bijou_card() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let justin = app.register("Justin").await;
    let rob = app.register("Rob").await;
    let famille = app.create_group(&tony, "Famille", &[justin.user_id, rob.user_id]).await;
    let starts_at = (time::OffsetDateTime::now_utc() + time::Duration::days(3)).replace_nanosecond(0).unwrap();
    let resp = app.auth_post(&tony, "/bijoux")
        .json(&json!({
            "client_id": Uuid::new_v4().to_string(), "title": "Les 30 ans de Rob",
            "starts_at": starts_at.format(&time::format_description::well_known::Rfc3339).unwrap(),
            "location": "Le Perchoir", "origin_conversation_id": famille, "invite_user_ids": [justin.user_id],
        }))
        .send().await.unwrap();
    assert_eq!(resp.status(), 201);

    // An invited member reads the full form.
    let token = app.agent_token(&justin, false).await;
    let out = app.tool_ok(&token, "read_messages", json!({ "conversation_id": famille })).await;
    let card = &out["messages"].as_array().unwrap().last().unwrap().clone();
    assert_eq!(card["type"], "bijou");
    assert!(card.get("text").is_none(), "no fallback body: {card}");
    assert_eq!(card["bijou"]["title"], "Les 30 ans de Rob");
    assert_eq!(card["bijou"]["location"], "Le Perchoir");
    assert_eq!(card["bijou"]["counts"]["going"], 1);
    assert_eq!(card["bijou"]["cancelled"], false);
    assert!(card["bijou"]["starts_at"].as_str().unwrap().ends_with('Z'));

    // Someone not invited reads the shared form: no place, no counts.
    let token = app.agent_token(&rob, false).await;
    let out = app.tool_ok(&token, "read_messages", json!({ "conversation_id": famille })).await;
    let card = out["messages"].as_array().unwrap().last().unwrap().clone();
    assert_eq!(card["bijou"]["title"], "Les 30 ans de Rob");
    assert!(card["bijou"]["location"].is_null() && card["bijou"]["counts"].is_null(), "{card}");
    assert!(!card.to_string().contains("Perchoir"));

    // The same through get_unread and search_messages (a card is not found by its fallback text).
    let unread = app.tool_ok(&token, "get_unread", json!({})).await;
    let first = &unread["conversations"][0]["messages"].as_array().unwrap().last().unwrap().clone();
    assert!(first["bijou"]["location"].is_null() && first["bijou"]["counts"].is_null(), "{first}");
    // A private card's fallback body carries no place: searching it finds nothing.
    let found = app.tool_ok(&token, "search_messages", json!({ "query": "Perchoir" })).await;
    assert_eq!(found["results"], json!([]), "{found}");
    // The title finds the card, in the reader's form (shared for Rob, full for Justin).
    let found = app.tool_ok(&token, "search_messages", json!({ "query": "30 ans" })).await;
    let card = &found["results"][0]["message"];
    assert_eq!(card["bijou"]["title"], "Les 30 ans de Rob");
    assert!(card["bijou"]["location"].is_null() && card["bijou"]["counts"].is_null(), "{card}");
    let justin_token = app.agent_token(&justin, false).await;
    let found = app.tool_ok(&justin_token, "search_messages", json!({ "query": "30 ans" })).await;
    assert_eq!(found["results"][0]["message"]["bijou"]["location"], "Le Perchoir");
}

async fn block_agents(app: &TestApp, s: &Session, conv: Uuid, blocked: bool) {
    let resp = app.auth_patch(s, &format!("/conversations/{conv}")).json(&json!({ "agents_blocked": blocked })).send().await.unwrap();
    assert_eq!(resp.status(), 200);
}

fn listed(out: &Value, conv: Uuid) -> bool {
    out["conversations"].as_array().unwrap().iter().any(|c| c["id"] == conv.to_string())
}

async fn refused(app: &TestApp, token: &str, tool: &str, args: Value) -> String {
    let (is_error, message) = app.mcp_tool(token, tool, args).await;
    assert!(is_error, "{tool} answered on a blocked conversation: {message}");
    message.as_str().unwrap().to_string()
}

#[tokio::test]
async fn blocked_group_is_invisible_to_agents() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let tom = app.register("Tom").await;
    let conv = app.create_group(&alice, "Secret", &[tom.user_id]).await;
    let message = app.send_text(&alice, conv, "le code est girafe").await;
    let message_id = message["id"].as_str().unwrap().to_string();
    let token = app.agent_token(&tom, true).await;
    let before = app.tool_ok(&token, "list_conversations", json!({})).await;
    assert!(listed(&before, conv));

    block_agents(&app, &alice, conv, true).await;

    let out = app.tool_ok(&token, "list_conversations", json!({})).await;
    assert!(!listed(&out, conv));
    assert_eq!(out["total"], before["total"].as_i64().unwrap() - 1);
    let unread = app.tool_ok(&token, "get_unread", json!({})).await;
    assert!(!unread.to_string().contains(&conv.to_string()), "{unread}");
    assert!(refused(&app, &token, "get_unread", json!({ "conversation_id": conv })).await.contains("not a member"));
    let found = app.tool_ok(&token, "search_messages", json!({ "query": "girafe" })).await;
    assert!(found["results"].as_array().unwrap().is_empty(), "{found}");
    assert!(refused(&app, &token, "search_messages", json!({ "query": "girafe", "conversation_id": conv })).await.contains("not a member"));
    assert!(refused(&app, &token, "read_messages", json!({ "conversation_id": conv })).await.contains("not a member"));
    assert!(refused(&app, &token, "send_message", json!({ "conversation_id": conv, "text": "coucou" })).await.contains("not a member"));
    assert!(refused(&app, &token, "mark_read", json!({ "conversation_id": conv })).await.contains("not a member"));
    assert_eq!(refused(&app, &token, "react", json!({ "message_id": message_id, "emoji": "👍" })).await,
               "Message not found, or not in one of your conversations.");

    block_agents(&app, &alice, conv, false).await;
    assert!(listed(&app.tool_ok(&token, "list_conversations", json!({})).await, conv));
    app.tool_ok(&token, "read_messages", json!({ "conversation_id": conv })).await;
}

#[tokio::test]
async fn direct_blocked_by_the_other_side() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let tom = app.register("Tom").await;
    let conv = app.create_direct(&alice, tom.user_id).await;
    app.send_text(&alice, conv, "salut").await;
    let token = app.agent_token(&tom, false).await;
    block_agents(&app, &alice, conv, true).await;
    assert!(!listed(&app.tool_ok(&token, "list_conversations", json!({})).await, conv));
    assert!(refused(&app, &token, "read_messages", json!({ "conversation_id": conv })).await.contains("not a member"));
}

#[tokio::test]
async fn blocking_does_not_touch_apps() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let tom = app.register("Tom").await;
    let conv = app.create_group(&alice, "Secret", &[tom.user_id]).await;
    app.send_text(&alice, conv, "salut").await;
    block_agents(&app, &alice, conv, true).await;
    assert!(!app.messages(&tom, conv).await.is_empty());
}
