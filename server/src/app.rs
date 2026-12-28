use std::sync::Arc;

use axum::{
    body::Body,
    extract::DefaultBodyLimit,
    http::{header::{CACHE_CONTROL, CONTENT_LENGTH, CONTENT_TYPE, X_CONTENT_TYPE_OPTIONS}, HeaderValue, Request, StatusCode},
    middleware::{self, Next},
    response::{IntoResponse, Response},
    Extension, Router,
};
use tower_governor::{governor::GovernorConfigBuilder, GovernorError, GovernorLayer};
use tower_http::trace::TraceLayer;
use utoipa::OpenApi;
use utoipa_axum::{router::OpenApiRouter, routes};

use crate::{
    ai,
    auth::routes as auth_routes,
    client_ip::{self, ProxyClientKeyExtractor},
    conversations,
    error::{AppError, ErrorCode},
    gifs,
    health, mcp,
    media::routes as media_routes,
    messages, oauth, openapi, public_groups,
    quick_reactions, settings, shared,
    state::AppState,
    stats, sync,
    tasks::CancellationToken,
    ws,
};

/// Every route of the API, described: `routes!` registers a handler at the path of its `#[utoipa::path]` and adds it to
/// the description (`openapi`), so no route is served undescribed. The second router holds the rate-limited ones, for
/// `build_router` to put its limiter on. Without `mcp_enabled`, the agents' routes are neither served nor described.
pub fn api_routes(mcp_enabled: bool) -> (OpenApiRouter<AppState>, OpenApiRouter<AppState>) {
    let mut limited = OpenApiRouter::new()
        .routes(routes!(auth_routes::register))
        .routes(routes!(auth_routes::login))
        .routes(routes!(auth_routes::web_register))
        .routes(routes!(auth_routes::web_login))
        .routes(routes!(auth_routes::setup))
        .routes(routes!(auth_routes::invite_info));
    if mcp_enabled {
        // The consent page checks a password, the registration writes a row: same budget as the sign-in.
        limited = limited
            .routes(routes!(oauth::authorize::show, oauth::authorize::submit))
            .routes(routes!(oauth::register::register));
    }

    let (schemas, paths, upload) = routes!(media_routes::upload);
    let upload = (schemas, paths, upload.layer(DefaultBodyLimit::max(media_routes::ROUTE_BODY_LIMIT)));
    let mut api = OpenApiRouter::with_openapi(openapi::ApiDoc::openapi())
        .routes(routes!(health::health))
        .routes(routes!(health::live))
        .routes(routes!(openapi::spec))
        .routes(routes!(openapi::page))
        .routes(routes!(auth_routes::logout))
        .routes(routes!(auth_routes::web_session))
        .routes(routes!(auth_routes::push_token, auth_routes::delete_push_token))
        .routes(routes!(auth_routes::web_push_key))
        .routes(routes!(auth_routes::list_devices))
        .routes(routes!(auth_routes::revoke_device))
        .routes(routes!(auth_routes::list_users))
        .routes(routes!(crate::invites::create, crate::invites::list))
        .routes(routes!(crate::invites::revoke))
        .routes(routes!(crate::commands::list))
        .routes(routes!(crate::commands::bijou_draft))
        .routes(routes!(crate::commands::remind::schedule))
        .routes(routes!(crate::commands::remind::mine))
        .routes(routes!(crate::commands::remind::cancel))
        .routes(routes!(auth_routes::get_me, auth_routes::update_me, auth_routes::delete_me))
        .routes(routes!(crate::moderation::accept_terms))
        .routes(routes!(crate::moderation::block, crate::moderation::unblock))
        .routes(routes!(stats::my_stats_route))
        .routes(upload)
        .routes(routes!(media_routes::get_full))
        .routes(routes!(media_routes::get_thumb))
        .routes(routes!(gifs::routes::trending))
        .routes(routes!(gifs::routes::search))
        .routes(routes!(crate::search::search))
        .routes(routes!(ai::ask::ask))
        .routes(routes!(gifs::routes::preview))
        .routes(routes!(sync::sync))
        .routes(routes!(ws::ws_handler))
        .routes(routes!(conversations::create))
        .routes(routes!(public_groups::list))
        .routes(routes!(public_groups::mark_seen))
        .routes(routes!(conversations::update))
        .routes(routes!(conversations::join))
        .routes(routes!(conversations::add_member_route))
        .routes(routes!(conversations::remove_member, conversations::set_member_role))
        .routes(routes!(conversations::transfer_owner))
        .routes(routes!(conversations::mute))
        .routes(routes!(crate::nicknames::set))
        .routes(routes!(settings::set_for_conversation))
        .routes(routes!(shared::list))
        .routes(routes!(crate::bijoux::routes::of_conversation))
        .routes(routes!(quick_reactions::set_for_conversation))
        .routes(routes!(settings::update_for_conversation))
        .routes(routes!(stats::leaderboard_route))
        .routes(routes!(quick_reactions::list, quick_reactions::set_global))
        .routes(routes!(settings::get, settings::update))
        .routes(routes!(messages::send, messages::history))
        .routes(routes!(messages::mark_read))
        .routes(routes!(messages::mark_unread))
        .routes(routes!(ai::summary::summarize))
        .routes(routes!(ai::memory::routes::get_memory))
        .routes(routes!(messages::edit, messages::delete))
        .routes(routes!(messages::set_reaction, messages::unset_reaction))
        .routes(routes!(crate::moderation::report))
        .routes(routes!(crate::commands::translate::private))
        .routes(routes!(crate::commands::translate::languages))
        .routes(routes!(crate::polls::vote))
        .routes(routes!(crate::polls::add_option))
        .routes(routes!(crate::polls::close))
        .routes(routes!(crate::bijoux::routes::create, crate::bijoux::routes::list))
        .routes(routes!(crate::bijoux::suggestions::list))
        .routes(routes!(crate::bijoux::suggestions::dismiss))
        .routes(routes!(crate::bijoux::routes::get, crate::bijoux::routes::update))
        .routes(routes!(crate::bijoux::routes::cancel))
        .routes(routes!(crate::bijoux::routes::share))
        .routes(routes!(crate::bijoux::routes::respond))
        .routes(routes!(crate::bijoux::routes::invite))
        .routes(routes!(crate::bijoux::routes::uninvite))
        .routes(routes!(crate::bijoux::feed::get_feed))
        .routes(routes!(crate::bijoux::feed::reset_feed))
        .routes(routes!(crate::bijoux::feed::mark_offered))
        // Subscribed from a calendar app: no sign-in, the token in the address is the key.
        .routes(routes!(crate::bijoux::feed::serve))
        // Read by Apple (its CDN) to open a Bijou's link in the iPhone and Mac app.
        .routes(routes!(crate::app_links::apple_app_site_association))
        // Called back by the push relay while this server registers with it (#13).
        .routes(routes!(crate::push::relay::challenge))
        // The operator's pages (`legal.rs`): served before the web site, which no longer holds them.
        .routes(routes!(crate::legal::privacy))
        .routes(routes!(crate::legal::support))
        .routes(routes!(crate::legal::terms))
        .routes(routes!(crate::legal::logo))
        // The server's badge in the apps (multi-server): public reads, the administrator's changes.
        .routes(routes!(crate::server_info::get_info, crate::server_info::update_info))
        .routes(routes!(crate::server_info::get_icon, crate::server_info::set_icon, crate::server_info::delete_icon))
        .routes(routes!(ai::settings::get_ai, ai::settings::set_ai, ai::settings::reset_ai))
        .routes(routes!(ai::settings::test_ai));
    if mcp_enabled {
        // AI agents (docs/superpowers/specs/2026-10-14-mcp-agents-design.md).
        let (schemas, paths, mcp_route) = routes!(mcp::handle);
        api = api
            .routes(routes!(oauth::metadata::protected_resource))
            .routes(routes!(oauth::metadata::protected_resource_mcp))
            .routes(routes!(oauth::metadata::authorization_server))
            .routes(routes!(oauth::token::token))
            .routes((schemas, paths, mcp_route.layer(DefaultBodyLimit::max(mcp::MAX_BODY_BYTES))));
    }
    (api, limited)
}

/// `stop` ends the background job the router starts (the rate limiter's eviction), see `jobs.rs`.
pub fn build_router(state: AppState, stop: &CancellationToken) -> Router {
    let governor_conf = Arc::new(
        GovernorConfigBuilder::default()
            // Behind the alwaysdata proxy every peer is 127.0.0.1, and the proxy appends the real
            // client to X-Forwarded-For: key on its last entry, trusted only from a loopback peer.
            .key_extractor(ProxyClientKeyExtractor)
            // Despite its name, per_second(n) = one token replenished every n seconds.
            .per_second(state.config.auth_rate_refill_secs)
            .burst_size(state.config.auth_rate_burst)
            .error_handler(|err| match err {
                GovernorError::TooManyRequests { .. } => {
                    AppError::new(ErrorCode::RateLimited, "too many requests, retry later").into_response()
                }
                other => AppError::internal(other).into_response(),
            })
            .finish()
            .expect("governor config"),
    );
    let limiter = governor_conf.limiter().clone();
    crate::jobs::spawn_rate_limiter_eviction(stop.clone(), move || limiter.retain_recent());

    let (api, limited) = api_routes(state.config.mcp_enabled);
    let limited = limited
        .layer(GovernorLayer { config: governor_conf })
        .layer(middleware::from_fn(log_rate_limited))
        .layer(middleware::from_fn(oauth::page::html_rate_limited));
    let (mut router, description) = api.merge(limited).split_for_parts();
    if let Some(dir) = state.config.web_dir.clone() {
        router = router.merge(crate::web::fallback(dir));
    }
    router
        .layer(Extension(openapi::ApiDocs::new(&state.config.public_url, openapi::finish(description))))
        .layer(middleware::from_fn(json_errors))
        // Outside json_errors, so it also sees the errors rewritten to JSON.
        .layer(middleware::from_fn(no_store_json))
        .layer(middleware::from_fn(nosniff))
        .layer(TraceLayer::new_for_http())
        .with_state(state)
}

/// Axum's built-in rejections (bad JSON, unknown route, wrong method...) are plain text.
/// Rewrite any non-JSON 4xx into the standard `{ error: { code, message } }` body. HTML is a page made
/// for a person (the agents' consent page): left alone.
async fn json_errors(req: Request<Body>, next: Next) -> Response {
    let resp = next.run(req).await;
    let kept = resp
        .headers()
        .get(CONTENT_TYPE)
        .and_then(|v| v.to_str().ok())
        .is_some_and(|v| v.starts_with("application/json") || v.starts_with("text/html"));
    if kept {
        return resp;
    }
    let code = match resp.status() {
        StatusCode::NOT_FOUND => ErrorCode::NotFound,
        StatusCode::PAYLOAD_TOO_LARGE => ErrorCode::MediaTooLarge,
        StatusCode::BAD_REQUEST
        | StatusCode::METHOD_NOT_ALLOWED
        | StatusCode::UNSUPPORTED_MEDIA_TYPE
        | StatusCode::UNPROCESSABLE_ENTITY => ErrorCode::BadRequest,
        _ => return resp,
    };
    let (parts, body) = resp.into_parts();
    let bytes = axum::body::to_bytes(body, 64 * 1024).await.unwrap_or_default();
    let message: String = String::from_utf8_lossy(&bytes).chars().take(200).collect();
    let body = serde_json::json!({ "error": { "code": code, "message": message } });
    let mut out = (parts.status, axum::Json(body)).into_response();
    // Keep other headers such as Allow on 405.
    for (k, v) in parts.headers.iter() {
        if k != CONTENT_TYPE && k != CONTENT_LENGTH {
            out.headers_mut().append(k.clone(), v.clone());
        }
    }
    out
}

/// Wraps the rate limiter of the auth routes: a 429 logs its limiter key at info, so the live check
/// (deploy/verify.sh) can prove the key is the real client and not the proxy's loopback address.
async fn log_rate_limited(req: Request<Body>, next: Next) -> Response {
    let key = client_ip::rate_limit_key(&req);
    let resp = next.run(req).await;
    if resp.status() == StatusCode::TOO_MANY_REQUESTS {
        tracing::info!("{}", client_ip::rate_limited_log_line(key));
    }
    resp
}

/// JSON API responses are never cached, by the proxy or by the client. Media responses keep
/// the long `immutable` header set by the media routes.
async fn no_store_json(req: Request<Body>, next: Next) -> Response {
    let mut resp = next.run(req).await;
    let is_json = resp
        .headers()
        .get(CONTENT_TYPE)
        .and_then(|v| v.to_str().ok())
        .is_some_and(|v| v.starts_with("application/json"));
    if is_json && !resp.headers().contains_key(CACHE_CONTROL) {
        resp.headers_mut().insert(CACHE_CONTROL, HeaderValue::from_static("no-store"));
    }
    resp
}

/// Every response is read as its `Content-Type` says, never sniffed (#312): JSON, the calendar feed,
/// the agents' page. Media and the site already set it; kept as is.
async fn nosniff(req: Request<Body>, next: Next) -> Response {
    let mut resp = next.run(req).await;
    resp.headers_mut().entry(X_CONTENT_TYPE_OPTIONS).or_insert(HeaderValue::from_static("nosniff"));
    resp
}

/// Posts this version's release notes in the chosen group, once (a restart finds the message).
pub fn spawn_release_announcement(state: AppState) {
    tokio::spawn(async move {
        match crate::release_notes::announce(&state).await {
            Ok(true) => tracing::info!("release notes posted"),
            Ok(false) => {}
            Err(e) => tracing::error!(error = %e, "release notes not posted"),
        }
    });
}
