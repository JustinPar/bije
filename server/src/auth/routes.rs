use axum::{
    extract::{Path, State},
    http::{
        header::{HeaderName, SET_COOKIE},
        HeaderValue, StatusCode,
    },
    Json,
};
use serde::{Deserialize, Serialize};
use sqlx::PgPool;
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{
    auth::{extractor::{AuthUser, SESSION_COOKIE}, generate_token, hash_password, hash_token, verify_password},
    db::is_unique_violation,
    dto::{double_option, MeDto, UserDto, ME_COLUMNS, USER_COLUMNS},
    error::{AppError, AppResult, ErrorCode},
    state::AppState,
};

#[derive(Deserialize, utoipa::ToSchema)]
pub struct RegisterReq {
    pub invite_code: String,
    pub display_name: String,
    pub password: String,
    #[serde(default)]
    pub device_name: Option<String>,
    /// `true`: the person ticked « J'accepte les conditions d'utilisation » (#3). Optional so that older apps still
    /// sign up: without it the account is asked once, through `terms_accepted` in the settings.
    #[serde(default)]
    pub accepted_terms: Option<bool>,
}

#[derive(Deserialize, utoipa::ToSchema)]
pub struct LoginReq {
    pub display_name: String,
    pub password: String,
    #[serde(default)]
    pub device_name: Option<String>,
}

#[derive(Serialize, utoipa::ToSchema)]
pub struct SessionResp {
    pub token: String,
    pub user: MeDto,
    pub device_id: Uuid,
}

pub fn validate_display_name(name: &str) -> AppResult<String> {
    let name = name.trim();
    if name.is_empty() || name.chars().count() > 40 {
        return Err(AppError::bad_request("display_name must be 1 to 40 characters"));
    }
    // '@' is reserved for mentions; control characters would break notifications and prompts.
    if name.contains('@') || name.chars().any(char::is_control) {
        return Err(AppError::bad_request("display_name contains invalid characters"));
    }
    // Reserved for deleted accounts, the AI personas and the system account: nobody may pass for one.
    if name.to_lowercase() == DELETED_NAME.to_lowercase()
        || crate::ai::personas::is_reserved_name(name)
        || crate::system_user::is_reserved_name(name)
    {
        return Err(AppError::bad_request("display_name already taken"));
    }
    Ok(name.to_string())
}

pub fn validate_password(password: &str) -> AppResult<()> {
    if password.chars().count() < 8 {
        return Err(AppError::bad_request("password must be at least 8 characters"));
    }
    Ok(())
}

async fn create_device(db: &PgPool, user_id: Uuid, name: Option<String>) -> AppResult<(Uuid, String)> {
    let token = generate_token();
    let device_id = Uuid::new_v4();
    sqlx::query("INSERT INTO devices (id, user_id, name, session_token_hash) VALUES ($1, $2, $3, $4)")
        .bind(device_id)
        .bind(user_id)
        .bind(name)
        .bind(hash_token(&token))
        .execute(db)
        .await?;
    Ok((device_id, token))
}

/// Me, with what only I see (`MeDto`).
async fn fetch_user(db: &PgPool, id: Uuid) -> AppResult<MeDto> {
    let user = sqlx::query_as::<_, MeDto>(&format!("SELECT {ME_COLUMNS} FROM users WHERE id = $1"))
        .bind(id)
        .fetch_optional(db)
        .await?
        .ok_or_else(|| AppError::not_found("user not found"))?;
    Ok(user)
}

#[utoipa::path(
    post,
    path = "/auth/register",
    operation_id = "register",
    tag = "Auth",
    summary = r#"Sign up with an invitation"#,
    description = r#"Creates the account and a first device, and returns its token. No sign-up without an invitation: codes are made in the apps (`POST /invites`) or on the server (`server invite`). The invitation link is `<server>/invite/<code>`: send its last part as `invite_code`. While the server has no human account, its setup code (`SETUP_CODE`, see `GET /auth/setup`) is accepted as `invite_code` too; the first account then gets a « Modération » group, chosen as the moderation group if none is. The first account of a server is its administrator (`server_admin`). `accepted_terms: true` records that the person accepted the terms of use (`/conditions.html`); without it the account's `terms_accepted` stays false. Rate-limited per IP address with the sign-in: 10 tries in a row, then one every 6 s (429 `rate_limited`)."#,
    responses(
        (status = 201, description = r#"Account created."#, body = crate::auth::routes::SessionResp),
        (status = 400, description = r#"`invalid_invite`: unknown, expired or used up code; `bad_request`: name or password refused, name taken."#, body = crate::error::ErrorBody),
        (status = 429, description = r#"`rate_limited`."#, body = crate::error::ErrorBody),
    ),
    security(()),
)]
pub async fn register(State(state): State<AppState>, Json(req): Json<RegisterReq>) -> AppResult<(StatusCode, Json<SessionResp>)> {
    let name = validate_display_name(&req.display_name)?;
    validate_password(&req.password)?;
    let password = req.password.clone();
    let password_hash = tokio::task::spawn_blocking(move || hash_password(&password))
        .await
        .map_err(AppError::internal)??;

    let mut tx = state.db.begin().await?;
    // One sign-up at a time: « the first account » and the setup code's « no account yet » stay true until commit.
    sqlx::query("SELECT pg_advisory_xact_lock(hashtext('bije_register'))").execute(&mut *tx).await?;
    let first_account = !crate::auth::has_human_account(&mut *tx).await?;
    let invite: Option<(Option<Uuid>,)> = sqlx::query_as(
        "SELECT created_by FROM invites WHERE code = $1 AND uses_left > 0 AND expires_at > now() FOR UPDATE",
    )
    .bind(&req.invite_code)
    .fetch_optional(&mut *tx)
    .await?;
    // The setup code (`SETUP_CODE`) is an invitation only while the server has no human account. Trimmed and in
    // lowercase on both sides: the apps send the code in lowercase.
    let setup_code = || {
        state.config.setup_code.as_ref().is_some_and(|code| crate::auth::secret_matches(&req.invite_code.trim().to_lowercase(), &code.expose().trim().to_lowercase()))
    };
    let invited_by = match invite {
        Some((created_by,)) => created_by,
        None if first_account && setup_code() => None,
        None => return Err(AppError::new(ErrorCode::InvalidInvite, "invite is invalid, expired or exhausted")),
    };

    let user_id = Uuid::new_v4();
    let inserted = sqlx::query(
        "INSERT INTO users (id, display_name, password_hash, kind, terms_accepted_at, invited_by, server_admin)
         VALUES ($1, $2, $3, 'human', CASE WHEN $4 THEN now() END, $5, $6)",
    )
    .bind(user_id)
    .bind(&name)
    .bind(&password_hash)
    .bind(req.accepted_terms == Some(true))
    .bind(invited_by)
    // The first account of a server is its administrator (`users.server_admin`).
    .bind(first_account)
    .execute(&mut *tx)
    .await;
    match inserted {
        Ok(_) => {}
        Err(e) if is_unique_violation(&e) => return Err(AppError::bad_request("display_name already taken")),
        Err(e) => return Err(e.into()),
    }
    // Without a matching row (the setup code), nothing to count.
    sqlx::query("UPDATE invites SET uses_left = uses_left - 1 WHERE code = $1 AND uses_left > 0")
        .bind(&req.invite_code)
        .execute(&mut *tx)
        .await?;
    tx.commit().await?;

    // The first account of a fresh server gets the moderation group, unless one is chosen. The account exists: a
    // failure here is only logged.
    if first_account && state.config.auto_moderation_group {
        if let Err(error) = crate::moderation::ensure_moderation_group(&state, user_id).await {
            tracing::warn!(%error, "moderation group not created for the first account");
        }
    }

    let (device_id, token) = create_device(&state.db, user_id, req.device_name).await?;
    let user = fetch_user(&state.db, user_id).await?;
    Ok((StatusCode::CREATED, Json(SessionResp { token, user, device_id })))
}

/// What the sign-in screen of a fresh server needs to know, and nothing more.
#[derive(Serialize, utoipa::ToSchema)]
pub struct AuthSetupResp {
    /// The server has no human account yet: the first one is to be created.
    pub needs_first_account: bool,
    /// A setup code (`SETUP_CODE`) is set on the server: while `needs_first_account`, it signs up as an `invite_code`.
    pub setup_code: bool,
}

#[utoipa::path(
    get,
    path = "/auth/setup",
    operation_id = "getAuthSetup",
    tag = "Auth",
    summary = r#"Is this server new?"#,
    description = r#"Whether the server still waits for its first account, and whether a setup code (`SETUP_CODE`) is set: the site's sign-in screen then offers to create the first account with that code (`POST /auth/register` with it as `invite_code`), or else points to the first invitation written in the server's logs. Rate-limited per IP address with the sign-in: 10 tries in a row, then one every 6 s (429 `rate_limited`)."#,
    responses(
        (status = 200, description = r#"The server's state."#, body = crate::auth::routes::AuthSetupResp),
        (status = 429, description = r#"`rate_limited`."#, body = crate::error::ErrorBody),
    ),
    security(()),
)]
pub async fn setup(State(state): State<AppState>) -> AppResult<Json<AuthSetupResp>> {
    Ok(Json(AuthSetupResp {
        needs_first_account: !crate::auth::has_human_account(&state.db).await?,
        setup_code: state.config.setup_code.is_some(),
    }))
}

/// What « Rejoindre » shows before signing up with an invitation link.
#[derive(Serialize, utoipa::ToSchema)]
pub struct InviteInfo {
    /// The code still signs up: known, with uses left, not expired (or the server's setup code while it has no
    /// account).
    pub valid: bool,
    /// The display name of the account that made the invitation; `null` when not valid, for an invitation of the
    /// operator (`server invite`, the first invitation, the setup code) or of a deleted account.
    #[schema(required = true)]
    pub inviter_name: Option<String>,
}

/// An invitation code is 16 hex characters, a setup code a few dozen: anything longer is not looked up.
const INVITE_CODE_MAX_CHARS: usize = 128;

#[utoipa::path(
    get,
    path = "/auth/invite/{code}",
    operation_id = "getInviteInfo",
    tag = "Auth",
    summary = r#"Who invites me?"#,
    description = r#"Whether an invitation code (the last part of `<server>/invite/<code>`) still signs up, and who made it: « Rejoindre » shows « <inviter_name> t'invite sur ce serveur Bije. », or that the link is no longer valid. Always 200: an unknown, exhausted or expired code answers `valid: false`. While the server has no human account, its setup code is valid, without inviter. Using the code is `POST /auth/register`. Rate-limited per IP address with the sign-in: 10 tries in a row, then one every 6 s (429 `rate_limited`)."#,
    params(
        ("code", description = r#"The invitation code."#),
    ),
    responses(
        (status = 200, description = r#"The invitation's state."#, body = crate::auth::routes::InviteInfo),
        (status = 429, description = r#"`rate_limited`."#, body = crate::error::ErrorBody),
    ),
    security(()),
)]
pub async fn invite_info(State(state): State<AppState>, Path(code): Path<String>) -> AppResult<Json<InviteInfo>> {
    let invalid = Json(InviteInfo { valid: false, inviter_name: None });
    if code.is_empty() || code.chars().count() > INVITE_CODE_MAX_CHARS {
        return Ok(invalid);
    }
    let invite: Option<(Option<String>,)> = sqlx::query_as(
        "SELECT u.display_name FROM invites i
         LEFT JOIN users u ON u.id = i.created_by AND u.kind = 'human' AND u.deleted_at IS NULL
         WHERE i.code = $1 AND i.uses_left > 0 AND i.expires_at > now()",
    )
    .bind(&code)
    .fetch_optional(&state.db)
    .await?;
    if let Some((inviter_name,)) = invite {
        return Ok(Json(InviteInfo { valid: true, inviter_name }));
    }
    // Same rule as `register`: the setup code, trimmed and in lowercase, while there is no human account.
    let setup_code = state.config.setup_code.as_ref().is_some_and(|setup| {
        crate::auth::secret_matches(&code.trim().to_lowercase(), &setup.expose().trim().to_lowercase())
    });
    if setup_code && !crate::auth::has_human_account(&state.db).await? {
        return Ok(Json(InviteInfo { valid: true, inviter_name: None }));
    }
    Ok(invalid)
}

#[utoipa::path(
    post,
    path = "/auth/login",
    operation_id = "login",
    tag = "Auth",
    summary = r#"Sign in"#,
    description = r#"Every sign-in creates a new device and its token. The token does not expire: it works until the device is signed out or revoked. Rate-limited per IP address with the sign-in: 10 tries in a row, then one every 6 s (429 `rate_limited`)."#,
    responses(
        (status = 200, description = r#"Signed in."#, body = crate::auth::routes::SessionResp),
        (status = 401, description = r#"`invalid_credentials`: wrong name or password (the same for an unknown name)."#, body = crate::error::ErrorBody),
        (status = 429, description = r#"`rate_limited`."#, body = crate::error::ErrorBody),
    ),
    security(()),
)]
pub async fn login(State(state): State<AppState>, Json(req): Json<LoginReq>) -> AppResult<Json<SessionResp>> {
    let row: Option<(Uuid, Option<String>)> =
        sqlx::query_as("SELECT id, password_hash FROM users WHERE lower(display_name) = lower($1) AND kind = 'human' AND deleted_at IS NULL")
            .bind(req.display_name.trim())
            .fetch_optional(&state.db)
            .await?;
    let invalid = || AppError::new(ErrorCode::InvalidCredentials, "invalid name or password");
    let (user_id, hash) = row.ok_or_else(invalid)?;
    let hash = hash.ok_or_else(invalid)?;
    let password = req.password.clone();
    let ok = tokio::task::spawn_blocking(move || verify_password(&password, &hash))
        .await
        .map_err(AppError::internal)?;
    if !ok {
        return Err(invalid());
    }
    let (device_id, token) = create_device(&state.db, user_id, req.device_name).await?;
    let user = fetch_user(&state.db, user_id).await?;
    Ok(Json(SessionResp { token, user, device_id }))
}

/// The web's answer to a sign-in: the token travels in the cookie, never in the body.
#[derive(Serialize, utoipa::ToSchema)]
pub struct WebSessionResp {
    pub user: MeDto,
    pub device_id: Uuid,
}

type CookieHeader = [(HeaderName, HeaderValue); 1];

fn session_cookie(token: &str) -> CookieHeader {
    let value = format!("{SESSION_COOKIE}={token}; HttpOnly; Secure; SameSite=Strict; Path=/; Max-Age=31536000");
    [(SET_COOKIE, HeaderValue::from_str(&value).expect("hex token"))]
}

fn cleared_session_cookie() -> CookieHeader {
    let value = format!("{SESSION_COOKIE}=; HttpOnly; Secure; SameSite=Strict; Path=/; Max-Age=0");
    [(SET_COOKIE, HeaderValue::from_str(&value).expect("static cookie"))]
}

#[utoipa::path(
    post,
    path = "/auth/web/register",
    operation_id = "webRegister",
    tag = "Auth",
    summary = r#"Sign up (browser)"#,
    description = r#"Like `POST /auth/register`, but the token goes into the `bije_session` cookie (HttpOnly) instead of the body. Every write authenticated by this cookie must then send `X-Bije-Client: web`. Rate-limited per IP address with the sign-in: 10 tries in a row, then one every 6 s (429 `rate_limited`)."#,
    responses(
        (status = 201, description = r#"Account created, cookie set."#, body = crate::auth::routes::WebSessionResp, headers(("Set-Cookie" = String, description = r#"`bije_session=<token>; HttpOnly; Secure; SameSite=Strict; Path=/; Max-Age=31536000`."#))),
        (status = 400, description = r#"Like `POST /auth/register`."#, body = crate::error::ErrorBody),
        (status = 429, description = r#"`rate_limited`."#, body = crate::error::ErrorBody),
    ),
    security(()),
)]
pub async fn web_register(State(state): State<AppState>, Json(req): Json<RegisterReq>)
    -> AppResult<(StatusCode, CookieHeader, Json<WebSessionResp>)> {
    let (status, Json(session)) = register(State(state), Json(req)).await?;
    let cookie = session_cookie(&session.token);
    Ok((status, cookie, Json(WebSessionResp { user: session.user, device_id: session.device_id })))
}

#[utoipa::path(
    post,
    path = "/auth/web/login",
    operation_id = "webLogin",
    tag = "Auth",
    summary = r#"Sign in (browser)"#,
    description = r#"Like `POST /auth/login`, the token in the `bije_session` cookie. Rate-limited per IP address with the sign-in: 10 tries in a row, then one every 6 s (429 `rate_limited`)."#,
    responses(
        (status = 200, description = r#"Signed in, cookie set."#, body = crate::auth::routes::WebSessionResp, headers(("Set-Cookie" = String, description = r#"`bije_session=<token>; HttpOnly; Secure; SameSite=Strict; Path=/; Max-Age=31536000`."#))),
        (status = 401, description = r#"`invalid_credentials`."#, body = crate::error::ErrorBody),
        (status = 429, description = r#"`rate_limited`."#, body = crate::error::ErrorBody),
    ),
    security(()),
)]
pub async fn web_login(State(state): State<AppState>, Json(req): Json<LoginReq>)
    -> AppResult<(CookieHeader, Json<WebSessionResp>)> {
    let Json(session) = login(State(state), Json(req)).await?;
    let cookie = session_cookie(&session.token);
    Ok((cookie, Json(WebSessionResp { user: session.user, device_id: session.device_id })))
}

/// Who the cookie (or the header) signs in: the web asks at load time whether to show the sign-in.
#[utoipa::path(
    get,
    path = "/auth/web/session",
    operation_id = "getWebSession",
    tag = "Auth",
    summary = r#"Current session"#,
    description = r#"Who is signed in: the site calls it when it loads."#,
    responses(
        (status = 200, description = r#"A valid session."#, body = crate::auth::routes::WebSessionResp),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn web_session(State(state): State<AppState>, auth: AuthUser) -> AppResult<Json<WebSessionResp>> {
    let user = fetch_user(&state.db, auth.user_id).await?;
    Ok(Json(WebSessionResp { user, device_id: auth.device_id }))
}

/// Also clears the web's cookie; the apps ignore the header.
#[utoipa::path(
    post,
    path = "/auth/logout",
    operation_id = "logout",
    tag = "Auth",
    summary = r#"Sign out"#,
    description = r#"Deletes the calling device: its token stops working, it gets no more notifications."#,
    responses(
        (status = 204, description = r#"Signed out."#, headers(("Set-Cookie" = String, description = r#"`bije_session=; …; Max-Age=0`: clears the browser's cookie (apps ignore it)."#))),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn logout(State(state): State<AppState>, auth: AuthUser) -> AppResult<(StatusCode, CookieHeader)> {
    sqlx::query("DELETE FROM devices WHERE id = $1").bind(auth.device_id).execute(&state.db).await?;
    Ok((StatusCode::NO_CONTENT, cleared_session_cookie()))
}

/// Exactly one of the three: an iPhone or a Mac sends `apns_token`, Android `fcm_token` (#74), the web
/// its push subscription `web_push` (#70).
#[derive(Deserialize, utoipa::ToSchema)]
pub struct PushTokenReq {
    #[serde(default)]
    pub apns_token: Option<String>,
    #[serde(default)]
    pub fcm_token: Option<String>,
    #[serde(default)]
    pub web_push: Option<serde_json::Value>,
    /// `true`: the app computes its icon badge itself (the sum over all its accounts, multi-server), so its APNs
    /// notifications carry no `badge`. Absent or `false`: the server sets the badge, as for older apps. Stored with
    /// the token, at each call.
    #[serde(default)]
    pub computes_badge: Option<bool>,
    /// The device's X25519 public key for the push relay (#13): 32 bytes, base64. Sent with `key_id`, alongside
    /// `apns_token` or `fcm_token`: the notifications then go through the relay, sealed for this key
    /// (libsodium `crypto_box_seal`). Absent: sent in clear, directly, if the server has its own APNs and FCM keys.
    /// Stored with the token, at each call.
    #[serde(default)]
    pub push_key: Option<String>,
    /// The key's short name, chosen by the app (1 to 32 characters among `A-Z a-z 0-9 - _`): every relayed
    /// notification carries it, in clear, for the app to find the account's key.
    #[serde(default)]
    pub key_id: Option<String>,
    /// `true`: `apns_token` is from Apple's sandbox (a development build of the app). Absent or `false`: production
    /// (TestFlight, App Store).
    #[serde(default)]
    pub apns_sandbox: Option<bool>,
}

/// `key_id` of `POST /devices/push-token`: at most this many characters.
pub const PUSH_KEY_ID_MAX_CHARS: usize = 32;

/// `push_key` and `key_id`, checked: both or neither, a 32-byte key, a short id.
fn relay_key(req: &PushTokenReq) -> Result<Option<(String, String)>, AppError> {
    match (req.push_key.as_deref().map(str::trim), req.key_id.as_deref().map(str::trim)) {
        (None, None) => Ok(None),
        (Some(key), Some(id)) => {
            if req.web_push.is_some() {
                return Err(AppError::bad_request("push_key goes with apns_token or fcm_token, not web_push"));
            }
            if crate::push::seal::decode_push_key(key).is_none() {
                return Err(AppError::bad_request("push_key must be 32 bytes in base64"));
            }
            let valid_id = (1..=PUSH_KEY_ID_MAX_CHARS).contains(&id.len())
                && id.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_');
            if !valid_id {
                return Err(AppError::bad_request(format!("key_id must be 1 to {PUSH_KEY_ID_MAX_CHARS} characters among A-Z a-z 0-9 - _")));
            }
            Ok(Some((key.to_string(), id.to_string())))
        }
        _ => Err(AppError::bad_request("send push_key and key_id together")),
    }
}

#[utoipa::path(
    post,
    path = "/devices/push-token",
    operation_id = "setPushToken",
    tag = "Devices",
    summary = r#"Get notifications"#,
    description = r#"Saves the calling device's notification token: exactly one of `apns_token` (iPhone, Mac), `fcm_token` (Android) or `web_push` (a browser's `PushSubscription.toJSON()`). Send it at every launch and when it changes. `computes_badge: true` (an app that counts its icon badge over all its accounts): APNs notifications then carry no `badge`; every notification carries `server`, the server's address. `push_key` and `key_id` (with `apns_token` or `fcm_token`): the notifications go through the push relay, sealed for this key; `apns_sandbox: true` for a development build's APNs token. The token leaves my other devices that had it; a Web Push subscription leaves every other device, whatever the account (a shared browser)."#,
    responses(
        (status = 204, description = r#"Done."#),
        (status = 400, description = r#"`bad_request`: none or several fields, an empty value, an invalid Web Push subscription or an unknown push service, a `push_key` without `key_id` (or the reverse), not 32 bytes of base64, or with `web_push`, an invalid `key_id`."#, body = crate::error::ErrorBody),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn push_token(State(state): State<AppState>, auth: AuthUser, Json(req): Json<PushTokenReq>) -> AppResult<StatusCode> {
    let relay_key = relay_key(&req)?;
    let web_push = match req.web_push {
        None => None,
        Some(value) => {
            let sub: crate::push::webpush::Subscription = serde_json::from_value(value)
                .map_err(|_| AppError::bad_request("web_push must be {endpoint, keys: {p256dh, auth}}"))?;
            let sub = sub.validate(state.config.web_push_allow_any_endpoint).map_err(AppError::bad_request)?;
            Some(sub.to_column())
        }
    };
    let (column, token) = match (req.apns_token.as_deref(), req.fcm_token.as_deref(), web_push.as_deref()) {
        (Some(t), None, None) => ("apns_token", t.trim()),
        (None, Some(t), None) => ("fcm_token", t.trim()),
        (None, None, Some(t)) => ("web_push", t),
        _ => return Err(AppError::bad_request("send exactly one of apns_token, fcm_token and web_push")),
    };
    if token.is_empty() {
        return Err(AppError::bad_request(format!("{column} is empty")));
    }
    // A token belongs to one installed app: my device row of a previous session on the same phone
    // (a logout that never reached the server) loses it, so the phone gets each push once.
    //
    // APNs and FCM: only my own rows. Clearing another account's would let anyone who learnt a token
    // cut its pushes, and the iPhone and Android apps drop a previous account's pushes (the token is
    // renewed at logout, and only conversations of the signed-in account are shown).
    //
    // Web Push: every other row, whoever owns it. The service worker shows every push it gets, so a
    // subscription left on a previous account's row (cookies cleared without signing out, then
    // someone else signs in on the same browser) would show that account's messages to the new one.
    // The value carries the subscription's secret keys (p256dh, auth), so only the browser holding
    // the subscription can send it: nobody can cut someone else's pushes with it.
    let only_mine = column != "web_push";
    let mut tx = state.db.begin().await?;
    sqlx::query(&format!(
        "UPDATE devices SET {column} = NULL WHERE {column} = $2 AND id <> $1 AND (NOT $4 OR user_id = $3)"
    ))
    .bind(auth.device_id)
    .bind(token)
    .bind(auth.user_id)
    .bind(only_mine)
    .execute(&mut *tx)
    .await?;
    sqlx::query(&format!(
        "UPDATE devices SET {column} = $2, computes_badge = $3, push_key = $4, push_key_id = $5, apns_sandbox = $6 WHERE id = $1"
    ))
    .bind(auth.device_id)
    .bind(token)
    .bind(req.computes_badge == Some(true))
    .bind(relay_key.as_ref().map(|(key, _)| key))
    .bind(relay_key.as_ref().map(|(_, id)| id))
    .bind(req.apns_sandbox == Some(true))
    .execute(&mut *tx)
    .await?;
    tx.commit().await?;
    Ok(StatusCode::NO_CONTENT)
}

/// The calling device gets no more push: its tokens and Web Push subscription go (the web, when the
/// browser unsubscribed).
#[utoipa::path(
    delete,
    path = "/devices/push-token",
    operation_id = "deletePushToken",
    tag = "Devices",
    summary = r#"Stop notifications"#,
    description = r#"Removes the calling device's APNs, FCM and Web Push tokens, and its `push_key`."#,
    responses(
        (status = 204, description = r#"Done."#),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn delete_push_token(State(state): State<AppState>, auth: AuthUser) -> AppResult<StatusCode> {
    sqlx::query("UPDATE devices SET apns_token = NULL, fcm_token = NULL, web_push = NULL, push_key = NULL, push_key_id = NULL WHERE id = $1")
        .bind(auth.device_id)
        .execute(&state.db)
        .await?;
    Ok(StatusCode::NO_CONTENT)
}

#[derive(Serialize, utoipa::ToSchema)]
pub struct WebPushKey {
    /// The server's VAPID public key (uncompressed P-256, base64url): `pushManager.subscribe`'s `applicationServerKey`.
    pub public_key: String,
}

/// The VAPID public key the browser subscribes with (`pushManager.subscribe`'s `applicationServerKey`).
#[utoipa::path(
    get,
    path = "/devices/web-push-key",
    operation_id = "getWebPushKey",
    tag = "Devices",
    summary = r#"The server's Web Push key"#,
    description = r#"The VAPID public key (RFC 8292) a browser subscribes with. It stays the same across restarts."#,
    responses(
        (status = 200, description = r#"The key."#, body = crate::auth::routes::WebPushKey),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 503, description = r#"`web_push_unavailable`: the server has no key."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn web_push_key(State(state): State<AppState>, _auth: AuthUser) -> AppResult<Json<WebPushKey>> {
    match &state.web_push_key {
        Some(key) => Ok(Json(WebPushKey { public_key: key.clone() })),
        None => Err(AppError::new(crate::error::ErrorCode::WebPushUnavailable, "this server has no Web Push key")),
    }
}

crate::text_enum! {
    /// `app`: Bije on a phone, a Mac or a browser, or a script; `agent`: an AI agent connected over MCP.
    pub enum DeviceKind { App = "app", Agent = "agent" } else App
}

#[derive(sqlx::FromRow)]
pub struct DeviceRow {
    pub id: Uuid,
    pub name: Option<String>,
    pub kind: DeviceKind,
    pub has_push: bool,
    pub created_at: OffsetDateTime,
    pub last_seen_at: OffsetDateTime,
}

/// A device of mine: an app's or a script's session, or an AI agent.
#[derive(Serialize, utoipa::ToSchema)]
pub struct DeviceDto {
    pub id: Uuid,
    /// The name given at sign-in (`device_name`).
    #[schema(required = true)]
    pub name: Option<String>,
    pub kind: DeviceKind,
    /// It gets notifications (APNs, FCM or Web Push).
    pub has_push: bool,
    #[serde(with = "time::serde::rfc3339")]
    pub created_at: OffsetDateTime,
    #[serde(with = "time::serde::rfc3339")]
    pub last_seen_at: OffsetDateTime,
    /// The device making the request.
    pub current: bool,
}

#[derive(Serialize, utoipa::ToSchema)]
pub struct DeviceList {
    /// Oldest first.
    pub devices: Vec<DeviceDto>,
}

#[derive(Serialize, utoipa::ToSchema)]
pub struct UserList {
    /// Everyone, the AIs and `bije_app` included, by name regardless of case.
    pub users: Vec<UserDto>,
}

#[utoipa::path(
    get,
    path = "/devices",
    operation_id = "listDevices",
    tag = "Devices",
    summary = r#"My devices"#,
    description = r#"My sessions, AI agents included (`kind: agent`)."#,
    responses(
        (status = 200, description = r#"My devices."#, body = crate::auth::routes::DeviceList),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn list_devices(State(state): State<AppState>, auth: AuthUser) -> AppResult<Json<DeviceList>> {
    let rows = sqlx::query_as::<_, DeviceRow>(
        "SELECT id, name, kind, (apns_token IS NOT NULL OR fcm_token IS NOT NULL OR web_push IS NOT NULL) AS has_push, created_at, last_seen_at
         FROM devices WHERE user_id = $1 ORDER BY created_at",
    )
    .bind(auth.user_id)
    .fetch_all(&state.db)
    .await?;
    let devices = rows
        .into_iter()
        .map(|row| DeviceDto {
            current: row.id == auth.device_id,
            id: row.id,
            name: row.name,
            kind: row.kind,
            has_push: row.has_push,
            created_at: row.created_at,
            last_seen_at: row.last_seen_at,
        })
        .collect();
    Ok(Json(DeviceList { devices }))
}

#[utoipa::path(
    delete,
    path = "/devices/{device_id}",
    operation_id = "revokeDevice",
    tag = "Devices",
    summary = r#"Revoke a device"#,
    description = r#"Its token stops working at once. Revoking oneself is allowed. For an AI agent, it also cuts its refresh."#,
    params(
        ("device_id", description = r#"Id of the device."#),
    ),
    responses(
        (status = 204, description = r#"Done."#),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 404, description = r#"`not_found`: not one of my devices."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn revoke_device(State(state): State<AppState>, auth: AuthUser, Path(device_id): Path<Uuid>) -> AppResult<StatusCode> {
    let res = sqlx::query("DELETE FROM devices WHERE id = $1 AND user_id = $2")
        .bind(device_id)
        .bind(auth.user_id)
        .execute(&state.db)
        .await?;
    if res.rows_affected() == 0 {
        return Err(AppError::not_found("device not found"));
    }
    Ok(StatusCode::NO_CONTENT)
}

#[utoipa::path(
    get,
    path = "/users",
    operation_id = "listUsers",
    tag = "Users",
    summary = r#"Every user"#,
    description = r#"Everyone, the AIs (`kind: bot`) and `bije_app` (`kind: system`) included. Recognise them by `kind`, never by id."#,
    responses(
        (status = 200, description = r#"The list."#, body = crate::auth::routes::UserList),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn list_users(State(state): State<AppState>, _auth: AuthUser) -> AppResult<Json<UserList>> {
    let users = sqlx::query_as::<_, UserDto>(&format!("SELECT {USER_COLUMNS} FROM users ORDER BY lower(display_name)"))
        .fetch_all(&state.db)
        .await?;
    Ok(Json(UserList { users }))
}

#[utoipa::path(
    get,
    path = "/users/me",
    operation_id = "getMe",
    tag = "Users",
    summary = r#"My profile"#,
    description = r#"My `UserDto`, plus what only I see of myself: `server_admin`."#,
    responses(
        (status = 200, description = r#"My profile."#, body = crate::dto::MeDto),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn get_me(State(state): State<AppState>, auth: AuthUser) -> AppResult<Json<MeDto>> {
    Ok(Json(fetch_user(&state.db, auth.user_id).await?))
}

#[derive(Deserialize, utoipa::ToSchema)]
pub struct UpdateMeReq {
    #[serde(default)]
    pub display_name: Option<String>,
    /// Absent: unchanged. `null`: remove the avatar. A uuid: set it.
    #[serde(default, deserialize_with = "double_option")]
    pub avatar_media_id: Option<Option<Uuid>>,
    /// Absent: unchanged. `null`: back to the default bubbles. An object: set (validated).
    #[serde(default, deserialize_with = "double_option")]
    pub message_style: Option<Option<crate::style::MessageStyleReq>>,
}

#[utoipa::path(
    patch,
    path = "/users/me",
    operation_id = "updateMe",
    tag = "Users",
    summary = r#"Edit my profile"#,
    description = r#"Name, photo, bubble style. An absent field is unchanged; `avatar_media_id: null` removes the photo, `message_style: null` goes back to the default bubbles. A change emits `user.updated` for everyone."#,
    responses(
        (status = 200, description = r#"My profile."#, body = crate::dto::MeDto),
        (status = 400, description = r#"`bad_request`: name refused or taken, a media that is not a still image I uploaded, an invalid style or a contrast under 4.5."#, body = crate::error::ErrorBody),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn update_me(State(state): State<AppState>, auth: AuthUser, Json(req): Json<UpdateMeReq>) -> AppResult<Json<MeDto>> {
    // Validate everything before writing anything.
    let name = req.display_name.as_deref().map(validate_display_name).transpose()?;
    let style = match &req.message_style {
        Some(Some(requested)) => Some(Some(crate::style::validate(requested)?)),
        Some(None) => Some(None),
        None => None,
    };
    if name.is_none() && req.avatar_media_id.is_none() && style.is_none() {
        return Ok(Json(fetch_user(&state.db, auth.user_id).await?));
    }

    let mut tx = crate::events::begin(&state.db).await?;
    if let Some(Some(media_id)) = req.avatar_media_id {
        crate::authz::require_own_still_media(&mut tx, media_id, auth.user_id).await?;
    }
    if let Some(name) = &name {
        let res = sqlx::query("UPDATE users SET display_name = $2 WHERE id = $1")
            .bind(auth.user_id)
            .bind(name)
            .execute(&mut *tx)
            .await;
        match res {
            Ok(_) => {}
            Err(e) if is_unique_violation(&e) => return Err(AppError::bad_request("display_name already taken")),
            Err(e) => return Err(e.into()),
        }
    }
    if let Some(avatar) = req.avatar_media_id {
        sqlx::query("UPDATE users SET avatar_media_id = $2 WHERE id = $1")
            .bind(auth.user_id)
            .bind(avatar)
            .execute(&mut *tx)
            .await?;
    }
    if let Some(style) = &style {
        let (bubble, text, font) = match style {
            Some(s) => (Some(s.bubble_color.as_str()), Some(s.text_color.as_str()), Some(s.font.as_str())),
            None => (None, None, None),
        };
        sqlx::query("UPDATE users SET bubble_color = $2, text_color = $3, font = $4 WHERE id = $1")
            .bind(auth.user_id)
            .bind(bubble)
            .bind(text)
            .bind(font)
            .execute(&mut *tx)
            .await?;
    }
    let user = sqlx::query_as::<_, UserDto>(&format!("SELECT {USER_COLUMNS} FROM users WHERE id = $1"))
        .bind(auth.user_id)
        .fetch_one(&mut *tx)
        .await?;
    crate::events::emit(&mut tx, None, crate::events::EventType::UserUpdated, &serde_json::json!({ "user": user })).await?;
    tx.commit().await?;
    crate::events::poke_everyone(&state);
    Ok(Json(fetch_user(&state.db, auth.user_id).await?))
}

/// The name every deleted account takes; their past messages stay, under this author.
pub const DELETED_NAME: &str = "Compte supprimé";

#[derive(Deserialize, utoipa::ToSchema)]
pub struct DeleteMeReq {
    pub password: String,
}

/// Deletes the caller's account (#86), like WhatsApp: the messages already sent stay readable by the
/// other members, under « Compte supprimé ». Everything else of the account goes: name, password,
/// avatar, style, groups (left as by `DELETE /conversations/{id}/members/…`), devices (every session
/// and push token, the AI agents too), pending agent authorizations, quick reactions, settings, AI requests, and
/// the photos no message or group uses.
#[utoipa::path(
    delete,
    path = "/users/me",
    operation_id = "deleteMe",
    tag = "Users",
    summary = r#"Delete my account"#,
    description = r#"For good. My messages stay readable by the others, under « Compte supprimé ». Every device of mine goes, I leave my groups (their ownership passes on), the name becomes free."#,
    responses(
        (status = 204, description = r#"Account deleted."#, headers(("Set-Cookie" = String, description = r#"`bije_session=; …; Max-Age=0`: clears the browser's cookie (apps ignore it)."#))),
        (status = 401, description = r#"`invalid_credentials`: wrong password, nothing is deleted."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn delete_me(State(state): State<AppState>, auth: AuthUser, Json(req): Json<DeleteMeReq>) -> AppResult<(StatusCode, CookieHeader)> {
    let hash: Option<String> = sqlx::query_scalar("SELECT password_hash FROM users WHERE id = $1")
        .bind(auth.user_id)
        .fetch_one(&state.db)
        .await?;
    let hash = hash.ok_or_else(|| AppError::new(ErrorCode::InvalidCredentials, "invalid password"))?;
    let password = req.password.clone();
    let ok = tokio::task::spawn_blocking(move || verify_password(&password, &hash))
        .await
        .map_err(AppError::internal)?;
    if !ok {
        return Err(AppError::new(ErrorCode::InvalidCredentials, "invalid password"));
    }
    delete_account(&state, auth.user_id).await?;
    Ok((StatusCode::NO_CONTENT, cleared_session_cookie()))
}

/// Deletes the account as `DELETE /users/me` does, without its password check: also `server remove-user` (#3).
pub async fn delete_account(state: &AppState, user_id: Uuid) -> AppResult<()> {
    let mut tx = crate::events::begin(&state.db).await?;
    // Its row locked first, as `POST /invites` does: an invitation made meanwhile is either deleted below, or refused
    // once this deletion is committed.
    sqlx::query("SELECT 1 FROM users WHERE id = $1 FOR UPDATE").bind(user_id).execute(&mut *tx).await?;
    let moderation = crate::moderation::moderation_group(&mut *tx).await?;
    let groups: Vec<Uuid> = sqlx::query_scalar(
        "SELECT m.conversation_id FROM members m JOIN conversations c ON c.id = m.conversation_id
         WHERE m.user_id = $1 AND c.kind = 'group'",
    )
    .bind(user_id)
    .fetch_all(&mut *tx)
    .await?;
    // Bijoux first, while the account is still in their discussions: hand over or cancel what it owns.
    let cancelled = crate::bijoux::discussion::on_account_deleted(&mut tx, user_id).await?;
    for &id in &groups {
        crate::conversations::leave_group(&mut tx, id, user_id).await?;
    }
    // A discussion whose owner left by the usual rule (last organizer gone): its Bijou follows, unless it was just
    // cancelled for want of an organizer (or earlier): a cancelled Bijou keeps its owner.
    sqlx::query(
        "UPDATE bijoux b SET owner_id = c.owner_user_id FROM conversations c
         WHERE c.id = b.conversation_id AND b.owner_id = $1 AND c.owner_user_id IS NOT NULL AND b.cancelled_at IS NULL",
    )
    .bind(user_id)
    .execute(&mut *tx)
    .await?;
    // Its invitations still active stop working; the accounts made with them keep `invited_by`.
    sqlx::query("DELETE FROM invites WHERE created_by = $1 AND uses_left > 0").bind(user_id).execute(&mut *tx).await?;
    // The people it blocked: a private list, gone with the account.
    sqlx::query("DELETE FROM blocks WHERE blocker_id = $1").bind(user_id).execute(&mut *tx).await?;
    for table in ["devices", "member_quick_reactions", "member_settings", "ai_requests", "oauth_codes"] {
        sqlx::query(&format!("DELETE FROM {table} WHERE user_id = $1")).bind(user_id).execute(&mut *tx).await?;
    }
    // The direct conversations keep their member row: its private choices go back to their defaults too.
    sqlx::query("UPDATE members SET auto_save_photos = NULL WHERE user_id = $1").bind(user_id).execute(&mut *tx).await?;
    sqlx::query(
        "UPDATE users SET display_name = $2, password_hash = NULL, avatar_media_id = NULL, bubble_color = NULL,
                text_color = NULL, font = NULL, quick_reactions = NULL, show_others_styles = DEFAULT,
                auto_save_photos = DEFAULT,
                auto_save_videos = DEFAULT,
                server_admin = false,
                deleted_at = now()
         WHERE id = $1",
    )
    .bind(user_id)
    .bind(DELETED_NAME)
    .execute(&mut *tx)
    .await?;
    let unused: Vec<(String, String)> = sqlx::query_as(
        "DELETE FROM media md WHERE md.owner_id = $1
           AND NOT EXISTS (SELECT 1 FROM messages WHERE media_id = md.id)
           AND NOT EXISTS (SELECT 1 FROM conversations WHERE avatar_media_id = md.id)
           AND NOT EXISTS (SELECT 1 FROM users WHERE avatar_media_id = md.id)
           AND NOT EXISTS (SELECT 1 FROM bijoux WHERE banner_media_id = md.id)
           AND NOT EXISTS (SELECT 1 FROM server_appearance WHERE icon_media_id = md.id)
         RETURNING md.path, md.thumb_path",
    )
    .bind(user_id)
    .fetch_all(&mut *tx)
    .await?;
    let user = fetch_user_in(&mut tx, user_id).await?;
    crate::events::emit(&mut tx, None, crate::events::EventType::UserUpdated, &serde_json::json!({ "user": user })).await?;
    tx.commit().await?;

    if let Some(group) = moderation.filter(|group| groups.contains(group)) {
        match crate::moderation::has_moderator(&state.db, group).await {
            Ok(true) => {}
            Ok(false) => tracing::warn!(
                conversation_id = %group,
                "the deleted account was the last person in the moderation group: reports are posted there, unread \
                 (server moderation-group <name>)"
            ),
            Err(error) => tracing::warn!(%error, "could not check the moderation group"),
        }
    }
    crate::events::poke_everyone(state);
    if let Err(error) = crate::bijoux::discussion::notify_cancelled(state, user_id, &cancelled).await {
        tracing::warn!(%error, "bijou cancellations not notified");
    }
    for &id in &groups {
        crate::events::poke_conversation(state, id).await;
        if let Err(error) = crate::stats::recompute_king(state, id).await {
            tracing::warn!(%error, conversation_id = %id, "king recompute failed");
        }
    }
    // The rows are gone: a file left behind is only logged.
    for (path, thumb) in unused {
        for key in [path, thumb] {
            if let Err(error) = state.media.delete(&key).await {
                tracing::warn!(%error, key, "media file not deleted");
            }
        }
    }
    Ok(())
}

async fn fetch_user_in(conn: &mut sqlx::PgConnection, id: Uuid) -> AppResult<UserDto> {
    Ok(sqlx::query_as::<_, UserDto>(&format!("SELECT {USER_COLUMNS} FROM users WHERE id = $1"))
        .bind(id)
        .fetch_one(conn)
        .await?)
}
