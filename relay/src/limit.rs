//! A token bucket per key (a server, or a registration), in memory: one relay instance.

use std::{
    collections::HashMap,
    sync::Mutex,
    time::{Duration, Instant},
};

pub struct Limiter {
    burst: f64,
    per_sec: f64,
    buckets: Mutex<HashMap<String, (f64, Instant)>>,
}

/// Buckets idle this long are full again: forgotten when the map grows.
const IDLE: Duration = Duration::from_secs(3600);
const MAX_KEYS: usize = 10_000;

impl Limiter {
    /// `per_minute` requests a minute, up to `per_minute` at once.
    pub fn per_minute(per_minute: u32) -> Self {
        let per_minute = per_minute.max(1) as f64;
        Self { burst: per_minute, per_sec: per_minute / 60.0, buckets: Mutex::new(HashMap::new()) }
    }

    /// Takes one token for `key`: false when its bucket is empty.
    pub fn allow(&self, key: &str) -> bool {
        self.allow_at(key, Instant::now())
    }

    pub fn allow_at(&self, key: &str, now: Instant) -> bool {
        let mut buckets = self.buckets.lock().unwrap();
        if buckets.len() >= MAX_KEYS && !buckets.contains_key(key) {
            buckets.retain(|_, (_, at)| now.saturating_duration_since(*at) < IDLE);
        }
        let (tokens, at) = buckets.entry(key.to_string()).or_insert((self.burst, now));
        *tokens = (*tokens + now.saturating_duration_since(*at).as_secs_f64() * self.per_sec).min(self.burst);
        *at = now;
        if *tokens >= 1.0 {
            *tokens -= 1.0;
            true
        } else {
            false
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_bucket_empties_then_refills_per_key() {
        let limiter = Limiter::per_minute(2);
        let t0 = Instant::now();
        assert!(limiter.allow_at("a", t0));
        assert!(limiter.allow_at("a", t0));
        assert!(!limiter.allow_at("a", t0));
        assert!(limiter.allow_at("b", t0), "each key has its own bucket");
        assert!(limiter.allow_at("a", t0 + Duration::from_secs(30)), "one token every 30 s");
        assert!(!limiter.allow_at("a", t0 + Duration::from_secs(31)));
    }
}
