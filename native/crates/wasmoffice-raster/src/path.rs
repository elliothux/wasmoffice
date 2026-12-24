//! SVG path parser (`M/m/L/l/H/h/V/v/C/c/S/s/Q/q/T/t/Z/z`), `tiny_skia::Path`
//! builders, and gradient stop interpolation helpers.

use tiny_skia::{Path, PathBuilder};

use crate::color::{clamp_byte, parse_css_color};
use crate::cursor::{GradientStop, PathSegment};
use crate::error::RasterError;

#[derive(Copy, Clone, Debug, PartialEq)]
pub struct ParsedGradientStop {
    pub position: f64,
    pub r: u8,
    pub g: u8,
    pub b: u8,
    pub a: u8,
}

/// Convert typed ODC2 `PathSegment`s into a `tiny_skia::Path`.
pub fn segments_to_skia_path(segments: &[PathSegment]) -> Option<Path> {
    if segments.is_empty() {
        return None;
    }
    let mut pb = PathBuilder::new();
    for seg in segments {
        match *seg {
            PathSegment::Move { x, y } => {
                if x.is_finite() && y.is_finite() {
                    pb.move_to(x as f32, y as f32);
                }
            }
            PathSegment::Line { x, y } => {
                if x.is_finite() && y.is_finite() {
                    pb.line_to(x as f32, y as f32);
                }
            }
            PathSegment::Cubic {
                x1,
                y1,
                x2,
                y2,
                x,
                y,
            } => {
                if x1.is_finite()
                    && y1.is_finite()
                    && x2.is_finite()
                    && y2.is_finite()
                    && x.is_finite()
                    && y.is_finite()
                {
                    pb.cubic_to(
                        x1 as f32, y1 as f32, x2 as f32, y2 as f32, x as f32, y as f32,
                    );
                }
            }
            PathSegment::Close => pb.close(),
        }
    }
    pb.finish()
}

/// Build an axis-aligned rectangle `tiny_skia::Path`.
pub fn rect_to_skia_path(x: f64, y: f64, width: f64, height: f64) -> Option<Path> {
    let mut pb = PathBuilder::new();
    pb.move_to(x as f32, y as f32);
    pb.line_to((x + width) as f32, y as f32);
    pb.line_to((x + width) as f32, (y + height) as f32);
    pb.line_to(x as f32, (y + height) as f32);
    pb.close();
    pb.finish()
}

fn is_svg_command(ch: u8) -> bool {
    matches!(
        ch,
        b'M' | b'm'
            | b'L'
            | b'l'
            | b'H'
            | b'h'
            | b'V'
            | b'v'
            | b'C'
            | b'c'
            | b'S'
            | b's'
            | b'Q'
            | b'q'
            | b'T'
            | b't'
            | b'Z'
            | b'z'
    )
}

fn tokenize_svg_path(source: &str) -> Result<Vec<&str>, RasterError> {
    let bytes = source.as_bytes();
    let mut tokens = Vec::new();
    let mut i = 0;
    while i < bytes.len() {
        let b = bytes[i];
        if b.is_ascii_whitespace() || b == b',' {
            i += 1;
            continue;
        }
        if is_svg_command(b) {
            tokens.push(&source[i..i + 1]);
            i += 1;
            continue;
        }
        // Parse number: [+-]? (digits ('.' digits?)? | '.' digits) ([eE] [+-]? digits)?
        let start = i;
        if b == b'+' || b == b'-' {
            i += 1;
        }
        let mut has_digits = false;
        while i < bytes.len() && bytes[i].is_ascii_digit() {
            has_digits = true;
            i += 1;
        }
        if i < bytes.len() && bytes[i] == b'.' {
            i += 1;
            while i < bytes.len() && bytes[i].is_ascii_digit() {
                has_digits = true;
                i += 1;
            }
        }
        if !has_digits {
            return Err(RasterError::InvalidOperation(format!(
                "invalid SVG path token at byte {start}"
            )));
        }
        if i < bytes.len() && (bytes[i] == b'e' || bytes[i] == b'E') {
            let exp_start = i;
            i += 1;
            if i < bytes.len() && (bytes[i] == b'+' || bytes[i] == b'-') {
                i += 1;
            }
            let mut has_exp = false;
            while i < bytes.len() && bytes[i].is_ascii_digit() {
                has_exp = true;
                i += 1;
            }
            if !has_exp {
                i = exp_start;
            }
        }
        tokens.push(&source[start..i]);
    }
    Ok(tokens)
}

fn parse_num(token: &str) -> Result<f32, RasterError> {
    let v: f64 = token
        .parse()
        .map_err(|_| RasterError::InvalidOperation(format!("invalid SVG argument: {token}")))?;
    if !v.is_finite() {
        return Err(RasterError::InvalidOperation(format!(
            "non-finite SVG argument: {token}"
        )));
    }
    Ok(v as f32)
}

/// Parse an SVG path string supporting `M/m/L/l/H/h/V/v/C/c/S/s/Q/q/T/t/Z/z`
/// into an optional `tiny_skia::Path`.
pub fn parse_svg_path(source: &str) -> Result<Option<Path>, RasterError> {
    let trimmed = source.trim();
    if trimmed.is_empty() {
        return Ok(None);
    }
    let tokens = tokenize_svg_path(trimmed)?;
    if tokens.is_empty() {
        return Ok(None);
    }

    let mut pb = PathBuilder::new();
    let mut index = 0usize;
    let mut cmd = 0u8;
    let mut prev_cmd = 0u8;
    let mut cx = 0.0f32;
    let mut cy = 0.0f32;
    let mut sx = 0.0f32;
    let mut sy = 0.0f32;
    let mut last_ctrl_x = 0.0f32;
    let mut last_ctrl_y = 0.0f32;
    let mut has_segments = false;

    while index < tokens.len() {
        let tok = tokens[index];
        if tok.len() == 1 && is_svg_command(tok.as_bytes()[0]) {
            cmd = tok.as_bytes()[0];
            index += 1;
            if cmd == b'Z' || cmd == b'z' {
                pb.close();
                cx = sx;
                cy = sy;
                prev_cmd = cmd;
                cmd = 0;
                has_segments = true;
                continue;
            }
            if index >= tokens.len() {
                break;
            }
        } else if cmd == 0 {
            return Err(RasterError::InvalidOperation(format!(
                "unexpected number without SVG command at token {index}"
            )));
        }

        let arity = match cmd {
            b'M' | b'm' | b'L' | b'l' | b'T' | b't' => 2,
            b'H' | b'h' | b'V' | b'v' => 1,
            b'Q' | b'q' | b'S' | b's' => 4,
            b'C' | b'c' => 6,
            _ => {
                return Err(RasterError::InvalidOperation(format!(
                    "unsupported SVG command '{}'",
                    cmd as char
                )));
            }
        };
        if index + arity > tokens.len() {
            return Err(RasterError::InvalidOperation(format!(
                "truncated SVG command '{}' at token {index}",
                cmd as char
            )));
        }

        match cmd {
            b'M' | b'm' => {
                let x = parse_num(tokens[index])?;
                let y = parse_num(tokens[index + 1])?;
                index += 2;
                cx = if cmd == b'M' { x } else { cx + x };
                cy = if cmd == b'M' { y } else { cy + y };
                sx = cx;
                sy = cy;
                pb.move_to(cx, cy);
                prev_cmd = cmd;
                cmd = if cmd == b'M' { b'L' } else { b'l' };
                has_segments = true;
            }
            b'L' | b'l' => {
                let x = parse_num(tokens[index])?;
                let y = parse_num(tokens[index + 1])?;
                index += 2;
                cx = if cmd == b'L' { x } else { cx + x };
                cy = if cmd == b'L' { y } else { cy + y };
                pb.line_to(cx, cy);
                prev_cmd = cmd;
                has_segments = true;
            }
            b'H' | b'h' => {
                let x = parse_num(tokens[index])?;
                index += 1;
                cx = if cmd == b'H' { x } else { cx + x };
                pb.line_to(cx, cy);
                prev_cmd = cmd;
                has_segments = true;
            }
            b'V' | b'v' => {
                let y = parse_num(tokens[index])?;
                index += 1;
                cy = if cmd == b'V' { y } else { cy + y };
                pb.line_to(cx, cy);
                prev_cmd = cmd;
                has_segments = true;
            }
            b'C' | b'c' => {
                let rel = cmd == b'c';
                let x1 = parse_num(tokens[index])?;
                let y1 = parse_num(tokens[index + 1])?;
                let x2 = parse_num(tokens[index + 2])?;
                let y2 = parse_num(tokens[index + 3])?;
                let x = parse_num(tokens[index + 4])?;
                let y = parse_num(tokens[index + 5])?;
                index += 6;
                let (ax1, ay1) = if rel { (cx + x1, cy + y1) } else { (x1, y1) };
                let (ax2, ay2) = if rel { (cx + x2, cy + y2) } else { (x2, y2) };
                cx = if rel { cx + x } else { x };
                cy = if rel { cy + y } else { y };
                pb.cubic_to(ax1, ay1, ax2, ay2, cx, cy);
                last_ctrl_x = ax2;
                last_ctrl_y = ay2;
                prev_cmd = cmd;
                has_segments = true;
            }
            b'S' | b's' => {
                let rel = cmd == b's';
                let x2 = parse_num(tokens[index])?;
                let y2 = parse_num(tokens[index + 1])?;
                let x = parse_num(tokens[index + 2])?;
                let y = parse_num(tokens[index + 3])?;
                index += 4;
                let (ax1, ay1) = if matches!(prev_cmd, b'C' | b'c' | b'S' | b's') {
                    (2.0 * cx - last_ctrl_x, 2.0 * cy - last_ctrl_y)
                } else {
                    (cx, cy)
                };
                let (ax2, ay2) = if rel { (cx + x2, cy + y2) } else { (x2, y2) };
                cx = if rel { cx + x } else { x };
                cy = if rel { cy + y } else { y };
                pb.cubic_to(ax1, ay1, ax2, ay2, cx, cy);
                last_ctrl_x = ax2;
                last_ctrl_y = ay2;
                prev_cmd = cmd;
                has_segments = true;
            }
            b'Q' | b'q' => {
                let rel = cmd == b'q';
                let x1 = parse_num(tokens[index])?;
                let y1 = parse_num(tokens[index + 1])?;
                let x = parse_num(tokens[index + 2])?;
                let y = parse_num(tokens[index + 3])?;
                index += 4;
                let (ax1, ay1) = if rel { (cx + x1, cy + y1) } else { (x1, y1) };
                cx = if rel { cx + x } else { x };
                cy = if rel { cy + y } else { y };
                pb.quad_to(ax1, ay1, cx, cy);
                last_ctrl_x = ax1;
                last_ctrl_y = ay1;
                prev_cmd = cmd;
                has_segments = true;
            }
            b'T' | b't' => {
                let rel = cmd == b't';
                let x = parse_num(tokens[index])?;
                let y = parse_num(tokens[index + 1])?;
                index += 2;
                let (ax1, ay1) = if matches!(prev_cmd, b'Q' | b'q' | b'T' | b't') {
                    (2.0 * cx - last_ctrl_x, 2.0 * cy - last_ctrl_y)
                } else {
                    (cx, cy)
                };
                cx = if rel { cx + x } else { x };
                cy = if rel { cy + y } else { y };
                pb.quad_to(ax1, ay1, cx, cy);
                last_ctrl_x = ax1;
                last_ctrl_y = ay1;
                prev_cmd = cmd;
                has_segments = true;
            }
            _ => unreachable!(),
        }
    }

    if !has_segments {
        return Ok(None);
    }
    Ok(pb.finish())
}

pub fn parse_gradient_stops(stops: &[GradientStop]) -> Result<Vec<ParsedGradientStop>, RasterError> {
    let mut out = Vec::with_capacity(stops.len());
    for stop in stops {
        let [r, g, b, _] = parse_css_color(&stop.color)?;
        out.push(ParsedGradientStop {
            position: stop.position,
            r,
            g,
            b,
            a: clamp_byte(stop.opacity * 255.0),
        });
    }
    Ok(out)
}

pub fn interpolate_gradient_stops(stops: &[ParsedGradientStop], t: f64) -> [u8; 4] {
    if stops.is_empty() {
        return [0, 0, 0, 0];
    }
    let clamped = t.clamp(0.0, 1.0);
    let first = &stops[0];
    if clamped <= first.position {
        return [first.r, first.g, first.b, first.a];
    }
    for i in 1..stops.len() {
        let prev = &stops[i - 1];
        let curr = &stops[i];
        if clamped <= curr.position {
            let span = curr.position - prev.position;
            let f = if span <= 1e-9 {
                1.0
            } else {
                (clamped - prev.position) / span
            };
            return [
                (prev.r as f64 + (curr.r as f64 - prev.r as f64) * f).round() as u8,
                (prev.g as f64 + (curr.g as f64 - prev.g as f64) * f).round() as u8,
                (prev.b as f64 + (curr.b as f64 - prev.b as f64) * f).round() as u8,
                (prev.a as f64 + (curr.a as f64 - prev.a as f64) * f).round() as u8,
            ];
        }
    }
    let last = &stops[stops.len() - 1];
    [last.r, last.g, last.b, last.a]
}

pub fn sample_linear_gradient(
    stops: &[ParsedGradientStop],
    x0: f64,
    y0: f64,
    x1: f64,
    y1: f64,
    px: f64,
    py: f64,
) -> [u8; 4] {
    let dx = x1 - x0;
    let dy = y1 - y0;
    let len_sq = dx * dx + dy * dy;
    if len_sq <= 1e-12 {
        return interpolate_gradient_stops(stops, 0.0);
    }
    interpolate_gradient_stops(stops, ((px - x0) * dx + (py - y0) * dy) / len_sq)
}

pub fn sample_radial_gradient(
    stops: &[ParsedGradientStop],
    circles: [f64; 6],
    px: f64,
    py: f64,
) -> [u8; 4] {
    let [x0, y0, r0, x1, y1, r1] = circles;
    let dx = x1 - x0;
    let dy = y1 - y0;
    let dr = r1 - r0;
    let px0 = px - x0;
    let py0 = py - y0;
    let a = dx * dx + dy * dy - dr * dr;
    let b = -2.0 * (px0 * dx + py0 * dy + r0 * dr);
    let c = px0 * px0 + py0 * py0 - r0 * r0;
    if a.abs() <= 1e-12 {
        if b.abs() <= 1e-12 {
            return [0, 0, 0, 0];
        }
        let t = -c / b;
        return if r0 + t * dr >= 0.0 {
            interpolate_gradient_stops(stops, t)
        } else {
            [0, 0, 0, 0]
        };
    }
    let disc = b * b - 4.0 * a * c;
    if disc < 0.0 {
        return [0, 0, 0, 0];
    }
    let s = disc.sqrt();
    let r_a = (-b + s) / (2.0 * a);
    let r_b = (-b - s) / (2.0 * a);
    let t1 = r_a.max(r_b);
    let t2 = r_a.min(r_b);
    if r0 + t1 * dr >= 0.0 {
        return interpolate_gradient_stops(stops, t1);
    }
    if r0 + t2 * dr >= 0.0 {
        return interpolate_gradient_stops(stops, t2);
    }
    [0, 0, 0, 0]
}
