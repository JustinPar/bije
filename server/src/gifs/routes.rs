//! `GET /gifs/trending`, `GET /gifs/search`, `GET /gifs/preview/{id}` (#13). Authenticated like every route.

use axum::{
    extract::{Path, Query, State},
    http::{header, HeaderValue},
    response::{IntoResponse, Response},
    Json,
};
use serde::Deserialize;
use uuid::Uuid;

use super::{valid_id, GifError, GifPage, MAX_PAGE, MAX_QUERY_CHARS};
use crate::{
    auth::extractor::AuthUser,
    error::{AppError, AppResult, ErrorCode},
    state::AppState,
};

#[derive(Deserialize, utoipa::IntoParams)]
#[into_params(parameter_in = Query)]
pub struct GifParams {
    /// The search, 1 to 100 characters (`GET /gifs/search` only, where it is required).
    pub q: Option<String>,
    /// A page of 24, 1 to 20 (1 by default).
    #[param(value_type = Option<u32>, minimum = 1, maximum = 20)]
    pub page: Option<String>,
}

/// 503 `gifs_unavailable`: no key, or the provider failed (the apps show « Recherche de GIF indisponible pour le
/// moment »).
pub fn unavailable() -> AppError {
    AppError::new(ErrorCode::GifsUnavailable, "GIF search is unavailable")
}

/// Logs the provider error (it holds no search text, id or key) and answers 503.
pub fn provider_error(e: GifError) -> AppError {
    tracing::warn!(error = %e, "gif provider failed");
    unavailable()
}

/// `page`: 1 to `MAX_PAGE`, 1 when absent or empty.
fn parse_page(raw: Option<&str>) -> AppResult<u32> {
    match raw.map(str::trim) {
        None | Some("") => Ok(1),
        Some(s) => s
            .parse::<u32>()
            .ok()
            .filter(|n| (1..=MAX_PAGE).contains(n))
            .ok_or_else(|| AppError::bad_request("page must be 1 to 20")),
    }
}

/// `q`, trimmed: 1 to `MAX_QUERY_CHARS` characters.
fn parse_query(raw: Option<&str>) -> AppResult<String> {
    let q = raw.unwrap_or_default().trim();
    let n = q.chars().count();
    if n == 0 || n > MAX_QUERY_CHARS {
        return Err(AppError::bad_request("q must be 1 to 100 characters"));
    }
    Ok(q.to_string())
}

/// The key is set and `user` has searches left this minute.
fn may_search(state: &AppState, user: Uuid) -> AppResult<()> {
    if !state.gifs.enabled() {
        return Err(unavailable());
    }
    if !state.gifs.allow_search(user) {
        return Err(AppError::new(ErrorCode::RateLimited, "too many GIF searches, retry later"));
    }
    Ok(())
}

#[utoipa::path(
    get,
    path = "/gifs/trending",
    operation_id = "trendingGifs",
    tag = "GIFs",
    summary = r#"Trending GIFs"#,
    description = r#"The server asks Klipy on my behalf: Klipy sees neither the user, the device, nor the IP address. 60 calls a minute per person over both search routes."#,
    params(GifParams),
    responses(
        (status = 200, description = r#"A page."#, body = crate::gifs::GifPage),
        (status = 400, description = r#"`bad_request`: `page` out of range."#, body = crate::error::ErrorBody),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 429, description = r#"`rate_limited`."#, body = crate::error::ErrorBody),
        (status = 503, description = r#"`gifs_unavailable`."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn trending(State(state): State<AppState>, auth: AuthUser, Query(params): Query<GifParams>) -> AppResult<Json<GifPage>> {
    let page = parse_page(params.page.as_deref())?;
    may_search(&state, auth.user_id)?;
    Ok(Json(state.gifs.trending(page).await.map_err(provider_error)?))
}

#[utoipa::path(
    get,
    path = "/gifs/search",
    operation_id = "searchGifs",
    tag = "GIFs",
    summary = r#"Search GIFs"#,
    description = r#"The server asks Klipy on my behalf: Klipy sees neither the user, the device, nor the IP address. 60 calls a minute per person over both search routes."#,
    params(GifParams),
    responses(
        (status = 200, description = r#"A page (`{"items":[],"has_next":false}`: nothing found)."#, body = crate::gifs::GifPage),
        (status = 400, description = r#"`bad_request`: `q` or `page` out of range."#, body = crate::error::ErrorBody),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 429, description = r#"`rate_limited`."#, body = crate::error::ErrorBody),
        (status = 503, description = r#"`gifs_unavailable`."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn search(State(state): State<AppState>, auth: AuthUser, Query(params): Query<GifParams>) -> AppResult<Json<GifPage>> {
    let query = parse_query(params.q.as_deref())?;
    let page = parse_page(params.page.as_deref())?;
    may_search(&state, auth.user_id)?;
    Ok(Json(state.gifs.search(&query, page).await.map_err(provider_error)?))
}

/// The animated preview of a GIF the server listed recently; any other id is 404.
#[utoipa::path(
    get,
    path = "/gifs/preview/{id}",
    operation_id = "previewGif",
    tag = "GIFs",
    summary = r#"A GIF's animated preview"#,
    description = r#"Animated WebP (2 MB at most), for an `id` of a page still cached."#,
    params(
        ("id", description = r#"The `id` of a GIF from a recent page."#),
    ),
    responses(
        (status = 200, description = r#"The preview."#, body = crate::openapi::schemas::Binary, content_type = "image/webp"),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 404, description = r#"`not_found`: search again."#, body = crate::error::ErrorBody),
        (status = 503, description = r#"`gifs_unavailable`."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn preview(State(state): State<AppState>, _auth: AuthUser, Path(id): Path<String>) -> AppResult<Response> {
    if !state.gifs.enabled() {
        return Err(unavailable());
    }
    if !valid_id(&id) {
        return Err(AppError::not_found("GIF not found"));
    }
    let bytes = state.gifs.preview(&id).await.map_err(provider_error)?.ok_or_else(|| AppError::not_found("GIF not found"))?;
    let headers = [
        (header::CONTENT_TYPE, HeaderValue::from_static("image/webp")),
        (header::CACHE_CONTROL, HeaderValue::from_static("private, max-age=3600")),
        (header::X_CONTENT_TYPE_OPTIONS, HeaderValue::from_static("nosniff")),
        (header::CONTENT_SECURITY_POLICY, HeaderValue::from_static("sandbox")),
    ];
    Ok((headers, bytes).into_response())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn pages() {
        assert_eq!(parse_page(None).unwrap(), 1);
        assert_eq!(parse_page(Some("")).unwrap(), 1);
        assert_eq!(parse_page(Some("20")).unwrap(), 20);
        for bad in ["0", "21", "-1", "deux", "1.5"] {
            assert!(parse_page(Some(bad)).is_err(), "{bad}");
        }
    }

    #[test]
    fn queries() {
        assert_eq!(parse_query(Some("  Chat qui danse ")).unwrap(), "Chat qui danse");
        assert_eq!(parse_query(Some(&"é".repeat(100))).unwrap().chars().count(), 100);
        assert!(parse_query(Some(&"é".repeat(101))).is_err());
        for bad in [None, Some(""), Some("   ")] {
            assert!(parse_query(bad).is_err());
        }
    }
}
