use std::net::SocketAddr;

use bije_relay::{config, router, Config, RelayState};
use tracing_subscriber::EnvFilter;

#[tokio::main]
async fn main() -> anyhow::Result<()> {
    let filter = EnvFilter::try_from_default_env().unwrap_or_else(|_| EnvFilter::new("info"));
    tracing_subscriber::fmt().with_env_filter(filter).json().init();
    let config = Config::from_env()?;
    let senders = config::senders_from_env()?;
    let addr = SocketAddr::from(([0, 0, 0, 0], config.port));
    tracing::info!(
        %addr,
        apns = senders.apns.is_some(),
        fcm = senders.fcm.is_some(),
        deny = config.deny.len(),
        rate_per_minute = config.rate_per_minute,
        device_rate_per_minute = config.device_rate_per_minute,
        trust_proxy = config.trust_proxy,
        "bije-relay listening"
    );
    if config.allow_http {
        tracing::warn!("RELAY_ALLOW_HTTP is on: servers at http:// and private addresses are accepted (local trials only)");
    }
    let app = router(RelayState::new(config, senders)?);
    let listener = tokio::net::TcpListener::bind(addr).await?;
    axum::serve(listener, app.into_make_service_with_connect_info::<SocketAddr>())
        .with_graceful_shutdown(async {
            let ctrl_c = tokio::signal::ctrl_c();
            let mut term = tokio::signal::unix::signal(tokio::signal::unix::SignalKind::terminate()).expect("SIGTERM handler");
            tokio::select! { _ = ctrl_c => {}, _ = term.recv() => {} }
        })
        .await?;
    Ok(())
}
