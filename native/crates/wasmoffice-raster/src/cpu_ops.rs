//! Shared geometry, color, mask, PNG, and ROI comparison helpers for Vello CPU rendering.

use std::io::Cursor;

use serde::{Deserialize, Serialize};
use vello_common::color::{AlphaColor, Srgb};
use vello_common::kurbo::{Affine, BezPath, Cap, Join, Point, Rect as KRect, Stroke};
use vello_common::peniko::{
    BlendMode as PenikoBlendMode, ColorStop, Compose, Extend, Gradient, ImageQuality, Mix,
};
use vello_common::pixmap::{PixelMetadata, Pixmap};
use vello_common::peniko::ImageAlphaType;

use crate::error::RasterError;
use crate::wosc::{BlendMode, GradientStop, Mat2D, PathSeg, Rect, Rgba8, SampleMode, StyleSpec};

#[inline]
pub fn to_affine(m: Mat2D) -> Affine {
    Affine::new([m.a, m.b, m.c, m.d, m.e, m.f])
}

#[inline]
pub fn to_krect(r: Rect) -> KRect {
    KRect::new(r.x, r.y, r.x + r.w, r.y + r.h)
}

#[inline]
pub fn to_blend(mode: BlendMode) -> PenikoBlendMode {
    let mix = match mode {
        BlendMode::Normal => Mix::Normal,
        BlendMode::Multiply => Mix::Multiply,
        BlendMode::Difference => Mix::Difference,
        BlendMode::Overlay => Mix::Overlay,
        BlendMode::Darken => Mix::Darken,
        BlendMode::SoftLight => Mix::SoftLight,
        BlendMode::Color => Mix::Color,
    };
    PenikoBlendMode::new(mix, Compose::SrcOver)
}

#[inline]
pub fn clamp_byte(v: f64) -> u8 {
    v.round().clamp(0.0, 255.0) as u8
}

#[inline]
pub fn to_alpha_color(c: Rgba8, alpha_scale: f32) -> AlphaColor<Srgb> {
    let a = (f64::from(c.a) * f64::from(alpha_scale).clamp(0.0, 1.0)).clamp(0.0, 255.0);
    AlphaColor::from_rgba8(c.r, c.g, c.b, clamp_byte(a))
}

#[inline]
pub fn pick_image_quality(mode: SampleMode) -> ImageQuality {
    match mode {
        SampleMode::Nearest => ImageQuality::Low,
        SampleMode::Auto | SampleMode::Linear => ImageQuality::Medium,
    }
}

pub fn build_stroke(style: &StyleSpec, line_width: f64, dashes: Option<(&[f64], f64)>) -> Stroke {
    let mut stroke = Stroke::new(line_width.max(0.001));
    stroke.join = match style.join {
        1 => Join::Round,
        2 => Join::Bevel,
        _ => Join::Miter,
    };
    stroke.start_cap = match style.cap {
        1 => Cap::Round,
        2 => Cap::Square,
        _ => Cap::Butt,
    };
    stroke.end_cap = stroke.start_cap;
    stroke.miter_limit = style.miter_limit.max(1.0);
    if let Some((pat, offset)) = dashes
        && !pat.is_empty()
    {
        stroke.dash_pattern = pat.iter().copied().collect();
        stroke.dash_offset = offset;
    }
    stroke
}

pub fn segs_to_bezpath(segs: &[PathSeg]) -> BezPath {
    let mut bp = BezPath::new();
    for seg in segs {
        match *seg {
            PathSeg::Move { x, y } => bp.move_to((x, y)),
            PathSeg::Line { x, y } => bp.line_to((x, y)),
            PathSeg::Cubic {
                x1,
                y1,
                x2,
                y2,
                x,
                y,
            } => bp.curve_to((x1, y1), (x2, y2), (x, y)),
            PathSeg::Close => bp.close_path(),
        }
    }
    bp
}

pub fn build_linear_gradient(
    x0: f64,
    y0: f64,
    x1: f64,
    y1: f64,
    stops: &[GradientStop],
    alpha_scale: f32,
) -> Gradient {
    let mut grad = Gradient::new_linear(Point::new(x0, y0), Point::new(x1, y1))
        .with_extend(Extend::Pad);
    let color_stops: Vec<ColorStop> = stops
        .iter()
        .map(|s| ColorStop {
            offset: s.offset,
            color: to_alpha_color(s.color, alpha_scale).into(),
        })
        .collect();
    grad.stops.0 = color_stops.into_iter().collect();
    grad
}

#[allow(clippy::too_many_arguments)]
pub fn build_radial_gradient(
    cx0: f64,
    cy0: f64,
    r0: f64,
    cx1: f64,
    cy1: f64,
    r1: f64,
    stops: &[GradientStop],
    alpha_scale: f32,
) -> Gradient {
    let mut grad = Gradient::new_two_point_radial(
        Point::new(cx0, cy0),
        r0.max(0.0) as f32,
        Point::new(cx1, cy1),
        r1.max(0.0) as f32,
    )
    .with_extend(Extend::Pad);
    let color_stops: Vec<ColorStop> = stops
        .iter()
        .map(|s| ColorStop {
            offset: s.offset,
            color: to_alpha_color(s.color, alpha_scale).into(),
        })
        .collect();
    grad.stops.0 = color_stops.into_iter().collect();
    grad
}

/// Sutherland-Hodgman polygon clip against `a*x + b*y + c >= 0`.
fn clip_poly_half_plane(poly: &[(f64, f64)], a: f64, b: f64, c: f64) -> Vec<(f64, f64)> {
    if poly.is_empty() {
        return Vec::new();
    }
    let mut out = Vec::with_capacity(poly.len() + 1);
    let eval = |p: (f64, f64)| a * p.0 + b * p.1 + c;
    let mut prev = poly[poly.len() - 1];
    let mut prev_d = eval(prev);
    for &curr in poly {
        let curr_d = eval(curr);
        let prev_in = prev_d >= -1e-9;
        let curr_in = curr_d >= -1e-9;
        if curr_in {
            if !prev_in {
                let denom = prev_d - curr_d;
                if denom.abs() > 1e-18 {
                    let t = prev_d / denom;
                    out.push((
                        prev.0 + t * (curr.0 - prev.0),
                        prev.1 + t * (curr.1 - prev.1),
                    ));
                }
            }
            out.push(curr);
        } else if prev_in {
            let denom = prev_d - curr_d;
            if denom.abs() > 1e-18 {
                let t = prev_d / denom;
                out.push((
                    prev.0 + t * (curr.0 - prev.0),
                    prev.1 + t * (curr.1 - prev.1),
                ));
            }
        }
        prev = curr;
        prev_d = curr_d;
    }
    out
}

/// Build an exact canvas-space axial gradient half-plane clip polygon (`(P-p0)·d ∈ [0, |d|²]`).
pub fn build_gradient_halfplane_poly(
    transform: Mat2D,
    x0: f64,
    y0: f64,
    x1: f64,
    y1: f64,
    clip_rect: Rect,
) -> Option<BezPath> {
    let start = transform.transform_point(x0, y0);
    let end = transform.transform_point(x1, y1);
    let dx = end.0 - start.0;
    let dy = end.1 - start.1;
    let len_sq = dx * dx + dy * dy;
    if len_sq <= 1e-12 || !len_sq.is_finite() {
        return None;
    }
    let l = clip_rect.x - 2.0;
    let t = clip_rect.y - 2.0;
    let r = clip_rect.right() + 2.0;
    let b = clip_rect.bottom() + 2.0;
    let poly = vec![(l, t), (r, t), (r, b), (l, b)];
    let c0 = -(dx * start.0 + dy * start.1);
    let poly = clip_poly_half_plane(&poly, dx, dy, c0);
    let c1 = len_sq + (dx * start.0 + dy * start.1);
    let poly = clip_poly_half_plane(&poly, -dx, -dy, c1);
    let mut bp = BezPath::new();
    if poly.len() >= 3 {
        bp.move_to(poly[0]);
        for &pt in &poly[1..] {
            bp.line_to(pt);
        }
        bp.close_path();
    } else {
        bp.move_to((0.0, 0.0));
        bp.close_path();
    }
    Some(bp)
}

/// Build an exact single-sided half-plane clip polygon for `ClipSpec::GradientHalfPlane`.
pub fn build_single_halfplane_poly(
    transform: Mat2D,
    x0: f64,
    y0: f64,
    x1: f64,
    y1: f64,
    keep_positive: bool,
    bounds: Rect,
) -> Option<BezPath> {
    let p0 = transform.transform_point(x0, y0);
    let p1 = transform.transform_point(x1, y1);
    let mut dx = p1.0 - p0.0;
    let mut dy = p1.1 - p0.1;
    if dx * dx + dy * dy <= 1e-12 {
        return None;
    }
    if !keep_positive {
        dx = -dx;
        dy = -dy;
    }
    let l = bounds.x - 2.0;
    let t = bounds.y - 2.0;
    let r = bounds.right() + 2.0;
    let b = bounds.bottom() + 2.0;
    let poly = vec![(l, t), (r, t), (r, b), (l, b)];
    let c = -(dx * p0.0 + dy * p0.1);
    let poly = clip_poly_half_plane(&poly, dx, dy, c);
    let mut bp = BezPath::new();
    if poly.len() >= 3 {
        bp.move_to(poly[0]);
        for &pt in &poly[1..] {
            bp.line_to(pt);
        }
        bp.close_path();
    } else {
        bp.move_to((0.0, 0.0));
        bp.close_path();
    }
    Some(bp)
}

/// Round to nearest integer using JS `Math.round` semantics (`floor(x + 0.5)`).
#[inline]
pub fn round_half_up(v: f64) -> f64 {
    if v.is_finite() { (v + 0.5).floor() } else { v }
}

/// Snap integer hairline edges to pixel boundaries (minimum 1px span).
#[inline]
pub fn pixel_edges(min: f64, max: f64) -> (f64, f64) {
    let mut first = round_half_up(min);
    let mut last = round_half_up(max);
    if first == last {
        if min + max < first * 2.0 {
            first -= 1.0;
        } else {
            last += 1.0;
        }
    }
    (first, last)
}

/// Premultiply straight-alpha RGBA8 bytes.
pub fn premultiply_rgba(straight: &[u8]) -> Vec<u8> {
    let mut out = vec![0u8; straight.len()];
    let mut i = 0;
    while i + 3 < straight.len() {
        let a = straight[i + 3];
        if a == 255 {
            out[i..i + 4].copy_from_slice(&straight[i..i + 4]);
        } else if a > 0 {
            let au = u32::from(a);
            out[i] = ((u32::from(straight[i]) * au + 127) / 255) as u8;
            out[i + 1] = ((u32::from(straight[i + 1]) * au + 127) / 255) as u8;
            out[i + 2] = ((u32::from(straight[i + 2]) * au + 127) / 255) as u8;
            out[i + 3] = a;
        }
        i += 4;
    }
    out
}

/// Unpremultiply premultiplied RGBA8 bytes to straight-alpha RGBA8.
pub fn unpremultiply_rgba(premul: &[u8]) -> Vec<u8> {
    let mut out = vec![0u8; premul.len()];
    let mut i = 0;
    while i + 3 < premul.len() {
        let a = premul[i + 3];
        if a == 255 {
            out[i..i + 4].copy_from_slice(&premul[i..i + 4]);
        } else if a > 0 {
            let au = u32::from(a);
            let half = au / 2;
            out[i] = (((u32::from(premul[i]) * 255) + half) / au).min(255) as u8;
            out[i + 1] = (((u32::from(premul[i + 1]) * 255) + half) / au).min(255) as u8;
            out[i + 2] = (((u32::from(premul[i + 2]) * 255) + half) / au).min(255) as u8;
            out[i + 3] = a;
        }
        i += 4;
    }
    out
}

/// Convert premultiplied RGBA8 buffer into an 8-bit alpha mask (`Alpha` or Rec.601 `Luminosity`).
pub fn compute_mask_alpha(premul_rgba: &[u8], luminosity: bool) -> Vec<u8> {
    let mut out = Vec::with_capacity(premul_rgba.len() / 4);
    for px in premul_rgba.as_chunks::<4>().0 {
        let a = px[3];
        if !luminosity {
            out.push(a);
        } else if a == 0 {
            out.push(0);
        } else {
            let inv = 255.0 / f64::from(a);
            let r = (f64::from(px[0]) * inv).clamp(0.0, 255.0);
            let g = (f64::from(px[1]) * inv).clamp(0.0, 255.0);
            let b = (f64::from(px[2]) * inv).clamp(0.0, 255.0);
            let luma = 0.299 * r + 0.587 * g + 0.114 * b;
            let val = (luma * (f64::from(a) / 255.0)).round().clamp(0.0, 255.0) as u8;
            out.push(val);
        }
    }
    out
}

pub fn bytes_to_pixmap(width: u16, height: u16, premul_rgba: Vec<u8>) -> Pixmap {
    Pixmap::from_parts(
        premul_rgba,
        width,
        height,
        PixelMetadata {
            may_have_transparency: true,
            alpha_type: ImageAlphaType::AlphaPremultiplied,
        },
    )
}

/// Transform an axis-aligned rectangle by `m` and return its conservative axis-aligned bbox.
pub fn transform_rect_bbox(m: Mat2D, r: Rect) -> Rect {
    let pts = [
        m.transform_point(r.x, r.y),
        m.transform_point(r.right(), r.y),
        m.transform_point(r.right(), r.bottom()),
        m.transform_point(r.x, r.bottom()),
    ];
    let mut x0 = f64::INFINITY;
    let mut y0 = f64::INFINITY;
    let mut x1 = f64::NEG_INFINITY;
    let mut y1 = f64::NEG_INFINITY;
    for (px, py) in pts {
        x0 = x0.min(px);
        y0 = y0.min(py);
        x1 = x1.max(px);
        y1 = y1.max(py);
    }
    Rect::new(x0, y0, (x1 - x0).max(0.0), (y1 - y0).max(0.0))
}

/// Intersect `r` with integer pixel grid `[0..max_w] × [0..max_h]` returning `[x, y, w, h]`.
pub fn clamp_pixel_bbox(r: Rect, clip: Rect) -> Option<[u16; 4]> {
    let inter = r.intersect(clip)?;
    let x0 = inter.x.floor().max(0.0);
    let y0 = inter.y.floor().max(0.0);
    let x1 = inter.right().ceil().min(f64::from(u16::MAX));
    let y1 = inter.bottom().ceil().min(f64::from(u16::MAX));
    if x1 <= x0 || y1 <= y0 {
        return None;
    }
    Some([x0 as u16, y0 as u16, (x1 - x0) as u16, (y1 - y0) as u16])
}

/// Encode straight RGBA8 pixels to PNG bytes.
pub fn encode_rgba_png(rgba: &[u8], width: u16, height: u16) -> Result<Vec<u8>, RasterError> {
    let expected = usize::from(width) * usize::from(height) * 4;
    if rgba.len() != expected {
        return Err(RasterError::InvalidImage(format!(
            "RGBA length {} != expected {expected} for {width}x{height}",
            rgba.len()
        )));
    }
    let mut buf = Vec::new();
    {
        let mut encoder = png::Encoder::new(&mut buf, u32::from(width), u32::from(height));
        encoder.set_color(png::ColorType::Rgba);
        encoder.set_depth(png::BitDepth::Eight);
        let mut writer = encoder
            .write_header()
            .map_err(|e| RasterError::InvalidImage(format!("png header error: {e}")))?;
        writer
            .write_image_data(rgba)
            .map_err(|e| RasterError::InvalidImage(format!("png write error: {e}")))?;
    }
    Ok(buf)
}

/// Decode PNG bytes to straight RGBA8 pixels `(width, height, rgba)`.
pub fn decode_png_rgba(bytes: &[u8]) -> Result<(u16, u16, Vec<u8>), RasterError> {
    let mut decoder = png::Decoder::new(Cursor::new(bytes));
    decoder.set_transformations(png::Transformations::EXPAND | png::Transformations::STRIP_16);
    let mut reader = decoder
        .read_info()
        .map_err(|e| RasterError::InvalidImage(format!("png decode error: {e}")))?;
    let buf_size = reader
        .output_buffer_size()
        .ok_or_else(|| RasterError::InvalidImage("png output size overflow".into()))?;
    let mut raw = vec![0u8; buf_size];
    let info = reader
        .next_frame(&mut raw)
        .map_err(|e| RasterError::InvalidImage(format!("png frame error: {e}")))?;
    let w = u16::try_from(info.width)
        .map_err(|_| RasterError::LimitExceeded("png width > u16::MAX".into()))?;
    let h = u16::try_from(info.height)
        .map_err(|_| RasterError::LimitExceeded("png height > u16::MAX".into()))?;
    let data = &raw[..info.buffer_size()];
    let rgba = match info.color_type {
        png::ColorType::Rgba => data.to_vec(),
        png::ColorType::Rgb => {
            let mut out = Vec::with_capacity(usize::from(w) * usize::from(h) * 4);
            for px in data.as_chunks::<3>().0 {
                out.extend_from_slice(&[px[0], px[1], px[2], 255]);
            }
            out
        }
        png::ColorType::GrayscaleAlpha => {
            let mut out = Vec::with_capacity(usize::from(w) * usize::from(h) * 4);
            for px in data.as_chunks::<2>().0 {
                out.extend_from_slice(&[px[0], px[0], px[0], px[1]]);
            }
            out
        }
        png::ColorType::Grayscale => {
            let mut out = Vec::with_capacity(usize::from(w) * usize::from(h) * 4);
            for &g in data {
                out.extend_from_slice(&[g, g, g, 255]);
            }
            out
        }
        other => {
            return Err(RasterError::InvalidImage(format!(
                "unsupported png color type: {other:?}"
            )));
        }
    };
    Ok((w, h, rgba))
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct PixelRoi {
    pub x: u32,
    pub y: u32,
    pub w: u32,
    pub h: u32,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct RoiDiff {
    pub total_pixels: u64,
    pub diff_pixels: u64,
    pub max_channel_diff: u8,
    pub mae: f64,
    pub rmse: f64,
    pub changed_ratio: f64,
}

/// Compare two straight RGBA8 buffers inside an optional ROI.
pub fn compare_rgba_roi(
    actual: &[u8],
    expected: &[u8],
    width: u16,
    height: u16,
    roi: Option<PixelRoi>,
) -> Result<RoiDiff, RasterError> {
    let total_expected = usize::from(width) * usize::from(height) * 4;
    if actual.len() != total_expected || expected.len() != total_expected {
        return Err(RasterError::InvalidImage(format!(
            "image size mismatch: actual={}, expected={}, want={total_expected}",
            actual.len(),
            expected.len()
        )));
    }
    let w = u32::from(width);
    let h = u32::from(height);
    let r = roi.unwrap_or(PixelRoi { x: 0, y: 0, w, h });
    let x1 = r.x.saturating_add(r.w).min(w);
    let y1 = r.y.saturating_add(r.h).min(h);
    let x0 = r.x.min(x1);
    let y0 = r.y.min(y1);

    let mut total_pixels = 0u64;
    let mut diff_pixels = 0u64;
    let mut max_channel_diff = 0u8;
    let mut abs_sum = 0u64;
    let mut sq_sum = 0u64;
    let stride = w as usize * 4;

    for y in y0..y1 {
        let row_off = y as usize * stride;
        for x in x0..x1 {
            let i = row_off + x as usize * 4;
            let mut changed = false;
            for c in 0..4 {
                let d = actual[i + c].abs_diff(expected[i + c]);
                if d > 0 {
                    changed = true;
                }
                if d > max_channel_diff {
                    max_channel_diff = d;
                }
                abs_sum += u64::from(d);
                sq_sum += u64::from(d) * u64::from(d);
            }
            if changed {
                diff_pixels += 1;
            }
            total_pixels += 1;
        }
    }

    let channels = (total_pixels.saturating_mul(4)).max(1) as f64;
    let mae = abs_sum as f64 / channels;
    let rmse = (sq_sum as f64 / channels).sqrt();
    let changed_ratio = if total_pixels == 0 {
        0.0
    } else {
        diff_pixels as f64 / total_pixels as f64
    };
    Ok(RoiDiff {
        total_pixels,
        diff_pixels,
        max_channel_diff,
        mae,
        rmse,
        changed_ratio,
    })
}
