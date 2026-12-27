//! The events of `GET /sync`, as the API description shows them. The server writes each payload with `json!` where it
//! calls `events::emit`, so these types only describe it: `contract/fixtures/sync_events.json`, one event of each type
//! taken from a real server by `tests/contract_test.rs`, is checked against them (`check.rs`).

#![allow(dead_code)]

use serde::Serialize;
use time::OffsetDateTime;
use utoipa::ToSchema;
use uuid::Uuid;

use crate::dto::{ConversationDto, MemberDto, MessageDto, ReactionDto, UserDto};

/// An event of `/sync`. Apply them in `id` order; ignore a `type` you do not know.
#[derive(Serialize, ToSchema)]
#[serde(tag = "type")]
pub enum Event {
    /// A new message. Upsert it: the app that sent it already holds it (same `id` or `client_id`).
    #[serde(rename = "message.new")]
    MessageNew { id: i64, conversation_id: Uuid, payload: MessagePayload, created_at: OffsetDateTime },
    /// A message edited or deleted, its link card or voice transcript ready, its poll or Bijou card changed.
    #[serde(rename = "message.updated")]
    MessageUpdated { id: i64, conversation_id: Uuid, payload: MessagePayload, created_at: OffsetDateTime },
    /// A reaction added.
    #[serde(rename = "reaction.set")]
    ReactionSet { id: i64, conversation_id: Uuid, payload: ReactionPayload, created_at: OffsetDateTime },
    /// A reaction taken back.
    #[serde(rename = "reaction.unset")]
    ReactionUnset { id: i64, conversation_id: Uuid, payload: ReactionPayload, created_at: OffsetDateTime },
    /// A member's read position (every member sees everyone's).
    #[serde(rename = "read.updated")]
    ReadUpdated { id: i64, conversation_id: Uuid, payload: ReadPayload, created_at: OffsetDateTime },
    /// A conversation created or changed. After a member was added, it comes whole (members, last 50 messages, their
    /// reactions).
    #[serde(rename = "conversation.updated")]
    ConversationUpdated { id: i64, conversation_id: Uuid, payload: ConversationPayload, created_at: OffsetDateTime },
    /// A member added.
    #[serde(rename = "member.added")]
    MemberAdded { id: i64, conversation_id: Uuid, payload: MemberAddedPayload, created_at: OffsetDateTime },
    /// A member left or was removed. When it is me, forget the conversation.
    #[serde(rename = "member.removed")]
    MemberRemoved { id: i64, conversation_id: Uuid, payload: MemberRemovedPayload, created_at: OffsetDateTime },
    /// A member's mute, « unread » mark, role, nickname or title.
    #[serde(rename = "member.updated")]
    MemberUpdated { id: i64, conversation_id: Uuid, payload: MemberUpdatedPayload, created_at: OffsetDateTime },
    /// The group's AI memory changed: reload `GET /conversations/{id}/ai/memory` if it is shown.
    #[serde(rename = "ai_memory.changed")]
    AiMemoryChanged { id: i64, conversation_id: Uuid, payload: ConversationRef, created_at: OffsetDateTime },
    /// A user's name, photo or style changed, or the account was deleted.
    #[serde(rename = "user.updated")]
    UserUpdated {
        id: i64,
        /// Always null: the event concerns everyone.
        #[schema(required = true)]
        conversation_id: Option<Uuid>,
        payload: UserPayload,
        created_at: OffsetDateTime,
    },
    /// One of my emoji lists changed: reload `GET /quick-reactions`. Mine only.
    #[serde(rename = "quick_reactions.changed")]
    QuickReactionsChanged {
        id: i64,
        /// Always null.
        #[schema(required = true)]
        conversation_id: Option<Uuid>,
        payload: Empty,
        created_at: OffsetDateTime,
    },
    /// My settings changed: reload `GET /settings`. Mine only.
    #[serde(rename = "settings.changed")]
    SettingsChanged {
        id: i64,
        /// Always null.
        #[schema(required = true)]
        conversation_id: Option<Uuid>,
        payload: Empty,
        created_at: OffsetDateTime,
    },
    /// My answers to a poll, for my other devices. Mine only.
    #[serde(rename = "poll.voted")]
    PollVoted {
        id: i64,
        /// Always null.
        #[schema(required = true)]
        conversation_id: Option<Uuid>,
        payload: PollVotedPayload,
        created_at: OffsetDateTime,
    },
    /// A Bijou changed: reload `GET /bijoux/{id}` (404: it is hidden from me now).
    #[serde(rename = "bijou.changed")]
    BijouChanged {
        id: i64,
        /// Always null.
        #[schema(required = true)]
        conversation_id: Option<Uuid>,
        payload: BijouRef,
        created_at: OffsetDateTime,
    },
    /// My Bijou suggestions changed: reload `GET /bijoux/suggestions`. Mine only.
    #[serde(rename = "bijou_suggestion.changed")]
    BijouSuggestionChanged {
        id: i64,
        /// Always null.
        #[schema(required = true)]
        conversation_id: Option<Uuid>,
        payload: ConversationRef,
        created_at: OffsetDateTime,
    },
    /// The list of public groups changed: reload `GET /conversations/public`.
    #[serde(rename = "public_groups.changed")]
    PublicGroupsChanged {
        id: i64,
        /// Always null.
        #[schema(required = true)]
        conversation_id: Option<Uuid>,
        payload: Empty,
        created_at: OffsetDateTime,
    },
    /// The server's name, short name, colour or icon changed: reload `GET /server/info`. To everyone.
    #[serde(rename = "server.updated")]
    ServerUpdated {
        id: i64,
        /// Always null.
        #[schema(required = true)]
        conversation_id: Option<Uuid>,
        payload: Empty,
        created_at: OffsetDateTime,
    },
}

#[derive(Serialize, ToSchema)]
pub struct MessagePayload {
    pub message: MessageDto,
}

#[derive(Serialize, ToSchema)]
pub struct ReactionPayload {
    pub conversation_id: Uuid,
    pub message_id: Uuid,
    pub user_id: Uuid,
    pub emoji: String,
}

#[derive(Serialize, ToSchema)]
pub struct ReadPayload {
    pub conversation_id: Uuid,
    pub user_id: Uuid,
    pub seq: i64,
}

#[derive(Serialize, ToSchema)]
pub struct ConversationPayload {
    pub conversation: ConversationDto,
    /// After a member was added only, like the three fields below.
    pub members: Option<Vec<MemberDto>>,
    pub messages: Option<Vec<MessageDto>>,
    pub reactions: Option<Vec<ReactionDto>>,
}

#[derive(Serialize, ToSchema)]
pub struct MemberAddedPayload {
    pub conversation_id: Uuid,
    pub member: MemberDto,
    pub user: UserDto,
}

#[derive(Serialize, ToSchema)]
pub struct MemberRemovedPayload {
    pub conversation_id: Uuid,
    pub user_id: Uuid,
}

#[derive(Serialize, ToSchema)]
pub struct MemberUpdatedPayload {
    pub conversation_id: Uuid,
    pub member: MemberDto,
}

#[derive(Serialize, ToSchema)]
pub struct UserPayload {
    pub user: UserDto,
}

#[derive(Serialize, ToSchema)]
pub struct PollVotedPayload {
    pub message_id: Uuid,
    pub option_ids: Vec<Uuid>,
}

#[derive(Serialize, ToSchema)]
pub struct ConversationRef {
    pub conversation_id: Uuid,
}

#[derive(Serialize, ToSchema)]
pub struct BijouRef {
    pub bijou_id: Uuid,
}

/// Always `{}`: reload the resource.
#[derive(Serialize, ToSchema)]
pub struct Empty {}
