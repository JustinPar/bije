//! Links of the site that open in the apps instead of the browser. Apple's side is served here (its file has no
//! extension, so the web fallback would not serve it as JSON); Android's is a file of the site
//! (`web/public/.well-known/assetlinks.json`).

use axum::Json;
use serde_json::{json, Value};

/// The iPhone and Mac app (one bundle identifier for both), prefixed with the team that signs it.
pub const APPLE_APP_ID: &str = "L4P667F5UD.com.riento.bije";

/// `GET /.well-known/apple-app-site-association`: a Bijou's page, `/b/<id>`, the link of the Agenda Bije events,
/// opens in the app. Only a path shaped like a UUID (each `?` is one character): the list `/b` and any other path
/// stay on the site.
#[utoipa::path(
    get,
    path = "/.well-known/apple-app-site-association",
    operation_id = "appleAppSiteAssociation",
    tag = "App links",
    summary = r#"Apple universal links"#,
    description = r#"Read by Apple: a Bijou's link (`/b/<id>`) opens in the iPhone and Mac app."#,
    responses(
        (status = 200, description = r#"The association file."#, body = Object),
    ),
    security(()),
)]
pub async fn apple_app_site_association() -> Json<Value> {
    Json(json!({
        "applinks": {
            "details": [{
                "appIDs": [APPLE_APP_ID],
                "components": [{ "/": "/b/????????-????-????-????-????????????", "comment": "A Bijou's page" }],
            }],
        },
    }))
}
