use axum::{
    extract::{Multipart, Path, State},
    http::{header, HeaderMap, HeaderValue, StatusCode},
    response::{IntoResponse, Response},
    Json,
};
use serde::Serialize;
use uuid::Uuid;

use crate::{
    auth::extractor::AuthUser,
    error::{AppError, AppResult, ErrorCode},
    media::{
        audio::{probe_m4a, AudioError, AUDIO_MIME, MAX_VOICE_BYTES},
        file::{clean_mime, clean_name, content_disposition, MAX_FILE_BYTES},
        file_key, image_keys,
        process::{process_image, process_message_image, Animated, AnimatedLimits, MessageImage, ProcessError, Processed, Purpose},
        storage_keys,
        video::{probe_video, VideoError, MAX_VIDEO_BYTES, VIDEO_MIME},
        video_keys, voice_key, TempFile,
    },
    state::AppState,
};

/// Photos and avatars, before they are reduced.
pub const MAX_UPLOAD_BYTES: usize = 20 * 1024 * 1024;
/// Body limit for the route: the largest upload (a video and its poster) plus room for the multipart framing, so an
/// oversized upload hits our own check and gets the JSON `media_too_large`.
pub const ROUTE_BODY_LIMIT: usize = MAX_VIDEO_BYTES + MAX_UPLOAD_BYTES + 1024 * 1024;

#[derive(Serialize, utoipa::ToSchema)]
pub struct UploadResp {
    pub id: Uuid,
    pub width: u32,
    pub height: u32,
    pub size: i64,
    pub mime: String,
    /// Voice recordings and videos only, null for images and files.
    #[schema(required = true)]
    pub duration_ms: Option<u64>,
    /// Files only (`purpose=file`): the cleaned name, null otherwise.
    #[schema(required = true)]
    pub file_name: Option<String>,
}

fn multipart_error(err: axum::extract::multipart::MultipartError) -> AppError {
    if err.status() == StatusCode::PAYLOAD_TOO_LARGE {
        UploadKind::Video.too_large()
    } else {
        AppError::bad_request(format!("invalid multipart body: {err}"))
    }
}

/// What `purpose` asks for: an image (message photo or avatar), a voice recording, a file, a video, or a GIF found
/// through `/gifs` (a `gif_id` text part, no `file` part).
#[derive(Clone, Copy, PartialEq)]
enum UploadKind {
    Image(Purpose),
    Voice,
    File,
    Video,
    Gif,
}

impl UploadKind {
    fn max_bytes(self) -> usize {
        match self {
            UploadKind::Image(_) | UploadKind::Gif => MAX_UPLOAD_BYTES,
            UploadKind::Voice => MAX_VOICE_BYTES,
            UploadKind::File => MAX_FILE_BYTES,
            UploadKind::Video => MAX_VIDEO_BYTES,
        }
    }

    fn too_large(self) -> AppError {
        let message = match self {
            UploadKind::Image(_) | UploadKind::Gif => "file exceeds 20 MiB",
            UploadKind::Voice => "voice recording exceeds 5 MiB",
            UploadKind::File => "file exceeds 25 MB",
            UploadKind::Video => "video exceeds 100 MB",
        };
        AppError::new(ErrorCode::MediaTooLarge, message)
    }
}

fn parse_kind(text: &str) -> AppResult<UploadKind> {
    match text.trim() {
        "voice" => Ok(UploadKind::Voice),
        "file" => Ok(UploadKind::File),
        "video" => Ok(UploadKind::Video),
        "gif" => Ok(UploadKind::Gif),
        other => Purpose::parse(other)
            .map(UploadKind::Image)
            .ok_or_else(|| AppError::bad_request("purpose must be message, avatar, banner, voice, file, video or gif")),
    }
}

/// The `file` part, written to a temporary file as it arrives, and the name and type the sender gave in its headers.
struct FilePart {
    temp: TempFile,
    len: usize,
    file_name: Option<String>,
    content_type: Option<String>,
}

impl FilePart {
    /// The whole upload in memory: every kind but a video (25 MB at most, checked before).
    async fn bytes(&self) -> AppResult<Vec<u8>> {
        tokio::fs::read(&self.temp.0).await.map_err(AppError::internal)
    }
}

/// Writes a multipart field to a new temporary file, refusing it past `limit`.
async fn stream_to_temp(
    state: &AppState,
    field: &mut axum::extract::multipart::Field<'_>,
    limit: UploadKind,
) -> AppResult<(TempFile, usize)> {
    use tokio::io::AsyncWriteExt;
    let temp = TempFile(state.media.temp_path().await.map_err(AppError::internal)?);
    let mut out = tokio::fs::File::create(&temp.0).await.map_err(AppError::internal)?;
    let mut len = 0usize;
    while let Some(chunk) = field.chunk().await.map_err(multipart_error)? {
        if len + chunk.len() > limit.max_bytes() {
            return Err(limit.too_large());
        }
        out.write_all(&chunk).await.map_err(AppError::internal)?;
        len += chunk.len();
    }
    out.flush().await.map_err(AppError::internal)?;
    Ok((temp, len))
}

/// Reads a small multipart field (a video's poster) in memory, refusing it past `MAX_UPLOAD_BYTES`.
async fn read_capped(field: &mut axum::extract::multipart::Field<'_>) -> AppResult<Vec<u8>> {
    let mut bytes = Vec::new();
    while let Some(chunk) = field.chunk().await.map_err(multipart_error)? {
        if bytes.len() + chunk.len() > MAX_UPLOAD_BYTES {
            return Err(AppError::new(ErrorCode::MediaTooLarge, "poster exceeds 20 MiB"));
        }
        bytes.extend_from_slice(&chunk);
    }
    Ok(bytes)
}

#[utoipa::path(
    post,
    path = "/media",
    operation_id = "uploadMedia",
    tag = "Media",
    summary = r#"Upload a media"#,
    description = r#"The first step of an `image`, `voice`, `video` or `file` message, a profile or group photo, a Bijou's banner. The media is mine; its `id` is then a `media_id`.

- `message` (default): JPEG, PNG, GIF or WebP (no HEIC), 20 MiB at most. Orientation applied, metadata removed, re-encoded as JPEG (2048 px at most). An animated GIF or WebP is kept as is (15 MB, 1024 px, 500 frames at most).
- `avatar`: a still image, 1024 px at most, square 200×200 thumbnail. `banner`: a still image, 1600 px at most.
- `voice`: AAC in MP4 (`.m4a`), 5 MiB and 5:05 at most.
- `video`: MP4 or MOV with an H.264 or HEVC track, 100 MB and 5:05 at most, kept as is (the server decodes nothing); the app sends the first frame as `poster` (an image, 20 MiB at most).
- `file`: any file, 1 byte to 25 MB, kept as is.
- `gif`: no file; the server fetches the GIF `gif_id` from Klipy (20 a minute at most)."#,
    request_body(content = crate::openapi::schemas::MediaUpload, content_type = "multipart/form-data"),
    responses(
        (status = 201, description = r#"Stored."#, body = crate::media::routes::UploadResp),
        (status = 400, description = r#"`media_invalid`: a refused or unreadable image; `invalid_audio`; `audio_too_long`; `video_too_long`; `bad_request`: unknown `purpose`, missing file."#, body = crate::error::ErrorBody),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 404, description = r#"`not_found`: unknown `gif_id`."#, body = crate::error::ErrorBody),
        (status = 413, description = r#"`media_too_large`."#, body = crate::error::ErrorBody),
        (status = 429, description = r#"`rate_limited`: too many GIFs."#, body = crate::error::ErrorBody),
        (status = 503, description = r#"`gifs_unavailable`."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn upload(State(state): State<AppState>, auth: AuthUser, mut multipart: Multipart) -> AppResult<(StatusCode, Json<UploadResp>)> {
    let mut file: Option<FilePart> = None;
    let mut kind: Option<UploadKind> = None;
    let mut name_field: Option<String> = None;
    let mut gif_id: Option<String> = None;
    let mut poster: Option<Vec<u8>> = None;
    while let Some(mut field) = multipart.next_field().await.map_err(multipart_error)? {
        match field.name() {
            Some("file") => {
                let file_name = field.file_name().map(str::to_string);
                let content_type = field.content_type().map(str::to_string);
                // `purpose` may come after the file: until it is known, the largest limit applies. The upload is
                // written to disk as it arrives, so a video is never held in memory.
                let limit = kind.unwrap_or(UploadKind::Video);
                let (temp, len) = stream_to_temp(&state, &mut field, limit).await?;
                file = Some(FilePart { temp, len, file_name, content_type });
            }
            Some("purpose") => {
                let text = field.text().await.map_err(multipart_error)?;
                kind = Some(parse_kind(&text)?);
            }
            Some("file_name") => name_field = Some(field.text().await.map_err(multipart_error)?),
            Some("gif_id") => gif_id = Some(field.text().await.map_err(multipart_error)?),
            Some("poster") => poster = Some(read_capped(&mut field).await?),
            _ => {}
        }
    }
    let kind = kind.unwrap_or(UploadKind::Image(Purpose::Message));
    let file_part = |file: Option<FilePart>| -> AppResult<FilePart> {
        let part = file.ok_or_else(|| AppError::bad_request("missing `file` part"))?;
        if part.len > kind.max_bytes() {
            return Err(kind.too_large());
        }
        Ok(part)
    };
    match kind {
        UploadKind::Image(purpose) => upload_image(&state, auth.user_id, file_part(file)?.bytes().await?, purpose).await,
        UploadKind::Voice => upload_voice(&state, auth.user_id, file_part(file)?.bytes().await?).await,
        UploadKind::File => {
            let part = file_part(file)?;
            let name = clean_name(name_field.as_deref().or(part.file_name.as_deref()));
            let mime = clean_mime(part.content_type.as_deref());
            upload_file(&state, auth.user_id, part.bytes().await?, name, mime).await
        }
        UploadKind::Video => upload_video(&state, auth.user_id, file_part(file)?, poster).await,
        // A `file` part, if any, is ignored: the server downloads the GIF itself.
        UploadKind::Gif => upload_gif(&state, auth.user_id, gif_id.as_deref()).await,
    }
}

/// `purpose=gif`: copies the GIF `gif_id` (an id from `/gifs`) from Klipy, stores it like a GIF sent from the
/// phone, then tells Klipy it was shared.
async fn upload_gif(state: &AppState, owner: Uuid, gif_id: Option<&str>) -> AppResult<(StatusCode, Json<UploadResp>)> {
    let id = gif_id
        .map(str::trim)
        .filter(|id| crate::gifs::valid_id(id))
        .ok_or_else(|| AppError::bad_request("gif_id must be the id of a GIF from /gifs"))?;
    if !state.gifs.enabled() {
        return Err(crate::gifs::routes::unavailable());
    }
    if !state.gifs.allow_gif_upload(owner) {
        return Err(AppError::new(ErrorCode::RateLimited, "too many GIFs sent, retry later"));
    }
    let (bytes, query) = state
        .gifs
        .download(id, AnimatedLimits::DEFAULT.max_bytes)
        .await
        .map_err(crate::gifs::routes::provider_error)?
        .ok_or_else(|| AppError::not_found("GIF not found"))?;
    // Checked like a GIF from the phone: an animation is kept, a single frame becomes a JPEG photo.
    let created = upload_image(state, owner, bytes, Purpose::Message).await?;
    state.gifs.spawn_share(id.to_string(), query);
    Ok(created)
}

fn process_error(e: ProcessError) -> AppError {
    match e {
        ProcessError::Unsupported => AppError::new(ErrorCode::MediaInvalid, "only JPEG, PNG, GIF and WebP are accepted"),
        ProcessError::Invalid => AppError::new(ErrorCode::MediaInvalid, "image could not be decoded"),
        ProcessError::AnimatedTooLarge => AppError::new(ErrorCode::MediaInvalid, "animated image too large"),
        ProcessError::AnimatedTooHeavy => AppError::new(ErrorCode::MediaTooLarge, "animated image exceeds 15 MB"),
    }
}

/// A message photo or an avatar. In a message, an animated GIF or WebP is stored as sent (metadata removed); anything else, and
/// every avatar, becomes a JPEG.
async fn upload_image(state: &AppState, owner: Uuid, bytes: Vec<u8>, purpose: Purpose) -> AppResult<(StatusCode, Json<UploadResp>)> {
    // CPU-bound: keep it off the async workers.
    let image = tokio::task::spawn_blocking(move || match purpose {
        Purpose::Message => process_message_image(&bytes, &AnimatedLimits::DEFAULT),
        Purpose::Avatar | Purpose::Banner | Purpose::LinkPreview => process_image(&bytes, purpose).map(MessageImage::Still),
    })
    .await
    .map_err(AppError::internal)?;
    let resp = match image.map_err(process_error)? {
        MessageImage::Still(processed) => store_still(state, owner, processed).await?,
        MessageImage::Animated(animated) => store_animated(state, owner, animated).await?,
    };
    Ok((StatusCode::CREATED, Json(resp)))
}

async fn store_still(state: &AppState, owner: Uuid, processed: Processed) -> AppResult<UploadResp> {
    let id = Uuid::new_v4();
    let (full_key, thumb_key) = storage_keys(id);
    let size = processed.full.len() as i64;
    state.media.put(&full_key, processed.full).await.map_err(AppError::internal)?;
    state.media.put(&thumb_key, processed.thumb).await.map_err(AppError::internal)?;
    sqlx::query(
        "INSERT INTO media (id, owner_id, mime, size, width, height, path, thumb_path)
         VALUES ($1, $2, 'image/jpeg', $3, $4, $5, $6, $7)",
    )
    .bind(id)
    .bind(owner)
    .bind(size)
    .bind(processed.width as i32)
    .bind(processed.height as i32)
    .bind(&full_key)
    .bind(&thumb_key)
    .execute(&state.db)
    .await?;
    Ok(UploadResp {
        id,
        width: processed.width,
        height: processed.height,
        size,
        mime: "image/jpeg".to_string(),
        duration_ms: None,
        file_name: None,
    })
}

/// Stores an animated GIF or WebP as sent, its metadata removed (`Animated::full`), with its JPEG thumbnail.
async fn store_animated(state: &AppState, owner: Uuid, animated: Animated) -> AppResult<UploadResp> {
    let id = Uuid::new_v4();
    let (full_key, thumb_key) = image_keys(id, animated.format.extension());
    let size = animated.full.len() as i64;
    let mime = animated.format.mime();
    state.media.put(&full_key, animated.full).await.map_err(AppError::internal)?;
    state.media.put(&thumb_key, animated.thumb).await.map_err(AppError::internal)?;
    sqlx::query(
        "INSERT INTO media (id, owner_id, mime, size, width, height, path, thumb_path, animated)
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8, true)",
    )
    .bind(id)
    .bind(owner)
    .bind(mime)
    .bind(size)
    .bind(animated.width as i32)
    .bind(animated.height as i32)
    .bind(&full_key)
    .bind(&thumb_key)
    .execute(&state.db)
    .await?;
    Ok(UploadResp {
        id,
        width: animated.width,
        height: animated.height,
        size,
        mime: mime.to_string(),
        duration_ms: None,
        file_name: None,
    })
}

/// Checks the recording (AAC in MP4, at most 5:05 and 5 MiB) and stores it as uploaded.
async fn upload_voice(state: &AppState, owner: Uuid, bytes: Vec<u8>) -> AppResult<(StatusCode, Json<UploadResp>)> {
    let duration_ms = probe_m4a(&bytes).map_err(|e| match e {
        AudioError::Invalid => AppError::new(ErrorCode::InvalidAudio, "only AAC audio in an MP4 container (.m4a) is accepted"),
        AudioError::TooLong => AppError::new(ErrorCode::AudioTooLong, "voice messages last at most 5 minutes"),
    })?;
    let id = Uuid::new_v4();
    let key = voice_key(id);
    let size = bytes.len() as i64;
    state.media.put(&key, bytes).await.map_err(AppError::internal)?;
    sqlx::query(
        "INSERT INTO media (id, owner_id, mime, size, width, height, path, thumb_path, duration_ms)
         VALUES ($1, $2, $3, $4, 0, 0, $5, $5, $6)",
    )
    .bind(id)
    .bind(owner)
    .bind(AUDIO_MIME)
    .bind(size)
    .bind(&key)
    .bind(duration_ms as i32)
    .execute(&state.db)
    .await?;
    let resp = UploadResp {
        id,
        width: 0,
        height: 0,
        size,
        mime: AUDIO_MIME.to_string(),
        duration_ms: Some(duration_ms),
        file_name: None,
    };
    Ok((StatusCode::CREATED, Json(resp)))
}

/// Stores a file of a `file` message as uploaded, whatever its type: only its name and declared type are kept.
async fn upload_file(state: &AppState, owner: Uuid, bytes: Vec<u8>, name: String, mime: String) -> AppResult<(StatusCode, Json<UploadResp>)> {
    if bytes.is_empty() {
        return Err(AppError::new(ErrorCode::MediaInvalid, "file is empty"));
    }
    let id = Uuid::new_v4();
    let key = file_key(id);
    let size = bytes.len() as i64;
    state.media.put(&key, bytes).await.map_err(AppError::internal)?;
    sqlx::query(
        "INSERT INTO media (id, owner_id, mime, size, width, height, path, thumb_path, file_name)
         VALUES ($1, $2, $3, $4, 0, 0, $5, $5, $6)",
    )
    .bind(id)
    .bind(owner)
    .bind(&mime)
    .bind(size)
    .bind(&key)
    .bind(&name)
    .execute(&state.db)
    .await?;
    let resp = UploadResp { id, width: 0, height: 0, size, mime, duration_ms: None, file_name: Some(name) };
    Ok((StatusCode::CREATED, Json(resp)))
}

/// Checks a video (MP4 or QuickTime, H.264 or HEVC, at most 5:05) and stores it as uploaded, with the poster the app
/// made (reduced like a message photo) when there is one.
async fn upload_video(state: &AppState, owner: Uuid, part: FilePart, poster: Option<Vec<u8>>) -> AppResult<(StatusCode, Json<UploadResp>)> {
    let path = part.temp.0.clone();
    let probe = tokio::task::spawn_blocking(move || std::fs::File::open(path).map_err(|_| VideoError::Invalid).and_then(|mut f| probe_video(&mut f)))
        .await
        .map_err(AppError::internal)?;
    let info = probe.map_err(|e| match e {
        VideoError::Invalid => AppError::new(ErrorCode::MediaInvalid, "only MP4 or QuickTime videos in H.264 or HEVC are accepted"),
        VideoError::TooLong => AppError::new(ErrorCode::VideoTooLong, "videos last at most 5 minutes"),
    })?;
    let poster = match poster.filter(|p| !p.is_empty()) {
        Some(bytes) => Some(
            tokio::task::spawn_blocking(move || process_image(&bytes, Purpose::Message))
                .await
                .map_err(AppError::internal)?
                .map_err(process_error)?,
        ),
        None => None,
    };
    let id = Uuid::new_v4();
    let (key, poster_key) = video_keys(id);
    // Without a poster the thumbnail key is the video's own (as for a voice recording): `/thumb` then answers 404.
    let thumb_key = match &poster {
        Some(p) => {
            state.media.put(&poster_key, p.full.clone()).await.map_err(AppError::internal)?;
            poster_key
        }
        None => key.clone(),
    };
    // A track that gives no size takes the poster's.
    let (width, height) = match (&poster, info.width, info.height) {
        (Some(p), 0, _) | (Some(p), _, 0) => (p.width, p.height),
        _ => (info.width, info.height),
    };
    let size = part.len as i64;
    state.media.put_file(&key, &part.temp.0).await.map_err(AppError::internal)?;
    sqlx::query(
        "INSERT INTO media (id, owner_id, mime, size, width, height, path, thumb_path, duration_ms)
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9)",
    )
    .bind(id)
    .bind(owner)
    .bind(VIDEO_MIME)
    .bind(size)
    .bind(width as i32)
    .bind(height as i32)
    .bind(&key)
    .bind(&thumb_key)
    .bind(info.duration_ms as i32)
    .execute(&state.db)
    .await?;
    let resp = UploadResp {
        id,
        width,
        height,
        size,
        mime: VIDEO_MIME.to_string(),
        duration_ms: Some(info.duration_ms),
        file_name: None,
    };
    Ok((StatusCode::CREATED, Json(resp)))
}

struct MediaFile {
    path: String,
    thumb_path: String,
    mime: String,
    /// Files only: sent as an attachment under this name.
    file_name: Option<String>,
    /// An animated GIF or WebP: its thumbnail is a JPEG.
    animated: bool,
}

#[derive(sqlx::FromRow)]
struct MediaRow {
    path: String,
    thumb_path: String,
    mime: String,
    file_name: Option<String>,
    animated: bool,
    expired: bool,
    allowed: bool,
}

async fn authorize(state: &AppState, media_id: Uuid, user_id: Uuid) -> AppResult<MediaFile> {
    let row: Option<MediaRow> = sqlx::query_as(
        "SELECT md.path, md.thumb_path, md.mime, md.file_name, md.animated, md.expired_at IS NOT NULL AS expired, (
             md.owner_id = $2
             OR EXISTS (SELECT 1 FROM messages m JOIN members mb ON mb.conversation_id = m.conversation_id
                        WHERE m.media_id = md.id AND mb.user_id = $2)
             OR EXISTS (SELECT 1 FROM link_previews lp JOIN messages m ON m.link_preview_id = lp.id
                        JOIN members mb ON mb.conversation_id = m.conversation_id
                        WHERE lp.image_media_id = md.id AND mb.user_id = $2)
             OR EXISTS (SELECT 1 FROM users u WHERE u.avatar_media_id = md.id)
             OR EXISTS (SELECT 1 FROM server_appearance s WHERE s.icon_media_id = md.id)
             OR EXISTS (SELECT 1 FROM conversations c JOIN members mb ON mb.conversation_id = c.id
                        WHERE c.avatar_media_id = md.id AND mb.user_id = $2)
             OR EXISTS (SELECT 1 FROM conversations c WHERE c.avatar_media_id = md.id AND c.visibility = 'public')
             OR EXISTS (SELECT 1 FROM bijoux b WHERE b.banner_media_id = md.id
                        AND (b.visibility = 'public'
                             OR EXISTS (SELECT 1 FROM bijou_responses r WHERE r.bijou_id = b.id AND r.user_id = $2)
                             OR EXISTS (SELECT 1 FROM bijou_cards bc JOIN messages m ON m.id = bc.message_id
                                        JOIN members mb ON mb.conversation_id = m.conversation_id
                                        WHERE bc.bijou_id = b.id AND mb.user_id = $2)))
         ) AS allowed
         FROM media md WHERE md.id = $1",
    )
    .bind(media_id)
    .bind(user_id)
    .fetch_optional(&state.db)
    .await?;
    let MediaRow { path, thumb_path, mime, file_name, animated, expired, allowed } =
        row.ok_or_else(|| AppError::not_found("media not found"))?;
    if !allowed {
        return Err(AppError::new(ErrorCode::NotMember, "you cannot see this media"));
    }
    if expired {
        return Err(AppError::new(ErrorCode::Gone, "the audio of this voice message has expired"));
    }
    Ok(MediaFile { path, thumb_path, mime, file_name, animated })
}

#[derive(Debug, PartialEq, Eq)]
pub enum ByteRange {
    /// No usable `Range` header: the whole file, 200.
    Full,
    /// One satisfiable range, both ends inclusive: 206.
    Partial { start: u64, end: u64 },
    /// A well-formed range outside the file: 416.
    Unsatisfiable,
}

/// One `bytes=` range (RFC 9110 §14). A malformed header or several ranges are ignored and the
/// whole file is sent, as the RFC allows; Safari and AVPlayer ask for one range at a time.
pub fn parse_range(header: Option<&str>, len: u64) -> ByteRange {
    let Some(spec) = header.and_then(|h| h.trim().strip_prefix("bytes=")) else { return ByteRange::Full };
    if spec.contains(',') {
        return ByteRange::Full;
    }
    let Some((first, last)) = spec.trim().split_once('-') else { return ByteRange::Full };
    let (first, last) = (first.trim(), last.trim());
    if first.is_empty() {
        // Suffix range: the last `n` bytes.
        let Ok(n) = last.parse::<u64>() else { return ByteRange::Full };
        if n == 0 || len == 0 {
            return ByteRange::Unsatisfiable;
        }
        return ByteRange::Partial { start: len.saturating_sub(n), end: len - 1 };
    }
    let Ok(start) = first.parse::<u64>() else { return ByteRange::Full };
    let end = if last.is_empty() {
        u64::MAX
    } else {
        match last.parse::<u64>() {
            Ok(end) if end >= start => end,
            _ => return ByteRange::Full,
        }
    };
    if start >= len {
        return ByteRange::Unsatisfiable;
    }
    ByteRange::Partial { start, end: end.min(len - 1) }
}

const CACHE_IMMUTABLE: &str = "private, max-age=31536000, immutable";

fn header_value(value: &str) -> AppResult<HeaderValue> {
    HeaderValue::from_str(value).map_err(AppError::internal)
}

/// Sends the file, or the one range asked for, as it is read from the store: a video is never held in memory.
async fn serve(state: &AppState, key: &str, file: &MediaFile, range: Option<&str>) -> AppResult<Response> {
    let len = state.media.len(key).await.map_err(AppError::internal)?;
    let body = |start: u64, count: u64| async move {
        let reader = state.media.read_range(key, start, count).await.map_err(AppError::internal)?;
        Ok::<_, AppError>(axum::body::Body::from_stream(tokio_util::io::ReaderStream::new(reader)))
    };
    let mut headers = HeaderMap::new();
    headers.insert(header::CONTENT_TYPE, header_value(&file.mime)?);
    if let Some(name) = &file.file_name {
        headers.insert(header::CONTENT_DISPOSITION, header_value(&content_disposition(name))?);
    }
    headers.insert(header::CACHE_CONTROL, HeaderValue::from_static(CACHE_IMMUTABLE));
    headers.insert(header::ACCEPT_RANGES, HeaderValue::from_static("bytes"));
    // Uploaded files are served from the API origin: never let a browser sniff or run them.
    headers.insert(header::X_CONTENT_TYPE_OPTIONS, HeaderValue::from_static("nosniff"));
    headers.insert(header::CONTENT_SECURITY_POLICY, HeaderValue::from_static("sandbox"));
    match parse_range(range, len) {
        ByteRange::Full => {
            headers.insert(header::CONTENT_LENGTH, HeaderValue::from(len));
            Ok((headers, body(0, len).await?).into_response())
        }
        ByteRange::Partial { start, end } => {
            headers.insert(header::CONTENT_RANGE, header_value(&format!("bytes {start}-{end}/{len}"))?);
            headers.insert(header::CONTENT_LENGTH, HeaderValue::from(end - start + 1));
            Ok((StatusCode::PARTIAL_CONTENT, headers, body(start, end - start + 1).await?).into_response())
        }
        ByteRange::Unsatisfiable => {
            let mut headers = HeaderMap::new();
            headers.insert(header::CONTENT_RANGE, header_value(&format!("bytes */{len}"))?);
            Ok((StatusCode::RANGE_NOT_SATISFIABLE, headers).into_response())
        }
    }
}

fn range_header(headers: &HeaderMap) -> Option<&str> {
    headers.get(header::RANGE).and_then(|v| v.to_str().ok())
}

#[utoipa::path(
    get,
    path = "/media/{id}",
    operation_id = "getMedia",
    tag = "Media",
    summary = r#"Download a media"#,
    description = r#"The stored file, with its `Content-Type`; a file also carries `Content-Disposition: attachment`. Seen by its owner, the members of a conversation where it is sent or shown as a link card, everyone for a profile photo or a public group's photo, the members for a group photo, whoever sees the Bijou for its banner."#,
    params(
        ("id", description = r#"Id of the media."#),
        ("Range" = Option<String>, Header, description = "One range: `bytes=a-b`, `bytes=a-` or `bytes=-n`."),
    ),
    responses(
        (status = 200, description = r#"The file, with its type. `Cache-Control: private, max-age=31536000, immutable`: an id never changes content."#, body = crate::openapi::schemas::Binary, content_type = "*/*"),
        (status = 206, description = r#"Part of the file (`Range`), with `Content-Range`."#, body = crate::openapi::schemas::Binary, content_type = "*/*"),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 403, description = r#"`not_member`: a media I may not see."#, body = crate::error::ErrorBody),
        (status = 404, description = r#"`not_found`."#, body = crate::error::ErrorBody),
        (status = 410, description = r#"`gone`: an expired voice recording."#, body = crate::error::ErrorBody),
        (status = 416, description = r#"A range past the end: `Content-Range: bytes */<size>`, no body."#),
    ),
)]
pub async fn get_full(State(state): State<AppState>, auth: AuthUser, Path(id): Path<Uuid>, headers: HeaderMap) -> AppResult<Response> {
    let file = authorize(&state, id, auth.user_id).await?;
    serve(&state, &file.path, &file, range_header(&headers)).await
}

#[utoipa::path(
    get,
    path = "/media/{id}/thumb",
    operation_id = "getMediaThumb",
    tag = "Media",
    summary = r#"A media's thumbnail"#,
    description = r#"JPEG, 400 px at most (a 200×200 square for a profile photo or a banner). A voice recording or a file has none: the file itself. Same rights as `GET /media/{id}`."#,
    params(
        ("id", description = r#"Id of the media."#),
        ("Range" = Option<String>, Header, description = "One range: `bytes=a-b`, `bytes=a-` or `bytes=-n`."),
    ),
    responses(
        (status = 200, description = r#"The file, with its type. `Cache-Control: private, max-age=31536000, immutable`: an id never changes content."#, body = crate::openapi::schemas::Binary, content_type = "*/*"),
        (status = 206, description = r#"Part of the file (`Range`), with `Content-Range`."#, body = crate::openapi::schemas::Binary, content_type = "*/*"),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 403, description = r#"`not_member`: a media I may not see."#, body = crate::error::ErrorBody),
        (status = 404, description = r#"`not_found`."#, body = crate::error::ErrorBody),
        (status = 410, description = r#"`gone`: an expired voice recording."#, body = crate::error::ErrorBody),
        (status = 416, description = r#"A range past the end: `Content-Range: bytes */<size>`, no body."#),
    ),
)]
pub async fn get_thumb(State(state): State<AppState>, auth: AuthUser, Path(id): Path<Uuid>, headers: HeaderMap) -> AppResult<Response> {
    let mut file = authorize(&state, id, auth.user_id).await?;
    if file.mime.starts_with("video/") {
        // The poster made by the app; a video sent without one has none.
        if file.thumb_path == file.path {
            return Err(AppError::not_found("this video has no poster"));
        }
        file.mime = "image/jpeg".to_string();
    } else if file.animated {
        // The first frame, in JPEG (the file itself keeps its GIF or WebP type).
        file.mime = "image/jpeg".to_string();
    }
    serve(&state, &file.thumb_path, &file, range_header(&headers)).await
}

#[cfg(test)]
mod tests {
    use super::{parse_range, ByteRange};

    #[test]
    fn single_ranges() {
        assert_eq!(parse_range(None, 1000), ByteRange::Full);
        assert_eq!(parse_range(Some("bytes=0-99"), 1000), ByteRange::Partial { start: 0, end: 99 });
        assert_eq!(parse_range(Some("bytes=900-"), 1000), ByteRange::Partial { start: 900, end: 999 });
        assert_eq!(parse_range(Some("bytes=-100"), 1000), ByteRange::Partial { start: 900, end: 999 });
        assert_eq!(parse_range(Some("bytes=-2000"), 1000), ByteRange::Partial { start: 0, end: 999 });
        assert_eq!(parse_range(Some("bytes=0-5000"), 1000), ByteRange::Partial { start: 0, end: 999 });
        assert_eq!(parse_range(Some(" bytes=0-0 "), 1000), ByteRange::Partial { start: 0, end: 0 });
    }

    #[test]
    fn unsatisfiable_ranges() {
        assert_eq!(parse_range(Some("bytes=1000-"), 1000), ByteRange::Unsatisfiable);
        assert_eq!(parse_range(Some("bytes=1000-1001"), 1000), ByteRange::Unsatisfiable);
        assert_eq!(parse_range(Some("bytes=-0"), 1000), ByteRange::Unsatisfiable);
        assert_eq!(parse_range(Some("bytes=0-"), 0), ByteRange::Unsatisfiable);
        assert_eq!(parse_range(Some("bytes=-5"), 0), ByteRange::Unsatisfiable);
    }

    #[test]
    fn malformed_or_multiple_ranges_are_ignored() {
        for h in ["bytes=5-2", "bytes=0-1,5-6", "items=0-1", "bytes=abc", "bytes=", "bytes=-", "bytes=x-5", "bytes=0-y"] {
            assert_eq!(parse_range(Some(h), 1000), ByteRange::Full, "{h}");
        }
    }
}
