//! A group chosen with a server command and kept in `server_settings` (#187): where the AI posts the disk
//! alert (`server alert-group`), the release notes (`server release-group`).
use sqlx::PgPool;
use uuid::Uuid;

use crate::error::AppResult;

/// The group chosen for `key`, `None` until one is chosen (or once it is gone).
pub async fn group<'e, E: sqlx::PgExecutor<'e>>(db: E, key: &str) -> AppResult<Option<Uuid>> {
    Ok(sqlx::query_scalar(
        "SELECT c.id FROM server_settings s JOIN conversations c ON c.id::text = s.value AND c.kind = 'group'
         WHERE s.key = $1",
    )
    .bind(key)
    .fetch_optional(db)
    .await?)
}

/// `server <command> [<group name or id> | off]`: shows, chooses or removes the group of `key`. Returns
/// the line to print, starting with `label` (« Alerte disque »); an unknown or ambiguous name is an error
/// naming the candidates.
pub async fn command(db: &PgPool, key: &str, label: &str, command: &str, arg: Option<&str>) -> anyhow::Result<String> {
    let Some(arg) = arg.map(str::trim).filter(|a| !a.is_empty()) else {
        let current: Option<(Uuid, Option<String>)> = sqlx::query_as(
            "SELECT c.id, c.title FROM server_settings s JOIN conversations c ON c.id::text = s.value WHERE s.key = $1",
        )
        .bind(key)
        .fetch_optional(db)
        .await?;
        return Ok(match current {
            Some((id, title)) => format!("{label} : groupe « {} » ({id})", title.unwrap_or_default()),
            None => format!("{label} : aucun groupe choisi (server {command} <nom du groupe>)"),
        });
    };
    if arg == "off" {
        sqlx::query("DELETE FROM server_settings WHERE key = $1").bind(key).execute(db).await?;
        return Ok(format!("{label} : désactivée"));
    }
    let groups: Vec<(Uuid, Option<String>)> = sqlx::query_as(
        "SELECT id, title FROM conversations
         WHERE kind = 'group' AND (id::text = $1 OR lower(title) = lower($1)) ORDER BY created_at",
    )
    .bind(arg)
    .fetch_all(db)
    .await?;
    let (id, title) = match groups.as_slice() {
        [] => anyhow::bail!("aucun groupe « {arg} »"),
        [one] => one.clone(),
        many => {
            let ids: Vec<String> = many.iter().map(|(id, _)| id.to_string()).collect();
            anyhow::bail!("plusieurs groupes « {arg} » : relancer avec l'id voulu ({})", ids.join(", "))
        }
    };
    sqlx::query(
        "INSERT INTO server_settings (key, value) VALUES ($1, $2)
         ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, updated_at = now()",
    )
    .bind(key)
    .bind(id.to_string())
    .execute(db)
    .await?;
    Ok(format!("{label} : groupe « {} » ({id})", title.unwrap_or_default()))
}
