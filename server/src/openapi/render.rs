//! `/docs/api`: the API description as one HTML page, without script. Descriptions are a small Markdown: paragraphs,
//! `-` and `1.` lists, `##` titles, fenced code, `code`, **bold** and [links](…).

use std::fmt::Write;

use serde_json::{Map, Value};

const METHODS: [&str; 5] = ["get", "post", "put", "patch", "delete"];

pub fn page(spec: &Value) -> String {
    let mut out = String::with_capacity(400_000);
    let info = &spec["info"];
    let title = str_of(&info["title"]);
    let tags = tag_names(spec);
    let _ = write!(
        out,
        "<!doctype html>\n<html lang=\"en\"><head><meta charset=\"utf-8\">\
         <meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">\
         <title>{}</title><style>{STYLE}</style></head><body>",
        esc(title)
    );

    out.push_str("<nav class=\"toc\"><a class=\"brand\" href=\"#top\">");
    out.push_str(&esc(title));
    out.push_str("</a><a href=\"#overview\">Overview</a><a href=\"#authentication\">Authentication</a>");
    for tag in &tags {
        let _ = write!(out, "<details open><summary><a href=\"#{}\">{}</a></summary>", tag_anchor(tag), esc(tag));
        for (path, method, op) in operations(spec).filter(|(_, _, op)| first_tag(op) == Some(tag.as_str())) {
            let _ = write!(
                out,
                "<a href=\"#{}\"><span class=\"m {method}\">{}</span> {}</a>",
                op_anchor(op),
                method.to_uppercase(),
                esc(path)
            );
        }
        out.push_str("</details>");
    }
    out.push_str("<a href=\"#schemas\">Schemas</a></nav><main>");

    let server = spec["servers"][0]["url"].as_str().unwrap_or("");
    let _ = write!(
        out,
        "<header id=\"top\"><h1>{}</h1><p class=\"meta\">Version {} · server <code>{}</code> · \
         <a href=\"/openapi.json\">openapi.json</a> (OpenAPI {})</p></header>",
        esc(title),
        esc(str_of(&info["version"])),
        esc(server),
        esc(str_of(&spec["openapi"]))
    );
    let _ = write!(out, "<section id=\"overview\">{}</section>", markdown(str_of(&info["description"])));

    out.push_str("<section id=\"authentication\"><h2>Authentication</h2>");
    for (name, scheme) in object(&spec["components"]["securitySchemes"]) {
        let _ = write!(out, "<h3 id=\"auth-{}\">{}</h3>{}", esc(name), esc(name), markdown(str_of(&scheme["description"])));
    }
    out.push_str("</section>");

    for tag in &tags {
        let description = spec["tags"].as_array().into_iter().flatten().find(|t| t["name"] == tag.as_str()).map(|t| str_of(&t["description"]));
        let _ = write!(out, "<section id=\"{}\"><h2>{}</h2>{}", tag_anchor(tag), esc(tag), markdown(description.unwrap_or("")));
        for (path, method, op) in operations(spec).filter(|(_, _, op)| first_tag(op) == Some(tag.as_str())) {
            operation(&mut out, spec, path, method, op);
        }
        out.push_str("</section>");
    }

    out.push_str("<section id=\"schemas\"><h2>Schemas</h2>");
    for (name, schema) in object(&spec["components"]["schemas"]) {
        let _ = write!(out, "<article class=\"schema\" id=\"schema-{}\"><h3>{}</h3>", esc(name), esc(name));
        out.push_str(&markdown(str_of(&schema["description"])));
        schema_details(&mut out, schema, 0);
        out.push_str("</article>");
    }
    out.push_str("</section></main></body></html>\n");
    out
}

fn operation(out: &mut String, spec: &Value, path: &str, method: &str, op: &Value) {
    let _ = write!(
        out,
        "<article class=\"op\" id=\"{}\"><h3><span class=\"m {method}\">{}</span> <code class=\"path\">{}</code></h3>\
         <p class=\"summary\">{} <span class=\"auth\">{}</span></p>",
        op_anchor(op),
        method.to_uppercase(),
        esc(path),
        esc(str_of(&op["summary"])),
        auth_label(spec, op)
    );
    out.push_str(&markdown(str_of(&op["description"])));

    let params: Vec<&Value> = op["parameters"].as_array().into_iter().flatten().map(|p| resolve(spec, p)).collect();
    if !params.is_empty() {
        out.push_str("<h4>Parameters</h4><div class=\"table\"><table><thead><tr><th>Name</th><th>In</th><th>Type</th><th>Description</th></tr></thead><tbody>");
        for param in params {
            let required = if param["required"] == true { "<span class=\"req\" title=\"required\">*</span>" } else { "" };
            let _ = write!(
                out,
                "<tr><td><code>{}</code>{required}</td><td>{}</td><td>{}</td><td>{}{}</td></tr>",
                esc(str_of(&param["name"])),
                where_label(str_of(&param["in"])),
                type_label(&param["schema"]),
                markdown(str_of(&param["description"])),
                constraints(&param["schema"])
            );
        }
        out.push_str("</tbody></table></div>");
    }

    if let Some(body) = op.get("requestBody").map(|b| resolve(spec, b)) {
        out.push_str("<h4>Request body</h4>");
        out.push_str(&markdown(str_of(&body["description"])));
        for (content_type, media) in object(&body["content"]) {
            media_block(out, spec, content_type, media, true);
        }
    }

    out.push_str("<h4>Responses</h4>");
    for (status, response) in object(&op["responses"]) {
        let description = response.get("description").and_then(Value::as_str).unwrap_or_else(|| str_of(&resolve(spec, response)["description"]));
        let response = resolve(spec, response);
        let class = status.chars().next().unwrap_or('0');
        let _ = write!(out, "<div class=\"resp\"><span class=\"status s{class}\">{}</span>{}", esc(status), markdown(description));
        for (name, header) in object(&response["headers"]) {
            let _ = write!(out, "<p class=\"header\">Header <code>{}</code>: {}</p>", esc(name), inline(str_of(&header["description"])));
        }
        for (content_type, media) in object(&response["content"]) {
            media_block(out, spec, content_type, media, false);
        }
        out.push_str("</div>");
    }
    out.push_str("</article>");
}

/// A body: its type, its schema and its examples. A request shows its fields; a response links to its schema
/// (the same few schemas come back everywhere), unless it is described on the spot.
fn media_block(out: &mut String, spec: &Value, content_type: &str, media: &Value, fields: bool) {
    let schema = &media["schema"];
    let _ = write!(out, "<p class=\"media\"><code>{}</code> {}</p>", esc(content_type), type_label(schema));
    if schema.get("$ref").is_none() {
        schema_details(out, schema, 0);
    } else if fields {
        schema_details(out, resolve(spec, schema), 0);
    }
    if let Some(example) = media.get("example") {
        example_block(out, "Example", example);
    }
    for (name, example) in object(&media["examples"]) {
        let example = resolve(spec, example);
        let summary = example["summary"].as_str().unwrap_or(name);
        if let Some(value) = example.get("value") {
            example_block(out, &format!("Example: {summary}"), value);
        } else if let Some(external) = example["externalValue"].as_str() {
            let _ = write!(out, "<p class=\"example\">Example: {} (<code>{}</code>)</p>", esc(summary), esc(external));
        }
    }
}

fn example_block(out: &mut String, summary: &str, value: &Value) {
    let text = match value {
        Value::String(s) => s.clone(),
        other => serde_json::to_string_pretty(other).unwrap_or_default(),
    };
    let _ = write!(out, "<details class=\"example\"><summary>{}</summary><pre><code>{}</code></pre></details>", esc(summary), esc(&text));
}

/// The fields of an object (or of the objects of an array, or the values of an enum), as a table.
fn schema_details(out: &mut String, schema: &Value, depth: usize) {
    if depth > 4 {
        return;
    }
    if let Some(items) = schema.get("items").filter(|items| items.get("$ref").is_none()) {
        schema_details(out, items, depth);
        return;
    }
    if let Some(alternatives) = schema.get("oneOf").or_else(|| schema.get("anyOf")).and_then(Value::as_array) {
        let objects: Vec<&Value> = alternatives.iter().filter(|a| a.get("properties").is_some()).collect();
        if !objects.is_empty() {
            out.push_str("<p>One of:</p>");
            for alternative in objects {
                let _ = write!(out, "<p class=\"alt\"><strong>{}</strong> {}</p>", esc(str_of(&alternative["title"])), inline(str_of(&alternative["description"])));
                schema_details(out, alternative, depth + 1);
            }
        }
        return;
    }
    if let Some(described) = schema.get("x-enum-descriptions").and_then(Value::as_object) {
        out.push_str("<div class=\"table\"><table><thead><tr><th>Value</th><th>HTTP</th><th>Meaning</th></tr></thead><tbody>");
        for (value, text) in described {
            let status = schema["x-http-status"][value].as_i64().map(|s| s.to_string()).unwrap_or_default();
            let _ = write!(out, "<tr><td><code>{}</code></td><td>{status}</td><td>{}</td></tr>", esc(value), inline(str_of(text)));
        }
        out.push_str("</tbody></table></div>");
        return;
    }
    let Some(properties) = schema.get("properties").and_then(Value::as_object) else { return };
    if properties.is_empty() {
        return;
    }
    let required: Vec<&str> = schema["required"].as_array().into_iter().flatten().filter_map(Value::as_str).collect();
    out.push_str("<div class=\"table\"><table><thead><tr><th>Field</th><th>Type</th><th>Description</th></tr></thead><tbody>");
    for (name, property) in properties {
        let mark = if required.contains(&name.as_str()) { "" } else { " <span class=\"opt\">optional</span>" };
        let _ = write!(
            out,
            "<tr><td><code>{}</code>{mark}</td><td>{}</td><td>{}{}",
            esc(name),
            type_label(property),
            markdown(str_of(&property["description"])),
            constraints(property)
        );
        let nested = property.get("items").unwrap_or(property);
        if nested.get("properties").is_some_and(|p| p.as_object().is_some_and(|p| !p.is_empty())) {
            schema_details(out, nested, depth + 1);
        }
        out.push_str("</td></tr>");
    }
    out.push_str("</tbody></table></div>");
}

/// `string (uuid)`, `Message`, `array of Message`, `"a" | "b" | null`…
fn type_label(schema: &Value) -> String {
    if let Some(name) = schema["$ref"].as_str().and_then(|r| r.strip_prefix("#/components/schemas/")) {
        return format!("<a href=\"#schema-{}\">{}</a>", esc(name), esc(name));
    }
    if let Some(value) = schema.get("const") {
        return format!("<code>{}</code>", esc(&value.to_string()));
    }
    if let Some(alternatives) = schema.get("oneOf").or_else(|| schema.get("anyOf")).and_then(Value::as_array) {
        let labels: Vec<String> = alternatives
            .iter()
            .map(|a| if a.get("properties").is_some() { esc(a["title"].as_str().unwrap_or("object")) } else { type_label(a) })
            .collect();
        return labels.join(" | ");
    }
    if let Some(values) = schema.get("enum").and_then(Value::as_array) {
        return values.iter().map(|v| format!("<code>{}</code>", esc(&v.to_string()))).collect::<Vec<_>>().join(" | ");
    }
    let types: Vec<&str> = match &schema["type"] {
        Value::String(t) => vec![t.as_str()],
        Value::Array(ts) => ts.iter().filter_map(Value::as_str).collect(),
        _ => vec![],
    };
    if types.is_empty() {
        return "any".into();
    }
    types
        .iter()
        .map(|t| match *t {
            "array" => format!("array of {}", type_label(&schema["items"])),
            "string" | "integer" => match schema["format"].as_str() {
                Some(format) if format != "int64" => format!("{t} ({format})"),
                _ => (*t).to_string(),
            },
            other => other.to_string(),
        })
        .collect::<Vec<_>>()
        .join(" | ")
}

/// Bounds and default, after a description.
fn constraints(schema: &Value) -> String {
    let mut parts = Vec::new();
    for (key, label) in [("minimum", "min"), ("maximum", "max"), ("default", "default")] {
        if let Some(value) = schema.get(key) {
            parts.push(format!("{label} <code>{}</code>", esc(&value.to_string())));
        }
    }
    if schema["deprecated"] == true {
        parts.push("<strong>deprecated</strong>".into());
    }
    if parts.is_empty() {
        String::new()
    } else {
        format!("<p class=\"constraints\">{}</p>", parts.join(" · "))
    }
}

/// `[]` or `[{}]` (an empty requirement: nothing needed) is public.
fn auth_label(spec: &Value, op: &Value) -> &'static str {
    let security = op.get("security").unwrap_or(&spec["security"]);
    let list = security.as_array().map(Vec::as_slice).unwrap_or_default();
    if list.iter().all(|s| s.as_object().is_some_and(Map::is_empty)) {
        "public"
    } else if list.iter().any(|s| s.get("agentOAuth").is_some()) {
        "AI agent token"
    } else {
        "token"
    }
}

fn where_label(location: &str) -> &'static str {
    match location {
        "path" => "path",
        "query" => "query",
        "header" => "header",
        "cookie" => "cookie",
        _ => "",
    }
}

/// Follows a `#/components/...` reference.
fn resolve<'a>(spec: &'a Value, value: &'a Value) -> &'a Value {
    match value["$ref"].as_str().and_then(|r| r.strip_prefix('#')) {
        Some(pointer) => spec.pointer(pointer).unwrap_or(value),
        None => value,
    }
}

pub(super) fn operations(spec: &Value) -> impl Iterator<Item = (&str, &str, &Value)> {
    object(&spec["paths"]).flat_map(|(path, item)| {
        METHODS.iter().filter_map(move |method| item.get(*method).map(|op| (path.as_str(), *method, op)))
    })
}

fn tag_names(spec: &Value) -> Vec<String> {
    spec["tags"].as_array().into_iter().flatten().filter_map(|t| t["name"].as_str().map(str::to_string)).collect()
}

fn first_tag(op: &Value) -> Option<&str> {
    op["tags"][0].as_str()
}

pub(super) fn op_anchor(op: &Value) -> String {
    format!("op-{}", esc(str_of(&op["operationId"])))
}

pub(super) fn tag_anchor(tag: &str) -> String {
    let folded: String = tag
        .to_lowercase()
        .chars()
        .map(|c| match c {
            'à' | 'â' | 'ä' => 'a',
            'é' | 'è' | 'ê' | 'ë' => 'e',
            'î' | 'ï' => 'i',
            'ô' | 'ö' => 'o',
            'ù' | 'û' | 'ü' => 'u',
            'ç' => 'c',
            c if c.is_ascii_alphanumeric() => c,
            _ => '-',
        })
        .collect();
    format!("tag-{folded}")
}

fn object(value: &Value) -> impl Iterator<Item = (&String, &Value)> {
    value.as_object().into_iter().flat_map(Map::iter)
}

fn str_of(value: &Value) -> &str {
    value.as_str().unwrap_or("")
}

pub(super) fn esc(text: &str) -> String {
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

/// Blocks: fenced code, `##`/`###` titles, `-` and `1.` lists, paragraphs.
pub(super) fn markdown(text: &str) -> String {
    let mut out = String::new();
    let mut lines = text.lines().peekable();
    let mut paragraph: Vec<&str> = Vec::new();
    let flush = |out: &mut String, paragraph: &mut Vec<&str>| {
        if !paragraph.is_empty() {
            let _ = write!(out, "<p>{}</p>", inline(&paragraph.join(" ")));
            paragraph.clear();
        }
    };
    while let Some(line) = lines.next() {
        let trimmed = line.trim();
        if trimmed.starts_with("```") {
            flush(&mut out, &mut paragraph);
            let mut code = Vec::new();
            for line in lines.by_ref() {
                if line.trim().starts_with("```") {
                    break;
                }
                code.push(line);
            }
            let _ = write!(out, "<pre><code>{}</code></pre>", esc(&code.join("\n")));
        } else if trimmed.is_empty() {
            flush(&mut out, &mut paragraph);
        } else if let Some(title) = trimmed.strip_prefix("### ") {
            flush(&mut out, &mut paragraph);
            let _ = write!(out, "<h4>{}</h4>", inline(title));
        } else if let Some(title) = trimmed.strip_prefix("## ") {
            flush(&mut out, &mut paragraph);
            let _ = write!(out, "<h3>{}</h3>", inline(title));
        } else if let Some(kind) = list_item(trimmed).map(|(kind, _)| kind) {
            flush(&mut out, &mut paragraph);
            let tag = if kind == List::Bullets { "ul" } else { "ol" };
            let _ = write!(out, "<{tag}>");
            let mut item = list_item(trimmed).unwrap().1.to_string();
            while let Some(next) = lines.peek().map(|l| l.trim()) {
                if next.is_empty() || next.starts_with("```") {
                    break;
                }
                lines.next();
                match list_item(next) {
                    Some((_, text)) => {
                        let _ = write!(out, "<li>{}</li>", inline(&item));
                        item = text.to_string();
                    }
                    None => {
                        item.push(' ');
                        item.push_str(next);
                    }
                }
            }
            let _ = write!(out, "<li>{}</li></{tag}>", inline(&item));
        } else {
            paragraph.push(trimmed);
        }
    }
    flush(&mut out, &mut paragraph);
    out
}

#[derive(PartialEq)]
enum List {
    Bullets,
    Numbers,
}

fn list_item(line: &str) -> Option<(List, &str)> {
    if let Some(text) = line.strip_prefix("- ") {
        return Some((List::Bullets, text));
    }
    let digits = line.chars().take_while(char::is_ascii_digit).count();
    (digits > 0).then(|| line[digits..].strip_prefix(". ")).flatten().map(|text| (List::Numbers, text))
}

/// `code`, **bold** and [links](…): everything else is escaped. A link goes only to `http(s)://`, `/` or `#`.
pub(super) fn inline(text: &str) -> String {
    let mut out = String::new();
    let mut rest = text;
    while let Some(c) = rest.chars().next() {
        if c == '`' {
            if let Some(end) = rest[1..].find('`') {
                let _ = write!(out, "<code>{}</code>", esc(&rest[1..1 + end]));
                rest = &rest[end + 2..];
                continue;
            }
        } else if rest.starts_with("**") {
            if let Some(end) = rest[2..].find("**") {
                let _ = write!(out, "<strong>{}</strong>", inline(&rest[2..2 + end]));
                rest = &rest[end + 4..];
                continue;
            }
        } else if c == '[' {
            if let Some((label, url, used)) = link(rest) {
                let _ = write!(out, "<a href=\"{}\">{}</a>", esc(url), inline(label));
                rest = &rest[used..];
                continue;
            }
        }
        out.push_str(&esc(&rest[..c.len_utf8()]));
        rest = &rest[c.len_utf8()..];
    }
    out
}

/// `[label](url)` at the start of `text`: (label, url, bytes used).
fn link(text: &str) -> Option<(&str, &str, usize)> {
    let close = text.find("](")?;
    let end = close + 2 + text[close + 2..].find(')')?;
    let url = &text[close + 2..end];
    let allowed = url.starts_with("https://") || url.starts_with("http://") || url.starts_with('/') || url.starts_with('#');
    (allowed && !url.contains(char::is_whitespace)).then(|| (&text[1..close], url, end + 1))
}

const STYLE: &str = r#"
:root{--bg:#fff;--fg:#1d1d1f;--muted:#6e6e73;--line:#e5e5ea;--soft:#f5f5f7;--accent:#5b4bd6;--code:#f2f2f6}
@media (prefers-color-scheme:dark){:root{--bg:#141416;--fg:#f2f2f7;--muted:#a1a1a6;--line:#2c2c30;--soft:#1c1c1f;--accent:#a99cff;--code:#232327}}
*{box-sizing:border-box}
body{margin:0;background:var(--bg);color:var(--fg);font:15px/1.55 -apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,sans-serif;display:flex}
a{color:var(--accent);text-decoration:none}a:hover{text-decoration:underline}
code{font:13px/1.4 ui-monospace,SFMono-Regular,Menlo,Consolas,monospace;background:var(--code);padding:1px 4px;border-radius:4px;overflow-wrap:anywhere}
pre{background:var(--code);padding:12px;border-radius:8px;overflow:auto}pre code{padding:0;background:none}
.toc{position:sticky;top:0;height:100vh;overflow:auto;width:300px;flex:none;padding:16px;border-right:1px solid var(--line);background:var(--soft);font-size:13px}
.toc a{display:block;padding:2px 0;color:var(--fg);overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.toc .brand{font-weight:700;font-size:17px;margin-bottom:8px}
.toc details{margin:6px 0}.toc summary{cursor:pointer;font-weight:600}.toc summary a{display:inline}.toc details>a{padding-left:12px}
main{flex:1;min-width:0;max-width:1000px;padding:24px 32px 80px}
h1{margin:0 0 4px}h2{margin-top:48px;padding-top:16px;border-top:2px solid var(--line)}
.meta{color:var(--muted);margin-top:0}
.table{overflow-x:auto;margin:8px 0}table{border-collapse:collapse;width:100%;font-size:14px}
th,td{border-bottom:1px solid var(--line);padding:6px 8px;text-align:left;vertical-align:top}th{color:var(--muted);font-weight:600}
td p{margin:0 0 4px}td:first-child code{white-space:nowrap}
.op,.schema{border:1px solid var(--line);border-radius:10px;padding:4px 18px 12px;margin:20px 0;scroll-margin-top:12px}
.op h3{display:flex;gap:10px;align-items:center;flex-wrap:wrap;margin:14px 0 4px}.path{font-size:15px;background:none;padding:0}
.summary{font-weight:600;margin:0 0 8px}
.auth{font-weight:400;font-size:12px;color:var(--muted);border:1px solid var(--line);border-radius:10px;padding:1px 8px;margin-left:6px}
.m{display:inline-block;min-width:58px;text-align:center;font:700 11px/1.8 ui-monospace,Menlo,monospace;border-radius:5px;color:#fff;padding:0 6px}
.toc .m{min-width:46px;font-size:10px;line-height:1.6}
.get{background:#2f6fde}.post{background:#1f9d55}.put{background:#c27c0e}.patch{background:#8a4fd6}.delete{background:#d23f3f}
.resp{border-left:3px solid var(--line);padding:2px 0 2px 12px;margin:10px 0}.resp>p:first-of-type{display:inline}
.status{font:700 13px ui-monospace,Menlo,monospace;margin-right:8px}.s2,.s1{color:#1f9d55}.s3{color:#2f6fde}.s4{color:#c27c0e}.s5{color:#d23f3f}
.req{color:#d23f3f;margin-left:2px}.opt,.constraints{color:var(--muted);font-size:12px}
.media{margin:8px 0 4px}.example summary{cursor:pointer;color:var(--accent);font-size:14px}
@media (max-width:800px){body{display:block}.toc{position:static;height:auto;width:auto;border-right:0;border-bottom:1px solid var(--line)}main{padding:16px}}
"#;

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn inline_escapes_and_formats() {
        assert_eq!(inline("a <b> & `x<y>` **gras**"), "a &lt;b&gt; &amp; <code>x&lt;y&gt;</code> <strong>gras</strong>");
        assert_eq!(inline("[doc](https://exemple.fr/a?b=1&c=2)"), "<a href=\"https://exemple.fr/a?b=1&amp;c=2\">doc</a>");
        assert_eq!(inline("[x](javascript:alert(1))"), "[x](javascript:alert(1))");
        assert_eq!(inline("seul ` et ** restent"), "seul ` et ** restent");
        assert_eq!(inline("« é » ✨"), "« é » ✨");
    }

    #[test]
    fn markdown_blocks() {
        let text = "Un\ndeux\n\n- a\n- b `c`\n  suite\n\n1. un\n2. deux\n\n```\n<pre>\n```\n## Titre";
        assert_eq!(
            markdown(text),
            "<p>Un deux</p><ul><li>a</li><li>b <code>c</code> suite</li></ul><ol><li>un</li><li>deux</li></ol>\
             <pre><code>&lt;pre&gt;</code></pre><h3>Titre</h3>"
        );
    }

    #[test]
    fn anchors_are_ascii() {
        assert_eq!(tag_anchor("Santé"), "tag-sante");
        assert_eq!(tag_anchor("Commandes et rappels"), "tag-commandes-et-rappels");
    }
}
