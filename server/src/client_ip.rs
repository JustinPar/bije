//! Client address for rate limiting, behind the alwaysdata reverse proxy.
//!
//! The proxy does not set `X-Real-IP` (a client-supplied one is stripped) and always connects from
//! loopback. It APPENDS the real client address to `X-Forwarded-For`, after whatever the client
//! sent: `X-Forwarded-For: <client-supplied...>, <real client>`. So only the rightmost entry is
//! trustworthy, and only when the TCP peer is the local proxy (loopback). From any other peer all
//! headers are ignored and the peer address is the key. `X-Real-IP` is never read.

use std::net::{IpAddr, Ipv6Addr, SocketAddr};

use axum::{
    extract::ConnectInfo,
    http::{header::HeaderName, HeaderMap, Request},
};
use tower_governor::{key_extractor::KeyExtractor, GovernorError};

const X_FORWARDED_FOR: HeaderName = HeaderName::from_static("x-forwarded-for");

/// Address of the client. `None` only without a TCP peer (fail closed). From a loopback peer (the
/// local proxy) it is the rightmost `X-Forwarded-For` entry, the header lines being one
/// comma-joined list; a missing or unparseable entry falls back to the peer, never to an entry
/// further left. From any other peer it is the peer.
pub fn client_ip(headers: &HeaderMap, peer: Option<IpAddr>) -> Option<IpAddr> {
    let peer = peer?;
    if !peer.is_loopback() {
        return Some(peer);
    }
    let rightmost = headers
        .get_all(X_FORWARDED_FOR)
        .iter()
        .next_back()
        .and_then(|v| v.to_str().ok())
        .and_then(|v| v.rsplit(',').next());
    Some(rightmost.and_then(parse_ip).unwrap_or(peer))
}

fn parse_ip(raw: &str) -> Option<IpAddr> {
    let s = raw.trim();
    s.parse::<IpAddr>()
        .ok()
        .or_else(|| s.parse::<SocketAddr>().ok().map(|a| a.ip()))
        .or_else(|| s.strip_prefix('[').and_then(|r| r.strip_suffix(']')).and_then(|r| r.parse().ok()))
}

/// Rate-limit bucket of an address: IPv4 as is, IPv6 grouped by /64 (a home connection gets a
/// whole /64, so per-address buckets would be trivial to rotate). IPv4-mapped IPv6 counts as IPv4.
pub fn bucket(ip: IpAddr) -> IpAddr {
    match ip {
        IpAddr::V4(_) => ip,
        IpAddr::V6(v6) => match v6.to_ipv4_mapped() {
            Some(v4) => IpAddr::V4(v4),
            None => {
                let s = v6.segments();
                IpAddr::V6(Ipv6Addr::new(s[0], s[1], s[2], s[3], 0, 0, 0, 0))
            }
        },
    }
}

/// Rate-limit key of a request: the bucket of `client_ip`, the TCP peer coming from `ConnectInfo`.
/// `None` without `ConnectInfo` (fail closed).
pub fn rate_limit_key<T>(req: &Request<T>) -> Option<IpAddr> {
    let peer = req.extensions().get::<ConnectInfo<SocketAddr>>().map(|c| c.0.ip());
    client_ip(req.headers(), peer).map(bucket)
}

/// Log line of a rate-limited auth request. deploy/remote/verify-remote.sh greps the Service log for
/// `rate_limited key=<ip>` to prove the key is the real client, not the proxy's loopback address.
pub fn rate_limited_log_line(key: Option<IpAddr>) -> String {
    match key {
        Some(ip) => format!("rate_limited key={ip}"),
        None => "rate_limited key=none".to_string(),
    }
}

/// tower_governor key extractor: `rate_limit_key`, the client the local proxy reports.
#[derive(Clone, Copy, Debug, Default)]
pub struct ProxyClientKeyExtractor;

impl KeyExtractor for ProxyClientKeyExtractor {
    type Key = IpAddr;

    fn extract<T>(&self, req: &Request<T>) -> Result<Self::Key, GovernorError> {
        rate_limit_key(req).ok_or(GovernorError::UnableToExtractKey)
    }
}

#[cfg(test)]
mod tests {
    use std::net::Ipv4Addr;

    use axum::http::HeaderValue;

    use super::*;

    const PEER: Option<IpAddr> = Some(IpAddr::V4(Ipv4Addr::LOCALHOST));

    fn headers(pairs: &[(&'static str, &str)]) -> HeaderMap {
        let mut h = HeaderMap::new();
        for (k, v) in pairs {
            h.append(*k, HeaderValue::from_str(v).unwrap());
        }
        h
    }

    fn ip(s: &str) -> IpAddr {
        s.parse().unwrap()
    }

    fn xff(v: &str) -> HeaderMap {
        headers(&[("x-forwarded-for", v)])
    }

    #[test]
    fn rightmost_entry_wins_from_a_loopback_peer() {
        assert_eq!(client_ip(&xff("198.51.100.50"), PEER), Some(ip("198.51.100.50")));
        // A client-supplied leftmost entry is ignored: the proxy appended the real one last.
        assert_eq!(client_ip(&xff("203.0.113.10, 198.51.100.50"), PEER), Some(ip("198.51.100.50")));
        assert_eq!(client_ip(&xff("1.1.1.1,2.2.2.2 , 198.51.100.50 "), PEER), Some(ip("198.51.100.50")));
        assert_eq!(client_ip(&xff("198.51.100.50"), Some(ip("::1"))), Some(ip("198.51.100.50")));
        assert_eq!(client_ip(&xff("198.51.100.50"), Some(ip("127.5.6.7"))), Some(ip("198.51.100.50")));
    }

    #[test]
    fn multiple_header_lines_are_one_list_in_order() {
        let h = headers(&[("x-forwarded-for", "203.0.113.10"), ("x-forwarded-for", "198.51.100.50")]);
        assert_eq!(client_ip(&h, PEER), Some(ip("198.51.100.50")));
        let h = headers(&[("x-forwarded-for", "203.0.113.10, 198.51.100.1"), ("x-forwarded-for", "198.51.100.50")]);
        assert_eq!(client_ip(&h, PEER), Some(ip("198.51.100.50")));
    }

    #[test]
    fn non_loopback_peer_ignores_all_headers() {
        let peer = Some(ip("198.51.100.9"));
        for rotating in ["203.0.113.1", "203.0.113.2, 203.0.113.3"] {
            assert_eq!(client_ip(&xff(rotating), peer), peer);
        }
        assert_eq!(client_ip(&headers(&[("x-real-ip", "203.0.113.1")]), peer), peer);
        assert_eq!(client_ip(&xff("203.0.113.1"), Some(ip("2001:db8::1"))), Some(ip("2001:db8::1")));
    }

    #[test]
    fn x_real_ip_is_ignored() {
        assert_eq!(client_ip(&headers(&[("x-real-ip", "203.0.113.7")]), PEER), PEER);
        assert_eq!(
            client_ip(&headers(&[("x-real-ip", "203.0.113.7"), ("x-forwarded-for", "198.51.100.50")]), PEER),
            Some(ip("198.51.100.50"))
        );
    }

    #[test]
    fn unparseable_rightmost_falls_back_to_peer_without_walking_left() {
        assert_eq!(client_ip(&xff("203.0.113.10, not-an-ip"), PEER), PEER);
        assert_eq!(client_ip(&xff("203.0.113.10,"), PEER), PEER);
        assert_eq!(client_ip(&xff(""), PEER), PEER);
        assert_eq!(client_ip(&HeaderMap::new(), PEER), PEER);
        assert_eq!(client_ip(&HeaderMap::new(), None), None);
        // Without ConnectInfo nothing is trusted.
        assert_eq!(client_ip(&xff("198.51.100.50"), None), None);
    }

    #[test]
    fn address_forms_are_accepted() {
        for raw in ["2001:db8::1", "[2001:db8::1]", "[2001:db8::1]:443", " 2001:db8::1 "] {
            assert_eq!(client_ip(&xff(&format!("9.9.9.9, {raw}")), PEER), Some(ip("2001:db8::1")), "{raw}");
        }
        assert_eq!(client_ip(&xff("203.0.113.7:5000"), PEER), Some(ip("203.0.113.7")));
    }

    #[test]
    fn ipv6_rightmost_entries_share_a_64_bucket() {
        let a = client_ip(&xff("9.9.9.9, 2001:db8:1:2:aaaa::1"), PEER).map(bucket);
        let b = client_ip(&xff("8.8.8.8, [2001:db8:1:2:bbbb::9]:80"), PEER).map(bucket);
        assert_eq!(a, Some(ip("2001:db8:1:2::")));
        assert_eq!(a, b);
    }

    fn request(peer: Option<&str>, xff: Option<&str>) -> Request<()> {
        let mut req = Request::new(());
        if let Some(v) = xff {
            req.headers_mut().insert(X_FORWARDED_FOR, HeaderValue::from_str(v).unwrap());
        }
        if let Some(p) = peer {
            req.extensions_mut().insert(ConnectInfo::<SocketAddr>(p.parse().unwrap()));
        }
        req
    }

    #[test]
    fn extractor_fails_closed_without_connect_info() {
        let req = request(None, Some("198.51.100.50"));
        assert!(matches!(ProxyClientKeyExtractor.extract(&req), Err(GovernorError::UnableToExtractKey)));
        assert_eq!(rate_limit_key(&req), None);
    }

    #[test]
    fn extractor_keys_on_the_rightmost_entry_from_loopback_only() {
        let req = request(Some("127.0.0.1:40000"), Some("203.0.113.10, 198.51.100.50"));
        assert_eq!(ProxyClientKeyExtractor.extract(&req).unwrap(), ip("198.51.100.50"));
        let req = request(Some("198.51.100.9:40000"), Some("198.51.100.50"));
        assert_eq!(ProxyClientKeyExtractor.extract(&req).unwrap(), ip("198.51.100.9"));
        let req = request(Some("127.0.0.1:40000"), Some("9.9.9.9, 2001:db8:1:2:aaaa::1"));
        assert_eq!(ProxyClientKeyExtractor.extract(&req).unwrap(), ip("2001:db8:1:2::"));
    }

    #[test]
    fn rate_limited_log_line_names_the_key() {
        assert_eq!(rate_limited_log_line(Some(ip("198.51.100.50"))), "rate_limited key=198.51.100.50");
        assert_eq!(rate_limited_log_line(Some(ip("2001:db8:1:2::"))), "rate_limited key=2001:db8:1:2::");
        assert_eq!(rate_limited_log_line(None), "rate_limited key=none");
    }

    #[test]
    fn ipv6_is_bucketed_by_64_and_mapped_ipv4_is_ipv4() {
        assert_eq!(bucket(ip("2001:db8:1:2:aaaa::1")), ip("2001:db8:1:2::"));
        assert_eq!(bucket(ip("2001:db8:1:2:bbbb::9")), ip("2001:db8:1:2::"));
        assert_ne!(bucket(ip("2001:db8:1:3::1")), ip("2001:db8:1:2::"));
        assert_eq!(bucket(ip("::ffff:203.0.113.7")), ip("203.0.113.7"));
        assert_eq!(bucket(ip("203.0.113.7")), ip("203.0.113.7"));
    }
}
