//! ODC2 scene execution engine backed by `tiny-skia`.

use std::collections::HashMap;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};

use tiny_skia::Pixmap;

use crate::budget::{
    RenderBudgetLimits, RenderOutput, WorkingSetTracker, plan_render_tiles,
    validate_and_estimate_render,
};
use crate::chart_cache::ChartTileCache;
use crate::color::parse_css_color;
use crate::cursor::{
    ClipTarget, DrawCommand, RasterMode, SceneMatrix, SceneRect, decode_region_commands,
    parse_scene_index,
};
use crate::error::RasterError;
pub use crate::executor_helpers::encode_png_rgba;
pub(crate) use crate::executor_helpers::{ExecContext, RegionHints, resolve_dimensions};
use crate::executor_helpers::{
    execute_paint_path, render_glyph_runs, render_tile_command, stroke_box,
};
#[cfg(test)]
pub(crate) use crate::executor_png::png_encode_overhead_bytes;
pub(crate) use crate::executor_png::{encode_tracked_output, validate_png_encode_working_set};
use crate::opcodes::MAX_CHART_NESTING_DEPTH;
use crate::path::segments_to_skia_path;
use crate::raster_hints::{align_image_frame_matrix, drawing_backing_clip, js_round};
use crate::surface::{
    CompositeOp, DecodedRasterImage, MaskTransferOptions, RasterSurface, RenderBackground,
};

#[derive(Clone, Debug, Default)]
pub struct ExecuteOptions<'a> {
    pub scale: Option<f64>,
    pub width: Option<u32>,
    pub height: Option<u32>,
    pub region_index: usize,
    pub target: Option<&'a str>,
    pub outlines: Option<&'a HashMap<String, String>>,
    pub images: Option<&'a HashMap<String, DecodedRasterImage>>,
    pub background: RenderBackground,
    pub limits: RenderBudgetLimits,
    pub output: RenderOutput,
    pub cancel: Option<&'a AtomicBool>,
    /// Optional chunk edge in device pixels for tiled/chunked rendering.
    pub tile_size: Option<u32>,
}

#[derive(Clone, Debug)]
pub struct ExecutedRgbaScene {
    pub width: u32,
    pub height: u32,
    pub stride: u32,
    /// Straight-alpha RGBA8888 pixel buffer (`stride * height` bytes).
    pub rgba: Vec<u8>,
    pub peak_working_set_bytes: u64,
}

#[derive(Clone, Debug)]
pub struct ExecutedScene {
    pub width: u32,
    pub height: u32,
    pub stride: u32,
    pub output: RenderOutput,
    /// Encoded PNG bytes or straight-alpha RGBA8888 bytes depending on `output`.
    pub bytes: Vec<u8>,
    pub peak_working_set_bytes: u64,
}


#[derive(Copy, Clone, Debug)]
enum ChartClipScope {
    Rect(SceneRect),
    Transform,
}

#[derive(Default)]
pub(crate) struct ScopeTracker {
    root: Option<SceneMatrix>,
    scopes: Vec<(Option<ChartClipScope>, bool)>,
    style_modified: bool,
}

impl ScopeTracker {
    fn root(matrix: SceneMatrix) -> Self {
        Self {
            root: Some(matrix),
            scopes: Vec::new(),
            style_modified: false,
        }
    }

    fn nested() -> Self {
        Self::default()
    }
}

/// Execute a slice of decoded `DrawCommand`s onto `surface`.
pub(crate) fn execute_commands(
    surface: &mut RasterSurface,
    ctx: &mut ExecContext<'_>,
    commands: &[DrawCommand],
) -> Result<(), RasterError> {
    let mut tracker = ScopeTracker::nested();
    execute_commands_scoped(surface, ctx, commands, &mut tracker)
}

pub(crate) fn execute_commands_scoped(
    surface: &mut RasterSurface,
    ctx: &mut ExecContext<'_>,
    commands: &[DrawCommand],
    scope: &mut ScopeTracker,
) -> Result<(), RasterError> {
    let base_depth = surface.stack_depth();
    for command in commands {
        if (ctx.command_count & 63) == 0 {
            ctx.check_cancelled()?;
        }
        ctx.command_count += 1;
        execute_single_command(surface, ctx, command, scope)?;
    }
    if surface.stack_depth() != base_depth {
        return Err(RasterError::invalid_scene(
            "unclosed clip or transform in FlatSceneBuffer",
            ctx.target,
            -1,
        ));
    }
    Ok(())
}

pub(crate) fn execute_single_command(
    surface: &mut RasterSurface,
    ctx: &mut ExecContext<'_>,
    command: &DrawCommand,
    scope: &mut ScopeTracker,
) -> Result<(), RasterError> {
    match command {
        DrawCommand::FillRect {
            rect,
            color,
            screen_fractional,
        } => {
            let eff_rect = if scope.scopes.len() == 1 {
                if let Some(bc) = ctx.backing_clip {
                    if rect.x == 0.0
                        && rect.y == 0.0
                        && (rect.width == ctx.region_width
                            || rect.width == (ctx.region_width as f32) as f64)
                        && (rect.height == ctx.region_height
                            || rect.height == (ctx.region_height as f32) as f64)
                    {
                        bc
                    } else {
                        *rect
                    }
                } else {
                    *rect
                }
            } else {
                *rect
            };
            let rgba = parse_css_color(color)?;
            let m = surface.transform;
            if !surface.pixel_centers
                && !*screen_fractional
                && surface.style.fill_alpha == 1.0
                && surface.style.blend == crate::cursor::BlendMode::Normal
                && m.b == 0.0
                && m.c == 0.0
                && eff_rect.width > 0.0
                && eff_rect.height > 0.0
            {
                let ax = m.a * eff_rect.x + m.e;
                let ay = m.d * eff_rect.y + m.f;
                let bx = m.a * (eff_rect.x + eff_rect.width) + m.e;
                let by = m.d * (eff_rect.y + eff_rect.height) + m.f;
                let lx = js_round(ax.min(bx));
                let rx = js_round(ax.max(bx));
                let ty = js_round(ay.min(by));
                let by2 = js_round(ay.max(by));
                if rx > lx && by2 > ty {
                    surface.save()?;
                    surface.transform = SceneMatrix::IDENTITY;
                    let res = surface.fill_rect_raw(lx, ty, rx - lx, by2 - ty, rgba, 1.0);
                    let restore_res = surface.restore();
                    res?;
                    restore_res?;
                    return Ok(());
                }
            }
            let alpha = surface.style.fill_alpha;
            surface.fill_rect_raw(eff_rect.x, eff_rect.y, eff_rect.width, eff_rect.height, rgba, alpha)?;
        }
        DrawCommand::GradientRect { rect, stops } => {
            let alpha = surface.style.fill_alpha;
            surface.fill_gradient_rect(*rect, stops, None, alpha)?;
        }
        DrawCommand::RadialGradientRect {
            rect,
            stops,
            circles,
        } => {
            let alpha = surface.style.fill_alpha;
            surface.fill_gradient_rect(*rect, stops, Some(*circles), alpha)?;
        }
        DrawCommand::PatternRect {
            rect,
            period,
            mask,
            zero,
            one,
            screen_device,
        } => {
            let alpha = surface.style.fill_alpha;
            surface.fill_pattern_rect(*rect, *period, mask, zero, one, *screen_device, alpha)?;
        }
        DrawCommand::StrokeRect {
            rect,
            color,
            line_width,
            screen_fractional,
        } => {
            let rgba = parse_css_color(color)?;
            let off = if surface.pixel_centers { 0.5 } else { 0.0 };
            stroke_box(
                surface,
                rect.x,
                rect.y,
                rect.width,
                rect.height,
                rgba,
                *line_width,
                off,
                ctx.stroke_raster,
                *screen_fractional,
            )?;
        }
        DrawCommand::Glyphs { x, y, color, runs } => {
            let rgba = parse_css_color(color)?;
            surface.save()?;
            surface.multiply_transform(SceneMatrix {
                a: 1.0,
                b: 0.0,
                c: 0.0,
                d: 1.0,
                e: *x,
                f: *y,
            });
            let res = render_glyph_runs(surface, ctx, runs, rgba);
            let restore_res = surface.restore();
            res?;
            restore_res?;
        }
        DrawCommand::Image {
            rect,
            key,
            interpolate,
            preserve_pixels,
            crop,
        } => {
            let img = ctx.images.and_then(|m| m.get(key));
            surface.draw_rgba_image(img, *rect, *interpolate, *preserve_pixels, *crop)?;
        }
        DrawCommand::BitmapGlyph {
            rect,
            key,
            interpolate,
            ppem_x: _,
            ppem_y: _,
            opacity,
        } => {
            if *opacity <= 0.0 {
                return Ok(());
            }
            if let Some(img) = ctx.images.and_then(|m| m.get(key)) {
                let prev_alpha = surface.style.fill_alpha;
                surface.style.fill_alpha = prev_alpha * *opacity;
                let res = surface.draw_rgba_image(Some(img), *rect, *interpolate, false, None);
                surface.style.fill_alpha = prev_alpha;
                res?;
            }
        }
        DrawCommand::ImageRow {
            key,
            interpolate,
            preserve_pixels,
            y,
            width,
            height,
            x_positions,
        } => {
            let img = ctx.images.and_then(|m| m.get(key));
            for &x in x_positions {
                ctx.check_cancelled()?;
                surface.draw_rgba_image(
                    img,
                    SceneRect {
                        x,
                        y: *y,
                        width: *width,
                        height: *height,
                    },
                    *interpolate,
                    *preserve_pixels,
                    None,
                )?;
            }
        }
        DrawCommand::Path { paint } => {
            execute_paint_path(surface, paint, ctx.stroke_raster, None, None, None, None, false)?;
        }
        DrawCommand::OutlinedPath {
            paint,
            outline,
            stroke_bounds,
        } => {
            execute_paint_path(
                surface,
                paint,
                ctx.stroke_raster,
                None,
                Some(outline),
                *stroke_bounds,
                None,
                false,
            )?;
        }
        DrawCommand::DashedPath { paint, pieces } => {
            execute_paint_path(
                surface,
                paint,
                ctx.stroke_raster,
                Some(pieces),
                None,
                None,
                None,
                false,
            )?;
        }
        DrawCommand::RectangleDashedPath { paint, spans } => {
            execute_paint_path(
                surface,
                paint,
                ctx.stroke_raster,
                None,
                None,
                None,
                Some(spans),
                false,
            )?;
        }
        DrawCommand::TextRule { paint } => {
            execute_paint_path(surface, paint, ctx.stroke_raster, None, None, None, None, true)?;
        }
        DrawCommand::Transform { matrix } => {
            surface.save()?;
            scope.scopes.push((
                scope.root.map(|_| ChartClipScope::Transform),
                scope.style_modified,
            ));
            surface.multiply_transform(*matrix);
        }
        DrawCommand::ClipRect { rect, shading } => {
            surface.save()?;
            scope.scopes.push((
                scope.root.map(|_| ChartClipScope::Rect(*rect)),
                scope.style_modified,
            ));
            surface.clip_to_rect(rect.x, rect.y, rect.width, rect.height, shading.as_ref())?;
        }
        DrawCommand::ImageFrame { rect } => {
            surface.save()?;
            scope.scopes.push((None, scope.style_modified));
            if ctx.stroke_raster != RasterMode::Coverage {
                if let Some(aligned) = align_image_frame_matrix(surface.transform, *rect) {
                    surface.transform = aligned;
                }
            }
            surface.clip_to_rect(rect.x, rect.y, rect.width, rect.height, None)?;
        }
        DrawCommand::Style { style } => {
            surface.style = style.clone();
            scope.style_modified = true;
        }
        DrawCommand::PixelCenters => {
            surface.pixel_centers = true;
        }
        DrawCommand::IntegerScreenGlyphs => {
            surface.integer_screen_glyphs = true;
        }
        DrawCommand::Restore => {
            surface.restore()?;
            if let Some((_, prev_mod)) = scope.scopes.pop() {
                scope.style_modified = prev_mod;
            }
        }
        DrawCommand::ClipPath {
            even_odd,
            target,
            shading,
        } => {
            surface.save()?;
            scope.scopes.push((None, scope.style_modified));
            match target {
                ClipTarget::Rect([l, t, r, b]) => {
                    surface.clip_to_rect(*l, *t, *r - *l, *b - *t, shading.as_ref())?;
                }
                ClipTarget::Path(segs) => {
                    if let Some(path) = segments_to_skia_path(segs) {
                        surface.clip_to_path(&path, *even_odd, shading.as_ref())?;
                    } else {
                        surface.clip_rect = [0, 0, 0, 0];
                    }
                }
            }
        }
        DrawCommand::Layer { opacity, commands } => {
            ctx.check_cancelled()?;
            let mut layer = surface.create_layer_surface(surface.width, surface.height)?;
            layer.transform = surface.transform;
            execute_commands(&mut layer, ctx, commands)?;
            let blend = surface.style.blend;
            surface.composite_surface(&layer, *opacity, CompositeOp::SourceOver, blend)?;
        }
        DrawCommand::Mask {
            luminosity,
            backdrop,
            transfer,
            mask,
            commands,
        } => {
            ctx.check_cancelled()?;
            let mut target_layer = surface.create_layer_surface(surface.width, surface.height)?;
            target_layer.transform = surface.transform;
            execute_commands(&mut target_layer, ctx, commands)?;
            {
                let mut mask_layer =
                    target_layer.create_layer_surface(surface.width, surface.height)?;
                mask_layer.transform = surface.transform;
                execute_commands(&mut mask_layer, ctx, mask)?;
                if *luminosity || !transfer.is_empty() {
                    mask_layer.apply_mask_transfer(MaskTransferOptions {
                        luminosity: *luminosity,
                        backdrop,
                        transfer,
                    });
                }
                target_layer.composite_surface(
                    &mask_layer,
                    1.0,
                    CompositeOp::DestinationIn,
                    crate::cursor::BlendMode::Normal,
                )?;
            }
            let blend = surface.style.blend;
            surface.composite_surface(&target_layer, 1.0, CompositeOp::SourceOver, blend)?;
        }
        DrawCommand::Tile {
            width,
            height,
            columns,
            rows,
            matrix,
            resolution_x,
            resolution_y,
            replay,
            commands,
        } => {
            render_tile_command(
                surface,
                ctx,
                *width,
                *height,
                *columns,
                *rows,
                *matrix,
                *resolution_x,
                *resolution_y,
                *replay,
                commands,
            )?;
        }
        DrawCommand::ChartTile { key, commands } => {
            ctx.check_cancelled()?;
            if ctx.chart_depth >= MAX_CHART_NESTING_DEPTH {
                return Err(RasterError::LimitExceeded(format!(
                    "nested chart tile depth exceeds {MAX_CHART_NESTING_DEPTH}"
                )));
            }
            let page = ctx.backing_clip.or_else(|| match scope.scopes.first().and_then(|s| s.0) {
                Some(ChartClipScope::Rect(r)) => Some(r),
                _ => None,
            });
            let pane = match scope.scopes.get(1).and_then(|s| s.0) {
                Some(ChartClipScope::Rect(r)) => Some(r),
                _ => None,
            };
            let chart = match scope.scopes.get(2).and_then(|s| s.0) {
                Some(ChartClipScope::Rect(r)) => Some(r),
                _ => None,
            };
            let fourth_is_transform = matches!(
                scope.scopes.get(3).and_then(|s| s.0),
                Some(ChartClipScope::Transform)
            );
            let eligible = scope.root.filter(|_| {
                scope.scopes.len() == 4
                    && !scope.style_modified
                    && !surface.pixel_centers
                    && !surface.integer_screen_glyphs
                    && fourth_is_transform
            });
            if let (Some(root), Some(page), Some(pane), Some(chart)) = (eligible, page, pane, chart) {
                let mut cache = std::mem::take(ctx.chart_cache);
                let mode = ctx.glyph_raster;
                ctx.chart_depth += 1;
                let res = cache.paint(
                    surface,
                    root,
                    mode,
                    page,
                    pane,
                    chart,
                    commands,
                    key,
                    None,
                    |surf| execute_commands(surf, ctx, commands),
                );
                ctx.chart_depth -= 1;
                *ctx.chart_cache = cache;
                res?;
            } else {
                ctx.chart_depth += 1;
                let res = execute_commands(surface, ctx, commands);
                ctx.chart_depth -= 1;
                res?;
            }
        }
    }
    Ok(())
}


#[allow(clippy::too_many_arguments)]
pub(crate) fn render_commands_to_pixmap_tracked(
    commands: &[DrawCommand],
    width: u32,
    height: u32,
    scale_x: f64,
    scale_y: f64,
    options: &ExecuteOptions<'_>,
    target: &str,
    scene_bytes_len: u64,
    hints: RegionHints,
    chart_cache: &mut ChartTileCache,
) -> Result<(Pixmap, Arc<Mutex<WorkingSetTracker>>), RasterError> {
    const TILE_GUTTER: u32 = 8;
    let limits = options.limits;
    let working_layers = if options.tile_size.is_some() { 1 } else { 2 };
    let pixels = u64::from(width)
        .checked_mul(u64::from(height))
        .ok_or_else(|| RasterError::LimitExceeded("render pixel count overflows".into()))?;
    let full_surface_bytes = pixels
        .checked_mul(4)
        .ok_or_else(|| RasterError::LimitExceeded("surface bytes overflows".into()))?;
    let _estimate = if let Some(tile_size) = options.tile_size {
        let tiles = plan_render_tiles(width, height, tile_size)?;
        let max_tile_w = tiles
            .iter()
            .map(|t| {
                let pl = t.x.min(TILE_GUTTER);
                let pr = width.saturating_sub(t.x + t.width).min(TILE_GUTTER);
                t.width + pl + pr
            })
            .max()
            .unwrap_or(1);
        let max_tile_h = tiles
            .iter()
            .map(|t| {
                let pt = t.y.min(TILE_GUTTER);
                let pb = height.saturating_sub(t.y + t.height).min(TILE_GUTTER);
                t.height + pt + pb
            })
            .max()
            .unwrap_or(1);
        // Validate full target canvas bounds before estimating the tile scratch surface.
        if width > limits.max_edge || height > limits.max_edge {
            return Err(RasterError::LimitExceeded(format!(
                "render edge {} exceeds max_edge {}",
                width.max(height),
                limits.max_edge
            )));
        }
        if pixels > limits.max_pixels {
            return Err(RasterError::LimitExceeded(format!(
                "render pixel count {pixels} exceeds max_pixels {}",
                limits.max_pixels
            )));
        }
        if full_surface_bytes > (i32::MAX as u64) {
            return Err(RasterError::LimitExceeded(format!(
                "surface bytes {full_surface_bytes} exceeds signed 32-bit buffer limit"
            )));
        }
        if options.output == RenderOutput::Rgba && full_surface_bytes > limits.max_output_bytes {
            return Err(RasterError::LimitExceeded(format!(
                "estimated RGBA output bytes {full_surface_bytes} exceeds max_output_bytes {}",
                limits.max_output_bytes
            )));
        }
        let extra_bytes = scene_bytes_len
            .checked_add(full_surface_bytes)
            .ok_or_else(|| RasterError::LimitExceeded("working set overflows".into()))?;
        let estimate = validate_and_estimate_render(
            max_tile_w,
            max_tile_h,
            options.output,
            limits,
            working_layers,
            extra_bytes,
        )?;
        match options.output {
            RenderOutput::Rgba => {
                let encode_peak = extra_bytes
                    .checked_add(full_surface_bytes)
                    .ok_or_else(|| RasterError::LimitExceeded("working set overflows".into()))?;
                if encode_peak > limits.max_working_set_bytes {
                    return Err(RasterError::LimitExceeded(format!(
                        "estimated RGBA working set {encode_peak} exceeds max_working_set_bytes {}",
                        limits.max_working_set_bytes
                    )));
                }
            }
            RenderOutput::Png => {
                validate_png_encode_working_set(width, options.output, limits, extra_bytes)?;
            }
        }
        estimate
    } else {
        let estimate = validate_and_estimate_render(
            width,
            height,
            options.output,
            limits,
            working_layers,
            scene_bytes_len,
        )?;
        let base_live = scene_bytes_len
            .checked_add(full_surface_bytes)
            .ok_or_else(|| RasterError::LimitExceeded("working set overflows".into()))?;
        validate_png_encode_working_set(width, options.output, limits, base_live)?;
        estimate
    };

    let tracker = Arc::new(Mutex::new(WorkingSetTracker::new(
        limits.max_working_set_bytes,
    )?));
    {
        tracker
            .lock()
            .map_err(|_| RasterError::InvalidOperation("tracker lock poisoned".into()))?
            .reserve(scene_bytes_len, "scene")?;
    }

    let pixmap = if let Some(tile_size) = options.tile_size {
        let tiles = plan_render_tiles(width, height, tile_size)?;
        {
            tracker
                .lock()
                .map_err(|_| RasterError::InvalidOperation("tracker lock poisoned".into()))?
                .reserve(full_surface_bytes, "full-pixmap")?;
        }
        let mut full = match Pixmap::new(width, height) {
            Some(p) => p,
            None => {
                if let Ok(mut guard) = tracker.lock() {
                    guard.release(full_surface_bytes);
                }
                return Err(RasterError::LimitExceeded(format!(
                    "failed to allocate pixmap {width}x{height}"
                )));
            }
        };
        let full_w = width as usize;
        for tile in tiles {
            if let Some(flag) = options.cancel {
                if flag.load(Ordering::Relaxed) {
                    return Err(RasterError::Aborted);
                }
            }
            let pad_left = tile.x.min(TILE_GUTTER);
            let pad_top = tile.y.min(TILE_GUTTER);
            let pad_right = width.saturating_sub(tile.x + tile.width).min(TILE_GUTTER);
            let pad_bottom = height.saturating_sub(tile.y + tile.height).min(TILE_GUTTER);
            let alloc_w = tile.width + pad_left + pad_right;
            let alloc_h = tile.height + pad_top + pad_bottom;
            let mut surface = RasterSurface::new(
                alloc_w,
                alloc_h,
                options.background,
                0,
                Some(tracker.clone()),
            )?;
            surface.transform = SceneMatrix {
                a: scale_x,
                b: 0.0,
                c: 0.0,
                d: scale_y,
                e: -((tile.x - pad_left) as f64),
                f: -((tile.y - pad_top) as f64),
            };
            let mut ctx = ExecContext::new(
                target,
                options.outlines,
                options.images,
                limits,
                options.cancel,
                hints,
                None,
                chart_cache,
            );
            execute_commands(&mut surface, &mut ctx, commands)?;
            let src = surface.pixmap.data();
            let dst = full.data_mut();
            let tw = tile.width as usize;
            let sw = alloc_w as usize;
            for row in 0..tile.height as usize {
                let s_off = ((pad_top as usize + row) * sw + pad_left as usize) * 4;
                let d_off = ((tile.y as usize + row) * full_w + tile.x as usize) * 4;
                dst[d_off..d_off + tw * 4].copy_from_slice(&src[s_off..s_off + tw * 4]);
            }
        }
        full
    } else {
        let mut surface =
            RasterSurface::new(width, height, options.background, 0, Some(tracker.clone()))?;
        surface.transform = SceneMatrix {
            a: scale_x,
            b: 0.0,
            c: 0.0,
            d: scale_y,
            e: 0.0,
            f: 0.0,
        };
        let backing_clip = drawing_backing_clip(
            width,
            height,
            hints.width,
            hints.height,
            hints.backing_clip,
            surface.transform,
        );
        let root_matrix = surface.transform;
        let mut ctx = ExecContext::new(
            target,
            options.outlines,
            options.images,
            limits,
            options.cancel,
            hints,
            backing_clip,
            chart_cache,
        );
        let mut scope = ScopeTracker::root(root_matrix);
        execute_commands_scoped(&mut surface, &mut ctx, commands, &mut scope)?;
        // Track the owned pixmap copy while surface is still alive, then release surface bytes on Drop.
        {
            tracker
                .lock()
                .map_err(|_| RasterError::InvalidOperation("tracker lock poisoned".into()))?
                .reserve(full_surface_bytes, "full-pixmap")?;
        }
        surface.pixmap.clone()
    };

    Ok((pixmap, tracker))
}

/// Validate and execute an ODC2 flat scene region into straight-alpha RGBA8888 pixels.
pub fn execute_flat_scene_rgba(
    scene_bytes: &[u8],
    options: &ExecuteOptions<'_>,
) -> Result<ExecutedRgbaScene, RasterError> {
    let mut cache = ChartTileCache::new();
    execute_flat_scene_rgba_with_cache(scene_bytes, options, &mut cache)
}

/// Validate and execute an ODC2 flat scene region into straight-alpha RGBA8888 pixels,
/// reusing `chart_cache` across frames.
pub fn execute_flat_scene_rgba_with_cache(
    scene_bytes: &[u8],
    options: &ExecuteOptions<'_>,
    chart_cache: &mut ChartTileCache,
) -> Result<ExecutedRgbaScene, RasterError> {
    if let Some(flag) = options.cancel {
        if flag.load(Ordering::Relaxed) {
            return Err(RasterError::Aborted);
        }
    }
    let default_target = format!("region:{}", options.region_index);
    let target = options.target.unwrap_or(&default_target);
    let index = parse_scene_index(scene_bytes, target)?;
    let header = index.regions.get(options.region_index).ok_or_else(|| {
        RasterError::invalid_scene(
            format!("region index {} out of bounds", options.region_index),
            target,
            -1,
        )
    })?;
    let (width, height, scale_x, scale_y) =
        resolve_dimensions(header.width, header.height, options, target)?;
    let commands = decode_region_commands(scene_bytes, &index, options.region_index, target)?;
    let hints = RegionHints {
        width: header.width,
        height: header.height,
        stroke_raster: header.stroke_raster,
        glyph_raster: header.glyph_raster,
        backing_clip: header.backing_clip,
    };
    let mut opts = options.clone();
    opts.output = RenderOutput::Rgba;
    let (pixmap, tracker) = render_commands_to_pixmap_tracked(
        &commands,
        width,
        height,
        scale_x,
        scale_y,
        &opts,
        target,
        scene_bytes.len() as u64,
        hints,
        chart_cache,
    )?;
    let (rgba, peak) = encode_tracked_output(&pixmap, RenderOutput::Rgba, opts.limits, &tracker)?;
    Ok(ExecutedRgbaScene {
        width,
        height,
        stride: width * 4,
        rgba,
        peak_working_set_bytes: peak,
    })
}

/// Validate and execute an ODC2 flat scene region into PNG or straight-alpha RGBA8888.
pub fn execute_flat_scene(
    scene_bytes: &[u8],
    options: &ExecuteOptions<'_>,
) -> Result<ExecutedScene, RasterError> {
    if let Some(flag) = options.cancel {
        if flag.load(Ordering::Relaxed) {
            return Err(RasterError::Aborted);
        }
    }
    let default_target = format!("region:{}", options.region_index);
    let target = options.target.unwrap_or(&default_target);
    let index = parse_scene_index(scene_bytes, target)?;
    let header = index.regions.get(options.region_index).ok_or_else(|| {
        RasterError::invalid_scene(
            format!("region index {} out of bounds", options.region_index),
            target,
            -1,
        )
    })?;
    let (width, height, scale_x, scale_y) =
        resolve_dimensions(header.width, header.height, options, target)?;
    let commands = decode_region_commands(scene_bytes, &index, options.region_index, target)?;
    let hints = RegionHints {
        width: header.width,
        height: header.height,
        stroke_raster: header.stroke_raster,
        glyph_raster: header.glyph_raster,
        backing_clip: header.backing_clip,
    };
    let mut chart_cache = ChartTileCache::new();
    let (pixmap, tracker) = render_commands_to_pixmap_tracked(
        &commands,
        width,
        height,
        scale_x,
        scale_y,
        options,
        target,
        scene_bytes.len() as u64,
        hints,
        &mut chart_cache,
    )?;
    let (bytes, peak) = encode_tracked_output(&pixmap, options.output, options.limits, &tracker)?;
    Ok(ExecutedScene {
        width,
        height,
        stride: width * 4,
        output: options.output,
        bytes,
        peak_working_set_bytes: peak,
    })
}
