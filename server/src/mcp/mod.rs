//! `POST /mcp`: the Model Context Protocol over Streamable HTTP, stateless, answered in JSON (no SSE, no
//! session). Tools only (`tools.rs`). See docs/superpowers/specs/2026-10-14-mcp-agents-design.md.
//!
//! Two eras of the protocol are served, decided per request:
//! - modern (2026-07-28): no handshake; every request carries its version in
//!   `_meta["io.modelcontextprotocol/protocolVersion"]`, equal to the `MCP-Protocol-Version` header, and
//!   the `Mcp-Method` (and for `tools/call`, `Mcp-Name`) headers; `server/discover`; results carry
//!   `resultType` and `serverInfo`.
//! - legacy (2025-03-26, 2025-06-18, 2025-11-25): `initialize`, `notifications/initialized`, `ping`.

pub mod auth;
pub mod limits;
pub mod tools;
pub mod views;

use axum::{
    body::Bytes,
    extract::State,
    http::{header::WWW_AUTHENTICATE, HeaderMap, HeaderValue, StatusCode},
    response::{IntoResponse, Response},
    Json,
};
use base64::Engine;
use serde_json::{json, Map, Value};

use crate::{health::BUILD_ID, state::AppState};

pub const MODERN_VERSION: &str = "2026-07-28";
pub const LEGACY_VERSIONS: [&str; 3] = ["2025-11-25", "2025-06-18", "2025-03-26"];
/// Newest first.
pub const SUPPORTED_VERSIONS: [&str; 4] = [MODERN_VERSION, "2025-11-25", "2025-06-18", "2025-03-26"];
/// A tool call is a few hundred bytes; a message is at most 4000 characters.
pub const MAX_BODY_BYTES: usize = 64 * 1024;
/// How long a client may keep `tools/list` and `server/discover` (they change with a release).
const LIST_TTL_MS: u64 = 3_600_000;

const PARSE_ERROR: i64 = -32700;
const INVALID_REQUEST: i64 = -32600;
const METHOD_NOT_FOUND: i64 = -32601;
const INVALID_PARAMS: i64 = -32602;
const INTERNAL_ERROR: i64 = -32603;
/// Implementation-defined range: a write tool called without `bije.write`.
const INSUFFICIENT_SCOPE: i64 = -32001;
const HEADER_MISMATCH: i64 = -32020;
const UNSUPPORTED_PROTOCOL_VERSION: i64 = -32022;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Era {
    Modern,
    /// The negotiated (or assumed) legacy version.
    Legacy(&'static str),
}

fn server_info() -> Value {
    json!({ "name": "bije", "title": "Bije", "version": BUILD_ID })
}

fn rpc_error(status: StatusCode, id: &Value, code: i64, message: &str, data: Option<Value>) -> Response {
    let mut error = json!({ "code": code, "message": message });
    if let Some(data) = data {
        error["data"] = data;
    }
    (status, Json(json!({ "jsonrpc": "2.0", "id": id, "error": error }))).into_response()
}

fn rpc_result(id: &Value, era: Era, mut result: Value) -> Response {
    if era == Era::Modern {
        result["resultType"] = json!("complete");
        result["_meta"] = json!({ "io.modelcontextprotocol/serverInfo": server_info() });
    }
    (StatusCode::OK, Json(json!({ "jsonrpc": "2.0", "id": id, "result": result }))).into_response()
}

fn header<'a>(headers: &'a HeaderMap, name: &str) -> Option<&'a str> {
    headers.get(name).and_then(|v| v.to_str().ok()).map(str::trim)
}

/// `Mcp-Name` may carry non-ASCII names as `=?base64?…?=`.
fn decode_header_value(value: &str) -> Option<String> {
    match value.strip_prefix("=?base64?").and_then(|v| v.strip_suffix("?=")) {
        Some(encoded) => base64::engine::general_purpose::STANDARD.decode(encoded).ok().and_then(|b| String::from_utf8(b).ok()),
        None => Some(value.to_string()),
    }
}

/// The era of a request, or the 400 that refuses it.
fn era(headers: &HeaderMap, id: &Value, method: &str, params: &Map<String, Value>) -> Result<Era, Box<Response>> {
    let header_version = header(headers, "mcp-protocol-version");
    let meta_version = params.get("_meta").and_then(|m| m.get("io.modelcontextprotocol/protocolVersion")).and_then(Value::as_str);
    let unsupported = |requested: &str| {
        Box::new(rpc_error(StatusCode::BAD_REQUEST, id, UNSUPPORTED_PROTOCOL_VERSION, "Unsupported protocol version",
            Some(json!({ "supported": SUPPORTED_VERSIONS, "requested": requested }))))
    };
    let mismatch = |message: String| Box::new(rpc_error(StatusCode::BAD_REQUEST, id, HEADER_MISMATCH, &message, None));

    if let Some(version) = meta_version {
        if version != MODERN_VERSION {
            return Err(unsupported(version));
        }
        if header_version != Some(version) {
            return Err(mismatch(format!("Header mismatch: MCP-Protocol-Version must be {version}, as in _meta")));
        }
        if header(headers, "mcp-method") != Some(method) {
            return Err(mismatch(format!("Header mismatch: Mcp-Method must be {method}")));
        }
        if method == "tools/call" {
            let body_name = params.get("name").and_then(Value::as_str).unwrap_or_default();
            let header_name = header(headers, "mcp-name").and_then(decode_header_value);
            if header_name.as_deref() != Some(body_name) {
                return Err(mismatch(format!("Header mismatch: Mcp-Name must be {body_name}")));
            }
        }
        return Ok(Era::Modern);
    }
    if method == "initialize" {
        let requested = params.get("protocolVersion").and_then(Value::as_str).unwrap_or_default();
        let version = LEGACY_VERSIONS.iter().find(|v| **v == requested).copied().unwrap_or(LEGACY_VERSIONS[0]);
        return Ok(Era::Legacy(version));
    }
    match header_version {
        // Before 2025-06-18 clients sent no version header.
        None => Ok(Era::Legacy("2025-03-26")),
        Some(v) => match LEGACY_VERSIONS.iter().find(|l| **l == v) {
            Some(version) => Ok(Era::Legacy(version)),
            None if v == MODERN_VERSION => {
                Err(mismatch(format!("Header mismatch: a {MODERN_VERSION} request carries its version in params._meta")))
            }
            None => Err(unsupported(v)),
        },
    }
}

#[utoipa::path(
    post,
    path = "/mcp",
    operation_id = "mcp",
    tag = "AI agents",
    summary = r#"MCP server"#,
    description = r#"Model Context Protocol over Streamable HTTP, stateless, JSON answers only. Tools: reading `list_conversations`, `get_unread`, `read_messages`, `search_messages`; writing `send_message`, `react`, `mark_read`. Reading marks nothing read. The writes of all of a person's agents are limited: 3 messages an hour in a conversation, 5 conversations an hour, 20 messages a day, 30 reactions an hour. 120 requests a minute per agent. A conversation that blocks agents does not exist for them."#,
    request_body(content = crate::openapi::schemas::JsonRpcMessage, content_type = "application/json"),
    responses(
        (status = 200, description = r#"A JSON-RPC answer."#, body = crate::openapi::schemas::JsonRpcMessage),
        (status = 202, description = r#"A notification, received."#),
        (status = 400, description = r#"A JSON-RPC error (a batch, the protocol version, the headers)."#, body = crate::openapi::schemas::JsonRpcMessage),
        (status = 401, description = r#"No valid agent token. `WWW-Authenticate` points to the resource metadata."#),
        (status = 403, description = r#"A writing tool with a read-only token (`insufficient_scope`), or another `Origin`."#),
        (status = 404, description = r#"An unknown method, with protocol version `2026-07-28` (older versions get the error in a 200)."#, body = crate::openapi::schemas::JsonRpcMessage),
        (status = 413, description = r#"A body over 64 KiB."#),
        (status = 429, description = r#"Too many requests; `Retry-After` in seconds."#),
    ),
    security(("agentOAuth" = ["bije.read"])),
)]
pub async fn handle(State(state): State<AppState>, headers: HeaderMap, body: Bytes) -> Response {
    // DNS rebinding: a page of another site must not reach a local agent's session. Agents call from
    // their servers or apps, without an Origin.
    if headers.contains_key(axum::http::header::ORIGIN) && !crate::ws::origin_is_site(&headers, &state.config.public_url) {
        tracing::warn!(origin = header(&headers, "origin").unwrap_or_default(), "mcp request from a foreign origin refused");
        return rpc_error(StatusCode::FORBIDDEN, &Value::Null, INVALID_REQUEST, "Origin not allowed", None);
    }
    let agent = match auth::authenticate(&state, &headers).await {
        Ok(agent) => agent,
        Err(failure) => {
            let mut resp = rpc_error(StatusCode::UNAUTHORIZED, &Value::Null, INVALID_REQUEST, "Authentication required", None);
            if let Ok(value) = HeaderValue::from_str(&auth::challenge(&state, &failure)) {
                resp.headers_mut().insert(WWW_AUTHENTICATE, value);
            }
            return resp;
        }
    };

    if let Err(wait) = tools::take_request_slot(agent.device_id, std::time::Instant::now()) {
        let mut resp = rpc_error(StatusCode::TOO_MANY_REQUESTS, &Value::Null, INVALID_REQUEST, "Too many requests, slow down", None);
        resp.headers_mut().insert(axum::http::header::RETRY_AFTER, HeaderValue::from(wait.as_secs().max(1)));
        return resp;
    }

    let message: Value = match serde_json::from_slice(&body) {
        Ok(v) => v,
        Err(_) => return rpc_error(StatusCode::BAD_REQUEST, &Value::Null, PARSE_ERROR, "Parse error", None),
    };
    let Value::Object(message) = message else {
        return rpc_error(StatusCode::BAD_REQUEST, &Value::Null, INVALID_REQUEST, "Send one JSON-RPC message (batches are not supported)", None);
    };
    // A notification (no id) or a response from the client: accepted, nothing to answer.
    if !message.contains_key("id") || !message.contains_key("method") {
        return StatusCode::ACCEPTED.into_response();
    }
    let id = message["id"].clone();
    if !(id.is_string() || id.is_number()) || message.get("jsonrpc").and_then(Value::as_str) != Some("2.0") {
        return rpc_error(StatusCode::BAD_REQUEST, &Value::Null, INVALID_REQUEST, "Invalid JSON-RPC request", None);
    }
    let Some(method) = message["method"].as_str() else {
        return rpc_error(StatusCode::BAD_REQUEST, &id, INVALID_REQUEST, "method must be a string", None);
    };
    let params = match message.get("params") {
        None | Some(Value::Null) => Map::new(),
        Some(Value::Object(p)) => p.clone(),
        Some(_) => return rpc_error(StatusCode::BAD_REQUEST, &id, INVALID_REQUEST, "params must be an object", None),
    };
    let era = match era(&headers, &id, method, &params) {
        Ok(era) => era,
        Err(resp) => return *resp,
    };

    match (method, era) {
        ("initialize", Era::Legacy(version)) => rpc_result(&id, era, json!({
            "protocolVersion": version,
            "capabilities": { "tools": { "listChanged": false } },
            "serverInfo": server_info(),
            "instructions": tools::INSTRUCTIONS,
        })),
        ("ping", Era::Legacy(_)) => rpc_result(&id, era, json!({})),
        ("server/discover", _) => rpc_result(&id, era, json!({
            "supportedVersions": SUPPORTED_VERSIONS,
            "capabilities": { "tools": {} },
            "serverInfo": server_info(),
            "instructions": tools::INSTRUCTIONS,
            "ttlMs": LIST_TTL_MS,
            "cacheScope": "public",
        })),
        ("tools/list", _) => {
            let mut result = json!({ "tools": tools::definitions() });
            if era == Era::Modern {
                // The same list for everyone: a write tool called without the scope gets a step-up 403.
                result["ttlMs"] = json!(LIST_TTL_MS);
                result["cacheScope"] = json!("public");
            }
            rpc_result(&id, era, result)
        }
        ("tools/call", _) => call_tool(&state, agent, &id, era, &params).await,
        _ => {
            // A legacy client may take a 404 for a dead endpoint: it gets the error in a 200.
            let status = if era == Era::Modern { StatusCode::NOT_FOUND } else { StatusCode::OK };
            rpc_error(status, &id, METHOD_NOT_FOUND, &format!("Method not found: {method}"), None)
        }
    }
}

async fn call_tool(state: &AppState, agent: auth::AgentAuth, id: &Value, era: Era, params: &Map<String, Value>) -> Response {
    let name = params.get("name").and_then(Value::as_str).unwrap_or_default();
    let Some(tool) = tools::find(name) else {
        return rpc_error(StatusCode::OK, id, INVALID_PARAMS, &format!("Unknown tool: {name}"), None);
    };
    if tool.writes && !agent.scopes.write {
        tracing::info!(device = %agent.device_id, tool = name, "write tool refused: read-only agent");
        let mut resp = rpc_error(StatusCode::FORBIDDEN, id, INSUFFICIENT_SCOPE,
            "This tool needs write access (the bije.write scope): reconnect the agent and allow writing.", None);
        if let Ok(value) = HeaderValue::from_str(&auth::insufficient_scope(state)) {
            resp.headers_mut().insert(WWW_AUTHENTICATE, value);
        }
        return resp;
    }
    let arguments = match params.get("arguments") {
        None | Some(Value::Null) => Map::new(),
        Some(Value::Object(a)) => a.clone(),
        Some(_) => return rpc_error(StatusCode::OK, id, INVALID_PARAMS, "arguments must be an object", None),
    };
    match tools::call(state, &agent, name, &arguments).await {
        Ok(value) => rpc_result(id, era, json!({
            "content": [{ "type": "text", "text": value.to_string() }],
            "isError": false,
        })),
        Err(tools::ToolError::Invalid(message)) => rpc_result(id, era, json!({
            "content": [{ "type": "text", "text": message }],
            "isError": true,
        })),
        Err(tools::ToolError::Internal) => rpc_error(StatusCode::INTERNAL_SERVER_ERROR, id, INTERNAL_ERROR, "Internal error", None),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn headers(pairs: &[(&'static str, &str)]) -> HeaderMap {
        let mut h = HeaderMap::new();
        for (k, v) in pairs {
            h.insert(*k, v.parse().unwrap());
        }
        h
    }

    fn modern_params(name: Option<&str>) -> Map<String, Value> {
        let mut p = json!({ "_meta": { "io.modelcontextprotocol/protocolVersion": MODERN_VERSION,
                                       "io.modelcontextprotocol/clientCapabilities": {} } });
        if let Some(name) = name {
            p["name"] = json!(name);
        }
        p.as_object().unwrap().clone()
    }

    #[test]
    fn eras() {
        let id = json!(1);
        let h = headers(&[("mcp-protocol-version", MODERN_VERSION), ("mcp-method", "tools/list")]);
        assert_eq!(era(&h, &id, "tools/list", &modern_params(None)).unwrap(), Era::Modern);
        // Mcp-Name, plain or base64.
        let h = headers(&[("mcp-protocol-version", MODERN_VERSION), ("mcp-method", "tools/call"), ("mcp-name", "react")]);
        assert_eq!(era(&h, &id, "tools/call", &modern_params(Some("react"))).unwrap(), Era::Modern);
        let h = headers(&[("mcp-protocol-version", MODERN_VERSION), ("mcp-method", "tools/call"), ("mcp-name", "=?base64?cmVhY3Q=?=")]);
        assert_eq!(era(&h, &id, "tools/call", &modern_params(Some("react"))).unwrap(), Era::Modern);
        let h = headers(&[("mcp-protocol-version", MODERN_VERSION), ("mcp-method", "tools/call"), ("mcp-name", "other")]);
        assert!(era(&h, &id, "tools/call", &modern_params(Some("react"))).is_err());
        // Missing Mcp-Method.
        let h = headers(&[("mcp-protocol-version", MODERN_VERSION)]);
        assert!(era(&h, &id, "tools/list", &modern_params(None)).is_err());

        // Legacy.
        let init = json!({ "protocolVersion": "2025-06-18" }).as_object().unwrap().clone();
        assert_eq!(era(&HeaderMap::new(), &id, "initialize", &init).unwrap(), Era::Legacy("2025-06-18"));
        let init = json!({ "protocolVersion": "2099-01-01" }).as_object().unwrap().clone();
        assert_eq!(era(&HeaderMap::new(), &id, "initialize", &init).unwrap(), Era::Legacy("2025-11-25"));
        assert_eq!(era(&HeaderMap::new(), &id, "tools/list", &Map::new()).unwrap(), Era::Legacy("2025-03-26"));
        let h = headers(&[("mcp-protocol-version", "2025-06-18")]);
        assert_eq!(era(&h, &id, "tools/list", &Map::new()).unwrap(), Era::Legacy("2025-06-18"));
        let h = headers(&[("mcp-protocol-version", "1999-01-01")]);
        assert!(era(&h, &id, "tools/list", &Map::new()).is_err());
        let h = headers(&[("mcp-protocol-version", MODERN_VERSION)]);
        assert!(era(&h, &id, "tools/list", &Map::new()).is_err());
    }

    #[test]
    fn header_values() {
        assert_eq!(decode_header_value("plain").as_deref(), Some("plain"));
        assert_eq!(decode_header_value("=?base64?cmVhY3Q=?=").as_deref(), Some("react"));
        assert_eq!(decode_header_value("=?base64?!!?="), None);
    }
}
