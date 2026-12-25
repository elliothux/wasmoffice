//! ODC2 scene execution engine backed by `tiny-skia`.

use std::collections::HashMap;
use std::io::{self, Write};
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


/// Conservative fixed overhead covering `png::StreamWriter`'s deflate encoder and chunk buffer.
pub(crate) const PNG_ENCODER_FIXED_BYTES: u64 = 512 * 1024;

/// Compute `(row_buf_bytes, encoder_state_bytes)` held concurrently during streaming PNG encode.
///
/// Accounts for our reusable straight-RGBA `row_buf` (`width * 4`) plus `png::StreamWriter`'s
/// internal `prev_buf`, `curr_buf`, `filtered_buf` (`3 * width * 4`) and deflate/chunk buffers.
pub(crate) fn png_encode_overhead_bytes(width: u32) -> Result<(u64, u64), RasterError> {
    let row_bytes = u64::from(width)
        .checked_mul(4)
        .ok_or_else(|| RasterError::LimitExceeded("PNG row buffer bytes overflows".into()))?;
    let internal_rows = row_bytes
        .checked_mul(3)
        .ok_or_else(|| RasterError::LimitExceeded("PNG encoder state bytes overflows".into()))?;
    let encoder_state_bytes = PNG_ENCODER_FIXED_BYTES
        .checked_add(internal_rows)
        .ok_or_else(|| RasterError::LimitExceeded("PNG encoder state bytes overflows".into()))?;
    Ok((row_bytes, encoder_state_bytes))
}

/// Validate that `base_live_bytes + row_buf + encoder_state` fits within `max_working_set_bytes`.
pub(crate) fn validate_png_encode_working_set(
    width: u32,
    output: RenderOutput,
    limits: RenderBudgetLimits,
    base_live_bytes: u64,
) -> Result<(), RasterError> {
    if output != RenderOutput::Png {
        return Ok(());
    }
    let (row_bytes, encoder_state_bytes) = png_encode_overhead_bytes(width)?;
    let encode_peak = base_live_bytes
        .checked_add(row_bytes)
        .and_then(|v| v.checked_add(encoder_state_bytes))
        .ok_or_else(|| RasterError::LimitExceeded("working set overflows".into()))?;
    if encode_peak > limits.max_working_set_bytes {
        return Err(RasterError::LimitExceeded(format!(
            "estimated PNG working set {encode_peak} exceeds max_working_set_bytes {}",
            limits.max_working_set_bytes
        )));
    }
    Ok(())
}

struct ReservationGuard {
    tracker: Arc<Mutex<WorkingSetTracker>>,
    bytes: u64,
}

impl ReservationGuard {
    fn reserve(
        tracker: &Arc<Mutex<WorkingSetTracker>>,
        bytes: u64,
        label: &str,
    ) -> Result<Self, RasterError> {
        tracker
            .lock()
            .map_err(|_| RasterError::InvalidOperation("tracker lock poisoned".into()))?
            .reserve(bytes, label)?;
        Ok(Self {
            tracker: tracker.clone(),
            bytes,
        })
    }

    fn release(mut self) {
        if self.bytes > 0 {
            if let Ok(mut guard) = self.tracker.lock() {
                guard.release(self.bytes);
            }
            self.bytes = 0;
        }
    }
}

impl Drop for ReservationGuard {
    fn drop(&mut self) {
        if self.bytes > 0 {
            if let Ok(mut guard) = self.tracker.lock() {
                guard.release(self.bytes);
            }
            self.bytes = 0;
        }
    }
}

/// Output writer enforcing both `max_output_bytes` and live `WorkingSetTracker` capacity growth.
struct BudgetedPngWriter {
    buf: Vec<u8>,
    reserved_bytes: u64,
    max_output_bytes: u64,
    tracker: Arc<Mutex<WorkingSetTracker>>,
    budget_err: Option<RasterError>,
}

impl BudgetedPngWriter {
    fn new(max_output_bytes: u64, tracker: Arc<Mutex<WorkingSetTracker>>) -> Self {
        Self {
            buf: Vec::new(),
            reserved_bytes: 0,
            max_output_bytes,
            tracker,
            budget_err: None,
        }
    }

    fn take_error(&mut self) -> Option<RasterError> {
        self.budget_err.take()
    }

    /// Consume the writer and return the buffer while keeping `"png-output"` reserved in tracker.
    fn into_vec(mut self) -> Vec<u8> {
        self.reserved_bytes = 0;
        std::mem::take(&mut self.buf)
    }
}

impl Drop for BudgetedPngWriter {
    fn drop(&mut self) {
        if self.reserved_bytes > 0 {
            if let Ok(mut guard) = self.tracker.lock() {
                guard.release(self.reserved_bytes);
            }
            self.reserved_bytes = 0;
        }
    }
}

impl Write for BudgetedPngWriter {
    fn write(&mut self, data: &[u8]) -> io::Result<usize> {
        if data.is_empty() {
            return Ok(0);
        }
        let new_len = match self.buf.len().checked_add(data.len()) {
            Some(n) => n,
            None => {
                self.budget_err = Some(RasterError::LimitExceeded(
                    "encoded PNG output length overflows".into(),
                ));
                return Err(io::Error::new(
                    io::ErrorKind::Other,
                    "PNG output length overflows",
                ));
            }
        };
        if (new_len as u64) > self.max_output_bytes {
            self.budget_err = Some(RasterError::LimitExceeded(format!(
                "encoded PNG bytes {new_len} exceeds max_output_bytes {}",
                self.max_output_bytes
            )));
            return Err(io::Error::new(
                io::ErrorKind::Other,
                "PNG output exceeds max_output_bytes",
            ));
        }
        if new_len > self.buf.capacity() {
            let mut tracker = self.tracker.lock().map_err(|_| {
                self.budget_err = Some(RasterError::InvalidOperation(
                    "tracker lock poisoned".into(),
                ));
                io::Error::new(io::ErrorKind::Other, "tracker lock poisoned")
            })?;
            let remaining = tracker.remaining_bytes();
            let max_cap_u64 = self
                .reserved_bytes
                .saturating_add(remaining)
                .min(self.max_output_bytes);
            if (new_len as u64) > max_cap_u64 {
                let live = tracker.live_bytes();
                let limit = tracker.limit_bytes();
                let needed = (new_len as u64).saturating_sub(self.reserved_bytes);
                drop(tracker);
                self.budget_err = Some(RasterError::LimitExceeded(format!(
                    "working set for png-output ({live} + {needed} bytes) exceeds max_working_set_bytes {limit}"
                )));
                return Err(io::Error::new(
                    io::ErrorKind::Other,
                    "PNG output exceeds max_working_set_bytes",
                ));
            }
            let max_cap = usize::try_from(max_cap_u64).unwrap_or(usize::MAX);
            // Double capacity for amortized O(1) appends, clamped to remaining budget & max_output_bytes.
            let growth_target = self
                .buf
                .capacity()
                .saturating_mul(2)
                .max(new_len)
                .max(4096)
                .min(max_cap);
            let delta = (growth_target as u64).saturating_sub(self.reserved_bytes);
            if delta > 0 {
                if let Err(err) = tracker.reserve(delta, "png-output") {
                    drop(tracker);
                    self.budget_err = Some(err);
                    return Err(io::Error::new(
                        io::ErrorKind::Other,
                        "PNG output exceeds max_working_set_bytes",
                    ));
                }
                self.reserved_bytes += delta;
            }
            drop(tracker);
            let additional = growth_target.saturating_sub(self.buf.len());
            if self.buf.try_reserve_exact(additional).is_err() {
                self.budget_err = Some(RasterError::LimitExceeded(format!(
                    "failed to reserve {growth_target} bytes for PNG output"
                )));
                return Err(io::Error::new(
                    io::ErrorKind::Other,
                    "PNG output allocation failed",
                ));
            }
            let actual_cap = self.buf.capacity() as u64;
            if actual_cap > self.reserved_bytes {
                let extra = actual_cap - self.reserved_bytes;
                let mut tracker = self.tracker.lock().map_err(|_| {
                    self.budget_err = Some(RasterError::InvalidOperation(
                        "tracker lock poisoned".into(),
                    ));
                    io::Error::new(io::ErrorKind::Other, "tracker lock poisoned")
                })?;
                if let Err(err) = tracker.reserve(extra, "png-output") {
                    drop(tracker);
                    self.budget_err = Some(err);
                    return Err(io::Error::new(
                        io::ErrorKind::Other,
                        "PNG output exceeds max_working_set_bytes",
                    ));
                }
                self.reserved_bytes += extra;
            }
        }
        self.buf.extend_from_slice(data);
        Ok(data.len())
    }

    fn flush(&mut self) -> io::Result<()> {
        Ok(())
    }
}

/// Demultiply a single premultiplied RGBA8888 scanline into straight-alpha RGBA8888.
///
/// Matches `crate::surface::unpremultiply_rgba` exactly (`alpha == 0 -> 0`, `alpha == 255 -> copy`,
/// otherwise exact integer rounding `(channel * 255 + alpha / 2) / alpha` clamped to 255).
fn unpremultiply_row(premul_row: &[u8], out_row: &mut [u8]) {
    debug_assert_eq!(premul_row.len(), out_row.len());
    let mut i = 0;
    while i + 3 < premul_row.len() {
        let a = premul_row[i + 3];
        if a == 0 {
            out_row[i] = 0;
            out_row[i + 1] = 0;
            out_row[i + 2] = 0;
            out_row[i + 3] = 0;
        } else if a == 255 {
            out_row[i] = premul_row[i];
            out_row[i + 1] = premul_row[i + 1];
            out_row[i + 2] = premul_row[i + 2];
            out_row[i + 3] = 255;
        } else {
            let a_u = a as u32;
            let half = a_u / 2;
            out_row[i] = (((premul_row[i] as u32 * 255) + half) / a_u).min(255) as u8;
            out_row[i + 1] = (((premul_row[i + 1] as u32 * 255) + half) / a_u).min(255) as u8;
            out_row[i + 2] = (((premul_row[i + 2] as u32 * 255) + half) / a_u).min(255) as u8;
            out_row[i + 3] = a;
        }
        i += 4;
    }
}

pub(crate) fn render_commands_to_pixmap_tracked(
    commands: &[DrawCommand],
    width: u32,
    height: u32,
    scale_x: f64,
    scale_y: f64,
    options: &ExecuteOptions<'_>,
    target: &str,
    scene_bytes_len: u64,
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
        // Account for both the scene buffer and the resident full target Pixmap alongside the tile.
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
        // Straight-RGBA export holds a second full buffer. Streaming PNG holds only a row buffer
        // plus conservative encoder state alongside the resident Pixmap; compressed output bytes
        // are charged dynamically by BudgetedPngWriter during encoding.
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

pub(crate) fn encode_tracked_output(
    pixmap: &Pixmap,
    output: RenderOutput,
    limits: RenderBudgetLimits,
    tracker: &Arc<Mutex<WorkingSetTracker>>,
) -> Result<(Vec<u8>, u64), RasterError> {
    let bytes = match output {
        RenderOutput::Rgba => {
            let output_bytes = u64::from(pixmap.width())
                .checked_mul(u64::from(pixmap.height()))
                .and_then(|p| p.checked_mul(4))
                .ok_or_else(|| RasterError::LimitExceeded("output bytes overflows".into()))?;
            tracker
                .lock()
                .map_err(|_| RasterError::InvalidOperation("tracker lock poisoned".into()))?
                .reserve(output_bytes, "rgba-output")?;
            unpremultiply_rgba(pixmap.data())
        }
        RenderOutput::Png => {
            let width = pixmap.width();
            let height = pixmap.height();
            let (row_bytes, encoder_state_bytes) = png_encode_overhead_bytes(width)?;
            let row_bytes_usize = usize::try_from(row_bytes)
                .map_err(|_| RasterError::LimitExceeded("PNG row buffer size overflows".into()))?;
            let row_guard = ReservationGuard::reserve(tracker, row_bytes, "png-row-buf")?;
            let state_guard =
                ReservationGuard::reserve(tracker, encoder_state_bytes, "png-encoder-state")?;
            let mut row_buf = Vec::new();
            row_buf.try_reserve_exact(row_bytes_usize).map_err(|_| {
                RasterError::LimitExceeded(format!(
                    "failed to allocate {row_bytes} byte PNG row buffer"
                ))
            })?;
            row_buf.resize(row_bytes_usize, 0);

            let mut png_writer = BudgetedPngWriter::new(limits.max_output_bytes, tracker.clone());
            let encode_res: Result<(), png::EncodingError> = (|| {
                let mut encoder = png::Encoder::new(&mut png_writer, width, height);
                encoder.set_color(png::ColorType::Rgba);
                encoder.set_depth(png::BitDepth::Eight);
                let mut header_writer = encoder.write_header()?;
                let mut stream_writer = header_writer.stream_writer()?;
                for src_row in pixmap.data().chunks_exact(row_bytes_usize) {
                    unpremultiply_row(src_row, &mut row_buf);
                    stream_writer.write_all(&row_buf)?;
                }
                stream_writer.finish()?;
                Ok(())
            })();

            if let Err(err) = encode_res {
                if let Some(budget_err) = png_writer.take_error() {
                    return Err(budget_err);
                }
                return Err(RasterError::EncodingError(err.to_string()));
            }
            if let Some(budget_err) = png_writer.take_error() {
                return Err(budget_err);
            }

            // Release temporary encoder buffers only after all PNG output bytes are written.
            drop(row_buf);
            row_guard.release();
            state_guard.release();

            // Keep "png-output" reserved for the returned Vec<u8>.
            png_writer.into_vec()
        }
    };
    let peak = tracker
        .lock()
        .map_err(|_| RasterError::InvalidOperation("tracker lock poisoned".into()))?
        .peak_bytes();
    Ok((bytes, peak))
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
    let (pixmap, tracker) = render_commands_to_pixmap_tracked(
        &commands,
        width,
        height,
        scale_x,
        scale_y,
        &opts,
        target,
        scene_bytes.len() as u64,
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
    let (pixmap, tracker) = render_commands_to_pixmap_tracked(
        &commands,
        width,
        height,
        scale_x,
        scale_y,
        options,
        target,
        scene_bytes.len() as u64,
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
