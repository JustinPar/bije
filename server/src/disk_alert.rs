//! Disk alert (#187): when the account's home holds more than `DISK_ALERT_GB`, bije_app posts a message
//! in the group chosen with `server alert-group <name>` (members get the usual push). At the crossing,
//! then once a week while it stays above: the daily task runs at each start too, a deployment never
//! repeats it.
use sqlx::PgPool;
use uuid::Uuid;

use crate::{
    dto::BOT_USER_ID,
    error::AppResult,
    group_setting,
    messages::{post_message, NewMessage},
    state::AppState,
    system_user::SYSTEM_USER_ID,
};

/// An alert posted less than this many days ago is not repeated.
const REPEAT_DAYS: i32 = 7;

/// `client_id` prefix of the alerts, also how the last one is found.
const CLIENT_ID_PREFIX: &str = "disk-alert-";

/// What counts against the account's quota, in bytes: the home and the database (alwaysdata counts
/// both), with `media/` named apart in the message.
#[derive(Debug, Clone, Copy, Default)]
pub struct Usage {
    pub home: u64,
    pub database: Option<u64>,
    pub media: Option<u64>,
}

impl Usage {
    pub fn total(&self) -> u64 {
        self.home.saturating_add(self.database.unwrap_or(0))
    }
}

/// `pg_database_size` of the server's own database.
pub async fn database_size(db: &PgPool) -> AppResult<u64> {
    let bytes: i64 = sqlx::query_scalar("SELECT pg_database_size(current_database())").fetch_one(db).await?;
    Ok(u64::try_from(bytes).unwrap_or(0))
}

/// Posts the alert when the usage is above the limit and none was posted this week. Returns whether
/// one was posted.
pub async fn alert_if_over(state: &AppState, usage: Usage) -> AppResult<bool> {
    let config = &state.config;
    if config.disk_alert_gb <= 0.0 || (usage.total() as f64) <= config.disk_alert_gb * 1e9 {
        return Ok(false);
    }
    let Some(conversation_id) = alert_group(&state.db).await? else { return Ok(false) };
    let recent: bool = sqlx::query_scalar(
        "SELECT EXISTS (SELECT 1 FROM messages WHERE conversation_id = $1 AND author_id = ANY($2)
           AND client_id LIKE $3 AND created_at > now() - make_interval(days => $4))",
    )
    .bind(conversation_id)
    // @ia posted the alerts before bije_app (#213): one of its alerts this week counts too.
    .bind([BOT_USER_ID, SYSTEM_USER_ID])
    .bind(format!("{CLIENT_ID_PREFIX}%"))
    .bind(REPEAT_DAYS)
    .fetch_one(&state.db)
    .await?;
    if recent {
        return Ok(false);
    }
    let (_, created) = post_message(state, NewMessage {
        conversation_id,
        author_id: SYSTEM_USER_ID,
        kind: "text".into(),
        body: body(usage, config.disk_alert_gb),
        media_id: None,
        reply_to_id: None,
        client_id: Some(format!("{CLIENT_ID_PREFIX}{}", Uuid::new_v4())),
        via_agent: false,
        poll: None,
        bijou_card: None,
        translation: None,
    })
    .await?;
    Ok(created)
}

const SETTING: &str = "disk_alert_group";

/// The group the alert goes to, `None` until one is chosen (or once it is gone).
pub async fn alert_group(db: &PgPool) -> AppResult<Option<Uuid>> {
    group_setting::group(db, SETTING).await
}

/// `server alert-group [<group name or id> | off]`: shows, chooses or removes the alert's group.
pub async fn alert_group_command(db: &PgPool, arg: Option<&str>) -> anyhow::Result<String> {
    group_setting::command(db, SETTING, "Alerte disque", "alert-group", arg).await
}

/// « ⚠️ Espace disque du serveur : 12,4 Go utilisés, au-dessus du seuil de 12 Go (dont médias : 4,1 Go, base : 18 Mo). »
pub fn body(usage: Usage, limit_gb: f64) -> String {
    let parts: Vec<String> = [("médias", usage.media), ("base", usage.database)]
        .into_iter()
        .filter_map(|(name, bytes)| bytes.map(|b| format!("{name}\u{a0}: {}", size(b))))
        .collect();
    let detail = if parts.is_empty() { String::new() } else { format!(" (dont {})", parts.join(", ")) };
    format!(
        "⚠️ Espace disque du serveur\u{a0}: {} utilisés, au-dessus du seuil de {}\u{a0}Go{detail}. \
         Prochain rappel dans {REPEAT_DAYS}\u{a0}jours si rien ne change.",
        size(usage.total()),
        gb(limit_gb),
    )
}

/// « 12,4 Go », or « 32 Mo » under a gigabyte, where tenths of a gigabyte would read « 0 Go ».
fn size(bytes: u64) -> String {
    let megabytes = (bytes as f64 / 1e6).round();
    if megabytes < 1000.0 {
        format!("{megabytes}\u{a0}Mo")
    } else {
        format!("{}\u{a0}Go", gb(bytes as f64 / 1e9))
    }
}

/// One decimal with a French comma, none when it is a whole number: « 12,4 », « 12 ».
fn gb(value: f64) -> String {
    let rounded = (value * 10.0).round() / 10.0;
    if rounded.fract() == 0.0 { format!("{rounded:.0}") } else { format!("{rounded:.1}").replace('.', ",") }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_message_gives_the_usage_the_limit_the_media_and_the_database() {
        let usage = Usage { home: 12_000_000_000, database: Some(400_000_000), media: Some(4_100_000_000) };
        assert_eq!(
            body(usage, 12.0),
            "⚠️ Espace disque du serveur\u{a0}: 12,4\u{a0}Go utilisés, au-dessus du seuil de 12\u{a0}Go \
             (dont médias\u{a0}: 4,1\u{a0}Go, base\u{a0}: 400\u{a0}Mo). Prochain rappel dans 7\u{a0}jours si rien ne change."
        );
        let home_only = Usage { home: 13_000_000_000, ..Usage::default() };
        assert!(body(home_only, 12.5).contains("13\u{a0}Go utilisés, au-dessus du seuil de 12,5\u{a0}Go."));
    }

    #[test]
    fn sizes_under_one_gigabyte_are_in_megabytes() {
        let usage = Usage { home: 6_700_000_000, database: Some(18_400_000), media: Some(32_000_000) };
        assert!(body(usage, 1.0).contains("(dont médias\u{a0}: 32\u{a0}Mo, base\u{a0}: 18\u{a0}Mo)"));
        let tiny = Usage { home: 500_000_000, ..Usage::default() };
        assert!(body(tiny, 0.4).contains("500\u{a0}Mo utilisés, au-dessus du seuil de 0,4\u{a0}Go."));
        assert_eq!(size(999_700_000), "1\u{a0}Go");
    }
}
