//! The provider's key at rest: sealed in the database (AES-256-GCM) with a key that stays in a file of the server
//! (`AI_SETTINGS_KEY_PATH`). A copy of the database alone, a backup for instance, does not give it.

use std::path::{Path, PathBuf};

use base64::{engine::general_purpose::STANDARD, Engine as _};
use ring::{
    aead::{Aad, LessSafeKey, Nonce, UnboundKey, AES_256_GCM, NONCE_LEN},
    rand::{SecureRandom, SystemRandom},
};

use crate::config::Secret;

const KEY_LEN: usize = 32;

pub struct Vault {
    path: PathBuf,
}

impl Vault {
    pub fn new(path: PathBuf) -> Self {
        Self { path }
    }

    /// base64(nonce, ciphertext, tag). `bound_to`: what the key is for; it opens for nothing else.
    pub fn seal(&self, secret: &Secret, bound_to: &str) -> anyhow::Result<String> {
        let key = self.key(true)?;
        let mut nonce = [0u8; NONCE_LEN];
        SystemRandom::new().fill(&mut nonce).map_err(|_| anyhow::anyhow!("no randomness"))?;
        let mut data = secret.expose().as_bytes().to_vec();
        key.seal_in_place_append_tag(Nonce::assume_unique_for_key(nonce), Aad::from(bound_to), &mut data)
            .map_err(|_| anyhow::anyhow!("sealing failed"))?;
        Ok(STANDARD.encode([nonce.as_slice(), &data].concat()))
    }

    /// Err: another server key, another `bound_to`, or altered data.
    pub fn open(&self, sealed: &str, bound_to: &str) -> anyhow::Result<Secret> {
        let key = self.key(false)?;
        let mut data = STANDARD.decode(sealed)?;
        anyhow::ensure!(data.len() > NONCE_LEN, "sealed key too short");
        let mut rest = data.split_off(NONCE_LEN);
        let nonce = Nonce::try_assume_unique_for_key(&data).map_err(|_| anyhow::anyhow!("bad nonce"))?;
        let plain = key.open_in_place(nonce, Aad::from(bound_to), &mut rest).map_err(|_| anyhow::anyhow!("sealed with another server key"))?;
        Ok(Secret::new(String::from_utf8(plain.to_vec())?))
    }

    /// The server's key, made on first use (mode 600) when `create`.
    fn key(&self, create: bool) -> anyhow::Result<LessSafeKey> {
        let path = &self.path;
        let bytes = match std::fs::read_to_string(path) {
            Ok(text) => STANDARD.decode(text.trim())?,
            Err(e) if create && e.kind() == std::io::ErrorKind::NotFound => create_key(path)?,
            Err(e) => anyhow::bail!("{}: {e}", path.display()),
        };
        let key = UnboundKey::new(&AES_256_GCM, &bytes).map_err(|_| anyhow::anyhow!("{}: not a {KEY_LEN}-byte key", path.display()))?;
        Ok(LessSafeKey::new(key))
    }
}

fn create_key(path: &Path) -> anyhow::Result<Vec<u8>> {
    let mut bytes = vec![0u8; KEY_LEN];
    SystemRandom::new().fill(&mut bytes).map_err(|_| anyhow::anyhow!("no randomness"))?;
    if let Some(dir) = path.parent().filter(|d| !d.as_os_str().is_empty()) {
        std::fs::create_dir_all(dir)?;
    }
    crate::config::write_private(path, format!("{}\n", STANDARD.encode(&bytes)).as_bytes())
        .map_err(|e| anyhow::anyhow!("{}: {e}", path.display()))?;
    tracing::info!(path = %path.display(), "created the key that seals the AI provider's key");
    Ok(bytes)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_sealed_key_opens_only_with_the_same_file_and_use() {
        let dir = tempfile::tempdir().unwrap();
        let vault = Vault::new(dir.path().join("secrets/ai.key"));
        let secret = Secret::new("sk-very-secret");
        assert!(vault.open("AAAA", "anthropic").is_err(), "no key yet, and none is made to read");
        assert!(!dir.path().join("secrets/ai.key").exists());
        let sealed = vault.seal(&secret, "anthropic").unwrap();
        assert!(!sealed.contains("very-secret"));
        assert_ne!(sealed, vault.seal(&secret, "anthropic").unwrap(), "a new nonce each time");
        assert_eq!(vault.open(&sealed, "anthropic").unwrap(), secret);
        assert!(vault.open(&sealed, "openai").is_err(), "moved to another provider");
        assert!(vault.open("AAAA", "anthropic").is_err());
        let other = Vault::new(dir.path().join("other.key"));
        other.seal(&secret, "anthropic").unwrap();
        assert!(other.open(&sealed, "anthropic").is_err(), "another server key");
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let mode = std::fs::metadata(dir.path().join("secrets/ai.key")).unwrap().permissions().mode();
            assert_eq!(mode & 0o777, 0o600);
        }
    }
}
