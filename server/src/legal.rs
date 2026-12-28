//! The operator's pages: privacy policy, help, terms of use (`docs/superpowers/specs/2026-12-26-app-store-prep-design.md`,
//! section 2). Each server names its own operator (`OPERATOR_NAME`, `OPERATOR_CONTACT`), so the pages are templates
//! (`server/legal/`), built into the binary: a server serves them with or without the web site (`WEB_DIR`), and
//! never a template another version left on disk.
//!
//! Template syntax: `{{operator_name}}`, `{{operator_contact}}` (a link), `{{server_url}}` (`PUBLIC_URL`);
//! `{{ai_service}}`, the outside AI service in use; `{{#name}}…{{/name}}`, `{{#contact}}…{{/contact}}` and
//! `{{#ai_service}}…{{/ai_service}}` are kept only with the variable set, `{{^contact}}…{{/contact}}` and
//! `{{^ai_service}}…{{/ai_service}}` only without it.

use axum::{
    extract::State,
    http::{
        header::{CACHE_CONTROL, CONTENT_TYPE},
        HeaderValue,
    },
    response::{IntoResponse, Response},
};

use crate::{config::Config, state::AppState};

pub const PRIVACY: &str = include_str!("../legal/confidentialite.html");
pub const SUPPORT: &str = include_str!("../legal/support.html");
pub const TERMS: &str = include_str!("../legal/conditions.html");
/// The logo the pages show, from the binary like them: a server without the web site (`WEB_DIR`) serves it too.
pub const LOGO: &[u8] = include_bytes!("../../docs/brand/bije-logo.svg");

/// Without `OPERATOR_NAME`.
pub const DEFAULT_OPERATOR_NAME: &str = "l'exploitant de ce serveur";

/// Who runs this server, as the pages show it.
#[derive(Clone, Debug, Default)]
pub struct Operator<'a> {
    pub name: Option<&'a str>,
    pub contact: Option<&'a str>,
    pub server_url: &'a str,
    /// The company that reads what the AI is asked; None: a self-hosted model, or no AI.
    pub ai_service: Option<&'a str>,
}

impl<'a> Operator<'a> {
    pub fn new(config: &'a Config, ai_service: Option<&'a str>) -> Self {
        Self {
            name: config.operator_name.as_deref(),
            contact: config.operator_contact.as_deref(),
            server_url: config.public_url.trim_end_matches('/'),
            ai_service,
        }
    }
}

/// For text and double-quoted attribute values (the only kind the pages use).
pub fn escape_html(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    for c in text.chars() {
        match c {
            '&' => out.push_str("&amp;"),
            '<' => out.push_str("&lt;"),
            '>' => out.push_str("&gt;"),
            '"' => out.push_str("&quot;"),
            c => out.push(c),
        }
    }
    out
}

/// The contact as HTML: an e-mail address becomes a `mailto:` link, an `http(s)://` address a link, anything else
/// plain text.
pub fn contact_html(contact: &str) -> String {
    let contact = contact.trim();
    let lower = contact.to_ascii_lowercase();
    let (href, text) = if lower.starts_with("https://") || lower.starts_with("http://") {
        (contact.to_string(), contact)
    } else if lower.starts_with("mailto:") {
        (contact.to_string(), &contact["mailto:".len()..])
    } else if contact.contains('@') && !contact.contains(char::is_whitespace) && !contact.contains(':') {
        (format!("mailto:{contact}"), contact)
    } else {
        return escape_html(contact);
    };
    format!("<a href=\"{}\">{}</a>", escape_html(&href), escape_html(text))
}

/// Keeps or drops each `{{<open>…{{/<name>}}` block (not nested), without its markers.
fn sections(template: &str, open: &str, close: &str, keep: bool) -> String {
    let mut out = String::with_capacity(template.len());
    let mut rest = template;
    while let Some(start) = rest.find(open) {
        out.push_str(&rest[..start]);
        let inner = &rest[start + open.len()..];
        let Some(end) = inner.find(close) else {
            // An unclosed block: left as written, a test catches it.
            out.push_str(&rest[start..]);
            return out;
        };
        if keep {
            out.push_str(&inner[..end]);
        }
        rest = &inner[end + close.len()..];
    }
    out.push_str(rest);
    out
}

/// The page for this operator. The values are escaped for HTML; the templates are trusted.
pub fn render(template: &str, operator: &Operator) -> String {
    let name = operator.name.map(str::trim).filter(|s| !s.is_empty());
    let contact = operator.contact.map(str::trim).filter(|s| !s.is_empty());
    let page = sections(template, "{{#name}}", "{{/name}}", name.is_some());
    let page = sections(&page, "{{#contact}}", "{{/contact}}", contact.is_some());
    let page = sections(&page, "{{^contact}}", "{{/contact}}", contact.is_none());
    let page = sections(&page, "{{#ai_service}}", "{{/ai_service}}", operator.ai_service.is_some());
    let page = sections(&page, "{{^ai_service}}", "{{/ai_service}}", operator.ai_service.is_none());
    let values = [
        ("{{ai_service}}", operator.ai_service.map(escape_html).unwrap_or_default()),
        ("{{operator_name}}", escape_html(name.unwrap_or(DEFAULT_OPERATOR_NAME))),
        ("{{operator_contact}}", contact.map(contact_html).unwrap_or_default()),
        ("{{server_url}}", escape_html(operator.server_url)),
    ];
    substitute(&page, &values)
}

/// Replaces each variable in one pass over the template: a value is never read again, so one holding `{{…}}`
/// stays as written.
fn substitute(template: &str, values: &[(&str, String)]) -> String {
    let mut out = String::with_capacity(template.len());
    let mut rest = template;
    while let Some(start) = rest.find("{{") {
        out.push_str(&rest[..start]);
        let tail = &rest[start..];
        match values.iter().find(|(marker, _)| tail.starts_with(marker)) {
            Some((marker, value)) => {
                out.push_str(value);
                rest = &tail[marker.len()..];
            }
            None => {
                out.push_str("{{");
                rest = &tail[2..];
            }
        }
    }
    out.push_str(rest);
    out
}

/// A warning at startup: both variables are part of the installation (deploy/README.md).
pub fn warn_without_operator(config: &Config) {
    if config.operator_contact.is_none() {
        tracing::warn!("OPERATOR_CONTACT not set: the privacy, help and terms pages give no contact");
    }
    if config.operator_name.is_none() {
        tracing::warn!("OPERATOR_NAME not set: the privacy, help and terms pages say « l'exploitant de ce serveur »");
    }
}

fn page(state: &AppState, template: &str) -> Response {
    let ai_service = state.ai_service.active().settings.service().map(|s| s.name);
    let mut resp = render(template, &Operator::new(&state.config, ai_service.as_deref())).into_response();
    let headers = resp.headers_mut();
    headers.insert(CONTENT_TYPE, HeaderValue::from_static("text/html; charset=utf-8"));
    headers.insert(CACHE_CONTROL, HeaderValue::from_static("no-cache"));
    for (name, value) in crate::web::SECURITY_HEADERS {
        headers.insert(name, HeaderValue::from_static(value));
    }
    resp
}

/// `GET /confidentialite.html`.
#[utoipa::path(
    get,
    path = "/confidentialite.html",
    operation_id = "privacyPage",
    tag = "Pages",
    summary = r#"Privacy policy"#,
    description = r#"The privacy policy of this server, for a browser, naming its operator (`OPERATOR_NAME`, `OPERATOR_CONTACT`). The apps link to it."#,
    responses(
        (status = 200, description = r#"The page."#, body = String, content_type = "text/html"),
    ),
    security(()),
)]
pub async fn privacy(State(state): State<AppState>) -> Response {
    page(&state, PRIVACY)
}

/// `GET /support.html`.
#[utoipa::path(
    get,
    path = "/support.html",
    operation_id = "supportPage",
    tag = "Pages",
    summary = r#"Help"#,
    description = r#"The help page of this server, for a browser, with its operator's contact. The apps link to it."#,
    responses(
        (status = 200, description = r#"The page."#, body = String, content_type = "text/html"),
    ),
    security(()),
)]
pub async fn support(State(state): State<AppState>) -> Response {
    page(&state, SUPPORT)
}

/// `GET /conditions.html`.
#[utoipa::path(
    get,
    path = "/conditions.html",
    operation_id = "termsPage",
    tag = "Pages",
    summary = r#"Terms of use"#,
    description = r#"The terms of use of this server, for a browser, accepted at sign-up (`accepted_terms`). The apps link to it."#,
    responses(
        (status = 200, description = r#"The page."#, body = String, content_type = "text/html"),
    ),
    security(()),
)]
pub async fn terms(State(state): State<AppState>) -> Response {
    page(&state, TERMS)
}

/// `GET /bije-logo.svg`.
#[utoipa::path(
    get,
    path = "/bije-logo.svg",
    operation_id = "logo",
    tag = "Pages",
    summary = r#"Logo"#,
    description = r#"The Bije logo (SVG), shown by the privacy, help and terms pages and used as their icon, with or without the web site."#,
    responses(
        (status = 200, description = r#"The logo."#, body = String, content_type = "image/svg+xml"),
    ),
    security(()),
)]
pub async fn logo() -> Response {
    let mut resp = LOGO.into_response();
    let headers = resp.headers_mut();
    headers.insert(CONTENT_TYPE, HeaderValue::from_static("image/svg+xml"));
    headers.insert(CACHE_CONTROL, HeaderValue::from_static("no-cache"));
    for (name, value) in crate::web::SECURITY_HEADERS {
        headers.insert(name, HeaderValue::from_static(value));
    }
    resp
}

#[cfg(test)]
mod tests {
    use super::*;

    const ALL: [(&str, &str); 3] = [("confidentialite", PRIVACY), ("support", SUPPORT), ("conditions", TERMS)];

    fn operator<'a>(name: Option<&'a str>, contact: Option<&'a str>) -> Operator<'a> {
        Operator { name, contact, server_url: "https://chat.example.com", ai_service: None }
    }

    #[test]
    fn every_marker_is_replaced_whatever_the_variables() {
        for (page, template) in ALL {
            for (name, contact) in [(None, None), (Some("Asso"), None), (None, Some("a@b.fr")), (Some("Asso"), Some("https://x.fr"))] {
                let html = render(template, &operator(name, contact));
                assert!(!html.contains("{{") && !html.contains("}}"), "{page} {name:?} {contact:?}");
                let html = render(template, &Operator { ai_service: Some("Mistral"), ..operator(name, contact) });
                assert!(!html.contains("{{") && !html.contains("}}"), "{page} {name:?} {contact:?}, outside AI");
            }
        }
    }

    #[test]
    fn no_page_names_the_reference_instance() {
        for (page, template) in ALL {
            for word in ["pariente", "alwaysdata", "Justin"] {
                assert!(!template.contains(word), "{page} names {word}");
            }
        }
    }

    #[test]
    fn the_values_are_shown_and_escaped() {
        let html = render(PRIVACY, &operator(Some("Les <Amis> & Cie"), Some("contact@amis.fr")));
        assert!(html.contains("exploité par Les &lt;Amis&gt; &amp; Cie"), "{html}");
        assert!(html.contains(r#"<a href="mailto:contact@amis.fr">contact@amis.fr</a>"#));
        assert!(html.contains("<code>https://chat.example.com/mcp</code>"));
        assert!(!html.contains("en t'adressant à"), "the fallback sentence goes with a contact");
    }

    #[test]
    fn the_privacy_page_names_the_company_that_reads_the_messages() {
        let outside = render(PRIVACY, &Operator { ai_service: Some("A & B"), ..operator(None, None) });
        assert!(outside.contains("<strong>A &amp; B</strong>, un service extérieur"), "{outside}");
        assert!(!outside.contains("n'envoie ces messages à aucune entreprise"));
        let own = render(PRIVACY, &operator(None, None));
        assert!(own.contains("n'envoie ces messages à aucune entreprise") && !own.contains("un service extérieur au serveur"), "{own}");
    }

    #[test]
    fn without_variables_the_pages_fall_back() {
        let html = render(PRIVACY, &operator(None, None));
        assert!(html.contains("en t'adressant à\nl'exploitant de ce serveur"), "{html}");
        assert!(!html.contains("Contact :") && !html.contains("mailto:"));
        assert!(!html.contains("ce serveur est exploité par"));
        let html = render(SUPPORT, &operator(None, None));
        assert!(html.contains("Demande à la\npersonne qui t'a invité"));
        assert!(!html.contains("Réponse sous 24 heures"));
    }

    #[test]
    fn the_contact_becomes_a_link_by_its_form() {
        assert_eq!(contact_html("bije@exemple.fr"), r#"<a href="mailto:bije@exemple.fr">bije@exemple.fr</a>"#);
        assert_eq!(contact_html(" mailto:bije@exemple.fr "), r#"<a href="mailto:bije@exemple.fr">bije@exemple.fr</a>"#);
        assert_eq!(contact_html("https://exemple.fr/contact?a=1&b=2"), r#"<a href="https://exemple.fr/contact?a=1&amp;b=2">https://exemple.fr/contact?a=1&amp;b=2</a>"#);
        assert_eq!(contact_html("javascript:alert(1)"), "javascript:alert(1)", "no link for another scheme");
        assert_eq!(contact_html("\"><script>@x"), r#"<a href="mailto:&quot;&gt;&lt;script&gt;@x">&quot;&gt;&lt;script&gt;@x</a>"#);
        assert_eq!(contact_html("Par courrier, 1 rue X"), "Par courrier, 1 rue X");
    }

    #[test]
    fn a_value_holding_a_marker_is_not_read_again() {
        let op = Operator { name: Some("{{server_url}}"), contact: Some("{{operator_name}}"), server_url: "{{operator_contact}}", ai_service: None };
        let html = render("{{operator_name}}|{{operator_contact}}|{{server_url}}|{{other}}", &op);
        assert_eq!(html, "{{server_url}}|{{operator_name}}|{{operator_contact}}|{{other}}");
    }

    #[test]
    fn sections_keep_or_drop_their_text() {
        assert_eq!(sections("a{{#x}}b{{/x}}c{{#x}}d{{/x}}", "{{#x}}", "{{/x}}", true), "abcd");
        assert_eq!(sections("a{{#x}}b{{/x}}c{{#x}}d{{/x}}", "{{#x}}", "{{/x}}", false), "ac");
    }
}
