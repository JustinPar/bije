//! Bijou cards: `bijou` messages in a conversation (the origin card and the shares).
//!
//! A card goes to every member of the conversation, invited or not, so the shared form (`message_bijou`, in
//! events and fan-out) only shows a private Bijou's name, date and banner. Answers made for one reader
//! (`attach_for_reader`) carry the full card when that reader sees the Bijou.

use std::collections::HashMap;

use serde_json::json;
use sqlx::{PgConnection, PgPool};
use uuid::Uuid;

use super::{rules, store, store::BijouRow, text, BijouCardDto};
use crate::{
    dto::{MessageDto, MESSAGE_COLUMNS},
    error::AppResult,
    events::{self, EventType},
    messages::{post_message, NewMessage},
    state::AppState,
};

/// The line above a card.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum CardHeader {
    /// The Bijou was created from this conversation.
    Created,
    /// Someone shared it here.
    Shared,
}

impl CardHeader {
    pub fn as_str(&self) -> &'static str {
        match self {
            CardHeader::Created => "created",
            CardHeader::Shared => "shared",
        }
    }
}

/// The card a `bijou` message carries (`NewMessage.bijou_card`).
#[derive(Debug, Clone)]
pub struct CardRef {
    pub bijou_id: Uuid,
    pub header: CardHeader,
    /// Just told by the invitation notification: the card itself is not pushed to them.
    pub already_notified: Vec<Uuid>,
}

/// Stores the card of a new message, inside the message's transaction.
pub async fn insert(conn: &mut PgConnection, message_id: Uuid, card: &CardRef) -> AppResult<()> {
    sqlx::query("INSERT INTO bijou_cards (message_id, bijou_id, header) VALUES ($1, $2, $3)")
        .bind(message_id)
        .bind(card.bijou_id)
        .bind(card.header.as_str())
        .execute(conn)
        .await?;
    Ok(())
}

/// The body of a card, the text older apps show; the place is left out for a private Bijou, since everyone in the
/// conversation reads it.
fn fallback(row: &BijouRow) -> String {
    let location = if row.is_public() { row.location.as_deref() } else { None };
    text::fallback_body(&row.title, row.starts_at, location)
}

/// Posts the card of `row` in a conversation, as `author`, with its fallback body.
pub async fn post_card(
    state: &AppState,
    row: &BijouRow,
    conversation_id: Uuid,
    author: Uuid,
    header: CardHeader,
    client_id: Option<String>,
    already_notified: Vec<Uuid>,
) -> AppResult<(MessageDto, bool)> {
    post_message(state, NewMessage {
        conversation_id,
        author_id: author,
        kind: "bijou".to_string(),
        body: fallback(row),
        media_id: None,
        reply_to_id: None,
        client_id,
        via_agent: false,
        poll: None,
        bijou_card: Some(CardRef { bijou_id: row.id, header, already_notified }),
        translation: None,
    })
    .await
}

/// Completes the cards of `messages` for `viewer`: the full card when they see the Bijou, else the shared one;
/// `my_status` is their answer (null without one).
pub async fn attach_for_reader(db: &PgPool, viewer: Uuid, messages: &mut [MessageDto]) -> AppResult<()> {
    let bijou_ids: Vec<Uuid> = messages.iter().filter_map(|m| m.bijou.as_ref().map(|b| b.0.id)).collect();
    if bijou_ids.is_empty() {
        return Ok(());
    }
    let mut conn = db.acquire().await?;
    // What the viewer is to each Bijou: Some(answer) when they see it.
    let mut seen: HashMap<Uuid, Option<Option<super::Status>>> = HashMap::new();
    for id in bijou_ids {
        if seen.contains_key(&id) {
            continue;
        }
        let entry = match store::read(&mut conn, id).await? {
            Some(row) => {
                let v = store::viewer(&mut conn, &row, viewer).await?;
                rules::can_see(row.is_public(), &v).then_some(v.status)
            }
            None => None,
        };
        seen.insert(id, entry);
    }
    let full_ids: Vec<Uuid> = messages
        .iter()
        .filter(|m| m.bijou.as_ref().is_some_and(|b| matches!(seen.get(&b.0.id), Some(Some(_)))))
        .map(|m| m.id)
        .collect();
    let full: Vec<(Uuid, sqlx::types::Json<BijouCardDto>)> =
        sqlx::query_as("SELECT message_id, bijou_card(bijou_id, header, true) FROM bijou_cards WHERE message_id = ANY($1)")
            .bind(&full_ids)
            .fetch_all(&mut *conn)
            .await?;
    let mut full: HashMap<Uuid, BijouCardDto> = full.into_iter().map(|(id, card)| (id, card.0)).collect();
    for m in messages.iter_mut() {
        let Some(card) = m.bijou.as_mut() else { continue };
        let status = seen.get(&card.0.id).copied().flatten();
        if let Some(complete) = full.remove(&m.id) {
            card.0 = complete;
        }
        card.0.my_status = Some(status.flatten());
    }
    Ok(())
}

/// After a change to the Bijou, inside the caller's transaction: the fallback body of each card still shown follows
/// the Bijou as it now stands (a Bijou gone private loses its place there), then `message.updated` for each.
/// Returns their conversations, to poke after the commit.
pub async fn refresh_cards(conn: &mut events::EventTx, bijou_id: Uuid) -> AppResult<Vec<Uuid>> {
    if let Some(row) = store::read(conn, bijou_id).await? {
        sqlx::query(
            "UPDATE messages SET body = $2
             WHERE id IN (SELECT message_id FROM bijou_cards WHERE bijou_id = $1) AND deleted_at IS NULL AND body <> $2",
        )
        .bind(bijou_id)
        .bind(fallback(&row))
        .execute(&mut **conn)
        .await?;
    }
    let cards = sqlx::query_as::<_, MessageDto>(&format!(
        "SELECT {MESSAGE_COLUMNS} FROM messages
         WHERE id IN (SELECT message_id FROM bijou_cards WHERE bijou_id = $1) AND deleted_at IS NULL
         ORDER BY conversation_id, seq"
    ))
    .bind(bijou_id)
    .fetch_all(&mut **conn)
    .await?;
    let mut conversations = Vec::new();
    for message in cards {
        events::emit(conn, Some(message.conversation_id), EventType::MessageUpdated, &json!({ "message": message })).await?;
        conversations.push(message.conversation_id);
    }
    conversations.dedup();
    Ok(conversations)
}
