//! The system account « bije_app » (#213): it signs the server's own messages (disk alert, release
//! notes) instead of @ia. `users.kind = 'system'`, fixed id, created at startup. It posts without
//! being a member, never joins a conversation, and its name is reserved.
use sqlx::PgPool;
use uuid::{uuid, Uuid};

use crate::{
    dto::{UserDto, USER_COLUMNS},
    error::AppResult,
    events::{self, EventType},
};

pub const SYSTEM_USER_ID: Uuid = uuid!("00000000-0000-4000-8000-000000000100");
pub const SYSTEM_HANDLE: &str = "bije_app";
/// The name people see (#267); `bije_app`, its first name, stays reserved.
pub const SYSTEM_NAME: &str = "Bije App";

/// True when `name` is the system account's, now or before (case-insensitive): humans may not take it.
pub fn is_reserved_name(name: &str) -> bool {
    let lower = name.to_lowercase();
    lower == SYSTEM_HANDLE || lower == SYSTEM_NAME.to_lowercase()
}

/// Creates the account when it does not exist yet, announced with `user.updated` so clients that
/// already synced learn about it. A human already holding the name (unique index on live names)
/// is logged, and the account is created on a later start once the name is free.
pub async fn ensure_account(db: &PgPool) -> AppResult<()> {
    let mut tx = events::begin(db).await?;
    let inserted = sqlx::query(
        "INSERT INTO users (id, display_name, kind) SELECT $1, $2, 'system'
         WHERE NOT EXISTS (SELECT 1 FROM users WHERE lower(display_name) = lower($2) AND deleted_at IS NULL)
         ON CONFLICT DO NOTHING",
    )
    .bind(SYSTEM_USER_ID)
    .bind(SYSTEM_NAME)
    .execute(&mut *tx)
    .await?
    .rows_affected();
    if inserted == 0 {
        // Already there: renamed once from `bije_app` to « Bije App », announced the same way.
        let renamed = sqlx::query(
            "UPDATE users SET display_name = $2 WHERE id = $1 AND display_name <> $2
             AND NOT EXISTS (SELECT 1 FROM users WHERE lower(display_name) = lower($2) AND deleted_at IS NULL AND id <> $1)",
        )
        .bind(SYSTEM_USER_ID)
        .bind(SYSTEM_NAME)
        .execute(&mut *tx)
        .await?
        .rows_affected();
        if renamed == 0 {
            tx.rollback().await?;
            let exists: bool = sqlx::query_scalar("SELECT EXISTS (SELECT 1 FROM users WHERE id = $1)")
                .bind(SYSTEM_USER_ID)
                .fetch_one(db)
                .await?;
            if !exists {
                tracing::warn!("system account not created: a user already has the name {SYSTEM_NAME}");
            }
            return Ok(());
        }
    }
    let user = sqlx::query_as::<_, UserDto>(&format!("SELECT {USER_COLUMNS} FROM users WHERE id = $1"))
        .bind(SYSTEM_USER_ID)
        .fetch_one(&mut *tx)
        .await?;
    events::emit(&mut tx, None, EventType::UserUpdated, &serde_json::json!({ "user": user })).await?;
    tx.commit().await?;
    tracing::info!(name = SYSTEM_NAME, "system account created or renamed");
    Ok(())
}
