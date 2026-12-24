//! ODC2 scene execution engine backed by `tiny-skia`.

use std::collections::HashMap;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};

use tiny_skia::Pixmap;

use crate::budget::{
    RenderBudgetLimits, RenderOutput, WorkingSetTracker, plan_render_tiles,
    validate_and_estimate_render,
};
use crate::color::parse_css_color;
use crate::cursor::{
    ClipTarget, DrawCommand, SceneMatrix, SceneRect, decode_region_commands, parse_scene_index,
};
use crate::error::RasterError;
pub use crate::executor_helpers::encode_png_rgba;
pub(crate) use crate::executor_helpers::{ExecContext, resolve_dimensions};
use crate::executor_helpers::{
    execute_paint_path, render_glyph_runs, render_tile_command, stroke_box,
};
use crate::path::segments_to_skia_path;
use crate::surface::{
    CompositeOp, DecodedRasterImage, MaskTransferOptions, RasterSurface, RenderBackground,
    unpremultiply_rgba,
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


/// Execute a slice of decoded `DrawCommand`s onto `surface`.
pub(crate) fn execute_commands(
    surface: &mut RasterSurface,
    ctx: &mut ExecContext<'_>,
    commands: &[DrawCommand],
) -> Result<(), RasterError> {
    let base_depth = surface.stack_depth();
    for command in commands {
        if (ctx.command_count & 63) == 0 {
            ctx.check_cancelled()?;
        }
        ctx.command_count += 1;
        execute_single_command(surface, ctx, command)?;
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
) -> Result<(), RasterError> {
    match command {
        DrawCommand::FillRect {
            rect,
            color,
            screen_fractional,
        } => {
            let rgba = parse_css_color(color)?;
            let m = surface.transform;
            if !surface.pixel_centers
                && !*screen_fractional
                && surface.style.fill_alpha == 1.0
                && surface.style.blend == crate::cursor::BlendMode::Normal
                && m.b == 0.0
                && m.c == 0.0
                && rect.width > 0.0
                && rect.height > 0.0
            {
                let ax = m.a * rect.x + m.e;
                let ay = m.d * rect.y + m.f;
                let bx = m.a * (rect.x + rect.width) + m.e;
                let by = m.d * (rect.y + rect.height) + m.f;
                let lx = (ax.min(bx) + 0.5).floor();
                let rx = (ax.max(bx) + 0.5).floor();
                let ty = (ay.min(by) + 0.5).floor();
                let by2 = (ay.max(by) + 0.5).floor();
                if rx > lx && by2 > ty {
                    surface.save()?;
                    surface.transform = SceneMatrix::IDENTITY;
                    surface.fill_rect_raw(lx, ty, rx - lx, by2 - ty, rgba, 1.0);
                    surface.restore()?;
                    return Ok(());
                }
            }
            let alpha = surface.style.fill_alpha;
            surface.fill_rect_raw(rect.x, rect.y, rect.width, rect.height, rgba, alpha);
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
            ..
        } => {
            let rgba = parse_css_color(color)?;
            let off = if surface.pixel_centers { 0.5 } else { 0.0 };
            stroke_box(surface, rect.x, rect.y, rect.width, rect.height, rgba, *line_width, off);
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
        DrawCommand::Path { paint }
        | DrawCommand::OutlinedPath { paint, .. }
        | DrawCommand::RectangleDashedPath { paint, .. }
        | DrawCommand::TextRule { paint } => {
            execute_paint_path(surface, paint, None)?;
        }
        DrawCommand::DashedPath { paint, pieces } => {
            execute_paint_path(surface, paint, Some(pieces))?;
        }
        DrawCommand::Transform { matrix } => {
            surface.save()?;
            surface.multiply_transform(*matrix);
        }
        DrawCommand::ClipRect { rect, shading } => {
            surface.save()?;
            surface.clip_to_rect(rect.x, rect.y, rect.width, rect.height, shading.as_ref());
        }
        DrawCommand::ImageFrame { rect } => {
            surface.save()?;
            surface.clip_to_rect(rect.x, rect.y, rect.width, rect.height, None);
        }
        DrawCommand::Style { style } => {
            surface.style = style.clone();
        }
        DrawCommand::PixelCenters => {
            surface.pixel_centers = true;
        }
        DrawCommand::IntegerScreenGlyphs => {
            surface.integer_screen_glyphs = true;
        }
        DrawCommand::Restore => {
            surface.restore()?;
        }
        DrawCommand::ClipPath {
            even_odd,
            target,
            shading,
        } => {
            surface.save()?;
            match target {
                ClipTarget::Rect([l, t, r, b]) => {
                    surface.clip_to_rect(*l, *t, *r - *l, *b - *t, shading.as_ref());
                }
                ClipTarget::Path(segs) => {
                    if let Some(path) = segments_to_skia_path(segs) {
                        surface.clip_to_path(&path, *even_odd, shading.as_ref());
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
            surface.composite_surface(&layer, *opacity, CompositeOp::SourceOver, blend);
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
                );
            }
            let blend = surface.style.blend;
            surface.composite_surface(&target_layer, 1.0, CompositeOp::SourceOver, blend);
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
        DrawCommand::ChartTile { commands, .. } => {
            ctx.check_cancelled()?;
            execute_commands(surface, ctx, commands)?;
        }
    }
    Ok(())
}


pub(crate) fn render_commands_to_pixmap(
    commands: &[DrawCommand],
    width: u32,
    height: u32,
    scale_x: f64,
    scale_y: f64,
    options: &ExecuteOptions<'_>,
    target: &str,
    scene_bytes_len: u64,
) -> Result<(Pixmap, u64), RasterError> {
    const TILE_GUTTER: u32 = 8;
    let limits = options.limits;
    let working_layers = if options.tile_size.is_some() { 1 } else { 2 };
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
        // Validate full output bounds first for RGBA output.
        let pixels = u64::from(width)
            .checked_mul(u64::from(height))
            .ok_or_else(|| RasterError::LimitExceeded("render pixel count overflows".into()))?;
        let surface_bytes = pixels
            .checked_mul(4)
            .ok_or_else(|| RasterError::LimitExceeded("surface bytes overflows".into()))?;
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
        if options.output == RenderOutput::Rgba && surface_bytes > limits.max_output_bytes {
            return Err(RasterError::LimitExceeded(format!(
                "estimated RGBA output bytes {surface_bytes} exceeds max_output_bytes {}",
                limits.max_output_bytes
            )));
        }
        validate_and_estimate_render(
            max_tile_w,
            max_tile_h,
            options.output,
            limits,
            working_layers,
            scene_bytes_len,
        )?
    } else {
        validate_and_estimate_render(
            width,
            height,
            options.output,
            limits,
            working_layers,
            scene_bytes_len,
        )?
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
        let mut full = Pixmap::new(width, height).ok_or_else(|| {
            RasterError::LimitExceeded(format!("failed to allocate pixmap {width}x{height}"))
        })?;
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
            let mut ctx =
                ExecContext::new(target, options.outlines, options.images, limits, options.cancel);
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
        let mut ctx =
            ExecContext::new(target, options.outlines, options.images, limits, options.cancel);
        execute_commands(&mut surface, &mut ctx, commands)?;
        // Copy out owned pixmap so Drop releases surface bytes properly.
        surface.pixmap.clone()
    };

    let peak = tracker
        .lock()
        .map_err(|_| RasterError::InvalidOperation("tracker lock poisoned".into()))?
        .peak_bytes();
    Ok((pixmap, peak))
}

/// Validate and execute an ODC2 flat scene region into straight-alpha RGBA8888 pixels.
pub fn execute_flat_scene_rgba(
    scene_bytes: &[u8],
    options: &ExecuteOptions<'_>,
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
    let mut opts = options.clone();
    opts.output = RenderOutput::Rgba;
    let (pixmap, peak) = render_commands_to_pixmap(
        &commands,
        width,
        height,
        scale_x,
        scale_y,
        &opts,
        target,
        scene_bytes.len() as u64,
    )?;
    let rgba = unpremultiply_rgba(pixmap.data());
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
    let (pixmap, peak) = render_commands_to_pixmap(
        &commands,
        width,
        height,
        scale_x,
        scale_y,
        options,
        target,
        scene_bytes.len() as u64,
    )?;
    let bytes = match options.output {
        RenderOutput::Rgba => unpremultiply_rgba(pixmap.data()),
        RenderOutput::Png => {
            let png = pixmap
                .encode_png()
                .map_err(|e| RasterError::EncodingError(e.to_string()))?;
            if png.len() as u64 > options.limits.max_output_bytes {
                return Err(RasterError::LimitExceeded(format!(
                    "encoded PNG bytes {} exceeds max_output_bytes {}",
                    png.len(),
                    options.limits.max_output_bytes
                )));
            }
            png
        }
    };
    Ok(ExecutedScene {
        width,
        height,
        stride: width * 4,
        output: options.output,
        bytes,
        peak_working_set_bytes: peak,
    })
}
