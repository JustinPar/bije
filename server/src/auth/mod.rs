pub mod extractor;
pub mod routes;

use argon2::{
    password_hash::{rand_core::OsRng, PasswordHash, PasswordHasher, PasswordVerifier, SaltString},
    Argon2,
};
use rand::RngCore;
use sha2::{Digest, Sha256};
use sqlx::PgPool;
use uuid::Uuid;

use crate::error::{AppError, AppResult};

pub fn hash_password(password: &str) -> AppResult<String> {
    let salt = SaltString::generate(&mut OsRng);
    Argon2::default()
        .hash_password(password.as_bytes(), &salt)
        .map(|h| h.to_string())
        .map_err(AppError::internal)
}

pub fn verify_password(password: &str, hash: &str) -> bool {
    match PasswordHash::new(hash) {
        Ok(parsed) => Argon2::default().verify_password(password.as_bytes(), &parsed).is_ok(),
        Err(_) => false,
    }
}

/// 256 random bits, hex encoded (64 chars). Sent to the client, never stored.
pub fn generate_token() -> String {
    let mut bytes = [0u8; 32];
    rand::thread_rng().fill_bytes(&mut bytes);
    hex::encode(bytes)
}

pub fn hash_token(token: &str) -> String {
    hex::encode(Sha256::digest(token.as_bytes()))
}

/// Invite codes: 16 hex chars, easy to paste in a link.
pub fn generate_invite_code() -> String {
    let mut bytes = [0u8; 8];
    rand::thread_rng().fill_bytes(&mut bytes);
    hex::encode(bytes)
}

pub async fn create_invite(db: &PgPool, created_by: Option<Uuid>, uses: i32, days: i64) -> AppResult<String> {
    let code = generate_invite_code();
    sqlx::query("INSERT INTO invites (code, created_by, uses_left, expires_at) VALUES ($1, $2, $3, now() + make_interval(days => $4::int))")
        .bind(&code)
        .bind(created_by)
        .bind(uses)
        .bind(days as i32)
        .execute(db)
        .await?;
    Ok(code)
}

/// A server without any account yet (a fresh deployment) needs a first invitation, without a shell to type
/// `server invite`: at startup, when no human account exists, the one still valid from an earlier start, else a
/// new one (1 use, 7 days). None once someone has signed up.
pub async fn first_invite(db: &PgPool) -> AppResult<Option<String>> {
    let has_human: bool = sqlx::query_scalar("SELECT EXISTS (SELECT 1 FROM users WHERE kind = 'human' AND deleted_at IS NULL)")
        .fetch_one(db)
        .await?;
    if has_human {
        return Ok(None);
    }
    let kept: Option<String> = sqlx::query_scalar(
        "SELECT code FROM invites WHERE created_by IS NULL AND uses_left > 0 AND expires_at > now() + interval '1 day'
         ORDER BY created_at DESC LIMIT 1",
    )
    .fetch_optional(db)
    .await?;
    match kept {
        Some(code) => Ok(Some(code)),
        None => create_invite(db, None, 1, 7).await.map(Some),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn password_roundtrip() {
        let h = hash_password("correct horse").unwrap();
        assert!(verify_password("correct horse", &h));
        assert!(!verify_password("wrong", &h));
        assert!(!verify_password("x", "not-a-hash"));
    }

    #[test]
    fn tokens_are_64_hex_chars_and_hash_is_stable() {
        let t = generate_token();
        assert_eq!(t.len(), 64);
        assert!(t.chars().all(|c| c.is_ascii_hexdigit()));
        assert_eq!(hash_token(&t), hash_token(&t));
        assert_ne!(hash_token(&t), hash_token(&generate_token()));
    }
}
