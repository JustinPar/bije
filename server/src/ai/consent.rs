//! Who may be read by an outside AI service (spec « Accord »): a group whose admin allowed this very service, never a
//! direct conversation. A self-hosted model reads what it always read.

use uuid::Uuid;

use super::AiProvider;
use crate::{
    error::{AppError, AppResult, ErrorCode},
    events,
};

/// SQL over `c` = `conversations`: the group allowed the outside service bound as `$n`; every conversation when that
/// is NULL (a self-hosted model).
macro_rules! allowed_sql {
    ($n:literal) => {
        concat!("($", $n, "::text IS NULL OR (c.kind = 'group' AND c.ai_cloud_provider = $", $n, "))")
    };
}
pub(crate) use allowed_sql;

/// What a request about `conversation` carries (`AiRequest::consent`): the outside service in use, when the group
/// allowed that very one.
pub async fn of(db: &sqlx::PgPool, ai: &dyn AiProvider, conversation: Uuid) -> AppResult<Option<String>> {
    let Some(service) = ai.service() else { return Ok(None) };
    let given: bool = sqlx::query_scalar(concat!("SELECT EXISTS (SELECT 1 FROM conversations c WHERE c.id = $1 AND ", allowed_sql!("2"), ")"))
        .bind(conversation)
        .bind(&service.id)
        .fetch_one(db)
        .await?;
    Ok(given.then_some(service.id))
}

/// Whether every one of `conversations` allows `service`, as the database says now.
pub(super) async fn all_allow(db: &sqlx::PgPool, service: &str, conversations: &[Uuid]) -> sqlx::Result<bool> {
    sqlx::query_scalar(concat!(
        "SELECT NOT EXISTS (SELECT 1 FROM unnest($1::uuid[]) AS read (id) LEFT JOIN conversations c ON c.id = read.id
                            WHERE (", allowed_sql!("2"), ") IS NOT TRUE)"
    ))
    .bind(conversations)
    .bind(service)
    .fetch_one(db)
    .await
}

/// Whether the AI may read `conversation` now: always when the model is self-hosted.
pub async fn allows(db: &sqlx::PgPool, ai: &dyn AiProvider, conversation: Uuid) -> AppResult<bool> {
    Ok(ai.service().is_none() || of(db, ai, conversation).await?.is_some())
}

/// `PATCH /conversations/{id}` `ai_cloud_provider`: the service the admin saw and allowed, or None to withdraw. Only the
/// service in use can be allowed: the one on their screen may be gone since. Returns the line to post, if it changed.
pub async fn set(conn: &mut events::EventTx, ai: &dyn AiProvider, conversation: Uuid, wanted: Option<&str>, admin_name: &str) -> AppResult<Option<String>> {
    let service = ai.service();
    if let Some(wanted) = wanted {
        if service.as_ref().is_none_or(|s| s.id != wanted) {
            return Err(AppError::new(ErrorCode::BadRequest, "ai_cloud_provider must be the id of the server's current AI service (GET /server/info)"));
        }
    }
    let before: Option<String> = sqlx::query_scalar("SELECT ai_cloud_provider FROM conversations WHERE id = $1 FOR UPDATE")
        .bind(conversation)
        .fetch_one(&mut **conn)
        .await?;
    if before.as_deref() == wanted {
        return Ok(None);
    }
    sqlx::query("UPDATE conversations SET ai_cloud_provider = $2 WHERE id = $1").bind(conversation).bind(wanted).execute(&mut **conn).await?;
    let name = wanted.and(service).map(|s| s.name);
    Ok(Some(crate::messages::ai_cloud_body(admin_name, name.as_deref())))
}

/// What @ia answers in a group that has not allowed the service.
pub fn ask_an_admin(service_name: &str) -> String {
    format!(
        "Je ne peux pas encore répondre ici : l'IA de ce serveur passe par {service_name}, un service extérieur. Un admin du \
         groupe doit d'abord l'autoriser, dans les infos du groupe de Bije sur le web."
    )
}
