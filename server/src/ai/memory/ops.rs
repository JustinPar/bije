//! The operations the model returns on a group's memory, checked before anything is applied (spec « Une mise à
//! jour »): one invalid operation rejects the whole answer. No database here.

use std::collections::HashSet;

use serde::Deserialize;
use serde_json::{json, Value};
use time::OffsetDateTime;
use uuid::Uuid;

/// Longest memory, in characters (Unicode scalars, after trimming).
pub const MAX_TEXT_CHARS: usize = 300;
/// Longest text cut down to `MAX_TEXT_CHARS` instead of rejected.
const MAX_CUT_CHARS: usize = 450;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord)]
pub enum Category {
    People,
    Topics,
    Dynamics,
}

impl Category {
    pub const ALL: [Category; 3] = [Category::People, Category::Topics, Category::Dynamics];

    pub fn as_str(self) -> &'static str {
        match self {
            Category::People => "people",
            Category::Topics => "topics",
            Category::Dynamics => "dynamics",
        }
    }

    pub fn parse(s: &str) -> Option<Category> {
        Category::ALL.into_iter().find(|c| c.as_str() == s)
    }
}

/// One memory as the server keeps it.
#[derive(Debug, Clone, PartialEq)]
pub struct Line {
    pub id: Uuid,
    pub category: Category,
    /// The person a `people` memory is about.
    pub subject: Option<Uuid>,
    pub text: String,
    pub sources: Vec<i64>,
    pub needs_review: bool,
    pub updated_at: OffsetDateTime,
}

/// A checked operation, lines and people translated back to ids.
#[derive(Debug, Clone, PartialEq)]
pub enum Op {
    Add { category: Category, subject: Option<Uuid>, text: String, sources: Vec<i64> },
    /// `sources` are added to the line's.
    Update { id: Uuid, text: String, sources: Vec<i64> },
    Delete { id: Uuid },
    /// The lines become the first one, with this text and every source.
    Merge { ids: Vec<Uuid>, text: String },
}

impl Op {
    /// The existing lines this operation names.
    pub fn ids(&self) -> Vec<Uuid> {
        match self {
            Op::Add { .. } => Vec::new(),
            Op::Update { id, .. } | Op::Delete { id } => vec![*id],
            Op::Merge { ids, .. } => ids.clone(),
        }
    }

    /// The messages this operation cites.
    pub fn cited(&self) -> Vec<i64> {
        match self {
            Op::Add { sources, .. } | Op::Update { sources, .. } => sources.clone(),
            Op::Delete { .. } | Op::Merge { .. } => Vec::new(),
        }
    }

    /// The operation without the `gone` messages as sources, and whether any was removed. None when an add or
    /// update cited messages and all of them are gone (deletes and merges are never dropped: a merge takes its
    /// lines' sources). An update that cites nothing new is kept: it rewrites the line on its own sources.
    pub fn without_sources(&self, gone: &HashSet<i64>) -> Option<(Op, bool)> {
        let keep = |sources: &[i64]| sources.iter().copied().filter(|s| !gone.contains(s)).collect::<Vec<_>>();
        let dropped = |sources: &[i64], kept: &[i64]| !sources.is_empty() && kept.is_empty();
        match self {
            Op::Add { category, subject, text, sources } => {
                let kept = keep(sources);
                let trimmed = kept.len() != sources.len();
                (!dropped(sources, &kept)).then(|| (Op::Add { category: *category, subject: *subject, text: text.clone(), sources: kept }, trimmed))
            }
            Op::Update { id, text, sources } => {
                let kept = keep(sources);
                let trimmed = kept.len() != sources.len();
                (!dropped(sources, &kept)).then(|| (Op::Update { id: *id, text: text.clone(), sources: kept }, trimmed))
            }
            Op::Delete { .. } | Op::Merge { .. } => Some((self.clone(), false)),
        }
    }
}

/// What the model was shown: lines numbered `#1`… in this order, people `m1`… in this order, and the messages it
/// may cite (read in this update and not excluded).
pub struct Shown<'a> {
    pub lines: &'a [Line],
    pub members: &'a [Uuid],
    pub citable: &'a HashSet<i64>,
}

#[derive(Debug, Clone, PartialEq, thiserror::Error)]
pub enum OpError {
    #[error("not the expected JSON: {0}")]
    Json(String),
    #[error("operation {index}: {reason}")]
    Invalid { index: usize, reason: String },
}

impl OpError {
    /// What went wrong, without any text of the answer: the only part of an error the app log may keep (a serde
    /// message or a reason can quote what the model wrote, that is what people said).
    pub fn kind(&self) -> &'static str {
        match self {
            OpError::Json(_) => "json",
            OpError::Invalid { .. } => "invalid",
        }
    }

    /// The operation at fault, for the log.
    pub fn index(&self) -> Option<usize> {
        match self {
            OpError::Json(_) => None,
            OpError::Invalid { index, .. } => Some(*index),
        }
    }
}

#[derive(Debug, Deserialize)]
struct RawOps {
    operations: Vec<RawOp>,
}

#[derive(Debug, Deserialize)]
struct RawOp {
    op: String,
    #[serde(default)]
    category: Option<String>,
    #[serde(default)]
    subject: Option<String>,
    #[serde(default)]
    text: Option<String>,
    #[serde(default)]
    sources: Option<Vec<i64>>,
    #[serde(default)]
    line: Option<i64>,
    #[serde(default)]
    lines: Option<Vec<i64>>,
}

/// The answer without a Markdown fence around it (some models add one despite `format`).
pub(crate) fn unfenced(content: &str) -> &str {
    let t = content.trim();
    let Some(rest) = t.strip_prefix("```") else { return t };
    let rest = rest.strip_prefix("json").unwrap_or(rest);
    rest.strip_suffix("```").unwrap_or(rest).trim()
}

/// Parses and checks an update answer `{"operations": [...]}`.
pub fn parse_update(content: &str, shown: &Shown) -> Result<Vec<Op>, OpError> {
    let raw: RawOps = serde_json::from_str(unfenced(content)).map_err(|e| OpError::Json(e.to_string()))?;
    let mut touched = HashSet::new();
    raw.operations.into_iter().enumerate().map(|(index, op)| check(index, op, shown, &mut touched)).collect()
}

/// A purge answer: `merge` and `delete` only, on the lines shown.
pub fn parse_purge(content: &str, shown: &Shown) -> Result<Vec<Op>, OpError> {
    let ops = parse_update(content, shown)?;
    match ops.iter().position(|op| matches!(op, Op::Add { .. } | Op::Update { .. })) {
        Some(index) => Err(OpError::Invalid { index, reason: "a purge only merges and deletes".into() }),
        None => Ok(ops),
    }
}

/// A forget answer `{"lines": [n, …]}`: the ids of the lines named, each once. An unknown number is an error.
pub fn parse_forget(content: &str, lines: &[Line]) -> Result<Vec<Uuid>, OpError> {
    #[derive(Deserialize)]
    struct Raw {
        lines: Vec<i64>,
    }
    let raw: Raw = serde_json::from_str(unfenced(content)).map_err(|e| OpError::Json(e.to_string()))?;
    let mut out = Vec::new();
    for (index, n) in raw.lines.into_iter().enumerate() {
        let id = line_id(n, lines).ok_or_else(|| OpError::Invalid { index, reason: format!("no line #{n}") })?;
        if !out.contains(&id) {
            out.push(id);
        }
    }
    Ok(out)
}

fn line_id(n: i64, lines: &[Line]) -> Option<Uuid> {
    usize::try_from(n).ok().filter(|&n| n >= 1).and_then(|n| lines.get(n - 1)).map(|l| l.id)
}

fn check(index: usize, op: RawOp, shown: &Shown, touched: &mut HashSet<Uuid>) -> Result<Op, OpError> {
    let bad = |reason: &str| OpError::Invalid { index, reason: reason.to_string() };
    let line = |n: Option<i64>| -> Result<Uuid, OpError> {
        let n = n.ok_or_else(|| bad("line is missing"))?;
        line_id(n, shown.lines).ok_or_else(|| bad(&format!("no line #{n}")))
    };
    let checked = match op.op.as_str() {
        "add" => {
            let category = op.category.as_deref().and_then(Category::parse).ok_or_else(|| bad("unknown category"))?;
            let subject = match (category, op.subject.as_deref().map(str::trim).filter(|s| !s.is_empty())) {
                (Category::People, Some(short)) => Some(member(short, shown.members).ok_or_else(|| bad(&format!("{short} is not a member")))?),
                (Category::People, None) => return Err(bad("people needs a subject")),
                (_, Some(_)) => return Err(bad("only people has a subject")),
                (_, None) => None,
            };
            let sources = sources(op.sources, shown.citable);
            if sources.is_empty() {
                return Err(bad("add needs a source"));
            }
            Op::Add { category, subject, text: text(op.text).map_err(|r| bad(&r))?, sources }
        }
        "update" => Op::Update {
            id: line(op.line)?,
            text: text(op.text).map_err(|r| bad(&r))?,
            sources: sources(op.sources, shown.citable),
        },
        "delete" => Op::Delete { id: line(op.line)? },
        "merge" => {
            let ids = op.lines.unwrap_or_default().into_iter().map(|n| line(Some(n))).collect::<Result<Vec<_>, _>>()?;
            if ids.len() < 2 || ids.iter().collect::<HashSet<_>>().len() != ids.len() {
                return Err(bad("merge needs two distinct lines or more"));
            }
            let of = |id: &Uuid| shown.lines.iter().find(|l| l.id == *id).map(|l| (l.category, l.subject));
            if ids.iter().any(|id| of(id) != of(&ids[0])) {
                return Err(bad("merged lines must share a category and a person"));
            }
            Op::Merge { ids, text: text(op.text).map_err(|r| bad(&r))? }
        }
        other => return Err(bad(&format!("unknown op {other}"))),
    };
    for id in checked.ids() {
        if !touched.insert(id) {
            return Err(bad("a line is named by two operations"));
        }
    }
    Ok(checked)
}

/// A text a little over `MAX_TEXT_CHARS` (up to `MAX_CUT_CHARS`) is cut at a word and ends with `…`, the rest of
/// the answer being sound; a longer one is a runaway answer and rejected.
fn text(value: Option<String>) -> Result<String, String> {
    let t = value.as_deref().map(str::trim).unwrap_or("");
    if t.is_empty() {
        return Err("text is empty".into());
    }
    let len = t.chars().count();
    if len <= MAX_TEXT_CHARS {
        return Ok(t.to_string());
    }
    if len > MAX_CUT_CHARS {
        return Err(format!("text exceeds {MAX_TEXT_CHARS} characters"));
    }
    // Room for the ellipsis; back to the last space so no word is cut.
    let head: String = t.chars().take(MAX_TEXT_CHARS - 1).collect();
    let head = match head.rfind(char::is_whitespace) {
        Some(i) if i > 0 => &head[..i],
        _ => head.as_str(),
    };
    let head = head.trim_end_matches(|c: char| c.is_whitespace() || matches!(c, ',' | ';' | ':' | '.' | '-' | '('));
    Ok(format!("{head}…"))
}

/// The cited seqs, sorted, once each. A seq the model may not cite (outside this block, or excluded after a forget)
/// is left out rather than failing the answer: the model never saw anything of it (an excluded message is shown as
/// « (message exclu de la mémoire) »), so the text cannot come from it, and it is never stored.
fn sources(value: Option<Vec<i64>>, citable: &HashSet<i64>) -> Vec<i64> {
    let mut out: Vec<i64> = value.unwrap_or_default().into_iter().filter(|s| citable.contains(s)).collect();
    out.sort_unstable();
    out.dedup();
    out
}

/// `m3` → the third member shown.
fn member(short: &str, members: &[Uuid]) -> Option<Uuid> {
    let n: usize = short.strip_prefix('m')?.parse().ok()?;
    n.checked_sub(1).and_then(|i| members.get(i)).copied()
}

/// One object shape per operation, every field required, `op` first. Ollama turns the schema into a grammar that
/// writes the fields in the schema's key order (kept by serde_json's `preserve_order`). With one shape where all
/// but `op` were optional, and keys sorted (`sources` before `subject` and `text`), gemma skipped `sources`, could
/// not come back to it after `text`, and wrote the seqs inside the text: every add was rejected ("add needs a
/// source"). With `op` after `category` or `line`, it stopped choosing updates and added duplicates.
fn variant(op: &str, members: usize) -> Vec<Value> {
    let seqs = |min: usize| json!({ "type": "array", "items": { "type": "integer" }, "minItems": min });
    let line = json!({ "type": "integer", "minimum": 1 });
    let text = json!({ "type": "string", "minLength": 1 });
    let object = |properties: Value| {
        let required: Vec<String> = properties.as_object().map(|p| p.keys().cloned().collect()).unwrap_or_default();
        json!({ "type": "object", "properties": properties, "required": required })
    };
    match op {
        "add" => {
            let mut out = Vec::new();
            if members > 0 {
                let subjects: Vec<String> = (1..=members).map(|i| format!("m{i}")).collect();
                out.push(object(json!({
                    "op": { "const": "add" },
                    "category": { "const": "people" },
                    "subject": { "type": "string", "enum": subjects },
                    "text": text,
                    "sources": seqs(1),
                })));
            }
            out.push(object(json!({
                "op": { "const": "add" },
                "category": { "type": "string", "enum": ["topics", "dynamics"] },
                "text": text,
                "sources": seqs(1),
            })));
            out
        }
        "update" => vec![object(json!({ "op": { "const": "update" }, "line": line, "text": text, "sources": seqs(0) }))],
        "delete" => vec![object(json!({ "op": { "const": "delete" }, "line": line }))],
        "merge" => vec![object(json!({ "op": { "const": "merge" }, "lines": { "type": "array", "items": line, "minItems": 2 }, "text": text }))],
        other => unreachable!("no operation {other}"),
    }
}

fn ops_schema(allowed: &[&str], members: usize) -> Value {
    let variants: Vec<Value> = allowed.iter().flat_map(|op| variant(op, members)).collect();
    json!({
        "type": "object",
        "properties": { "operations": { "type": "array", "items": { "anyOf": variants } } },
        "required": ["operations"]
    })
}

/// Ollama `format` of an update answer, for a group of `members` people shown `m1`… (`subject` is one of them).
pub fn update_schema(members: usize) -> Value {
    ops_schema(&["add", "update", "delete", "merge"], members)
}

/// Ollama `format` of a purge answer.
pub fn purge_schema() -> Value {
    ops_schema(&["merge", "delete"], 0)
}

/// Ollama `format` of a forget answer.
pub fn forget_schema() -> Value {
    json!({ "type": "object", "properties": { "lines": { "type": "array", "items": { "type": "integer" } } }, "required": ["lines"] })
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::HashSet;
    use time::macros::datetime;

    fn line(category: Category, subject: Option<Uuid>, text: &str) -> Line {
        Line { id: Uuid::new_v4(), category, subject, text: text.into(), sources: vec![1], needs_review: false, updated_at: datetime!(2026-10-01 10:00 UTC) }
    }

    struct World {
        lines: Vec<Line>,
        members: Vec<Uuid>,
        citable: HashSet<i64>,
    }

    impl World {
        fn shown(&self) -> Shown<'_> {
            Shown { lines: &self.lines, members: &self.members, citable: &self.citable }
        }
    }

    /// Léa is m1, Tom m2; lines #1 and #2 are about Tom, #3 is a topic; messages 10 to 20 were read.
    fn world() -> World {
        let (lea, tom) = (Uuid::new_v4(), Uuid::new_v4());
        World {
            lines: vec![
                line(Category::People, Some(tom), "Tom est végétarien"),
                line(Category::People, Some(tom), "Tom n'aime pas la coriandre"),
                line(Category::Topics, None, "Week-end à Lyon en préparation"),
            ],
            members: vec![lea, tom],
            citable: (10..=20).collect(),
        }
    }

    #[test]
    fn every_kind_of_operation_is_translated_to_ids() {
        let w = world();
        let answer = r#"{"operations":[
            {"op":"add","category":"people","subject":"m1","text":" Léa part au Japon en mai ","sources":[12,11,12]},
            {"op":"update","line":3,"text":"Week-end à Lyon : train réservé","sources":[15]},
            {"op":"merge","lines":[1,2],"text":"Tom est végétarien et n'aime pas la coriandre"},
            {"op":"add","category":"dynamics","subject":"","text":"Débat récurrent sur les vacances","sources":[20]}
        ]}"#;
        let ops = parse_update(answer, &w.shown()).unwrap();
        assert_eq!(ops[0], Op::Add { category: Category::People, subject: Some(w.members[0]), text: "Léa part au Japon en mai".into(), sources: vec![11, 12] });
        assert_eq!(ops[1], Op::Update { id: w.lines[2].id, text: "Week-end à Lyon : train réservé".into(), sources: vec![15] });
        assert_eq!(ops[2], Op::Merge { ids: vec![w.lines[0].id, w.lines[1].id], text: "Tom est végétarien et n'aime pas la coriandre".into() });
        assert!(matches!(&ops[3], Op::Add { category: Category::Dynamics, subject: None, .. }), "an empty subject is no subject");
        assert_eq!(ops[2].ids(), vec![w.lines[0].id, w.lines[1].id]);
    }

    #[test]
    fn no_operation_is_a_valid_answer() {
        assert_eq!(parse_update(r#"{"operations":[]}"#, &world().shown()).unwrap(), vec![]);
    }

    #[test]
    fn a_fenced_answer_is_read() {
        let w = world();
        assert_eq!(parse_update("```json\n{\"operations\":[{\"op\":\"delete\",\"line\":1}]}\n```", &w.shown()).unwrap(), vec![Op::Delete { id: w.lines[0].id }]);
        assert!(matches!(parse_update("Voici les opérations :", &w.shown()), Err(OpError::Json(_))));
    }

    #[test]
    fn one_invalid_operation_rejects_the_answer() {
        let w = world();
        let cases = [
            (r#"{"operations":[{"op":"delete","line":4}]}"#, "no line #4"),
            (r#"{"operations":[{"op":"delete","line":0}]}"#, "no line #0"),
            (r#"{"operations":[{"op":"delete"}]}"#, "line is missing"),
            (r#"{"operations":[{"op":"add","category":"secrets","text":"x","sources":[10]}]}"#, "unknown category"),
            (r#"{"operations":[{"op":"add","category":"people","text":"x","sources":[10]}]}"#, "people needs a subject"),
            (r#"{"operations":[{"op":"add","category":"people","subject":"m3","text":"x","sources":[10]}]}"#, "m3 is not a member"),
            (r#"{"operations":[{"op":"add","category":"topics","subject":"m1","text":"x","sources":[10]}]}"#, "only people has a subject"),
            (r#"{"operations":[{"op":"add","category":"topics","text":"  ","sources":[10]}]}"#, "text is empty"),
            (r#"{"operations":[{"op":"add","category":"topics","text":"x","sources":[9]}]}"#, "add needs a source"),
            (r#"{"operations":[{"op":"add","category":"topics","text":"x","sources":[]}]}"#, "add needs a source"),
            (r#"{"operations":[{"op":"merge","lines":[1,3],"text":"x"}]}"#, "merged lines must share a category and a person"),
            (r#"{"operations":[{"op":"merge","lines":[1,1],"text":"x"}]}"#, "merge needs two distinct lines or more"),
            (r#"{"operations":[{"op":"delete","line":1},{"op":"update","line":1,"text":"x","sources":[]}]}"#, "a line is named by two operations"),
            (r#"{"operations":[{"op":"rename","line":1}]}"#, "unknown op rename"),
        ];
        for (answer, reason) in cases {
            let err = parse_update(answer, &w.shown()).unwrap_err();
            assert!(err.to_string().ends_with(reason), "{answer}: {err}");
        }
    }

    #[test]
    fn a_memory_holds_300_characters_at_most() {
        let w = world();
        let answer = |text: &str| format!(r#"{{"operations":[{{"op":"update","line":3,"text":"{text}","sources":[]}}]}}"#);
        let text_of = |text: &str| match parse_update(&answer(text), &w.shown()).unwrap().remove(0) {
            Op::Update { text, .. } => text,
            other => panic!("{other:?}"),
        };
        assert_eq!(text_of(&"é".repeat(300)), "é".repeat(300));
        // A little over: cut at a word, with an ellipsis.
        let long = "Week-end à Annecy, ".repeat(17); // 323 characters
        let cut = text_of(&long);
        let head = cut.strip_suffix('…').unwrap();
        assert!(cut.chars().count() <= MAX_TEXT_CHARS && head.ends_with("Week-end à"), "{cut}");
        assert!(long[head.len()..].starts_with(' '), "cut between two words: {cut}");
        // Far over: a runaway answer.
        assert!(parse_update(&answer(&"é".repeat(451)), &w.shown()).unwrap_err().to_string().ends_with("text exceeds 300 characters"));
        assert!(text_of(&"é".repeat(450)).chars().count() <= MAX_TEXT_CHARS, "one long word is cut anyway");
    }

    #[test]
    fn a_source_that_may_not_be_cited_is_left_out() {
        let w = world();
        // 9 was read before this block, 99 does not exist: an add keeps its other sources, an update may keep none.
        let answer = r#"{"operations":[
            {"op":"add","category":"topics","text":"Soirée chez Léa","sources":[12,99,9]},
            {"op":"update","line":3,"text":"Week-end à Lyon","sources":[99]}
        ]}"#;
        let ops = parse_update(answer, &w.shown()).unwrap();
        assert_eq!(ops[0], Op::Add { category: Category::Topics, subject: None, text: "Soirée chez Léa".into(), sources: vec![12] });
        assert_eq!(ops[1], Op::Update { id: w.lines[2].id, text: "Week-end à Lyon".into(), sources: vec![] });
    }

    #[test]
    fn a_purge_only_merges_and_deletes() {
        let w = world();
        assert!(parse_purge(r#"{"operations":[{"op":"merge","lines":[1,2],"text":"x"},{"op":"delete","line":3}]}"#, &w.shown()).is_ok());
        let err = parse_purge(r#"{"operations":[{"op":"update","line":3,"text":"x","sources":[]}]}"#, &w.shown()).unwrap_err();
        assert!(err.to_string().ends_with("a purge only merges and deletes"));
    }

    #[test]
    fn a_forget_answer_names_lines() {
        let w = world();
        assert_eq!(parse_forget(r#"{"lines":[3,1,3]}"#, &w.lines).unwrap(), vec![w.lines[2].id, w.lines[0].id]);
        assert_eq!(parse_forget(r#"{"lines":[]}"#, &w.lines).unwrap(), Vec::<Uuid>::new());
        assert!(parse_forget(r#"{"lines":[7]}"#, &w.lines).is_err());
        assert!(parse_forget("rien", &w.lines).is_err());
    }

    #[test]
    fn an_update_without_new_sources_is_kept_but_one_whose_sources_are_all_gone_is_dropped() {
        let id = Uuid::new_v4();
        let gone: HashSet<i64> = [5].into();
        let rewrite = Op::Update { id, text: "x".into(), sources: vec![] };
        assert_eq!(rewrite.without_sources(&gone), Some((rewrite.clone(), false)), "a rewrite on the line's own sources");
        let lost = Op::Update { id, text: "x".into(), sources: vec![5] };
        assert_eq!(lost.without_sources(&gone), None);
        let partly = Op::Update { id, text: "x".into(), sources: vec![5, 6] };
        assert_eq!(partly.without_sources(&gone), Some((Op::Update { id, text: "x".into(), sources: vec![6] }, true)));
        let add = Op::Add { category: Category::Topics, subject: None, text: "x".into(), sources: vec![5] };
        assert_eq!(add.without_sources(&gone), None);
    }

    #[test]
    fn an_error_kind_never_quotes_the_answer() {
        let w = world();
        let json = parse_update(r#"{"operations": "Tom part au Japon"}"#, &w.shown()).unwrap_err();
        assert!(json.to_string().contains("Tom part au Japon"), "serde quotes the value: {json}");
        assert_eq!((json.kind(), json.index()), ("json", None));
        let invalid = parse_update(r#"{"operations":[{"op":"Tom part au Japon"}]}"#, &w.shown()).unwrap_err();
        assert_eq!((invalid.kind(), invalid.index()), ("invalid", Some(0)));
    }

    #[test]
    fn schemas_list_the_allowed_operations() {
        let ops = |schema: Value| -> Vec<String> {
            schema["properties"]["operations"]["items"]["anyOf"].as_array().unwrap().iter().map(|v| v["properties"]["op"]["const"].as_str().unwrap().to_string()).collect()
        };
        assert_eq!(ops(update_schema(2)), ["add", "add", "update", "delete", "merge"]);
        assert_eq!(ops(update_schema(0)), ["add", "update", "delete", "merge"], "no people without members");
        assert_eq!(ops(purge_schema()), ["merge", "delete"]);
        assert_eq!(forget_schema()["required"], json!(["lines"]));
    }

    #[test]
    fn every_field_of_an_operation_is_required_and_op_comes_first() {
        let schema = update_schema(3);
        let variants = schema["properties"]["operations"]["items"]["anyOf"].as_array().unwrap().clone();
        let keys = |v: &Value| v["properties"].as_object().unwrap().keys().cloned().collect::<Vec<_>>();
        let order: Vec<Vec<String>> = variants.iter().map(keys).collect();
        assert_eq!(order[0], ["op", "category", "subject", "text", "sources"]);
        assert_eq!(order[1], ["op", "category", "text", "sources"]);
        assert_eq!(order[2], ["op", "line", "text", "sources"]);
        assert_eq!(order[3], ["op", "line"]);
        assert_eq!(order[4], ["op", "lines", "text"]);
        for v in &variants {
            assert_eq!(v["required"], json!(keys(v)), "{v}");
        }
        assert_eq!(variants[0]["properties"]["subject"]["enum"], json!(["m1", "m2", "m3"]));
        assert_eq!(variants[0]["properties"]["sources"]["minItems"], json!(1), "an add cites a message");
        // The order reaches Ollama: the request body keeps it once serialized.
        let sent = serde_json::to_string(&schema).unwrap();
        assert!(sent.find("\"op\"").unwrap() < sent.find("\"category\"").unwrap());
        assert!(sent.find("\"text\"").unwrap() < sent.find("\"sources\"").unwrap());
    }
}
