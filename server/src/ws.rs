use std::time::Duration;

use axum::{
    extract::{
        ws::{Message, WebSocket, WebSocketUpgrade},
        State,
    },
    http::{header::ORIGIN, HeaderMap},
    response::Response,
};
use futures::{SinkExt, StreamExt};
use serde::Deserialize;
use tokio::sync::mpsc::{unbounded_channel, UnboundedSender};
use uuid::Uuid;

use crate::{
    auth::extractor::AuthUser,
    authz,
    error::{AppError, AppResult, ErrorCode},
    events,
    presence::ServerMessage,
    state::AppState,
};

pub const IDLE_TIMEOUT: Duration = Duration::from_secs(90);

/// Frames sent client -> server over the WebSocket.
#[derive(Debug, Deserialize, utoipa::ToSchema)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum ClientMessage {
    /// I am typing in this conversation.
    Typing { conversation_id: Uuid },
    /// Send one about every 30 s: after 90 s without any frame the server closes the socket.
    Ping,
}

/// A cookie session's socket must come from the site itself: another site's page would carry the
/// cookie too (cross-site WebSocket hijacking). The apps' Bearer sockets send no Origin.
#[utoipa::path(
    get,
    path = "/ws",
    operation_id = "websocket",
    tag = "Realtime",
    summary = r#"WebSocket"#,
    description = r#"A WebSocket (`wss://…/ws`) authenticated like the rest: the `Authorization` header on the opening request (a browser uses its cookie, with `Origin` equal to the site's address). JSON text frames only.

- The server sends `poke` when something changes: then call `GET /sync`. Nothing is replayed after a cut: always sync after (re)connecting.
- The client sends `{"type":"ping"}` about every 30 s; after 90 s without any frame the server closes.
- A connected device that sent a frame less than 40 s ago gets no push notification: the `poke` is enough.

One connection per device: the newest replaces the older one."#,
    responses(
        (status = 101, description = r#"Connection open. Server frames: `ServerMessage`; client frames: `ClientMessage`."#, body = Vec<crate::presence::ServerMessage>),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 403, description = r#"`forbidden`: a web session from another origin."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn ws_handler(
    auth: AuthUser,
    State(state): State<AppState>,
    headers: HeaderMap,
    ws: WebSocketUpgrade,
) -> Result<Response, AppError> {
    if auth.via_cookie && !origin_is_site(&headers, &state.config.public_url) {
        return Err(AppError::new(ErrorCode::Forbidden, "websocket origin not allowed"));
    }
    Ok(ws.on_upgrade(move |socket| handle_socket(socket, state, auth)))
}

/// The request comes from a page of the site itself (`Origin` = `PUBLIC_URL`). Also used by `/mcp`.
pub(crate) fn origin_is_site(headers: &HeaderMap, public_url: &str) -> bool {
    headers.get(ORIGIN).and_then(|v| v.to_str().ok()) == Some(public_url.trim_end_matches('/'))
}

/// Users sharing at least one conversation with `user_id` (excluding them).
async fn contacts_of(state: &AppState, user_id: Uuid) -> AppResult<Vec<Uuid>> {
    let rows: Vec<(Uuid,)> = sqlx::query_as(
        "SELECT DISTINCT m2.user_id FROM members m1
         JOIN members m2 ON m2.conversation_id = m1.conversation_id
         WHERE m1.user_id = $1 AND m2.user_id <> $1",
    )
    .bind(user_id)
    .fetch_all(&state.db)
    .await?;
    Ok(rows.into_iter().map(|(id,)| id).collect())
}

async fn broadcast_presence(state: &AppState, user_id: Uuid, online: bool) {
    match contacts_of(state, user_id).await {
        Ok(contacts) => state.presence.send_to_users(&contacts, ServerMessage::Presence { user_id, online }),
        Err(e) => tracing::warn!(error = %e, "presence broadcast failed"),
    }
}

async fn handle_client_frame(state: &AppState, auth: &AuthUser, me: &UnboundedSender<ServerMessage>, text: &str) {
    let Ok(msg) = serde_json::from_str::<ClientMessage>(text) else {
        tracing::debug!(frame = text, "ignored malformed ws frame");
        return;
    };
    match msg {
        ClientMessage::Ping => {
            let _ = me.send(ServerMessage::Pong);
        }
        ClientMessage::Typing { conversation_id } => {
            if authz::require_member(&state.db, conversation_id, auth.user_id).await.is_err() {
                return;
            }
            if let Ok(members) = events::member_user_ids(&state.db, conversation_id).await {
                let others: Vec<Uuid> = members.into_iter().filter(|u| *u != auth.user_id).collect();
                state.presence.send_to_users(&others, ServerMessage::Typing { conversation_id, user_id: auth.user_id });
            }
        }
    }
}

async fn handle_socket(socket: WebSocket, state: AppState, auth: AuthUser) {
    let (mut sink, mut stream) = socket.split();
    let (tx, mut rx) = unbounded_channel::<ServerMessage>();

    let was_online = state.presence.is_user_online(auth.user_id);
    let conn_id = state.presence.connect(auth.device_id, auth.user_id, tx.clone());
    if !was_online {
        broadcast_presence(&state, auth.user_id, true).await;
    }

    let writer = tokio::spawn(async move {
        while let Some(msg) = rx.recv().await {
            let Ok(text) = serde_json::to_string(&msg) else { continue };
            if sink.send(Message::Text(text.into())).await.is_err() {
                break;
            }
        }
        let _ = sink.close().await;
    });

    loop {
        let frame = tokio::time::timeout(IDLE_TIMEOUT, stream.next()).await;
        if matches!(frame, Ok(Some(Ok(_)))) {
            state.presence.touch(auth.device_id, conn_id);
        }
        match frame {
            Ok(Some(Ok(Message::Text(text)))) => handle_client_frame(&state, &auth, &tx, text.as_str()).await,
            Ok(Some(Ok(Message::Close(_)))) | Ok(Some(Err(_))) | Ok(None) => break,
            Ok(Some(Ok(_))) => {} // binary, protocol ping/pong: ignored, but they reset the idle timer
            Err(_) => {
                tracing::debug!(device = %auth.device_id, "ws idle timeout");
                break;
            }
        }
    }

    state.presence.disconnect(auth.device_id, conn_id);
    drop(tx);
    writer.abort();
    if !state.presence.is_user_online(auth.user_id) {
        broadcast_presence(&state, auth.user_id, false).await;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn client_frames_parse() {
        let id = Uuid::new_v4();
        let m: ClientMessage = serde_json::from_str(&format!(r#"{{"type":"typing","conversation_id":"{id}"}}"#)).unwrap();
        assert!(matches!(m, ClientMessage::Typing { conversation_id } if conversation_id == id));
        assert!(matches!(serde_json::from_str::<ClientMessage>(r#"{"type":"ping"}"#).unwrap(), ClientMessage::Ping));
        assert!(serde_json::from_str::<ClientMessage>(r#"{"type":"nope"}"#).is_err());
    }
}
