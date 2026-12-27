//! Execution context, glyph rendering, tile planning, path painting, dimension
//! resolution, and straight-RGBA PNG encoding helpers.

use std::collections::HashMap;
use std::sync::atomic::{AtomicBool, Ordering};

use tiny_skia::{Path, PathBuilder};

use crate::budget::RenderBudgetLimits;
use crate::chart_cache::ChartTileCache;
use crate::color::parse_css_color;
use crate::cursor::{
    DrawCommand, GlyphRun, PathSegment, RasterMode, RectangleDashSpan, SceneMatrix, SceneRect,
};
use crate::error::RasterError;
use crate::executor::{ExecuteOptions, execute_commands};
use crate::opcodes::{MAX_TILE_REPETITIONS, TILE_REPLAY_WORK};
use crate::path::{parse_svg_path, rect_to_skia_path, segments_to_skia_path};
use crate::raster_hints::{
    bounds_intersect_clip, snap_glyph_transform, snapped_path_rectangles,
    snapped_rect_stroke_path, snapped_text_rule_path,
};
use crate::surface::{CompositeOp, DecodedRasterImage, RasterSurface, unpremultiply_rgba};

#[derive(Copy, Clone, Debug)]
pub(crate) struct RegionHints {
    pub width: f64,
    pub height: f64,
    pub stroke_raster: RasterMode,
    pub glyph_raster: RasterMode,
    pub backing_clip: bool,
}

impl Default for RegionHints {
    fn default() -> Self {
        Self {
            width: 0.0,
            height: 0.0,
            stroke_raster: RasterMode::Integer,
            glyph_raster: RasterMode::Integer,
            backing_clip: false,
        }
    }
}

pub(crate) struct ExecContext<'a> {
    pub target: &'a str,
    pub outlines: Option<&'a HashMap<String, String>>,
    pub compiled_outlines: HashMap<String, Option<Path>>,
    pub images: Option<&'a HashMap<String, DecodedRasterImage>>,
    pub limits: RenderBudgetLimits,
    pub cancel: Option<&'a AtomicBool>,
    pub stroke_raster: RasterMode,
    pub glyph_raster: RasterMode,
    pub region_width: f64,
    pub region_height: f64,
    pub backing_clip: Option<SceneRect>,
    pub chart_cache: &'a mut ChartTileCache,
    pub chart_depth: usize,
    pub command_count: u64,
}

impl<'a> ExecContext<'a> {
    #[allow(clippy::too_many_arguments)]
    pub fn new(
        target: &'a str,
        outlines: Option<&'a HashMap<String, String>>,
        images: Option<&'a HashMap<String, DecodedRasterImage>>,
        limits: RenderBudgetLimits,
        cancel: Option<&'a AtomicBool>,
        hints: RegionHints,
        backing_clip: Option<SceneRect>,
        chart_cache: &'a mut ChartTileCache,
    ) -> Self {
        Self {
            target,
            outlines,
            compiled_outlines: HashMap::new(),
            images,
            limits,
            cancel,
            stroke_raster: hints.stroke_raster,
            glyph_raster: hints.glyph_raster,
            region_width: hints.width,
            region_height: hints.height,
            backing_clip,
            chart_cache,
            chart_depth: 0,
            command_count: 0,
        }
    }

    #[inline]
    pub fn check_cancelled(&self) -> Result<(), RasterError> {
        if let Some(flag) = self.cancel {
            if flag.load(Ordering::Relaxed) {
                return Err(RasterError::Aborted);
            }
        }
        Ok(())
    }

    fn get_outline(&mut self, key: &str) -> Result<Option<Path>, RasterError> {
        if let Some(cached) = self.compiled_outlines.get(key) {
            return Ok(cached.clone());
        }
        if let Some(map) = self.outlines {
            if let Some(svg) = map.get(key) {
                let parsed = parse_svg_path(svg)?;
                self.compiled_outlines.insert(key.to_owned(), parsed.clone());
                return Ok(parsed);
            }
        }
        if key.is_empty() {
            self.compiled_outlines.insert(String::new(), None);
            return Ok(None);
        }
        Err(RasterError::MissingResource(format!(
            "missing glyph outline: {key}"
        )))
    }
}

struct TilePlan {
    matrix: SceneMatrix,
    sx: f64,
    sy: f64,
    tile_width: u32,
    tile_height: u32,
    repeat_x: i64,
    repeat_y: i64,
    should_replay: bool,
}

#[allow(clippy::too_many_arguments)]
fn compute_tile_plan(
    transform: SceneMatrix,
    width: f64,
    height: f64,
    columns: i32,
    rows: i32,
    matrix: SceneMatrix,
    res_x: f64,
    res_y: f64,
    replay_flag: bool,
    cmd_len: usize,
) -> Option<TilePlan> {
    let device = transform.multiply(matrix);
    let det = device.a * device.d - device.b * device.c;
    if !det.is_finite() || det == 0.0 {
        return None;
    }
    if !(width > 0.0 && height > 0.0 && columns > 0 && rows > 0) {
        return None;
    }
    let kx = if device.b.abs() > device.a.abs() {
        -device.b
    } else {
        device.a
    };
    let ky = if device.b.abs() > device.a.abs() {
        device.c - (device.a * device.d) / device.b
    } else {
        device.d - (device.b * device.c) / device.a
    };
    let result_width = (kx * width * columns as f64).abs().ceil();
    let result_height = (ky * height * rows as f64).abs().ceil();
    let sample_x = res_x * transform.a.hypot(transform.b);
    let sample_y = res_y * transform.c.hypot(transform.d);
    let sx = (sample_x * result_width) / ((sample_x * width).ceil().max(1.0) * columns as f64);
    let sy = (sample_y * result_height) / ((sample_y * height).ceil().max(1.0) * rows as f64);
    if !sx.is_finite() || !sy.is_finite() || sx <= 0.0 || sy <= 0.0 {
        return None;
    }
    let tile_width = (sx * width).ceil().max(1.0) as u32;
    let tile_height = (sy * height).ceil().max(1.0) as u32;
    let repeat_x = (columns as i64).max((result_width / tile_width as f64).ceil() as i64);
    let repeat_y = (rows as i64).max((result_height / tile_height as f64).ceil() as i64);
    let work = (columns as i64)
        .saturating_mul(rows as i64)
        .saturating_mul(cmd_len as i64);
    let should_replay =
        replay_flag && repeat_x.saturating_mul(repeat_y) <= 4 && work <= TILE_REPLAY_WORK;
    Some(TilePlan {
        matrix,
        sx,
        sy,
        tile_width,
        tile_height,
        repeat_x,
        repeat_y,
        should_replay,
    })
}

#[allow(clippy::too_many_arguments)]
pub(crate) fn stroke_box(
    surface: &mut RasterSurface,
    x: f64,
    y: f64,
    w: f64,
    h: f64,
    rgba: [u8; 4],
    line_width: f64,
    off: f64,
    stroke_raster: RasterMode,
    screen_fractional: bool,
) -> Result<(), RasterError> {
    let coverage_stroke = stroke_raster == RasterMode::Coverage;
    if off == 0.0
        && !(screen_fractional && !coverage_stroke)
        && stroke_raster != RasterMode::Fractional
    {
        if let Some(snapped) = snapped_rect_stroke_path(
            surface.transform,
            x,
            y,
            w,
            h,
            line_width,
            &surface.style,
            coverage_stroke,
        ) {
            surface.save()?;
            surface.transform = SceneMatrix::IDENTITY;
            let alpha = surface.style.stroke_alpha;
            let res = surface.fill_skia_path(&snapped, rgba, true, alpha);
            let restore_res = surface.restore();
            res?;
            restore_res?;
            return Ok(());
        }
    }
    if let Some(path) = rect_to_skia_path(x, y, w, h) {
        let alpha = surface.style.stroke_alpha;
        surface.stroke_skia_path(&path, rgba, line_width, alpha, off, off)?;
    }
    Ok(())
}

pub(crate) fn render_glyph_runs(
    surface: &mut RasterSurface,
    ctx: &mut ExecContext<'_>,
    runs: &[GlyphRun],
    rgba: [u8; 4],
) -> Result<(), RasterError> {
    let alpha = surface.style.fill_alpha;
    let pixel_size = surface.pixel_centers;
    let effective_mode = if pixel_size {
        RasterMode::Fractional
    } else if surface.integer_screen_glyphs {
        RasterMode::Integer
    } else {
        ctx.glyph_raster
    };
    let mut glyph_count = 0u64;
    for run in runs {
        for glyph in &run.glyphs {
            if (glyph_count & 31) == 0 {
                ctx.check_cancelled()?;
            }
            glyph_count += 1;
            let Some(path) = ctx.get_outline(&glyph.outline)? else {
                continue;
            };
            surface.save()?;
            let res = (|| -> Result<(), RasterError> {
                surface.multiply_transform(SceneMatrix {
                    a: 1.0,
                    b: 0.0,
                    c: 0.0,
                    d: 1.0,
                    e: glyph.x,
                    f: glyph.y,
                });
                surface.multiply_transform(SceneMatrix {
                    a: run.scale_x,
                    b: 0.0,
                    c: 0.0,
                    d: run.scale_y,
                    e: 0.0,
                    f: 0.0,
                });
                let Some(snapped) = snap_glyph_transform(
                    surface.transform,
                    effective_mode,
                    pixel_size,
                    run.upem,
                    run.font_bounds,
                    run.stroke_width,
                ) else {
                    return Ok(());
                };
                surface.transform = snapped;
                surface.fill_skia_path(&path, rgba, false, alpha)?;
                if run.stroke_width > 0.0 {
                    surface.style.join = 0;
                    surface.style.miter = 10.0;
                    surface.style.dash.clear();
                    surface.style.dash_offset = 0.0;
                    surface.stroke_skia_path(&path, rgba, run.stroke_width, alpha, 0.0, 0.0)?;
                }
                Ok(())
            })();
            let restore_res = surface.restore();
            res?;
            restore_res?;
        }
    }
    Ok(())
}

#[allow(clippy::too_many_arguments)]
pub(crate) fn render_tile_command(
    surface: &mut RasterSurface,
    ctx: &mut ExecContext<'_>,
    width: f64,
    height: f64,
    columns: i32,
    rows: i32,
    matrix: SceneMatrix,
    res_x: f64,
    res_y: f64,
    replay_flag: bool,
    commands: &[DrawCommand],
) -> Result<(), RasterError> {
    ctx.check_cancelled()?;
    let Some(plan) = compute_tile_plan(
        surface.transform,
        width,
        height,
        columns,
        rows,
        matrix,
        res_x,
        res_y,
        replay_flag,
        commands.len(),
    ) else {
        return Ok(());
    };
    if plan.repeat_x.saturating_mul(plan.repeat_y) > MAX_TILE_REPETITIONS {
        return Err(RasterError::LimitExceeded(
            "drawing tile repetitions exceed budget".into(),
        ));
    }
    let m = plan.matrix;
    if plan.should_replay {
        for row in 0..rows {
            for col in 0..columns {
                ctx.check_cancelled()?;
                surface.save()?;
                surface.multiply_transform(SceneMatrix {
                    a: m.a,
                    b: m.b,
                    c: m.c,
                    d: m.d,
                    e: m.e + m.a * width * col as f64 + m.c * height * row as f64,
                    f: m.f + m.b * width * col as f64 + m.d * height * row as f64,
                });
                let res = execute_commands(surface, ctx, commands);
                let restore_res = surface.restore();
                res?;
                restore_res?;
            }
        }
        return Ok(());
    }

    let tw = plan.tile_width;
    let th = plan.tile_height;
    let tile_pixels = u64::from(tw).saturating_mul(u64::from(th));
    if tw > ctx.limits.max_edge
        || th > ctx.limits.max_edge
        || tile_pixels > ctx.limits.max_pixels
        || tile_pixels.saturating_mul(4) > ctx.limits.max_working_set_bytes
    {
        return Err(RasterError::LimitExceeded(format!(
            "tile surface {tw}x{th} exceeds budget"
        )));
    }

    let mut tile_surface = surface.create_layer_surface(tw, th)?;
    tile_surface.transform = SceneMatrix {
        a: plan.sx,
        b: 0.0,
        c: 0.0,
        d: plan.sy,
        e: 0.0,
        f: 0.0,
    };
    execute_commands(&mut tile_surface, ctx, commands)?;

    let cell_world = surface.transform.multiply(m);
    let Some(inv) = cell_world.invert() else {
        return Ok(());
    };
    let total_w = width * columns as f64;
    let total_h = height * rows as f64;
    let corners = [
        cell_world.transform_point(0.0, 0.0),
        cell_world.transform_point(total_w, 0.0),
        cell_world.transform_point(total_w, total_h),
        cell_world.transform_point(0.0, total_h),
    ];
    let mut min_x = f64::INFINITY;
    let mut min_y = f64::INFINITY;
    let mut max_x = f64::NEG_INFINITY;
    let mut max_y = f64::NEG_INFINITY;
    for (cx, cy) in corners {
        min_x = min_x.min(cx);
        max_x = max_x.max(cx);
        min_y = min_y.min(cy);
        max_y = max_y.max(cy);
    }
    let left = surface.clip_rect[0].max(min_x.floor() as i32);
    let top = surface.clip_rect[1].max(min_y.floor() as i32);
    let right = surface.clip_rect[2].min(max_x.ceil() as i32);
    let bottom = surface.clip_rect[3].min(max_y.ceil() as i32);
    let tile_straight = unpremultiply_rgba(tile_surface.pixmap.data());
    let tw_usize = tw as usize;
    let blend = surface.style.blend;

    for py in top..bottom {
        if (py & 15) == 0 {
            ctx.check_cancelled()?;
        }
        for px in left..right {
            let (ux, uy) = inv.transform_point(px as f64 + 0.5, py as f64 + 0.5);
            if ux < 0.0 || ux >= total_w || uy < 0.0 || uy >= total_h {
                continue;
            }
            let cell_x = ux.rem_euclid(width);
            let cell_y = uy.rem_euclid(height);
            let tx = ((cell_x / width) * tw as f64).floor().clamp(0.0, (tw - 1) as f64) as usize;
            let ty = ((cell_y / height) * th as f64).floor().clamp(0.0, (th - 1) as f64) as usize;
            let idx = (ty * tw_usize + tx) * 4;
            let sa = tile_straight[idx + 3] as f64 / 255.0;
            if sa > 0.0 {
                surface.blend_pixel(
                    px,
                    py,
                    tile_straight[idx],
                    tile_straight[idx + 1],
                    tile_straight[idx + 2],
                    sa,
                    blend,
                    CompositeOp::SourceOver,
                );
            }
        }
    }
    Ok(())
}

#[allow(clippy::too_many_arguments)]
pub(crate) fn execute_paint_path(
    surface: &mut RasterSurface,
    paint: &crate::cursor::PathPaint,
    stroke_raster: RasterMode,
    dash_pieces: Option<&[Vec<(f64, f64)>]>,
    outline: Option<&[PathSegment]>,
    stroke_bounds: Option<[f64; 4]>,
    rect_dashes: Option<&[RectangleDashSpan]>,
    text_rule: bool,
) -> Result<(), RasterError> {
    let off = if surface.pixel_centers { 0.5 } else { 0.0 };
    if !paint.fill.is_empty() {
        let fill_color = parse_css_color(&paint.fill)?;
        if let Some(path) = segments_to_skia_path(&paint.path) {
            let even_odd = surface.style.even_odd;
            let fill_alpha = surface.style.fill_alpha;
            if off != 0.0 {
                surface.save()?;
                surface.transform.e += off;
                surface.transform.f += off;
                let res = surface.fill_skia_path(&path, fill_color, even_odd, fill_alpha);
                let restore_res = surface.restore();
                res?;
                restore_res?;
            } else {
                surface.fill_skia_path(&path, fill_color, even_odd, fill_alpha)?;
            }
        }
    }
    if paint.stroke.is_empty() {
        return Ok(());
    }
    let stroke_color = parse_css_color(&paint.stroke)?;
    let stroke_alpha = surface.style.stroke_alpha;
    let coverage_stroke = stroke_raster == RasterMode::Coverage;
    let fractional_stroke = stroke_raster == RasterMode::Fractional;
    if off == 0.0 {
        if let Some(bounds) = stroke_bounds {
            if !bounds_intersect_clip(surface.transform, bounds, surface.clip_rect) {
                return Ok(());
            }
        }
        if !fractional_stroke {
            if let Some(outline_segs) = outline.filter(|s| !s.is_empty()) {
                if let Some(outline_path) = segments_to_skia_path(outline_segs) {
                    surface.fill_skia_path(&outline_path, stroke_color, false, stroke_alpha)?;
                    return Ok(());
                }
            }
        }
        if text_rule {
            if let Some(rule_path) =
                snapped_text_rule_path(surface.transform, &paint.path, paint.line_width)
            {
                surface.save()?;
                surface.transform = SceneMatrix::IDENTITY;
                let res = surface.fill_skia_path(&rule_path, stroke_color, false, stroke_alpha);
                let restore_res = surface.restore();
                res?;
                restore_res?;
                return Ok(());
            }
        }
        if !fractional_stroke {
            if let Some((fill_path, dash_clip)) = snapped_path_rectangles(
                surface.transform,
                &paint.path,
                paint.line_width,
                &surface.style,
                &paint.stroke_geometry,
                coverage_stroke,
                rect_dashes,
            ) {
                surface.save()?;
                surface.transform = SceneMatrix::IDENTITY;
                let res = (|| -> Result<(), RasterError> {
                    if let Some(clip_path) = dash_clip {
                        surface.clip_to_path(&clip_path, false, None)?;
                    }
                    surface.fill_skia_path(&fill_path, stroke_color, true, stroke_alpha)
                })();
                let restore_res = surface.restore();
                res?;
                restore_res?;
                return Ok(());
            }
        }
    }
    if let Some(pieces) = dash_pieces.filter(|p| !p.is_empty()) {
        let mut pb = PathBuilder::new();
        for poly in pieces {
            for (i, &(x, y)) in poly.iter().enumerate() {
                if x.is_finite() && y.is_finite() {
                    if i == 0 {
                        pb.move_to(x as f32, y as f32);
                    } else {
                        pb.line_to(x as f32, y as f32);
                    }
                }
            }
        }
        if let Some(path) = pb.finish() {
            surface.save()?;
            surface.style.dash.clear();
            surface.style.dash_offset = 0.0;
            let alpha = surface.style.stroke_alpha;
            let res = surface.stroke_skia_path(&path, stroke_color, paint.line_width, alpha, off, off);
            let restore_res = surface.restore();
            res?;
            restore_res?;
        }
    } else if let Some(path) = segments_to_skia_path(&paint.path) {
        let alpha = surface.style.stroke_alpha;
        surface.stroke_skia_path(&path, stroke_color, paint.line_width, alpha, off, off)?;
    }
    Ok(())
}


/// Resolve output dimensions and `(scale_x, scale_y)` from scene region dimensions and options.
pub(crate) fn resolve_dimensions(
    region_w: f64,
    region_h: f64,
    options: &ExecuteOptions<'_>,
    target: &str,
) -> Result<(u32, u32, f64, f64), RasterError> {
    if options.width.is_some() || options.height.is_some() {
        if !(region_w > 0.0 && region_h > 0.0) {
            return Err(RasterError::invalid_scene(
                format!("invalid scene region dimensions {region_w}x{region_h}"),
                target,
                -1,
            ));
        }
        let width = match options.width {
            Some(w) => w,
            None => ((region_w * options.height.unwrap() as f64) / region_h)
                .ceil()
                .max(1.0) as u32,
        };
        let height = match options.height {
            Some(h) => h,
            None => ((region_h * options.width.unwrap() as f64) / region_w)
                .ceil()
                .max(1.0) as u32,
        };
        if width == 0 || height == 0 {
            return Err(RasterError::InvalidOperation(format!(
                "render dimensions must be positive ({width}x{height})"
            )));
        }
        Ok((width, height, width as f64 / region_w, height as f64 / region_h))
    } else {
        let scale = options.scale.unwrap_or(1.0);
        if !scale.is_finite() || scale <= 0.0 {
            return Err(RasterError::InvalidOperation(format!(
                "render scale must be a positive finite number (got {scale})"
            )));
        }
        let width = (region_w * scale).ceil().max(1.0) as u32;
        let height = (region_h * scale).ceil().max(1.0) as u32;
        Ok((width, height, scale, scale))
    }
}

/// Encode straight-alpha RGBA8888 pixels as a PNG using the `png` crate.
pub fn encode_png_rgba(width: u32, height: u32, rgba: &[u8]) -> Result<Vec<u8>, RasterError> {
    let expected = (width as usize)
        .checked_mul(height as usize)
        .and_then(|p| p.checked_mul(4))
        .ok_or_else(|| RasterError::EncodingError("PNG dimensions overflow".into()))?;
    if rgba.len() != expected {
        return Err(RasterError::EncodingError(format!(
            "RGBA length {} does not match {width}x{height}x4 ({expected})",
            rgba.len()
        )));
    }
    let mut out = Vec::new();
    {
        let mut encoder = png::Encoder::new(&mut out, width, height);
        encoder.set_color(png::ColorType::Rgba);
        encoder.set_depth(png::BitDepth::Eight);
        let mut writer = encoder
            .write_header()
            .map_err(|e| RasterError::EncodingError(e.to_string()))?;
        writer
            .write_image_data(rgba)
            .map_err(|e| RasterError::EncodingError(e.to_string()))?;
    }
    Ok(out)
}

