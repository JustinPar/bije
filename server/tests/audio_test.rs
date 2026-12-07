mod common;

use bijsender::media::audio::{format_duration, probe_m4a, AudioError};
use common::with_duration_secs;

const VOICE: &[u8] = include_bytes!("fixtures/voice-2s.m4a");
const FRAGMENTED: &[u8] = include_bytes!("fixtures/voice-2s-fragmented.m4a");

fn replace_first(bytes: &[u8], from: &[u8; 4], to: &[u8; 4]) -> Vec<u8> {
    let mut out = bytes.to_vec();
    let at = out.windows(4).position(|w| w == from).unwrap();
    out[at..at + 4].copy_from_slice(to);
    out
}

#[test]
fn reads_the_duration_of_a_plain_m4a() {
    let ms = probe_m4a(VOICE).unwrap();
    assert!((1500..=3000).contains(&ms), "{ms}");
}

#[test]
fn reads_the_duration_of_a_fragmented_m4a_from_its_samples() {
    let plain = probe_m4a(VOICE).unwrap();
    let fragmented = probe_m4a(FRAGMENTED).unwrap();
    assert!(plain.abs_diff(fragmented) <= 100, "{plain} vs {fragmented}");
}

#[test]
fn five_minutes_five_is_the_limit() {
    assert_eq!(probe_m4a(&with_duration_secs(VOICE, 305)), Ok(305_000));
    assert_eq!(probe_m4a(&with_duration_secs(VOICE, 306)), Err(AudioError::TooLong));
}

#[test]
fn rejects_what_is_not_aac_in_mp4() {
    assert_eq!(probe_m4a(b""), Err(AudioError::Invalid));
    assert_eq!(probe_m4a(b"hello, I am a text file"), Err(AudioError::Invalid));
    assert_eq!(probe_m4a(b"\x89PNG\r\n\x1a\n\0\0\0\rIHDR"), Err(AudioError::Invalid));
    assert_eq!(probe_m4a(&replace_first(VOICE, b"soun", b"vide")), Err(AudioError::Invalid), "not a sound track");
    assert_eq!(probe_m4a(&replace_first(VOICE, b"mp4a", b"Opus")), Err(AudioError::Invalid), "not AAC");
    assert_eq!(probe_m4a(&replace_first(VOICE, b"ftyp", b"free")), Err(AudioError::Invalid), "no ftyp first");
    assert_eq!(probe_m4a(&with_duration_secs(VOICE, 0)), Err(AudioError::Invalid), "zero length");
}

#[test]
fn truncated_files_are_invalid_never_a_panic() {
    for n in 0..VOICE.len() {
        assert_eq!(probe_m4a(&VOICE[..n]), Err(AudioError::Invalid), "cut at {n}");
    }
    // The fragmented file ends with `mfra` after `mdat`: a cut exactly before it leaves a valid
    // file. Only « never a panic » holds for every cut.
    for n in 0..FRAGMENTED.len() {
        let _ = probe_m4a(&FRAGMENTED[..n]);
    }
}

#[test]
fn durations_are_minutes_and_rounded_seconds() {
    assert_eq!(format_duration(0), "0:00");
    assert_eq!(format_duration(499), "0:00");
    assert_eq!(format_duration(500), "0:01");
    assert_eq!(format_duration(42_000), "0:42");
    assert_eq!(format_duration(59_600), "1:00");
    assert_eq!(format_duration(305_000), "5:05");
    assert_eq!(format_duration(-5), "0:00");
}

fn mp4_box(kind: &[u8; 4], parts: &[&[u8]]) -> Vec<u8> {
    let payload: Vec<u8> = parts.concat();
    let mut out = ((payload.len() + 8) as u32).to_be_bytes().to_vec();
    out.extend_from_slice(kind);
    out.extend(payload);
    out
}

fn be(n: u32) -> [u8; 4] {
    n.to_be_bytes()
}

#[test]
fn absurd_fragment_totals_are_too_long_not_an_overflow() {
    // version 0 mvhd/mdhd with duration 0: version/flags, creation, modification, timescale, duration.
    let header = |kind: &[u8; 4]| mp4_box(kind, &[&be(0), &be(0), &be(0), &be(1000), &be(0)]);
    let mut tkhd = vec![0u8; 16];
    tkhd[12..16].copy_from_slice(&be(1));
    let mut hdlr = vec![0u8; 8];
    hdlr.extend_from_slice(b"soun");
    let mp4a = mp4_box(b"mp4a", &[]);
    let stsd = mp4_box(b"stsd", &[&be(0), &be(1), &mp4a]);
    let stbl = mp4_box(b"stbl", &[&stsd]);
    let minf = mp4_box(b"minf", &[&stbl]);
    let mdia = mp4_box(b"mdia", &[&header(b"mdhd"), &mp4_box(b"hdlr", &[&hdlr]), &minf]);
    let trak = mp4_box(b"trak", &[&mp4_box(b"tkhd", &[&tkhd]), &mdia]);
    let trex = mp4_box(b"trex", &[&be(0), &be(1), &be(1), &be(1), &be(0), &be(0)]);
    let moov = mp4_box(b"moov", &[&header(b"mvhd"), &trak, &mp4_box(b"mvex", &[&trex])]);
    // tfhd flags 0x08 (default sample duration present); trun with no per-sample fields.
    let tfhd = mp4_box(b"tfhd", &[&be(0x08), &be(1), &be(u32::MAX)]);
    let trun = mp4_box(b"trun", &[&be(0), &be(u32::MAX)]);
    let moof = mp4_box(b"moof", &[&mp4_box(b"traf", &[&tfhd, &trun])]);
    let file = [
        mp4_box(b"ftyp", &[b"M4A ", &be(0)]),
        moov,
        moof.clone(),
        moof,
        mp4_box(b"mdat", &[]),
    ]
    .concat();
    assert_eq!(probe_m4a(&file), Err(AudioError::TooLong));
}
