//! `/qui [question]`: the server draws a human member of the conversation (the author included; no AI, no deleted
//! account). The author's message is stored (« Qui … ? », with the app's `client_id`), and bije_app answers it with
//! the name (`client_id` `qui-reply:<message id>`).
use uuid::Uuid;

use crate::{
    dto::MessageDto,
    error::{AppError, AppResult},
    events,
    messages::{advance_read_if_caught_up, post_message_with, NewMessage, SendMessageReq},
    state::AppState,
    system_user::SYSTEM_USER_ID,
};

/// The author's message (#319): each `/qui` becomes « qui » (« Qui » at the very start); `/qui` alone « Qui ? ».
/// « /qui fait la vaisselle ? » → « Qui fait la vaisselle ? », « À /qui de payer ? » → « À qui de payer ? ».
pub fn question_body(text: &str) -> String {
    let mut out = String::new();
    let mut last = 0;
    for hit in super::hits(text).into_iter().filter(|h| h.command.name == "qui") {
        out.push_str(&text[last..hit.start]);
        out.push_str(if hit.start == 0 { "Qui" } else { "qui" });
        last = hit.end;
    }
    out.push_str(&text[last..]);
    let out = out.trim().to_string();
    if out == "Qui" {
        "Qui ?".to_string()
    } else {
        out
    }
}

/// How many people a text draws: one per `/qui` (at least one).
pub fn draw_count(text: &str) -> usize {
    super::hits(text).iter().filter(|h| h.command.name == "qui").count().max(1)
}

/// bije_app's answer: `🎯 Justin`, `🎯 Justin, Léa`.
pub fn answer_body(drawn: &[String]) -> String {
    format!("🎯 {}", drawn.join(", "))
}

/// `count` different humans (everyone when there are fewer).
async fn draw(state: &AppState, conversation_id: Uuid, count: usize) -> AppResult<Vec<String>> {
    let drawn: Vec<String> = sqlx::query_scalar(
        "SELECT u.display_name FROM members m JOIN users u ON u.id = m.user_id
          WHERE m.conversation_id = $1 AND u.kind = 'human' AND u.deleted_at IS NULL
          ORDER BY random() LIMIT $2",
    )
    .bind(conversation_id)
    .bind(count as i64)
    .fetch_all(&state.db)
    .await?;
    if drawn.is_empty() {
        return Err(AppError::internal("no human member to draw"));
    }
    Ok(drawn)
}

/// bije_app's message, never pushed to the author who asked; read for them when they were caught up.
async fn post_answer(state: &AppState, author_id: Uuid, msg: NewMessage) -> AppResult<(MessageDto, bool)> {
    let (message, created) = post_message_with(state, msg, &[author_id]).await?;
    if created {
        let mut tx = events::begin(&state.db).await?;
        let changed = advance_read_if_caught_up(&mut tx, message.conversation_id, author_id, message.seq).await?;
        tx.commit().await?;
        if changed {
            events::poke_conversation(state, message.conversation_id).await;
        }
    }
    Ok((message, created))
}

/// `text`: the whole message as typed.
pub async fn run(state: &AppState, author_id: Uuid, conversation_id: Uuid, text: &str, req: &SendMessageReq) -> AppResult<(MessageDto, bool)> {
    let (message, created) = super::post_authors(state, author_id, conversation_id, question_body(text), req).await?;
    ensure_answer(state, author_id, &message, draw_count(text)).await?;
    Ok((message, created))
}

/// bije_app's answer to the author's `Qui …` message, unless it is there already (`qui-reply:<message id>`).
pub async fn ensure_answer(state: &AppState, author_id: Uuid, message: &MessageDto, count: usize) -> AppResult<()> {
    let client_id = format!("qui-reply:{}", message.id);
    if crate::messages::find_by_client_id(&state.db, SYSTEM_USER_ID, &client_id).await?.is_some() {
        return Ok(());
    }
    let drawn = draw(state, message.conversation_id, count).await?;
    post_answer(state, author_id, NewMessage {
        conversation_id: message.conversation_id,
        author_id: SYSTEM_USER_ID,
        kind: "text".into(),
        body: answer_body(&drawn),
        media_id: None,
        reply_to_id: Some(message.id),
        client_id: Some(client_id),
        via_agent: false,
        poll: None,
        bijou_card: None,
        translation: None,
    })
    .await?;
    Ok(())
}
