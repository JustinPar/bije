//! Checks that an upload is an AAC sound track in an MP4 container (`.m4a`) and reads its duration.
//! Hand-written box reader (ISO/IEC 14496-12): only the boxes Bije needs, every read bounds-checked.
//! No decoding and no re-encoding: the file is stored as uploaded.

use super::mp4::{children, duration_ms, find, track, Malformed};

/// 5 MiB: 5 minutes at 48 kbit/s is about 1.8 MB.
pub const MAX_VOICE_BYTES: usize = 5 * 1024 * 1024;
/// 5:05, a margin for how the apps round their 5:00 limit.
pub const MAX_VOICE_MS: u64 = 305_000;
pub const AUDIO_MIME: &str = "audio/mp4";

#[derive(Debug, PartialEq, Eq)]
pub enum AudioError {
    /// Not an MP4 with an AAC (`mp4a`) sound track, truncated, or zero length.
    Invalid,
    /// Longer than `MAX_VOICE_MS`.
    TooLong,
}

/// `m:ss`, rounded to the nearest second. The apps use the same rule.
pub fn format_duration(ms: i64) -> String {
    let secs = (ms.max(0) + 500) / 1000;
    format!("{}:{:02}", secs / 60, secs % 60)
}

impl From<Malformed> for AudioError {
    fn from(_: Malformed) -> Self {
        AudioError::Invalid
    }
}

/// Duration in milliseconds of an AAC-in-MP4 file, or why it is refused.
pub fn probe_m4a(bytes: &[u8]) -> Result<u64, AudioError> {
    let top = children(bytes)?;
    if top.first().map(|(k, _)| k) != Some(b"ftyp") || find(&top, b"mdat").is_none() {
        return Err(AudioError::Invalid);
    }
    let moov = children(find(&top, b"moov").ok_or(AudioError::Invalid)?)?;
    let mut sound = None;
    for (_, trak) in moov.iter().filter(|(k, _)| k == b"trak") {
        let t = track(trak)?;
        // Sound (`hdlr` = `soun`) coded as AAC (`stsd` first entry `mp4a`).
        if &t.handler == b"soun" && t.codec.as_ref() == Some(b"mp4a") {
            sound = Some(t);
            break;
        }
    }
    let sound = sound.ok_or(AudioError::Invalid)?;
    let moofs = top.iter().filter(|(k, _)| k == b"moof").map(|(_, p)| *p);
    let ms = duration_ms(&moov, &sound, moofs)?;
    if ms == 0 {
        return Err(AudioError::Invalid);
    }
    if ms > MAX_VOICE_MS {
        return Err(AudioError::TooLong);
    }
    Ok(ms)
}
