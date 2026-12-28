use serde::{Deserialize, Serialize};
use time::OffsetDateTime;
use uuid::{uuid, Uuid};

crate::text_enum! {
    /// `human`: a person; `bot`: an AI persona (`ia`, `venAIr`…); `system`: `bije_app`, the account that signs the
    /// server's own messages. Recognise an AI by `kind`, never by its id.
    pub enum UserKind { Human = "human", Bot = "bot", System = "system" } else Human
}

crate::text_enum! {
    /// A conversation between two people (or with oneself), or a group.
    pub enum ConversationKind { Direct = "direct", Group = "group" } else Group
}

crate::text_enum! {
    /// A member's role in a group (always `member` for an AI).
    pub enum MemberRole { Admin = "admin", Member = "member" } else Member
}

crate::text_enum! {
    /// `public`: anyone can find and join it. A direct conversation is always `private`.
    pub enum Visibility { Private = "private", Public = "public" } else Private
}

crate::text_enum! {
    /// `system`: a line written by the server (« X a rejoint la conversation »), without reply nor reactions.
    pub enum MessageKind {
        Text = "text",
        Image = "image",
        System = "system",
        Voice = "voice",
        File = "file",
        Poll = "poll",
        Bijou = "bijou",
        Video = "video",
    } else Text
}

crate::text_enum! {
    /// Transcription of a voice message: under way, done, or given up.
    pub enum VoiceStatus { Pending = "pending", Done = "done", Failed = "failed" } else Failed
}

crate::text_enum! {
    /// Font of a person's bubbles.
    pub enum Font { Default = "default", Rounded = "rounded", Serif = "serif", Monospaced = "monospaced" } else Default
}

pub const BOT_USER_ID: Uuid = uuid!("00000000-0000-4000-8000-000000000001");
pub const BOT_HANDLE: &str = "ia";

#[derive(Debug, Clone, Serialize, Deserialize, sqlx::FromRow, PartialEq, utoipa::ToSchema)]
pub struct UserDto {
    pub id: Uuid,
    pub display_name: String,
    #[schema(required = true)]
    pub avatar_media_id: Option<Uuid>,
    pub kind: UserKind,
    /// Message style (`PATCH /users/me` `message_style`): all three set, or all three null.
    #[schema(required = true)]
    pub bubble_color: Option<String>,
    #[schema(required = true)]
    pub text_color: Option<String>,
    #[schema(required = true)]
    pub font: Option<Font>,
    /// The account was deleted (`DELETE /users/me`): kept for the authors of past messages, under
    /// the name « Compte supprimé », never offered in a picker.
    #[serde(default)]
    #[schema(required = true)]
    pub deleted: bool,
}

/// Me, as only I see myself: my `UserDto` and what the others never see of me.
#[derive(Debug, Clone, Serialize, Deserialize, sqlx::FromRow, PartialEq, utoipa::ToSchema)]
pub struct MeDto {
    #[serde(flatten)]
    #[sqlx(flatten)]
    pub user: UserDto,
    /// I am the server's administrator: I choose its name, colour and icon (« Mon serveur », `PATCH /server/info`).
    /// The first account of a server is; `server admin <name> on|off` changes it. A server older than 2026-12-27
    /// omits it (read as false).
    #[serde(default)]
    pub server_admin: bool,
}

/// `MeDto`'s columns, for `SELECT … FROM users`.
pub const ME_COLUMNS: &str = "id, display_name, avatar_media_id, kind, bubble_color, text_color, font, deleted_at IS NOT NULL AS deleted, server_admin";

#[derive(Debug, Clone, Serialize, Deserialize, sqlx::FromRow, PartialEq, utoipa::ToSchema)]
pub struct ConversationDto {
    pub id: Uuid,
    pub kind: ConversationKind,
    #[schema(required = true)]
    pub title: Option<String>,
    #[schema(required = true)]
    pub avatar_media_id: Option<Uuid>,
    /// The group's emoji, drawn instead of a photo (`PATCH /conversations/:id` `avatar_emoji`); None without one,
    /// always None in a direct conversation. The server never sets both.
    #[schema(required = true)]
    pub avatar_emoji: Option<String>,
    pub last_seq: i64,
    #[serde(with = "time::serde::rfc3339")]
    pub created_at: OffsetDateTime,
    /// Quick reactions a group admin chose for everyone in the group (`PATCH /conversations/:id`
    /// `quick_reactions`), null for the members' own lists.
    #[schema(required = true)]
    pub quick_reactions: Option<Vec<String>>,
    /// The group's current king (most reactions received since the group began), None without one.
    #[schema(required = true)]
    pub king_user_id: Option<Uuid>,
    /// What the group is about, set by an admin; None when empty.
    #[schema(required = true)]
    pub description: Option<String>,
    /// Instructions @ia follows in this group, set by an admin; None when empty.
    #[schema(required = true)]
    pub ai_instructions: Option<String>,
    /// The group's owner (an admin no one can remove); None in a direct conversation or a group without humans.
    #[schema(required = true)]
    pub owner_user_id: Option<Uuid>,
    /// Role given to the humans added to the group from now on (`admin` or `member`); None in a direct conversation.
    #[schema(required = true)]
    pub new_member_role: Option<MemberRole>,
    /// `private` or `public` (groups only: a direct conversation is always `private`). Anyone can see and
    /// join a public group (`GET /conversations/public`, `POST /conversations/{id}/join`).
    pub visibility: Visibility,
    /// The group's AI memory is on (`PATCH /conversations/{id}` `ai_memory_enabled`, admins); always false in a
    /// direct conversation.
    pub ai_memory_enabled: bool,
    /// External AI agents (MCP) cannot see this conversation: the group's flag (admins), or in a direct
    /// conversation the refusal of either member (`MemberDto::agents_blocked`).
    pub agents_blocked: bool,
    /// The outside AI service an admin let read this group (`ai_service.id` of `GET /server/info`). It counts only
    /// while it is the server's current one. `null`: none; always in a direct conversation.
    #[schema(required = true)]
    pub ai_cloud_provider: Option<String>,
    /// The Bijou this conversation is the discussion of; None for any other conversation.
    #[schema(required = true)]
    pub bijou_id: Option<Uuid>,
}

/// A public group as `GET /conversations/public` lists it, for someone who may not be a member yet:
/// no messages, no member list.
#[derive(Debug, Clone, Serialize, Deserialize, sqlx::FromRow, PartialEq, utoipa::ToSchema)]
pub struct PublicConversationDto {
    pub id: Uuid,
    #[schema(required = true)]
    pub title: Option<String>,
    #[schema(required = true)]
    pub avatar_media_id: Option<Uuid>,
    #[schema(required = true)]
    pub avatar_emoji: Option<String>,
    #[schema(required = true)]
    pub description: Option<String>,
    /// Human members (the AI personas are not counted).
    pub member_count: i64,
    pub is_member: bool,
    /// Not a member, and the group became public after my last visit to the list (`PUT /conversations/public/seen`),
    /// or I never came.
    #[serde(default)]
    #[schema(required = true)]
    pub is_new: bool,
    /// The last message that is neither a `system` line nor deleted; None without one.
    #[serde(default, with = "time::serde::rfc3339::option")]
    #[schema(required = true)]
    pub last_message_at: Option<OffsetDateTime>,
    /// Over the last 8 weeks, brought to 30 days (`public_groups::messages_per_month`).
    #[serde(default)]
    #[sqlx(default)]
    #[schema(required = true)]
    pub messages_per_month: i64,
    /// Messages of each of the last 8 weeks, oldest first; the last week ends now.
    #[serde(default)]
    #[sqlx(default)]
    #[schema(required = true)]
    pub activity: Vec<i64>,
}

#[derive(Debug, Clone, Serialize, Deserialize, sqlx::FromRow, PartialEq, utoipa::ToSchema)]
pub struct MemberDto {
    pub conversation_id: Uuid,
    pub user_id: Uuid,
    pub role: MemberRole,
    #[serde(with = "time::serde::rfc3339")]
    pub joined_at: OffsetDateTime,
    pub last_read_seq: i64,
    #[serde(with = "time::serde::rfc3339::option")]
    #[schema(required = true)]
    pub muted_until: Option<OffsetDateTime>,
    /// « Marquer comme non lu »: shown as unread even with nothing to read; cleared by `PUT …/read`.
    pub marked_unread: bool,
    /// This member refuses external AI agents in this direct conversation (`PATCH /conversations/{id}`
    /// `agents_blocked`); always false in a group, whose flag is on the conversation.
    pub agents_blocked: bool,
    /// The member's nickname in this group (`PUT /conversations/{id}/nickname`, #261); null in a direct conversation.
    #[schema(required = true)]
    pub nickname: Option<String>,
    /// The member's title in this group, shown beside the name; null in a direct conversation.
    #[schema(required = true)]
    pub title: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, sqlx::FromRow, PartialEq, utoipa::ToSchema)]
pub struct MessageDto {
    pub id: Uuid,
    pub conversation_id: Uuid,
    pub seq: i64,
    pub author_id: Uuid,
    pub kind: MessageKind,
    pub body: String,
    #[schema(required = true)]
    pub media_id: Option<Uuid>,
    #[schema(required = true)]
    pub reply_to_id: Option<Uuid>,
    #[schema(required = true)]
    pub client_id: Option<String>,
    #[serde(with = "time::serde::rfc3339")]
    pub created_at: OffsetDateTime,
    #[serde(with = "time::serde::rfc3339::option")]
    #[schema(required = true)]
    pub edited_at: Option<OffsetDateTime>,
    #[serde(with = "time::serde::rfc3339::option")]
    #[schema(required = true)]
    pub deleted_at: Option<OffsetDateTime>,
    /// Set for `voice` messages only (null otherwise, and once deleted).
    #[schema(required = true, value_type = Option<VoiceDto>)]
    pub voice: Option<sqlx::types::Json<VoiceDto>>,
    /// The card of the message's first link, once fetched (`message.updated`); None without one.
    #[serde(default)]
    #[schema(required = true, value_type = Option<LinkPreviewDto>)]
    pub link_preview: Option<sqlx::types::Json<LinkPreviewDto>>,
    /// Set for `file` messages only (null otherwise, and once deleted).
    #[serde(default)]
    #[schema(required = true, value_type = Option<FileDto>)]
    pub file: Option<sqlx::types::Json<FileDto>>,
    /// Set for `image` messages only (null otherwise, and once deleted).
    #[serde(default)]
    #[schema(required = true, value_type = Option<ImageDto>)]
    pub image: Option<sqlx::types::Json<ImageDto>>,
    /// Set for `video` messages only (null otherwise, and once deleted).
    #[serde(default)]
    #[sqlx(default)]
    #[schema(required = true, value_type = Option<VideoDto>)]
    pub video: Option<sqlx::types::Json<VideoDto>>,
    /// Sent by the author's AI agent (MCP): the apps show « via l'IA de <author> » under the bubble.
    #[serde(default)]
    #[sqlx(default)]
    #[schema(required = true)]
    pub via_agent: bool,
    /// Set for `poll` messages only (null otherwise, and once deleted).
    #[serde(default)]
    #[sqlx(default)]
    #[schema(required = true, value_type = Option<crate::polls::PollDto>)]
    pub poll: Option<sqlx::types::Json<crate::polls::PollDto>>,
    /// Set for `bijou` messages only (null otherwise).
    #[serde(default)]
    #[sqlx(default)]
    #[schema(required = true, value_type = Option<crate::bijoux::BijouCardDto>)]
    pub bijou: Option<sqlx::types::Json<crate::bijoux::BijouCardDto>>,
    /// When the message's pending `/remind` brings it back (#267); null without one, once posted, or deleted.
    #[serde(default, with = "time::serde::rfc3339::option")]
    #[sqlx(default)]
    #[schema(required = true)]
    pub remind_at: Option<OffsetDateTime>,
    /// `/traduire` (`2026-11-04-translate-command-design.md`): the mark shown under the bubble, and the original of the
    /// author's own translated message; null otherwise, once edited or deleted.
    #[serde(default)]
    #[sqlx(default)]
    #[schema(required = true, value_type = Option<crate::commands::translate::TranslationDto>)]
    pub translation: Option<sqlx::types::Json<crate::commands::translate::TranslationDto>>,
}

/// The picture of an `image` message (#13), built by the SQL function `message_image`.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, utoipa::ToSchema)]
pub struct ImageDto {
    /// `image/jpeg` for a photo, `image/gif` or `image/webp` for an animation kept as sent.
    pub mime: String,
    /// Size of the stored file (`GET /media/{id}`).
    pub width: i32,
    pub height: i32,
    /// Plays in a loop; false for a photo.
    pub animated: bool,
}

/// The video of a `video` message, built by the SQL function `message_video`.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, utoipa::ToSchema)]
pub struct VideoDto {
    pub duration_ms: i64,
    /// Display size (rotation applied), 0 when unknown.
    pub width: i32,
    pub height: i32,
    /// Bytes of the stored file (`GET /media/{id}`).
    pub size: i64,
    /// Always `video/mp4`.
    pub mime: String,
    /// The app sent a poster, served by `GET /media/{id}/thumb`.
    pub poster: bool,
}

/// The file of a `file` message, built by the SQL function `message_file`.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, utoipa::ToSchema)]
pub struct FileDto {
    /// The cleaned name the sender gave (`POST /media` purpose=file).
    pub name: String,
    /// Bytes.
    pub size: i64,
    /// What the sender declared (`type/subtype`), `application/octet-stream` when unknown.
    pub mime: String,
}

/// The voice part of a `voice` message (#14), built by the SQL function `message_voice`.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, utoipa::ToSchema)]
pub struct VoiceDto {
    pub duration_ms: i64,
    pub status: VoiceStatus,
    /// Empty when no speech was detected; null until `done`.
    #[schema(required = true)]
    pub transcript: Option<String>,
    /// Only for recordings over a minute, when the AI made one.
    #[schema(required = true)]
    pub summary: Option<String>,
    /// The file was deleted (`VOICE_AUDIO_RETENTION_DAYS`): `GET /media/{id}` answers 410.
    pub audio_expired: bool,
}

/// A link preview card. Only previews with a title reach the clients; `image_*` are null without an image.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, utoipa::ToSchema)]
pub struct LinkPreviewDto {
    pub url: String,
    #[schema(required = true)]
    pub site_name: Option<String>,
    #[schema(required = true)]
    pub title: Option<String>,
    #[schema(required = true)]
    pub description: Option<String>,
    #[schema(required = true)]
    pub image_media_id: Option<Uuid>,
    /// Size of the stored `full` image.
    #[schema(required = true)]
    pub image_width: Option<i32>,
    #[schema(required = true)]
    pub image_height: Option<i32>,
}

#[derive(Debug, Clone, Serialize, Deserialize, sqlx::FromRow, PartialEq, utoipa::ToSchema)]
pub struct ReactionDto {
    pub message_id: Uuid,
    pub user_id: Uuid,
    pub emoji: String,
    #[serde(with = "time::serde::rfc3339")]
    pub created_at: OffsetDateTime,
}

pub const USER_COLUMNS: &str = "id, display_name, avatar_media_id, kind, bubble_color, text_color, font, deleted_at IS NOT NULL AS deleted";
pub const CONVERSATION_COLUMNS: &str = "id, kind, title, avatar_media_id, avatar_emoji, last_seq, created_at, quick_reactions, king_user_id, description, \
     ai_instructions, owner_user_id, CASE WHEN kind = 'group' THEN new_member_role END AS new_member_role, visibility, ai_memory_enabled, \
     (agents_blocked OR EXISTS (SELECT 1 FROM members x WHERE x.conversation_id = conversations.id AND x.agents_blocked)) \
       AS agents_blocked, ai_cloud_provider, conversation_bijou(id) AS bijou_id";
pub const MEMBER_COLUMNS: &str = "conversation_id, user_id, role, joined_at, last_read_seq, muted_until, marked_unread, agents_blocked, nickname, title";
/// Also valid in `RETURNING` and over a `SELECT *` subquery: `link_preview` reads the row's `link_preview_id`.
pub const MESSAGE_COLUMNS: &str =
    "id, conversation_id, seq, author_id, kind, body, media_id, reply_to_id, client_id, created_at, \
     edited_at, deleted_at, message_voice(kind, media_id, id) AS voice, \
     (SELECT json_build_object('url', lp.url, 'site_name', lp.site_name, 'title', lp.title, \
             'description', lp.description, 'image_media_id', lp.image_media_id, \
             'image_width', md.width, 'image_height', md.height) \
        FROM link_previews lp LEFT JOIN media md ON md.id = lp.image_media_id \
       WHERE lp.id = link_preview_id AND lp.status = 'ok') AS link_preview, \
     message_file(kind, media_id) AS file, message_image(kind, media_id) AS image, \
     message_video(kind, media_id) AS video, via_agent, \
     message_poll(kind, id) AS poll, message_bijou(kind, id) AS bijou, \
     message_remind_at(id, deleted_at) AS remind_at, translation";
pub const REACTION_COLUMNS: &str = "message_id, user_id, emoji, created_at";

/// For `#[serde(default, deserialize_with = "double_option")]` PATCH fields:
/// distinguishes "field absent" (`None`) from "field: null" (`Some(None)`).
pub fn double_option<'de, D, T>(de: D) -> Result<Option<Option<T>>, D::Error>
where
    D: serde::Deserializer<'de>,
    T: Deserialize<'de>,
{
    Option::<T>::deserialize(de).map(Some)
}
