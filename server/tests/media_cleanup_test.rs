//! Orphan media and the size of `media/` (#147).
mod common;

use bijsender::media::retention::{measure_media, media_bytes, purge_orphan_media};
use common::{Session, TestApp};
use uuid::Uuid;

async fn upload(app: &TestApp, s: &Session) -> Uuid {
    app.upload_voice(s).await["id"].as_str().unwrap().parse().unwrap()
}

async fn backdate_hours(app: &TestApp, media: Uuid, hours: i32) {
    sqlx::query("UPDATE media SET created_at = now() - make_interval(hours => $2) WHERE id = $1")
        .bind(media).bind(hours).execute(&app.db).await.unwrap();
}

/// The file on disk, `None` once the row is gone.
async fn file(app: &TestApp, media: Uuid) -> Option<std::path::PathBuf> {
    let path: Option<String> = sqlx::query_scalar("SELECT path FROM media WHERE id = $1").bind(media).fetch_optional(&app.db).await.unwrap();
    path.map(|p| app.media_dir.path().join(p))
}

#[tokio::test]
async fn a_deleted_message_and_a_never_sent_upload_lose_their_media_after_a_day() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;

    let deleted = upload(&app, &alice).await;
    let sent = app.send_voice(&alice, conv, deleted).await.json::<serde_json::Value>().await.unwrap();
    let path = file(&app, deleted).await.unwrap();
    assert_eq!(app.auth_delete(&alice, &format!("/messages/{}", sent["id"].as_str().unwrap())).send().await.unwrap().status(), 200);
    let never_sent = upload(&app, &alice).await;
    let kept = upload(&app, &alice).await;
    assert_eq!(app.send_voice(&alice, conv, kept).await.status(), 201);
    let fresh = upload(&app, &alice).await;

    for media in [deleted, never_sent, kept] {
        backdate_hours(&app, media, 25).await;
    }
    backdate_hours(&app, fresh, 23).await;

    assert_eq!(purge_orphan_media(&app.state).await.unwrap(), 2);
    assert!(file(&app, deleted).await.is_none() && !path.exists(), "row and file of the deleted message's audio");
    assert!(file(&app, never_sent).await.is_none());
    assert!(file(&app, kept).await.unwrap().exists(), "a message still uses it");
    assert!(file(&app, fresh).await.unwrap().exists(), "younger than a day: its message may be on its way");
    assert_eq!(purge_orphan_media(&app.state).await.unwrap(), 0, "once only");
}

#[tokio::test]
async fn profile_and_group_photos_are_never_orphans() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let photo = |purpose: &'static str| {
        let png = image_png();
        let part = reqwest::multipart::Part::bytes(png).file_name("p.png").mime_str("image/png").unwrap();
        reqwest::multipart::Form::new().text("purpose", purpose).part("file", part)
    };
    let avatar: Uuid = app.auth_post(&alice, "/media").multipart(photo("avatar")).send().await.unwrap()
        .json::<serde_json::Value>().await.unwrap()["id"].as_str().unwrap().parse().unwrap();
    let resp = app.auth_patch(&alice, "/users/me").json(&serde_json::json!({ "avatar_media_id": avatar })).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    let group_photo: Uuid = app.auth_post(&alice, "/media").multipart(photo("avatar")).send().await.unwrap()
        .json::<serde_json::Value>().await.unwrap()["id"].as_str().unwrap().parse().unwrap();
    let group = app.create_group(&alice, "Famille", &[]).await;
    let resp = app.auth_patch(&alice, &format!("/conversations/{group}")).json(&serde_json::json!({ "avatar_media_id": group_photo })).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    for media in [avatar, group_photo] {
        backdate_hours(&app, media, 24 * 30).await;
    }
    assert_eq!(purge_orphan_media(&app.state).await.unwrap(), 0);
    assert!(file(&app, avatar).await.is_some() && file(&app, group_photo).await.is_some());
}

#[tokio::test]
async fn a_bijou_banner_is_not_an_orphan() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let part = reqwest::multipart::Part::bytes(image_png()).file_name("b.png").mime_str("image/png").unwrap();
    let form = reqwest::multipart::Form::new().text("purpose", "banner").part("file", part);
    let banner: Uuid = app.auth_post(&alice, "/media").multipart(form).send().await.unwrap()
        .json::<serde_json::Value>().await.unwrap()["id"].as_str().unwrap().parse().unwrap();
    let group = app.create_group(&alice, "Fête", &[]).await;
    let user: Uuid = sqlx::query_scalar("SELECT id FROM users WHERE display_name = 'Alice'").fetch_one(&app.db).await.unwrap();
    sqlx::query(
        "INSERT INTO bijoux (id, conversation_id, owner_id, created_by, title, starts_at, visibility, banner_media_id)
         VALUES ($1, $2, $3, $3, 'Fête', now() + interval '1 day', 'private', $4)",
    )
    .bind(Uuid::new_v4()).bind(group).bind(user).bind(banner)
    .execute(&app.db).await.unwrap();
    backdate_hours(&app, banner, 24 * 30).await;
    assert_eq!(purge_orphan_media(&app.state).await.unwrap(), 0);
    assert!(file(&app, banner).await.is_some());
}

#[tokio::test]
async fn the_size_of_media_is_measured_and_shown_in_health() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    upload(&app, &alice).await;
    upload(&app, &alice).await;
    let (bytes, files) = measure_media(app.media_dir.path().to_path_buf()).await.unwrap();
    assert_eq!(files, 2);
    assert_eq!(bytes, 2 * common::VOICE_M4A.len() as u64);
    assert!(media_bytes().is_some());
    let health: serde_json::Value = app.get("/health").send().await.unwrap().json().await.unwrap();
    assert!(health["media_bytes"].is_u64(), "{health}");
}

/// A 2×2 PNG.
fn image_png() -> Vec<u8> {
    use base64::Engine;
    base64::engine::general_purpose::STANDARD
        .decode("iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAFklEQVR4nGP8z8DAwMDAxMDAwMDAAAANHQEDasKb6QAAAABJRU5ErkJggg==")
        .unwrap()
}

/// The disk alert (#187): a message of bije_app (#213) in the group chosen by command, above the limit only,
/// once a week.
#[tokio::test]
async fn bije_app_warns_the_chosen_group_when_the_disk_is_above_the_limit() {
    use bijsender::disk_alert::{alert_group_command, alert_if_over, database_size, Usage};
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let group = app.create_group(&alice, "Tech", &[]).await;

    assert!(!alert_if_over(&app.state, Usage { home: u64::MAX, database: None, media: None }).await.unwrap(), "no group chosen yet");
    assert_eq!(alert_group_command(&app.db, Some("tech")).await.unwrap(), format!("Alerte disque : groupe « Tech » ({group})"));

    assert!(!alert_if_over(&app.state, Usage { home: 11_900_000_000, database: None, media: None }).await.unwrap(), "below the 12 GB default");
    assert!(alert_if_over(&app.state, Usage { home: 12_400_000_000, database: None, media: Some(4_100_000_000) }).await.unwrap());
    assert!(!alert_if_over(&app.state, Usage { home: 12_500_000_000, database: None, media: None }).await.unwrap(), "not again this week");
    let messages = app.messages(&alice, group).await;
    let alerts: Vec<_> = messages.iter().filter(|m| m["body"].as_str().unwrap().starts_with("⚠️ Espace disque")).collect();
    assert_eq!(alerts.len(), 1);
    assert_eq!(alerts[0]["author_id"], "00000000-0000-4000-8000-000000000100", "written by bije_app");

    sqlx::query("UPDATE messages SET created_at = now() - interval '8 days' WHERE client_id LIKE 'disk-alert-%'")
        .execute(&app.db).await.unwrap();
    assert!(alert_if_over(&app.state, Usage { home: 12_500_000_000, database: None, media: None }).await.unwrap(), "a week later, still above: once more");

    // The database counts too (alwaysdata's quota includes it): just under the limit at home, over with it.
    sqlx::query("UPDATE messages SET created_at = now() - interval '8 days' WHERE client_id LIKE 'disk-alert-%'")
        .execute(&app.db).await.unwrap();
    let database = database_size(&app.db).await.unwrap();
    assert!(database > 0);
    assert!(alert_if_over(&app.state, Usage { home: 12_000_000_000 - database / 2, database: Some(database), media: None }).await.unwrap());

    assert_eq!(alert_group_command(&app.db, Some("off")).await.unwrap(), "Alerte disque : désactivée");
    assert!(!alert_if_over(&app.state, Usage { home: u64::MAX, database: None, media: None }).await.unwrap(), "off");
}

/// An alert @ia posted this week, before bije_app signed them (#213), is not repeated after the deploy.
#[tokio::test]
async fn an_alert_posted_by_the_ai_this_week_is_not_repeated() {
    use bijsender::disk_alert::{alert_group_command, alert_if_over, Usage};
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    app.create_group(&alice, "Tech", &[]).await;
    alert_group_command(&app.db, Some("Tech")).await.unwrap();
    let over = Usage { home: 12_400_000_000, database: None, media: None };
    assert!(alert_if_over(&app.state, over).await.unwrap());
    sqlx::query("UPDATE messages SET author_id = '00000000-0000-4000-8000-000000000001', created_at = now() - interval '3 days' \
                 WHERE client_id LIKE 'disk-alert-%'")
        .execute(&app.db).await.unwrap();
    assert!(!alert_if_over(&app.state, over).await.unwrap());
}

/// `server alert-group`: shows the choice, refuses an unknown or ambiguous name, takes an id.
#[tokio::test]
async fn the_alert_group_command_finds_the_group_by_name() {
    use bijsender::disk_alert::{alert_group, alert_group_command};
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    assert!(alert_group_command(&app.db, None).await.unwrap().contains("aucun groupe choisi"));
    assert_eq!(alert_group_command(&app.db, Some("Tech")).await.unwrap_err().to_string(), "aucun groupe « Tech »");
    let direct = app.create_direct(&alice, bob.user_id).await;
    assert!(alert_group_command(&app.db, Some(&direct.to_string())).await.is_err(), "a direct conversation is not a group");

    let first = app.create_group(&alice, "Tech", &[]).await;
    let second = app.create_group(&bob, "tech", &[]).await;
    let ambiguous = alert_group_command(&app.db, Some("Tech")).await.unwrap_err().to_string();
    assert!(ambiguous.contains(&first.to_string()) && ambiguous.contains(&second.to_string()), "{ambiguous}");
    alert_group_command(&app.db, Some(&second.to_string())).await.unwrap();
    assert_eq!(alert_group(&app.db).await.unwrap(), Some(second));
    assert_eq!(alert_group_command(&app.db, None).await.unwrap(), format!("Alerte disque : groupe « tech » ({second})"));
}
