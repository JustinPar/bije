//! `@Name` mentions in message bodies, shared by the bot trigger (`@ia`) and the push fan-out.
//! A mention is `@` at the start or after a non-word character, then a name compared
//! case-insensitively, then the end, a non-word character, or a `.` ending the sentence
//! (`@Léa.` yes, `@lea.fr` no). Where several names match at one `@`, the longest wins.
//! The app highlights mentions with the same rule (BijeKit `Mentions`).

fn is_word_char(c: char) -> bool {
    c.is_alphanumeric() || c == '_'
}

fn ends_at_boundary(after: &str) -> bool {
    match after.chars().next() {
        None => true,
        // "@ia." ending a sentence is a mention, "@ia.fr" is not.
        Some('.') => after[1..].chars().next().is_none_or(|c| !is_word_char(c)),
        Some(c) => !is_word_char(c),
    }
}

/// Indices into `names` of the names mentioned in `body`, each once, in order of first mention.
pub fn mentioned(body: &str, names: &[&str]) -> Vec<usize> {
    let lower = body.to_lowercase();
    let mut candidates: Vec<(usize, String)> = names
        .iter()
        .enumerate()
        .map(|(i, name)| (i, name.to_lowercase()))
        .filter(|(_, name)| !name.is_empty())
        .collect();
    // Longest first, so « Marie Claire » wins over « Marie » at the same `@`.
    candidates.sort_by_key(|(_, name)| std::cmp::Reverse(name.len()));
    let mut found = Vec::new();
    for (at, _) in lower.match_indices('@') {
        if lower[..at].chars().next_back().is_some_and(is_word_char) {
            continue;
        }
        let rest = &lower[at + 1..];
        let hit = candidates
            .iter()
            .find(|(_, name)| rest.starts_with(name.as_str()) && ends_at_boundary(&rest[name.len()..]));
        if let Some((index, _)) = hit {
            if !found.contains(index) {
                found.push(*index);
            }
        }
    }
    found
}

/// Members mentioned in `body`, each once, in order of first mention. `members`: (id, real name, nickname in
/// this conversation). A member is mentioned by their real name or their nickname (#261); the real names come
/// first in the list, so the stable sort of `mentioned` gives them a tie with a nickname of the same length.
pub fn mentioned_members(body: &str, members: &[(uuid::Uuid, String, Option<String>)]) -> Vec<uuid::Uuid> {
    let named = members.iter().map(|(id, name, _)| (*id, name.as_str()));
    let nicknamed = members.iter().filter_map(|(id, _, nickname)| nickname.as_deref().map(|n| (*id, n)));
    let names: Vec<(uuid::Uuid, &str)> = named.chain(nicknamed).collect();
    let refs: Vec<&str> = names.iter().map(|(_, name)| *name).collect();
    let mut found: Vec<uuid::Uuid> = Vec::new();
    for i in mentioned(body, &refs) {
        if !found.contains(&names[i].0) {
            found.push(names[i].0);
        }
    }
    found
}

#[cfg(test)]
mod tests {
    use super::*;

    const NAMES: [&str; 5] = ["Léa", "Marie", "Marie Claire", "Tom", "ia"];

    fn names_in(body: &str) -> Vec<&'static str> {
        mentioned(body, &NAMES).into_iter().map(|i| NAMES[i]).collect()
    }

    #[test]
    fn finds_members_with_the_bot_rules() {
        assert_eq!(names_in("@Léa tu viens ?"), ["Léa"]);
        assert_eq!(names_in("salut @léa et @TOM!"), ["Léa", "Tom"]);
        assert_eq!(names_in("demande à @ia."), ["ia"]);
        assert_eq!(names_in("(@Tom)"), ["Tom"]);
        assert_eq!(names_in("@Tom @tom"), ["Tom"], "once per name");
        assert!(names_in("écris à bob@tom.fr").is_empty());
        assert!(names_in("@Tommy").is_empty());
        assert!(names_in("@ian").is_empty());
        assert!(names_in("pas de mention").is_empty());
    }

    #[test]
    fn longest_name_wins_at_one_at_sign() {
        assert_eq!(names_in("@Marie Claire on t'attend"), ["Marie Claire"]);
        assert_eq!(names_in("@Marie Claire et @Marie"), ["Marie Claire", "Marie"]);
        assert_eq!(names_in("@Marie Clairement"), ["Marie"], "« Marie Claire » must end at a word boundary");
    }
}
