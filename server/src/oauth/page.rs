//! The pages a person sees while connecting an agent: the consent page of `/oauth/authorize` and its
//! errors. Plain server-rendered HTML in French, no script; every value that comes from the request or
//! from the client is escaped.

use axum::{
    body::Body,
    http::{
        header::{CACHE_CONTROL, CONTENT_SECURITY_POLICY, CONTENT_TYPE, REFERRER_POLICY, X_FRAME_OPTIONS},
        HeaderValue, Request, StatusCode,
    },
    middleware::Next,
    response::{IntoResponse, Response},
};
use reqwest::Url;

use super::clients::ClientInfo;

/// No script, no frame (a framed consent page could be clickjacked), no `form-action`: browsers apply it
/// to the redirect that follows the form, which goes to the agent (`https://claude.ai/…`, `cursor://…`).
const CSP: &str = "default-src 'none'; style-src 'unsafe-inline'; img-src 'self'; frame-ancestors 'none'; base-uri 'none'";

pub fn escape_html(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    for c in text.chars() {
        match c {
            '&' => out.push_str("&amp;"),
            '<' => out.push_str("&lt;"),
            '>' => out.push_str("&gt;"),
            '"' => out.push_str("&quot;"),
            '\'' => out.push_str("&#39;"),
            c => out.push(c),
        }
    }
    out
}

/// An HTML response with the page's security headers.
pub fn html(status: StatusCode, body: String) -> Response {
    let mut resp = (status, body).into_response();
    let headers = resp.headers_mut();
    headers.insert(CONTENT_TYPE, HeaderValue::from_static("text/html; charset=utf-8"));
    headers.insert(CACHE_CONTROL, HeaderValue::from_static("no-store"));
    headers.insert(X_FRAME_OPTIONS, HeaderValue::from_static("DENY"));
    headers.insert(REFERRER_POLICY, HeaderValue::from_static("no-referrer"));
    headers.insert(CONTENT_SECURITY_POLICY, HeaderValue::from_static(CSP));
    resp
}

fn layout(title: &str, content: &str) -> String {
    format!(
        r#"<!doctype html>
<html lang="fr">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<meta name="color-scheme" content="light dark">
<meta name="referrer" content="no-referrer">
<title>Bije · {title}</title>
<style>
  :root {{ --text: #1d1d1f; --muted: #6e6e73; --bg: #ffffff; --card: #f5f5f7; --accent: #5d71f8; --warn: #b3261e; --line: #d2d2d7; }}
  @media (prefers-color-scheme: dark) {{ :root {{ --text: #f5f5f7; --muted: #a1a1a6; --bg: #121212; --card: #1e1e20; --accent: #8a99ff; --warn: #ff8a80; --line: #3a3a3c; }} }}
  * {{ box-sizing: border-box; }}
  body {{ margin: 0; background: var(--bg); color: var(--text); font: 16px/1.5 -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif; }}
  main {{ max-width: 480px; margin: 0 auto; padding: 32px 16px 48px; }}
  h1 {{ font-size: 1.4rem; margin: 8px 0 16px; }}
  .logo {{ width: 48px; height: 48px; background: url(/bije-logo.svg) left center / contain no-repeat; }}
  .card {{ background: var(--card); border-radius: 12px; padding: 12px 16px; margin: 16px 0; }}
  .muted {{ color: var(--muted); font-size: 0.9rem; }}
  .warn {{ color: var(--warn); }}
  .error {{ color: var(--warn); font-weight: 600; }}
  label {{ display: block; margin: 12px 0 4px; font-weight: 600; }}
  input[type=text], input[type=password] {{ width: 100%; padding: 10px 12px; font: inherit; color: inherit; background: var(--bg); border: 1px solid var(--line); border-radius: 8px; }}
  .scope {{ display: flex; gap: 10px; align-items: flex-start; margin: 10px 0; }}
  .scope label {{ margin: 0; font-weight: 600; }}
  .scope p {{ margin: 2px 0 0; }}
  .actions {{ display: flex; gap: 12px; margin-top: 20px; }}
  button {{ flex: 1; padding: 12px; font: inherit; font-weight: 600; border-radius: 10px; border: 1px solid var(--line); background: var(--card); color: var(--text); cursor: pointer; }}
  button.primary {{ background: var(--accent); border-color: var(--accent); color: #fff; }}
  code {{ word-break: break-all; }}
</style>
</head>
<body>
<main>
<div class="logo" aria-hidden="true"></div>
{content}
</main>
</body>
</html>
"#
    )
}

/// A page that stops the flow: nothing is sent back to the agent (its redirect_uri is not trusted, or the
/// request is broken).
pub fn error_page(status: StatusCode, message: &str) -> Response {
    let content = format!(
        "<h1>Connexion impossible</h1>\n<p>{}</p>\n<p class=\"muted\">Retourne dans ton agent et recommence la connexion. \
         Si le problème continue, l'agent n'est peut-être pas compatible avec Bije.</p>",
        escape_html(message)
    );
    html(status, layout("Connexion impossible", &content))
}

/// Where the code goes after consent, said plainly: a site, a program on this computer, or an app.
fn destination(redirect_uri: &Url) -> String {
    let host = redirect_uri.host_str().unwrap_or_default();
    match redirect_uri.scheme() {
        "https" => format!("le site <strong>{}</strong>", escape_html(host)),
        "http" => "<strong>un programme sur ton ordinateur</strong> (localhost)".to_string(),
        scheme if host.is_empty() => format!("l'application installée <strong>{}</strong>", escape_html(scheme)),
        scheme => format!(
            "l'application installée <strong>{}</strong> (adresse <strong>{}</strong>)",
            escape_html(scheme),
            escape_html(host)
        ),
    }
}

pub struct Consent<'a> {
    pub client: &'a ClientInfo,
    pub redirect_uri: &'a Url,
    /// The agent asked for `bije.write`: the page offers it, ticked.
    pub ask_write: bool,
    /// The OAuth parameters, posted back unchanged with the decision.
    pub hidden: &'a [(&'static str, String)],
    pub display_name: &'a str,
    pub error: Option<&'a str>,
}

pub fn consent_page(status: StatusCode, consent: &Consent) -> Response {
    let client = escape_html(&consent.client.name);
    let origin = match &consent.client.verified_host {
        Some(host) => format!("<p class=\"muted\">Déclaré par <strong>{}</strong>.</p>", escape_html(host)),
        None => "<p class=\"muted warn\">Application non vérifiée : son nom est celui qu'elle s'est donné. \
                 Continue seulement si tu viens toi-même de la connecter.</p>"
            .to_string(),
    };
    let error = consent.error.map(|e| format!("<p class=\"error\" role=\"alert\">{}</p>", escape_html(e))).unwrap_or_default();
    let hidden: String = consent
        .hidden
        .iter()
        .map(|(name, value)| format!("<input type=\"hidden\" name=\"{name}\" value=\"{}\">\n", escape_html(value)))
        .collect();
    let write = if consent.ask_write {
        "<div class=\"scope\"><input type=\"checkbox\" id=\"write\" name=\"write\" value=\"on\" checked>\
         <div><label for=\"write\">Écrire en ton nom</label>\
         <p class=\"muted\">Envoyer des messages, réagir et marquer comme lu. Ses messages paraissent sous ton nom, \
         avec la mention « via l'IA de … », et sont limités (3 par heure dans une conversation, 20 par jour). \
         Décoche pour un accès en lecture seule.</p></div></div>"
    } else {
        ""
    };
    // The form opens before the card: a browser only submits the « Écrire en ton nom » box from inside it.
    let content = format!(
        r#"<h1>Connecter un agent IA à Bije</h1>
<p><strong>{client}</strong> demande l'accès à ton compte.</p>
{origin}
<form method="post" action="/oauth/authorize">
<div class="card">
<div class="scope"><input type="checkbox" checked disabled aria-label="Lecture, toujours accordée">
<div><strong>Lire tes conversations</strong>
<p class="muted">Tes conversations et leurs messages, y compris ceux des autres membres (sauf les conversations qui bloquent les agents IA externes), tes non-lus et la recherche.
Ce que l'agent lit part chez son fournisseur (Anthropic, OpenAI…) et relève alors de ses règles, non de celles de Bije.</p></div></div>
{write}
</div>
<p class="muted">Ensuite, tu seras renvoyé vers {destination}. Tu pourras couper cet accès à tout moment :
Réglages → Appareils connectés.</p>
{error}
{hidden}<label for="display_name">Ton nom dans Bije</label>
<input type="text" id="display_name" name="display_name" value="{name}" autocomplete="username" required>
<label for="password">Mot de passe</label>
<input type="password" id="password" name="password" autocomplete="current-password" required>
<div class="actions">
<button type="submit" name="decision" value="deny" formnovalidate>Refuser</button>
<button type="submit" name="decision" value="allow" class="primary">Autoriser</button>
</div>
</form>"#,
        destination = destination(consent.redirect_uri),
        name = escape_html(consent.display_name),
    );
    html(status, layout("Connecter un agent", &content))
}

/// The auth rate limiter answers 429 in JSON; on the consent page a person reads it, so make it a page.
pub async fn html_rate_limited(req: Request<Body>, next: Next) -> Response {
    let is_page = req.uri().path() == "/oauth/authorize";
    let resp = next.run(req).await;
    if is_page && resp.status() == StatusCode::TOO_MANY_REQUESTS {
        return error_page(StatusCode::TOO_MANY_REQUESTS, "Trop de tentatives depuis ta connexion. Attends une minute, puis recommence.");
    }
    resp
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn escapes() {
        assert_eq!(escape_html(r#"<script>alert("x")</script> & 'y'"#), "&lt;script&gt;alert(&quot;x&quot;)&lt;/script&gt; &amp; &#39;y&#39;");
    }

    #[test]
    fn destinations() {
        let d = |s: &str| destination(&Url::parse(s).unwrap());
        assert!(d("https://claude.ai/cb").contains("claude.ai"));
        assert!(d("http://127.0.0.1:3000/cb").contains("ton ordinateur"));
        assert!(d("cursor://anysphere/cb").contains("cursor"));
        // The host a private-use scheme names is shown too, not only the scheme.
        assert!(d("cursor://anysphere/cb").contains("anysphere"));
        assert!(!d("com.example.app:/cb").contains("adresse"));
    }
}
