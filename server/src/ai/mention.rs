use std::{
    collections::{HashMap, VecDeque},
    sync::{LazyLock, Mutex},
    time::{Duration, Instant},
};

use uuid::Uuid;

use super::{
    bridge::FailureKind,
    complete_logged_with, consent, context, load_up_to, Priority,
    personas::{self, Persona},
    AiError,
};
use crate::{
    dto::MessageDto,
    error::AppResult,
    events,
    messages::{post_message, NewMessage, MAX_BODY_CHARS},
    presence::ServerMessage,
    state::AppState,
    tasks::spawn_background,
};

pub const REPLY_MALFORMED: &str = "Je n'ai pas réussi à répondre.";
pub const REPLY_UNAVAILABLE: &str = "L'IA est hors ligne pour le moment.";
pub const REPLY_TIMEOUT: &str = "J'ai mis trop de temps à répondre, réessaie plus tard.";
pub const REPLY_BUSY: &str = "Trop de demandes en même temps, réessaie plus tard.";
pub const REPLY_QUOTA: &str = "Je ne peux plus répondre : le crédit du service d'IA est épuisé. L'administrateur du serveur doit le recharger.";
pub const REPLY_SETTINGS: &str = "Je ne peux pas répondre : le service d'IA refuse la clé ou le modèle choisi. L'administrateur du serveur doit vérifier « Mon serveur ».";
pub const REPLY_RATE_LIMITED: &str = "Le service d'IA limite les demandes pour le moment, réessaie dans quelques minutes.";
pub const REPLY_OVERLOADED: &str = "Le service d'IA est surchargé ou en panne, réessaie dans quelques minutes.";
pub const REPLY_TOO_LONG: &str = "La discussion est trop longue pour moi, je n'ai pas réussi à répondre.";
pub const REPLY_REFUSED: &str = "Le service d'IA a refusé de répondre à cette demande.";
pub const REPLY_DAILY_LIMIT: &str = "J'ai atteint la limite du jour fixée pour ce serveur, réessaie demain.";

/// Personas answering one message, the first ones mentioned.
pub const MAX_PERSONAS_PER_MESSAGE: usize = 3;
/// AI replies per group (all personas) over `GROUP_WINDOW`; mentions beyond are ignored.
pub const MAX_REPLIES_PER_GROUP: usize = 6;
pub const GROUP_WINDOW: Duration = Duration::from_secs(5 * 60);

/// Called after a human message is stored. Spawns one task answering the personas it mentions, and
/// the persona it replies to (#161). Membership and group checks happen inside the task.
pub fn maybe_spawn(state: &AppState, message: &MessageDto) {
    // A persona never triggers a persona, nor does the system account (MessageDto has no author
    // kind: the fixed ids decide).
    if message.kind != "text"
        || personas::is_persona(message.author_id)
        || message.author_id == crate::system_user::SYSTEM_USER_ID
    {
        return;
    }
    let mentioned = personas::mentioned_in(&message.body);
    if mentioned.is_empty() && message.reply_to_id.is_none() {
        return;
    }
    let state = state.clone();
    let trigger = message.clone();
    spawn_background("ai_mention", async move {
        let called = match replied_persona(&state, &trigger).await {
            Ok(replied) => with_replied(replied, mentioned),
            Err(e) => {
                tracing::error!(error = %e, conversation = %trigger.conversation_id, "ai reply lookup failed");
                mentioned
            }
        };
        if called.is_empty() {
            return;
        }
        match run(&state, &trigger, &called).await {
            // Spec « Après une mention »: once a reply is posted, the memory may catch up.
            Ok(true) => crate::ai::memory::after_mention(&state, trigger.conversation_id),
            Ok(false) => {}
            Err(e) => tracing::error!(error = %e, conversation = %trigger.conversation_id, "ai mention failed"),
        }
    });
}

/// The persona whose message `trigger` replies to, if any.
async fn replied_persona(state: &AppState, trigger: &MessageDto) -> AppResult<Option<&'static Persona>> {
    let Some(parent) = trigger.reply_to_id else { return Ok(None) };
    let author: Option<Uuid> = sqlx::query_scalar("SELECT author_id FROM messages WHERE id = $1")
        .bind(parent)
        .fetch_optional(&state.db)
        .await?;
    Ok(author.and_then(personas::by_id))
}

/// Replying to a persona calls it as a mention would, first and once.
fn with_replied(replied: Option<&'static Persona>, mentioned: Vec<&'static Persona>) -> Vec<&'static Persona> {
    let Some(replied) = replied else { return mentioned };
    std::iter::once(replied).chain(mentioned.into_iter().filter(|p| p.id != replied.id)).collect()
}

/// `kind, title, description, ai_instructions`.
type ConversationRow = (String, Option<String>, Option<String>, Option<String>);

/// The mentioned personas that are members, in mention order, capped at `MAX_PERSONAS_PER_MESSAGE`.
fn responders(mentioned: &[&'static Persona], members: &[Uuid]) -> Vec<&'static Persona> {
    mentioned.iter().copied().filter(|p| members.contains(&p.id)).take(MAX_PERSONAS_PER_MESSAGE).collect()
}

/// Recent AI replies per group, in memory (a restart forgets them).
static GROUP_REPLIES: LazyLock<Mutex<HashMap<Uuid, VecDeque<Instant>>>> = LazyLock::new(Default::default);

/// Takes one reply slot for the group, false when `MAX_REPLIES_PER_GROUP` were used over `GROUP_WINDOW`.
fn take_group_slot(conversation_id: Uuid, now: Instant) -> bool {
    let mut groups = GROUP_REPLIES.lock().unwrap();
    groups.retain(|_, times| {
        while times.front().is_some_and(|t| now.duration_since(*t) >= GROUP_WINDOW) {
            times.pop_front();
        }
        !times.is_empty()
    });
    let times = groups.entry(conversation_id).or_default();
    if times.len() >= MAX_REPLIES_PER_GROUP {
        return false;
    }
    times.push_back(now);
    true
}

/// What a persona says when the AI failed. Never the provider's own words.
fn failure_reply(error: &AiError) -> &'static str {
    match error {
        AiError::Malformed(_) => REPLY_MALFORMED,
        AiError::Timeout => REPLY_TIMEOUT,
        AiError::Busy => REPLY_BUSY,
        AiError::Provider(FailureKind::Quota) => REPLY_QUOTA,
        AiError::Provider(FailureKind::Auth | FailureKind::Model) => REPLY_SETTINGS,
        AiError::Provider(FailureKind::RateLimited) => REPLY_RATE_LIMITED,
        AiError::Provider(FailureKind::Overloaded) => REPLY_OVERLOADED,
        AiError::Provider(FailureKind::TooLong) => REPLY_TOO_LONG,
        AiError::Provider(FailureKind::Refused) => REPLY_REFUSED,
        AiError::Provider(_) => REPLY_MALFORMED,
        AiError::DailyLimit => REPLY_DAILY_LIMIT,
        // Withdrawn while the reply was being prepared.
        AiError::Unavailable | AiError::NotAllowed => REPLY_UNAVAILABLE,
    }
}

/// Answers the mentioned personas, one after the other. True when at least one reply was posted.
async fn run(state: &AppState, trigger: &MessageDto, mentioned: &[&'static Persona]) -> AppResult<bool> {
    let conv: Option<ConversationRow> =
        sqlx::query_as("SELECT kind, title, description, ai_instructions FROM conversations WHERE id = $1")
            .bind(trigger.conversation_id)
            .fetch_optional(&state.db)
            .await?;
    let Some((kind, title, description, instructions)) = conv else { return Ok(false) };
    if kind != "group" {
        return Ok(false);
    }
    let members = events::member_user_ids(&state.db, trigger.conversation_id).await?;
    let responders = responders(mentioned, &members);
    // An outside service this group has not allowed: nothing is sent to it, and one persona says what to do.
    if let (Some(service), Some(persona)) = (state.ai.service(), responders.first()) {
        if !consent::allows(&state.db, state.ai.as_ref(), trigger.conversation_id).await? {
            if take_group_slot(trigger.conversation_id, Instant::now()) {
                post_reply(state, trigger, persona, consent::ask_an_admin(&service.name)).await?;
            }
            return Ok(false);
        }
    }
    let bijou_line = discussion_line(state, trigger.conversation_id).await?;
    let mut replied = false;
    // The forget step's note for the replies.
    let mut forget: Option<String> = None;
    // True once the forget step ran (whatever it removed): the trigger and every reply of this mention stay out of
    // the memory.
    let mut forgot = false;
    // One after the other: a single GPU, and each persona sees the replies posted before its own.
    for (i, persona) in responders.iter().copied().enumerate() {
        if !take_group_slot(trigger.conversation_id, Instant::now()) {
            tracing::info!(conversation = %trigger.conversation_id, persona = persona.handle, "ai reply skipped: group limit reached");
            return Ok(replied);
        }
        // Sent when this persona's turn comes, so only one of them "types" at a time.
        state.presence.send_to_users(&members, ServerMessage::Typing { conversation_id: trigger.conversation_id, user_id: persona.id });
        if i == 0 {
            // Spec « Oublier »: once per message, after the first slot is taken (a refused mention forgets nothing)
            // and before any reply, so that every persona knows what went.
            (forget, forgot) = forget_step(state, trigger).await?;
        }
        // Read again before each reply: a forget or a switch-off during an earlier persona's reply applies at once.
        let memory = memory_for_reply(state, trigger.conversation_id, forget.as_ref()).await?;
        let up_to = if i == 0 { trigger.seq } else { i64::MAX };
        let about = context::GroupAbout {
            description: description.as_deref(),
            instructions: instructions.as_deref(),
            memory: memory.as_deref(),
            bijou: bijou_line.as_deref(),
        };
        // Only those that will answer: a mentioned persona outside the group stays silent.
        let others: Vec<&str> = responders.iter().filter(|p| p.id != persona.id).map(|p| p.handle).collect();
        reply(state, trigger, persona, title.as_deref().unwrap_or("groupe"), &others, about, forgot, up_to).await?;
        replied = true;
    }
    Ok(replied)
}

/// In a Bijou's own discussion: its line, full form (every member of the discussion sees the Bijou).
async fn discussion_line(state: &AppState, conversation_id: Uuid) -> AppResult<Option<String>> {
    let mut conn = state.db.acquire().await?;
    let Some(id) = crate::bijoux::discussion::bijou_of(&mut conn, conversation_id).await? else { return Ok(None) };
    let card: Option<sqlx::types::Json<crate::bijoux::BijouCardDto>> =
        sqlx::query_scalar("SELECT bijou_card($1, 'created', true)").bind(id).fetch_one(&mut *conn).await?;
    Ok(card.map(|c| crate::bijoux::text::ai_line(&crate::bijoux::text::brief(&c.0))))
}

/// The forget step: its note for the replies, and whether it ran at all.
async fn forget_step(state: &AppState, trigger: &MessageDto) -> AppResult<(Option<String>, bool)> {
    let Some(report) = crate::ai::memory::forget::run(state, trigger).await? else { return Ok((None, false)) };
    Ok((Some(crate::ai::memory::prompt::forget_note(&report)), true))
}

/// The memory block as it is now, then the forget note.
async fn memory_for_reply(state: &AppState, conversation_id: Uuid, forget: Option<&String>) -> AppResult<Option<String>> {
    let memory = crate::ai::memory::store::mention_text(&state.db, conversation_id).await?;
    let text: Vec<String> = memory.map(|(block, _)| block).into_iter().chain(forget.cloned()).collect();
    Ok((!text.is_empty()).then(|| text.join("\n")))
}

/// `ai-reply-<trigger>` for `ia` (unchanged), `ai-reply-<trigger>-<handle>` for the other personas.
/// Unique per persona and trigger, so each reply is posted once; distinct across personas too, because
/// apps released before the fix identify rows by `client_id` alone (shared ids hid or crashed rows).
pub fn reply_client_id(persona: &Persona, trigger_id: Uuid) -> String {
    match persona.character {
        None => format!("ai-reply-{trigger_id}"),
        Some(_) => format!("ai-reply-{trigger_id}-{}", persona.handle),
    }
}

#[allow(clippy::too_many_arguments)]
async fn reply(
    state: &AppState,
    trigger: &MessageDto,
    persona: &Persona,
    title: &str,
    also_mentioned: &[&str],
    about: context::GroupAbout<'_>,
    forgot: bool,
    up_to_seq: i64,
) -> AppResult<()> {
    let history = load_up_to(&state.db, trigger.conversation_id, up_to_seq, context::MENTION_CONTEXT).await?;
    let names: Vec<(String,)> = sqlx::query_as(
        "SELECT u.display_name FROM members m JOIN users u ON u.id = m.user_id
         WHERE m.conversation_id = $1 ORDER BY m.joined_at",
    )
    .bind(trigger.conversation_id)
    .fetch_all(&state.db)
    .await?;
    let names: Vec<String> = names.into_iter().map(|(n,)| n).collect();
    let author = match history.iter().find(|m| m.seq == trigger.seq) {
        Some(m) => m.author_name.clone(),
        None => sqlx::query_scalar("SELECT display_name FROM users WHERE id = $1").bind(trigger.author_id).fetch_one(&state.db).await?,
    };
    // The oldest messages give way so that prompt, memory, history and answer fit in `AI_NUM_CTX`.
    let probe = context::build_mention_request(persona, title, &names, &[], &author, also_mentioned, about);
    let fixed = probe.system.chars().count() + probe.messages[0].content.chars().count();
    let history = context::fit_history(&history, state.config.ai_num_ctx, fixed);
    let req = context::build_mention_request(persona, title, &names, history, &author, also_mentioned, about);
    let from_seq = history.first().map(|m| m.seq).unwrap_or(trigger.seq);
    let to_seq = history.last().map(|m| m.seq).unwrap_or(trigger.seq).max(trigger.seq);

    let result = complete_logged_with(
        &state.db, state.ai.as_ref(), trigger.author_id, Some(persona.id), trigger.conversation_id, "mention", from_seq, to_seq, req,
        Priority::Normal,
    )
    .await?;
    let body = match result {
        Ok(text) => text.chars().take(MAX_BODY_CHARS).collect(),
        Err(error) => failure_reply(&error).to_string(),
    };
    let posted = post_reply(state, trigger, persona, body).await?;
    if forgot {
        crate::ai::memory::store::exclude_message(&state.db, trigger.conversation_id, posted.seq).await?;
    }
    Ok(())
}

async fn post_reply(state: &AppState, trigger: &MessageDto, persona: &Persona, body: String) -> AppResult<MessageDto> {
    let (posted, _) = post_message(state, NewMessage {
        conversation_id: trigger.conversation_id,
        author_id: persona.id,
        kind: "text".into(),
        body,
        media_id: None,
        reply_to_id: Some(trigger.id),
        client_id: Some(reply_client_id(persona, trigger.id)),
        via_agent: false,
        poll: None,
        bijou_card: None,
        translation: None,
    })
    .await?;
    Ok(posted)
}

#[cfg(test)]
mod tests {
    use super::*;
    use personas::PERSONAS;

    fn p(handle: &str) -> &'static Persona {
        PERSONAS.iter().find(|p| p.handle == handle).unwrap()
    }

    #[test]
    fn responders_keep_members_in_mention_order_capped_at_three() {
        let mentioned = [p("ratafarAI"), p("ia"), p("venAIr"), p("baudelAIre"), p("guardiolAI")];
        let members: Vec<Uuid> = [p("ia"), p("ratafarAI"), p("baudelAIre"), p("guardiolAI")].iter().map(|p| p.id).collect();
        let handles: Vec<_> = responders(&mentioned, &members).iter().map(|p| p.handle).collect();
        assert_eq!(handles, ["ratafarAI", "ia", "baudelAIre"], "venAIr is not a member; guardiolAI is past the cap");
    }

    /// Every failure the Node process can name (`ai/src/protocol.ts`) says something of its own when the person, or the
    /// administrator, can do something about it.
    #[test]
    fn each_failure_says_what_to_do() {
        use FailureKind::*;
        let said = |kind| failure_reply(&AiError::from(crate::ai::bridge::Failure::new(kind)));
        assert!(said(Quota).contains("crédit") && said(Quota).contains("administrateur"));
        assert!(said(Auth).contains("clé"));
        assert_eq!(said(Model), said(Auth));
        for (kind, reply) in [
            (RateLimited, REPLY_RATE_LIMITED), (Overloaded, REPLY_OVERLOADED), (TooLong, REPLY_TOO_LONG), (Refused, REPLY_REFUSED),
            (Rejected, REPLY_MALFORMED), (Malformed, REPLY_MALFORMED), (Timeout, REPLY_TIMEOUT), (Unreachable, REPLY_UNAVAILABLE),
            (NoRuntime, REPLY_UNAVAILABLE), (Crashed, REPLY_UNAVAILABLE), (Cancelled, REPLY_UNAVAILABLE),
        ] {
            assert_eq!(said(kind), reply, "{kind:?}");
        }
        assert_eq!(failure_reply(&AiError::DailyLimit), REPLY_DAILY_LIMIT);
    }

    #[test]
    fn the_persona_replied_to_comes_first_and_once() {
        let handles = |list: Vec<&'static Persona>| list.iter().map(|p| p.handle).collect::<Vec<_>>();
        assert_eq!(handles(with_replied(Some(p("baudelAIre")), vec![p("ia"), p("baudelAIre")])), ["baudelAIre", "ia"]);
        assert_eq!(handles(with_replied(Some(p("ia")), vec![])), ["ia"]);
        assert_eq!(handles(with_replied(None, vec![p("venAIr")])), ["venAIr"]);
    }

    #[test]
    fn reply_client_ids_differ_between_personas() {
        let trigger = Uuid::nil();
        assert_eq!(reply_client_id(p("ia"), trigger), format!("ai-reply-{trigger}"), "unchanged for ia");
        assert_eq!(reply_client_id(p("ratafarAI"), trigger), format!("ai-reply-{trigger}-ratafarAI"));
        let ids: std::collections::HashSet<_> = PERSONAS.iter().map(|persona| reply_client_id(persona, trigger)).collect();
        assert_eq!(ids.len(), PERSONAS.len());
    }

    #[test]
    fn group_slots_run_out_then_come_back_after_the_window() {
        let conv = Uuid::new_v4();
        let start = Instant::now();
        for _ in 0..MAX_REPLIES_PER_GROUP {
            assert!(take_group_slot(conv, start));
        }
        assert!(!take_group_slot(conv, start + Duration::from_secs(1)));
        assert!(take_group_slot(Uuid::new_v4(), start), "another group has its own slots");
        assert!(take_group_slot(conv, start + GROUP_WINDOW));
    }
}
