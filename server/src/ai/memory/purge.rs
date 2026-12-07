//! Quotas and purge (spec « Plafond et purge »): a category (a person, for `people`) over its quota is condensed by
//! the model to 2 lines under it; when the model fails or stays over, the lines with the oldest last source go.

use std::collections::{BTreeMap, HashSet};

use uuid::Uuid;

use super::{
    ops::{self, Category, Line},
    prompt, store,
};
use crate::{
    ai::{complete_logged_as, Priority},
    dto::BOT_USER_ID,
    error::AppResult,
    state::AppState,
};

pub const PEOPLE_QUOTA: usize = 10;
pub const TOPICS_QUOTA: usize = 25;
pub const DYNAMICS_QUOTA: usize = 20;
/// A purge aims this many lines under the quota.
pub const PURGE_MARGIN: usize = 2;

/// Lines allowed per category; per person for `people`.
pub fn quota(category: Category) -> usize {
    match category {
        Category::People => PEOPLE_QUOTA,
        Category::Topics => TOPICS_QUOTA,
        Category::Dynamics => DYNAMICS_QUOTA,
    }
}

/// The groups over their quota: `(category, person)`, the person only for `people`.
pub fn over_quota(lines: &[Line]) -> Vec<(Category, Option<Uuid>)> {
    let mut counts: BTreeMap<(Category, Option<Uuid>), usize> = BTreeMap::new();
    for l in lines {
        *counts.entry((l.category, l.subject)).or_default() += 1;
    }
    counts.into_iter().filter(|((category, _), n)| *n > quota(*category)).map(|(group, _)| group).collect()
}

/// Fallback: the lines that go, oldest last source first, to bring `group` down to `target`.
pub fn fallback_victims(group: &[Line], target: usize) -> Vec<Uuid> {
    let mut sorted: Vec<&Line> = group.iter().collect();
    sorted.sort_by_key(|l| (l.sources.iter().max().copied().unwrap_or(0), l.updated_at));
    sorted.into_iter().take(group.len().saturating_sub(target)).map(|l| l.id).collect()
}

/// After an update: purges every group over its quota, so that no quota stays exceeded.
pub async fn enforce_quotas(state: &AppState, id: Uuid) -> AppResult<()> {
    let lines = store::lines(&state.db, id).await?;
    for (category, subject) in over_quota(&lines) {
        purge_group(state, id, category, subject).await?;
    }
    Ok(())
}

async fn purge_group(state: &AppState, id: Uuid, category: Category, subject: Option<Uuid>) -> AppResult<()> {
    let Some(st) = store::state(&state.db, id).await? else { return Ok(()) };
    if !st.enabled {
        return Ok(());
    }
    let snap = store::snapshot(&state.db, id).await?;
    let lines: Vec<Line> = snap.lines.iter().filter(|l| l.category == category && l.subject == subject).cloned().collect();
    let quota = quota(category);
    if lines.len() <= quota {
        return Ok(());
    }
    let target = quota - PURGE_MARGIN;
    let dates = store::last_source_dates(&state.db, id, &lines).await?;
    let purge: Vec<prompt::PurgeLine> = lines.iter().zip(dates).map(|(line, last_source_at)| prompt::PurgeLine { line, last_source_at }).collect();
    let person = subject.map(|s| snap.name_of(Some(s)));
    let req = prompt::build_purge(&snap.group(), category, person.as_deref(), &purge, target);
    let seqs: Vec<i64> = lines.iter().flat_map(|l| l.sources.iter().copied()).collect();
    let (from, to) = (seqs.iter().min().copied().unwrap_or(0), seqs.iter().max().copied().unwrap_or(0));
    let answer = complete_logged_as(&state.db, state.ai.as_ref(), BOT_USER_ID, None, id, "memory_purge", from, to, req, Priority::Background).await?;
    match answer {
        Ok(content) => {
            let members = snap.member_ids();
            let none = HashSet::new();
            let shown = ops::Shown { lines: &lines, members: &members, citable: &none };
            match ops::parse_purge(&content, &shown) {
                Ok(ops) => {
                    store::apply(state, id, st.seq, None, &lines, &ops).await?;
                }
                // The kind only, never the model's words.
                Err(error) => tracing::warn!(error_kind = error.kind(), index = ?error.index(), conversation = %id, "ai memory purge rejected"),
            }
        }
        Err(error) => tracing::warn!(error_kind = error.kind(), conversation = %id, "ai memory purge failed"),
    }
    // Fallback: the model failed, or left the group over its quota.
    let after: Vec<Line> = store::lines(&state.db, id).await?.into_iter().filter(|l| l.category == category && l.subject == subject).collect();
    if after.len() > quota {
        store::delete_lines(state, id, &fallback_victims(&after, target)).await?;
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use time::macros::datetime;

    fn line(category: Category, subject: Option<Uuid>, sources: Vec<i64>) -> Line {
        Line { id: Uuid::new_v4(), category, subject, text: "x".into(), sources, needs_review: false, updated_at: datetime!(2026-10-01 10:00 UTC) }
    }

    #[test]
    fn quotas_are_per_category_and_per_person() {
        let (tom, lea) = (Uuid::new_v4(), Uuid::new_v4());
        let mut lines = Vec::new();
        lines.extend((0..11).map(|i| line(Category::People, Some(tom), vec![i])));
        lines.extend((0..10).map(|i| line(Category::People, Some(lea), vec![i])));
        lines.extend((0..25).map(|i| line(Category::Topics, None, vec![i])));
        lines.extend((0..21).map(|i| line(Category::Dynamics, None, vec![i])));
        assert_eq!(over_quota(&lines), vec![(Category::People, Some(tom)), (Category::Dynamics, None)]);
    }

    #[test]
    fn the_fallback_drops_the_oldest_last_source_first() {
        let lines = vec![line(Category::Topics, None, vec![5, 40]), line(Category::Topics, None, vec![3]), line(Category::Topics, None, vec![12]), line(Category::Topics, None, vec![1, 2])];
        assert_eq!(fallback_victims(&lines, 2), vec![lines[3].id, lines[1].id]);
        assert!(fallback_victims(&lines, 4).is_empty());
    }
}
