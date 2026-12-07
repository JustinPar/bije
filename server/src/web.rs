//! The web app's files (spec 2026-10-06-web-client-design.md, section 4.3): a fallback behind every
//! API route. A path with an extension is a file (404 if missing: never `index.html` in place of a
//! script); any other path is the app's `index.html`, for a browser navigation only (`Accept:
//! text/html`), so that the apps keep their JSON 404 on an unknown route.

use std::path::PathBuf;

use axum::{
    body::Body,
    http::{
        header::{
            ACCEPT, CACHE_CONTROL, CONTENT_SECURITY_POLICY as CSP, REFERRER_POLICY, STRICT_TRANSPORT_SECURITY,
            X_CONTENT_TYPE_OPTIONS,
        },
        HeaderName, HeaderValue, Request,
    },
    response::{IntoResponse, Response},
    Router,
};
use tower::ServiceExt;
use tower_http::services::{ServeDir, ServeFile};

use crate::{error::AppError, state::AppState};

/// Scripts and styles from the site only; images from the site (media) or from the page itself
/// (`blob:` previews of a photo about to be sent); sounds from the site (voice messages) or `blob:`
/// (a voice recording listened to before sending); no plugins.
pub const CONTENT_SECURITY_POLICY: &str = "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; \
     img-src 'self' blob: data:; media-src 'self' blob:; connect-src 'self'; object-src 'none'; frame-ancestors 'none'; base-uri 'none'; \
     form-action 'self'";

/// Every response of the site (#312). No referrer: the app needs none, and its outside links are already
/// `noreferrer`. The microphone for voice messages; no camera, no location. HSTS: the alwaysdata proxy
/// forces HTTPS but does not send it (checked 2026-10-23); a browser ignores it over plain `http` (local).
pub const SECURITY_HEADERS: [(HeaderName, &str); 5] = [
    (CSP, CONTENT_SECURITY_POLICY),
    (REFERRER_POLICY, "no-referrer"),
    (X_CONTENT_TYPE_OPTIONS, "nosniff"),
    (HeaderName::from_static("permissions-policy"), "microphone=(self), camera=(), geolocation=()"),
    (STRICT_TRANSPORT_SECURITY, "max-age=31536000"),
];

pub fn fallback(dir: PathBuf) -> Router<AppState> {
    Router::new().fallback(move |req: Request<Body>| serve(dir.clone(), req))
}

async fn serve(dir: PathBuf, req: Request<Body>) -> Response {
    let path = req.uri().path().to_string();
    let is_file = path.rsplit('/').next().is_some_and(|last| last.contains('.'));
    let navigation = req
        .headers()
        .get(ACCEPT)
        .and_then(|v| v.to_str().ok())
        .is_some_and(|v| v.contains("text/html"));
    let mut resp = if is_file {
        ServeDir::new(&dir).oneshot(req).await.into_response()
    } else if navigation {
        ServeFile::new(dir.join("index.html")).oneshot(req).await.into_response()
    } else {
        return AppError::not_found("no route").into_response();
    };
    // A 304 (revalidation on reload) or a 206 (range) passes through; only real errors become 404.
    if resp.status().is_client_error() || resp.status().is_server_error() {
        return AppError::not_found("no such file").into_response();
    }
    let cache = if path.starts_with("/assets/") { "public, max-age=31536000, immutable" } else { "no-cache" };
    let headers = resp.headers_mut();
    headers.insert(CACHE_CONTROL, HeaderValue::from_static(cache));
    for (name, value) in SECURITY_HEADERS {
        headers.insert(name, HeaderValue::from_static(value));
    }
    resp
}
