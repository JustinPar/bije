mod common;
use common::TestApp;

use bijsender::auth::routes::DeviceKind;
use bijsender::bijoux::CardHeader;
use bijsender::commands::remind::ReminderKind;
use bijsender::dto::{ConversationKind, MemberRole, MessageKind, UserKind, Visibility, VoiceStatus};

/// The values the CHECK on that column alone allows, read from the database once every migration has run.
async fn check_values(app: &TestApp, table: &str, column: &str) -> Vec<String> {
    let defs: Vec<String> = sqlx::query_scalar(
        "SELECT pg_get_constraintdef(c.oid) FROM pg_constraint c
         JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = ANY(c.conkey)
         WHERE c.contype = 'c' AND cardinality(c.conkey) = 1 AND c.conrelid = $1::regclass AND a.attname = $2",
    )
    .bind(table)
    .bind(column)
    .fetch_all(&app.db)
    .await
    .unwrap();
    assert_eq!(defs.len(), 1, "{table}.{column}: one CHECK expected, got {defs:?}");
    let mut values: Vec<String> = defs[0].split('\'').skip(1).step_by(2).map(str::to_string).collect();
    values.sort();
    values
}

fn texts(all: impl IntoIterator<Item = &'static str>) -> Vec<String> {
    let mut v: Vec<String> = all.into_iter().map(str::to_string).collect();
    v.sort();
    v
}

/// Every text enum lists exactly the values its column's CHECK allows: a value added to a migration but not to the
/// enum would be read as the enum's fallback (a video shown as text), one added to the enum only would never be stored.
#[tokio::test]
async fn every_text_enum_matches_its_check() {
    let app = TestApp::spawn().await;
    let cases: Vec<(&str, &str, Vec<String>)> = vec![
        ("messages", "kind", texts(MessageKind::ALL.iter().map(|k| k.as_str()))),
        ("users", "kind", texts(UserKind::ALL.iter().map(|k| k.as_str()))),
        ("conversations", "kind", texts(ConversationKind::ALL.iter().map(|k| k.as_str()))),
        ("conversations", "visibility", texts(Visibility::ALL.iter().map(|k| k.as_str()))),
        ("conversations", "new_member_role", texts(MemberRole::ALL.iter().map(|k| k.as_str()))),
        ("members", "role", texts(MemberRole::ALL.iter().map(|k| k.as_str()))),
        ("voice_transcripts", "status", texts(VoiceStatus::ALL.iter().map(|k| k.as_str()))),
        ("devices", "kind", texts(DeviceKind::ALL.iter().map(|k| k.as_str()))),
        ("reminders", "kind", texts(ReminderKind::ALL.iter().map(|k| k.as_str()))),
        ("bijoux", "visibility", texts(Visibility::ALL.iter().map(|k| k.as_str()))),
        ("bijou_cards", "header", texts(CardHeader::ALL.iter().map(|k| k.as_str()))),
    ];
    for (table, column, expected) in cases {
        assert_eq!(check_values(&app, table, column).await, expected, "{table}.{column}");
    }
}
