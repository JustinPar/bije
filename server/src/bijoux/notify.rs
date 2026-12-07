//! Notifications about a Bijou (not messages: see `push::fanout::Notice`).

use time::OffsetDateTime;
use uuid::Uuid;

use super::{store::BijouRow, text};
use crate::{
    push::fanout::{spawn_notify_users, Notice},
    state::AppState,
};

/// « 💎 Tony t'invite » / « Les 30 ans de Rob · Samedi 24 oct. à 21 h », in the background after the commit.
pub fn invited(state: &AppState, inviter_name: &str, title: &str, starts_at: OffsetDateTime, bijou_id: Uuid, users: Vec<Uuid>) {
    if users.is_empty() {
        return;
    }
    let (title, body) = text::invitation_alert(inviter_name, title, starts_at);
    spawn_notify_users(state.clone(), users, Notice { title, body, bijou_id: Some(bijou_id), bijou_event: Some("invited"), conversation_id: None });
}

/// Time or place changed: « 💎 Bijou modifié » / « Les 30 ans de Rob · Nouvelle heure : … ». `new_location`: `None` unchanged,
/// `Some(None)` removed.
pub fn changed(state: &AppState, row: &BijouRow, new_start: Option<OffsetDateTime>, new_location: Option<Option<String>>, recipients: Vec<Uuid>) {
    if recipients.is_empty() {
        return;
    }
    let (title, body) = text::changed_alert(&row.title, new_start, new_location.as_ref().map(|l| l.as_deref()));
    spawn_notify_users(state.clone(), recipients, Notice { title, body, bijou_id: Some(row.id), bijou_event: Some("changed"), conversation_id: None });
}

/// « 💎 Bijou annulé » / « Les 30 ans de Rob · Samedi 24 oct. à 21 h ».
pub fn cancelled(state: &AppState, row: &BijouRow, recipients: Vec<Uuid>) {
    if recipients.is_empty() {
        return;
    }
    let (title, body) = text::cancelled_alert(&row.title, row.starts_at);
    spawn_notify_users(state.clone(), recipients, Notice { title, body, bijou_id: Some(row.id), bijou_event: Some("cancelled"), conversation_id: None });
}

/// « 💎 Retiré du Bijou » / « Les 30 ans de Rob · Tony t'a retiré », to someone an organizer uninvited.
pub fn uninvited(state: &AppState, row: &BijouRow, organizer_name: &str, user: Uuid) {
    let (title, body) = text::uninvited_alert(&row.title, organizer_name);
    spawn_notify_users(state.clone(), vec![user], Notice { title, body, bijou_id: Some(row.id), bijou_event: Some("uninvited"), conversation_id: None });
}
