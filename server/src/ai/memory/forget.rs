//! « @ia oublie… » (spec « Oublier »): before the replies, the model picks the lines the message asks to forget; the
//! server deletes for good those its author may have forgotten, and excludes their source messages.

use uuid::Uuid;

use super::{
    ops::{self, Category, Line},
    prompt::{self, ForgetReport},
    store,
};
use crate::{ai::complete_logged, dto::MessageDto, error::AppResult, state::AppState};

/// A word of the « oublier » or « effacer » family, case and accents ignored.
pub fn asks_to_forget(text: &str) -> bool {
    let folded = fold(text);
    folded.contains("oubli") || folded.contains("efface")
}

/// Lower case without the French accents: « OUBLIÉ » → « oublie », « effacé » → « efface ».
fn fold(text: &str) -> String {
    text.to_lowercase()
        .chars()
        .map(|c| match c {
            'à' | 'â' | 'ä' => 'a',
            'é' | 'è' | 'ê' | 'ë' => 'e',
            'î' | 'ï' => 'i',
            'ô' | 'ö' => 'o',
            'ù' | 'û' | 'ü' => 'u',
            'ç' => 'c',
            other => other,
        })
        .collect()
}

/// A `people` line only at the request of the person concerned or of an admin; the other lines, any member.
/// The server decides this, never the model.
pub fn may_forget(line: &Line, requester: Uuid, requester_is_admin: bool) -> bool {
    line.category != Category::People || requester_is_admin || line.subject == Some(requester)
}

/// The forget step of a mention. None when the message asks nothing or the memory is off. Whenever it runs, the
/// asking message is excluded from the memory, whatever was removed (`store::forget_lines`).
pub async fn run(state: &AppState, trigger: &MessageDto) -> AppResult<Option<ForgetReport>> {
    let id = trigger.conversation_id;
    if !asks_to_forget(&trigger.body) {
        return Ok(None);
    }
    let Some(st) = store::state(&state.db, id).await? else { return Ok(None) };
    if !st.enabled {
        return Ok(None);
    }
    let snap = store::snapshot(&state.db, id).await?;
    if snap.lines.is_empty() {
        // Nothing learned yet: the ask still states the fact, so it stays out of the memory.
        store::forget_lines(state, id, &[], trigger.seq).await?;
        return Ok(Some(ForgetReport::default()));
    }
    let who: Option<(String, String)> = sqlx::query_as(
        "SELECT u.display_name, m.role FROM members m JOIN users u ON u.id = m.user_id WHERE m.conversation_id = $1 AND m.user_id = $2",
    )
    .bind(id)
    .bind(trigger.author_id)
    .fetch_optional(&state.db)
    .await?;
    let Some((name, role)) = who else { return Ok(None) };
    let req = prompt::build_forget(&snap.title, &snap.lines, &snap.members, &name, &trigger.body);
    let answer = complete_logged(&state.db, state.ai.as_ref(), trigger.author_id, None, id, "memory_forget", trigger.seq, trigger.seq, req).await?;
    // Error kinds only in the log: a detail can quote the model's answer.
    let picked = match answer.map_err(|e| e.kind()).and_then(|content| ops::parse_forget(&content, &snap.lines).map_err(|e| e.kind())) {
        Ok(ids) => ids,
        Err(error_kind) => {
            tracing::warn!(error_kind, conversation = %id, "ai memory forget failed");
            store::forget_lines(state, id, &[], trigger.seq).await?;
            return Ok(Some(ForgetReport { failed: true, ..Default::default() }));
        }
    };
    let mut report = ForgetReport::default();
    let mut allowed = Vec::new();
    for line in snap.lines.iter().filter(|l| picked.contains(&l.id)) {
        if may_forget(line, trigger.author_id, role == "admin") {
            allowed.push(line);
        } else {
            report.refused.push((line.text.clone(), snap.name_of(line.subject)));
        }
    }
    let ids: Vec<Uuid> = allowed.iter().map(|l| l.id).collect();
    let deleted = store::forget_lines(state, id, &ids, trigger.seq).await?;
    for line in allowed {
        // A line merged away since the snapshot was not forgotten here: it is reported as not found.
        if deleted.contains(&line.id) {
            report.removed.push(line.text.clone());
        } else {
            report.not_found.push(line.text.clone());
        }
    }
    Ok(Some(report))
}

#[cfg(test)]
mod tests {
    use super::*;
    use time::macros::datetime;

    #[test]
    fn forget_words_in_any_form() {
        for text in ["@ia oublie que je pars au Japon", "@ia OUBLIÉ ça", "@ia efface ma remarque", "@ia tu peux effacer ?", "@venAIr oubliez tout", "@ia c'est effacé ?"] {
            assert!(asks_to_forget(text), "{text}");
        }
        for text in ["@ia salut", "@ia on part où ?", "@ia fais un effort"] {
            assert!(!asks_to_forget(text), "{text}");
        }
    }

    #[test]
    fn who_may_forget_what() {
        let (tom, lea) = (Uuid::new_v4(), Uuid::new_v4());
        let line = |category, subject| Line { id: Uuid::new_v4(), category, subject, text: "x".into(), sources: vec![1], needs_review: false, updated_at: datetime!(2026-10-01 10:00 UTC) };
        let about_tom = line(Category::People, Some(tom));
        assert!(may_forget(&about_tom, tom, false), "the person concerned");
        assert!(!may_forget(&about_tom, lea, false), "another member");
        assert!(may_forget(&about_tom, lea, true), "an admin");
        assert!(may_forget(&line(Category::Topics, None), lea, false));
        assert!(may_forget(&line(Category::Dynamics, None), lea, false));
    }
}
