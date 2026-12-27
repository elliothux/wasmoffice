//! CSS color parser matching `packages/node/src/raster/path.ts`.

use crate::error::RasterError;

#[inline]
pub fn clamp_byte(value: f64) -> u8 {
    if !value.is_finite() || value <= 0.0 {
        0
    } else if value >= 255.0 {
        255
    } else {
        value.round() as u8
    }
}

fn parse_rgb_part(token: &str, full: &str) -> Result<u8, RasterError> {
    let t = token.trim();
    if let Some(pct) = t.strip_suffix('%') {
        let p: f64 = pct
            .trim()
            .parse()
            .map_err(|_| RasterError::InvalidOperation(format!("invalid color percentage: {full}")))?;
        if !p.is_finite() {
            return Err(RasterError::InvalidOperation(format!(
                "invalid color percentage: {full}"
            )));
        }
        Ok(clamp_byte((p / 100.0) * 255.0))
    } else {
        let n: f64 = t
            .parse()
            .map_err(|_| RasterError::InvalidOperation(format!("invalid color channel: {full}")))?;
        if !n.is_finite() {
            return Err(RasterError::InvalidOperation(format!(
                "invalid color channel: {full}"
            )));
        }
        Ok(clamp_byte(n))
    }
}

fn parse_alpha_part(token: &str, full: &str) -> Result<u8, RasterError> {
    let t = token.trim();
    if let Some(pct) = t.strip_suffix('%') {
        let p: f64 = pct
            .trim()
            .parse()
            .map_err(|_| RasterError::InvalidOperation(format!("invalid alpha percentage: {full}")))?;
        if !p.is_finite() {
            return Err(RasterError::InvalidOperation(format!(
                "invalid alpha percentage: {full}"
            )));
        }
        Ok(clamp_byte((p / 100.0) * 255.0))
    } else {
        let n: f64 = t
            .parse()
            .map_err(|_| RasterError::InvalidOperation(format!("invalid alpha value: {full}")))?;
        if !n.is_finite() {
            return Err(RasterError::InvalidOperation(format!(
                "invalid alpha value: {full}"
            )));
        }
        Ok(clamp_byte(n * 255.0))
    }
}

fn is_hex(s: &str) -> bool {
    !s.is_empty() && s.bytes().all(|b| b.is_ascii_hexdigit())
}

fn hex_nibble(b: u8) -> u8 {
    match b {
        b'0'..=b'9' => b - b'0',
        b'a'..=b'f' => b - b'a' + 10,
        b'A'..=b'F' => b - b'A' + 10,
        _ => 0,
    }
}

fn hex_pair(hi: u8, lo: u8) -> u8 {
    (hex_nibble(hi) << 4) | hex_nibble(lo)
}

/// Parse CSS color strings (`#rgb`, `#rgba`, `#rrggbb`, `#rrggbbaa`, bare hex,
/// `rgb()`/`rgba()`, `transparent`, and common named colors) into straight-alpha RGBA8.
pub fn parse_css_color(color: &str) -> Result<[u8; 4], RasterError> {
    let raw = color.trim();
    let lower = raw.to_ascii_lowercase();

    match lower.as_str() {
        "transparent" => return Ok([0, 0, 0, 0]),
        "black" => return Ok([0, 0, 0, 255]),
        "white" => return Ok([255, 255, 255, 255]),
        "red" => return Ok([255, 0, 0, 255]),
        "green" => return Ok([0, 128, 0, 255]),
        "lime" => return Ok([0, 255, 0, 255]),
        "blue" => return Ok([0, 0, 255, 255]),
        "yellow" => return Ok([255, 255, 0, 255]),
        "cyan" | "aqua" => return Ok([0, 255, 255, 255]),
        "magenta" | "fuchsia" => return Ok([255, 0, 255, 255]),
        "gray" | "grey" => return Ok([128, 128, 128, 255]),
        "silver" => return Ok([192, 192, 192, 255]),
        "maroon" => return Ok([128, 0, 0, 255]),
        "olive" => return Ok([128, 128, 0, 255]),
        "purple" => return Ok([128, 0, 128, 255]),
        "teal" => return Ok([0, 128, 128, 255]),
        "navy" => return Ok([0, 0, 128, 255]),
        "orange" => return Ok([255, 165, 0, 255]),
        _ => {}
    }

    let has_hash = lower.starts_with('#');
    let hex = if has_hash { &lower[1..] } else { &lower };
    if is_hex(hex) {
        let b = hex.as_bytes();
        match b.len() {
            3 => {
                return Ok([
                    hex_nibble(b[0]) * 17,
                    hex_nibble(b[1]) * 17,
                    hex_nibble(b[2]) * 17,
                    255,
                ]);
            }
            4 if has_hash => {
                return Ok([
                    hex_nibble(b[0]) * 17,
                    hex_nibble(b[1]) * 17,
                    hex_nibble(b[2]) * 17,
                    hex_nibble(b[3]) * 17,
                ]);
            }
            6 => {
                return Ok([
                    hex_pair(b[0], b[1]),
                    hex_pair(b[2], b[3]),
                    hex_pair(b[4], b[5]),
                    255,
                ]);
            }
            8 => {
                return Ok([
                    hex_pair(b[0], b[1]),
                    hex_pair(b[2], b[3]),
                    hex_pair(b[4], b[5]),
                    hex_pair(b[6], b[7]),
                ]);
            }
            _ => {}
        }
    }

    let inner = if let Some(rest) = lower.strip_prefix("rgba(") {
        rest.strip_suffix(')')
    } else if let Some(rest) = lower.strip_prefix("rgb(") {
        rest.strip_suffix(')')
    } else {
        None
    };

    if let Some(inner) = inner {
        let inner = inner.trim();
        let (rgb_parts, alpha_part): (Vec<&str>, Option<&str>) = if inner.contains(',') {
            let parts: Vec<&str> = inner.split(',').collect();
            if parts.len() != 3 && parts.len() != 4 {
                return Err(RasterError::InvalidOperation(format!(
                    "invalid CSS rgb/rgba: {color}"
                )));
            }
            (parts[..3].to_vec(), parts.get(3).copied())
        } else {
            let slash: Vec<&str> = inner.split('/').collect();
            if slash.len() > 2 {
                return Err(RasterError::InvalidOperation(format!(
                    "invalid CSS rgb/rgba: {color}"
                )));
            }
            let rgb: Vec<&str> = slash[0].split_whitespace().collect();
            if rgb.len() != 3 {
                return Err(RasterError::InvalidOperation(format!(
                    "invalid CSS rgb/rgba: {color}"
                )));
            }
            (rgb, slash.get(1).copied())
        };
        let r = parse_rgb_part(rgb_parts[0], color)?;
        let g = parse_rgb_part(rgb_parts[1], color)?;
        let b = parse_rgb_part(rgb_parts[2], color)?;
        let a = match alpha_part {
            Some(a) => parse_alpha_part(a, color)?,
            None => 255,
        };
        return Ok([r, g, b, a]);
    }

    Err(RasterError::InvalidOperation(format!(
        "unsupported CSS color: {color}"
    )))
}

#[inline]
fn lum(r: f64, g: f64, b: f64) -> f64 {
    0.3 * r + 0.59 * g + 0.11 * b
}

fn clip_color(mut r: f64, mut g: f64, mut b: f64) -> (f64, f64, f64) {
    let l = lum(r, g, b);
    let n = r.min(g).min(b);
    let x = r.max(g).max(b);
    if n < 0.0 {
        let d = l - n;
        if d > 1e-9 {
            r = l + ((r - l) * l) / d;
            g = l + ((g - l) * l) / d;
            b = l + ((b - l) * l) / d;
        }
    }
    if x > 1.0 {
        let d = x - l;
        if d > 1e-9 {
            r = l + ((r - l) * (1.0 - l)) / d;
            g = l + ((g - l) * (1.0 - l)) / d;
            b = l + ((b - l) * (1.0 - l)) / d;
        }
    }
    (r, g, b)
}

fn blend_ch(mode: crate::cursor::BlendMode, cb: f64, cs: f64) -> f64 {
    use crate::cursor::BlendMode;
    match mode {
        BlendMode::Multiply => cb * cs,
        BlendMode::Difference => (cb - cs).abs(),
        BlendMode::Darken => cb.min(cs),
        BlendMode::Overlay => {
            if cb <= 0.5 {
                2.0 * cb * cs
            } else {
                1.0 - 2.0 * (1.0 - cb) * (1.0 - cs)
            }
        }
        BlendMode::SoftLight => {
            if cs <= 0.5 {
                cb - (1.0 - 2.0 * cs) * cb * (1.0 - cb)
            } else {
                let d = if cb <= 0.25 {
                    ((16.0 * cb - 12.0) * cb + 4.0) * cb
                } else {
                    cb.max(0.0).sqrt()
                };
                cb + (2.0 * cs - 1.0) * (d - cb)
            }
        }
        BlendMode::Normal | BlendMode::Color => cs,
    }
}

pub fn blend_rgb(
    mode: crate::cursor::BlendMode,
    dr: f64,
    dg: f64,
    db: f64,
    sr: f64,
    sg: f64,
    sb: f64,
) -> (f64, f64, f64) {
    if mode == crate::cursor::BlendMode::Color {
        let d = lum(dr, dg, db) - lum(sr, sg, sb);
        return clip_color(sr + d, sg + d, sb + d);
    }
    (
        blend_ch(mode, dr, sr),
        blend_ch(mode, dg, sg),
        blend_ch(mode, db, sb),
    )
}
