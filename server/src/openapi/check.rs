//! Keeps the API description honest beyond what the derive guarantees. The committed `contract/openapi.json` is the
//! generated one; every route goes through `routes!` (so it is described); every example (the fixtures, whose shape
//! `server/tests/contract_test.rs` checks against real answers) validates against the schema of the response it
//! illustrates. The validator reads each object schema with `properties` as closed: a key the description does not
//! list fails, so a field the derive misses (a `json!`, a `skip`) cannot go unnoticed.

use std::{collections::BTreeMap, collections::BTreeSet, path::Path};

use serde_json::{Map, Value};

use super::{bundle, description, render, FIXTURES};
use crate::error::{AppError, ErrorCode};

const COMMITTED: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../contract/openapi.json");

fn spec() -> Value {
    description()
}

/// Schema keywords the validator understands; the annotations it skips are listed apart. Any other keyword fails
/// `the_schemas_use_known_keywords`, so nothing in the description goes unchecked by accident.
const VALIDATED: [&str; 17] = [
    "$ref", "type", "const", "enum", "format", "properties", "required", "additionalProperties", "items", "minItems", "maxItems",
    "minimum", "maximum", "oneOf", "anyOf", "allOf", "propertyNames",
];
const ANNOTATIONS: [&str; 5] = ["description", "title", "default", "deprecated", "discriminator"];
const FORMATS: [&str; 7] = ["uuid", "date-time", "int64", "int32", "uint64", "uint32", "binary"];

struct Validator<'a> {
    schemas: &'a Map<String, Value>,
}

impl Validator<'_> {
    fn errors(&self, schema: &Value, value: &Value) -> Vec<String> {
        let mut errors = Vec::new();
        self.check(schema, value, "$", &mut errors);
        errors
    }

    fn resolve<'s>(&'s self, schema: &'s Value) -> Option<&'s Value> {
        match schema["$ref"].as_str() {
            Some(target) => self.schemas.get(target.strip_prefix("#/components/schemas/").unwrap_or(target)),
            None => Some(schema),
        }
    }

    /// `allOf` (a `#[serde(flatten)]`) as one object: the union of the parts' properties and required fields, still
    /// closed as a whole.
    fn merge_all_of(&self, parts: &[Value], at: &str, errors: &mut Vec<String>) -> Value {
        let (mut properties, mut required) = (Map::new(), Vec::new());
        for part in parts {
            let Some(part) = self.resolve(part) else {
                errors.push(format!("{at}: unknown schema {}", part["$ref"]));
                continue;
            };
            let part = match part["allOf"].as_array() {
                Some(nested) => self.merge_all_of(nested, at, errors),
                None => part.clone(),
            };
            properties.extend(part["properties"].as_object().cloned().unwrap_or_default());
            required.extend(part["required"].as_array().cloned().unwrap_or_default());
        }
        serde_json::json!({ "type": "object", "properties": properties, "required": required })
    }

    fn check(&self, schema: &Value, value: &Value, at: &str, errors: &mut Vec<String>) {
        if let Some(target) = schema["$ref"].as_str() {
            match self.resolve(schema) {
                Some(target) => self.check(target, value, at, errors),
                None => errors.push(format!("{at}: unknown schema {target}")),
            }
        }
        if let Some(parts) = schema["allOf"].as_array() {
            let merged = self.merge_all_of(parts, at, errors);
            self.check(&merged, value, at, errors);
        }
        if let Some(types) = types(schema) {
            if !types.iter().any(|t| has_type(value, t)) {
                errors.push(format!("{at}: {} is not {}", kind(value), types.join(" or ")));
                return;
            }
        }
        if let Some(expected) = schema.get("const") {
            if value != expected {
                errors.push(format!("{at}: {value} is not {expected}"));
            }
        }
        if let Some(values) = schema["enum"].as_array() {
            if !values.contains(value) {
                errors.push(format!("{at}: {value} is not one of {}", Value::Array(values.clone())));
            }
        }
        if let (Some(format), Some(text)) = (schema["format"].as_str(), value.as_str()) {
            let ok = match format {
                // Lowercase hyphenated, as the server writes them.
                "uuid" => uuid::Uuid::parse_str(text).is_ok_and(|id| id.hyphenated().to_string() == text),
                "date-time" => time::OffsetDateTime::parse(text, &time::format_description::well_known::Rfc3339).is_ok(),
                _ => true,
            };
            if !ok {
                errors.push(format!("{at}: {text:?} is not a {format}"));
            }
        }
        if let Some(n) = value.as_f64() {
            if schema["minimum"].as_f64().is_some_and(|min| n < min) || schema["maximum"].as_f64().is_some_and(|max| n > max) {
                errors.push(format!("{at}: {n} is out of bounds"));
            }
        }
        if let Some(items) = value.as_array() {
            if schema["minItems"].as_u64().is_some_and(|min| (items.len() as u64) < min)
                || schema["maxItems"].as_u64().is_some_and(|max| (items.len() as u64) > max)
            {
                errors.push(format!("{at}: {} items is out of bounds", items.len()));
            }
            if let Some(item_schema) = schema.get("items") {
                for (i, item) in items.iter().enumerate() {
                    self.check(item_schema, item, &format!("{at}[{i}]"), errors);
                }
            }
        }
        if let Some(fields) = value.as_object() {
            self.check_object(schema, fields, at, errors);
        }
        if let Some(alternatives) = schema["oneOf"].as_array() {
            let matching = alternatives.iter().filter(|a| self.errors(a, value).is_empty()).count();
            if matching != 1 {
                errors.push(format!("{at}: matches {matching} of the oneOf alternatives instead of 1"));
            }
        }
        if let Some(alternatives) = schema["anyOf"].as_array() {
            if !alternatives.iter().any(|a| self.errors(a, value).is_empty()) {
                errors.push(format!("{at}: matches none of the anyOf alternatives"));
            }
        }
    }

    fn check_object(&self, schema: &Value, fields: &Map<String, Value>, at: &str, errors: &mut Vec<String>) {
        if let Some(names) = schema.get("propertyNames") {
            for name in fields.keys() {
                self.check(names, &Value::String(name.clone()), &format!("{at} key {name:?}"), errors);
            }
        }
        for name in schema["required"].as_array().into_iter().flatten().filter_map(Value::as_str) {
            if !fields.contains_key(name) {
                errors.push(format!("{at}.{name}: required, missing"));
            }
        }
        let Some(properties) = schema["properties"].as_object() else { return };
        for (name, field) in fields {
            match (properties.get(name), &schema["additionalProperties"]) {
                (Some(property), _) => self.check(property, field, &format!("{at}.{name}"), errors),
                (None, Value::Bool(true)) => {}
                (None, extra @ Value::Object(_)) => self.check(extra, field, &format!("{at}.{name}"), errors),
                (None, _) => errors.push(format!("{at}.{name}: not in the description")),
            }
        }
    }
}

fn types(schema: &Value) -> Option<Vec<&str>> {
    match &schema["type"] {
        Value::String(t) => Some(vec![t.as_str()]),
        Value::Array(ts) => Some(ts.iter().filter_map(Value::as_str).collect()),
        _ => None,
    }
}

fn has_type(value: &Value, t: &str) -> bool {
    match t {
        "object" => value.is_object(),
        "array" => value.is_array(),
        "string" => value.is_string(),
        "boolean" => value.is_boolean(),
        "null" => value.is_null(),
        "number" => value.is_number(),
        "integer" => value.is_i64() || value.is_u64() || value.as_f64().is_some_and(|n| n.fract() == 0.0),
        _ => false,
    }
}

fn kind(value: &Value) -> &'static str {
    match value {
        Value::Null => "null",
        Value::Bool(_) => "a boolean",
        Value::Number(_) => "a number",
        Value::String(_) => "a string",
        Value::Array(_) => "an array",
        Value::Object(_) => "an object",
    }
}

/// Every schema object of the description: components, parameters and bodies, and what they contain.
fn walk_schemas<'a>(schema: &'a Value, at: String, out: &mut Vec<(String, &'a Value)>) {
    out.push((at.clone(), schema));
    for (name, property) in schema["properties"].as_object().into_iter().flatten() {
        walk_schemas(property, format!("{at}.properties.{name}"), out);
    }
    for key in ["items", "additionalProperties"] {
        if schema[key].is_object() {
            walk_schemas(&schema[key], format!("{at}.{key}"), out);
        }
    }
    for key in ["oneOf", "anyOf", "allOf"] {
        for (i, alternative) in schema[key].as_array().into_iter().flatten().enumerate() {
            walk_schemas(alternative, format!("{at}.{key}[{i}]"), out);
        }
    }
}

fn all_schemas(spec: &Value) -> Vec<(String, &Value)> {
    let mut out = Vec::new();
    for (name, schema) in spec["components"]["schemas"].as_object().unwrap() {
        walk_schemas(schema, format!("schemas.{name}"), &mut out);
    }
    for (name, param) in spec["components"]["parameters"].as_object().into_iter().flatten() {
        walk_schemas(&param["schema"], format!("parameters.{name}"), &mut out);
    }
    for (path, method, op) in render::operations(spec) {
        let at = format!("{method} {path}");
        for (i, param) in op["parameters"].as_array().into_iter().flatten().enumerate() {
            if param.get("schema").is_some() {
                walk_schemas(&param["schema"], format!("{at} parameter {i}"), &mut out);
            }
        }
        for (content, media) in media_types(op) {
            walk_schemas(&media["schema"], format!("{at} {content}"), &mut out);
        }
    }
    out
}

/// The request body and response bodies of an operation, with where they are.
fn media_types(op: &Value) -> Vec<(String, &Value)> {
    let mut out = Vec::new();
    for (content_type, media) in op["requestBody"]["content"].as_object().into_iter().flatten() {
        out.push((format!("request {content_type}"), media));
    }
    for (status, response) in op["responses"].as_object().into_iter().flatten() {
        for (content_type, media) in response["content"].as_object().into_iter().flatten() {
            out.push((format!("{status} {content_type}"), media));
        }
    }
    out
}

fn collect_rust_files(dir: &Path, out: &mut Vec<std::path::PathBuf>) {
    for entry in std::fs::read_dir(dir).unwrap() {
        let path = entry.unwrap().path();
        if path.is_dir() {
            collect_rust_files(&path, out);
        } else if path.extension().is_some_and(|e| e == "rs") {
            out.push(path);
        }
    }
}

/// `UPDATE_OPENAPI=1 cargo test --lib openapi` rewrites the committed file.
#[test]
fn the_committed_description_is_the_generated_one() {
    let generated = serde_json::to_string_pretty(&spec()).unwrap() + "\n";
    if std::env::var_os("UPDATE_OPENAPI").is_some() {
        std::fs::write(COMMITTED, &generated).unwrap();
    }
    let committed = std::fs::read_to_string(COMMITTED).unwrap_or_default();
    assert!(
        committed == generated,
        "contract/openapi.json is out of date: run `UPDATE_OPENAPI=1 cargo test --lib openapi` in server/ and commit it"
    );
}

/// A route added with axum's `.route(…)` would be served without being described: every route goes through `routes!`.
#[test]
fn every_route_is_described() {
    let mut files = Vec::new();
    collect_rust_files(&Path::new(env!("CARGO_MANIFEST_DIR")).join("src"), &mut files);
    let mut undescribed = Vec::new();
    // This file names `.route(` itself.
    for file in files.into_iter().filter(|f| !f.ends_with("openapi/check.rs")) {
        let text = std::fs::read_to_string(&file).unwrap();
        // Test code (after `#[cfg(test)]`) serves fake sites, not the API.
        let code = text.split("#[cfg(test)]").next().unwrap();
        for (i, line) in code.lines().enumerate() {
            if line.contains(".route(") || line.contains(".route_service(") || line.contains(".nest(") {
                undescribed.push(format!("{}:{}: {}", file.display(), i + 1, line.trim()));
            }
        }
    }
    assert!(undescribed.is_empty(), "routes outside `routes!` (undescribed):\n{}", undescribed.join("\n"));
}

/// utoipa describes an `Option` as nullable. A field serde leaves out when it is `None` is never `null`: it says so
/// with `#[schema(nullable = false)]`, or a client typed from the description accepts a `null` the server never sends
/// (and one typed by hand without it fails to compile against it). A field read with `double_option` (absent, `null`,
/// or a value) keeps its `null`.
#[test]
fn an_omitted_field_is_not_described_as_null() {
    let mut files = Vec::new();
    collect_rust_files(&Path::new(env!("CARGO_MANIFEST_DIR")).join("src"), &mut files);
    let mut wrong = Vec::new();
    for file in files {
        let text = std::fs::read_to_string(&file).unwrap();
        for (at, _) in text.match_indices("ToSchema)]") {
            let rest = &text[at..];
            let Some(open) = rest.find(" {\n") else { continue };
            if !rest[..open].contains("pub struct ") {
                continue;
            }
            let body = &rest[open + 3..rest[open..].find("\n}").map_or(rest.len(), |i| open + i)];
            let mut attributes = String::new();
            for line in body.lines().map(str::trim) {
                if line.starts_with("#[") || line.starts_with("///") {
                    attributes.push_str(line);
                    continue;
                }
                if attributes.contains(r#"skip_serializing_if = "Option::is_none""#)
                    && !attributes.contains("double_option")
                    && !attributes.contains("nullable = false")
                {
                    wrong.push(format!("{}: {line}", file.display()));
                }
                attributes.clear();
            }
        }
    }
    assert!(wrong.is_empty(), "left out when None, but described as nullable (add `#[schema(nullable = false)]`):\n{}", wrong.join("\n"));
}

/// utoipa reads path parameters and request bodies from a handler's extractors, but not its `Query<T>`: each one must
/// be named in `params(…)`, or its parameters go undescribed.
#[test]
fn every_query_is_described() {
    let mut files = Vec::new();
    collect_rust_files(&Path::new(env!("CARGO_MANIFEST_DIR")).join("src"), &mut files);
    let mut missing = Vec::new();
    for file in files {
        let text = std::fs::read_to_string(&file).unwrap();
        for (at, _) in text.match_indices("#[utoipa::path(") {
            let rest = &text[at..];
            let Some(fn_at) = rest.find("pub async fn ") else { continue };
            let attribute = &rest[..fn_at];
            let signature = &rest[fn_at..rest[fn_at..].find('{').map_or(rest.len(), |i| fn_at + i)];
            for (q, _) in signature.match_indices("Query<") {
                let ty: String = signature[q + 6..].chars().take_while(|c| c.is_alphanumeric() || *c == '_').collect();
                if ty != "HashMap" && !attribute.contains(&ty) {
                    missing.push(format!("{}: {ty} is not in params(…)", file.display()));
                }
            }
        }
    }
    assert!(missing.is_empty(), "{}", missing.join("\n"));
}

#[test]
fn every_fixture_illustrates_a_body_and_matches_its_schema() {
    let spec = spec();
    let validator = Validator { schemas: spec["components"]["schemas"].as_object().unwrap() };
    let examples = spec["components"]["examples"].as_object().unwrap();

    let mut by_fixture: BTreeMap<&str, Vec<&str>> = BTreeMap::new();
    for (name, example) in examples {
        let path = example["externalValue"].as_str().unwrap_or_else(|| panic!("example {name}: no externalValue"));
        let file = path.strip_prefix("fixtures/").unwrap_or_else(|| panic!("example {name}: {path} is not in fixtures/"));
        assert!(super::fixture(file).is_some(), "example {name}: no contract/fixtures/{file}");
        by_fixture.entry(file).or_default().push(name);
    }
    for (file, _) in FIXTURES {
        assert_eq!(by_fixture.get(file).map(Vec::len), Some(1), "contract/fixtures/{file} needs exactly one example in contract/openapi.json");
    }

    let mut used = BTreeSet::new();
    let mut problems = Vec::new();
    for (path, method, op) in render::operations(&spec) {
        for (at, media) in media_types(op) {
            let schema = &media["schema"];
            let json = at.contains("json");
            if let Some(example) = media.get("example") {
                for e in validator.errors(schema, example) {
                    problems.push(format!("{method} {path} {at} example: {e}"));
                }
            }
            for (key, example) in media["examples"].as_object().into_iter().flatten() {
                let name = example["$ref"].as_str().and_then(|r| r.strip_prefix("#/components/examples/")).unwrap_or(key);
                let file = examples.get(name).and_then(|e| e["externalValue"].as_str()).unwrap_or_else(|| panic!("{method} {path}: no example {name}"));
                used.insert(name.to_string());
                if !json {
                    continue;
                }
                let text = super::fixture(file.trim_start_matches("fixtures/")).unwrap();
                let value: Value = serde_json::from_str(text).unwrap_or_else(|e| panic!("{file}: {e}"));
                for e in validator.errors(schema, &value) {
                    problems.push(format!("{method} {path} {at}, {file}: {e}"));
                }
            }
        }
    }
    assert!(problems.is_empty(), "examples that do not match their schema:\n{}", problems.join("\n"));
    let unused: Vec<&String> = examples.keys().filter(|name| !used.contains(*name)).collect();
    assert!(unused.is_empty(), "examples no body uses: {unused:?}");
}

#[test]
fn the_validator_reads_objects_as_closed() {
    let spec = spec();
    let validator = Validator { schemas: spec["components"]["schemas"].as_object().unwrap() };
    let user = serde_json::from_str::<Value>(super::fixture("user.json").unwrap()).unwrap();
    // `user.json` is me (`MeDto`): my `UserDto` and `server_admin`.
    let schema = serde_json::json!({"$ref": "#/components/schemas/MeDto"});
    assert!(validator.errors(&schema, &user).is_empty());

    let mut extra = user.clone();
    extra["nickname"] = "Lélé".into();
    assert_eq!(validator.errors(&schema, &extra), ["$.nickname: not in the description"]);
    let mut missing = user.clone();
    missing.as_object_mut().unwrap().remove("deleted");
    assert_eq!(validator.errors(&schema, &missing), ["$.deleted: required, missing"]);
    let mut wrong = user;
    wrong["kind"] = "robot".into();
    wrong["id"] = "8A1F7C2E-3B4D-4E5F-9A6B-7C8D9E0F1A2B".into();
    assert_eq!(validator.errors(&schema, &wrong).len(), 2);
}

#[test]
fn the_schemas_use_known_keywords() {
    let spec = spec();
    let mut problems = Vec::new();
    for (at, schema) in all_schemas(&spec) {
        let Some(fields) = schema.as_object() else {
            problems.push(format!("{at}: not an object"));
            continue;
        };
        for key in fields.keys() {
            if !VALIDATED.contains(&key.as_str()) && !ANNOTATIONS.contains(&key.as_str()) && !key.starts_with("x-") {
                problems.push(format!("{at}: keyword {key} is not checked by the tests"));
            }
        }
        if let Some(format) = schema["format"].as_str() {
            if !FORMATS.contains(&format) {
                problems.push(format!("{at}: format {format} is not checked by the tests"));
            }
        }
        if let Some(required) = schema["required"].as_array() {
            for name in required.iter().filter_map(Value::as_str) {
                if schema["properties"].get(name).is_none() {
                    problems.push(format!("{at}: required {name} is not a property"));
                }
            }
        }
    }
    assert!(problems.is_empty(), "{}", problems.join("\n"));
}

#[test]
fn every_reference_resolves() {
    let spec = spec();
    let mut problems = Vec::new();
    fn walk(spec: &Value, value: &Value, problems: &mut Vec<String>) {
        match value {
            Value::Object(fields) => {
                if let Some(Value::String(target)) = fields.get("$ref") {
                    let found = target.strip_prefix('#').and_then(|p| spec.pointer(p)).is_some();
                    if !found {
                        problems.push(target.clone());
                    }
                }
                fields.values().for_each(|v| walk(spec, v, problems));
            }
            Value::Array(items) => items.iter().for_each(|v| walk(spec, v, problems)),
            _ => {}
        }
    }
    walk(&spec, &spec, &mut problems);
    assert!(problems.is_empty(), "references to nothing: {problems:?}");
}

#[test]
fn the_error_codes_are_the_servers() {
    let spec = spec();
    let codes = &spec["components"]["schemas"]["ErrorCode"];
    let described: Vec<&str> = codes["enum"].as_array().unwrap().iter().map(|v| v.as_str().unwrap()).collect();
    let served: Vec<String> = ErrorCode::ALL.iter().map(|c| serde_json::to_value(c).unwrap().as_str().unwrap().to_string()).collect();
    assert_eq!(described, served, "ErrorCode in contract/openapi.json, in the order of ErrorCode::ALL");
    for code in ErrorCode::ALL {
        let name = serde_json::to_value(code).unwrap();
        let name = name.as_str().unwrap();
        assert_eq!(codes["x-http-status"][name].as_u64(), Some(AppError::new(code, "").status().as_u16() as u64), "status of {name}");
    }
}

#[test]
fn every_operation_is_complete() {
    let spec = spec();
    let tags: BTreeSet<&str> = spec["tags"].as_array().unwrap().iter().map(|t| t["name"].as_str().unwrap()).collect();
    let mut ids = BTreeSet::new();
    for (path, method, op) in render::operations(&spec) {
        let at = format!("{method} {path}");
        let id = op["operationId"].as_str().unwrap_or_else(|| panic!("{at}: no operationId"));
        assert!(ids.insert(id), "{at}: operationId {id} used twice");
        assert!(op["summary"].as_str().is_some_and(|s| !s.is_empty()), "{at}: no summary");
        let tag = op["tags"][0].as_str().unwrap_or_else(|| panic!("{at}: no tag"));
        assert!(tags.contains(tag), "{at}: tag {tag} is not declared");
        assert!(op["tags"].as_array().unwrap().len() == 1, "{at}: one tag per operation");
        let success = op["responses"].as_object().unwrap().keys().any(|s| s.starts_with('2') || s.starts_with('1') || s.starts_with('3'));
        assert!(success, "{at}: no success response");

        let in_path: BTreeSet<&str> = path.split('{').skip(1).map(|s| s.split('}').next().unwrap()).collect();
        let params: Vec<&Value> = op["parameters"]
            .as_array()
            .into_iter()
            .flatten()
            .map(|p| p["$ref"].as_str().and_then(|r| spec.pointer(&r[1..])).unwrap_or(p))
            .collect();
        let declared: BTreeSet<&str> = params.iter().filter(|p| p["in"] == "path").map(|p| p["name"].as_str().unwrap()).collect();
        assert_eq!(in_path, declared, "{at}: path parameters");
        for param in params {
            assert!(param["description"].as_str().is_some_and(|d| !d.is_empty()), "{at}: parameter {} has no description", param["name"]);
        }
    }
}

#[test]
fn the_served_document_holds_the_examples_and_this_server() {
    let served = bundle(spec(), "https://chat.example.com/").unwrap();
    assert_eq!(served["servers"], serde_json::json!([{ "url": "https://chat.example.com" }]));
    assert_eq!(served["info"]["x-server-version"], crate::health::BUILD_ID);
    for (name, example) in served["components"]["examples"].as_object().unwrap() {
        assert!(example.get("externalValue").is_none() && example.get("value").is_some(), "example {name}");
    }
    assert_eq!(served["components"]["examples"]["read"]["value"], serde_json::json!({ "seq": 4 }));
    assert!(served["components"]["examples"]["bijou_feed"]["value"].as_str().unwrap().starts_with("BEGIN:VCALENDAR"));
}

#[test]
fn the_page_shows_everything_and_links_nowhere_dead() {
    let spec = bundle(spec(), "https://chat.example.com").unwrap();
    let html = render::page(&spec);
    let ids: BTreeSet<&str> = html.match_indices(" id=\"").map(|(i, _)| html[i + 5..].split('"').next().unwrap()).collect();
    for (path, method, op) in render::operations(&spec) {
        assert!(ids.contains(render::op_anchor(op).as_str()), "{method} {path} is not on the page");
    }
    for name in spec["components"]["schemas"].as_object().unwrap().keys() {
        assert!(ids.contains(format!("schema-{name}").as_str()), "schema {name} is not on the page");
    }
    let dead: Vec<&str> = html
        .match_indices("href=\"#")
        .map(|(i, _)| html[i + 7..].split('"').next().unwrap())
        .filter(|target| !ids.contains(target))
        .collect();
    assert!(dead.is_empty(), "links to nothing: {dead:?}");
    assert!(!html.contains("<script"), "no script on the page");
    assert!(html.contains("<code>https://chat.example.com</code>"));
}
