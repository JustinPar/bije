pub mod extractor;
pub mod routes;

use argon2::{
    password_hash::{rand_core::OsRng, PasswordHash, PasswordHasher, PasswordVerifier, SaltString},
    Argon2,
};
use rand::{Rng, RngCore};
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

/// No look-alike characters (0/o, 1/l/i): read aloud or copied by hand.
const PASSWORD_ALPHABET: &[u8] = b"abcdefghjkmnpqrstuvwxyz23456789";

/// Three groups of four (about 59 bits), e.g. `k7mq-x3vd-9tnp`.
pub fn generate_password() -> String {
    let mut rng = rand::thread_rng();
    (0..3)
        .map(|_| (0..4).map(|_| PASSWORD_ALPHABET[rng.gen_range(0..PASSWORD_ALPHABET.len())] as char).collect::<String>())
        .collect::<Vec<_>>()
        .join("-")
}

/// `server reset-password <name or id>`: a new password for that account, shown once, for someone who forgot theirs.
/// The devices already signed in stay signed in. The line to show the operator.
pub async fn reset_password_command(db: &PgPool, name: &str) -> anyhow::Result<String> {
    let name = name.trim();
    if name.is_empty() {
        anyhow::bail!("usage : server reset-password <nom ou id>");
    }
    let (id, display_name) = crate::server_info::find_account(db, name).await?;
    let password = generate_password();
    let hash = hash_password(&password)?;
    sqlx::query("UPDATE users SET password_hash = $2 WHERE id = $1").bind(id).bind(&hash).execute(db).await?;
    Ok(format!(
        "Nouveau mot de passe de {display_name} : {password}\n\
         À lui transmettre en privé ; ses appareils déjà connectés le restent."
    ))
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

/// Takes the pool or, inside a transaction, its connection (`POST /invites` counts and inserts in one).
pub async fn create_invite<'e, E: sqlx::PgExecutor<'e>>(db: E, created_by: Option<Uuid>, uses: i32, days: i64) -> AppResult<String> {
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

/// Whether the server has a human account (not deleted): the AI and system accounts made at startup do not count.
/// Takes the pool or, inside a transaction, its connection.
pub async fn has_human_account<'e, E: sqlx::PgExecutor<'e>>(db: E) -> AppResult<bool> {
    Ok(sqlx::query_scalar("SELECT EXISTS (SELECT 1 FROM users WHERE kind = 'human' AND deleted_at IS NULL)")
        .fetch_one(db)
        .await?)
}

/// Compares a code typed by someone with a secret in constant time: both are hashed first, so neither their content
/// nor their length shows in the time taken.
pub fn secret_matches(given: &str, secret: &str) -> bool {
    let (a, b) = (Sha256::digest(given.as_bytes()), Sha256::digest(secret.as_bytes()));
    a.iter().zip(b.iter()).fold(0u8, |acc, (x, y)| acc | (x ^ y)) == 0
}

/// A server without any account yet (a fresh deployment) needs a first invitation, without a shell to type
/// `server invite`: at startup, when no human account exists, the one still valid from an earlier start, else a
/// new one (1 use, 7 days). None once someone has signed up.
pub async fn first_invite(db: &PgPool) -> AppResult<Option<String>> {
    if has_human_account(db).await? {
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
    fn secret_matches_only_the_same_text() {
        assert!(secret_matches("abcdefghijkl", "abcdefghijkl"));
        assert!(!secret_matches("abcdefghijkm", "abcdefghijkl"));
        assert!(!secret_matches("abcdefghijk", "abcdefghijkl"));
        assert!(!secret_matches("", "abcdefghijkl"));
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
