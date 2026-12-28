//! The sealed box of a notification sent through the relay (#13): libsodium's `crypto_box_seal`.
//!
//! `sealed = ephemeral_pk (32) ‖ XSalsa20-Poly1305(plaintext)` (16-byte tag first), the key being X25519 between a
//! fresh ephemeral key and the device's `push_key`, the nonce `BLAKE2b-192(ephemeral_pk ‖ push_key)`. Only the device,
//! holding the secret key, opens it (`crypto_box_seal_open`). Shared vectors: `contract/cases/push_seal.json`.

use base64::{engine::general_purpose::STANDARD, Engine};
use crypto_box::{
    aead::{
        rand_core::{CryptoRng, CryptoRngCore, RngCore},
        OsRng,
    },
    PublicKey,
};

/// A sealed box is the plaintext plus this many bytes (ephemeral public key and tag).
pub const SEAL_OVERHEAD: usize = 32 + 16;

/// A `push_key` as the apps send it: 32 bytes in base64 (standard alphabet, padding optional).
pub fn decode_push_key(b64: &str) -> Option<[u8; 32]> {
    let b64 = b64.trim();
    let bytes = STANDARD
        .decode(b64)
        .or_else(|_| base64::engine::general_purpose::STANDARD_NO_PAD.decode(b64))
        .ok()?;
    bytes.try_into().ok()
}

/// Seals `plaintext` for `push_key`.
pub fn seal(push_key: &[u8; 32], plaintext: &[u8]) -> Vec<u8> {
    seal_with(push_key, plaintext, &mut OsRng)
}

/// `seal`, the ephemeral key drawn from `rng` (fixed in the shared vectors).
pub fn seal_with(push_key: &[u8; 32], plaintext: &[u8], rng: &mut impl CryptoRngCore) -> Vec<u8> {
    // Fails only for a plaintext beyond XSalsa20's limit (256 GiB).
    PublicKey::from(*push_key).seal(rng, plaintext).expect("plaintext too long to seal")
}

/// An « RNG » that gives these bytes: the ephemeral secret key of a vector.
pub struct FixedRng(pub [u8; 32]);

impl RngCore for FixedRng {
    fn next_u32(&mut self) -> u32 {
        unimplemented!("only fill_bytes draws a key")
    }
    fn next_u64(&mut self) -> u64 {
        unimplemented!("only fill_bytes draws a key")
    }
    fn fill_bytes(&mut self, dest: &mut [u8]) {
        dest.copy_from_slice(&self.0[..dest.len()]);
    }
    fn try_fill_bytes(&mut self, dest: &mut [u8]) -> Result<(), crypto_box::aead::rand_core::Error> {
        self.fill_bytes(dest);
        Ok(())
    }
}

impl CryptoRng for FixedRng {}

#[cfg(test)]
mod tests {
    use super::*;
    use crypto_box::SecretKey;
    use serde_json::Value;

    const VECTORS: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../contract/cases/push_seal.json");

    fn b64(s: &Value) -> Vec<u8> {
        STANDARD.decode(s.as_str().unwrap()).unwrap()
    }

    fn key32(s: &Value) -> [u8; 32] {
        b64(s).try_into().unwrap()
    }

    fn vectors() -> Value {
        serde_json::from_str(&std::fs::read_to_string(VECTORS).unwrap()).unwrap()
    }

    fn secret_of(v: &Value, name: &str) -> SecretKey {
        let key = v["keys"].as_array().unwrap().iter().find(|k| k["name"] == name).unwrap();
        SecretKey::from(key32(&key["secret_key"]))
    }

    #[test]
    fn the_public_keys_are_those_of_the_secret_keys() {
        for key in vectors()["keys"].as_array().unwrap() {
            let secret = SecretKey::from(key32(&key["secret_key"]));
            assert_eq!(secret.public_key().to_bytes(), key32(&key["public_key"]), "{}", key["name"]);
            assert_eq!(decode_push_key(key["public_key"].as_str().unwrap()), Some(key32(&key["public_key"])));
        }
    }

    /// Our boxes come out byte for byte from their ephemeral key (`UPDATE_PUSH_SEAL=1` rewrites them).
    #[test]
    fn our_boxes_are_reproduced_from_their_ephemeral_key() {
        let mut v = vectors();
        let update = std::env::var("UPDATE_PUSH_SEAL").is_ok();
        let keys = v["keys"].clone();
        for b in v["boxes"].as_array_mut().unwrap().iter_mut().filter(|b| b["producer"] == "bije-server") {
            let key = keys.as_array().unwrap().iter().find(|k| k["name"] == b["key"]).unwrap();
            let sealed = seal_with(&key32(&key["public_key"]), b["plaintext"].as_str().unwrap().as_bytes(), &mut FixedRng(key32(&b["ephemeral_secret_key"])));
            if update {
                b["sealed"] = Value::String(STANDARD.encode(&sealed));
            } else {
                assert_eq!(STANDARD.encode(&sealed), b["sealed"].as_str().unwrap(), "{}", b["plaintext"]);
            }
        }
        if update {
            std::fs::write(VECTORS, serde_json::to_string_pretty(&v).unwrap() + "\n").unwrap();
        }
    }

    /// Every box opens, those of libsodium included; the wrong key or a changed byte does not.
    #[test]
    fn every_box_opens_with_its_key_only() {
        let v = vectors();
        let boxes = v["boxes"].as_array().unwrap();
        assert!(boxes.iter().any(|b| b["producer"] == "libsodium"), "a box from the reference implementation");
        for b in boxes {
            let sealed = b64(&b["sealed"]);
            assert_eq!(sealed.len(), b["plaintext"].as_str().unwrap().len() + SEAL_OVERHEAD);
            let opened = secret_of(&v, b["key"].as_str().unwrap()).unseal(&sealed).expect("opens");
            assert_eq!(String::from_utf8(opened).unwrap(), b["plaintext"].as_str().unwrap());
            serde_json::from_str::<Value>(b["plaintext"].as_str().unwrap()).expect("the plaintext is JSON");
        }
        for bad in v["must_not_open"].as_array().unwrap() {
            assert!(secret_of(&v, bad["key"].as_str().unwrap()).unseal(&b64(&bad["sealed"])).is_err(), "{}", bad["why"]);
        }
    }

    #[test]
    fn a_fresh_box_opens_and_differs_each_time() {
        let secret = SecretKey::generate(&mut OsRng);
        let public = secret.public_key().to_bytes();
        let a = seal(&public, b"{\"kind\":\"message\"}");
        let b = seal(&public, b"{\"kind\":\"message\"}");
        assert_ne!(a, b, "a new ephemeral key each time");
        assert_eq!(secret.unseal(&a).unwrap(), b"{\"kind\":\"message\"}");
    }

    #[test]
    fn a_push_key_is_32_bytes_of_base64() {
        assert!(decode_push_key(&STANDARD.encode([7u8; 32])).is_some());
        assert!(decode_push_key(STANDARD.encode([7u8; 32]).trim_end_matches('=')).is_some());
        assert!(decode_push_key(&STANDARD.encode([7u8; 31])).is_none());
        assert!(decode_push_key("pas du base64").is_none());
    }
}
