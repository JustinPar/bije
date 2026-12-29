use std::{sync::Arc, time::Duration};

use bijsender::{
    app,
    config::{self, Config},
    db, health, shutdown,
    state::AppState,
};
use tokio::net::TcpListener;
use tracing_subscriber::EnvFilter;

fn init_tracing() {
    let filter = EnvFilter::try_from_default_env().unwrap_or_else(|_| EnvFilter::new("info"));
    tracing_subscriber::fmt().with_env_filter(filter).json().init();
}

/// The server's state, also for the commands that post or delete like the API (`server delete-message`).
async fn build_state(config: &Config, pool: sqlx::PgPool) -> anyhow::Result<AppState> {
    let config = Arc::new(config.clone());
    let bridge = Arc::new(bijsender::ai::bridge::Bridge::new(config.ai_node.clone(), config.ai_dir.clone()));
    let ai = Arc::new(bijsender::ai::service::AiService::load(pool.clone(), config.clone(), bridge).await?);
    let config = &config;
    let web_push_key = bijsender::push::webpush::key_from_config(config);
    Ok(AppState {
        web_push_key: web_push_key.as_ref().map(|k| k.public_key()),
        relay: bijsender::push::relay::RelayClient::from_config(config, pool.clone()),
        db: pool,
        config: config.clone(),
        presence: Arc::new(bijsender::presence::InMemoryPresence::default()),
        media: Arc::new(bijsender::media::LocalMediaStore::new(config.media_dir.clone())),
        ai: ai.clone(),
        ai_service: ai,
        transcriber: bijsender::transcription::build_transcriber(config)?,
        link_previews: Arc::new(bijsender::link_preview::Previewer::new(config)),
        oauth: Arc::new(bijsender::oauth::OAuthState::new(config)),
        gifs: Arc::new(bijsender::gifs::Gifs::new(config)),
        asks: Arc::default(),
        // Direct sends, counted in the logs: devices without a `push_key` (push relay spec, « Migration »).
        push: Arc::new(bijsender::push::ProviderRouter {
            apns: match &config.apns {
                Some(cfg) => Arc::new(bijsender::push::CountedDirect(Arc::new(bijsender::push::apns::ApnsSender::new(cfg)?))),
                None => {
                    tracing::warn!("APNS_KEY_PATH not set, no push to iPhone and Mac");
                    Arc::new(bijsender::push::NoopPushSender)
                }
            },
            fcm: match &config.fcm_service_account {
                Some(path) => Arc::new(bijsender::push::CountedDirect(Arc::new(bijsender::push::fcm::FcmSender::new(path)?))),
                None => {
                    tracing::warn!("FCM_SERVICE_ACCOUNT_PATH not set, no push to Android");
                    Arc::new(bijsender::push::NoopPushSender)
                }
            },
            web: match web_push_key {
                Some(key) => Arc::new(bijsender::push::webpush::WebPushSender::new(key, config.web_push_subject.clone())?),
                None => Arc::new(bijsender::push::NoopPushSender),
            },
        }),
    })
}

/// The AI chosen in « Mon serveur », else the environment's. A database without that table yet has no choice in it.
async fn ai_in_use(config: &Config) -> bool {
    let saved = async {
        let pool = db::connect(&config.database_url).await.ok()?;
        sqlx::query_scalar::<_, String>("SELECT provider FROM ai_settings").fetch_optional(&pool).await.ok()?
    };
    let saved = tokio::time::timeout(std::time::Duration::from_secs(5), saved).await.ok().flatten();
    saved.as_deref().unwrap_or(&config.ai_provider) != "none"
}

/// `server ai-check`: whether the AI process starts here. Nothing to check on a server without AI.
async fn ai_check(config: &Config) -> anyhow::Result<()> {
    use bijsender::ai::bridge::{Bridge, Engine};
    if !ai_in_use(config).await {
        println!("no AI on this server");
        return Ok(());
    }
    match Bridge::new(config.ai_node.clone(), config.ai_dir.clone()).ready().await {
        Ok(()) => {
            println!("ok");
            Ok(())
        }
        Err(f) => anyhow::bail!("the AI process does not start: {}", f.detail.unwrap_or_else(|| format!("{:?}", f.kind))),
    }
}

#[tokio::main]
async fn main() -> anyhow::Result<()> {
    // Before anything else: deploy/remote/release.sh runs it to check a new binary on the server.
    if std::env::args().nth(1).as_deref() == Some("version") {
        println!("{}", health::BUILD_ID);
        return Ok(());
    }
    config::load_dotenv()?;
    init_tracing();
    let config = Config::from_env()?;
    // Also run by release.sh, before the switch: without a usable Node.js, a server whose AI worked would lose it.
    if std::env::args().nth(1).as_deref() == Some("ai-check") {
        return ai_check(&config).await;
    }
    let pool = db::connect(&config.database_url).await?;
    db::migrate(&pool).await?;
    bijsender::ai::personas::ensure_accounts(&pool).await?;
    bijsender::system_user::ensure_account(&pool).await?;

    let args: Vec<String> = std::env::args().collect();
    if args.get(1).map(String::as_str) == Some("invite") {
        let uses: i32 = args.get(2).and_then(|s| s.parse().ok()).unwrap_or(1);
        let days: i64 = args.get(3).and_then(|s| s.parse().ok()).unwrap_or(7);
        let code = bijsender::auth::create_invite(&pool, None, uses, days).await?;
        println!("{}/invite/{code}", config.public_url.trim_end_matches('/'));
        return Ok(());
    }
    // `server alert-group [<name or id> | off]`: the group of the disk alert (#187).
    if args.get(1).map(String::as_str) == Some("alert-group") {
        let name = (args.len() > 2).then(|| args[2..].join(" "));
        println!("{}", bijsender::disk_alert::alert_group_command(&pool, name.as_deref()).await?);
        return Ok(());
    }
    // `server release-group [<name or id> | off]`: the group where each new version's notes are posted.
    if args.get(1).map(String::as_str) == Some("release-group") {
        let name = (args.len() > 2).then(|| args[2..].join(" "));
        println!("{}", bijsender::release_notes::release_group_command(&pool, name.as_deref()).await?);
        return Ok(());
    }

    // `server moderation-group [<name or id> | off]`: the group where bije_app posts the reports (#3).
    if args.get(1).map(String::as_str) == Some("moderation-group") {
        let name = (args.len() > 2).then(|| args[2..].join(" "));
        println!("{}", bijsender::moderation::moderation_group_command(&pool, name.as_deref()).await?);
        return Ok(());
    }
    // `server admin <name or id> [on|off]`: shows, gives or removes the server's administration (its appearance in
    // the apps, « Mon serveur »).
    if args.get(1).map(String::as_str) == Some("admin") {
        println!("{}", bijsender::server_info::admin_command(&pool, &args[2..].join(" ")).await?);
        return Ok(());
    }
    // `server reset-password <name or id>`: a new password for someone who forgot theirs, shown once.
    if args.get(1).map(String::as_str) == Some("reset-password") {
        println!("{}", bijsender::auth::reset_password_command(&pool, &args[2..].join(" ")).await?);
        return Ok(());
    }
    // `server reports`: the reports not handled yet.
    if args.get(1).map(String::as_str) == Some("reports") {
        println!("{}", bijsender::moderation::reports_command(&pool).await?);
        return Ok(());
    }
    // `server delete-message <id>` and `server remove-user <name>`: act on a report; bije_app confirms in the
    // moderation group, whose push is sent before the command ends.
    if let Some(command @ ("delete-message" | "remove-user")) = args.get(1).map(String::as_str) {
        let arg = args[2..].join(" ");
        if arg.trim().is_empty() {
            anyhow::bail!("usage : server {command} <{}>", if command == "delete-message" { "id du message" } else { "nom" });
        }
        let state = build_state(&config, pool).await?;
        let line = if command == "delete-message" {
            let id: uuid::Uuid = arg.trim().parse().map_err(|_| anyhow::anyhow!("id de message invalide : {arg}"))?;
            bijsender::moderation::delete_message_command(&state, id).await?
        } else {
            bijsender::moderation::remove_user_command(&state, &arg).await?
        };
        bijsender::tasks::wait_idle(Duration::from_secs(20)).await;
        println!("{line}");
        return Ok(());
    }

    // `server demo-seed [--reset-passwords]`: the accounts and conversations of a demonstration server (App Store review).
    if args.get(1).map(String::as_str) == Some("demo-seed") {
        let reset = match args.get(2).map(String::as_str) {
            None => false,
            Some("--reset-passwords") => true,
            Some(other) => anyhow::bail!("usage : server demo-seed [--reset-passwords] (reçu : {other})"),
        };
        let state = build_state(&config, pool).await?;
        let report = bijsender::demo::demo_seed_command(&state, reset).await?;
        bijsender::tasks::wait_idle(Duration::from_secs(20)).await;
        println!("{report}");
        return Ok(());
    }

    // A fresh server (no account yet, e.g. a one-click Railway deployment): the first invitation, in the logs. Not
    // with a setup code: that code makes the first account, and an invitation in the logs would be a second way in.
    let first_invite = match config.setup_code {
        Some(_) => None,
        None => bijsender::auth::first_invite(&pool).await?,
    };
    if let Some(code) = first_invite {
        tracing::warn!(
            link = %format!("{}/invite/{code}", config.public_url.trim_end_matches('/')),
            "no account yet: open this first invitation to create one (1 use, 7 days)"
        );
    }

    // Handlers installed before binding: a restart signal is never fatal from here on.
    let signal = shutdown::signal();
    // Cancelled with the first signal: the periodic jobs (jobs.rs) start no new pass.
    let jobs_stop = bijsender::tasks::CancellationToken::new();
    let stop = {
        let jobs_stop = jobs_stop.clone();
        async move {
            signal.await;
            jobs_stop.cancel();
        }
    };
    let state = build_state(&config, pool).await?;
    if !state.gifs.enabled() {
        tracing::warn!("KLIPY_API_KEY not set, no GIF search");
    }
    bijsender::moderation::warn_without_moderation_group(&state.db).await;
    bijsender::legal::warn_without_operator(&config);
    bijsender::jobs::spawn_all(&state, &jobs_stop);
    app::spawn_release_announcement(state.clone());
    let relay = state.relay.clone();
    let ai = state.ai_service.active();
    let push_mode = health::push_mode(&state);
    let router = app::build_router(state, &jobs_stop);
    let listener = TcpListener::bind(config.bind_addr).await?;
    // Once the server listens: the relay calls it back during the registration.
    if let Some(relay) = relay {
        relay.spawn_registration();
    }
    tracing::info!(
        addr = %config.bind_addr,
        version = health::BUILD_ID,
        started_at = health::started_at(),
        apns_sandbox = ?config.apns.as_ref().map(|a| a.sandbox),
        ai = ai.settings.provider.map_or("none", |p| p.id()),
        ai_saved = ai.saved,
        ai_proxy = config.ai_proxy.is_some(),
        whisper = config.whisper_url.is_some(),
        push = push_mode,
        push_relay = config.push_relay_url.as_deref(),
        "listening"
    );
    shutdown::serve_with_shutdown(listener, router, stop, Duration::from_secs(config.shutdown_grace_secs)).await?;
    tracing::info!("server stopped");
    Ok(())
}
