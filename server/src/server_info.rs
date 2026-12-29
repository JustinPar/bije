//! The server's own appearance, its badge in the apps (docs/superpowers/specs/2026-12-27-multi-server-design.md,
//! « La pastille d'un serveur »): name, short name, colour and icon, chosen by its administrator (`users.server_admin`)
//! in « Mon serveur », else taken from the environment (`SERVER_NAME`, `SERVER_SHORT_NAME`, `SERVER_COLOR`).
use axum::{
    extract::State,
    http::{header, HeaderMap, HeaderValue, StatusCode},
    response::{IntoResponse, Response},
    Json,
};
use serde::{Deserialize, Serialize};
use serde_json::json;
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{
    ai::settings::AiServiceDto,
    auth::extractor::AuthUser,
    config::Config,
    dto::double_option,
    error::{AppError, AppResult, ErrorCode},
    events::{self, EventType},
    state::AppState,
};

/// The colours a server can take: readable in light and dark, the same in every app.
pub const PALETTE: [&str; 8] = ["#2450ff", "#0f9f6e", "#e8710a", "#7c3aed", "#db2777", "#0891b2", "#ca8a04", "#475569"];
/// Characters of the name and of the short name.
pub const MAX_NAME_CHARS: usize = 60;
pub const MAX_SHORT_NAME_CHARS: usize = 12;

/// The palette's colour `value` names, in lowercase (`#2450FF` is `#2450ff`); `None` for any other value.
pub fn palette_color(value: &str) -> Option<String> {
    let value = value.trim().to_ascii_lowercase();
    PALETTE.contains(&value.as_str()).then_some(value)
}

/// The first word of `name`, 12 characters at most: the default short name.
pub fn short_name_of(name: &str) -> String {
    let word = name.split_whitespace().next().unwrap_or("");
    word.chars().take(MAX_SHORT_NAME_CHARS).collect()
}

/// The host of `public_url` (`https://bije.example.org:8443/x` → `bije.example.org`).
pub fn host_of(public_url: &str) -> String {
    let rest = public_url.split_once("://").map_or(public_url, |(_, rest)| rest);
    let authority = rest.split(['/', '?', '#']).next().unwrap_or(rest);
    let host = authority.rsplit_once('@').map_or(authority, |(_, host)| host);
    let host = match host.strip_prefix('[') {
        Some(v6) => v6.split(']').next().unwrap_or(v6),
        None => host.split(':').next().unwrap_or(host),
    };
    host.to_string()
}

/// The name before the administrator chooses one: `SERVER_NAME`, else `OPERATOR_NAME`, else the host of `PUBLIC_URL`.
pub fn default_name(config: &Config) -> String {
    config.server_name.clone().or_else(|| config.operator_name.clone()).unwrap_or_else(|| host_of(&config.public_url))
}

/// `PUBLIC_URL` without its final `/`: the server's address in notifications (`server`) and links.
pub fn server_url(config: &Config) -> String {
    config.public_url.trim().trim_end_matches('/').to_string()
}

/// What the apps show of a server: `GET /server/info`.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, utoipa::ToSchema)]
pub struct ServerInfo {
    /// « Asso du quartier »: 1 to 60 characters.
    pub name: String,
    /// « Asso »: 1 to 12 characters, in the filters and the notifications.
    pub short_name: String,
    /// One of the palette's 8 colours (`#2450ff`, `#0f9f6e`, `#e8710a`, `#7c3aed`, `#db2777`, `#0891b2`, `#ca8a04`,
    /// `#475569`); `null`: none, the apps pick one from the server's address.
    #[schema(required = true)]
    pub color: Option<String>,
    /// The icon (`GET /server/icon`, with a version that changes with the image); `null`: none, the apps show the
    /// short name's first letter on the colour.
    #[schema(required = true)]
    pub icon_url: Option<String>,
    /// The company that answers for the AI, outside this server: it reads a group only once one of its admins allows
    /// it (`ai_cloud_provider`), and never a direct conversation. `null`: the AI runs on this server's own machines, or
    /// there is none.
    #[serde(default)]
    #[schema(required = true)]
    pub ai_service: Option<AiServiceDto>,
    /// Last change of the appearance.
    #[serde(with = "time::serde::rfc3339")]
    pub updated_at: OffsetDateTime,
}

#[derive(sqlx::FromRow)]
struct Row {
    name: Option<String>,
    short_name: Option<String>,
    color: Option<String>,
    icon_media_id: Option<Uuid>,
    updated_at: OffsetDateTime,
}

async fn row<'e, E: sqlx::PgExecutor<'e>>(db: E) -> AppResult<Row> {
    Ok(sqlx::query_as("SELECT name, short_name, color, icon_media_id, updated_at FROM server_appearance").fetch_one(db).await?)
}

fn info_of(state: &AppState, row: Row) -> ServerInfo {
    let config = &state.config;
    let name = row.name.unwrap_or_else(|| default_name(config));
    let short_name = row
        .short_name
        .or_else(|| config.server_short_name.as_ref().map(|s| s.chars().take(MAX_SHORT_NAME_CHARS).collect()))
        .unwrap_or_else(|| short_name_of(&name));
    ServerInfo {
        name,
        short_name,
        color: row.color.or_else(|| config.server_color.clone()),
        icon_url: row.icon_media_id.map(|id| format!("{}/server/icon?v={}", server_url(config), id.simple())),
        ai_service: state.ai.service().map(Into::into),
        updated_at: row.updated_at,
    }
}

/// The server's appearance, as `GET /server/info` gives it.
pub async fn current(state: &AppState) -> AppResult<ServerInfo> {
    Ok(info_of(state, row(&state.db).await?))
}

/// The caller is the server's administrator, else 403 `forbidden`.
pub async fn require_server_admin<'e, E: sqlx::PgExecutor<'e>>(db: E, user_id: Uuid) -> AppResult<()> {
    let admin: bool = sqlx::query_scalar("SELECT server_admin AND deleted_at IS NULL FROM users WHERE id = $1")
        .bind(user_id)
        .fetch_optional(db)
        .await?
        .unwrap_or(false);
    if !admin {
        return Err(AppError::new(ErrorCode::Forbidden, "only the server's administrator can do this"));
    }
    Ok(())
}

#[utoipa::path(
    get,
    path = "/server/info",
    operation_id = "getServerInfo",
    tag = "Server",
    summary = r#"The server's name, colour and icon"#,
    description = r#"What the apps show of the server: its badge (icon, else the short name's first letter on its colour), its name in the accounts and « Rejoindre », its short name in the filters and notifications. Public: read before signing up. Chosen by the server's administrator (`PATCH /server/info`, `PUT /server/icon`); until then, from the server's variables: `SERVER_NAME` (else `OPERATOR_NAME`, else the host of its address), `SERVER_SHORT_NAME` (else the name's first word, 12 characters at most), `SERVER_COLOR` (else none). A change emits `server.updated`."#,
    responses(
        (status = 200, description = r#"The server's appearance."#, body = crate::server_info::ServerInfo),
    ),
    security(()),
)]
pub async fn get_info(State(state): State<AppState>) -> AppResult<Json<ServerInfo>> {
    Ok(Json(current(&state).await?))
}

/// Every field is optional: absent leaves it as it is.
#[derive(Deserialize, utoipa::ToSchema)]
pub struct UpdateServerInfoReq {
    /// 1 to 60 characters (trimmed), or `null` for the default (`SERVER_NAME`, else `OPERATOR_NAME`, else the host).
    #[serde(default, deserialize_with = "double_option")]
    #[schema(value_type = Option<String>)]
    pub name: Option<Option<String>>,
    /// 1 to 12 characters (trimmed), or `null` for the default (`SERVER_SHORT_NAME`, else the name's first word).
    #[serde(default, deserialize_with = "double_option")]
    #[schema(value_type = Option<String>)]
    pub short_name: Option<Option<String>>,
    /// One of the palette's 8 colours, or `null` for none (the server's `SERVER_COLOR`, if set).
    #[serde(default, deserialize_with = "double_option")]
    #[schema(value_type = Option<String>)]
    pub color: Option<Option<String>>,
}

fn validate_text(value: &str, field: &str, max: usize) -> AppResult<String> {
    let value = value.trim();
    if value.is_empty() || value.chars().count() > max || value.chars().any(char::is_control) {
        return Err(AppError::bad_request(format!("{field} must be 1 to {max} characters")));
    }
    Ok(value.to_string())
}

/// Writes the appearance with `change` (an UPDATE of `server_appearance` setting `updated_at`), emits
/// `server.updated` for everyone and pokes them.
async fn save(state: &AppState, change: sqlx::query::Query<'_, sqlx::Postgres, sqlx::postgres::PgArguments>) -> AppResult<ServerInfo> {
    let mut tx = events::begin(&state.db).await?;
    change.execute(&mut *tx).await?;
    let info = info_of(state, row(&mut *tx).await?);
    events::emit(&mut tx, None, EventType::ServerUpdated, &json!({})).await?;
    tx.commit().await?;
    events::poke_everyone(state);
    Ok(info)
}

#[utoipa::path(
    patch,
    path = "/server/info",
    operation_id = "updateServerInfo",
    tag = "Server",
    summary = r#"Change the server's name or colour"#,
    description = r#"For the server's administrator (`server_admin` of `GET /users/me`), in « Mon serveur ». An absent field is unchanged; `null` brings a field back to its default, from the server's variables (`SERVER_NAME`, `SERVER_SHORT_NAME`, `SERVER_COLOR`). Emits `server.updated` for everyone."#,
    responses(
        (status = 200, description = r#"The server's appearance."#, body = crate::server_info::ServerInfo),
        (status = 400, description = r#"`bad_request`: a name of 0 or over 60 characters, a short name of 0 or over 12, a colour outside the palette."#, body = crate::error::ErrorBody),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 403, description = r#"`forbidden`: not the server's administrator."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn update_info(State(state): State<AppState>, auth: AuthUser, Json(req): Json<UpdateServerInfoReq>) -> AppResult<Json<ServerInfo>> {
    require_server_admin(&state.db, auth.user_id).await?;
    // Absent: unchanged; `null`: back to the default; a text: that text.
    let text = |value: &Option<Option<String>>, field: &str, max: usize| -> AppResult<Option<Option<String>>> {
        match value {
            None => Ok(None),
            Some(None) => Ok(Some(None)),
            Some(Some(v)) => Ok(Some(Some(validate_text(v, field, max)?))),
        }
    };
    let name = text(&req.name, "name", MAX_NAME_CHARS)?;
    let short_name = text(&req.short_name, "short_name", MAX_SHORT_NAME_CHARS)?;
    let color = match &req.color {
        None => None,
        Some(None) => Some(None),
        Some(Some(value)) => Some(Some(palette_color(value).ok_or_else(|| {
            AppError::bad_request(format!("color must be one of {} or null", PALETTE.join(", ")))
        })?)),
    };
    if name.is_none() && short_name.is_none() && color.is_none() {
        return Ok(Json(current(&state).await?));
    }
    let change = sqlx::query(
        "UPDATE server_appearance SET name = CASE WHEN $1 THEN $2 ELSE name END,
                short_name = CASE WHEN $3 THEN $4 ELSE short_name END,
                color = CASE WHEN $5 THEN $6 ELSE color END, updated_at = now()",
    )
    .bind(name.is_some())
    .bind(name.flatten())
    .bind(short_name.is_some())
    .bind(short_name.flatten())
    .bind(color.is_some())
    .bind(color.flatten());
    Ok(Json(save(&state, change).await?))
}

#[derive(Deserialize, utoipa::ToSchema)]
pub struct SetServerIconReq {
    /// A still image I uploaded with `POST /media`, `purpose=avatar` (PNG, JPEG or WebP; square, 512 px is enough).
    pub media_id: Uuid,
}

#[utoipa::path(
    put,
    path = "/server/icon",
    operation_id = "setServerIcon",
    tag = "Server",
    summary = r#"Change the server's icon"#,
    description = r#"For the server's administrator. The image is first uploaded as a profile photo (`POST /media`, `purpose=avatar`: a still JPEG, 1024 px at most), cropped square by the app. Emits `server.updated` for everyone; `icon_url` changes."#,
    responses(
        (status = 200, description = r#"The server's appearance."#, body = crate::server_info::ServerInfo),
        (status = 400, description = r#"`bad_request`: a media that is not a still image I uploaded."#, body = crate::error::ErrorBody),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 403, description = r#"`forbidden`: not the server's administrator."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn set_icon(State(state): State<AppState>, auth: AuthUser, Json(req): Json<SetServerIconReq>) -> AppResult<Json<ServerInfo>> {
    require_server_admin(&state.db, auth.user_id).await?;
    {
        let mut conn = state.db.acquire().await?;
        crate::authz::require_own_still_media(&mut conn, req.media_id, auth.user_id).await?;
    }
    let change = sqlx::query("UPDATE server_appearance SET icon_media_id = $1, updated_at = now()").bind(req.media_id);
    Ok(Json(save(&state, change).await?))
}

#[utoipa::path(
    delete,
    path = "/server/icon",
    operation_id = "deleteServerIcon",
    tag = "Server",
    summary = r#"Remove the server's icon"#,
    description = r#"For the server's administrator: the apps show the short name's first letter on the colour again. Emits `server.updated` for everyone."#,
    responses(
        (status = 200, description = r#"The server's appearance."#, body = crate::server_info::ServerInfo),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 403, description = r#"`forbidden`: not the server's administrator."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn delete_icon(State(state): State<AppState>, auth: AuthUser) -> AppResult<Json<ServerInfo>> {
    require_server_admin(&state.db, auth.user_id).await?;
    let change = sqlx::query("UPDATE server_appearance SET icon_media_id = NULL, updated_at = now() WHERE icon_media_id IS NOT NULL");
    Ok(Json(save(&state, change).await?))
}

#[utoipa::path(
    get,
    path = "/server/icon",
    operation_id = "getServerIcon",
    tag = "Server",
    summary = r#"The server's icon"#,
    description = r#"The image, JPEG. Public. `ETag` names the image: send it back as `If-None-Match` to get 304 while it has not changed. `icon_url` of `GET /server/info` adds `?v=<version>`: that address never changes content."#,
    params(
        ("v" = Option<String>, Query, description = r#"The version from `icon_url`: ignored by the server, it only makes the address change with the image."#),
        ("If-None-Match" = Option<String>, Header, description = r#"The `ETag` received with the image."#),
    ),
    responses(
        (status = 200, description = r#"The icon. `Cache-Control: no-cache` and `ETag`."#, body = crate::openapi::schemas::Binary, content_type = "image/jpeg"),
        (status = 304, description = r#"Unchanged since that `ETag`."#),
        (status = 404, description = r#"`not_found`: the server has no icon."#, body = crate::error::ErrorBody),
    ),
    security(()),
)]
pub async fn get_icon(State(state): State<AppState>, headers: HeaderMap) -> AppResult<Response> {
    let icon: Option<(Uuid, String, String)> = sqlx::query_as(
        "SELECT md.id, md.path, md.mime FROM server_appearance s JOIN media md ON md.id = s.icon_media_id",
    )
    .fetch_optional(&state.db)
    .await?;
    let (id, path, mime) = icon.ok_or_else(|| AppError::not_found("the server has no icon"))?;
    let etag = format!("\"{}\"", id.simple());
    let mut out = HeaderMap::new();
    out.insert(header::ETAG, HeaderValue::from_str(&etag).map_err(AppError::internal)?);
    out.insert(header::CACHE_CONTROL, HeaderValue::from_static("no-cache"));
    out.insert(header::X_CONTENT_TYPE_OPTIONS, HeaderValue::from_static("nosniff"));
    out.insert(header::CONTENT_SECURITY_POLICY, HeaderValue::from_static("sandbox"));
    let matches = headers
        .get(header::IF_NONE_MATCH)
        .and_then(|v| v.to_str().ok())
        .is_some_and(|v| v.split(',').any(|tag| tag.trim().trim_start_matches("W/") == etag || tag.trim() == "*"));
    if matches {
        return Ok((StatusCode::NOT_MODIFIED, out).into_response());
    }
    let bytes = state.media.get(&path).await.map_err(AppError::internal)?;
    out.insert(header::CONTENT_TYPE, HeaderValue::from_str(&mime).map_err(AppError::internal)?);
    Ok((out, bytes).into_response())
}

/// `server admin <name or id> [on|off]`: shows whether the account is the server's administrator, or makes it one
/// (`on`) or not (`off`). Several administrators may coexist.
/// A human account still there, for the operator's commands: by id first (a valid UUID), else by name (case
/// ignored). Its id and name, or why there is none.
pub async fn find_account(db: &sqlx::PgPool, name: &str) -> anyhow::Result<(Uuid, String)> {
    let by_id: Option<(Uuid, String)> = match Uuid::parse_str(name) {
        Ok(id) => sqlx::query_as("SELECT id, display_name FROM users WHERE kind = 'human' AND deleted_at IS NULL AND id = $1")
            .bind(id)
            .fetch_optional(db)
            .await?,
        Err(_) => None,
    };
    if let Some(user) = by_id {
        return Ok(user);
    }
    let mut users: Vec<(Uuid, String)> = sqlx::query_as(
        "SELECT id, display_name FROM users
         WHERE kind = 'human' AND deleted_at IS NULL AND lower(display_name) = lower($1) LIMIT 2",
    )
    .bind(name)
    .fetch_all(db)
    .await?;
    match users.len() {
        0 => anyhow::bail!("aucun compte «\u{a0}{name}\u{a0}»"),
        1 => Ok(users.remove(0)),
        _ => anyhow::bail!("plusieurs comptes s'appellent «\u{a0}{name}\u{a0}» : donner son id"),
    }
}

pub async fn admin_command(db: &sqlx::PgPool, args: &str) -> anyhow::Result<String> {
    let args = args.trim();
    let (name, action) = match args.rsplit_once(char::is_whitespace) {
        Some((name, last)) if matches!(last, "on" | "off") => (name.trim(), Some(last == "on")),
        _ => (args, None),
    };
    if name.is_empty() {
        anyhow::bail!("usage : server admin <nom ou id> [on|off]");
    }
    let (id, display_name) = find_account(db, name).await?;
    let admin: bool = sqlx::query_scalar("SELECT server_admin FROM users WHERE id = $1").bind(id).fetch_one(db).await?;
    let admin = match action {
        None => admin,
        Some(on) => {
            sqlx::query("UPDATE users SET server_admin = $2 WHERE id = $1").bind(id).bind(on).execute(db).await?;
            on
        }
    };
    Ok(if admin {
        format!("{display_name} est administrateur du serveur.")
    } else {
        format!("{display_name} n'est pas administrateur du serveur.")
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_palette_is_matched_in_any_case() {
        assert_eq!(palette_color("#2450FF").as_deref(), Some("#2450ff"));
        assert_eq!(palette_color(" #475569 ").as_deref(), Some("#475569"));
        assert_eq!(palette_color("#123456"), None);
        assert_eq!(palette_color("blue"), None);
    }

    #[test]
    fn the_short_name_is_the_first_word_cut_at_12() {
        assert_eq!(short_name_of("Asso du quartier"), "Asso");
        assert_eq!(short_name_of("  Famille "), "Famille");
        assert_eq!(short_name_of("bije.pariente.example.org"), "bije.parient");
        assert_eq!(short_name_of("Évènementiels-du-coin"), "Évènementiel");
    }

    #[test]
    fn the_host_comes_from_the_public_url() {
        assert_eq!(host_of("https://bije.example.org"), "bije.example.org");
        assert_eq!(host_of("https://bije.example.org:8443/x?y"), "bije.example.org");
        assert_eq!(host_of("http://localhost:8080"), "localhost");
        assert_eq!(host_of("http://[::1]:8080"), "::1");
    }

    #[test]
    fn the_default_name_follows_the_variables() {
        let mut config = Config::for_tests(String::new(), std::path::PathBuf::new());
        config.public_url = "https://chat.example.org/".into();
        assert_eq!(default_name(&config), "chat.example.org");
        assert_eq!(server_url(&config), "https://chat.example.org");
        config.operator_name = Some("Asso du quartier".into());
        assert_eq!(default_name(&config), "Asso du quartier");
        config.server_name = Some("Les voisins".into());
        assert_eq!(default_name(&config), "Les voisins");
    }
}
