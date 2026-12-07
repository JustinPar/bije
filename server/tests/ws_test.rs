mod common;

use common::TestApp;
use serde_json::json;
use tokio_tungstenite::tungstenite::client::IntoClientRequest;

#[tokio::test]
async fn ws_requires_a_valid_token() {
    let app = TestApp::spawn().await;
    let req = format!("ws://{}/ws", app.addr).into_client_request().unwrap();
    let err = tokio_tungstenite::connect_async(req).await.unwrap_err();
    match err {
        tokio_tungstenite::tungstenite::Error::Http(resp) => assert_eq!(resp.status(), 401),
        other => panic!("expected HTTP 401, got {other:?}"),
    }
}

#[tokio::test]
async fn new_message_pokes_connected_members() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    let mut ws = app.ws(&bob).await;
    app.send_text(&alice, conv, "hello").await;
    ws.expect_type("poke", 2000).await;
    assert!(app.presence_is_device_online(bob.device_id));
}

#[tokio::test]
async fn ping_gets_pong() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let mut ws = app.ws(&alice).await;
    ws.send_json(json!({ "type": "ping" })).await;
    ws.expect_type("pong", 1000).await;
}

#[tokio::test]
async fn malformed_frames_are_ignored_and_the_socket_stays_open() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let mut ws = app.ws(&alice).await;
    ws.send_raw("not json").await;
    ws.send_json(json!({ "type": "unknown" })).await;
    ws.send_json(json!({ "type": "typing", "conversation_id": "not-a-uuid" })).await;
    ws.send_json(json!({ "type": "ping" })).await;
    ws.expect_type("pong", 1000).await;
}

#[tokio::test]
async fn typing_is_relayed_to_other_members_only() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let carol = app.register("Carol").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    let mut ws_alice = app.ws(&alice).await;
    let mut ws_bob = app.ws(&bob).await;
    let mut ws_carol = app.ws(&carol).await;

    ws_alice.send_json(json!({ "type": "typing", "conversation_id": conv })).await;
    let frame = ws_bob.expect_type("typing", 1000).await;
    assert_eq!(frame["conversation_id"], conv.to_string());
    assert_eq!(frame["user_id"], alice.user_id.to_string());
    ws_alice.expect_no_type("typing", 300).await;
    ws_carol.expect_no_type("typing", 300).await;

    // a non-member typing in the conversation is ignored
    ws_carol.send_json(json!({ "type": "typing", "conversation_id": conv })).await;
    ws_bob.expect_no_type("typing", 300).await;
}

#[tokio::test]
async fn presence_is_broadcast_to_contacts_on_first_connect_and_last_disconnect() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let carol = app.register("Carol").await;
    app.create_direct(&alice, bob.user_id).await;
    let mut ws_alice = app.ws(&alice).await;
    let mut ws_carol = app.ws(&carol).await;

    let ws_bob = app.ws(&bob).await;
    let frame = ws_alice.expect_type("presence", 1000).await;
    assert_eq!(frame["user_id"], bob.user_id.to_string());
    assert_eq!(frame["online"], true);
    ws_carol.expect_no_type("presence", 300).await;

    ws_bob.close().await;
    let frame = ws_alice.expect_type("presence", 2000).await;
    assert_eq!(frame["online"], false);
    tokio::time::sleep(std::time::Duration::from_millis(100)).await;
    assert!(!app.presence_is_device_online(bob.device_id));
}
