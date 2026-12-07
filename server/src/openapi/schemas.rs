//! Schemas of bodies the handlers do not type: files, the multipart upload, the agents' OAuth and MCP routes (raw bytes
//! read by their own parsers, answers written by hand to follow their RFCs). They only describe; the routes they
//! document are exercised by the tests of `tests/oauth_test.rs`, `tests/mcp_test.rs` and `tests/media_test.rs`.

#![allow(dead_code)]

use serde::Serialize;
use utoipa::ToSchema;

/// A file's bytes.
#[derive(Serialize, ToSchema)]
#[schema(value_type = String, format = Binary)]
pub struct Binary(Vec<u8>);

crate::text_enum! {
    /// What an upload is for: `message` (a photo or an animation for an `image` message), `avatar` (profile or
    /// group photo, a still image, square 200×200 thumbnail), `banner` (a Bijou's banner), `voice` (AAC in MP4, up to
    /// 5 MiB and 5:05), `file` (any file, 1 byte to 25 MB, kept as is), `video` (MP4 or MOV, H.264 or HEVC, up to 100 MB and
    /// 5:05, kept as is), `gif` (no file: the server fetches `gif_id`).
    pub enum MediaPurpose {
        Message = "message",
        Avatar = "avatar",
        Banner = "banner",
        Voice = "voice",
        File = "file",
        Video = "video",
        Gif = "gif",
    } else File
}

/// `multipart/form-data`.
#[derive(Serialize, ToSchema)]
pub struct MediaUpload {
    /// The file (none for `purpose=gif`). Photos: JPEG, PNG, GIF or WebP, never HEIC; the server reads the bytes,
    /// not the part's type.
    #[schema(value_type = Option<String>, format = Binary)]
    pub file: Option<Vec<u8>>,
    /// `message` when absent.
    pub purpose: Option<MediaPurpose>,
    /// `purpose=file`: the name to keep (else the file part's `filename`).
    pub file_name: Option<String>,
    /// `purpose=gif`: an `id` from `GET /gifs/trending` or `GET /gifs/search`.
    pub gif_id: Option<String>,
    /// `purpose=video`: the first frame, made by the app (an image, 20 MiB at most), served by `GET /media/{id}/thumb`.
    #[schema(value_type = Option<String>, format = Binary)]
    pub poster: Option<Vec<u8>>,
}

/// A JSON-RPC 2.0 message of the Model Context Protocol (request, notification or answer).
#[derive(Serialize, ToSchema)]
#[schema(value_type = Object)]
pub struct JsonRpcMessage(serde_json::Value);

/// RFC 7591 registration request.
#[derive(Serialize, ToSchema)]
pub struct ClientRegistrationRequest {
    /// 1 to 10: `https`, `http` on `localhost` only, or a native app's own scheme (`cursor://…`).
    pub redirect_uris: Vec<String>,
    pub client_name: Option<String>,
}

/// A registered public client (no secret).
#[derive(Serialize, ToSchema)]
pub struct ClientRegistration {
    /// `bije_cl_` and 32 hex characters.
    pub client_id: String,
    /// Seconds since 1970.
    pub client_id_issued_at: i64,
    #[schema(required = true)]
    pub client_name: Option<String>,
    pub redirect_uris: Vec<String>,
    pub grant_types: Vec<String>,
    pub response_types: Vec<String>,
    /// Always `none`.
    pub token_endpoint_auth_method: String,
}

/// `application/x-www-form-urlencoded`.
#[derive(Serialize, ToSchema)]
pub struct TokenForm {
    /// `authorization_code` or `refresh_token`.
    pub grant_type: String,
    /// Or HTTP Basic (any secret is ignored).
    pub client_id: Option<String>,
    /// `authorization_code`: the code (`bije_ac_…`), the same `redirect_uri` as the authorization, and the PKCE verifier.
    pub code: Option<String>,
    pub redirect_uri: Option<String>,
    pub code_verifier: Option<String>,
    /// `refresh_token`: the refresh token; it stops working once used.
    pub refresh_token: Option<String>,
    /// `refresh_token`: may narrow the scopes, never widen them.
    pub scope: Option<String>,
}

/// An agent's tokens.
#[derive(Serialize, ToSchema)]
pub struct TokenResponse {
    /// `bije_at_` and 64 hex characters, for `POST /mcp` only, valid for an hour.
    pub access_token: String,
    /// Always `Bearer`.
    pub token_type: String,
    pub expires_in: i64,
    /// `bije_rt_` and 64 hex characters, valid 90 days after its last use.
    pub refresh_token: String,
    /// `bije.read` or `bije.read bije.write`.
    pub scope: String,
}

/// An OAuth error (RFC 6749, RFC 7591).
#[derive(Serialize, ToSchema)]
pub struct OAuthError {
    pub error: String,
    pub error_description: String,
}
