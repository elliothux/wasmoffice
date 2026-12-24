//! `tiny-skia` backed raster surface with straight-alpha RGBA export, clip stack,
//! offscreen layer depth tracking, and exact W3C/PDF blend mode helpers.

use std::sync::{Arc, Mutex};

use tiny_skia::{
    BlendMode as SkiaBlendMode, Color, FillRule, LineCap, LineJoin, Mask, Paint, Path, Pixmap,
    PixmapPaint, PremultipliedColorU8, Rect, Stroke, StrokeDash, Transform,
};

use crate::budget::WorkingSetTracker;
use crate::color::clamp_byte;
use crate::cursor::{BlendMode, DrawStyle, GradientClip, SceneMatrix};
use crate::error::RasterError;
use crate::opcodes::{MAX_LAYER_DEPTH, MAX_STATE_STACK_DEPTH};
use crate::path::rect_to_skia_path;

#[derive(Copy, Clone, Debug, Default, PartialEq, Eq, Hash)]
pub enum RenderBackground {
    #[default]
    White,
    Transparent,
}

#[derive(Clone, Debug)]
pub struct DecodedRasterImage {
    pub width: u32,
    pub height: u32,
    /// Straight-alpha RGBA8888 pixel data (`width * height * 4` bytes).
    pub rgba: Vec<u8>,
    /// Optional separate straight-RGB(A) color plane matching `rgba` length.
    pub colors: Option<Vec<u8>>,
}

#[derive(Copy, Clone, Debug)]
pub struct MaskTransferOptions<'a> {
    pub luminosity: bool,
    pub backdrop: &'a str,
    pub transfer: &'a str,
}

#[derive(Copy, Clone, Debug)]
pub enum CompositeOp {
    SourceOver,
    DestinationIn,
}

/// Convert a `SceneMatrix` `(a, b, c, d, e, f)` to a `tiny_skia::Transform`.
#[inline]
pub fn to_skia_transform(m: SceneMatrix) -> Transform {
    Transform::from_row(m.a as f32, m.b as f32, m.c as f32, m.d as f32, m.e as f32, m.f as f32)
}

#[inline]
pub fn to_skia_blend(mode: BlendMode) -> SkiaBlendMode {
    match mode {
        BlendMode::Normal => SkiaBlendMode::SourceOver,
        BlendMode::Multiply => SkiaBlendMode::Multiply,
        BlendMode::Difference => SkiaBlendMode::Difference,
        BlendMode::Overlay => SkiaBlendMode::Overlay,
        BlendMode::Darken => SkiaBlendMode::Darken,
        BlendMode::SoftLight => SkiaBlendMode::SoftLight,
        BlendMode::Color => SkiaBlendMode::Color,
    }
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

fn blend_ch(mode: BlendMode, cb: f64, cs: f64) -> f64 {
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
    mode: BlendMode,
    dr: f64,
    dg: f64,
    db: f64,
    sr: f64,
    sg: f64,
    sb: f64,
) -> (f64, f64, f64) {
    if mode == BlendMode::Color {
        let d = lum(dr, dg, db) - lum(sr, sg, sb);
        return clip_color(sr + d, sg + d, sb + d);
    }
    (
        blend_ch(mode, dr, sr),
        blend_ch(mode, dg, sg),
        blend_ch(mode, db, sb),
    )
}

/// Convert premultiplied RGBA8888 pixels to straight-alpha RGBA8888.
pub fn unpremultiply_rgba(premul: &[u8]) -> Vec<u8> {
    let mut out = vec![0u8; premul.len()];
    let mut i = 0;
    while i + 3 < premul.len() {
        let a = premul[i + 3];
        if a == 0 {
            out[i] = 0;
            out[i + 1] = 0;
            out[i + 2] = 0;
            out[i + 3] = 0;
        } else if a == 255 {
            out[i] = premul[i];
            out[i + 1] = premul[i + 1];
            out[i + 2] = premul[i + 2];
            out[i + 3] = 255;
        } else {
            let a_u = a as u32;
            let half = a_u / 2;
            out[i] = (((premul[i] as u32 * 255) + half) / a_u).min(255) as u8;
            out[i + 1] = (((premul[i + 1] as u32 * 255) + half) / a_u).min(255) as u8;
            out[i + 2] = (((premul[i + 2] as u32 * 255) + half) / a_u).min(255) as u8;
            out[i + 3] = a;
        }
        i += 4;
    }
    out
}

/// Convert straight-alpha RGBA8 to a `tiny_skia::PremultipliedColorU8`.
#[inline]
pub fn premultiply_pixel(r: u8, g: u8, b: u8, a: u8) -> PremultipliedColorU8 {
    if a == 255 {
        PremultipliedColorU8::from_rgba(r, g, b, 255).unwrap()
    } else if a == 0 {
        PremultipliedColorU8::TRANSPARENT
    } else {
        let a_u = a as u32;
        let pr = ((r as u32 * a_u + 127) / 255) as u8;
        let pg = ((g as u32 * a_u + 127) / 255) as u8;
        let pb = ((b as u32 * a_u + 127) / 255) as u8;
        PremultipliedColorU8::from_rgba(pr, pg, pb, a)
            .unwrap_or_else(|| PremultipliedColorU8::from_rgba(pr.min(a), pg.min(a), pb.min(a), a).unwrap())
    }
}

/// Convert straight-alpha RGBA8 to a `tiny_skia::Color` with an extra alpha scale.
#[inline]
pub fn color_with_alpha(rgba: [u8; 4], alpha_scale: f64) -> Color {
    let a = ((rgba[3] as f64 / 255.0) * alpha_scale).clamp(0.0, 1.0) as f32;
    Color::from_rgba8(rgba[0], rgba[1], rgba[2], clamp_byte(a as f64 * 255.0))
}

#[derive(Clone)]
struct SavedState {
    transform: SceneMatrix,
    style: DrawStyle,
    clip_rect: [i32; 4],
    clip_mask: Option<Arc<Mask>>,
    gradient_clip: Option<GradientClip>,
    pixel_centers: bool,
    integer_screen_glyphs: bool,
}

pub struct RasterSurface {
    pub width: u32,
    pub height: u32,
    pub pixmap: Pixmap,
    pub layer_depth: usize,
    pub transform: SceneMatrix,
    pub style: DrawStyle,
    pub clip_rect: [i32; 4],
    pub clip_mask: Option<Arc<Mask>>,
    pub gradient_clip: Option<GradientClip>,
    pub pixel_centers: bool,
    pub integer_screen_glyphs: bool,
    stack: Vec<SavedState>,
    tracker: Option<Arc<Mutex<WorkingSetTracker>>>,
    surface_bytes: u64,
}

impl Drop for RasterSurface {
    fn drop(&mut self) {
        if let Some(tracker) = &self.tracker {
            if let Ok(mut guard) = tracker.lock() {
                guard.release(self.surface_bytes);
            }
        }
    }
}

impl RasterSurface {
    pub fn new(
        width: u32,
        height: u32,
        background: RenderBackground,
        layer_depth: usize,
        tracker: Option<Arc<Mutex<WorkingSetTracker>>>,
    ) -> Result<Self, RasterError> {
        let surface_bytes = u64::from(width)
            .checked_mul(u64::from(height))
            .and_then(|p| p.checked_mul(4))
            .ok_or_else(|| RasterError::LimitExceeded("surface size overflows".into()))?;
        if let Some(t) = &tracker {
            let label = if layer_depth == 0 {
                "surface".to_owned()
            } else {
                format!("layer:{layer_depth}")
            };
            t.lock()
                .map_err(|_| RasterError::InvalidOperation("tracker lock poisoned".into()))?
                .reserve(surface_bytes, &label)?;
        }
        let mut pixmap = match Pixmap::new(width, height) {
            Some(p) => p,
            None => {
                if let Some(t) = &tracker {
                    if let Ok(mut guard) = t.lock() {
                        guard.release(surface_bytes);
                    }
                }
                return Err(RasterError::LimitExceeded(format!(
                    "failed to allocate pixmap {width}x{height}"
                )));
            }
        };
        if background == RenderBackground::White {
            pixmap.fill(Color::WHITE);
        }
        Ok(Self {
            width,
            height,
            pixmap,
            layer_depth,
            transform: SceneMatrix::IDENTITY,
            style: DrawStyle::default(),
            clip_rect: [0, 0, width as i32, height as i32],
            clip_mask: None,
            gradient_clip: None,
            pixel_centers: false,
            integer_screen_glyphs: false,
            stack: Vec::new(),
            tracker,
            surface_bytes,
        })
    }

    pub fn from_pixmap(
        pixmap: Pixmap,
        tracker: Option<Arc<Mutex<WorkingSetTracker>>>,
    ) -> Result<Self, RasterError> {
        let width = pixmap.width();
        let height = pixmap.height();
        let surface_bytes = u64::from(width)
            .checked_mul(u64::from(height))
            .and_then(|p| p.checked_mul(4))
            .ok_or_else(|| RasterError::LimitExceeded("surface size overflows".into()))?;
        if let Some(t) = &tracker {
            t.lock()
                .map_err(|_| RasterError::InvalidOperation("tracker lock poisoned".into()))?
                .reserve(surface_bytes, "surface-clone")?;
        }
        Ok(Self {
            width,
            height,
            pixmap,
            layer_depth: 0,
            transform: SceneMatrix::IDENTITY,
            style: DrawStyle::default(),
            clip_rect: [0, 0, width as i32, height as i32],
            clip_mask: None,
            gradient_clip: None,
            pixel_centers: false,
            integer_screen_glyphs: false,
            stack: Vec::new(),
            tracker,
            surface_bytes,
        })
    }

    pub fn stack_depth(&self) -> usize {
        self.stack.len()
    }

    pub fn save(&mut self) -> Result<(), RasterError> {
        if self.stack.len() >= MAX_STATE_STACK_DEPTH {
            return Err(RasterError::LimitExceeded(format!(
                "raster state stack depth exceeds {MAX_STATE_STACK_DEPTH}"
            )));
        }
        self.stack.push(SavedState {
            transform: self.transform,
            style: self.style.clone(),
            clip_rect: self.clip_rect,
            clip_mask: self.clip_mask.clone(),
            gradient_clip: self.gradient_clip.clone(),
            pixel_centers: self.pixel_centers,
            integer_screen_glyphs: self.integer_screen_glyphs,
        });
        Ok(())
    }

    pub fn restore(&mut self) -> Result<(), RasterError> {
        let prev = self.stack.pop().ok_or_else(|| {
            RasterError::invalid_scene("unbalanced restore on raster state stack", "", -1)
        })?;
        self.transform = prev.transform;
        self.style = prev.style;
        self.clip_rect = prev.clip_rect;
        self.clip_mask = prev.clip_mask;
        self.gradient_clip = prev.gradient_clip;
        self.pixel_centers = prev.pixel_centers;
        self.integer_screen_glyphs = prev.integer_screen_glyphs;
        Ok(())
    }

    pub fn multiply_transform(&mut self, m: SceneMatrix) {
        self.transform = self.transform.multiply(m);
    }

    pub fn create_layer_surface(
        &self,
        width: u32,
        height: u32,
    ) -> Result<RasterSurface, RasterError> {
        if self.layer_depth >= MAX_LAYER_DEPTH {
            return Err(RasterError::LimitExceeded(format!(
                "offscreen layer depth exceeds {MAX_LAYER_DEPTH}"
            )));
        }
        RasterSurface::new(
            width,
            height,
            RenderBackground::Transparent,
            self.layer_depth + 1,
            self.tracker.clone(),
        )
    }

    /// Ensure a `Mask` reflecting the intersection of `clip_rect` and `clip_mask`.
    pub(crate) fn effective_mask(&self) -> Option<Mask> {
        let full_rect = self.clip_rect == [0, 0, self.width as i32, self.height as i32];
        if full_rect && self.clip_mask.is_none() {
            return None;
        }
        let mut mask = if let Some(existing) = &self.clip_mask {
            (**existing).clone()
        } else {
            let mut m = Mask::new(self.width, self.height)?;
            m.fill_path(
                &rect_to_skia_path(
                    self.clip_rect[0] as f64,
                    self.clip_rect[1] as f64,
                    (self.clip_rect[2] - self.clip_rect[0]).max(0) as f64,
                    (self.clip_rect[3] - self.clip_rect[1]).max(0) as f64,
                )?,
                FillRule::Winding,
                false,
                Transform::identity(),
            );
            return Some(m);
        };
        if !full_rect {
            let [l, t, r, b] = self.clip_rect;
            let w = self.width as i32;
            let h = self.height as i32;
            let data = mask.data_mut();
            for y in 0..h {
                if y < t || y >= b {
                    let start = (y as usize) * (w as usize);
                    data[start..start + (w as usize)].fill(0);
                    continue;
                }
                let row = (y as usize) * (w as usize);
                if l > 0 {
                    data[row..row + (l.min(w) as usize)].fill(0);
                }
                if r < w {
                    let rx = r.max(0) as usize;
                    data[row + rx..row + (w as usize)].fill(0);
                }
            }
        }
        Some(mask)
    }

    /// Clear `rect` inside this surface to `background` (for incremental dirty-rect redraw).
    pub fn clear_rect(&mut self, rect: [i32; 4], background: RenderBackground) {
        let l = rect[0].max(0).min(self.width as i32);
        let t = rect[1].max(0).min(self.height as i32);
        let r = rect[2].max(l).min(self.width as i32);
        let b = rect[3].max(t).min(self.height as i32);
        let fill = match background {
            RenderBackground::White => [255u8, 255, 255, 255],
            RenderBackground::Transparent => [0u8, 0, 0, 0],
        };
        let w = self.width as usize;
        let data = self.pixmap.data_mut();
        for y in t..b {
            let row_start = (y as usize * w + l as usize) * 4;
            let row_end = (y as usize * w + r as usize) * 4;
            for px in data[row_start..row_end].chunks_exact_mut(4) {
                px.copy_from_slice(&fill);
            }
        }
    }

    pub fn build_stroke(&self, line_width: f64) -> Option<Stroke> {
        let m = self.transform;
        let sx = m.a.hypot(m.b);
        let sy = m.c.hypot(m.d);
        let max_scale = sx.max(sy).max(1e-6);
        let width = if line_width == 0.0 {
            1.0 / max_scale
        } else {
            line_width
        };
        if !(width > 0.0) || !width.is_finite() {
            return None;
        }
        let line_cap = match self.style.cap {
            1 => LineCap::Round,
            2 => LineCap::Square,
            _ => LineCap::Butt,
        };
        let line_join = match self.style.join {
            1 => LineJoin::Round,
            2 => LineJoin::Bevel,
            _ => LineJoin::Miter,
        };
        let dash = if !self.style.dash.is_empty() {
            let mut pattern: Vec<f32> = self
                .style
                .dash
                .iter()
                .filter(|v| v.is_finite() && **v >= 0.0)
                .map(|v| *v as f32)
                .collect();
            if pattern.iter().any(|v| *v > 0.0) {
                if pattern.len() % 2 == 1 {
                    let dup = pattern.clone();
                    pattern.extend(dup);
                }
                StrokeDash::new(pattern, self.style.dash_offset as f32)
            } else {
                None
            }
        } else {
            None
        };
        Some(Stroke {
            width: width as f32,
            miter_limit: self.style.miter.max(0.0) as f32,
            line_cap,
            line_join,
            dash,
        })
    }

    pub fn clip_to_rect(
        &mut self,
        x: f64,
        y: f64,
        width: f64,
        height: f64,
        shading: Option<&GradientClip>,
    ) {
        let m = self.transform;
        if m.b == 0.0 && m.c == 0.0 && shading.is_none() {
            let x0 = m.a * x + m.e;
            let x1 = m.a * (x + width) + m.e;
            let y0 = m.d * y + m.f;
            let y1 = m.d * (y + height) + m.f;
            let lx = x0.min(x1);
            let rx = x0.max(x1);
            let ty = y0.min(y1);
            let by = y0.max(y1);
            if lx.fract() == 0.0 && rx.fract() == 0.0 && ty.fract() == 0.0 && by.fract() == 0.0 {
                self.clip_rect = [
                    self.clip_rect[0].max(lx as i32),
                    self.clip_rect[1].max(ty as i32),
                    self.clip_rect[2].min(rx as i32),
                    self.clip_rect[3].min(by as i32),
                ];
                return;
            }
        }
        if let Some(path) = rect_to_skia_path(x, y, width, height) {
            self.clip_to_path(&path, false, shading);
        } else {
            self.clip_rect = [0, 0, 0, 0];
        }
    }

    pub fn clip_to_path(&mut self, path: &Path, even_odd: bool, shading: Option<&GradientClip>) {
        if let Some(sh) = shading {
            self.gradient_clip = Some(sh.clone());
        }
        let [cl, ct, cr, cb] = self.clip_rect;
        if cr <= cl || cb <= ct {
            return;
        }
        let rule = if even_odd {
            FillRule::EvenOdd
        } else {
            FillRule::Winding
        };
        let mut next = if let Some(existing) = &self.clip_mask {
            (**existing).clone()
        } else {
            let Some(m) = Mask::new(self.width, self.height) else {
                self.clip_rect = [0, 0, 0, 0];
                return;
            };
            m
        };
        if self.clip_mask.is_some() {
            next.intersect_path(path, rule, true, to_skia_transform(self.transform));
        } else {
            next.fill_path(path, rule, true, to_skia_transform(self.transform));
        }

        let w = self.width as i32;
        let h = self.height as i32;
        let mut min_x = w;
        let mut min_y = h;
        let mut max_x = 0i32;
        let mut max_y = 0i32;
        {
            let data = next.data_mut();
            for y in 0..h {
                let row = (y as usize) * (w as usize);
                if y < ct || y >= cb {
                    data[row..row + (w as usize)].fill(0);
                    continue;
                }
                for x in 0..w {
                    if x < cl || x >= cr {
                        data[row + x as usize] = 0;
                    } else if data[row + x as usize] > 0 {
                        min_x = min_x.min(x);
                        max_x = max_x.max(x + 1);
                        min_y = min_y.min(y);
                        max_y = max_y.max(y + 1);
                    }
                }
            }
        }

        if let Some(sh) = shading {
            if max_x > min_x && max_y > min_y {
                let axial = &sh.axial;
                let mut sm = self.transform;
                for tm in &axial.transforms {
                    sm = sm.multiply(*tm);
                }
                let (sx, sy) = sm.transform_point(axial.start_x, axial.y);
                let (ex, ey) = sm.transform_point(axial.end_x, axial.y);
                let dx = ex - sx;
                let dy = ey - sy;
                let len_sq = dx * dx + dy * dy;
                if len_sq > 1e-12 {
                    let data = next.data_mut();
                    for y in min_y..max_y {
                        let row = (y as usize) * (w as usize);
                        for x in min_x..max_x {
                            let idx = row + x as usize;
                            if data[idx] == 0 {
                                continue;
                            }
                            let t = ((x as f64 + 0.5 - sx) * dx + (y as f64 + 0.5 - sy) * dy)
                                / len_sq;
                            if (axial.start_bounded && t < 0.0) || (axial.end_bounded && t > 1.0) {
                                data[idx] = 0;
                            }
                        }
                    }
                }
            }
        }

        self.clip_mask = Some(Arc::new(next));
        self.clip_rect = if max_x > min_x && max_y > min_y {
            [cl.max(min_x), ct.max(min_y), cr.min(max_x), cb.min(max_y)]
        } else {
            [0, 0, 0, 0]
        };
    }

    pub fn blend_pixel(
        &mut self,
        x: i32,
        y: i32,
        sr: u8,
        sg: u8,
        sb: u8,
        sa_norm: f64,
        blend: BlendMode,
        composite: CompositeOp,
    ) {
        if x < self.clip_rect[0]
            || x >= self.clip_rect[2]
            || y < self.clip_rect[1]
            || y >= self.clip_rect[3]
        {
            return;
        }
        let p_idx = (y as usize) * (self.width as usize) + (x as usize);
        let mut sa = sa_norm;
        if let Some(mask) = &self.clip_mask {
            sa *= mask.data()[p_idx] as f64 / 255.0;
        }
        let data = self.pixmap.data_mut();
        let idx = p_idx * 4;
        if matches!(composite, CompositeOp::DestinationIn) {
            if sa <= 0.0 {
                data[idx..idx + 4].fill(0);
            } else if sa < 1.0 {
                data[idx] = clamp_byte(data[idx] as f64 * sa);
                data[idx + 1] = clamp_byte(data[idx + 1] as f64 * sa);
                data[idx + 2] = clamp_byte(data[idx + 2] as f64 * sa);
                data[idx + 3] = clamp_byte(data[idx + 3] as f64 * sa);
            }
            return;
        }
        if sa <= 0.0 {
            return;
        }
        if sa > 1.0 {
            sa = 1.0;
        }
        if blend == BlendMode::Normal && sa >= 1.0 - 1e-6 {
            data[idx] = sr;
            data[idx + 1] = sg;
            data[idx + 2] = sb;
            data[idx + 3] = 255;
            return;
        }
        let da_byte = data[idx + 3];
        if da_byte == 0 {
            let p = premultiply_pixel(sr, sg, sb, clamp_byte(sa * 255.0));
            data[idx] = p.red();
            data[idx + 1] = p.green();
            data[idx + 2] = p.blue();
            data[idx + 3] = p.alpha();
            return;
        }
        let da = da_byte as f64 / 255.0;
        let dr = (data[idx] as f64 / da_byte as f64).clamp(0.0, 1.0);
        let dg = (data[idx + 1] as f64 / da_byte as f64).clamp(0.0, 1.0);
        let db = (data[idx + 2] as f64 / da_byte as f64).clamp(0.0, 1.0);
        let sr_n = sr as f64 / 255.0;
        let sg_n = sg as f64 / 255.0;
        let sb_n = sb as f64 / 255.0;
        let (cr, cg, cb) = if blend == BlendMode::Normal {
            (sr_n, sg_n, sb_n)
        } else {
            blend_rgb(blend, dr, dg, db, sr_n, sg_n, sb_n)
        };
        let inv_da = 1.0 - da;
        let inv_sa = 1.0 - sa;
        let out_a = sa + da * inv_sa;
        if out_a <= 0.0 {
            data[idx..idx + 4].fill(0);
            return;
        }
        // Premultiplied output directly:
        let out_r = sa * (inv_da * sr_n + da * cr) + da * inv_sa * dr;
        let out_g = sa * (inv_da * sg_n + da * cg) + da * inv_sa * dg;
        let out_b = sa * (inv_da * sb_n + da * cb) + da * inv_sa * db;
        let oa = clamp_byte(out_a * 255.0);
        data[idx] = clamp_byte(out_r * 255.0).min(oa);
        data[idx + 1] = clamp_byte(out_g * 255.0).min(oa);
        data[idx + 2] = clamp_byte(out_b * 255.0).min(oa);
        data[idx + 3] = oa;
    }

    pub fn fill_rect_raw(
        &mut self,
        x: f64,
        y: f64,
        width: f64,
        height: f64,
        rgba: [u8; 4],
        alpha_scale: f64,
    ) {
        if width == 0.0 || height == 0.0 || alpha_scale <= 0.0 || rgba[3] == 0 {
            return;
        }
        let m = self.transform;
        let sa_base = (rgba[3] as f64 / 255.0) * alpha_scale;
        if m.b == 0.0
            && m.c == 0.0
            && self.clip_mask.is_none()
            && self.style.blend == BlendMode::Normal
            && sa_base >= 1.0 - 1e-6
        {
            let x0 = m.a * x + m.e;
            let x1 = m.a * (x + width) + m.e;
            let y0 = m.d * y + m.f;
            let y1 = m.d * (y + height) + m.f;
            let lx = x0.min(x1);
            let rx = x0.max(x1);
            let ty = y0.min(y1);
            let by = y0.max(y1);
            if lx.fract() == 0.0 && rx.fract() == 0.0 && ty.fract() == 0.0 && by.fract() == 0.0 {
                let l = self.clip_rect[0].max(lx as i32);
                let r = self.clip_rect[2].min(rx as i32);
                let t = self.clip_rect[1].max(ty as i32);
                let b = self.clip_rect[3].min(by as i32);
                if r > l && b > t {
                    let px_val = [rgba[0], rgba[1], rgba[2], 255u8];
                    let w = self.width as usize;
                    let data = self.pixmap.data_mut();
                    for py in t..b {
                        let start = (py as usize * w + l as usize) * 4;
                        let end = (py as usize * w + r as usize) * 4;
                        for dst in data[start..end].chunks_exact_mut(4) {
                            dst.copy_from_slice(&px_val);
                        }
                    }
                }
                return;
            }
        }
        if let (Some(rect), true) = (
            Rect::from_xywh(
                x.min(x + width) as f32,
                y.min(y + height) as f32,
                width.abs() as f32,
                height.abs() as f32,
            ),
            self.style.blend != BlendMode::Color,
        ) {
            let mut paint = Paint::default();
            paint.set_color(color_with_alpha(rgba, alpha_scale));
            paint.anti_alias = true;
            paint.blend_mode = to_skia_blend(self.style.blend);
            let mask = self.effective_mask();
            self.pixmap.fill_rect(
                rect,
                &paint,
                to_skia_transform(self.transform),
                mask.as_ref(),
            );
            return;
        }
        if let Some(path) = rect_to_skia_path(x, y, width, height) {
            self.fill_skia_path(&path, rgba, false, alpha_scale);
        }
    }

    pub fn fill_skia_path(&mut self, path: &Path, rgba: [u8; 4], even_odd: bool, alpha_scale: f64) {
        if alpha_scale <= 0.0 || rgba[3] == 0 {
            return;
        }
        let rule = if even_odd {
            FillRule::EvenOdd
        } else {
            FillRule::Winding
        };
        if self.style.blend == BlendMode::Color {
            // Exact W3C/PDF Color blend via coverage mask + blend_pixel.
            let Some(mut mask) = Mask::new(self.width, self.height) else {
                return;
            };
            mask.fill_path(path, rule, true, to_skia_transform(self.transform));
            let sa_base = (rgba[3] as f64 / 255.0) * alpha_scale;
            let [l, t, r, b] = self.clip_rect;
            let w = self.width as usize;
            let mdata = mask.data();
            for py in t..b {
                let row = (py as usize) * w;
                for px in l..r {
                    let cov = mdata[row + px as usize];
                    if cov > 0 {
                        self.blend_pixel(
                            px,
                            py,
                            rgba[0],
                            rgba[1],
                            rgba[2],
                            sa_base * (cov as f64 / 255.0),
                            BlendMode::Color,
                            CompositeOp::SourceOver,
                        );
                    }
                }
            }
            return;
        }
        let mut paint = Paint::default();
        paint.set_color(color_with_alpha(rgba, alpha_scale));
        paint.anti_alias = true;
        paint.blend_mode = to_skia_blend(self.style.blend);
        let mask = self.effective_mask();
        self.pixmap.fill_path(
            path,
            &paint,
            rule,
            to_skia_transform(self.transform),
            mask.as_ref(),
        );
    }

    pub fn stroke_skia_path(
        &mut self,
        path: &Path,
        rgba: [u8; 4],
        line_width: f64,
        alpha_scale: f64,
        device_offset_x: f64,
        device_offset_y: f64,
    ) {
        if alpha_scale <= 0.0 || rgba[3] == 0 {
            return;
        }
        let Some(stroke) = self.build_stroke(line_width) else {
            return;
        };
        let mut m = self.transform;
        m.e += device_offset_x;
        m.f += device_offset_y;
        if self.style.blend == BlendMode::Color {
            if let Some(stroked) = path.stroke(&stroke, 1.0) {
                let saved = self.transform;
                self.transform = m;
                self.fill_skia_path(&stroked, rgba, false, alpha_scale);
                self.transform = saved;
            }
            return;
        }
        let mut paint = Paint::default();
        paint.set_color(color_with_alpha(rgba, alpha_scale));
        paint.anti_alias = true;
        paint.blend_mode = to_skia_blend(self.style.blend);
        let mask = self.effective_mask();
        self.pixmap
            .stroke_path(path, &paint, &stroke, to_skia_transform(m), mask.as_ref());
    }

    pub fn apply_mask_transfer(&mut self, opts: MaskTransferOptions<'_>) {
        let rgb = u32::from_str_radix(opts.backdrop.trim(), 16).unwrap_or(0);
        let bg = 0.3 * ((rgb >> 16) & 255) as f64
            + 0.59 * ((rgb >> 8) & 255) as f64
            + 0.11 * (rgb & 255) as f64;
        let transfer: Vec<u16> = opts.transfer.encode_utf16().collect();
        let has_transfer = !transfer.is_empty();
        let data = self.pixmap.data_mut();
        for px in data.chunks_exact_mut(4) {
            let alpha = px[3];
            let gray = if opts.luminosity {
                if alpha == 0 {
                    0.0
                } else {
                    let inv = 255.0 / alpha as f64;
                    let r = (px[0] as f64 * inv).clamp(0.0, 255.0);
                    let g = (px[1] as f64 * inv).clamp(0.0, 255.0);
                    let b = (px[2] as f64 * inv).clamp(0.0, 255.0);
                    0.3 * r + 0.59 * g + 0.11 * b
                }
            } else {
                255.0
            };
            let val = ((alpha as f64 * gray + (255.0 - alpha as f64) * bg) / 255.0).round() as i32;
            let new_a = if has_transfer && val >= 0 && (val as usize) < transfer.len() {
                (transfer[val as usize] & 0xff) as u8
            } else {
                val.clamp(0, 255) as u8
            };
            if new_a == 0 {
                px.fill(0);
            } else if alpha == 0 {
                px[0] = 0;
                px[1] = 0;
                px[2] = 0;
                px[3] = new_a;
            } else if new_a != alpha {
                let scale = new_a as f64 / alpha as f64;
                px[0] = clamp_byte(px[0] as f64 * scale).min(new_a);
                px[1] = clamp_byte(px[1] as f64 * scale).min(new_a);
                px[2] = clamp_byte(px[2] as f64 * scale).min(new_a);
                px[3] = new_a;
            }
        }
    }

    pub fn composite_surface(
        &mut self,
        source: &RasterSurface,
        opacity: f64,
        composite: CompositeOp,
        blend: BlendMode,
    ) {
        let op = opacity.clamp(0.0, 1.0);
        if matches!(composite, CompositeOp::SourceOver) && blend != BlendMode::Color {
            let paint = PixmapPaint {
                opacity: op as f32,
                blend_mode: to_skia_blend(blend),
                quality: tiny_skia::FilterQuality::Nearest,
            };
            let mask = self.effective_mask();
            self.pixmap.draw_pixmap(
                0,
                0,
                source.pixmap.as_ref(),
                &paint,
                Transform::identity(),
                mask.as_ref(),
            );
            return;
        }
        let left = self.clip_rect[0].max(0);
        let top = self.clip_rect[1].max(0);
        let right = self.clip_rect[2].min(self.width as i32).min(source.width as i32);
        let bottom = self.clip_rect[3].min(self.height as i32).min(source.height as i32);
        if right <= left || bottom <= top {
            return;
        }
        let sw = source.width as usize;
        let src = source.pixmap.data();
        for y in top..bottom {
            for x in left..right {
                let s_idx = (y as usize * sw + x as usize) * 4;
                let a = src[s_idx + 3];
                let sa = (a as f64 / 255.0) * op;
                if matches!(composite, CompositeOp::SourceOver) && a == 0 {
                    continue;
                }
                let (sr, sg, sb) = if a == 0 {
                    (0, 0, 0)
                } else if a == 255 {
                    (src[s_idx], src[s_idx + 1], src[s_idx + 2])
                } else {
                    let au = a as u32;
                    let half = au / 2;
                    (
                        (((src[s_idx] as u32 * 255) + half) / au).min(255) as u8,
                        (((src[s_idx + 1] as u32 * 255) + half) / au).min(255) as u8,
                        (((src[s_idx + 2] as u32 * 255) + half) / au).min(255) as u8,
                    )
                };
                self.blend_pixel(x, y, sr, sg, sb, sa, blend, composite);
            }
        }
    }

    pub fn export_straight_rgba(&self) -> Vec<u8> {
        unpremultiply_rgba(self.pixmap.data())
    }
}
