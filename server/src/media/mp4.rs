//! Hand-written ISO/IEC 14496-12 box reader shared by the voice (`audio`) and video (`video`) checks: only the boxes
//! Bije needs, every read bounds-checked. Any malformed or truncated structure is `Malformed`.

#[derive(Debug, PartialEq, Eq)]
pub struct Malformed;

pub type Boxes<'a> = Vec<([u8; 4], &'a [u8])>;

pub fn be_u16(b: &[u8], at: usize) -> Result<u16, Malformed> {
    b.get(at..at + 2).map(|s| u16::from_be_bytes(s.try_into().unwrap())).ok_or(Malformed)
}

pub fn be_u32(b: &[u8], at: usize) -> Result<u32, Malformed> {
    b.get(at..at + 4).map(|s| u32::from_be_bytes(s.try_into().unwrap())).ok_or(Malformed)
}

pub fn be_u64(b: &[u8], at: usize) -> Result<u64, Malformed> {
    b.get(at..at + 8).map(|s| u64::from_be_bytes(s.try_into().unwrap())).ok_or(Malformed)
}

/// The header of a box starting at `at` in `data`: (type, header length, total size). A size of 0 runs to the
/// end of `data`; `remaining` is what is left from `at` (the whole file for top-level boxes).
pub fn box_header(header: &[u8], remaining: u64) -> Result<([u8; 4], u64, u64), Malformed> {
    let size32 = be_u32(header, 0)?;
    let kind: [u8; 4] = header.get(4..8).ok_or(Malformed)?.try_into().unwrap();
    let (header_len, size) = match size32 {
        0 => (8u64, remaining),
        1 => (16u64, be_u64(header, 8)?),
        n => (8u64, n as u64),
    };
    if size < header_len || size > remaining {
        return Err(Malformed);
    }
    Ok((kind, header_len, size))
}

/// The boxes directly inside `data`, as (type, payload without the header). A box announcing more bytes than are
/// left makes the whole structure malformed.
pub fn children(data: &[u8]) -> Result<Boxes<'_>, Malformed> {
    let mut out = Vec::new();
    let mut at = 0usize;
    while at < data.len() {
        let (kind, header_len, size) = box_header(&data[at..], (data.len() - at) as u64)?;
        let (header_len, size) = (header_len as usize, size as usize);
        out.push((kind, &data[at + header_len..at + size]));
        at += size;
    }
    Ok(out)
}

pub fn find<'a>(boxes: &Boxes<'a>, kind: &[u8; 4]) -> Option<&'a [u8]> {
    boxes.iter().find(|(k, _)| k == kind).map(|(_, p)| *p)
}

pub fn child<'a>(parent: &'a [u8], kind: &[u8; 4]) -> Result<&'a [u8], Malformed> {
    find(&children(parent)?, kind).ok_or(Malformed)
}

/// (timescale, duration) of an `mvhd` or `mdhd` payload (full box, version 0 or 1).
pub fn header_time(payload: &[u8]) -> Result<(u32, u64), Malformed> {
    match payload.first() {
        Some(0) => Ok((be_u32(payload, 12)?, be_u32(payload, 16)? as u64)),
        Some(1) => Ok((be_u32(payload, 20)?, be_u64(payload, 24)?)),
        _ => Err(Malformed),
    }
}

/// A track of `moov`: its id, handler (`soun`, `vide`…), first sample entry type (`mp4a`, `avc1`…), media time,
/// and its `tkhd` payload.
pub struct Track<'a> {
    pub id: u32,
    pub handler: [u8; 4],
    pub codec: Option<[u8; 4]>,
    pub timescale: u32,
    pub duration: u64,
    pub tkhd: &'a [u8],
}

pub fn track(trak: &[u8]) -> Result<Track<'_>, Malformed> {
    let tkhd = child(trak, b"tkhd")?;
    let id = match tkhd.first() {
        Some(0) => be_u32(tkhd, 12)?,
        Some(1) => be_u32(tkhd, 20)?,
        _ => return Err(Malformed),
    };
    let mdia = child(trak, b"mdia")?;
    let hdlr = child(mdia, b"hdlr")?;
    let handler: [u8; 4] = hdlr.get(8..12).ok_or(Malformed)?.try_into().unwrap();
    let stsd = child(child(child(mdia, b"minf")?, b"stbl")?, b"stsd")?;
    // stsd: version/flags (4), entry_count (4), then the first sample entry box (size 4, type 4).
    let codec = if be_u32(stsd, 4)? == 0 { None } else { stsd.get(12..16).map(|s| s.try_into().unwrap()) };
    let (timescale, duration) = header_time(child(mdia, b"mdhd")?)?;
    Ok(Track { id, handler, codec, timescale, duration, tkhd })
}

/// Sum of the sample durations of `track_id` over the `moof` payloads (fragmented MP4, as written by
/// `MediaRecorder` in browsers), in the track's timescale.
pub fn fragmented_duration<'a>(moofs: impl IntoIterator<Item = &'a [u8]>, track_id: u32, trex_default: u32) -> Result<u64, Malformed> {
    let mut total = 0u64;
    for moof in moofs {
        for (_, traf) in children(moof)?.iter().filter(|(k, _)| k == b"traf") {
            let parts = children(traf)?;
            let tfhd = find(&parts, b"tfhd").ok_or(Malformed)?;
            let flags = be_u32(tfhd, 0)? & 0x00FF_FFFF;
            if be_u32(tfhd, 4)? != track_id {
                continue;
            }
            // Optional fields after track_ID, in order: base data offset (8), sample description index (4),
            // default sample duration (4).
            let mut at = 8;
            if flags & 0x01 != 0 {
                at += 8;
            }
            if flags & 0x02 != 0 {
                at += 4;
            }
            let default_duration = if flags & 0x08 != 0 { be_u32(tfhd, at)? } else { trex_default };
            for (_, trun) in parts.iter().filter(|(k, _)| k == b"trun") {
                let flags = be_u32(trun, 0)? & 0x00FF_FFFF;
                let count = be_u32(trun, 4)? as usize;
                let mut at = 8;
                if flags & 0x001 != 0 {
                    at += 4; // data offset
                }
                if flags & 0x004 != 0 {
                    at += 4; // first sample flags
                }
                if flags & 0x100 == 0 {
                    total = total.saturating_add((default_duration as u64).saturating_mul(count as u64));
                    continue;
                }
                // Per sample, in order and when present: duration, size, flags, composition offset.
                let per_sample = [0x100, 0x200, 0x400, 0x800].iter().filter(|f| flags & **f != 0).count() * 4;
                for i in 0..count {
                    total = total.saturating_add(be_u32(trun, at + i * per_sample)? as u64);
                }
            }
        }
    }
    Ok(total)
}

/// The default sample duration of `track_id` in `moov`'s `mvex`/`trex`, 0 without one.
pub fn trex_default_duration(moov: &Boxes<'_>, track_id: u32) -> Result<u32, Malformed> {
    match find(moov, b"mvex") {
        Some(mvex) => Ok(children(mvex)?
            .iter()
            .filter(|(k, _)| k == b"trex")
            .find(|(_, t)| be_u32(t, 4).ok() == Some(track_id))
            .map(|(_, t)| be_u32(t, 12))
            .transpose()?
            .unwrap_or(0)),
        None => Ok(0),
    }
}

/// Milliseconds of `track` in `moov`: the track's own duration, else the movie's, else the sum of its fragments.
/// 0 when none is known.
pub fn duration_ms<'a>(moov: &Boxes<'a>, track: &Track<'_>, moofs: impl IntoIterator<Item = &'a [u8]>) -> Result<u64, Malformed> {
    let (movie_scale, movie_duration) = header_time(find(moov, b"mvhd").ok_or(Malformed)?)?;
    let (scale, duration) = if track.duration > 0 {
        (track.timescale, track.duration)
    } else if movie_duration > 0 {
        (movie_scale, movie_duration)
    } else {
        (track.timescale, fragmented_duration(moofs, track.id, trex_default_duration(moov, track.id)?)?)
    };
    if scale == 0 {
        return Ok(0);
    }
    Ok(duration.saturating_mul(1000) / scale as u64)
}

/// A box with a 32-bit size, for the unit tests of this module and of `audio` and `video`.
#[cfg(test)]
pub fn bx(kind: &[u8; 4], payload: &[u8]) -> Vec<u8> {
    let mut out = ((payload.len() + 8) as u32).to_be_bytes().to_vec();
    out.extend_from_slice(kind);
    out.extend_from_slice(payload);
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn children_reject_overlong_boxes() {
        let mut data = bx(b"free", &[1, 2, 3]);
        assert_eq!(children(&data).unwrap(), vec![(*b"free", &[1u8, 2, 3][..])]);
        data[3] = 50;
        assert_eq!(children(&data), Err(Malformed));
        // A size below its own header.
        assert_eq!(children(&[0, 0, 0, 4, b'f', b'r', b'e', b'e']), Err(Malformed));
    }

    #[test]
    fn size_zero_runs_to_the_end_and_size_one_is_64_bits() {
        let data = [0, 0, 0, 0, b'm', b'd', b'a', b't', 9, 9];
        assert_eq!(children(&data).unwrap(), vec![(*b"mdat", &[9u8, 9][..])]);
        let mut large = vec![0, 0, 0, 1, b'm', b'd', b'a', b't', 0, 0, 0, 0, 0, 0, 0, 18];
        large.extend([7, 7]);
        assert_eq!(children(&large).unwrap(), vec![(*b"mdat", &[7u8, 7][..])]);
    }
}
