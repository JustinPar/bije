//! The GIF provider interface: Klipy today (`klipy.rs`), another one later without touching the apps.

use async_trait::async_trait;
use reqwest::Url;

/// One file of a GIF at one size.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Variant {
    pub url: Url,
    pub width: u32,
    pub height: u32,
    /// Bytes, as the provider announces it (0 when unknown).
    pub size: u64,
}

/// A GIF as the provider describes it, with the two files the server may download.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ProviderGif {
    /// The provider's id (Klipy: the `slug`), sent to the apps as `id`.
    pub id: String,
    pub title: String,
    /// The animated preview of the picker grid (`GET /gifs/preview/{id}`).
    pub preview: Variant,
    /// The file stored when the GIF is sent (`POST /media` purpose=gif).
    pub send: Variant,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ProviderPage {
    pub items: Vec<ProviderGif>,
    pub has_next: bool,
}

/// The provider could not answer (no key, network, timeout, quota, non-2xx, unreadable answer). The text never
/// holds the API key, a search text or an id: it is logged.
#[derive(Debug, thiserror::Error)]
#[error("gif provider unavailable: {0}")]
pub struct GifError(pub String);

#[async_trait]
pub trait GifProvider: Send + Sync {
    async fn trending(&self, page: u32) -> Result<ProviderPage, GifError>;
    async fn search(&self, query: &str, page: u32) -> Result<ProviderPage, GifError>;
    /// One GIF by id; None when the provider does not know it.
    async fn item(&self, id: &str) -> Result<Option<ProviderGif>, GifError>;
    /// Tells the provider a GIF was sent (`query`: the search that found it, when known).
    async fn share(&self, id: &str, query: Option<&str>) -> Result<(), GifError>;
}
