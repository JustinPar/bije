//! What the relay may call during a server's challenge: public addresses only. Anyone can ask the relay to call an
//! address (`POST /v1/servers`); without these checks it would reach the networks behind it (its host's metadata
//! service, a database, a router). The resolver filters the addresses at connection time, so a name that resolves to
//! a private address, or changes to one between two lookups, gets nowhere.

use std::{
    net::{IpAddr, Ipv4Addr, Ipv6Addr, SocketAddr},
    sync::Arc,
};

use reqwest::dns::{Addrs, Name, Resolve, Resolving};

/// An address of the public Internet: not loopback, private, link-local, unique local (ULA), shared (CGNAT),
/// multicast, documentation, reserved or unspecified. IPv4 inside IPv6 (mapped, compatible, NAT64, 6to4) is judged as
/// the IPv4 it carries.
pub fn is_public_ip(ip: IpAddr) -> bool {
    match ip {
        IpAddr::V4(v4) => is_public_v4(v4),
        IpAddr::V6(v6) => is_public_v6(v6),
    }
}

fn is_public_v4(ip: Ipv4Addr) -> bool {
    let [a, b, c, _] = ip.octets();
    !(a == 0 // "this network"
        || a == 10
        || a == 127
        || (a == 100 && (64..128).contains(&b)) // shared address space (CGNAT)
        || (a == 169 && b == 254) // link-local, cloud metadata services
        || (a == 172 && (16..32).contains(&b))
        || (a == 192 && b == 168)
        || (a == 192 && b == 0 && c == 0) // IETF protocol assignments
        || (a == 192 && b == 0 && c == 2) // documentation
        || (a == 192 && b == 88 && c == 99) // 6to4 relay anycast
        || (a == 198 && (18..20).contains(&b)) // benchmarking
        || (a == 198 && b == 51 && c == 100) // documentation
        || (a == 203 && b == 0 && c == 113) // documentation
        || a >= 224) // multicast, reserved, broadcast
}

fn is_public_v6(ip: Ipv6Addr) -> bool {
    let s = ip.segments();
    let embedded_v4 = |hi: u16, lo: u16| Ipv4Addr::new((hi >> 8) as u8, hi as u8, (lo >> 8) as u8, lo as u8);
    if let Some(v4) = ip.to_ipv4_mapped() {
        return is_public_v4(v4);
    }
    // IPv4-compatible (deprecated), `::` and `::1` included.
    if s[..6] == [0; 6] {
        return false;
    }
    // NAT64 (64:ff9b::/96): an IPv4 address in its last 32 bits.
    if s[..6] == [0x64, 0xff9b, 0, 0, 0, 0] {
        return is_public_v4(embedded_v4(s[6], s[7]));
    }
    // 6to4 (2002::/16): an IPv4 address in bits 16 to 48.
    if s[0] == 0x2002 {
        return is_public_v4(embedded_v4(s[1], s[2]));
    }
    // Global unicast is 2000::/3; within it, Teredo (2001::/32), benchmarking (2001:2::/48), ORCHID (2001:10::/28,
    // 2001:20::/28) and documentation (2001:db8::/32, 3fff::/20) are not reachable servers. Outside it: multicast
    // (ff00::/8), link-local (fe80::/10), unique local (fc00::/7), discard (100::/64)...
    (s[0] & 0xe000) == 0x2000
        && !(s[0] == 0x2001 && (s[1] == 0 || s[1] == 2 || (0x10..0x30).contains(&s[1]) || s[1] == 0xdb8))
        && !(s[0] & 0xfff0 == 0x3ff0)
}

/// Resolves names to their public addresses only (none: an error). `allow_private` (`RELAY_ALLOW_HTTP`, tests and
/// local trials) lets every address through.
pub struct PublicResolver {
    pub allow_private: bool,
}

impl Resolve for PublicResolver {
    fn resolve(&self, name: Name) -> Resolving {
        let allow_private = self.allow_private;
        let host = name.as_str().to_string();
        Box::pin(async move {
            let addrs: Vec<SocketAddr> = tokio::net::lookup_host((host.as_str(), 0)).await?.collect();
            let allowed: Vec<SocketAddr> = addrs.iter().copied().filter(|a| allow_private || is_public_ip(a.ip())).collect();
            if allowed.is_empty() {
                let error: Box<dyn std::error::Error + Send + Sync> = format!("{host} has no public address").into();
                return Err(error);
            }
            Ok(Box::new(allowed.into_iter()) as Addrs)
        })
    }
}

impl PublicResolver {
    pub fn shared(allow_private: bool) -> Arc<Self> {
        Arc::new(Self { allow_private })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn public(ip: &str) -> bool {
        is_public_ip(ip.parse().unwrap())
    }

    #[test]
    fn private_and_special_ipv4_addresses_are_refused() {
        for ip in [
            "0.0.0.0", "10.1.2.3", "127.0.0.1", "100.64.0.1", "100.127.255.255", "169.254.169.254", "172.16.0.1",
            "172.31.255.255", "192.168.1.1", "192.0.0.8", "192.0.2.1", "198.18.0.1", "198.51.100.7", "203.0.113.9",
            "224.0.0.1", "240.0.0.1", "255.255.255.255",
        ] {
            assert!(!public(ip), "{ip}");
        }
        for ip in ["1.1.1.1", "93.184.216.34", "100.63.255.255", "100.128.0.1", "172.32.0.1", "192.169.0.1"] {
            assert!(public(ip), "{ip}");
        }
    }

    #[test]
    fn private_and_special_ipv6_addresses_are_refused_ipv4_inside_included() {
        for ip in [
            "::", "::1", "::ffff:127.0.0.1", "::ffff:10.0.0.1", "::ffff:169.254.169.254", "::127.0.0.1", "fe80::1",
            "fc00::1", "fd12:3456::1", "ff02::1", "fec0::1", "100::1", "2001:db8::1", "2001::1", "3fff::1",
            "64:ff9b::7f00:1", "2002:7f00:1::1", "2002:c0a8:101::1",
        ] {
            assert!(!public(ip), "{ip}");
        }
        for ip in ["2606:4700:4700::1111", "2a01:4f8::1", "::ffff:1.1.1.1", "64:ff9b::101:101", "2002:101:101::1"] {
            assert!(public(ip), "{ip}");
        }
    }

    #[tokio::test]
    async fn the_resolver_gives_no_loopback_address_unless_allowed() {
        let name = || "localhost".parse::<Name>().unwrap();
        assert!(PublicResolver { allow_private: false }.resolve(name()).await.is_err());
        let addrs: Vec<SocketAddr> = PublicResolver { allow_private: true }.resolve(name()).await.unwrap().collect();
        assert!(addrs.iter().all(|a| a.ip().is_loopback()) && !addrs.is_empty());
    }
}
