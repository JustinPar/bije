//! Connecting an AI agent: discovery, client registration (DCR and metadata documents), the consent page,
//! the token endpoint, and what the resulting agent device can and cannot do.

mod common;

use base64::Engine;
use common::{Session, TestApp};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};

const REDIRECT: &str = "http://127.0.0.1:4567/callback";

fn pkce() -> (String, String) {
    let verifier = format!("v{}", hex::encode(rand::random::<[u8; 24]>()));
    let challenge = base64::engine::general_purpose::URL_SAFE_NO_PAD.encode(Sha256::digest(verifier.as_bytes()));
    (verifier, challenge)
}

async fn register_client(app: &TestApp, name: &str, redirect_uris: &[&str]) -> String {
    let resp = app.post("/oauth/register").json(&json!({ "client_name": name, "redirect_uris": redirect_uris })).send().await.unwrap();
    assert_eq!(resp.status(), 201, "register client");
    let body: Value = resp.json().await.unwrap();
    assert_eq!(body["token_endpoint_auth_method"], "none");
    body["client_id"].as_str().unwrap().to_string()
}

/// The authorization request's parameters.
fn auth_params(client_id: &str, redirect: &str, challenge: &str) -> Vec<(String, String)> {
    [
        ("response_type", "code"),
        ("client_id", client_id),
        ("redirect_uri", redirect),
        ("code_challenge", challenge),
        ("code_challenge_method", "S256"),
        ("state", "st4te"),
        ("scope", "bije.read bije.write"),
        ("resource", "http://localhost/mcp"),
    ]
    .iter()
    .map(|(k, v)| (k.to_string(), v.to_string()))
    .collect()
}

fn with(mut params: Vec<(String, String)>, key: &str, value: &str) -> Vec<(String, String)> {
    params.retain(|(k, _)| k != key);
    params.push((key.to_string(), value.to_string()));
    params
}

async fn show(app: &TestApp, params: &[(String, String)]) -> reqwest::Response {
    app.no_redirect().get(app.url("/oauth/authorize")).query(params).send().await.unwrap()
}

/// Posts the consent form: the OAuth parameters, the decision, the password, and whether to allow writing.
async fn decide(app: &TestApp, params: &[(String, String)], name: &str, password: &str, decision: &str, write: bool) -> reqwest::Response {
    let mut form = params.to_vec();
    form.push(("display_name".into(), name.into()));
    form.push(("password".into(), password.into()));
    form.push(("decision".into(), decision.into()));
    if write {
        form.push(("write".into(), "on".into()));
    }
    app.no_redirect().post(app.url("/oauth/authorize")).form(&form).send().await.unwrap()
}

/// What a browser submits for the consent page as it is served: the named fields inside `<form>`, and a checkbox
/// only when it is ticked.
fn submitted_fields(html: &str) -> Vec<(String, String)> {
    let form = html.split_once("<form").and_then(|(_, rest)| rest.split_once("</form>")).expect("a form").0;
    let attr = |tag: &str, name: &str| tag.split_once(&format!(" {name}=\"")).and_then(|(_, v)| v.split_once('"')).map(|(v, _)| v.to_string());
    form.split("<input")
        .skip(1)
        .map(|rest| rest.split_once('>').expect("a closed tag").0)
        .filter(|tag| !tag.contains(" disabled") && (attr(tag, "type").as_deref() != Some("checkbox") || tag.contains(" checked")))
        .filter_map(|tag| Some((attr(tag, "name")?, attr(tag, "value").unwrap_or_default())))
        .collect()
}

/// The query of a redirect's `Location`.
fn location_query(resp: &reqwest::Response) -> std::collections::HashMap<String, String> {
    let location = resp.headers().get("location").expect("Location").to_str().unwrap();
    reqwest::Url::parse(location).unwrap().query_pairs().into_owned().collect()
}

async fn token(app: &TestApp, form: &[(&str, &str)]) -> (u16, Value) {
    let resp = app.post("/oauth/token").form(form).send().await.unwrap();
    (resp.status().as_u16(), resp.json().await.unwrap())
}

struct Connected {
    client_id: String,
    access: String,
    refresh: String,
}

/// The whole flow for `name` (password "correct horse"): register a client, consent, exchange the code.
async fn connect(app: &TestApp, name: &str, write: bool) -> Connected {
    let client_id = register_client(app, "Test Agent", &[REDIRECT]).await;
    let (verifier, challenge) = pkce();
    let params = auth_params(&client_id, REDIRECT, &challenge);
    let resp = decide(app, &params, name, "correct horse", "allow", write).await;
    assert_eq!(resp.status(), 303);
    let code = location_query(&resp)["code"].clone();
    let (status, body) = token(app, &[
        ("grant_type", "authorization_code"), ("code", &code), ("redirect_uri", REDIRECT),
        ("client_id", &client_id), ("code_verifier", &verifier),
    ]).await;
    assert_eq!(status, 200, "{body}");
    Connected {
        client_id,
        access: body["access_token"].as_str().unwrap().into(),
        refresh: body["refresh_token"].as_str().unwrap().into(),
    }
}

async fn mcp_status(app: &TestApp, token: &str) -> u16 {
    app.mcp(token, json!({ "jsonrpc": "2.0", "id": 1, "method": "tools/list" })).await.0
}

#[tokio::test]
async fn discovery_documents_name_the_server() {
    let app = TestApp::spawn().await;
    for path in ["/.well-known/oauth-protected-resource/mcp", "/.well-known/oauth-protected-resource"] {
        let body: Value = app.get(path).send().await.unwrap().json().await.unwrap();
        assert_eq!(body["resource"], "http://localhost/mcp");
        assert_eq!(body["authorization_servers"], json!(["http://localhost"]));
        assert_eq!(body["scopes_supported"], json!(["bije.read", "bije.write"]));
    }
    let body: Value = app.get("/.well-known/oauth-authorization-server").send().await.unwrap().json().await.unwrap();
    assert_eq!(body["issuer"], "http://localhost");
    assert_eq!(body["authorization_endpoint"], "http://localhost/oauth/authorize");
    assert_eq!(body["token_endpoint"], "http://localhost/oauth/token");
    assert_eq!(body["registration_endpoint"], "http://localhost/oauth/register");
    assert_eq!(body["code_challenge_methods_supported"], json!(["S256"]));
    assert_eq!(body["client_id_metadata_document_supported"], true);
    assert_eq!(body["authorization_response_iss_parameter_supported"], true);
}

#[tokio::test]
async fn mcp_enabled_false_removes_every_route() {
    let app = TestApp::spawn_with(|c| c.mcp_enabled = false).await;
    assert_eq!(app.get("/.well-known/oauth-authorization-server").send().await.unwrap().status(), 404);
    assert_eq!(app.get("/oauth/authorize").send().await.unwrap().status(), 404);
    assert_eq!(app.post("/oauth/token").send().await.unwrap().status(), 404);
    assert_eq!(app.post("/mcp").json(&json!({})).send().await.unwrap().status(), 404);
}

#[tokio::test]
async fn registration_checks_the_redirect_uris() {
    let app = TestApp::spawn().await;
    register_client(&app, "Claude", &["https://claude.ai/api/mcp/auth_callback", "cursor://anysphere/cb"]).await;
    for uris in [
        json!(["javascript:alert(1)"]),
        json!(["http://evil.example/cb"]),
        json!(["https://claude.ai/cb#x"]),
        json!(["x-safari-https://evil.example/cb"]),
        json!([]),
        json!((0..11).map(|i| format!("https://a.example/{i}")).collect::<Vec<_>>()),
    ] {
        let resp = app.post("/oauth/register").json(&json!({ "redirect_uris": uris })).send().await.unwrap();
        assert_eq!(resp.status(), 400, "{uris}");
        let body: Value = resp.json().await.unwrap();
        assert_eq!(body["error"], "invalid_redirect_uri", "{uris}");
    }
    let resp = app.post("/oauth/register").body("not json").send().await.unwrap();
    assert_eq!(resp.status(), 400);
}

#[tokio::test]
async fn registration_never_refuses_but_evicts_the_oldest_unused_clients() {
    let app = TestApp::spawn().await;
    let cap = bijsender::oauth::register::MAX_UNUSED_CLIENTS;
    // The cap already reached by clients nobody used (registrations from many addresses).
    sqlx::query(
        "INSERT INTO oauth_clients (id, client_name, redirect_uris, created_at)
         SELECT 'bije_cl_old' || lpad(g::text, 6, '0'), 'x', ARRAY['https://a.example/cb'], now() - g * interval '1 second'
         FROM generate_series(1, $1) g",
    )
    .bind(cap as i32)
    .execute(&app.db)
    .await
    .unwrap();
    // A new client still gets in; the oldest unused one goes, the count stays at the cap.
    let id = register_client(&app, "Claude", &["https://claude.ai/cb"]).await;
    let count = |sql: &'static str| sqlx::query_scalar::<_, i64>(sql).fetch_one(&app.db);
    assert_eq!(count("SELECT count(*) FROM oauth_clients").await.unwrap(), cap);
    let oldest = format!("bije_cl_old{cap:06}");
    let kept: Vec<String> = sqlx::query_scalar("SELECT id FROM oauth_clients WHERE id = ANY($1)")
        .bind(vec![id.clone(), oldest])
        .fetch_all(&app.db)
        .await
        .unwrap();
    assert_eq!(kept, [id]);
}

#[tokio::test]
async fn the_full_flow_connects_an_agent_that_only_reaches_mcp() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let client_id = register_client(&app, "Test Agent", &[REDIRECT]).await;
    let (verifier, challenge) = pkce();
    let params = auth_params(&client_id, REDIRECT, &challenge);

    let page = show(&app, &params).await;
    assert_eq!(page.status(), 200);
    assert_eq!(page.headers()["x-frame-options"], "DENY");
    let csp = page.headers()["content-security-policy"].to_str().unwrap().to_string();
    assert!(csp.contains("frame-ancestors 'none'") && !csp.contains("form-action"), "{csp}");
    assert!(page.headers()["content-type"].to_str().unwrap().starts_with("text/html"));
    let html = page.text().await.unwrap();
    assert!(html.contains("Test Agent") && html.contains("Application non vérifiée"), "{html}");
    assert!(html.contains("ton ordinateur"), "the destination is said: {html}");
    assert!(html.contains("name=\"write\""), "writing is offered");

    let resp = decide(&app, &params, "léa", "correct horse", "allow", true).await;
    assert_eq!(resp.status(), 303);
    assert!(resp.headers()["location"].to_str().unwrap().starts_with(REDIRECT));
    let query = location_query(&resp);
    assert_eq!(query["state"], "st4te");
    assert_eq!(query["iss"], "http://localhost");

    let (status, body) = token(&app, &[
        ("grant_type", "authorization_code"), ("code", &query["code"]), ("redirect_uri", REDIRECT),
        ("client_id", &client_id), ("code_verifier", &verifier),
    ]).await;
    assert_eq!(status, 200, "{body}");
    let access = body["access_token"].as_str().unwrap();
    assert!(access.starts_with("bije_at_") && access.len() == 72);
    assert!(body["refresh_token"].as_str().unwrap().starts_with("bije_rt_"));
    assert_eq!(body["token_type"], "Bearer");
    assert_eq!(body["expires_in"], 3600);
    assert_eq!(body["scope"], "bije.read bije.write");

    assert_eq!(mcp_status(&app, access).await, 200);
    // Never the REST API, not even read-only.
    let resp = app.get("/sync?since=0").bearer_auth(access).send().await.unwrap();
    assert_eq!(resp.status(), 401);
    // The app token never opens /mcp.
    assert_eq!(mcp_status(&app, &lea.token).await, 401);

    // The agent is one of Léa's devices.
    let devices: Value = app.auth_get(&lea, "/devices").send().await.unwrap().json().await.unwrap();
    let agent = devices["devices"].as_array().unwrap().iter().find(|d| d["kind"] == "agent").expect("agent device").clone();
    assert_eq!(agent["name"], "Agent IA · Test Agent");
    assert_eq!(agent["has_push"], false);
    let app_device = devices["devices"].as_array().unwrap().iter().find(|d| d["current"] == true).unwrap();
    assert_eq!(app_device["kind"], "app");
}

/// The other tests post `write=on` themselves: this one submits the page as a browser does.
#[tokio::test]
async fn the_page_grants_writing_when_its_box_stays_ticked() {
    let app = TestApp::spawn().await;
    app.register("Léa").await;
    let client_id = register_client(&app, "Test Agent", &[REDIRECT]).await;
    for (ticked, expected) in [(true, "bije.read bije.write"), (false, "bije.read")] {
        let (verifier, challenge) = pkce();
        let html = show(&app, &auth_params(&client_id, REDIRECT, &challenge)).await.text().await.unwrap();
        let mut form = submitted_fields(&html);
        if !ticked {
            form.retain(|(name, _)| name != "write");
        }
        for (name, value) in [("display_name", "Léa"), ("password", "correct horse"), ("decision", "allow")] {
            form = with(form, name, value);
        }
        let resp = app.no_redirect().post(app.url("/oauth/authorize")).form(&form).send().await.unwrap();
        assert_eq!(resp.status(), 303);
        let code = location_query(&resp)["code"].clone();
        let (status, body) = token(&app, &[
            ("grant_type", "authorization_code"), ("code", &code), ("redirect_uri", REDIRECT),
            ("client_id", &client_id), ("code_verifier", &verifier),
        ]).await;
        assert_eq!(status, 200, "{body}");
        assert_eq!(body["scope"], expected, "write box ticked: {ticked}");
    }
}

#[tokio::test]
async fn refresh_rotates_and_a_late_replay_revokes() {
    let app = TestApp::spawn().await;
    app.register("Léa").await;
    let c = connect(&app, "Léa", true).await;

    let refresh = |rt: String| {
        let (app, client_id) = (&app, c.client_id.clone());
        async move { token(app, &[("grant_type", "refresh_token"), ("refresh_token", &rt), ("client_id", &client_id)]).await }
    };
    let (status, body) = refresh(c.refresh.clone()).await;
    assert_eq!(status, 200, "{body}");
    let (access2, refresh2) = (body["access_token"].as_str().unwrap().to_string(), body["refresh_token"].as_str().unwrap().to_string());
    assert_ne!(refresh2, c.refresh);
    assert_eq!(mcp_status(&app, &c.access).await, 401, "the old access token is replaced");
    assert_eq!(mcp_status(&app, &access2).await, 200);

    // A twin process replaying the rotated-out token right away: refused, the agent stays.
    let (status, body) = refresh(c.refresh.clone()).await;
    assert_eq!((status, body["error"].as_str()), (400, Some("invalid_grant")));
    assert_eq!(mcp_status(&app, &access2).await, 200);

    // The same replay minutes later: a stolen copy, the agent is revoked.
    sqlx::query("UPDATE devices SET refreshed_at = now() - interval '10 minutes' WHERE kind = 'agent'").execute(&app.db).await.unwrap();
    let (status, _) = refresh(c.refresh.clone()).await;
    assert_eq!(status, 400);
    assert_eq!(mcp_status(&app, &access2).await, 401);
    let (status, _) = refresh(refresh2).await;
    assert_eq!(status, 400, "a revoked agent cannot refresh");

    // Another client cannot use someone's refresh token.
    let c2 = connect(&app, "Léa", false).await;
    let (status, body) = token(&app, &[("grant_type", "refresh_token"), ("refresh_token", &c2.refresh), ("client_id", "bije_cl_other")]).await;
    assert_eq!((status, body["error"].as_str()), (400, Some("invalid_grant")));
}

#[tokio::test]
async fn a_refresh_can_narrow_the_scopes_never_widen_them() {
    let app = TestApp::spawn().await;
    app.register("Léa").await;
    let c = connect(&app, "Léa", false).await;
    let (status, body) = token(&app, &[
        ("grant_type", "refresh_token"), ("refresh_token", &c.refresh), ("client_id", &c.client_id), ("scope", "bije.read bije.write"),
    ]).await;
    assert_eq!(status, 200);
    assert_eq!(body["scope"], "bije.read");
}

#[tokio::test]
async fn a_scope_naming_none_of_ours_asks_for_nothing_in_particular() {
    let app = TestApp::spawn().await;
    app.register("Léa").await;
    let client_id = register_client(&app, "Test Agent", &[REDIRECT]).await;
    let (_, challenge) = pkce();
    let base = auth_params(&client_id, REDIRECT, &challenge);
    // At authorization: writing is offered unless the client asks for read-only.
    for (scope, offered) in [("openid offline_access", true), ("", true), ("bije.read", false), ("bije.read offline_access", false)] {
        let html = show(&app, &with(base.clone(), "scope", scope)).await.text().await.unwrap();
        assert_eq!(html.contains("name=\"write\""), offered, "scope {scope:?}");
    }

    // At refresh: the scopes granted are kept, and only asking for read-only narrows them, for good.
    let Connected { client_id, mut refresh, .. } = connect(&app, "Léa", true).await;
    for (scope, expected) in [
        (Some("offline_access"), "bije.read bije.write"),
        (Some(""), "bije.read bije.write"),
        (Some("bije.read"), "bije.read"),
        (None, "bije.read"),
    ] {
        let mut form = vec![("grant_type", "refresh_token"), ("refresh_token", refresh.as_str()), ("client_id", client_id.as_str())];
        form.extend(scope.map(|s| ("scope", s)));
        let (status, body) = token(&app, &form).await;
        assert_eq!(status, 200, "{body}");
        assert_eq!(body["scope"], expected, "scope {scope:?}");
        refresh = body["refresh_token"].as_str().unwrap().to_string();
    }
}

#[tokio::test]
async fn a_code_works_once_with_its_verifier_and_a_replay_revokes_the_agent() {
    let app = TestApp::spawn().await;
    app.register("Léa").await;
    let client_id = register_client(&app, "Test Agent", &[REDIRECT]).await;
    let (verifier, challenge) = pkce();
    let params = auth_params(&client_id, REDIRECT, &challenge);
    let code_of = |resp: reqwest::Response| location_query(&resp)["code"].clone();

    // Wrong verifier: refused, and the code is spent.
    let code = code_of(decide(&app, &params, "Léa", "correct horse", "allow", true).await);
    let exchange = |code: String, verifier: String, redirect: &'static str| {
        let (app, client_id) = (&app, client_id.clone());
        async move {
            token(app, &[("grant_type", "authorization_code"), ("code", &code), ("redirect_uri", redirect),
                         ("client_id", &client_id), ("code_verifier", &verifier)]).await
        }
    };
    let (status, body) = exchange(code.clone(), format!("w{}", "0".repeat(50)), REDIRECT).await;
    assert_eq!((status, body["error"].as_str()), (400, Some("invalid_grant")));
    let (status, _) = exchange(code, verifier.clone(), REDIRECT).await;
    assert_eq!(status, 400);

    // Another redirect_uri than the authorization's: refused.
    let code = code_of(decide(&app, &params, "Léa", "correct horse", "allow", true).await);
    let (status, _) = exchange(code, verifier.clone(), "http://127.0.0.1:4567/other").await;
    assert_eq!(status, 400);

    // Replay of a good code: refused, and the agent it created loses its access.
    let code = code_of(decide(&app, &params, "Léa", "correct horse", "allow", true).await);
    let (status, body) = exchange(code.clone(), verifier.clone(), REDIRECT).await;
    assert_eq!(status, 200);
    let access = body["access_token"].as_str().unwrap().to_string();
    assert_eq!(mcp_status(&app, &access).await, 200);
    let (status, _) = exchange(code, verifier, REDIRECT).await;
    assert_eq!(status, 400);
    assert_eq!(mcp_status(&app, &access).await, 401);
}

#[tokio::test]
async fn the_page_never_redirects_to_an_unchecked_uri() {
    let app = TestApp::spawn().await;
    let client_id = register_client(&app, "Test Agent", &[REDIRECT]).await;
    let (_, challenge) = pkce();
    for params in [
        with(auth_params(&client_id, REDIRECT, &challenge), "redirect_uri", "https://evil.example/cb"),
        with(auth_params(&client_id, REDIRECT, &challenge), "client_id", "bije_cl_unknown"),
        with(auth_params(&client_id, REDIRECT, &challenge), "client_id", "https://unreachable.invalid/client.json"),
        auth_params("", REDIRECT, &challenge),
    ] {
        let resp = show(&app, &params).await;
        assert_eq!(resp.status(), 400);
        assert!(resp.headers().get("location").is_none());
        assert!(resp.headers()["content-type"].to_str().unwrap().starts_with("text/html"), "not rewritten as JSON");
        assert!(resp.text().await.unwrap().contains("Connexion impossible"));
    }
}

#[tokio::test]
async fn request_errors_go_back_to_the_agent() {
    let app = TestApp::spawn().await;
    let client_id = register_client(&app, "Test Agent", &[REDIRECT]).await;
    let (_, challenge) = pkce();
    let base = auth_params(&client_id, REDIRECT, &challenge);
    for (params, error) in [
        (with(base.clone(), "resource", "https://evil.example/mcp"), "invalid_target"),
        (with(base.clone(), "code_challenge_method", "plain"), "invalid_request"),
        (with(base.clone(), "code_challenge", "short"), "invalid_request"),
        (with(base.clone(), "response_type", "token"), "unsupported_response_type"),
    ] {
        let resp = show(&app, &params).await;
        assert_eq!(resp.status(), 303, "{error}");
        let query = location_query(&resp);
        assert_eq!(query["error"], error);
        assert_eq!(query["state"], "st4te");
        assert_eq!(query["iss"], "http://localhost");
    }
}

#[tokio::test]
async fn a_loopback_redirect_may_use_another_port() {
    let app = TestApp::spawn().await;
    app.register("Léa").await;
    let client_id = register_client(&app, "Claude Code", &[REDIRECT]).await;
    let (verifier, challenge) = pkce();
    let other_port = "http://127.0.0.1:9999/callback";
    let params = auth_params(&client_id, other_port, &challenge);
    assert_eq!(show(&app, &params).await.status(), 200);
    let resp = decide(&app, &params, "Léa", "correct horse", "allow", false).await;
    assert!(resp.headers()["location"].to_str().unwrap().starts_with(other_port));
    let code = location_query(&resp)["code"].clone();
    let (status, body) = token(&app, &[
        ("grant_type", "authorization_code"), ("code", &code), ("redirect_uri", other_port),
        ("client_id", &client_id), ("code_verifier", &verifier),
    ]).await;
    assert_eq!(status, 200, "{body}");
    assert_eq!(body["scope"], "bije.read", "writing was not ticked");
}

#[tokio::test]
async fn a_wrong_password_shows_the_page_again_and_refusing_tells_the_agent() {
    let app = TestApp::spawn().await;
    app.register("Léa").await;
    let client_id = register_client(&app, "Test Agent", &[REDIRECT]).await;
    let (_, challenge) = pkce();
    let params = auth_params(&client_id, REDIRECT, &challenge);

    let resp = decide(&app, &params, "Léa", "wrong password", "allow", true).await;
    assert_eq!(resp.status(), 401);
    assert!(resp.headers().get("location").is_none());
    let html = resp.text().await.unwrap();
    assert!(html.contains("Nom ou mot de passe incorrect") && html.contains("value=\"Léa\""), "{html}");
    let codes: i64 = sqlx::query_scalar("SELECT count(*) FROM oauth_codes").fetch_one(&app.db).await.unwrap();
    assert_eq!(codes, 0);

    let resp = decide(&app, &params, "", "", "deny", false).await;
    assert_eq!(resp.status(), 303);
    let query = location_query(&resp);
    assert_eq!(query["error"], "access_denied");
    assert_eq!(query["state"], "st4te");
}

#[tokio::test]
async fn the_client_name_is_escaped() {
    let app = TestApp::spawn().await;
    let client_id = register_client(&app, "<script>alert(1)</script>", &[REDIRECT]).await;
    let (_, challenge) = pkce();
    let html = show(&app, &auth_params(&client_id, REDIRECT, &challenge)).await.text().await.unwrap();
    assert!(html.contains("&lt;script&gt;alert(1)&lt;/script&gt;"));
    assert!(!html.contains("<script>"));
}

/// A client metadata document served on 127.0.0.1 (tests only accept http there).
async fn metadata_site(document: impl Fn(&str) -> Value + Send + Sync + 'static) -> String {
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let base = format!("http://{}", listener.local_addr().unwrap());
    let url = format!("{base}/client.json");
    let doc = document(&url);
    let router = axum::Router::new().route("/client.json", axum::routing::get(move || {
        let doc = doc.clone();
        async move { axum::Json(doc) }
    }));
    tokio::spawn(async move { axum::serve(listener, router).await.unwrap() });
    url
}

#[tokio::test]
async fn a_metadata_document_identifies_the_client() {
    let app = TestApp::spawn_with(|c| c.oauth_allow_insecure_clients = true).await;
    let lea = app.register("Léa").await;
    let client_id = metadata_site(|url| json!({ "client_id": url, "client_name": "Agent Exemple", "redirect_uris": [REDIRECT] })).await;
    let (verifier, challenge) = pkce();
    let params = auth_params(&client_id, REDIRECT, &challenge);
    let html = show(&app, &params).await.text().await.unwrap();
    assert!(html.contains("Agent Exemple") && html.contains("Déclaré par <strong>127.0.0.1</strong>"), "{html}");

    let resp = decide(&app, &params, "Léa", "correct horse", "allow", true).await;
    let code = location_query(&resp)["code"].clone();
    let (status, _) = token(&app, &[
        ("grant_type", "authorization_code"), ("code", &code), ("redirect_uri", REDIRECT),
        ("client_id", &client_id), ("code_verifier", &verifier),
    ]).await;
    assert_eq!(status, 200);
    let devices: Value = app.auth_get(&lea, "/devices").send().await.unwrap().json().await.unwrap();
    assert!(devices["devices"].as_array().unwrap().iter().any(|d| d["name"] == "Agent IA · Agent Exemple (127.0.0.1)"), "{devices}");

    // A document naming another client is refused.
    let liar = metadata_site(|_| json!({ "client_id": "https://claude.ai/client.json", "client_name": "Claude", "redirect_uris": [REDIRECT] })).await;
    let resp = show(&app, &auth_params(&liar, REDIRECT, &challenge)).await;
    assert_eq!(resp.status(), 400);
}

#[tokio::test]
async fn an_http_metadata_document_is_refused_outside_tests() {
    let app = TestApp::spawn().await;
    let client_id = metadata_site(|url| json!({ "client_id": url, "client_name": "X", "redirect_uris": [REDIRECT] })).await;
    let (_, challenge) = pkce();
    let resp = show(&app, &auth_params(&client_id, REDIRECT, &challenge)).await;
    assert_eq!(resp.status(), 400);
    assert!(resp.text().await.unwrap().contains("https"));
}

#[tokio::test]
async fn the_consent_page_shares_the_sign_in_rate_limit_and_says_so_in_html() {
    let app = TestApp::spawn_with(|c| {
        c.auth_rate_burst = 2;
        c.auth_rate_refill_secs = 3600;
    })
    .await;
    let client_id = register_client(&app, "Test Agent", &[REDIRECT]).await; // 1
    let (_, challenge) = pkce();
    let params = auth_params(&client_id, REDIRECT, &challenge);
    assert_eq!(show(&app, &params).await.status(), 200); // 2
    let resp = show(&app, &params).await;
    assert_eq!(resp.status(), 429);
    assert!(resp.headers()["content-type"].to_str().unwrap().starts_with("text/html"));
    assert!(resp.text().await.unwrap().contains("Trop de tentatives"));
}

#[tokio::test]
async fn revoking_the_device_cuts_the_agent() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let c = connect(&app, "Léa", true).await;
    let device_id: uuid::Uuid = sqlx::query_scalar("SELECT id FROM devices WHERE kind = 'agent'").fetch_one(&app.db).await.unwrap();
    let resp = app.auth_delete(&lea, &format!("/devices/{device_id}")).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    assert_eq!(mcp_status(&app, &c.access).await, 401);
    let (status, body) = token(&app, &[("grant_type", "refresh_token"), ("refresh_token", &c.refresh), ("client_id", &c.client_id)]).await;
    assert_eq!((status, body["error"].as_str()), (400, Some("invalid_grant")));
}

#[tokio::test]
async fn deleting_the_account_removes_agents_and_pending_codes() {
    let app = TestApp::spawn().await;
    let lea: Session = app.register("Léa").await;
    let c = connect(&app, "Léa", true).await;
    // A consent not yet exchanged.
    let client_id = register_client(&app, "Autre", &[REDIRECT]).await;
    let (_, challenge) = pkce();
    decide(&app, &auth_params(&client_id, REDIRECT, &challenge), "Léa", "correct horse", "allow", true).await;

    let resp = app.auth_delete(&lea, "/users/me").json(&json!({ "password": "correct horse" })).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    assert_eq!(mcp_status(&app, &c.access).await, 401);
    let codes: i64 = sqlx::query_scalar("SELECT count(*) FROM oauth_codes WHERE user_id = $1").bind(lea.user_id).fetch_one(&app.db).await.unwrap();
    assert_eq!(codes, 0);
}

#[tokio::test]
async fn the_daily_purge_forgets_expired_codes_agents_and_idle_clients() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let live = app.agent_token(&lea, false).await;
    let stale = app.agent_token(&lea, false).await;
    sqlx::query("UPDATE devices SET refresh_expires_at = now() - interval '1 minute' WHERE session_token_hash = $1")
        .bind(bijsender::auth::hash_token(&stale)).execute(&app.db).await.unwrap();
    sqlx::query("INSERT INTO oauth_codes (code_hash, client_id, client_name, user_id, redirect_uri, code_challenge, scopes, expires_at)
                 VALUES ('h', 'c', 'n', $1, 'r', 'x', 'bije.read', now() - interval '2 days')")
        .bind(lea.user_id).execute(&app.db).await.unwrap();
    sqlx::query("INSERT INTO oauth_clients (id, client_name, redirect_uris, created_at) VALUES ('bije_cl_old', 'x', ARRAY['https://a.example/cb'], now() - interval '31 days')")
        .execute(&app.db).await.unwrap();

    bijsender::oauth::purge(&app.db).await.unwrap();
    assert_eq!(mcp_status(&app, &live).await, 200);
    let agents: i64 = sqlx::query_scalar("SELECT count(*) FROM devices WHERE kind = 'agent'").fetch_one(&app.db).await.unwrap();
    assert_eq!(agents, 1);
    let codes: i64 = sqlx::query_scalar("SELECT count(*) FROM oauth_codes").fetch_one(&app.db).await.unwrap();
    assert_eq!(codes, 0);
    let clients: i64 = sqlx::query_scalar("SELECT count(*) FROM oauth_clients").fetch_one(&app.db).await.unwrap();
    assert_eq!(clients, 0);
}
