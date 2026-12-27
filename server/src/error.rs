use axum::{
    http::StatusCode,
    response::{IntoResponse, Response},
    Json,
};
use serde::Serialize;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, utoipa::ToSchema)]
#[serde(rename_all = "snake_case")]
pub enum ErrorCode {
    InvalidInvite,
    InvalidCredentials,
    NotMember,
    NotAdmin,
    NotAuthor,
    Forbidden,
    /// A blocked person, either way: writing or reacting in our direct conversation, adding the blocker to a group.
    Blocked,
    MediaInvalid,
    MediaTooLarge,
    AiUnavailable,
    AiTimeout,
    GifsUnavailable,
    WebPushUnavailable,
    SyncReset,
    RateLimited,
    InvalidAudio,
    AudioTooLong,
    /// A video upload over 5:05.
    VideoTooLong,
    NotEditable,
    /// A vote or a new answer on a poll that has ended.
    PollClosed,
    /// A Bijou's conversation is managed by the Bijou: its members and details change through it.
    BijouManaged,
    /// The Bijou is cancelled or over: no more answers or invitations.
    BijouClosed,
    Gone,
    NotFound,
    BadRequest,
    Internal,
}

impl ErrorCode {
    /// Every code, in the order of `contract/openapi.json` (`ErrorCode` there, checked by `openapi::check`).
    pub const ALL: [ErrorCode; 26] = {
        use ErrorCode::*;
        [
            InvalidInvite, InvalidCredentials, NotMember, NotAdmin, NotAuthor, Forbidden, Blocked, MediaInvalid, MediaTooLarge, AiUnavailable,
            AiTimeout, GifsUnavailable, WebPushUnavailable, SyncReset, RateLimited, InvalidAudio, AudioTooLong, VideoTooLong, NotEditable,
            PollClosed, BijouManaged, BijouClosed, Gone, NotFound, BadRequest, Internal,
        ]
    };
}

#[derive(Debug, thiserror::Error)]
#[error("{code:?}: {message}")]
pub struct AppError {
    pub code: ErrorCode,
    pub message: String,
}

pub type AppResult<T> = Result<T, AppError>;

impl AppError {
    pub fn new(code: ErrorCode, message: impl Into<String>) -> Self {
        Self { code, message: message.into() }
    }

    pub fn bad_request(message: impl Into<String>) -> Self {
        Self::new(ErrorCode::BadRequest, message)
    }

    pub fn not_found(message: impl Into<String>) -> Self {
        Self::new(ErrorCode::NotFound, message)
    }

    pub fn internal(err: impl std::fmt::Display) -> Self {
        tracing::error!(error = %err, "internal error");
        Self::new(ErrorCode::Internal, "internal error")
    }

    pub fn status(&self) -> StatusCode {
        use ErrorCode::*;
        match self.code {
            InvalidInvite | BadRequest | MediaInvalid | InvalidAudio | AudioTooLong | VideoTooLong | NotEditable | BijouManaged => StatusCode::BAD_REQUEST,
            Gone => StatusCode::GONE,
            InvalidCredentials => StatusCode::UNAUTHORIZED,
            NotMember | NotAdmin | NotAuthor | Forbidden | Blocked => StatusCode::FORBIDDEN,
            NotFound => StatusCode::NOT_FOUND,
            SyncReset | PollClosed | BijouClosed => StatusCode::CONFLICT,
            MediaTooLarge => StatusCode::PAYLOAD_TOO_LARGE,
            RateLimited => StatusCode::TOO_MANY_REQUESTS,
            AiUnavailable | GifsUnavailable | WebPushUnavailable => StatusCode::SERVICE_UNAVAILABLE,
            AiTimeout => StatusCode::GATEWAY_TIMEOUT,
            Internal => StatusCode::INTERNAL_SERVER_ERROR,
        }
    }
}

impl From<sqlx::Error> for AppError {
    fn from(err: sqlx::Error) -> Self {
        Self::internal(err)
    }
}

impl From<anyhow::Error> for AppError {
    fn from(err: anyhow::Error) -> Self {
        Self::internal(err)
    }
}

/// The body of every error of the API (the agents' OAuth and MCP routes follow their own standards).
#[derive(Serialize, utoipa::ToSchema)]
pub struct ErrorBody {
    pub error: ErrorDetail,
}

#[derive(Serialize, utoipa::ToSchema)]
pub struct ErrorDetail {
    pub code: ErrorCode,
    /// For logs, in English: branch on `code`, never show this.
    pub message: String,
}

impl IntoResponse for AppError {
    fn into_response(self) -> Response {
        let status = self.status();
        if status.is_client_error() {
            tracing::warn!(code = ?self.code, message = %self.message, "client error");
        }
        let body = ErrorBody { error: ErrorDetail { code: self.code, message: self.message } };
        (status, Json(body)).into_response()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn codes_serialize_snake_case() {
        assert_eq!(serde_json::to_string(&ErrorCode::InvalidInvite).unwrap(), "\"invalid_invite\"");
        assert_eq!(serde_json::to_string(&ErrorCode::AiUnavailable).unwrap(), "\"ai_unavailable\"");
        assert_eq!(serde_json::to_string(&ErrorCode::GifsUnavailable).unwrap(), "\"gifs_unavailable\"");
        assert_eq!(AppError::new(ErrorCode::GifsUnavailable, "").status(), StatusCode::SERVICE_UNAVAILABLE);
        assert_eq!(serde_json::to_string(&ErrorCode::WebPushUnavailable).unwrap(), "\"web_push_unavailable\"");
        assert_eq!(serde_json::to_string(&ErrorCode::AudioTooLong).unwrap(), "\"audio_too_long\"");
        assert_eq!(serde_json::to_string(&ErrorCode::VideoTooLong).unwrap(), "\"video_too_long\"");
        assert_eq!(AppError::new(ErrorCode::Gone, "").status(), StatusCode::GONE);
    }

    /// A new code does not compile here until it is placed: then in `ALL`, then in `contract/openapi.json`.
    #[test]
    fn all_lists_every_code_once() {
        fn position(code: ErrorCode) -> usize {
            use ErrorCode::*;
            match code {
                InvalidInvite => 0, InvalidCredentials => 1, NotMember => 2, NotAdmin => 3, NotAuthor => 4, Forbidden => 5,
                Blocked => 6, MediaInvalid => 7, MediaTooLarge => 8, AiUnavailable => 9, AiTimeout => 10, GifsUnavailable => 11,
                WebPushUnavailable => 12, SyncReset => 13, RateLimited => 14, InvalidAudio => 15, AudioTooLong => 16,
                VideoTooLong => 17, NotEditable => 18, PollClosed => 19, BijouManaged => 20, BijouClosed => 21, Gone => 22,
                NotFound => 23, BadRequest => 24, Internal => 25,
            }
        }
        for (i, code) in ErrorCode::ALL.into_iter().enumerate() {
            assert_eq!(position(code), i, "{code:?}");
        }
    }

    #[test]
    fn status_mapping() {
        assert_eq!(AppError::new(ErrorCode::NotMember, "").status(), StatusCode::FORBIDDEN);
        assert_eq!(AppError::new(ErrorCode::Blocked, "").status(), StatusCode::FORBIDDEN);
        assert_eq!(serde_json::to_string(&ErrorCode::Blocked).unwrap(), "\"blocked\"");
        assert_eq!(AppError::new(ErrorCode::SyncReset, "").status(), StatusCode::CONFLICT);
        assert_eq!(AppError::new(ErrorCode::MediaTooLarge, "").status(), StatusCode::PAYLOAD_TOO_LARGE);
        assert_eq!(AppError::new(ErrorCode::RateLimited, "").status(), StatusCode::TOO_MANY_REQUESTS);
    }
}
