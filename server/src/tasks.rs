use std::{
    future::Future,
    sync::atomic::{AtomicUsize, Ordering},
    time::Duration,
};

use tokio::task::JoinHandle;
pub use tokio_util::sync::CancellationToken;

/// Background tasks started with `spawn_background` and not finished yet.
static IN_FLIGHT: AtomicUsize = AtomicUsize::new(0);

struct InFlight;

impl InFlight {
    fn enter() -> Self {
        IN_FLIGHT.fetch_add(1, Ordering::SeqCst);
        InFlight
    }
}

impl Drop for InFlight {
    fn drop(&mut self) {
        IN_FLIGHT.fetch_sub(1, Ordering::SeqCst);
    }
}

/// Spawns a fire-and-forget task. A panic inside it is logged, never silently lost,
/// and never takes the server down. The returned handle completes when the task ends.
/// Graceful shutdown waits for these tasks (see `wait_idle`).
pub fn spawn_background<F>(name: &'static str, fut: F) -> JoinHandle<()>
where
    F: Future<Output = ()> + Send + 'static,
{
    let guard = InFlight::enter();
    let inner = tokio::spawn(fut);
    tokio::spawn(async move {
        let _guard = guard;
        if let Err(err) = inner.await {
            if err.is_panic() {
                tracing::error!(task = name, error = %err, "background task panicked");
            }
        }
    })
}

/// Like `spawn_background` (a panic is logged, never lost), but graceful shutdown does not wait for it: for work
/// that is safe to cut at any point and resumes on its own after a restart (the AI memory).
pub fn spawn_detached<F>(name: &'static str, fut: F) -> JoinHandle<()>
where
    F: Future<Output = ()> + Send + 'static,
{
    let inner = tokio::spawn(fut);
    tokio::spawn(async move {
        if let Err(err) = inner.await {
            if err.is_panic() {
                tracing::error!(task = name, error = %err, "detached task panicked");
            }
        }
    })
}

/// When a periodic job runs for the first time.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FirstRun {
    /// At start, then `period` after the end of each pass.
    Immediately,
    /// One `period` after start, then the same.
    AfterPeriod,
}

/// Runs `pass` again and again, `period` after the end of the previous one (a fixed delay, not a fixed
/// rate). An error or a panic is logged with the job's name and the job goes on after the same wait.
/// On `stop` no new pass starts: the wait is cut short, a pass already running is left to end (cut
/// only when the process exits). Graceful shutdown does not wait for it (see `spawn_background`).
/// The jobs are listed in `jobs.rs`.
pub fn spawn_periodic<F, Fut, E>(name: &'static str, period: Duration, first: FirstRun, stop: CancellationToken, mut pass: F) -> JoinHandle<()>
where
    F: FnMut() -> Fut + Send + 'static,
    Fut: Future<Output = Result<(), E>> + Send + 'static,
    E: std::fmt::Display + Send + 'static,
{
    // AfterPeriod: the loop's first "pass" only waits.
    let mut skip = first == FirstRun::AfterPeriod;
    spawn_loop(name, period, stop, move || {
        let fut = if std::mem::take(&mut skip) { None } else { Some(pass()) };
        async move {
            if let Some(fut) = fut {
                if let Err(error) = fut.await {
                    tracing::warn!(job = name, %error, "periodic job failed");
                }
            }
            period
        }
    })
}

/// The loop under `spawn_periodic`, for a job that chooses its own pace: each pass returns how long
/// to wait before the next one (`Duration::ZERO`: at once). A pass that panics is logged with the
/// job's name and followed by `after_panic`, then the loop goes on. Stops like `spawn_periodic`.
pub fn spawn_loop<F, Fut>(name: &'static str, after_panic: Duration, stop: CancellationToken, mut pass: F) -> JoinHandle<()>
where
    F: FnMut() -> Fut + Send + 'static,
    Fut: Future<Output = Duration> + Send + 'static,
{
    use futures::FutureExt;
    spawn_detached(name, async move {
        loop {
            if stop.is_cancelled() {
                break;
            }
            // Both the call and its future are inside: a panic in either ends this pass only.
            let wait = match std::panic::AssertUnwindSafe(async { pass().await }).catch_unwind().await {
                Ok(wait) => wait,
                Err(panic) => {
                    let message = panic
                        .downcast_ref::<&str>()
                        .map(|s| s.to_string())
                        .or_else(|| panic.downcast_ref::<String>().cloned())
                        .unwrap_or_default();
                    tracing::error!(job = name, panic = %message, "job pass panicked");
                    after_panic
                }
            };
            if !wait.is_zero() {
                tokio::select! {
                    biased;
                    _ = stop.cancelled() => break,
                    _ = tokio::time::sleep(wait) => {}
                }
            }
        }
        tracing::debug!(job = name, "job stopped");
    })
}

/// Number of background tasks still running.
pub fn in_flight() -> usize {
    IN_FLIGHT.load(Ordering::SeqCst)
}

/// Waits until no background task is running, at most `timeout`. True when idle.
pub async fn wait_idle(timeout: Duration) -> bool {
    let deadline = tokio::time::Instant::now() + timeout;
    loop {
        if in_flight() == 0 {
            return true;
        }
        if tokio::time::Instant::now() >= deadline {
            return false;
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::Arc;

    #[tokio::test]
    async fn panics_are_contained() {
        let handle = spawn_background("boom", async { panic!("boom") });
        assert!(handle.await.is_ok());
    }

    #[tokio::test]
    async fn normal_tasks_run() {
        let (tx, rx) = tokio::sync::oneshot::channel();
        spawn_background("ok", async move { tx.send(42).unwrap() }).await.unwrap();
        assert_eq!(rx.await.unwrap(), 42);
    }

    #[tokio::test]
    async fn detached_tasks_contain_panics_and_never_hold_up_shutdown() {
        assert!(spawn_detached("boom", async { panic!("boom") }).await.is_ok());
        let (tx, rx) = tokio::sync::oneshot::channel::<()>();
        let handle = spawn_detached("held", async move {
            let _ = rx.await;
        });
        // Other tests' background tasks end quickly; this one is held and must not count.
        assert!(wait_idle(Duration::from_secs(5)).await);
        tx.send(()).unwrap();
        handle.await.unwrap();
    }

    /// Lets the spawned job run until it waits again (paused clock: no real time passes).
    async fn settle() {
        for _ in 0..10 {
            tokio::task::yield_now().await;
        }
    }

    fn counting(runs: &Arc<AtomicUsize>, fail: bool) -> impl FnMut() -> std::future::Ready<Result<(), String>> + Send + 'static {
        let runs = runs.clone();
        move || {
            runs.fetch_add(1, Ordering::SeqCst);
            std::future::ready(if fail { Err("boom".to_string()) } else { Ok(()) })
        }
    }

    #[tokio::test(start_paused = true)]
    async fn periodic_runs_at_once_then_every_period() {
        let runs = Arc::new(AtomicUsize::new(0));
        let stop = CancellationToken::new();
        let handle = spawn_periodic("test", Duration::from_secs(60), FirstRun::Immediately, stop.clone(), counting(&runs, false));
        settle().await;
        assert_eq!(runs.load(Ordering::SeqCst), 1);
        tokio::time::advance(Duration::from_secs(59)).await;
        settle().await;
        assert_eq!(runs.load(Ordering::SeqCst), 1);
        tokio::time::advance(Duration::from_secs(1)).await;
        settle().await;
        assert_eq!(runs.load(Ordering::SeqCst), 2);
        stop.cancel();
        handle.await.unwrap();
    }

    #[tokio::test(start_paused = true)]
    async fn periodic_can_wait_a_period_first() {
        let runs = Arc::new(AtomicUsize::new(0));
        let stop = CancellationToken::new();
        let handle = spawn_periodic("test", Duration::from_secs(60), FirstRun::AfterPeriod, stop.clone(), counting(&runs, false));
        settle().await;
        assert_eq!(runs.load(Ordering::SeqCst), 0);
        tokio::time::advance(Duration::from_secs(60)).await;
        settle().await;
        assert_eq!(runs.load(Ordering::SeqCst), 1);
        stop.cancel();
        handle.await.unwrap();
    }

    #[tokio::test(start_paused = true)]
    async fn periodic_keeps_going_after_an_error() {
        let runs = Arc::new(AtomicUsize::new(0));
        let stop = CancellationToken::new();
        let handle = spawn_periodic("test", Duration::from_secs(10), FirstRun::Immediately, stop.clone(), counting(&runs, true));
        settle().await;
        tokio::time::advance(Duration::from_secs(10)).await;
        settle().await;
        assert_eq!(runs.load(Ordering::SeqCst), 2);
        stop.cancel();
        handle.await.unwrap();
    }

    #[tokio::test(start_paused = true)]
    async fn periodic_stops_while_waiting_and_never_starts_after_stop() {
        let runs = Arc::new(AtomicUsize::new(0));
        let stop = CancellationToken::new();
        let handle = spawn_periodic("test", Duration::from_secs(3600), FirstRun::Immediately, stop.clone(), counting(&runs, false));
        settle().await;
        stop.cancel();
        // Ends without the hour going by.
        tokio::time::timeout(Duration::from_secs(1), handle).await.expect("stopped").unwrap();
        assert_eq!(runs.load(Ordering::SeqCst), 1);

        let late = Arc::new(AtomicUsize::new(0));
        spawn_periodic("late", Duration::from_secs(1), FirstRun::Immediately, stop.clone(), counting(&late, false)).await.unwrap();
        assert_eq!(late.load(Ordering::SeqCst), 0);
    }

    #[tokio::test(start_paused = true)]
    async fn loop_waits_what_each_pass_returns() {
        let runs = Arc::new(AtomicUsize::new(0));
        let stop = CancellationToken::new();
        let counter = runs.clone();
        let handle = spawn_loop("test", Duration::from_secs(60), stop.clone(), move || {
            // Three passes back to back, then idle for a minute.
            let n = counter.fetch_add(1, Ordering::SeqCst) + 1;
            std::future::ready(if n < 3 { Duration::ZERO } else { Duration::from_secs(60) })
        });
        settle().await;
        assert_eq!(runs.load(Ordering::SeqCst), 3);
        tokio::time::advance(Duration::from_secs(60)).await;
        settle().await;
        assert_eq!(runs.load(Ordering::SeqCst), 4);
        stop.cancel();
        handle.await.unwrap();
    }

    #[tokio::test(start_paused = true)]
    async fn periodic_keeps_going_after_a_panic() {
        let runs = Arc::new(AtomicUsize::new(0));
        let stop = CancellationToken::new();
        let counter = runs.clone();
        let handle = spawn_periodic("test", Duration::from_secs(10), FirstRun::Immediately, stop.clone(), move || {
            let n = counter.fetch_add(1, Ordering::SeqCst) + 1;
            async move {
                if n == 1 {
                    panic!("boom");
                }
                Ok::<(), String>(())
            }
        });
        settle().await;
        assert_eq!(runs.load(Ordering::SeqCst), 1);
        // The normal wait still applies after the panic.
        tokio::time::advance(Duration::from_secs(9)).await;
        settle().await;
        assert_eq!(runs.load(Ordering::SeqCst), 1);
        tokio::time::advance(Duration::from_secs(1)).await;
        settle().await;
        assert_eq!(runs.load(Ordering::SeqCst), 2);
        stop.cancel();
        handle.await.unwrap();
    }

    #[tokio::test(start_paused = true)]
    async fn loop_keeps_going_after_a_panic() {
        let runs = Arc::new(AtomicUsize::new(0));
        let stop = CancellationToken::new();
        let counter = runs.clone();
        let handle = spawn_loop("test", Duration::from_secs(30), stop.clone(), move || {
            let n = counter.fetch_add(1, Ordering::SeqCst) + 1;
            async move {
                if n == 1 {
                    panic!("boom");
                }
                Duration::from_secs(60)
            }
        });
        settle().await;
        assert_eq!(runs.load(Ordering::SeqCst), 1);
        tokio::time::advance(Duration::from_secs(30)).await;
        settle().await;
        assert_eq!(runs.load(Ordering::SeqCst), 2);
        stop.cancel();
        handle.await.unwrap();
    }

    #[tokio::test(start_paused = true)]
    async fn periodic_stop_during_a_pass_prevents_the_next_one() {
        let runs = Arc::new(AtomicUsize::new(0));
        let stop = CancellationToken::new();
        let release = Arc::new(tokio::sync::Notify::new());
        let (counter, gate) = (runs.clone(), release.clone());
        let handle = spawn_periodic("test", Duration::ZERO, FirstRun::Immediately, stop.clone(), move || {
            counter.fetch_add(1, Ordering::SeqCst);
            let gate = gate.clone();
            async move {
                gate.notified().await;
                Ok::<(), String>(())
            }
        });
        settle().await;
        assert_eq!(runs.load(Ordering::SeqCst), 1);
        stop.cancel();
        release.notify_one();
        tokio::time::timeout(Duration::from_secs(1), handle).await.expect("stopped").unwrap();
        assert_eq!(runs.load(Ordering::SeqCst), 1);
    }

    #[tokio::test]
    async fn wait_idle_waits_for_running_tasks() {
        let (tx, rx) = tokio::sync::oneshot::channel::<()>();
        let handle = spawn_background("held", async move {
            let _ = rx.await;
        });
        assert!(in_flight() >= 1);
        assert!(!wait_idle(Duration::from_millis(100)).await);
        tx.send(()).unwrap();
        handle.await.unwrap();
        assert!(wait_idle(Duration::from_secs(2)).await);
    }
}
