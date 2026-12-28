use std::sync::Arc;

use sqlx::PgPool;

use crate::{config::Config, presence::PresenceStore};

#[derive(Clone)]
pub struct AppState {
    pub db: PgPool,
    pub config: Arc<Config>,
    pub presence: Arc<dyn PresenceStore>,
    pub media: Arc<dyn crate::media::MediaStore>,
    pub ai: Arc<dyn crate::ai::AiProvider>,
    /// The same AI, for the settings of « Mon serveur » (`ai::settings`).
    pub ai_service: Arc<crate::ai::service::AiService>,
    /// Direct sending (devices without a `push_key`, and Web Push).
    pub push: Arc<dyn crate::push::PushSender>,
    /// The push relay (#13): devices with a `push_key` get their APNs and FCM notifications through it. None:
    /// `PUSH_RELAY_URL=off` (or no default relay yet).
    pub relay: Option<Arc<crate::push::relay::RelayClient>>,
    pub transcriber: Arc<dyn crate::transcription::Transcriber>,
    pub link_previews: Arc<crate::link_preview::Previewer>,
    /// Client metadata documents of the AI agents (OAuth, `/mcp`).
    pub oauth: Arc<crate::oauth::OAuthState>,
    pub gifs: Arc<crate::gifs::Gifs>,
    /// The questions to the AI under way (`POST /search/ask`).
    pub asks: Arc<crate::ai::ask::Asking>,
    /// The VAPID public key (base64url) the web subscribes with (#70); None: no Web Push.
    pub web_push_key: Option<String>,
}
