//! The server token: `base64url(claims JSON).base64url(HMAC-SHA256(RELAY_SECRET, first part))`, claims
//! `{"server": "<public_url>", "iat": <unix seconds>}`. Nothing is stored: the signature is the proof.

use base64::{engine::general_purpose::URL_SAFE_NO_PAD, Engine};
use ring::hmac;
use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Claims {
    pub server: String,
    pub iat: u64,
}

pub struct Signer {
    key: hmac::Key,
}

impl Signer {
    pub fn new(secret: &[u8]) -> Self {
        Self { key: hmac::Key::new(hmac::HMAC_SHA256, secret) }
    }

    pub fn sign(&self, claims: &Claims) -> String {
        let body = URL_SAFE_NO_PAD.encode(serde_json::to_vec(claims).expect("claims serialize"));
        let tag = hmac::sign(&self.key, body.as_bytes());
        format!("{body}.{}", URL_SAFE_NO_PAD.encode(tag.as_ref()))
    }

    /// The claims of a token signed with this secret, issued less than `max_age_secs` ago (and not in the future).
    pub fn verify(&self, token: &str, now: u64, max_age_secs: u64) -> Option<Claims> {
        let (body, tag) = token.trim().split_once('.')?;
        let tag = URL_SAFE_NO_PAD.decode(tag).ok()?;
        hmac::verify(&self.key, body.as_bytes(), &tag).ok()?;
        let claims: Claims = serde_json::from_slice(&URL_SAFE_NO_PAD.decode(body).ok()?).ok()?;
        // A minute of clock difference between relay instances.
        (claims.iat <= now + 60 && now.saturating_sub(claims.iat) <= max_age_secs).then_some(claims)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_token_verifies_only_with_its_secret_while_fresh() {
        let signer = Signer::new(b"0123456789abcdef0123456789abcdef");
        let claims = Claims { server: "https://bije.example.org".into(), iat: 1_800_000_000 };
        let token = signer.sign(&claims);
        assert_eq!(signer.verify(&token, 1_800_000_100, 3600), Some(claims.clone()));
        assert_eq!(signer.verify(&token, 1_800_003_601, 3600), None, "too old");
        assert_eq!(signer.verify(&token, 1_799_000_000, 3600), None, "from the future");
        assert_eq!(Signer::new(b"another secret, as long as needed").verify(&token, 1_800_000_100, 3600), None);
    }

    #[test]
    fn a_changed_claim_breaks_the_signature() {
        let signer = Signer::new(b"0123456789abcdef0123456789abcdef");
        let token = signer.sign(&Claims { server: "https://a.example.org".into(), iat: 1_800_000_000 });
        let (_, tag) = token.split_once('.').unwrap();
        let forged = URL_SAFE_NO_PAD.encode(br#"{"server":"https://b.example.org","iat":1800000000}"#);
        assert_eq!(signer.verify(&format!("{forged}.{tag}"), 1_800_000_100, 3600), None);
        assert_eq!(signer.verify("not a token", 1_800_000_100, 3600), None);
    }
}
