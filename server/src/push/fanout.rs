use uuid::Uuid;

use super::{relay::RelayKey, Alert, PushError, PushNotification, PushProvider};
use crate::{dto::MessageDto, error::AppResult, state::AppState, tasks::spawn_background};

pub const BODY_MAX_CHARS: usize = 180;

/// At most `BODY_MAX_CHARS` characters, then `…`.
fn shorten(body: &str) -> String {
    if body.chars().count() > BODY_MAX_CHARS {
        let mut b: String = body.chars().take(BODY_MAX_CHARS).collect();
        b.push('…');
        b
    } else {
        body.to_string()
    }
}

/// Body of the notification of an animated `image` message (caption not shown, as for a photo).
pub const GIF_BODY: &str = "GIF";

/// (title, body) of the notification for a new message. `voice_duration_ms`: for `voice` messages;
/// `file_name`: for `file` messages; `animated`: an `image` message that is a GIF (`MessageDto.image`).
#[allow(clippy::too_many_arguments)]
pub fn build_alert(
    author: &str,
    conversation_kind: &str,
    conversation_title: Option<&str>,
    message_kind: &str,
    body: &str,
    voice_duration_ms: Option<i64>,
    file_name: Option<&str>,
    animated: bool,
) -> (String, String) {
    let title = match (conversation_kind, conversation_title) {
        ("group", Some(t)) => format!("{author} dans {t}"),
        _ => author.to_string(),
    };
    let body = match message_kind {
        "image" if animated => GIF_BODY.to_string(),
        "image" => "📷 Photo".to_string(),
        "voice" => format!("🎤 Message vocal ({})", crate::media::audio::format_duration(voice_duration_ms.unwrap_or(0))),
        "video" => format!("🎬 Vidéo ({})", crate::media::audio::format_duration(voice_duration_ms.unwrap_or(0))),
        "file" => shorten(&format!("📎 {}", file_name.unwrap_or(crate::media::file::DEFAULT_NAME))),
        // `body` is the poll's question.
        "poll" => shorten(&format!("📊 {body}")),
        // `body` is the Bijou's name.
        "bijou" => shorten(&format!("💎 {body}")),
        _ => shorten(body),
    };
    (title, body)
}

/// The author as notifications name a message their AI agent sent.
pub fn agent_author(author: &str) -> String {
    format!("{author} (via son IA)")
}

/// Title of the notification for someone mentioned in the message.
pub fn build_mention_title(author: &str, conversation_kind: &str, conversation_title: Option<&str>) -> String {
    match (conversation_kind, conversation_title) {
        ("group", Some(t)) => format!("{author} te mentionne dans {t}"),
        _ => format!("{author} te mentionne"),
    }
}

#[derive(sqlx::FromRow)]
struct Recipient {
    device_id: Uuid,
    user_id: Uuid,
    apns_token: Option<String>,
    fcm_token: Option<String>,
    web_push: Option<String>,
    computes_badge: bool,
    push_key: Option<String>,
    push_key_id: Option<String>,
    apns_sandbox: bool,
    muted: bool,
}

/// A device's tokens, each with its provider (a device has at most one in practice).
fn targets(apns: Option<String>, fcm: Option<String>, web: Option<String>) -> impl Iterator<Item = (PushProvider, String)> {
    apns.map(|t| (PushProvider::Apns, t))
        .into_iter()
        .chain(fcm.map(|t| (PushProvider::Fcm, t)))
        .chain(web.map(|t| (PushProvider::WebPush, t)))
}

/// The badge sent to a device: none for an app that computes its own (`devices.computes_badge`), on APNs only.
fn badge_of(provider: PushProvider, computes_badge: bool, badge: u32) -> Option<u32> {
    (provider != PushProvider::Apns || !computes_badge).then_some(badge)
}

/// Unread messages over all my conversations, plus 1 for each one marked unread with nothing to read.
pub async fn badge_for(state: &AppState, user_id: Uuid) -> AppResult<u32> {
    let total: i64 = sqlx::query_scalar(
        "SELECT COALESCE(SUM(c.last_seq - m.last_read_seq
                             + CASE WHEN m.marked_unread AND c.last_seq <= m.last_read_seq THEN 1 ELSE 0 END), 0)::bigint
         FROM members m JOIN conversations c ON c.id = m.conversation_id
         WHERE m.user_id = $1",
    )
    .bind(user_id)
    .fetch_one(&state.db)
    .await?;
    Ok(total.clamp(0, u32::MAX as i64) as u32)
}

/// A device counts as online for push only if it sent a frame this recently. Clients ping
/// every 30 s; a suspended iOS app keeps its socket open without sending anything.
pub const ONLINE_FRESHNESS: std::time::Duration = std::time::Duration::from_secs(40);

/// The server can send this device's notification itself, in clear, when the relay fails: it has its own keys for
/// the provider (and, for Apple, for the device's environment: a sandbox token is refused by production).
pub fn can_send_directly(state: &AppState, key: &RelayKey, provider: PushProvider) -> bool {
    match provider {
        PushProvider::Apns => state.config.apns.as_ref().is_some_and(|apns| apns.sandbox == key.apns_sandbox),
        PushProvider::Fcm => state.config.fcm_service_account.is_some(),
        PushProvider::WebPush => false,
    }
}

/// Sends `n`: through the relay, sealed, to a device with a key (`key`) when the server has a relay; directly
/// otherwise (a no-op without the server's own keys for that provider). When the relay fails for another reason
/// than an invalid device token, the server sends directly if it can (the content in clear, as for an older app).
async fn deliver(state: &AppState, device_id: Uuid, key: Option<&RelayKey>, n: PushNotification) {
    let token = n.device_token.clone();
    let column = n.provider.token_column();
    let result = match (key, &state.relay, n.provider) {
        (Some(key), Some(relay), PushProvider::Apns | PushProvider::Fcm) => match relay.send(key, &n).await {
            Err(PushError::Other(reason)) if can_send_directly(state, key, n.provider) => {
                tracing::warn!(device = %device_id, %reason, "push relay failed: sending directly, in clear");
                match state.push.send(n).await {
                    // The relay knows the token: not a reason to forget it.
                    Err(PushError::InvalidToken(reason)) => Err(PushError::Other(format!("direct fallback: {reason}"))),
                    other => other,
                }
            }
            other => other,
        },
        _ => state.push.send(n).await,
    };
    match result {
        Ok(()) => {}
        Err(PushError::InvalidToken(reason)) => {
            // APNs: usually APNS_SANDBOX does not match the build type, which wipes every token.
            tracing::warn!(device = %device_id, %reason, column, "clearing invalid push token");
            // Only clear the token that failed: the device may have re-registered meanwhile.
            if let Err(e) = sqlx::query(&format!("UPDATE devices SET {column} = NULL WHERE id = $1 AND {column} = $2"))
                .bind(device_id)
                .bind(&token)
                .execute(&state.db)
                .await
            {
                tracing::warn!(error = %e, "failed to clear invalid push token");
            }
        }
        Err(PushError::Other(e)) => tracing::warn!(error = %e, device = %device_id, "push failed"),
    }
}

/// Notifies the conversation's members about `message`. Runs in the background after the commit
/// (`spawn_new_message`); public so tests can run it at a chosen moment.
pub async fn new_message(state: &AppState, message: &MessageDto) -> AppResult<()> {
    new_message_except(state, message, &[]).await
}

/// `new_message`, leaving out `skip` (people already told otherwise, such as a Bijou's invitees).
pub async fn new_message_except(state: &AppState, message: &MessageDto, skip: &[Uuid]) -> AppResult<()> {
    if message.kind == "system" {
        return Ok(()); // « X a rejoint la conversation » and the like never push
    }
    // The author as named in this group: `Le Baron @Rob` with a nickname (#261).
    let (conv_kind, conv_title, author_name, author_nickname, author_kind): (String, Option<String>, String, Option<String>, String) = sqlx::query_as(
        "SELECT c.kind, c.title, u.display_name,
                (SELECT m.nickname FROM members m WHERE m.conversation_id = c.id AND m.user_id = u.id), u.kind
         FROM conversations c, users u WHERE c.id = $1 AND u.id = $2",
    )
    .bind(message.conversation_id)
    .bind(message.author_id)
    .fetch_one(&state.db)
    .await?;
    // Only members at send time: the fan-out runs after the commit, and someone added meanwhile
    // must not be notified about a message from before they joined.
    let recipients = sqlx::query_as::<_, Recipient>(
        "SELECT d.id AS device_id, d.user_id, d.apns_token, d.fcm_token, d.web_push, d.computes_badge,
                d.push_key, d.push_key_id, d.apns_sandbox,
                (m.muted_until IS NOT NULL AND m.muted_until > now()) AS muted
         FROM members m
         JOIN users u ON u.id = m.user_id AND u.kind = 'human'
         JOIN devices d ON d.user_id = m.user_id
                       AND (d.apns_token IS NOT NULL OR d.fcm_token IS NOT NULL OR d.web_push IS NOT NULL)
         WHERE m.conversation_id = $1 AND m.user_id <> $2 AND m.joined_at <= $3
           -- Nothing from someone the member blocked (#3), mentions included.
           AND NOT EXISTS (SELECT 1 FROM blocks b WHERE b.blocker_id = m.user_id AND b.blocked_id = $2)",
    )
    .bind(message.conversation_id)
    .bind(message.author_id)
    .bind(message.created_at)
    .fetch_all(&state.db)
    .await?;
    // Human members mentioned by display name or nickname (same rule as @ia). Only a human author's mention
    // counts: the bot's text is generated, so it must not break through anyone's mute. The author's own
    // names stay in the list, so that the longest match is the same as in the apps.
    let names: Vec<(Uuid, String, Option<String>)> = sqlx::query_as(
        "SELECT u.id, u.display_name, m.nickname FROM members m JOIN users u ON u.id = m.user_id AND u.kind = 'human'
         WHERE m.conversation_id = $1 AND (m.joined_at <= $2 OR m.user_id = $3) ORDER BY m.joined_at, u.id",
    )
    .bind(message.conversation_id)
    .bind(message.created_at)
    .bind(message.author_id)
    .fetch_all(&state.db)
    .await?;
    // A poll is read by its question, not by the fallback body of older apps.
    // Likewise a Bijou card, by its name.
    let text = match (&message.poll, &message.bijou) {
        (Some(p), _) => p.0.question.as_str(),
        (None, Some(b)) => b.0.title.as_str(),
        _ => message.body.as_str(),
    };
    let mentioned: std::collections::HashSet<Uuid> = if author_kind == "human" {
        crate::mentions::mentioned_members(text, &names).into_iter().filter(|id| *id != message.author_id).collect()
    } else {
        Default::default()
    };

    // A voice message's or a video's duration.
    let voice_ms = message.voice.as_ref().map(|v| v.0.duration_ms).or(message.video.as_ref().map(|v| v.0.duration_ms));
    let file_name = message.file.as_ref().map(|f| f.0.name.as_str());
    let animated = message.image.as_ref().is_some_and(|i| i.0.animated);
    // « Martin (via son IA) » when the author's agent wrote it.
    let author_name = crate::nicknames::text(&author_name, author_nickname.as_deref());
    let author_name = if message.via_agent { agent_author(&author_name) } else { author_name };
    let (title, body) =
        build_alert(&author_name, &conv_kind, conv_title.as_deref(), message.kind.as_str(), text, voice_ms, file_name, animated);
    let mention_title = build_mention_title(&author_name, &conv_kind, conv_title.as_deref());
    let server = crate::server_info::server_url(&state.config);
    for r in recipients {
        if skip.contains(&r.user_id) {
            continue;
        }
        let is_mention = mentioned.contains(&r.user_id);
        // A mention breaks through mute; otherwise a muted conversation stays silent.
        if r.muted && !is_mention {
            continue;
        }
        if state.presence.is_device_active(r.device_id, ONLINE_FRESHNESS) {
            continue; // the WebSocket poke is enough
        }
        let badge = badge_for(state, r.user_id).await?;
        let key = RelayKey::from_columns(r.push_key.as_deref(), r.push_key_id.as_deref(), r.apns_sandbox);
        for (provider, token) in targets(r.apns_token, r.fcm_token, r.web_push) {
            deliver(state, r.device_id, key.as_ref(), PushNotification {
                provider,
                device_token: token,
                alert: Some(Alert { title: if is_mention { mention_title.clone() } else { title.clone() }, body: body.clone() }),
                badge: badge_of(provider, r.computes_badge, badge),
                server: server.clone(),
                thread_id: Some(message.conversation_id.to_string()),
                conversation_id: Some(message.conversation_id),
                seq: Some(message.seq),
                message_id: Some(message.id),
                bijou_id: None,
                bijou_event: None,
                silent: false,
            })
            .await;
        }
    }
    Ok(())
}

async fn read_update(state: &AppState, user_id: Uuid, reading_device: Uuid) -> AppResult<()> {
    #[allow(clippy::type_complexity)]
    let devices: Vec<(Uuid, Option<String>, Option<String>, bool, Option<String>, Option<String>, bool)> = sqlx::query_as(
        "SELECT id, apns_token, fcm_token, computes_badge, push_key, push_key_id, apns_sandbox FROM devices
         WHERE user_id = $1 AND id <> $2 AND (apns_token IS NOT NULL OR fcm_token IS NOT NULL)",
    )
    .bind(user_id)
    .bind(reading_device)
    .fetch_all(&state.db)
    .await?;
    if devices.is_empty() {
        return Ok(());
    }
    let badge = badge_for(state, user_id).await?;
    let server = crate::server_info::server_url(&state.config);
    // Still sent to an app that computes its own badge: it wakes the app, which syncs and counts again.
    for (device_id, apns, fcm, computes_badge, push_key, push_key_id, apns_sandbox) in devices {
        if state.presence.is_device_active(device_id, ONLINE_FRESHNESS) {
            continue;
        }
        let key = RelayKey::from_columns(push_key.as_deref(), push_key_id.as_deref(), apns_sandbox);
        // No Web Push here: browsers show a notification for every push, so there are no silent ones.
        for (provider, token) in targets(apns, fcm, None) {
            let n = PushNotification {
                provider,
                device_token: token,
                alert: None,
                badge: badge_of(provider, computes_badge, badge),
                server: server.clone(),
                thread_id: None,
                conversation_id: None,
                seq: None,
                message_id: None,
                bijou_id: None,
                bijou_event: None,
                silent: true,
            };
            deliver(state, device_id, key.as_ref(), n).await;
        }
    }
    Ok(())
}

/// What a person is told about a Bijou (invitation, reminder, change...) or a suggestion.
#[derive(Debug, Clone)]
pub struct Notice {
    pub title: String,
    pub body: String,
    pub bijou_id: Option<Uuid>,
    /// What happened to the Bijou (`PushNotification::bijou_event`).
    pub bijou_event: Option<&'static str>,
    /// Opens this conversation (a suggestion); a Bijou notice opens the Bijou.
    pub conversation_id: Option<Uuid>,
}

#[derive(sqlx::FromRow)]
struct NoticeDevice {
    id: Uuid,
    user_id: Uuid,
    apns_token: Option<String>,
    fcm_token: Option<String>,
    web_push: Option<String>,
    computes_badge: bool,
    push_key: Option<String>,
    push_key_id: Option<String>,
    apns_sandbox: bool,
}

/// Notifies these humans on every device with a token that is not live on the WebSocket. Not a
/// message: no mute, no `seq`, no `message_id`.
pub async fn notify_users(state: &AppState, user_ids: &[Uuid], notice: &Notice) -> AppResult<()> {
    if user_ids.is_empty() {
        return Ok(());
    }
    let devices = sqlx::query_as::<_, NoticeDevice>(
        "SELECT d.id, d.user_id, d.apns_token, d.fcm_token, d.web_push, d.computes_badge,
                d.push_key, d.push_key_id, d.apns_sandbox
         FROM devices d JOIN users u ON u.id = d.user_id AND u.kind = 'human'
         WHERE d.user_id = ANY($1)
           AND (d.apns_token IS NOT NULL OR d.fcm_token IS NOT NULL OR d.web_push IS NOT NULL)",
    )
    .bind(user_ids)
    .fetch_all(&state.db)
    .await?;
    let thread_id = notice.bijou_id.map(|b| format!("bijou-{b}")).or_else(|| notice.conversation_id.map(|c| c.to_string()));
    let server = crate::server_info::server_url(&state.config);
    for d in devices {
        if state.presence.is_device_active(d.id, ONLINE_FRESHNESS) {
            continue;
        }
        // One device whose badge cannot be counted does not stop the others.
        let badge = match badge_for(state, d.user_id).await {
            Ok(badge) => badge,
            Err(error) => {
                tracing::warn!(%error, device = %d.id, "push notice badge failed");
                continue;
            }
        };
        let key = RelayKey::from_columns(d.push_key.as_deref(), d.push_key_id.as_deref(), d.apns_sandbox);
        for (provider, token) in targets(d.apns_token, d.fcm_token, d.web_push) {
            deliver(state, d.id, key.as_ref(), PushNotification {
                provider,
                device_token: token,
                alert: Some(Alert { title: notice.title.clone(), body: notice.body.clone() }),
                badge: badge_of(provider, d.computes_badge, badge),
                server: server.clone(),
                thread_id: thread_id.clone(),
                conversation_id: notice.conversation_id,
                seq: None,
                message_id: None,
                bijou_id: notice.bijou_id,
                bijou_event: notice.bijou_event,
                silent: false,
            })
            .await;
        }
    }
    Ok(())
}

pub fn spawn_notify_users(state: AppState, user_ids: Vec<Uuid>, notice: Notice) {
    spawn_background("push_notice", async move {
        if let Err(e) = notify_users(&state, &user_ids, &notice).await {
            tracing::warn!(error = %e, "push notice failed");
        }
    });
}

pub fn spawn_new_message(state: AppState, message: MessageDto, skip: Vec<Uuid>) {
    spawn_background("push_new_message", async move {
        if let Err(e) = new_message_except(&state, &message, &skip).await {
            tracing::warn!(error = %e, "push fan-out failed");
        }
    });
}

pub fn spawn_read_update(state: AppState, user_id: Uuid, reading_device: Uuid) {
    spawn_background("push_read_update", async move {
        if let Err(e) = read_update(&state, user_id, reading_device).await {
            tracing::warn!(error = %e, "badge push failed");
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn voice_body_shows_the_duration() {
        assert_eq!(build_alert("Alice", "direct", None, "voice", "", Some(42_000), None, false).1, "🎤 Message vocal (0:42)");
        assert_eq!(build_alert("Alice", "direct", None, "voice", "", None, None, false).1, "🎤 Message vocal (0:00)");
    }

    #[test]
    fn alert_titles_and_bodies() {
        assert_eq!(build_alert("Alice", "direct", None, "text", "salut", None, None, false), ("Alice".into(), "salut".into()));
        assert_eq!(build_alert("Alice", "group", Some("Vacances"), "text", "salut", None, None, false).0, "Alice dans Vacances");
        assert_eq!(build_alert("Alice", "group", Some("Vacances"), "image", "légende", None, None, false).1, "📷 Photo");
        assert_eq!(build_alert("Alice", "direct", None, "file", "légende", None, Some("rapport.pdf"), false).1, "📎 rapport.pdf");
        assert_eq!(build_alert("Alice", "direct", None, "file", "", None, None, false).1, "📎 fichier");
        assert_eq!(build_alert("Alice", "direct", None, "video", "légende", Some(42_400), None, false).1, "🎬 Vidéo (0:42)");
        let (_, body) = build_alert("A", "direct", None, "file", "", None, Some(&"x".repeat(300)), false);
        assert_eq!(body.chars().count(), BODY_MAX_CHARS + 1);
        let long = "é".repeat(300);
        let (_, body) = build_alert("A", "direct", None, "text", &long, None, None, false);
        assert_eq!(body.chars().count(), BODY_MAX_CHARS + 1);
        assert!(body.ends_with('…'));
        assert_eq!(build_alert("Léa", "group", Some("Famille"), "poll", "Où dîner ?", None, None, false).1, "📊 Où dîner ?");
    }

    #[test]
    fn a_bijou_card_reads_as_its_name() {
        assert_eq!(
            build_alert("Tony", "group", Some("Famille"), "bijou", "Les 30 ans de Rob", None, None, false),
            ("Tony dans Famille".into(), "💎 Les 30 ans de Rob".into())
        );
    }

    #[test]
    fn an_animated_image_reads_gif() {
        assert_eq!(build_alert("Alice", "group", Some("Vacances"), "image", "légende", None, None, true).1, GIF_BODY);
        assert_eq!(GIF_BODY, "GIF");
        // Only an image message can be a GIF.
        assert_eq!(build_alert("Alice", "direct", None, "text", "salut", None, None, true).1, "salut");
    }

    #[test]
    fn only_apns_drops_the_badge_of_an_app_that_computes_it() {
        assert_eq!(badge_of(PushProvider::Apns, false, 3), Some(3));
        assert_eq!(badge_of(PushProvider::Apns, true, 3), None);
        assert_eq!(badge_of(PushProvider::Fcm, true, 3), Some(3));
        assert_eq!(badge_of(PushProvider::WebPush, true, 3), Some(3));
    }

    #[test]
    fn mention_titles() {
        assert_eq!(build_mention_title("Alice", "group", Some("Vacances")), "Alice te mentionne dans Vacances");
        assert_eq!(build_mention_title("Alice", "direct", None), "Alice te mentionne");
        assert_eq!(build_mention_title(&agent_author("Alice"), "direct", None), "Alice (via son IA) te mentionne");
    }
}
