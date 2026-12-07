use std::io::Cursor;

use image::{
    codecs::{gif::GifDecoder, jpeg::JpegEncoder, webp::WebPDecoder},
    imageops::FilterType,
    metadata::Orientation,
    AnimationDecoder, DynamicImage, Frames, ImageDecoder, ImageFormat, ImageReader, Limits,
};

pub const MAX_SIDE_MESSAGE: u32 = 2048;
pub const THUMB_SIDE_MESSAGE: u32 = 400;
pub const MAX_SIDE_AVATAR: u32 = 1024;
pub const THUMB_SIDE_AVATAR: u32 = 200;
pub const MAX_SIDE_BANNER: u32 = 1600;
pub const JPEG_QUALITY: u8 = 85;
/// Rejects decompression bombs before allocating.
pub const MAX_INPUT_SIDE: u32 = 16_000;
/// Link preview images come from any web page, fetched on a member's behalf: stricter input limits.
pub const MAX_INPUT_SIDE_LINK_PREVIEW: u32 = 4096;
pub const MAX_ALLOC_LINK_PREVIEW: u64 = 64 * 1024 * 1024;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Purpose {
    Message,
    Avatar,
    /// A Bijou's banner: a still photo like `Avatar` (square thumb), but a wider full image.
    Banner,
    /// A link preview's `og:image`: output like `Message`, stricter input limits. Never from an upload.
    LinkPreview,
}

impl Purpose {
    pub fn parse(s: &str) -> Option<Self> {
        match s {
            "message" => Some(Purpose::Message),
            "avatar" => Some(Purpose::Avatar),
            "banner" => Some(Purpose::Banner),
            _ => None,
        }
    }
}

#[derive(Debug)]
pub struct Processed {
    pub full: Vec<u8>,
    pub thumb: Vec<u8>,
    pub width: u32,
    pub height: u32,
}

#[derive(Debug, PartialEq, Eq)]
pub enum ProcessError {
    /// Not JPEG, PNG, GIF or WebP (HEIC included: the client converts before upload).
    Unsupported,
    /// Looked like an image but could not be decoded.
    Invalid,
    /// An animated image over a limit of `AnimatedLimits` (side, frames, pixels): 400 `media_invalid`.
    AnimatedTooLarge,
    /// An animated image over `AnimatedLimits::max_bytes`: 413 `media_too_large`.
    AnimatedTooHeavy,
}

fn encode_jpeg(img: &DynamicImage) -> Result<Vec<u8>, ProcessError> {
    let mut out = Vec::new();
    let mut enc = JpegEncoder::new_with_quality(&mut out, JPEG_QUALITY);
    enc.encode_image(&img.to_rgb8()).map_err(|_| ProcessError::Invalid)?;
    Ok(out)
}

/// Downscale so the longest side is at most `max`, never upscale.
fn fit(img: &DynamicImage, max: u32) -> DynamicImage {
    if img.width() <= max && img.height() <= max {
        img.clone()
    } else {
        img.resize(max, max, FilterType::Lanczos3)
    }
}

/// Decodes, applies EXIF orientation, re-encodes as JPEG. Re-encoding drops every
/// metadata segment (EXIF, GPS, XMP, ICC). A GIF or a WebP is read as its first frame.
pub fn process_image(bytes: &[u8], purpose: Purpose) -> Result<Processed, ProcessError> {
    let mut reader = ImageReader::new(Cursor::new(bytes)).with_guessed_format().map_err(|_| ProcessError::Invalid)?;
    match reader.format() {
        Some(ImageFormat::Jpeg | ImageFormat::Png | ImageFormat::Gif | ImageFormat::WebP) => {}
        _ => return Err(ProcessError::Unsupported),
    }
    let mut limits = Limits::default();
    let max_input_side = match purpose {
        Purpose::LinkPreview => {
            limits.max_alloc = Some(MAX_ALLOC_LINK_PREVIEW);
            MAX_INPUT_SIDE_LINK_PREVIEW
        }
        Purpose::Message | Purpose::Avatar | Purpose::Banner => MAX_INPUT_SIDE,
    };
    limits.max_image_width = Some(max_input_side);
    limits.max_image_height = Some(max_input_side);
    reader.limits(limits);
    let mut decoder = reader.into_decoder().map_err(|_| ProcessError::Invalid)?;
    let orientation = decoder.orientation().unwrap_or(Orientation::NoTransforms);
    let mut img = DynamicImage::from_decoder(decoder).map_err(|_| ProcessError::Invalid)?;
    img.apply_orientation(orientation);

    let (max_side, thumb_side) = match purpose {
        Purpose::Message | Purpose::LinkPreview => (MAX_SIDE_MESSAGE, THUMB_SIDE_MESSAGE),
        Purpose::Avatar => (MAX_SIDE_AVATAR, THUMB_SIDE_AVATAR),
        Purpose::Banner => (MAX_SIDE_BANNER, THUMB_SIDE_AVATAR),
    };
    let full = fit(&img, max_side);
    let thumb = match purpose {
        Purpose::Message | Purpose::LinkPreview => fit(&img, thumb_side),
        Purpose::Avatar | Purpose::Banner => img.resize_to_fill(thumb_side, thumb_side, FilterType::Lanczos3),
    };
    Ok(Processed { width: full.width(), height: full.height(), full: encode_jpeg(&full)?, thumb: encode_jpeg(&thumb)? })
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum AnimatedFormat {
    Gif,
    WebP,
}

impl AnimatedFormat {
    pub fn mime(self) -> &'static str {
        match self {
            AnimatedFormat::Gif => "image/gif",
            AnimatedFormat::WebP => "image/webp",
        }
    }

    /// Extension of the stored file (`media::image_keys`).
    pub fn extension(self) -> &'static str {
        match self {
            AnimatedFormat::Gif => "gif",
            AnimatedFormat::WebP => "webp",
        }
    }
}

/// Bounds on an animated image (spec « Vérification d'un fichier animé »). `AnimatedLimits::DEFAULT` in
/// production; unit tests use smaller ones.
#[derive(Debug, Clone, Copy)]
pub struct AnimatedLimits {
    pub max_bytes: usize,
    pub max_side: u32,
    pub max_frames: usize,
    /// width × height × frames.
    pub max_pixels: u64,
}

impl AnimatedLimits {
    pub const DEFAULT: AnimatedLimits =
        AnimatedLimits { max_bytes: 15_000_000, max_side: 1024, max_frames: 500, max_pixels: 400_000_000 };
}

/// An animated GIF or WebP, checked: the file is kept as uploaded, metadata removed; only the thumbnail is made.
#[derive(Debug)]
pub struct Animated {
    pub format: AnimatedFormat,
    pub width: u32,
    pub height: u32,
    pub frames: usize,
    /// The file to store: as uploaded, its metadata removed (`strip_metadata`).
    pub full: Vec<u8>,
    /// The first frame, JPEG, longest side `THUMB_SIDE_MESSAGE` (never upscaled).
    pub thumb: Vec<u8>,
}

/// What a message photo becomes: a JPEG (still image) or the file as uploaded (animated).
#[derive(Debug)]
pub enum MessageImage {
    Still(Processed),
    Animated(Animated),
}

/// The frames of a GIF, or of a WebP that has an animation, with the canvas size; None for anything else.
fn animation_frames(bytes: &[u8], max_side: u32) -> Result<Option<(AnimatedFormat, u32, u32, Frames<'_>)>, ProcessError> {
    let format = ImageReader::new(Cursor::new(bytes)).with_guessed_format().map_err(|_| ProcessError::Invalid)?.format();
    let mut limits = Limits::default();
    limits.max_image_width = Some(max_side);
    limits.max_image_height = Some(max_side);
    let too_large = |(w, h): (u32, u32)| w > max_side || h > max_side;
    match format {
        Some(ImageFormat::Gif) => {
            let mut decoder = GifDecoder::new(Cursor::new(bytes)).map_err(|_| ProcessError::Invalid)?;
            let (width, height) = decoder.dimensions();
            // A canvas past the limit is never decoded: the blocks are counted, not the pixels.
            if too_large((width, height)) {
                return match gif_has_two_frames(bytes)? {
                    true => Err(ProcessError::AnimatedTooLarge),
                    false => Ok(None),
                };
            }
            // The side limit is raised by `check_animated` once a second frame exists: a still GIF is a photo.
            // The GIF decoder starts without limits: a frame declaring more than the canvas must not be allocated.
            limits.max_image_width = Some(max_side.max(width));
            limits.max_image_height = Some(max_side.max(height));
            decoder.set_limits(limits).map_err(|_| ProcessError::Invalid)?;
            Ok(Some((AnimatedFormat::Gif, width, height, decoder.into_frames())))
        }
        Some(ImageFormat::WebP) => {
            let decoder = WebPDecoder::new(Cursor::new(bytes)).map_err(|_| ProcessError::Invalid)?;
            if !decoder.has_animation() {
                return Ok(None);
            }
            let (width, height) = decoder.dimensions();
            if too_large((width, height)) {
                return Err(ProcessError::AnimatedTooLarge);
            }
            Ok(Some((AnimatedFormat::WebP, width, height, decoder.into_frames())))
        }
        _ => Ok(None),
    }
}

/// Checks an animated GIF or WebP: every frame is decoded, one at a time, within `limits`. `Ok(None)`: not an
/// animation (another format, a still WebP, or a single frame), to be processed as a photo.
pub fn check_animated(bytes: &[u8], limits: &AnimatedLimits) -> Result<Option<Animated>, ProcessError> {
    let Some((format, width, height, frames)) = animation_frames(bytes, limits.max_side)? else { return Ok(None) };
    if width == 0 || height == 0 {
        return Err(ProcessError::Invalid);
    }
    let per_frame = u64::from(width) * u64::from(height);
    let mut first = None;
    let mut count = 0usize;
    for frame in frames {
        let frame = frame.map_err(|_| ProcessError::Invalid)?;
        count += 1;
        // Known to be an animation from the second frame on: only then is the 15 MB limit its own.
        if count == 2 {
            if width > limits.max_side || height > limits.max_side {
                return Err(ProcessError::AnimatedTooLarge);
            }
            if bytes.len() > limits.max_bytes {
                return Err(ProcessError::AnimatedTooHeavy);
            }
        }
        if count > limits.max_frames || per_frame * count as u64 > limits.max_pixels {
            return Err(ProcessError::AnimatedTooLarge);
        }
        if first.is_none() {
            first = Some(frame.into_buffer());
        }
    }
    let Some(first) = first else { return Err(ProcessError::Invalid) };
    if count < 2 {
        return Ok(None);
    }
    let thumb = encode_jpeg(&fit(&DynamicImage::ImageRgba8(first), THUMB_SIDE_MESSAGE))?;
    Ok(Some(Animated { format, width, height, frames: count, full: strip_metadata(format, bytes)?, thumb }))
}

/// Removes metadata from an animated GIF or WebP without re-encoding a frame: a stored animation must not
/// leak more than a photo (camera data, position). Every other byte is copied as is.
pub fn strip_metadata(format: AnimatedFormat, bytes: &[u8]) -> Result<Vec<u8>, ProcessError> {
    match format {
        AnimatedFormat::Gif => strip_gif(bytes),
        AnimatedFormat::WebP => strip_webp(bytes),
    }
}

/// WebP (RIFF): drops the `EXIF` and `XMP ` chunks and clears their flags in `VP8X`; keeps every other chunk
/// (`ICCP`, `ANIM`, `ANMF`, `ALPH`, `VP8 `, `VP8L`, unknown ones). Bytes after the RIFF size are dropped.
fn strip_webp(b: &[u8]) -> Result<Vec<u8>, ProcessError> {
    if b.len() < 12 || &b[..4] != b"RIFF" || &b[8..12] != b"WEBP" {
        return Err(ProcessError::Invalid);
    }
    let riff_end = 8 + u32::from_le_bytes([b[4], b[5], b[6], b[7]]) as usize;
    if riff_end < 12 || riff_end > b.len() {
        return Err(ProcessError::Invalid);
    }
    let mut out = b[..12].to_vec();
    let mut pos = 12;
    while pos < riff_end {
        let header = b.get(pos..pos + 8).filter(|_| pos + 8 <= riff_end).ok_or(ProcessError::Invalid)?;
        let size = u32::from_le_bytes([header[4], header[5], header[6], header[7]]) as usize;
        // A chunk's payload is padded to an even length.
        let end = pos + 8 + size + (size & 1);
        if end > riff_end {
            return Err(ProcessError::Invalid);
        }
        match &header[..4] {
            b"EXIF" | b"XMP " => {}
            fourcc => {
                let start = out.len();
                out.extend_from_slice(&b[pos..end]);
                if fourcc == b"VP8X" && size >= 1 {
                    // First flags byte: bit 3 EXIF, bit 2 XMP.
                    out[start + 8] &= !(0x08 | 0x04);
                }
            }
        }
        pos = end;
    }
    let riff_size = u32::try_from(out.len() - 8).map_err(|_| ProcessError::Invalid)?;
    out[4..8].copy_from_slice(&riff_size.to_le_bytes());
    Ok(out)
}

/// Size of a GIF colour table announced by a packed byte (bit 7 set: 3·2^(N+1) bytes), else 0.
fn gif_color_table(packed: u8) -> usize {
    if packed & 0x80 != 0 {
        3 << ((packed & 0x07) + 1)
    } else {
        0
    }
}

/// End of the GIF data sub-blocks starting at `pos` (each a length byte then its bytes, a 0 byte last).
fn gif_sub_blocks_end(b: &[u8], mut pos: usize) -> Result<usize, ProcessError> {
    loop {
        let len = *b.get(pos).ok_or(ProcessError::Invalid)? as usize;
        pos += 1 + len;
        if len == 0 {
            return Ok(pos);
        }
        if pos > b.len() {
            return Err(ProcessError::Invalid);
        }
    }
}

/// GIF: drops comment extensions and application extensions other than the loop count (`NETSCAPE2.0`,
/// `ANIMEXTS1.0`); graphic control, plain text and image data are copied byte for byte. Bytes after the
/// trailer are dropped; a file ending right after a block gets its missing trailer.
fn strip_gif(b: &[u8]) -> Result<Vec<u8>, ProcessError> {
    if b.len() < 13 || !(b.starts_with(b"GIF87a") || b.starts_with(b"GIF89a")) {
        return Err(ProcessError::Invalid);
    }
    let mut pos = 13 + gif_color_table(b[10]);
    let mut out = b.get(..pos).ok_or(ProcessError::Invalid)?.to_vec();
    loop {
        let Some(&introducer) = b.get(pos) else {
            out.push(0x3B);
            return Ok(out);
        };
        let end = match introducer {
            0x3B => {
                out.push(0x3B);
                return Ok(out);
            }
            // Image descriptor (10 bytes), local colour table, LZW minimum code size, data sub-blocks.
            0x2C => {
                let packed = *b.get(pos + 9).ok_or(ProcessError::Invalid)?;
                gif_sub_blocks_end(b, pos + 10 + gif_color_table(packed) + 1)?
            }
            // Extension: label, then sub-blocks (an application extension's first one is its identifier).
            0x21 => {
                let label = *b.get(pos + 1).ok_or(ProcessError::Invalid)?;
                let end = gif_sub_blocks_end(b, pos + 2)?;
                let keep = match label {
                    0xFE => false,
                    0xFF => matches!(b.get(pos + 2..pos + 14), Some(id) if id == b"\x0bNETSCAPE2.0" || id == b"\x0bANIMEXTS1.0"),
                    _ => true,
                };
                if !keep {
                    pos = end;
                    continue;
                }
                end
            }
            _ => return Err(ProcessError::Invalid),
        };
        out.extend_from_slice(&b[pos..end]);
        pos = end;
    }
}

/// Walks the blocks of a GIF, without decoding any: true as soon as a second image descriptor is met.
fn gif_has_two_frames(b: &[u8]) -> Result<bool, ProcessError> {
    if b.len() < 13 || !(b.starts_with(b"GIF87a") || b.starts_with(b"GIF89a")) {
        return Err(ProcessError::Invalid);
    }
    let mut pos = 13 + gif_color_table(b[10]);
    let mut frames = 0;
    loop {
        match b.get(pos) {
            None | Some(0x3B) => return Ok(false),
            Some(0x2C) => {
                frames += 1;
                if frames == 2 {
                    return Ok(true);
                }
                let packed = *b.get(pos + 9).ok_or(ProcessError::Invalid)?;
                pos = gif_sub_blocks_end(b, pos + 10 + gif_color_table(packed) + 1)?;
            }
            Some(0x21) => pos = gif_sub_blocks_end(b, pos + 2)?,
            Some(_) => return Err(ProcessError::Invalid),
        }
    }
}

/// A message photo (`POST /media` purpose=message or gif): an animated GIF or WebP is kept, anything else
/// goes through `process_image`.
pub fn process_message_image(bytes: &[u8], limits: &AnimatedLimits) -> Result<MessageImage, ProcessError> {
    match check_animated(bytes, limits)? {
        Some(animated) => Ok(MessageImage::Animated(animated)),
        None => process_image(bytes, Purpose::Message).map(MessageImage::Still),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use image::{
        codecs::gif::{GifEncoder, Repeat},
        Delay, Frame, GenericImageView, Rgba, RgbaImage, RgbImage,
    };

    /// An animated GIF of `frames` frames, `w`×`h`: the first one red, the others blue.
    fn gif(w: u32, h: u32, frames: usize) -> Vec<u8> {
        let mut out = Vec::new();
        {
            let mut enc = GifEncoder::new(&mut out);
            enc.set_repeat(Repeat::Infinite).unwrap();
            let all = (0..frames).map(|i| {
                let color = if i == 0 { Rgba([255, 0, 0, 255]) } else { Rgba([0, 0, 255, 255]) };
                Frame::from_parts(RgbaImage::from_pixel(w, h, color), 0, 0, Delay::from_numer_denom_ms(100, 1))
            });
            enc.encode_frames(all).unwrap();
        }
        out
    }

    /// 32×24, 2 frames (red, then blue), lossless: see server/tests/fixtures/anim-2f.webp.
    const ANIMATED_WEBP: &[u8] = include_bytes!("../../tests/fixtures/anim-2f.webp");
    /// 32×24, red, one frame, lossless.
    const STILL_WEBP: &[u8] = include_bytes!("../../tests/fixtures/still.webp");

    fn first_pixel(jpeg: &[u8]) -> [u8; 3] {
        image::load_from_memory_with_format(jpeg, ImageFormat::Jpeg).unwrap().to_rgb8().get_pixel(2, 2).0
    }

    fn png(w: u32, h: u32) -> Vec<u8> {
        let mut out = Vec::new();
        DynamicImage::ImageRgb8(RgbImage::new(w, h)).write_to(&mut Cursor::new(&mut out), ImageFormat::Png).unwrap();
        out
    }

    #[test]
    fn landscape_is_capped_at_2048_and_thumb_at_400() {
        let p = process_image(&png(4096, 1024), Purpose::Message).unwrap();
        assert_eq!((p.width, p.height), (2048, 512));
        let thumb = image::load_from_memory(&p.thumb).unwrap();
        assert_eq!(thumb.dimensions(), (400, 100));
    }

    #[test]
    fn portrait_caps_height() {
        let p = process_image(&png(1000, 3000), Purpose::Message).unwrap();
        assert_eq!((p.width, p.height), (683, 2048));
    }

    #[test]
    fn avatar_thumb_is_square() {
        let p = process_image(&png(900, 300), Purpose::Avatar).unwrap();
        assert_eq!(image::load_from_memory(&p.thumb).unwrap().dimensions(), (200, 200));
        assert_eq!((p.width, p.height), (900, 300));
    }

    #[test]
    fn banner_is_capped_at_1600_with_a_square_thumb() {
        let p = process_image(&png(3000, 1000), Purpose::Banner).unwrap();
        assert_eq!((p.width, p.height), (1600, 533));
        assert_eq!(image::load_from_memory(&p.thumb).unwrap().dimensions(), (200, 200));
    }

    #[test]
    fn unsupported_and_invalid() {
        assert_eq!(process_image(b"GIF89a....", Purpose::Message).unwrap_err(), ProcessError::Invalid);
        assert_eq!(process_image(b"hello", Purpose::Message).unwrap_err(), ProcessError::Unsupported);
        let mut broken = png(10, 10);
        broken.truncate(30);
        assert_eq!(process_image(&broken, Purpose::Message).unwrap_err(), ProcessError::Invalid);
    }

    #[test]
    fn link_preview_input_is_capped_at_4096() {
        // Accepted from an upload, refused from a web page.
        assert!(process_image(&png(5000, 10), Purpose::Message).is_ok());
        assert_eq!(process_image(&png(5000, 10), Purpose::LinkPreview).unwrap_err(), ProcessError::Invalid);
        assert_eq!(process_image(&png(10, 5000), Purpose::LinkPreview).unwrap_err(), ProcessError::Invalid);
        let p = process_image(&png(4096, 1024), Purpose::LinkPreview).unwrap();
        assert_eq!((p.width, p.height), (2048, 512));
    }

    #[test]
    fn link_preview_rejects_a_declared_5000_square() {
        // Only the header: the limit applies before any pixel is read.
        let header = declared_png(5000, 5000);
        assert_eq!(process_image(&header, Purpose::LinkPreview).unwrap_err(), ProcessError::Invalid);
    }

    /// A PNG signature and IHDR chunk declaring `w`x`h` RGB, no pixel data.
    fn declared_png(w: u32, h: u32) -> Vec<u8> {
        let mut out = Vec::new();
        DynamicImage::ImageRgb8(RgbImage::new(1, 1)).write_to(&mut Cursor::new(&mut out), ImageFormat::Png).unwrap();
        // Signature (8) + length (4) + "IHDR" (4) + width/height at 16..24; CRC at 29..33.
        out[16..20].copy_from_slice(&w.to_be_bytes());
        out[20..24].copy_from_slice(&h.to_be_bytes());
        let crc = crc32(&out[12..29]);
        out[29..33].copy_from_slice(&crc.to_be_bytes());
        out
    }

    fn crc32(bytes: &[u8]) -> u32 {
        let mut crc = 0xFFFF_FFFFu32;
        for &b in bytes {
            crc ^= b as u32;
            for _ in 0..8 {
                crc = if crc & 1 != 0 { (crc >> 1) ^ 0xEDB8_8320 } else { crc >> 1 };
            }
        }
        !crc
    }

    #[test]
    fn output_is_jpeg() {
        let p = process_image(&png(20, 20), Purpose::Message).unwrap();
        assert_eq!(&p.full[..2], &[0xFF, 0xD8]);
        assert_eq!(&p.thumb[..2], &[0xFF, 0xD8]);
    }

    #[test]
    fn animated_gif_and_webp_are_kept() {
        let bytes = gif(64, 48, 3);
        let MessageImage::Animated(a) = process_message_image(&bytes, &AnimatedLimits::DEFAULT).unwrap() else { panic!("still") };
        assert_eq!((a.format, a.width, a.height, a.frames), (AnimatedFormat::Gif, 64, 48, 3));
        let MessageImage::Animated(a) = process_message_image(ANIMATED_WEBP, &AnimatedLimits::DEFAULT).unwrap() else { panic!("still") };
        assert_eq!((a.format, a.width, a.height, a.frames), (AnimatedFormat::WebP, 32, 24, 2));
        assert_eq!((a.format.mime(), a.format.extension()), ("image/webp", "webp"));
    }

    #[test]
    fn the_thumbnail_is_the_first_frame_in_jpeg() {
        let a = check_animated(&gif(64, 48, 3), &AnimatedLimits::DEFAULT).unwrap().unwrap();
        assert_eq!(&a.thumb[..2], &[0xFF, 0xD8]);
        let [r, _, b] = first_pixel(&a.thumb);
        assert!(r > 200 && b < 60, "red first frame, got {r} {b}");
        let a = check_animated(ANIMATED_WEBP, &AnimatedLimits::DEFAULT).unwrap().unwrap();
        let [r, _, b] = first_pixel(&a.thumb);
        assert!(r > 200 && b < 60, "red first frame, got {r} {b}");
        let big = check_animated(&gif(1000, 500, 2), &AnimatedLimits::DEFAULT).unwrap().unwrap();
        assert_eq!(image::load_from_memory(&big.thumb).unwrap().dimensions(), (400, 200));
    }

    #[test]
    fn still_gif_and_webp_become_jpeg() {
        for bytes in [gif(40, 30, 1), STILL_WEBP.to_vec()] {
            let MessageImage::Still(p) = process_message_image(&bytes, &AnimatedLimits::DEFAULT).unwrap() else { panic!("animated") };
            assert_eq!(&p.full[..2], &[0xFF, 0xD8]);
        }
        // An avatar is always a still JPEG, even from an animation (its first frame).
        let p = process_image(&gif(300, 300, 3), Purpose::Avatar).unwrap();
        assert_eq!(image::load_from_memory(&p.thumb).unwrap().dimensions(), (200, 200));
        let [r, _, b] = first_pixel(&p.full);
        assert!(r > 200 && b < 60);
    }

    /// A GIF header declaring `w`×`h`, then `frames` 1×1 frames (no pixel is allocated by anyone).
    fn huge_canvas_gif(w: u16, h: u16, frames: usize) -> Vec<u8> {
        let mut g = b"GIF89a".to_vec();
        g.extend_from_slice(&w.to_le_bytes());
        g.extend_from_slice(&h.to_le_bytes());
        g.extend_from_slice(&[0x00, 0, 0]); // no global colour table
        for _ in 0..frames {
            g.extend_from_slice(&[0x2C, 0, 0, 0, 0, 1, 0, 1, 0, 0x00]); // descriptor 1×1, no local table
            g.extend_from_slice(&[0x02, 0x02, 0x44, 0x01, 0x00]); // LZW min size 2, one sub-block
        }
        g.push(0x3B);
        g
    }

    #[test]
    fn a_huge_canvas_is_refused_by_counting_frames_not_decoding() {
        let two = huge_canvas_gif(11_000, 11_000, 2);
        assert_eq!(check_animated(&two, &AnimatedLimits::DEFAULT).unwrap_err(), ProcessError::AnimatedTooLarge);
        // A single frame is a photo: left to process_image and its own limits.
        let one = huge_canvas_gif(11_000, 11_000, 1);
        assert!(check_animated(&one, &AnimatedLimits::DEFAULT).unwrap().is_none());
        assert_eq!(process_image(&one, Purpose::Message).unwrap_err(), ProcessError::Invalid);
        // No frame at all: the decoder refuses it before any walk.
        assert_eq!(check_animated(&huge_canvas_gif(11_000, 11_000, 0), &AnimatedLimits::DEFAULT).unwrap_err(), ProcessError::Invalid);
    }

    #[test]
    fn animated_limits() {
        let side = check_animated(&gif(1025, 10, 2), &AnimatedLimits::DEFAULT).unwrap_err();
        assert_eq!(side, ProcessError::AnimatedTooLarge);
        assert!(check_animated(&gif(1024, 10, 2), &AnimatedLimits::DEFAULT).unwrap().is_some());
        // A still GIF is a photo, whatever its side.
        let still = gif(1025, 10, 1);
        assert!(check_animated(&still, &AnimatedLimits::DEFAULT).unwrap().is_none());
        let MessageImage::Still(p) = process_message_image(&still, &AnimatedLimits::DEFAULT).unwrap() else { panic!("animated") };
        assert_eq!(&p.full[..2], &[0xFF, 0xD8]);
        assert_eq!(check_animated(&gif(2, 2, 501), &AnimatedLimits::DEFAULT).unwrap_err(), ProcessError::AnimatedTooLarge);
        assert_eq!(check_animated(&gif(2, 2, 500), &AnimatedLimits::DEFAULT).unwrap().unwrap().frames, 500);
        // Pixels: 64×48×3 = 9216.
        let small = AnimatedLimits { max_pixels: 9215, ..AnimatedLimits::DEFAULT };
        assert_eq!(check_animated(&gif(64, 48, 3), &small).unwrap_err(), ProcessError::AnimatedTooLarge);
        let exact = AnimatedLimits { max_pixels: 9216, ..AnimatedLimits::DEFAULT };
        assert!(check_animated(&gif(64, 48, 3), &exact).unwrap().is_some());
        // Bytes: only an animation is held to it (a still GIF that big is a photo).
        let bytes = gif(64, 48, 3);
        let light = AnimatedLimits { max_bytes: bytes.len() - 1, ..AnimatedLimits::DEFAULT };
        assert_eq!(check_animated(&bytes, &light).unwrap_err(), ProcessError::AnimatedTooHeavy);
        assert!(check_animated(&gif(64, 48, 1), &light).unwrap().is_none());
    }

    /// The fixture with an `EXIF` chunk and an odd-length `XMP ` chunk appended, VP8X flags set to match.
    fn webp_with_metadata(exif: &[u8]) -> Vec<u8> {
        let mut out = ANIMATED_WEBP.to_vec();
        for (fourcc, payload) in [(&b"EXIF"[..], exif), (&b"XMP "[..], &b"<x:xmpmeta/>!"[..])] {
            out.extend_from_slice(fourcc);
            out.extend_from_slice(&(payload.len() as u32).to_le_bytes());
            out.extend_from_slice(payload);
            if payload.len() % 2 == 1 {
                out.push(0);
            }
        }
        let riff = (out.len() - 8) as u32;
        out[4..8].copy_from_slice(&riff.to_le_bytes());
        assert_eq!(&out[12..16], b"VP8X");
        out[20] |= 0x08 | 0x04;
        out
    }

    fn contains(haystack: &[u8], needle: &[u8]) -> bool {
        haystack.windows(needle.len()).any(|w| w == needle)
    }

    #[test]
    fn webp_metadata_is_stripped() {
        let input = webp_with_metadata(b"GPSLatitude 48.85");
        let out = strip_metadata(AnimatedFormat::WebP, &input).unwrap();
        assert!(!contains(&out, b"EXIF") && !contains(&out, b"XMP ") && !contains(&out, b"GPSLatitude"));
        assert_eq!(u32::from_le_bytes(out[4..8].try_into().unwrap()) as usize, out.len() - 8);
        assert_eq!(out[20] & 0x0C, 0, "VP8X EXIF and XMP flags cleared");
        assert_eq!(out[20] & 0x02, 0x02, "animation flag kept");
        assert_eq!(out, ANIMATED_WEBP, "back to the fixture");
        let before = check_animated(&input, &AnimatedLimits::DEFAULT).unwrap().unwrap();
        let after = check_animated(&out, &AnimatedLimits::DEFAULT).unwrap().unwrap();
        assert_eq!((after.width, after.height, after.frames), (before.width, before.height, before.frames));
        // Nothing to remove: unchanged.
        assert_eq!(strip_metadata(AnimatedFormat::WebP, ANIMATED_WEBP).unwrap(), ANIMATED_WEBP);
    }

    /// Byte offset of the first block after the header, logical screen descriptor and global colour table.
    fn gif_blocks_start(gif: &[u8]) -> usize {
        let packed = gif[10];
        13 + if packed & 0x80 != 0 { 3 << ((packed & 7) + 1) } else { 0 }
    }

    /// `gif` with a comment extension and an XMP application extension inserted before its first block.
    fn gif_with_metadata(gif: &[u8]) -> Vec<u8> {
        let at = gif_blocks_start(gif);
        let mut extra = vec![0x21, 0xFE, 11];
        extra.extend_from_slice(b"secret note");
        extra.push(0);
        extra.extend_from_slice(&[0x21, 0xFF, 11]);
        extra.extend_from_slice(b"XMP DataXMP");
        extra.push(15);
        extra.extend_from_slice(b"GPSLatitude 48.");
        extra.push(0);
        let mut out = gif[..at].to_vec();
        out.extend_from_slice(&extra);
        out.extend_from_slice(&gif[at..]);
        out
    }

    #[test]
    fn gif_metadata_is_stripped() {
        let clean = gif(16, 12, 3);
        assert!(contains(&clean, b"NETSCAPE2.0"));
        let input = gif_with_metadata(&clean);
        let out = strip_metadata(AnimatedFormat::Gif, &input).unwrap();
        assert!(!contains(&out, b"secret note") && !contains(&out, b"XMP DataXMP") && !contains(&out, b"GPSLatitude"));
        assert!(contains(&out, b"NETSCAPE2.0"), "the loop count stays");
        assert_eq!(out, clean);
        let before = check_animated(&input, &AnimatedLimits::DEFAULT).unwrap().unwrap();
        let after = check_animated(&out, &AnimatedLimits::DEFAULT).unwrap().unwrap();
        assert_eq!(after.frames, before.frames);
        assert_eq!(first_pixel(&after.thumb), first_pixel(&before.thumb));
        // Nothing to remove: unchanged.
        assert_eq!(strip_metadata(AnimatedFormat::Gif, &clean).unwrap(), clean);
    }

    #[test]
    fn stripping_refuses_malformed_files() {
        // A chunk declaring more bytes than the file holds.
        let mut webp = ANIMATED_WEBP.to_vec();
        webp[16..20].copy_from_slice(&1000u32.to_le_bytes());
        assert_eq!(strip_metadata(AnimatedFormat::WebP, &webp).unwrap_err(), ProcessError::Invalid);
        assert_eq!(strip_metadata(AnimatedFormat::WebP, b"RIFF").unwrap_err(), ProcessError::Invalid);
        // A sub-block running past the end.
        let mut cut = gif_with_metadata(&gif(16, 12, 2));
        cut.truncate(gif_blocks_start(&cut) + 5);
        assert_eq!(strip_metadata(AnimatedFormat::Gif, &cut).unwrap_err(), ProcessError::Invalid);
        assert_eq!(strip_metadata(AnimatedFormat::Gif, b"GIF89a").unwrap_err(), ProcessError::Invalid);
    }

    #[test]
    fn a_checked_animation_holds_its_stripped_file() {
        let MessageImage::Animated(a) = process_message_image(&webp_with_metadata(b"GPSLatitude"), &AnimatedLimits::DEFAULT).unwrap() else {
            panic!("still")
        };
        assert_eq!(a.full, ANIMATED_WEBP);
    }

    #[test]
    fn truncated_or_trapped_animations_are_refused() {
        let mut cut = gif(64, 48, 3);
        cut.truncate(cut.len() - 10);
        assert_eq!(check_animated(&cut, &AnimatedLimits::DEFAULT).unwrap_err(), ProcessError::Invalid);
        let mut cut = ANIMATED_WEBP.to_vec();
        cut.truncate(cut.len() - 20);
        assert_eq!(check_animated(&cut, &AnimatedLimits::DEFAULT).unwrap_err(), ProcessError::Invalid);
        // A frame declaring 60000×60000 inside a 2×2 canvas: refused, nothing that big is allocated.
        let mut trap = gif(2, 2, 2);
        // The first image descriptor follows the first graphic control extension (8 bytes).
        let at = trap.windows(3).position(|w| w == [0x21, 0xF9, 0x04]).unwrap() + 8;
        assert_eq!(trap[at], 0x2C);
        trap[at + 5..at + 7].copy_from_slice(&60000u16.to_le_bytes());
        trap[at + 7..at + 9].copy_from_slice(&60000u16.to_le_bytes());
        assert_eq!(check_animated(&trap, &AnimatedLimits::DEFAULT).unwrap_err(), ProcessError::Invalid);
    }
}
