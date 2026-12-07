//! Discovery documents: where an MCP client learns how to get a token for `/mcp`.

use axum::{extract::State, Json};
use serde::Serialize;

use super::{issuer, resource, SCOPES_SUPPORTED};
use crate::state::AppState;

/// RFC 9728: where an MCP client learns how to get a token for `/mcp`.
#[derive(Serialize, utoipa::ToSchema)]
pub struct ProtectedResource {
    pub resource: String,
    pub authorization_servers: Vec<String>,
    pub scopes_supported: &'static [&'static str],
    pub bearer_methods_supported: &'static [&'static str],
    pub resource_name: &'static str,
}

/// RFC 8414: OAuth 2.1, authorization code with PKCE `S256`, public clients only.
#[derive(Serialize, utoipa::ToSchema)]
pub struct AuthorizationServer {
    pub issuer: String,
    pub authorization_endpoint: String,
    pub token_endpoint: String,
    pub registration_endpoint: String,
    pub scopes_supported: &'static [&'static str],
    pub response_types_supported: &'static [&'static str],
    pub response_modes_supported: &'static [&'static str],
    pub grant_types_supported: &'static [&'static str],
    pub token_endpoint_auth_methods_supported: &'static [&'static str],
    pub code_challenge_methods_supported: &'static [&'static str],
    pub client_id_metadata_document_supported: bool,
    pub authorization_response_iss_parameter_supported: bool,
}

/// `GET /.well-known/oauth-protected-resource[/mcp]` (RFC 9728).
#[utoipa::path(
    get,
    path = "/.well-known/oauth-protected-resource",
    operation_id = "oauthProtectedResource",
    tag = "AI agents",
    summary = r#"MCP resource metadata"#,
    description = r#"RFC 9728. For the AI assistants (Claude, ChatGPT, Cursor…) users connect to their account, not for the apps. The server may switch them off (`MCP_ENABLED=false`: 404)."#,
    responses(
        (status = 200, description = r#"The metadata."#, body = crate::oauth::metadata::ProtectedResource),
    ),
    security(()),
)]
pub async fn protected_resource(State(state): State<AppState>) -> Json<ProtectedResource> {
    Json(ProtectedResource {
        resource: resource(&state.config),
        authorization_servers: vec![issuer(&state.config)],
        scopes_supported: &SCOPES_SUPPORTED,
        bearer_methods_supported: &["header"],
        resource_name: "Bije",
    })
}

/// The same document at the address derived from `/mcp` (RFC 9728 §3.1): the same answer.
#[utoipa::path(
    get,
    path = "/.well-known/oauth-protected-resource/mcp",
    operation_id = "oauthProtectedResourceMcp",
    tag = "AI agents",
    summary = r#"MCP resource metadata (at `/mcp`'s address)"#,
    description = r#"The same document, at the address derived from `/mcp`."#,
    responses(
        (status = 200, description = r#"The metadata."#, body = crate::oauth::metadata::ProtectedResource),
    ),
    security(()),
)]
pub async fn protected_resource_mcp(state: State<AppState>) -> Json<ProtectedResource> {
    protected_resource(state).await
}

/// `GET /.well-known/oauth-authorization-server` (RFC 8414).
#[utoipa::path(
    get,
    path = "/.well-known/oauth-authorization-server",
    operation_id = "oauthAuthorizationServer",
    tag = "AI agents",
    summary = r#"Authorization server metadata"#,
    description = r#"RFC 8414: OAuth 2.1, authorization code with PKCE `S256`, public clients (registered, or described by a metadata document)."#,
    responses(
        (status = 200, description = r#"The metadata."#, body = crate::oauth::metadata::AuthorizationServer),
    ),
    security(()),
)]
pub async fn authorization_server(State(state): State<AppState>) -> Json<AuthorizationServer> {
    let issuer = issuer(&state.config);
    Json(AuthorizationServer {
        authorization_endpoint: format!("{issuer}/oauth/authorize"),
        token_endpoint: format!("{issuer}/oauth/token"),
        registration_endpoint: format!("{issuer}/oauth/register"),
        issuer,
        scopes_supported: &SCOPES_SUPPORTED,
        response_types_supported: &["code"],
        response_modes_supported: &["query"],
        grant_types_supported: &["authorization_code", "refresh_token"],
        token_endpoint_auth_methods_supported: &["none"],
        code_challenge_methods_supported: &["S256"],
        client_id_metadata_document_supported: true,
        authorization_response_iss_parameter_supported: true,
    })
}
