//! Graceful shutdown. On SIGTERM (deploy), SIGHUP (alwaysdata restarting a Service) or SIGINT:
//! stop accepting connections, let in-flight requests and background tasks finish, bounded by a
//! grace period, then return so the process exits 0 and the Service manager starts it again.
//! Upgraded WebSocket connections are not waited for: clients reconnect.

use std::{
    future::{Future, IntoFuture},
    net::SocketAddr,
    sync::Arc,
    time::Duration,
};

use axum::Router;
use tokio::{net::TcpListener, sync::Notify, time::Instant};

/// Installs the SIGTERM, SIGHUP and SIGINT handlers now (so a signal arriving before the server
/// polls the future is not fatal) and resolves on the first of them.
pub fn signal() -> impl Future<Output = ()> + Send + 'static {
    use tokio::signal::unix::{signal, SignalKind};
    let mut term = signal(SignalKind::terminate()).expect("install SIGTERM handler");
    let mut hup = signal(SignalKind::hangup()).expect("install SIGHUP handler");
    let mut int = signal(SignalKind::interrupt()).expect("install SIGINT handler");
    async move {
        let name = tokio::select! {
            _ = term.recv() => "SIGTERM",
            _ = hup.recv() => "SIGHUP",
            _ = int.recv() => "SIGINT",
        };
        tracing::info!(signal = name, "shutdown requested");
    }
}

/// Serves `router` until `shutdown` resolves, then drains for at most `grace`: in-flight requests
/// first, then background tasks. `wait_idle` always runs once the server has stopped.
pub async fn serve_with_shutdown<F>(listener: TcpListener, router: Router, shutdown: F, grace: Duration) -> std::io::Result<()>
where
    F: Future<Output = ()> + Send + 'static,
{
    let triggered = Arc::new(Notify::new());
    let notify = triggered.clone();
    let server = axum::serve(listener, router.into_make_service_with_connect_info::<SocketAddr>())
        .with_graceful_shutdown(async move {
            shutdown.await;
            notify.notify_one();
        })
        .into_future();
    tokio::pin!(server);

    // With nothing in flight the server can finish in the same wake as the notification. That
    // branch must fall through to `wait_idle`, never return early, or background tasks are dropped.
    let stopped = tokio::select! {
        biased;
        _ = triggered.notified() => None,
        res = &mut server => Some(res),
    };

    let deadline = Instant::now() + grace;
    let served = match stopped {
        Some(res) => res,
        None => {
            tracing::info!(grace_secs = grace.as_secs_f32(), "draining connections");
            match tokio::time::timeout_at(deadline, &mut server).await {
                Ok(res) => res,
                Err(_) => {
                    tracing::warn!("grace period over with requests still in flight");
                    Ok(())
                }
            }
        }
    };
    let remaining = deadline.saturating_duration_since(Instant::now());
    if !crate::tasks::wait_idle(remaining).await {
        tracing::warn!(in_flight = crate::tasks::in_flight(), "grace period over with background tasks still running");
    }
    served
}
