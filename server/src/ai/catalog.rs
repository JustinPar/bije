//! The AI providers the server knows, and what each one can do. The calls themselves are made by the Node process
//! (`bridge`, `ai/`), whose `Provider` type lists the same ids.

use std::net::IpAddr;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Provider {
    Anthropic,
    Openai,
    Google,
    Mistral,
    Openrouter,
    Gateway,
    Ollama,
    OpenaiCompatible,
}

/// What a model can do on the internet.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Web {
    /// Searches, and reads what it finds.
    Search,
    /// Only reads the pages whose link is in the conversation.
    Pages,
}

impl Provider {
    pub const ALL: [Provider; 8] = {
        use Provider::*;
        [Anthropic, Openai, Google, Mistral, Openrouter, Gateway, Ollama, OpenaiCompatible]
    };

    pub fn id(self) -> &'static str {
        match self {
            Provider::Anthropic => "anthropic",
            Provider::Openai => "openai",
            Provider::Google => "google",
            Provider::Mistral => "mistral",
            Provider::Openrouter => "openrouter",
            Provider::Gateway => "gateway",
            Provider::Ollama => "ollama",
            Provider::OpenaiCompatible => "openai-compatible",
        }
    }

    pub fn by_id(id: &str) -> Option<Provider> {
        Self::ALL.into_iter().find(|p| p.id() == id)
    }

    pub fn name(self) -> &'static str {
        match self {
            Provider::Anthropic => "Anthropic",
            Provider::Openai => "OpenAI",
            Provider::Google => "Google",
            Provider::Mistral => "Mistral",
            Provider::Openrouter => "OpenRouter",
            Provider::Gateway => "Vercel AI Gateway",
            Provider::Ollama => "Ollama",
            Provider::OpenaiCompatible => "Compatible OpenAI",
        }
    }

    /// The server's address is asked for; the others have their own.
    pub fn needs_url(self) -> bool {
        matches!(self, Provider::Ollama | Provider::OpenaiCompatible)
    }

    /// Refused without a key; `ollama` and `openai-compatible` may have none.
    pub fn needs_key(self) -> bool {
        !self.needs_url()
    }

    pub fn web(self) -> Web {
        if self.needs_url() { Web::Pages } else { Web::Search }
    }

    /// Runs code in the provider's own sandbox.
    pub fn code(self) -> bool {
        matches!(self, Provider::Anthropic | Provider::Openai | Provider::Google | Provider::Mistral)
    }

    /// Models offered in « Mon serveur », the default first; any other id can be typed. None for a self-hosted server,
    /// whose models only its owner knows.
    pub fn models(self) -> &'static [&'static str] {
        match self {
            Provider::Anthropic => &["claude-opus-5-6", "claude-sonnet-5-6", "claude-haiku-5-5"],
            Provider::Openai => &["gpt-6.2-sol", "gpt-6.3-astra", "gpt-6-luna"],
            Provider::Google => &["gemini-4-neon", "gemini-4-carbon", "gemini-helium"],
            Provider::Mistral => &["mistral-medium-latest", "mistral-large-latest", "mistral-small-latest"],
            Provider::Openrouter => &["anthropic/claude-opus-5.6", "openai/gpt-6.2-sol", "google/gemini-4-neon", "mistralai/mistral-medium-3-5"],
            Provider::Gateway => &["anthropic/claude-opus-5.6", "openai/gpt-6.2-sol", "google/gemini-4-neon", "mistral/mistral-medium-3.5"],
            Provider::Ollama | Provider::OpenaiCompatible => &[],
        }
    }

    /// `AI_MODEL` when unset.
    pub fn default_model(self) -> &'static str {
        self.models().first().copied().unwrap_or("llama3.1:8b")
    }
}

/// A company outside this server that reads what it is asked. A group's messages reach it only once an admin of the
/// group agreed; a direct conversation's never do.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Service {
    /// What a group's consent names (`conversations.ai_cloud_provider`).
    pub id: String,
    pub name: String,
}

/// The outside service behind these settings; None: the model runs on a machine of the server's owner.
pub fn outside_service(provider: Provider, model: &str, base_url: Option<&str>) -> Option<Service> {
    let named = |id: &str, name: &str| Some(Service { id: id.to_string(), name: name.to_string() });
    let host = base_url.and_then(host);
    match provider {
        // Ollama's own cloud, called directly, or through a local Ollama that forwards the `…-cloud` models to it.
        Provider::Ollama => {
            let cloud_host = host.as_deref().is_some_and(|h| h == "ollama.com" || h.ends_with(".ollama.com"));
            let cloud_model = model.rsplit_once(':').is_some_and(|(_, tag)| tag.to_ascii_lowercase().ends_with("cloud"));
            if cloud_host || cloud_model { named("ollama-cloud", "Ollama Cloud") } else { None }
        }
        Provider::OpenaiCompatible => match host {
            Some(host) if is_private_host(&host) => None,
            Some(host) => named(&format!("openai-compatible:{host}"), &host),
            None => named("openai-compatible:?", "un service inconnu"),
        },
        _ => named(provider.id(), provider.name()),
    }
}

/// The lowercase host of an `http(s)://` address, without its port nor an IPv6's brackets.
pub fn host(url: &str) -> Option<String> {
    let url = reqwest::Url::parse(url).ok()?;
    let host = url.host_str()?.trim_start_matches('[').trim_end_matches(']').trim_end_matches('.');
    (!host.is_empty()).then(|| host.to_ascii_lowercase())
}

/// A host of the owner's own network: loopback, private ranges, Tailscale, or a name that only resolves at home.
pub fn is_private_host(host: &str) -> bool {
    match host.parse::<IpAddr>() {
        Ok(IpAddr::V4(ip)) => is_private_v4(ip),
        Ok(IpAddr::V6(ip)) => match ip.to_ipv4_mapped() {
            Some(v4) => is_private_v4(v4),
            // fc00::/7 (Tailscale's fd7a:… included) and fe80::/10.
            None => ip.is_loopback() || (ip.segments()[0] & 0xfe00) == 0xfc00 || (ip.segments()[0] & 0xffc0) == 0xfe80,
        },
        Err(_) => {
            const SUFFIXES: [&str; 7] = [".localhost", ".local", ".internal", ".lan", ".home.arpa", ".home", ".ts.net"];
            !host.contains('.') || SUFFIXES.iter().any(|s| host.ends_with(s))
        }
    }
}

fn is_private_v4(ip: std::net::Ipv4Addr) -> bool {
    let [a, b, ..] = ip.octets();
    // 100.64.0.0/10: Tailscale.
    ip.is_loopback() || ip.is_private() || ip.is_link_local() || (a == 100 && (64..128).contains(&b))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn service(provider: Provider, model: &str, url: Option<&str>) -> Option<String> {
        outside_service(provider, model, url).map(|s| s.id)
    }

    #[test]
    fn ids_are_read_back() {
        for p in Provider::ALL {
            assert_eq!(Provider::by_id(p.id()), Some(p));
        }
        assert_eq!(Provider::by_id("none"), None);
        assert_eq!(Provider::by_id("Anthropic"), None);
    }

    /// `ai/src/protocol.ts` lists the same providers.
    #[test]
    fn the_node_process_knows_the_same_providers() {
        let protocol = include_str!("../../../ai/src/protocol.ts");
        let listed = protocol.split_once("export type Provider =").unwrap().1.split_once(';').unwrap().0;
        let ids: Vec<&str> = listed.split('\'').skip(1).step_by(2).collect();
        assert_eq!(ids, Provider::ALL.map(Provider::id));
    }

    #[test]
    fn a_hosted_provider_is_always_an_outside_service() {
        assert_eq!(service(Provider::Anthropic, "m", None).as_deref(), Some("anthropic"));
        assert_eq!(service(Provider::Gateway, "m", None).as_deref(), Some("gateway"));
    }

    #[test]
    fn ollama_is_self_hosted_except_its_cloud() {
        assert_eq!(service(Provider::Ollama, "gemma4:31b", Some("http://localhost:11434")), None);
        assert_eq!(service(Provider::Ollama, "gemma4:31b", Some("https://ollama.example.org")), None);
        assert_eq!(service(Provider::Ollama, "gemma4:31b", Some("https://ollama.com")).as_deref(), Some("ollama-cloud"));
        assert_eq!(service(Provider::Ollama, "gpt-oss:120b-cloud", Some("http://localhost:11434")).as_deref(), Some("ollama-cloud"));
        assert_eq!(service(Provider::Ollama, "glm:cloud", Some("http://localhost:11434")).as_deref(), Some("ollama-cloud"));
        assert_eq!(service(Provider::Ollama, "cloud-writer:7b", Some("http://localhost:11434")), None);
    }

    #[test]
    fn a_compatible_server_is_an_outside_service_unless_on_a_private_network() {
        for url in [
            "http://localhost:1234/v1", "http://127.0.0.1/v1", "http://[::1]:8000/v1", "http://192.168.1.20:8000", "http://10.0.0.4",
            "http://100.101.102.103:8000", "http://gpu.tailnet.ts.net", "http://gpu.local", "http://vllm:8000/v1", "http://[fd7a:115c:a1e0::1]/v1",
        ] {
            assert_eq!(service(Provider::OpenaiCompatible, "m", Some(url)), None, "{url}");
        }
        assert_eq!(service(Provider::OpenaiCompatible, "m", Some("https://API.example.com:8443/v1")).as_deref(), Some("openai-compatible:api.example.com"));
        assert_eq!(service(Provider::OpenaiCompatible, "m", Some("http://100.128.0.1/v1")).as_deref(), Some("openai-compatible:100.128.0.1"));
        assert_eq!(service(Provider::OpenaiCompatible, "m", Some("https://evil-ts.net/v1")).as_deref(), Some("openai-compatible:evil-ts.net"));
        assert!(service(Provider::OpenaiCompatible, "m", None).is_some(), "unknown: treated as outside");
    }
}
