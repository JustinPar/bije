use serde::Deserialize;

use crate::error::{AppError, AppResult};

pub const FONTS: [&str; 4] = ["default", "rounded", "serif", "monospaced"];
/// WCAG AA for normal text; the app checks the same threshold before saving.
pub const MIN_CONTRAST: f64 = 4.5;

#[derive(Debug, Deserialize, utoipa::ToSchema)]
pub struct MessageStyleReq {
    pub bubble_color: String,
    pub text_color: String,
    pub font: String,
}

#[derive(Debug, PartialEq)]
pub struct MessageStyle {
    pub bubble_color: String,
    pub text_color: String,
    pub font: String,
}

/// "#1f4fff" or "#1F4FFF" → [0x1F, 0x4F, 0xFF].
pub fn parse_hex(s: &str) -> Option<[u8; 3]> {
    let digits = s.strip_prefix('#')?;
    if digits.len() != 6 || !digits.chars().all(|c| c.is_ascii_hexdigit()) {
        return None;
    }
    let v = u32::from_str_radix(digits, 16).ok()?;
    Some([(v >> 16) as u8, (v >> 8) as u8, v as u8])
}

pub fn relative_luminance(rgb: [u8; 3]) -> f64 {
    let lin = |c: u8| {
        let c = c as f64 / 255.0;
        if c <= 0.04045 { c / 12.92 } else { ((c + 0.055) / 1.055).powf(2.4) }
    };
    0.2126 * lin(rgb[0]) + 0.7152 * lin(rgb[1]) + 0.0722 * lin(rgb[2])
}

pub fn contrast_ratio(a: [u8; 3], b: [u8; 3]) -> f64 {
    let (la, lb) = (relative_luminance(a), relative_luminance(b));
    (la.max(lb) + 0.05) / (la.min(lb) + 0.05)
}

/// Checks a requested style and normalises the colours to "#RRGGBB" uppercase.
pub fn validate(req: &MessageStyleReq) -> AppResult<MessageStyle> {
    let bubble = parse_hex(&req.bubble_color).ok_or_else(|| AppError::bad_request("bubble_color must be #RRGGBB"))?;
    let text = parse_hex(&req.text_color).ok_or_else(|| AppError::bad_request("text_color must be #RRGGBB"))?;
    if !FONTS.contains(&req.font.as_str()) {
        return Err(AppError::bad_request("unknown font"));
    }
    if contrast_ratio(bubble, text) < MIN_CONTRAST {
        return Err(AppError::bad_request("text and bubble colors are not contrasted enough"));
    }
    Ok(MessageStyle {
        bubble_color: req.bubble_color.to_ascii_uppercase(),
        text_color: req.text_color.to_ascii_uppercase(),
        font: req.font.clone(),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn req(bubble: &str, text: &str, font: &str) -> MessageStyleReq {
        MessageStyleReq { bubble_color: bubble.into(), text_color: text.into(), font: font.into() }
    }

    #[test]
    fn hex_parsing() {
        assert_eq!(parse_hex("#1f4fff"), Some([0x1F, 0x4F, 0xFF]));
        assert_eq!(parse_hex("1F4FFF"), None);
        assert_eq!(parse_hex("#1F4FF"), None);
        assert_eq!(parse_hex("#GGGGGG"), None);
        assert_eq!(parse_hex("#1F4FFF00"), None);
    }

    #[test]
    fn contrast_matches_wcag() {
        assert!((contrast_ratio([0, 0, 0], [255, 255, 255]) - 21.0).abs() < 1e-9);
        assert!(contrast_ratio([0x76, 0x76, 0x76], [255, 255, 255]) >= MIN_CONTRAST);   // 4.54
        assert!(contrast_ratio([0x77, 0x77, 0x77], [255, 255, 255]) < MIN_CONTRAST);    // 4.48
    }

    #[test]
    fn validation_normalises_and_refuses() {
        assert_eq!(
            validate(&req("#ffd60a", "#1c1c1e", "rounded")).unwrap(),
            MessageStyle { bubble_color: "#FFD60A".into(), text_color: "#1C1C1E".into(), font: "rounded".into() }
        );
        assert!(validate(&req("#777777", "#FFFFFF", "default")).is_err());
        assert!(validate(&req("#FFD60A", "#1C1C1E", "comic")).is_err());
        assert!(validate(&req("FFD60A", "#1C1C1E", "default")).is_err());
    }
}
