mod common;

use bijsender::db;
use sqlx::{postgres::PgPoolOptions, Connection, PgConnection};
use uuid::Uuid;

/// A rollback runs the previous binary against a database a newer release already migrated: its
/// `migrate()` must accept applied migrations it does not know.
#[tokio::test]
async fn migrate_tolerates_migrations_applied_by_a_newer_release() {
    let (name, url) = common::create_fresh_database().await;
    let _drop = common::DropDatabase(name);
    let pool = PgPoolOptions::new().max_connections(2).connect(&url).await.unwrap();
    db::migrate(&pool).await.expect("first migrate");

    // What a newer release would leave behind: an applied migration this binary does not embed.
    sqlx::query(
        "INSERT INTO _sqlx_migrations (version, description, success, checksum, execution_time)
         VALUES (99990101000000, 'from a newer release', true, '\\x00'::bytea, 0)",
    )
    .execute(&pool)
    .await
    .unwrap();

    // Without ignore_missing sqlx refuses to start: the test really exercises the setting. On its
    // own connection, closed afterwards: the failed run returns early and keeps the advisory lock.
    let mut conn = PgConnection::connect(&url).await.unwrap();
    let strict = sqlx::migrate!("./migrations").run(&mut conn).await;
    assert!(strict.is_err(), "a strict migrator should reject the unknown migration");
    conn.close().await.unwrap();

    db::migrate(&pool).await.expect("migrate must tolerate a newer applied migration");
}

/// `0012_group_owner.sql` on groups as they were before it: every human becomes admin, each group gets an
/// owner (the earliest admin, else the earliest human), bots stay members, direct conversations are untouched.
#[tokio::test]
async fn group_owner_migration_backfills_roles_and_owners() {
    let (name, url) = common::create_fresh_database().await;
    let _drop = common::DropDatabase(name);
    let pool = PgPoolOptions::new().max_connections(2).connect(&url).await.unwrap();

    // The schema as release 0011 left it: the same files, so the real migrate() then only applies 0012.
    let before = tempfile::tempdir().unwrap();
    for entry in std::fs::read_dir("./migrations").unwrap() {
        let path = entry.unwrap().path();
        if path.file_name().unwrap().to_str().unwrap() < "0012" {
            std::fs::copy(&path, before.path().join(path.file_name().unwrap())).unwrap();
        }
    }
    sqlx::migrate::Migrator::new(before.path()).await.unwrap().run(&pool).await.unwrap();

    let [alice, bob, carol] = [Uuid::new_v4(), Uuid::new_v4(), Uuid::new_v4()];
    for (id, name) in [(alice, "Alice"), (bob, "Bob"), (carol, "Carol")] {
        sqlx::query("INSERT INTO users (id, display_name, kind) VALUES ($1, $2, 'human')").bind(id).bind(name).execute(&pool).await.unwrap();
    }
    let bot: Uuid = common::BOT_ID.parse().unwrap();
    let [created, handed_down, bots_only, direct] = [Uuid::new_v4(), Uuid::new_v4(), Uuid::new_v4(), Uuid::new_v4()];
    for (id, kind) in [(created, "group"), (handed_down, "group"), (bots_only, "group"), (direct, "direct")] {
        sqlx::query("INSERT INTO conversations (id, kind, title) VALUES ($1, $2, 'x')").bind(id).bind(kind).execute(&pool).await.unwrap();
    }
    // (conversation, user, role, minutes after the first join)
    let rows = [
        (created, alice, "admin", 0), (created, bob, "member", 1), (created, bot, "member", 2),
        // The creator left: Bob, promoted, joined after Carol and still wins as the admin.
        (handed_down, carol, "member", 0), (handed_down, bob, "admin", 1),
        (bots_only, bot, "member", 0),
        (direct, alice, "member", 0), (direct, bob, "member", 0),
    ];
    for (conv, user, role, minutes) in rows {
        sqlx::query("INSERT INTO members (conversation_id, user_id, role, joined_at) VALUES ($1, $2, $3, now() + make_interval(mins => $4))")
            .bind(conv).bind(user).bind(role).bind(minutes).execute(&pool).await.unwrap();
    }

    db::migrate(&pool).await.unwrap();

    let owner = |conv: Uuid| {
        let pool = pool.clone();
        async move {
            sqlx::query_as::<_, (Option<Uuid>, String)>("SELECT owner_user_id, new_member_role FROM conversations WHERE id = $1")
                .bind(conv).fetch_one(&pool).await.unwrap()
        }
    };
    assert_eq!(owner(created).await, (Some(alice), "admin".into()));
    assert_eq!(owner(handed_down).await, (Some(bob), "admin".into()));
    assert_eq!(owner(bots_only).await.0, None);
    assert_eq!(owner(direct).await.0, None);

    let roles: Vec<(Uuid, Uuid, String)> = sqlx::query_as("SELECT conversation_id, user_id, role FROM members ORDER BY conversation_id, user_id")
        .fetch_all(&pool).await.unwrap();
    for (conv, user, role) in roles {
        let expected = if user == bot || conv == direct { "member" } else { "admin" };
        assert_eq!(role, expected, "{conv} {user}");
    }
}

/// `0022_mcp_agents.sql` on the devices signed in before it: they become `app` devices and keep working.
#[tokio::test]
async fn agents_migration_keeps_existing_devices_as_apps() {
    let (name, url) = common::create_fresh_database().await;
    let _drop = common::DropDatabase(name);
    let pool = PgPoolOptions::new().max_connections(2).connect(&url).await.unwrap();
    let before = tempfile::tempdir().unwrap();
    for entry in std::fs::read_dir("./migrations").unwrap() {
        let path = entry.unwrap().path();
        if path.file_name().unwrap().to_str().unwrap() < "0022" {
            std::fs::copy(&path, before.path().join(path.file_name().unwrap())).unwrap();
        }
    }
    sqlx::migrate::Migrator::new(before.path()).await.unwrap().run(&pool).await.unwrap();
    let user = Uuid::new_v4();
    sqlx::query("INSERT INTO users (id, display_name, kind) VALUES ($1, 'Alice', 'human')").bind(user).execute(&pool).await.unwrap();
    sqlx::query("INSERT INTO devices (id, user_id, name, session_token_hash) VALUES ($1, $2, 'iPhone', 'h')")
        .bind(Uuid::new_v4()).bind(user).execute(&pool).await.unwrap();

    db::migrate(&pool).await.unwrap();

    let kind: String = sqlx::query_scalar("SELECT kind FROM devices WHERE session_token_hash = 'h'").fetch_one(&pool).await.unwrap();
    assert_eq!(kind, "app");
    // An agent row without its OAuth columns is refused.
    let bad = sqlx::query("INSERT INTO devices (id, user_id, session_token_hash, kind) VALUES ($1, $2, 'h2', 'agent')")
        .bind(Uuid::new_v4()).bind(user).execute(&pool).await;
    assert!(bad.is_err());
}

/// `0045_server_admin_appearance.sql` on an existing instance: its oldest human account still there becomes the
/// server's administrator; a deleted one, a bot, the younger ones do not.
#[tokio::test]
async fn server_admin_migration_picks_the_oldest_human_account_left() {
    let (name, url) = common::create_fresh_database().await;
    let _drop = common::DropDatabase(name);
    let pool = PgPoolOptions::new().max_connections(2).connect(&url).await.unwrap();
    let before = tempfile::tempdir().unwrap();
    for entry in std::fs::read_dir("./migrations").unwrap() {
        let path = entry.unwrap().path();
        if path.file_name().unwrap().to_str().unwrap() < "0045" {
            std::fs::copy(&path, before.path().join(path.file_name().unwrap())).unwrap();
        }
    }
    sqlx::migrate::Migrator::new(before.path()).await.unwrap().run(&pool).await.unwrap();

    let [gone, first, second] = [Uuid::new_v4(), Uuid::new_v4(), Uuid::new_v4()];
    // (id, name, days ago, deleted)
    for (id, name, days, deleted) in [(gone, "Ancien", 30, true), (first, "Alice", 20, false), (second, "Bob", 10, false)] {
        sqlx::query(
            "INSERT INTO users (id, display_name, kind, created_at, deleted_at)
             VALUES ($1, $2, 'human', now() - make_interval(days => $3), CASE WHEN $4 THEN now() END)",
        )
        .bind(id).bind(name).bind(days).bind(deleted).execute(&pool).await.unwrap();
    }

    db::migrate(&pool).await.unwrap();

    let admins: Vec<Uuid> = sqlx::query_scalar("SELECT id FROM users WHERE server_admin").fetch_all(&pool).await.unwrap();
    assert_eq!(admins, vec![first]);
    let rows: i64 = sqlx::query_scalar("SELECT count(*) FROM server_appearance").fetch_one(&pool).await.unwrap();
    assert_eq!(rows, 1, "one appearance row, every field to its default");
}
