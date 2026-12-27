//! The API description, generated from the code. `app::api_routes` registers every route with `utoipa_axum::routes!`,
//! which reads each handler's `#[utoipa::path]`, its parameters and request body from its extractors, and the schemas of
//! the types it names: a route cannot be served without being described. `finish` adds what the derive cannot see: the
//! security schemes, the HTTP status of each error code, and the real answers of `contract/fixtures/` as examples.
//!
//! `contract/openapi.json` is that document, committed for the clients and the tools that read the repository; a test
//! fails when it is out of date (`UPDATE_OPENAPI=1 cargo test --lib openapi` rewrites it). The server serves its own at
//! `/openapi.json`, with its address and the examples inlined, and as a page at `/docs/api`.

#[cfg(test)]
mod check;
pub mod events;
mod examples;
mod render;
pub mod schemas;

use std::sync::{Arc, OnceLock};

use axum::{
    http::header::{ACCESS_CONTROL_ALLOW_ORIGIN, CACHE_CONTROL, CONTENT_SECURITY_POLICY, CONTENT_TYPE, REFERRER_POLICY},
    response::{IntoResponse, Response},
    Extension,
};
use bytes::Bytes;
use serde_json::{json, Map, Value};

use crate::error::{AppError, ErrorCode};

include!(concat!(env!("OUT_DIR"), "/contract_fixtures.rs"));

/// No script, no outside resource: the page is text and its own styles.
const PAGE_CSP: &str = "default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'";

/// What the routes do not say: the title, the introduction, the groups of operations, the default security, and the
/// schemas no route names directly.
#[derive(utoipa::OpenApi)]
#[openapi(
    info(title = "Bije API", version = "1", description = include_str!("intro.md")),
    security(("bearerAuth" = []), ("cookieAuth" = [])),
    tags(
        (name = "Health", description = "The server's state."),
        (name = "Docs", description = "This description of the API."),
        (name = "Auth", description = "Sign-up, sign-in, sign-out. Apps and scripts get a token; the browser, a cookie."),
        (name = "Invites", description = "Invitation links, made by anyone with an account."),
        (name = "Devices", description = "Every sign-in is a device, with its token and its notifications."),
        (name = "Users", description = "Accounts, my profile, my stats."),
        (name = "Conversations", description = "Direct conversations and groups, members and roles, public groups."),
        (name = "Messages", description = "Send, read, edit, delete, react."),
        (name = "Polls", description = "A poll is a `poll` message, created by `POST /conversations/{id}/messages`."),
        (name = "Media", description = "Photos, GIFs, voice recordings and files: uploaded first, then attached to a message."),
        (name = "GIFs", description = "GIF search (Klipy), through the server."),
        (name = "Search", description = "Search all my messages, and ask the AI."),
        (name = "AI", description = "Summary of the unread messages and the AI's memory. To make the AI answer in a group: `@ia` in a message."),
        (name = "Commands", description = "Slash commands and scheduled reminders."),
        (name = "Settings", description = "My settings, the same on all my devices."),
        (name = "Server", description = "The server's name, colour and icon, its badge in the apps, chosen by its administrator."),
        (name = "Bijoux", description = "Events: invitations, answers, discussion, calendar."),
        (name = "Sync", description = "The apps' state: a snapshot, then events."),
        (name = "Realtime", description = "The WebSocket: a change signal, presence, typing."),
        (name = "Pages", description = "The operator's pages for a browser: privacy policy, help, terms of use."),
        (name = "App links", description = "Files read by Apple and Android to open links in the apps."),
        (name = "Push relay", description = "What the push relay calls on this server (#13)."),
        (name = "AI agents", description = "OAuth 2.1 and MCP, for the AI assistants users connect to their account."),
    ),
    components(schemas(events::Event, crate::presence::ServerMessage, crate::ws::ClientMessage)),
)]
pub struct ApiDoc;

/// The whole description, every route included (the agents' too, whatever `MCP_ENABLED`): `contract/openapi.json`.
pub fn description() -> Value {
    let (api, limited) = crate::app::api_routes(true);
    finish(api.merge(limited).into_openapi())
}

/// Adds to what the routes describe the security schemes, each error code's HTTP status, and the examples.
pub fn finish(openapi: utoipa::openapi::OpenApi) -> Value {
    let mut spec = serde_json::to_value(openapi).expect("the description is JSON");
    spec["components"]["securitySchemes"] = json!({
        "bearerAuth": {
            "type": "http",
            "scheme": "bearer",
            "description": "A device's token (`POST /auth/login`): 64 hex characters, `Authorization: Bearer <token>`. Without a valid one: 401 `invalid_credentials`."
        },
        "cookieAuth": {
            "type": "apiKey",
            "in": "cookie",
            "name": crate::auth::extractor::SESSION_COOKIE,
            "description": "The browser's session (`POST /auth/web/login`). An `Authorization` header, when present, wins. A request other than `GET` authenticated by this cookie must send `X-Bije-Client: web` (else 403 `forbidden`)."
        },
        "agentOAuth": {
            "type": "oauth2",
            "description": "AI agents (MCP) only. Their token (`bije_at_…`) opens `POST /mcp` and nothing else, and `POST /mcp` refuses the apps' tokens.",
            "flows": { "authorizationCode": {
                "authorizationUrl": "/oauth/authorize",
                "tokenUrl": "/oauth/token",
                "refreshUrl": "/oauth/token",
                "scopes": {
                    "bije.read": "Read one's conversations and messages.",
                    "bije.write": "Send, react and mark as read on one's behalf."
                }
            }}
        }
    });
    let statuses: Map<String, Value> = ErrorCode::ALL
        .iter()
        .map(|code| (serde_json::to_value(code).unwrap().as_str().unwrap().to_string(), json!(AppError::new(*code, "").status().as_u16())))
        .collect();
    if let Some(error_code) = spec.pointer_mut("/components/schemas/ErrorCode") {
        error_code["x-http-status"] = Value::Object(statuses);
    }
    for problem in examples::attach(&mut spec) {
        tracing::error!(%problem, "api description example not placed");
    }
    spec
}

/// A file of `contract/fixtures/` by name (`message.json`).
pub fn fixture(name: &str) -> Option<&'static str> {
    FIXTURES.iter().find(|(n, _)| *n == name).map(|(_, text)| *text)
}

/// The served document: `servers` is this server, `info.x-server-version` its build, and every example holds its
/// fixture as `value` instead of `externalValue` (most tools do not fetch external examples).
pub fn bundle(mut spec: Value, public_url: &str) -> Result<Value, String> {
    spec["servers"] = json!([{ "url": public_url.trim_end_matches('/') }]);
    spec["info"]["x-server-version"] = json!(crate::health::BUILD_ID);
    if let Some(examples) = spec.pointer_mut("/components/examples").and_then(Value::as_object_mut) {
        for (name, example) in examples.iter_mut() {
            inline_fixture(example).map_err(|e| format!("example {name}: {e}"))?;
        }
    }
    Ok(spec)
}

fn inline_fixture(example: &mut Value) -> Result<(), String> {
    let Some(example) = example.as_object_mut() else { return Ok(()) };
    let Some(Value::String(path)) = example.remove("externalValue") else { return Ok(()) };
    let name = path.strip_prefix("fixtures/").ok_or_else(|| format!("{path} is not in fixtures/"))?;
    let text = fixture(name).ok_or_else(|| format!("no contract/fixtures/{name}"))?;
    let value = if name.ends_with(".json") {
        serde_json::from_str(text).map_err(|e| format!("{name}: {e}"))?
    } else {
        Value::String(text.to_string())
    };
    example.insert("value".into(), value);
    Ok(())
}

/// Both answers, made on the first request (a few milliseconds) and kept.
#[derive(Clone)]
pub struct ApiDocs(Arc<Docs>);

struct Docs {
    public_url: String,
    spec: Value,
    built: OnceLock<Result<Built, String>>,
}

struct Built {
    json: Bytes,
    html: Bytes,
}

impl ApiDocs {
    /// `spec`: what `finish` made of this router's routes (without the agents' when `MCP_ENABLED=false`).
    pub fn new(public_url: &str, spec: Value) -> Self {
        Self(Arc::new(Docs { public_url: public_url.to_string(), spec, built: OnceLock::new() }))
    }

    fn built(&self) -> Result<&Built, AppError> {
        let built = self.0.built.get_or_init(|| {
            let spec = bundle(self.0.spec.clone(), &self.0.public_url)?;
            let json = serde_json::to_vec_pretty(&spec).map_err(|e| e.to_string())?;
            Ok(Built { json: Bytes::from(json), html: Bytes::from(render::page(&spec)) })
        });
        built.as_ref().map_err(AppError::internal)
    }
}

/// `GET /openapi.json`: readable by any site (an API tool opened in a browser), never cached for long.
#[utoipa::path(
    get,
    path = "/openapi.json",
    operation_id = "getOpenApi",
    tag = "Docs",
    summary = r#"This description, as OpenAPI"#,
    description = r#"This document (OpenAPI 3.1), generated from the server's code, with this server's address and real examples. It carries `Access-Control-Allow-Origin: *`: a tool opened in a browser (Swagger Editor, Scalar, Postman, Bruno…) or a client generator can load it."#,
    responses(
        (status = 200, description = r#"The OpenAPI document."#, body = Object),
    ),
    security(()),
)]
pub async fn spec(Extension(docs): Extension<ApiDocs>) -> Response {
    match docs.built() {
        Ok(built) => (
            [(CONTENT_TYPE, "application/json"), (ACCESS_CONTROL_ALLOW_ORIGIN, "*"), (CACHE_CONTROL, "no-cache")],
            built.json.clone(),
        )
            .into_response(),
        Err(e) => e.into_response(),
    }
}

/// `GET /docs/api`: the same description as a page.
#[utoipa::path(
    get,
    path = "/docs/api",
    operation_id = "getApiDocs",
    tag = "Docs",
    summary = r#"This description, as a web page"#,
    description = r#"The same description laid out for a browser, without script or outside resource."#,
    responses(
        (status = 200, description = r#"The page."#, body = String, content_type = "text/html"),
    ),
    security(()),
)]
pub async fn page(Extension(docs): Extension<ApiDocs>) -> Response {
    match docs.built() {
        Ok(built) => (
            [
                (CONTENT_TYPE, "text/html; charset=utf-8"),
                (CACHE_CONTROL, "no-cache"),
                (CONTENT_SECURITY_POLICY, PAGE_CSP),
                (REFERRER_POLICY, "no-referrer"),
            ],
            built.html.clone(),
        )
            .into_response(),
        Err(e) => e.into_response(),
    }
}
