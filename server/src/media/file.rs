//! Files of `file` messages (`POST /media` purpose=file): stored as uploaded, any type. Only the name and the
//! declared type are read, and cleaned; the content is never looked at.

/// 25 MB (decimal, as the apps show sizes). The server holds a whole file in memory while it is uploaded or served.
pub const MAX_FILE_BYTES: usize = 25_000_000;
/// Longest name kept, in characters.
pub const MAX_NAME_CHARS: usize = 200;
/// The name when the sender gave none (or only spaces and separators).
pub const DEFAULT_NAME: &str = "fichier";
pub const DEFAULT_MIME: &str = "application/octet-stream";
const MAX_MIME_CHARS: usize = 127;

/// The last element of a path (after `/` or `\`), without control characters or surrounding spaces, at most
/// `MAX_NAME_CHARS` characters; `DEFAULT_NAME` when nothing is left.
pub fn clean_name(raw: Option<&str>) -> String {
    let raw = raw.unwrap_or_default();
    let last = raw.rsplit(['/', '\\']).next().unwrap_or_default();
    let kept: String = last.chars().filter(|c| !c.is_control()).collect();
    let trimmed: String = kept.trim().chars().take(MAX_NAME_CHARS).collect();
    let trimmed = trimmed.trim_end();
    if trimmed.is_empty() {
        DEFAULT_NAME.to_string()
    } else {
        trimmed.to_string()
    }
}

/// The declared `Content-Type` as `type/subtype`, lowercase, parameters dropped; `DEFAULT_MIME` when it has
/// another form.
pub fn clean_mime(raw: Option<&str>) -> String {
    let essence = raw.unwrap_or_default().split(';').next().unwrap_or_default().trim().to_ascii_lowercase();
    let token = |s: &str| !s.is_empty() && s.chars().all(|c| c.is_ascii_alphanumeric() || "!#$&^_.+-".contains(c));
    match essence.split_once('/') {
        Some((kind, sub)) if essence.len() <= MAX_MIME_CHARS && token(kind) && token(sub) => essence,
        _ => DEFAULT_MIME.to_string(),
    }
}

/// `attachment; filename="<ASCII>"; filename*=UTF-8''<percent-encoded>` (RFC 6266): every browser downloads
/// the file under its name, never shows it on the API's origin.
pub fn content_disposition(name: &str) -> String {
    let ascii: String = name
        .chars()
        .map(|c| if (c.is_ascii_graphic() && c != '"' && c != '\\') || c == ' ' { c } else { '_' })
        .collect();
    let mut encoded = String::new();
    for byte in name.bytes() {
        if byte.is_ascii_alphanumeric() || b"!#$&+-.^_`|~".contains(&byte) {
            encoded.push(byte as char);
        } else {
            encoded.push_str(&format!("%{byte:02X}"));
        }
    }
    format!("attachment; filename=\"{ascii}\"; filename*=UTF-8''{encoded}")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn names_are_cleaned() {
        assert_eq!(clean_name(Some("rapport.pdf")), "rapport.pdf");
        assert_eq!(clean_name(Some("  Été 2026.docx ")), "Été 2026.docx");
        assert_eq!(clean_name(Some("/Users/lea/Documents/facture.pdf")), "facture.pdf");
        assert_eq!(clean_name(Some("C:\\Users\\Tom\\notes.txt")), "notes.txt");
        assert_eq!(clean_name(Some("a\u{0}b\nc\t.txt")), "abc.txt");
        assert_eq!(clean_name(Some("dossier/")), "fichier");
        assert_eq!(clean_name(Some("   ")), "fichier");
        assert_eq!(clean_name(None), "fichier");
        assert_eq!(clean_name(Some(&"é".repeat(300))).chars().count(), 200);
        // A cut that lands on a space does not leave it at the end.
        assert_eq!(clean_name(Some(&format!("{} x", "a".repeat(199)))), "a".repeat(199));
    }

    #[test]
    fn mime_types_are_cleaned() {
        assert_eq!(clean_mime(Some("application/pdf")), "application/pdf");
        assert_eq!(clean_mime(Some("Text/Plain; charset=UTF-8")), "text/plain");
        assert_eq!(clean_mime(Some("application/vnd.openxmlformats-officedocument.wordprocessingml.document")),
                   "application/vnd.openxmlformats-officedocument.wordprocessingml.document");
        assert_eq!(clean_mime(Some("image/svg+xml")), "image/svg+xml");
        for bad in ["", "pdf", "/pdf", "application/", "a/b/c", "text/html\r\nX-Evil: 1", "tëxt/plain"] {
            assert_eq!(clean_mime(Some(bad)), DEFAULT_MIME, "{bad:?}");
        }
        assert_eq!(clean_mime(None), DEFAULT_MIME);
        assert_eq!(clean_mime(Some(&format!("application/{}", "x".repeat(200)))), DEFAULT_MIME);
    }

    #[test]
    fn content_disposition_has_an_ascii_and_a_utf8_name() {
        assert_eq!(content_disposition("rapport.pdf"), "attachment; filename=\"rapport.pdf\"; filename*=UTF-8''rapport.pdf");
        assert_eq!(content_disposition("Été 2026.pdf"),
                   "attachment; filename=\"_t_ 2026.pdf\"; filename*=UTF-8''%C3%89t%C3%A9%202026.pdf");
        assert_eq!(content_disposition("a\"b\\c.txt"), "attachment; filename=\"a_b_c.txt\"; filename*=UTF-8''a%22b%5Cc.txt");
        // Always a valid header value.
        assert!(axum::http::HeaderValue::from_str(&content_disposition("😀 ; x=\"y\".zip")).is_ok());
    }
}
