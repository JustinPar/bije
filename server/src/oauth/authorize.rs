//! `GET /oauth/authorize` shows the consent page; `POST /oauth/authorize` takes the decision with the
//! user's name and password and sends a code back to the agent (RFC 6749 §4.1, OAuth 2.1, RFC 9207 `iss`).
//!
//! Until the client and its redirect_uri are checked, every problem is a page for the user: redirecting
//! to an unchecked URI would make this an open redirector.

use std::collections::HashMap;

use axum::{
    extract::{Query, State},
    http::{header::LOCATION, StatusCode},
    response::{IntoResponse, Response},
    Form,
};
use reqwest::Url;

use super::{
    clients::{redirect_uri_matches, validate_redirect_uri, ClientInfo},
    issuer, new_secret,
    page::{consent_page, error_page, Consent},
    resource, Scopes, CODE_PREFIX, CODE_TTL,
};
use crate::{
    auth::{hash_token, verify_password},
    state::AppState,
};

/// The OAuth parameters the consent form carries back unchanged.
const FORWARDED: [&str; 8] =
    ["response_type", "client_id", "redirect_uri", "code_challenge", "code_challenge_method", "state", "scope", "resource"];

/// A checked authorization request.
struct AuthRequest {
    client: ClientInfo,
    redirect_uri: Url,
    redirect_uri_raw: String,
    state: Option<String>,
    code_challenge: String,
    requested: Scopes,
}

/// A 303 to `url` with `params` added to its query.
fn redirect_with(mut url: Url, params: &[(&str, &str)]) -> Response {
    {
        let mut query = url.query_pairs_mut();
        for (name, value) in params {
            query.append_pair(name, value);
        }
    }
    (StatusCode::SEE_OTHER, [(LOCATION, url.as_str().to_string())]).into_response()
}

/// An OAuth error sent back to the (checked) redirect_uri, with `state` and `iss`.
fn redirect_error(redirect_uri: &Url, issuer: &str, state: Option<&str>, error: &str, description: &str) -> Response {
    let mut params = vec![("error", error), ("error_description", description)];
    if let Some(state) = state {
        params.push(("state", state));
    }
    params.push(("iss", issuer));
    redirect_with(redirect_uri.clone(), &params)
}

fn is_code_challenge(s: &str) -> bool {
    (43..=128).contains(&s.len()) && s.bytes().all(|b| b.is_ascii_alphanumeric() || b"-._~".contains(&b))
}

/// `resource` names this MCP server (RFC 8707): same URI, ignoring the case of scheme and host and a
/// trailing slash.
fn is_our_resource(presented: &str, ours: &str) -> bool {
    let normalize = |s: &str| Url::parse(s.trim_end_matches('/')).ok().map(|u| u.as_str().trim_end_matches('/').to_string());
    normalize(presented).is_some() && normalize(presented) == normalize(ours)
}

/// The checked request, or the page or redirect that ends the flow.
async fn check(state: &AppState, params: &HashMap<String, String>) -> Result<AuthRequest, Box<Response>> {
    let param = |name: &str| params.get(name).map(String::as_str).filter(|v| !v.is_empty());
    let Some(client_id) = param("client_id") else {
        return Err(Box::new(error_page(StatusCode::BAD_REQUEST, "La demande ne dit pas quelle application se connecte (client_id manquant).")));
    };
    let client = state.oauth.resolve(&state.db, client_id).await.map_err(|reason| {
        Box::new(error_page(StatusCode::BAD_REQUEST, &format!("Cette application n'est pas reconnue : {reason}.")))
    })?;
    let Some(redirect_uri_raw) = param("redirect_uri") else {
        return Err(Box::new(error_page(StatusCode::BAD_REQUEST, "La demande ne dit pas où revenir (redirect_uri manquant).")));
    };
    if !redirect_uri_matches(&client.redirect_uris, redirect_uri_raw) {
        return Err(Box::new(error_page(StatusCode::BAD_REQUEST, "L'adresse de retour n'est pas l'une de celles que l'application a déclarées.")));
    }
    let redirect_uri = validate_redirect_uri(redirect_uri_raw)
        .map_err(|_| Box::new(error_page(StatusCode::BAD_REQUEST, "L'adresse de retour n'est pas valable.")))?;

    // From here on, errors go back to the agent.
    let issuer = issuer(&state.config);
    let req_state = param("state");
    let fail = |error: &str, description: &str| Err(Box::new(redirect_error(&redirect_uri, &issuer, req_state, error, description)));
    if param("response_type") != Some("code") {
        return fail("unsupported_response_type", "response_type must be code");
    }
    if param("code_challenge_method") != Some("S256") {
        return fail("invalid_request", "PKCE is required, with code_challenge_method S256");
    }
    let Some(code_challenge) = param("code_challenge").filter(|c| is_code_challenge(c)) else {
        return fail("invalid_request", "code_challenge must be 43 to 128 base64url characters");
    };
    if let Some(presented) = param("resource") {
        if !is_our_resource(presented, &resource(&state.config)) {
            return fail("invalid_target", "this server only grants access to its /mcp resource");
        }
    }
    // No scope of ours asked for: the page offers writing, ticked, and the user decides.
    let requested = param("scope").and_then(Scopes::requested).unwrap_or(Scopes::ALL);
    Ok(AuthRequest {
        redirect_uri_raw: redirect_uri_raw.to_string(),
        state: req_state.map(str::to_string),
        code_challenge: code_challenge.to_string(),
        requested,
        client,
        redirect_uri,
    })
}

fn render(req: &AuthRequest, params: &HashMap<String, String>, status: StatusCode, display_name: &str, error: Option<&str>) -> Response {
    let hidden: Vec<(&'static str, String)> =
        FORWARDED.iter().filter_map(|&name| params.get(name).map(|value| (name, value.clone()))).collect();
    consent_page(status, &Consent {
        client: &req.client,
        redirect_uri: &req.redirect_uri,
        ask_write: req.requested.write,
        hidden: &hidden,
        display_name,
        error,
    })
}

#[utoipa::path(
    get,
    path = "/oauth/authorize",
    operation_id = "oauthAuthorizePage",
    tag = "AI agents",
    summary = r#"An agent's consent page"#,
    description = r#"The page where the user allows the agent with their name and password (HTML, in French). Rate-limited like the sign-in."#,
    params(
        ("response_type" = String, Query, description = "Always `code`."),
        ("client_id" = String, Query, description = "`bije_cl_…` (registered) or the `https` URL of its metadata document."),
        ("redirect_uri" = String, Query, description = "One of the client's addresses."),
        ("code_challenge" = String, Query, description = "PKCE, 43 to 128 base64url characters."),
        ("code_challenge_method" = String, Query, description = "Only `S256`."),
        ("state" = Option<String>, Query, description = "Given back as is."),
        ("scope" = Option<String>, Query, description = "`bije.read`, `bije.write` (writing includes reading). Absent: both."),
        ("resource" = Option<String>, Query, description = "Absent, or the address of `/mcp`."),
    ),
    responses(
        (status = 200, description = r#"The page."#, body = String, content_type = "text/html"),
        (status = 303, description = r#"An error sent back to the client: `redirect_uri?error=…&state=…&iss=…`."#),
        (status = 400, description = r#"An unknown client or an undeclared `redirect_uri`: a page, never a redirect."#, body = String, content_type = "text/html"),
        (status = 429, description = r#"Too many tries."#, body = String, content_type = "text/html"),
    ),
    security(()),
)]
pub async fn show(State(state): State<AppState>, Query(params): Query<HashMap<String, String>>) -> Response {
    match check(&state, &params).await {
        Ok(req) => render(&req, &params, StatusCode::OK, "", None),
        Err(resp) => *resp,
    }
}

/// The user's id when `display_name` and `password` sign them in (the rules of `POST /auth/login`).
async fn sign_in(state: &AppState, display_name: &str, password: &str) -> Result<Option<uuid::Uuid>, sqlx::Error> {
    let row: Option<(uuid::Uuid, Option<String>)> =
        sqlx::query_as("SELECT id, password_hash FROM users WHERE lower(display_name) = lower($1) AND kind = 'human' AND deleted_at IS NULL")
            .bind(display_name.trim())
            .fetch_optional(&state.db)
            .await?;
    let Some((user_id, Some(hash))) = row else { return Ok(None) };
    let password = password.to_string();
    let ok = tokio::task::spawn_blocking(move || verify_password(&password, &hash)).await.unwrap_or(false);
    Ok(ok.then_some(user_id))
}

#[utoipa::path(
    post,
    path = "/oauth/authorize",
    operation_id = "oauthAuthorizeSubmit",
    tag = "AI agents",
    summary = r#"Allow or deny an agent"#,
    description = r#"The page's form: the same parameters, plus `display_name`, `password`, `decision` (`allow` or `deny`) and `write=on`. The code (`bije_ac_…`) lives 5 minutes, once."#,
    responses(
        (status = 303, description = r#"To `redirect_uri?code=…&state=…&iss=…`, or with `error` (`access_denied`, `invalid_request`, `unsupported_response_type`, `invalid_target`)."#),
        (status = 400, description = r#"An unknown client or an undeclared `redirect_uri`: a page."#, body = String, content_type = "text/html"),
        (status = 401, description = r#"A wrong name or password: the page again."#, body = String, content_type = "text/html"),
        (status = 429, description = r#"Too many tries."#, body = String, content_type = "text/html"),
    ),
    security(()),
)]
pub async fn submit(State(state): State<AppState>, Form(params): Form<HashMap<String, String>>) -> Response {
    let req = match check(&state, &params).await {
        Ok(req) => req,
        Err(resp) => return *resp,
    };
    let issuer = issuer(&state.config);
    if params.get("decision").map(String::as_str) != Some("allow") {
        return redirect_error(&req.redirect_uri, &issuer, req.state.as_deref(), "access_denied", "the user refused");
    }
    let display_name = params.get("display_name").map(String::as_str).unwrap_or_default();
    let password = params.get("password").map(String::as_str).unwrap_or_default();
    let internal = || error_page(StatusCode::INTERNAL_SERVER_ERROR, "Erreur du serveur, réessaie dans un instant.");
    let user_id = match sign_in(&state, display_name, password).await {
        Ok(Some(user_id)) => user_id,
        Ok(None) => return render(&req, &params, StatusCode::UNAUTHORIZED, display_name, Some("Nom ou mot de passe incorrect.")),
        Err(e) => {
            tracing::error!(error = %e, "oauth sign-in failed");
            return internal();
        }
    };
    let scopes = Scopes { write: req.requested.write && params.get("write").map(String::as_str) == Some("on") };

    let code = new_secret(CODE_PREFIX);
    let inserted = sqlx::query(
        "INSERT INTO oauth_codes (code_hash, client_id, client_name, user_id, redirect_uri, code_challenge, scopes, expires_at)
         VALUES ($1, $2, $3, $4, $5, $6, $7, now() + make_interval(secs => $8))",
    )
    .bind(hash_token(&code))
    .bind(&req.client.id)
    .bind(device_name(&req.client))
    .bind(user_id)
    .bind(&req.redirect_uri_raw)
    .bind(&req.code_challenge)
    .bind(scopes.as_str())
    .bind(CODE_TTL.as_secs() as f64)
    .execute(&state.db)
    .await;
    if let Err(e) = inserted {
        tracing::error!(error = %e, "oauth code not stored");
        return internal();
    }
    tracing::info!(user = %user_id, client_id = req.client.id, requested = ?params.get("scope"), scopes = scopes.as_str(), "agent authorized");
    let mut out = vec![("code", code.as_str())];
    if let Some(state) = req.state.as_deref() {
        out.push(("state", state));
    }
    out.push(("iss", issuer.as_str()));
    redirect_with(req.redirect_uri, &out)
}

/// The agent's name in « Appareils connectés »: marked as an agent whatever it calls itself, with the host
/// that vouches for it when there is one.
pub fn device_name(client: &ClientInfo) -> String {
    match &client.verified_host {
        Some(host) => format!("Agent IA · {} ({host})", client.name),
        None => format!("Agent IA · {}", client.name),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn code_challenges() {
        assert!(is_code_challenge("E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"));
        assert!(!is_code_challenge("short"));
        assert!(!is_code_challenge(&"a".repeat(129)));
        assert!(!is_code_challenge("E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw+cM="));
    }

    #[test]
    fn resources() {
        let ours = "https://bije.example/mcp";
        assert!(is_our_resource("https://bije.example/mcp", ours));
        assert!(is_our_resource("https://bije.example/mcp/", ours));
        assert!(is_our_resource("HTTPS://BIJE.example/mcp", ours));
        assert!(!is_our_resource("https://bije.example/", ours));
        assert!(!is_our_resource("https://evil.example/mcp", ours));
        assert!(!is_our_resource("not a url", ours));
    }

    #[test]
    fn device_names() {
        let mut client = ClientInfo { id: "x".into(), name: "Claude".into(), redirect_uris: vec![], verified_host: Some("claude.ai".into()) };
        assert_eq!(device_name(&client), "Agent IA · Claude (claude.ai)");
        client.verified_host = None;
        assert_eq!(device_name(&client), "Agent IA · Claude");
    }

    #[test]
    fn redirects_keep_the_existing_query() {
        let resp = redirect_with(Url::parse("https://a.example/cb?x=1").unwrap(), &[("code", "c d"), ("state", "s&t")]);
        assert_eq!(resp.status(), StatusCode::SEE_OTHER);
        assert_eq!(resp.headers()[LOCATION], "https://a.example/cb?x=1&code=c+d&state=s%26t");
    }
}
