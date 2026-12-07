mod common;

use std::{
    process::{Command, Stdio},
    time::{Duration, Instant},
};

use axum::{routing::get, Router};
use bijsender::shutdown::serve_with_shutdown;
use tokio::{net::TcpListener, sync::oneshot};

#[tokio::test]
async fn in_flight_request_finishes_and_new_connections_are_refused() {
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    let router = Router::new().route("/slow", get(|| async {
        tokio::time::sleep(Duration::from_millis(800)).await;
        "done"
    }));
    let (tx, rx) = oneshot::channel::<()>();
    let server = tokio::spawn(serve_with_shutdown(listener, router, async move { let _ = rx.await; }, Duration::from_secs(5)));

    let request = tokio::spawn(async move { reqwest::get(format!("http://{addr}/slow")).await.unwrap().text().await.unwrap() });
    tokio::time::sleep(Duration::from_millis(200)).await;
    tx.send(()).unwrap();

    assert_eq!(request.await.unwrap(), "done");
    tokio::time::timeout(Duration::from_secs(3), server).await.expect("server must stop").unwrap().unwrap();
    assert!(tokio::net::TcpStream::connect(addr).await.is_err(), "the listener must be closed");
}

#[tokio::test]
async fn shutdown_is_bounded_by_the_grace_period() {
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    let router = Router::new().route("/hang", get(|| async {
        tokio::time::sleep(Duration::from_secs(60)).await;
        "late"
    }));
    let (tx, rx) = oneshot::channel::<()>();
    let server = tokio::spawn(serve_with_shutdown(listener, router, async move { let _ = rx.await; }, Duration::from_millis(300)));
    tokio::spawn(async move { let _ = reqwest::get(format!("http://{addr}/hang")).await; });
    tokio::time::sleep(Duration::from_millis(200)).await;

    let started = Instant::now();
    tx.send(()).unwrap();
    tokio::time::timeout(Duration::from_secs(3), server).await.expect("server must stop").unwrap().unwrap();
    assert!(started.elapsed() < Duration::from_secs(2), "took {:?}", started.elapsed());
}

#[tokio::test]
async fn shutdown_lets_background_tasks_finish() {
    let (tx, mut rx) = oneshot::channel::<()>();
    bijsender::tasks::spawn_background("slow-ai-reply", async move {
        tokio::time::sleep(Duration::from_millis(500)).await;
        let _ = tx.send(());
    });
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let started = Instant::now();
    serve_with_shutdown(listener, Router::new(), async {}, Duration::from_secs(5)).await.unwrap();
    assert!(started.elapsed() >= Duration::from_millis(450), "returned after {:?}", started.elapsed());
    assert!(rx.try_recv().is_ok(), "the background task must have completed");
}

fn free_port() -> u16 {
    std::net::TcpListener::bind("127.0.0.1:0").unwrap().local_addr().unwrap().port()
}

#[tokio::test]
async fn the_binary_exits_cleanly_on_sigterm_sighup_and_sigint() {
    for sig in ["TERM", "HUP", "INT"] {
        let (db_name, url) = common::create_fresh_database().await;
        let _drop = common::DropDatabase(db_name);
        let port = free_port();
        let dir = tempfile::TempDir::new().unwrap();
        let passthrough = std::env::vars().filter(|(k, _)| ["USER", "HOME", "PGUSER", "PGPASSWORD", "PGHOST"].contains(&k.as_str()));
        let mut child = Command::new(env!("CARGO_BIN_EXE_server"))
            .env_clear()
            .envs(passthrough)
            .env("DATABASE_URL", &url)
            .env("BIND_ADDR", format!("127.0.0.1:{port}"))
            .env("MEDIA_DIR", dir.path())
            .env("AI_PROVIDER", "none")
            .env("SHUTDOWN_GRACE_SECS", "5")
            .current_dir(dir.path())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
            .unwrap();

        let health = format!("http://127.0.0.1:{port}/health/live");
        let mut up = false;
        for _ in 0..150 {
            if reqwest::get(&health).await.map(|r| r.status().is_success()).unwrap_or(false) {
                up = true;
                break;
            }
            tokio::time::sleep(Duration::from_millis(100)).await;
        }
        if !up {
            let _ = child.kill();
            panic!("SIG{sig}: the server did not start");
        }

        let kill = Command::new("kill").arg(format!("-{sig}")).arg(child.id().to_string()).status().unwrap();
        assert!(kill.success());
        let mut status = None;
        for _ in 0..100 {
            if let Some(s) = child.try_wait().unwrap() {
                status = Some(s);
                break;
            }
            tokio::time::sleep(Duration::from_millis(100)).await;
        }
        let Some(status) = status else {
            let _ = child.kill();
            panic!("SIG{sig}: still running after 10 s");
        };
        assert!(status.success(), "SIG{sig}: exit status {status:?} (killed by the signal = no handler)");
    }
}
