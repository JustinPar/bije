//! Videos of `video` messages (`POST /media` purpose=video, `docs/superpowers/specs/2026-11-12-video-messages-design.md`).
//! The server neither decodes nor re-encodes (no ffmpeg on the host): it checks the container (MP4 or QuickTime with
//! an H.264 or HEVC video track), reads the duration and the display size, and stores the file as uploaded. Read from
//! disk: only the top-level box headers and `moov` (plus the `moof` boxes of a fragmented file) are loaded.

use std::io::{Read, Seek, SeekFrom};

use super::mp4::{be_u16, be_u32, box_header, children, duration_ms, track, Malformed, Track};

/// 100 MB (decimal, as the apps show sizes): about 6 minutes at the apps' 2 Mbit/s.
pub const MAX_VIDEO_BYTES: usize = 100_000_000;
/// 5:05, a margin for how the apps round their 5:00 limit (as for voice messages).
pub const MAX_VIDEO_MS: u64 = 305_000;
/// Every video is served under this type: an H.264 QuickTime file plays in every browser as `video/mp4`, not as
/// `video/quicktime` behind `nosniff`.
pub const VIDEO_MIME: &str = "video/mp4";
/// `moov` holds the sample tables: about 1 MB for 5 minutes. Anything larger is refused rather than loaded.
const MAX_MOOV_BYTES: u64 = 16 * 1024 * 1024;
/// The `moof` boxes of a fragmented file, all together.
const MAX_MOOF_BYTES: u64 = 16 * 1024 * 1024;
const CODECS: [&[u8; 4]; 4] = [b"avc1", b"avc3", b"hvc1", b"hev1"];

#[derive(Debug, PartialEq, Eq)]
pub enum VideoError {
    /// Not an MP4/QuickTime file with an H.264 or HEVC video track, truncated, or of no known length.
    Invalid,
    /// Longer than `MAX_VIDEO_MS`.
    TooLong,
}

impl From<Malformed> for VideoError {
    fn from(_: Malformed) -> Self {
        VideoError::Invalid
    }
}

impl From<std::io::Error> for VideoError {
    fn from(_: std::io::Error) -> Self {
        VideoError::Invalid
    }
}

#[derive(Debug, PartialEq, Eq)]
pub struct VideoInfo {
    pub duration_ms: u64,
    /// Display size, rotation applied; 0 when the track does not say.
    pub width: u32,
    pub height: u32,
}

/// The display size of a video track: `tkhd` width and height (16.16 fixed point), swapped when the matrix turns
/// the picture a quarter turn (`a = d = 0`, as a phone filming upright writes it).
fn display_size(tkhd: &[u8]) -> Result<(u32, u32), Malformed> {
    // After version/flags: times and ids (20 bytes in version 0, 32 in version 1), reserved (8), layer, group,
    // volume, reserved (2 each), then the matrix (9 × 4) and width, height.
    let matrix = match tkhd.first() {
        Some(0) => 40,
        Some(1) => 52,
        _ => return Err(Malformed),
    };
    let width = be_u16(tkhd, matrix + 36)? as u32;
    let height = be_u16(tkhd, matrix + 40)? as u32;
    let (a, d) = (be_u32(tkhd, matrix)?, be_u32(tkhd, matrix + 16)?);
    Ok(if a == 0 && d == 0 { (height, width) } else { (width, height) })
}

/// Reads `len` bytes at `offset`.
fn read_at<R: Read + Seek>(reader: &mut R, offset: u64, len: u64) -> Result<Vec<u8>, VideoError> {
    reader.seek(SeekFrom::Start(offset))?;
    let mut buf = vec![0u8; usize::try_from(len).map_err(|_| VideoError::Invalid)?];
    reader.read_exact(&mut buf)?;
    Ok(buf)
}

/// Duration and display size of a video, or why it is refused.
pub fn probe_video<R: Read + Seek>(reader: &mut R) -> Result<VideoInfo, VideoError> {
    let len = reader.seek(SeekFrom::End(0))?;
    // Top-level boxes: (type, payload offset, payload length).
    let mut top: Vec<([u8; 4], u64, u64)> = Vec::new();
    let mut at = 0u64;
    while at < len {
        let mut header = [0u8; 16];
        let available = (len - at).min(16) as usize;
        reader.seek(SeekFrom::Start(at))?;
        reader.read_exact(&mut header[..available])?;
        let (kind, header_len, size) = box_header(&header[..available], len - at)?;
        top.push((kind, at + header_len, size - header_len));
        at += size;
    }
    if top.first().map(|(k, _, _)| k) != Some(b"ftyp") || !top.iter().any(|(k, _, _)| k == b"mdat") {
        return Err(VideoError::Invalid);
    }
    let &(_, moov_at, moov_len) = top.iter().find(|(k, _, _)| k == b"moov").ok_or(VideoError::Invalid)?;
    if moov_len > MAX_MOOV_BYTES {
        return Err(VideoError::Invalid);
    }
    let moov_bytes = read_at(reader, moov_at, moov_len)?;
    let moov = children(&moov_bytes)?;
    let mut video: Option<Track<'_>> = None;
    for (_, trak) in moov.iter().filter(|(k, _)| k == b"trak") {
        let t = track(trak)?;
        if &t.handler == b"vide" {
            video = Some(t);
            break;
        }
    }
    let video = video.ok_or(VideoError::Invalid)?;
    if !video.codec.as_ref().is_some_and(|c| CODECS.contains(&c)) {
        return Err(VideoError::Invalid);
    }
    // The fragments are only read when neither the track nor the movie gives a duration.
    let moof_bytes = if video.duration == 0 {
        let moofs: Vec<_> = top.iter().filter(|(k, _, _)| k == b"moof").collect();
        if moofs.iter().map(|(_, _, l)| l).sum::<u64>() > MAX_MOOF_BYTES {
            return Err(VideoError::Invalid);
        }
        moofs.iter().map(|(_, at, l)| read_at(reader, *at, *l)).collect::<Result<Vec<_>, _>>()?
    } else {
        Vec::new()
    };
    let ms = duration_ms(&moov, &video, moof_bytes.iter().map(Vec::as_slice))?;
    if ms == 0 {
        return Err(VideoError::Invalid);
    }
    if ms > MAX_VIDEO_MS {
        return Err(VideoError::TooLong);
    }
    let (width, height) = display_size(video.tkhd)?;
    Ok(VideoInfo { duration_ms: ms, width, height })
}

#[cfg(test)]
mod tests {
    use std::io::Cursor;

    use super::super::mp4::bx;
    use super::*;

    const IDENTITY: [u32; 9] = [0x0001_0000, 0, 0, 0, 0x0001_0000, 0, 0, 0, 0x4000_0000];
    const QUARTER_TURN: [u32; 9] = [0, 0x0001_0000, 0, 0xFFFF_0000, 0, 0, 0, 0, 0x4000_0000];

    fn full(version: u8, rest: &[u8]) -> Vec<u8> {
        let mut out = vec![version, 0, 0, 0];
        out.extend_from_slice(rest);
        out
    }

    fn tkhd(width: u16, height: u16, matrix: [u32; 9]) -> Vec<u8> {
        let mut p = Vec::new();
        p.extend([0u8; 8]); // creation, modification
        p.extend(1u32.to_be_bytes()); // track id
        p.extend([0u8; 4]); // reserved
        p.extend([0u8; 4]); // duration
        p.extend([0u8; 16]); // reserved, layer, group, volume, reserved
        for m in matrix {
            p.extend(m.to_be_bytes());
        }
        p.extend(((width as u32) << 16).to_be_bytes());
        p.extend(((height as u32) << 16).to_be_bytes());
        bx(b"tkhd", &full(0, &p))
    }

    fn time_header(kind: &[u8; 4], scale: u32, duration: u32) -> Vec<u8> {
        let mut p = vec![0u8; 8];
        p.extend(scale.to_be_bytes());
        p.extend(duration.to_be_bytes());
        p.extend([0u8; 4]);
        bx(kind, &full(0, &p))
    }

    fn trak(handler: &[u8; 4], codec: &[u8; 4], scale: u32, duration: u32, size: (u16, u16), matrix: [u32; 9]) -> Vec<u8> {
        let mut hdlr = vec![0u8; 4];
        hdlr.extend_from_slice(handler);
        hdlr.extend([0u8; 13]);
        let mut stsd = 1u32.to_be_bytes().to_vec();
        stsd.extend(bx(codec, &[0u8; 8]));
        let stbl = bx(b"stbl", &bx(b"stsd", &full(0, &stsd)));
        let minf = bx(b"minf", &stbl);
        let mut mdia = time_header(b"mdhd", scale, duration);
        mdia.extend(bx(b"hdlr", &full(0, &hdlr)));
        mdia.extend(minf);
        let mut t = tkhd(size.0, size.1, matrix);
        t.extend(bx(b"mdia", &mdia));
        bx(b"trak", &t)
    }

    fn movie(traks: &[Vec<u8>], moov_first: bool) -> Vec<u8> {
        let mut moov = time_header(b"mvhd", 1000, 0);
        for t in traks {
            moov.extend_from_slice(t);
        }
        let moov = bx(b"moov", &moov);
        let mdat = bx(b"mdat", &[0u8; 32]);
        let mut out = bx(b"ftyp", b"isom\0\0\0\0isom");
        if moov_first {
            out.extend(moov);
            out.extend(mdat);
        } else {
            out.extend(mdat);
            out.extend(moov);
        }
        out
    }

    fn probe(bytes: Vec<u8>) -> Result<VideoInfo, VideoError> {
        probe_video(&mut Cursor::new(bytes))
    }

    #[test]
    fn reads_duration_and_size() {
        let video = trak(b"vide", b"avc1", 90_000, 3_780_000, (1920, 1080), IDENTITY);
        let sound = trak(b"soun", b"mp4a", 48_000, 2_016_000, (0, 0), IDENTITY);
        let info = probe(movie(&[sound, video], true)).unwrap();
        assert_eq!(info, VideoInfo { duration_ms: 42_000, width: 1920, height: 1080 });
    }

    #[test]
    fn a_quarter_turn_swaps_width_and_height_and_moov_may_come_last() {
        let video = trak(b"vide", b"hvc1", 600, 6_000, (1920, 1080), QUARTER_TURN);
        let info = probe(movie(&[video], false)).unwrap();
        assert_eq!(info, VideoInfo { duration_ms: 10_000, width: 1080, height: 1920 });
    }

    #[test]
    fn refuses_other_codecs_tracks_and_files() {
        for codec in [b"mp4v", b"vp09", b"av01"] {
            let video = trak(b"vide", codec, 600, 600, (640, 480), IDENTITY);
            assert_eq!(probe(movie(&[video], true)), Err(VideoError::Invalid), "{codec:?}");
        }
        let sound = trak(b"soun", b"mp4a", 48_000, 48_000, (0, 0), IDENTITY);
        assert_eq!(probe(movie(&[sound], true)), Err(VideoError::Invalid));
        assert_eq!(probe(b"not a video at all".to_vec()), Err(VideoError::Invalid));
        assert_eq!(probe(Vec::new()), Err(VideoError::Invalid));
        // Truncated: the last box announces more than is left.
        let mut cut = movie(&[trak(b"vide", b"avc1", 600, 600, (640, 480), IDENTITY)], true);
        cut.truncate(cut.len() - 5);
        assert_eq!(probe(cut), Err(VideoError::Invalid));
    }

    #[test]
    fn refuses_zero_and_overlong_durations() {
        let empty = trak(b"vide", b"avc1", 600, 0, (640, 480), IDENTITY);
        assert_eq!(probe(movie(&[empty], true)), Err(VideoError::Invalid));
        let at_limit = trak(b"vide", b"avc1", 1000, MAX_VIDEO_MS as u32, (640, 480), IDENTITY);
        assert_eq!(probe(movie(&[at_limit], true)).unwrap().duration_ms, MAX_VIDEO_MS);
        let over = trak(b"vide", b"avc1", 1000, MAX_VIDEO_MS as u32 + 1, (640, 480), IDENTITY);
        assert_eq!(probe(movie(&[over], true)), Err(VideoError::TooLong));
    }
}
