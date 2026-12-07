//! The first link of a message body, with the clients' rules (spec 2026-10-13 §2).
//!
//! Lines inside a ``` fence and `code` spans are skipped. Then, in order of appearance: a markdown link
//! `[texte](http(s)://…)`, a bare `http(s)://…` URL, a schemeless link (`www.exemple.fr`, `exemple.fr/page`,
//! opened as `https://` + the text). Unlike the clients, the server does not parse `*`, `_`, `~` spans:
//! they are trimmed from the end of a link instead.

use reqwest::Url;

/// TLDs a schemeless link may end with (any TLD after `www.`).
const SCHEMELESS_TLDS: &[&str] = &["com", "org", "net", "fr", "eu", "be", "ch", "ca", "io", "dev", "app", "info", "me", "co", "ai", "uk", "de"];

/// The first link of `body`, as a full URL (`https://` added to schemeless links), else None.
pub fn first_url(body: &str) -> Option<String> {
    let lines: Vec<&str> = body.lines().collect();
    let mut index = 0;
    while index < lines.len() {
        if is_fence(lines[index]) {
            // An unclosed fence leaves the rest unstyled, without links (as on the clients).
            let close = lines[index + 1..].iter().position(|l| *l == "```")?;
            index += close + 2;
            continue;
        }
        let chars: Vec<char> = lines[index].chars().collect();
        if let Some(url) = first_in_line(&chars) {
            return Some(url);
        }
        index += 1;
    }
    None
}

/// "```" or "```swift".
fn is_fence(line: &str) -> bool {
    line.strip_prefix("```")
        .is_some_and(|rest| rest.chars().all(|c| c.is_alphanumeric() || "+-_#.".contains(c)))
}

fn is_word(c: char) -> bool {
    c.is_alphanumeric()
}

fn first_in_line(chars: &[char]) -> Option<String> {
    let mut index = 0;
    while index < chars.len() {
        let c = chars[index];
        if c == '`' {
            if let Some(close) = code_close(chars, index) {
                index = close + 1;
                continue;
            }
            if chars.get(index + 1) == Some(&'`') {
                index += 2;
                continue;
            }
        }
        if c == '[' {
            if let Some(url) = markdown_link(chars, index) {
                return Some(url);
            }
        }
        if c == 'h' || c == 'H' {
            if let Some(url) = bare_url(chars, index) {
                return Some(url);
            }
        }
        if c.is_ascii_alphanumeric() {
            if let Some(url) = schemeless_url(chars, index) {
                return Some(url);
            }
        }
        index += 1;
    }
    None
}

/// Closing backtick of a code span opened at `open` (word boundaries, at least one character inside).
fn code_close(chars: &[char], open: usize) -> Option<usize> {
    if open > 0 && is_word(chars[open - 1]) {
        return None;
    }
    for index in open + 1..chars.len() {
        if chars[index] == '`' {
            if index == open + 1 {
                return None;
            }
            if chars.get(index + 1).is_none_or(|&n| !is_word(n)) {
                return Some(index);
            }
        }
    }
    None
}

/// `http(s)://` + a host, parseable: the text as typed.
fn web_url(text: &str) -> Option<String> {
    let lower = text.to_ascii_lowercase();
    if !lower.starts_with("http://") && !lower.starts_with("https://") {
        return None;
    }
    has_host(text).then(|| text.to_string())
}

fn has_host(text: &str) -> bool {
    Url::parse(text).is_ok_and(|u| u.host_str().is_some_and(|h| !h.is_empty()))
}

fn markdown_link(chars: &[char], open: usize) -> Option<String> {
    let mut index = open + 1;
    while index < chars.len() && chars[index] != ']' {
        if chars[index] == '[' {
            return None;
        }
        index += 1;
    }
    let text_end = index;
    if text_end == open + 1 || chars.get(text_end + 1) != Some(&'(') {
        return None;
    }
    let mut depth = 0;
    index = text_end + 2;
    while index < chars.len() {
        match chars[index] {
            c if c.is_whitespace() => return None,
            '(' => depth += 1,
            ')' if depth == 0 => break,
            ')' => depth -= 1,
            _ => {}
        }
        index += 1;
    }
    if index >= chars.len() {
        return None;
    }
    web_url(&chars[text_end + 2..index].iter().collect::<String>())
}

fn starts_with_ci(chars: &[char], start: usize, pattern: &str) -> bool {
    pattern.chars().enumerate().all(|(k, p)| chars.get(start + k).is_some_and(|c| c.to_ascii_lowercase() == p))
}

fn bare_url(chars: &[char], start: usize) -> Option<String> {
    if start > 0 && is_word(chars[start - 1]) {
        return None;
    }
    let prefix = if starts_with_ci(chars, start, "https://") {
        8
    } else if starts_with_ci(chars, start, "http://") {
        7
    } else {
        return None;
    };
    let end = link_end(chars, start, start + prefix);
    if end <= start + prefix {
        return None;
    }
    web_url(&chars[start..end].iter().collect::<String>())
}

fn schemeless_url(chars: &[char], start: usize) -> Option<String> {
    if start > 0 {
        let previous = chars[start - 1];
        if is_word(previous) || "@./-:".contains(previous) {
            return None;
        }
    }
    let end = link_end(chars, start, start);
    if end <= start {
        return None;
    }
    let text: String = chars[start..end].iter().collect();
    if !is_schemeless_host(&text) {
        return None;
    }
    let url = format!("https://{text}");
    has_host(&url).then_some(url)
}

/// The host (up to the first `/`, `?`, `#` or `:`) has 2+ valid labels, a letters-only TLD, and either
/// starts with `www.` (3+ labels) or ends with a known TLD.
fn is_schemeless_host(candidate: &str) -> bool {
    let host = candidate.split(['/', '?', '#', ':']).next().unwrap_or_default();
    let labels: Vec<&str> = host.split('.').collect();
    let valid_label = |l: &&str| {
        (1..=63).contains(&l.len())
            && l.chars().all(|c| c.is_ascii_alphanumeric() || c == '-')
            && !l.starts_with('-')
            && !l.ends_with('-')
    };
    if labels.len() < 2 || !labels.iter().all(valid_label) {
        return false;
    }
    let tld = labels[labels.len() - 1];
    if !tld.chars().all(|c| c.is_ascii_alphabetic()) {
        return false;
    }
    (labels[0].eq_ignore_ascii_case("www") && labels.len() >= 3) || SCHEMELESS_TLDS.contains(&tld.to_ascii_lowercase().as_str())
}

/// End of a link starting at `start`: up to the next whitespace, without trailing punctuation, markdown
/// delimiters or an unbalanced `)`, never before `minimum`.
fn link_end(chars: &[char], start: usize, minimum: usize) -> usize {
    let mut index = minimum;
    while index < chars.len() && !chars[index].is_whitespace() {
        index += 1;
    }
    let opened = chars[start..index].iter().filter(|&&c| c == '(').count();
    let mut closed = chars[start..index].iter().filter(|&&c| c == ')').count();
    while index > minimum {
        let last = chars[index - 1];
        if ".,;:!?'\"*_~".contains(last) {
            index -= 1;
        } else if last == ')' && closed > opened {
            closed -= 1;
            index -= 1;
        } else {
            break;
        }
    }
    index
}

#[cfg(test)]
mod tests {
    use super::*;

    #[derive(serde::Deserialize)]
    struct Case {
        input: String,
        links: Vec<Link>,
    }

    #[derive(serde::Deserialize)]
    struct Link {
        url: String,
    }

    #[test]
    fn shared_cases() {
        let text = std::fs::read_to_string(concat!(env!("CARGO_MANIFEST_DIR"), "/../contract/cases/links.json")).unwrap();
        let cases: Vec<Case> = serde_json::from_str(&text).unwrap();
        for case in cases {
            let expected = case.links.first().map(|l| l.url.clone());
            assert_eq!(first_url(&case.input), expected, "input: {:?}", case.input);
        }
    }

    #[test]
    fn server_cases() {
        assert_eq!(first_url(""), None);
        assert_eq!(first_url("```\nhttps://code.fr\n```\nvoir www.exemple.fr"), Some("https://www.exemple.fr".into()));
        assert_eq!(first_url("```\nhttps://code.fr"), None);
        assert_eq!(first_url("`https://code.fr` puis https://exemple.fr/a."), Some("https://exemple.fr/a".into()));
        assert_eq!(first_url("*https://exemple.fr/a*"), Some("https://exemple.fr/a".into()));
        assert_eq!(first_url("~~exemple.fr~~ __www.exemple.com__"), Some("https://exemple.fr".into()));
        assert_eq!(first_url("(https://fr.wikipedia.org/wiki/Paris_(France))"), Some("https://fr.wikipedia.org/wiki/Paris_(France)".into()));
        assert_eq!(first_url("[lien](ftp://x.fr) HTTPS://Exemple.fr"), Some("HTTPS://Exemple.fr".into()));
        assert_eq!(first_url("ab.c fichier.txt https://"), None);
    }
}
