//! Bijoux (docs/superpowers/specs/2026-10-20-bijoux-design.md): events with their own group conversation.

pub mod cards;
pub mod detect;
pub mod discussion;
pub mod feed;
pub mod notify;
pub mod reminders;
pub mod routes;
pub mod rules;
pub mod store;
pub mod suggestions;
pub mod text;

use serde::{Deserialize, Serialize};
use time::OffsetDateTime;
use uuid::Uuid;

/// What a person answered to an invitation.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, utoipa::ToSchema)]
#[serde(rename_all = "snake_case")]
pub enum Status {
    Invited,
    Going,
    Maybe,
    Declined,
}

impl Status {
    pub fn as_str(&self) -> &'static str {
        match self {
            Status::Invited => "invited",
            Status::Going => "going",
            Status::Maybe => "maybe",
            Status::Declined => "declined",
        }
    }

    pub fn parse(s: &str) -> Option<Self> {
        match s {
            "invited" => Some(Status::Invited),
            "going" => Some(Status::Going),
            "maybe" => Some(Status::Maybe),
            "declined" => Some(Status::Declined),
            _ => None,
        }
    }
}

/// The banner picture: size of the stored image (`GET /media/{id}`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, utoipa::ToSchema)]
pub struct BannerDto {
    pub id: Uuid,
    pub width: i32,
    pub height: i32,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, utoipa::ToSchema)]
pub struct BijouCounts {
    pub going: i64,
    pub maybe: i64,
    pub invited: i64,
}

crate::text_enum! {
    /// « 💎 <name> a créé un Bijou » (made from this conversation) or « Bijou partagé par <name> ».
    pub enum CardHeader { Created = "created", Shared = "shared" } else Created
}

/// The card of a Bijou in a `bijou` message (`bijou` of MessageDto, `bijou.changed` events), built by the SQL
/// function `bijou_card`. Without `visible`, place, end and counts are null.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, utoipa::ToSchema)]
pub struct BijouCardDto {
    pub id: Uuid,
    pub title: String,
    #[serde(with = "time::serde::rfc3339")]
    pub starts_at: OffsetDateTime,
    #[serde(with = "time::serde::rfc3339::option")]
    #[schema(required = true)]
    pub ends_at: Option<OffsetDateTime>,
    #[schema(required = true)]
    pub location: Option<String>,
    #[schema(required = true)]
    pub banner: Option<BannerDto>,
    pub visibility: crate::dto::Visibility,
    pub cancelled: bool,
    #[schema(required = true)]
    pub counts: Option<BijouCounts>,
    pub going_preview: Vec<Uuid>,
    pub header: CardHeader,
    pub visible: bool,
    /// The reader's answer: absent from events, null for someone not invited to a public Bijou.
    #[serde(default, deserialize_with = "crate::dto::double_option", skip_serializing_if = "Option::is_none")]
    pub my_status: Option<Option<Status>>,
}

/// One answer to a Bijou, in the order people were added.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, utoipa::ToSchema)]
pub struct ResponseDto {
    pub user_id: Uuid,
    pub status: Status,
    #[schema(required = true)]
    pub invited_by: Option<Uuid>,
}

/// A Bijou as `GET /bijoux/{id}` and `GET /bijoux` show it to someone who sees it.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, utoipa::ToSchema)]
pub struct BijouDto {
    pub id: Uuid,
    /// Its discussion (a group conversation).
    pub conversation_id: Uuid,
    /// The conversation it was created from; null once that one is deleted.
    #[schema(required = true)]
    pub origin_conversation_id: Option<Uuid>,
    pub owner_id: Uuid,
    /// Human admins of the discussion, the owner first.
    pub organizer_ids: Vec<Uuid>,
    pub title: String,
    #[schema(required = true)]
    pub description: Option<String>,
    #[schema(required = true)]
    pub location: Option<String>,
    #[serde(with = "time::serde::rfc3339")]
    pub starts_at: OffsetDateTime,
    #[serde(with = "time::serde::rfc3339::option")]
    #[schema(required = true)]
    pub ends_at: Option<OffsetDateTime>,
    #[schema(required = true)]
    pub banner: Option<BannerDto>,
    pub visibility: crate::dto::Visibility,
    pub guests_can_invite: bool,
    #[serde(with = "time::serde::rfc3339::option")]
    #[schema(required = true)]
    pub cancelled_at: Option<OffsetDateTime>,
    pub counts: BijouCounts,
    pub responses: Vec<ResponseDto>,
    /// The reader's answer; null for someone not invited to a public Bijou.
    #[schema(required = true)]
    pub my_status: Option<Status>,
    #[serde(with = "time::serde::rfc3339")]
    pub created_at: OffsetDateTime,
    #[serde(with = "time::serde::rfc3339")]
    pub updated_at: OffsetDateTime,
}
