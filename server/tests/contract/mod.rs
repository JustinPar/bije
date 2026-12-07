//! The API contract shared with the apps: `contract/fixtures/*.json` at the repo root.
//! A fixture is an example of a JSON the apps read. These helpers check that a real server answer has the
//! same shape: same keys, same JSON types. Values are not compared.
#![allow(dead_code)]

use std::path::PathBuf;

use serde_json::Value;

pub fn fixtures_dir() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../contract/fixtures")
}

pub fn fixture(name: &str) -> Value {
    let path = fixtures_dir().join(format!("{name}.json"));
    let text = std::fs::read_to_string(&path).unwrap_or_else(|e| panic!("read {}: {e}", path.display()));
    serde_json::from_str(&text).unwrap_or_else(|e| panic!("parse {}: {e}", path.display()))
}

/// Panics with every difference when `actual` (a server answer) no longer has the shape of the fixture.
pub fn assert_matches_fixture(name: &str, actual: &Value) {
    let problems = shape_mismatches(&fixture(name), actual);
    assert!(
        problems.is_empty(),
        "contract/fixtures/{name}.json no longer matches the server:\n  {}\nserver answer: {actual:#}",
        problems.join("\n  ")
    );
}

/// Differences between the shape of `expected` (a fixture) and `actual` (what the server sent), one readable
/// line each, sorted. Empty when the shapes match.
///
/// - `null` on either side matches anything (nullable fields);
/// - objects must have exactly the same keys;
/// - numbers match numbers (integer or not), strings strings, booleans booleans;
/// - in an array whose expected items all have a `"type"` key (events, WebSocket frames), each expected item
///   (a variant) must match at least one actual item of its type, and each actual item must have a `type` and
///   match one variant of that type exactly;
/// - in any other array, each expected item must match each actual item; an empty side proves nothing.
pub fn shape_mismatches(expected: &Value, actual: &Value) -> Vec<String> {
    let mut out = Vec::new();
    compare("$", expected, actual, &mut out);
    out.sort();
    out.dedup();
    out
}

fn kind(v: &Value) -> &'static str {
    match v {
        Value::Null => "null",
        Value::Bool(_) => "boolean",
        Value::Number(_) => "number",
        Value::String(_) => "string",
        Value::Array(_) => "array",
        Value::Object(_) => "object",
    }
}

fn compare(path: &str, expected: &Value, actual: &Value, out: &mut Vec<String>) {
    match (expected, actual) {
        (Value::Null, _) | (_, Value::Null) => {}
        (Value::Object(e), Value::Object(a)) => {
            for key in e.keys().filter(|k| !a.contains_key(*k)) {
                out.push(format!("{path}.{key}: in the fixture, not sent by the server"));
            }
            for key in a.keys().filter(|k| !e.contains_key(*k)) {
                out.push(format!("{path}.{key}: sent by the server, missing from the fixture"));
            }
            for (key, value) in e {
                if let Some(other) = a.get(key) {
                    compare(&format!("{path}.{key}"), value, other, out);
                }
            }
        }
        (Value::Array(e), Value::Array(a)) => compare_arrays(path, e, a, out),
        _ if kind(expected) == kind(actual) => {}
        _ => out.push(format!("{path}: {} in the fixture, {} from the server", kind(expected), kind(actual))),
    }
}

fn matches(expected: &Value, actual: &Value) -> bool {
    let mut found = Vec::new();
    compare("$", expected, actual, &mut found);
    found.is_empty()
}

fn item_type(v: &Value) -> Option<&str> {
    v.get("type").and_then(Value::as_str)
}

fn compare_arrays(path: &str, expected: &[Value], actual: &[Value], out: &mut Vec<String>) {
    if expected.is_empty() || actual.is_empty() {
        return;
    }
    if expected.iter().all(|v| item_type(v).is_some()) {
        if actual.iter().any(|v| item_type(v).is_none()) {
            out.push(format!("{path}[]: item without a type, sent by the server"));
        }
        // Every variant of the fixture must be produced as is...
        for item in expected {
            let ty = item_type(item).unwrap_or_default();
            let mut candidates = actual.iter().filter(|v| item_type(v) == Some(ty)).peekable();
            if candidates.peek().is_none() {
                out.push(format!("{path}[type={ty}]: in the fixture, not produced by the test scenario"));
            } else if !candidates.any(|candidate| matches(item, candidate)) {
                out.push(format!("{path}[type={ty}]: a variant of the fixture is not produced by the test scenario"));
            }
        }
        // ...and every item the server sent must match one variant of its type exactly.
        for other in actual {
            let Some(ty) = item_type(other) else { continue };
            let item_path = format!("{path}[type={ty}]");
            let attempts: Vec<Vec<String>> = expected
                .iter()
                .filter(|v| item_type(v) == Some(ty))
                .map(|variant| {
                    let mut found = Vec::new();
                    compare(&item_path, variant, other, &mut found);
                    found
                })
                .collect();
            match attempts.iter().min_by_key(|found| found.len()) {
                None => out.push(format!("{item_path}: sent by the server, missing from the fixture")),
                Some(best) => out.extend(best.iter().cloned()),
            }
        }
        return;
    }
    let item_path = format!("{path}[]");
    for item in expected {
        for other in actual {
            compare(&item_path, item, other, out);
        }
    }
}
