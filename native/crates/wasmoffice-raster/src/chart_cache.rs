//! Bounded FIFO cache for opaque axis-aligned `DrawCommand::ChartTile` regions,
//! matching `packages/web-core/src/drawing-chart.ts` (`ChartBitmaps`).

use std::collections::{HashMap, VecDeque};

use tiny_skia::{FilterQuality, Pixmap, PixmapPaint, Transform};

use crate::cursor::{DrawCommand, RasterMode, SceneMatrix, SceneRect};
use crate::error::RasterError;
use crate::surface::RasterSurface;

pub const CHART_PIXEL_LIMIT: usize = 2_097_152;
pub const CHART_KEY_LIMIT: usize = 1_048_576;

struct CachedChartTile {
    width: u32,
    height: u32,
    pixmap: Pixmap,
}

#[derive(Copy, Clone, Debug)]
struct DeviceRect {
    x: i32,
    y: i32,
    width: u32,
    height: u32,
}

fn device_box(rect: SceneRect, m: SceneMatrix) -> SceneRect {
    SceneRect {
        x: rect.x * m.a + m.e,
        y: rect.y * m.d + m.f,
        width: rect.width * m.a,
        height: rect.height * m.d,
    }
}

fn contains(outer: SceneRect, inner: SceneRect) -> bool {
    outer.x <= inner.x
        && outer.y <= inner.y
        && outer.x + outer.width >= inner.x + inner.width
        && outer.y + outer.height >= inner.y + inner.height
}

fn is_positive_axis_aligned(m: SceneMatrix) -> bool {
    m.b == 0.0 && m.c == 0.0 && m.a > 0.0 && m.d > 0.0
}

fn is_safe_int(v: f64) -> bool {
    v.is_finite() && v.fract() == 0.0 && v >= i32::MIN as f64 && v <= i32::MAX as f64
}

fn is_hex6(color: &str) -> bool {
    color.len() == 6 && color.bytes().all(|b| b.is_ascii_hexdigit())
}

fn has_opaque_base(commands: &[DrawCommand], matrix: SceneMatrix, box_rect: SceneRect) -> bool {
    let mut opaque = false;
    for cmd in commands {
        match cmd {
            DrawCommand::Image { .. }
            | DrawCommand::BitmapGlyph { .. }
            | DrawCommand::ImageRow { .. }
            | DrawCommand::Layer { .. }
            | DrawCommand::Mask { .. }
            | DrawCommand::Tile { .. }
            | DrawCommand::ChartTile { .. } => return false,
            DrawCommand::IntegerScreenGlyphs => continue,
            DrawCommand::ClipRect { rect, .. } if contains(device_box(*rect, matrix), box_rect) => {
                continue;
            }
            _ if opaque => continue,
            DrawCommand::FillRect { rect, color, .. }
                if is_hex6(color) && contains(device_box(*rect, matrix), box_rect) =>
            {
                opaque = true;
            }
            _ => return false,
        }
    }
    opaque
}

#[derive(Default)]
pub struct ChartTileCache {
    order: VecDeque<String>,
    tiles: HashMap<String, CachedChartTile>,
    pixels: usize,
    keys: usize,
    hits: u64,
    misses: u64,
}

impl ChartTileCache {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn len(&self) -> usize {
        self.tiles.len()
    }

    pub fn is_empty(&self) -> bool {
        self.tiles.is_empty()
    }

    pub fn cached_pixels(&self) -> usize {
        self.pixels
    }

    pub fn cached_key_chars(&self) -> usize {
        self.keys
    }

    pub fn hits(&self) -> u64 {
        self.hits
    }

    pub fn misses(&self) -> u64 {
        self.misses
    }

    #[allow(clippy::too_many_arguments)]
    pub(crate) fn paint<F>(
        &mut self,
        surface: &mut RasterSurface,
        root: SceneMatrix,
        mode: RasterMode,
        page: SceneRect,
        pane: SceneRect,
        chart: SceneRect,
        commands: &[DrawCommand],
        identity: &str,
        damage: Option<SceneRect>,
        draw: F,
    ) -> Result<(), RasterError>
    where
        F: FnOnce(&mut RasterSurface) -> Result<(), RasterError>,
    {
        let matrix = surface.transform;
        if !is_positive_axis_aligned(root) || !is_positive_axis_aligned(matrix) {
            return draw(surface);
        }
        let box_rect = device_box(chart, root);
        if !is_safe_int(box_rect.x)
            || !is_safe_int(box_rect.y)
            || !is_safe_int(box_rect.width)
            || !is_safe_int(box_rect.height)
            || box_rect.width <= 0.0
            || box_rect.height <= 0.0
        {
            return draw(surface);
        }
        let area = (box_rect.width as usize).saturating_mul(box_rect.height as usize);
        let canvas = SceneRect {
            x: 0.0,
            y: 0.0,
            width: surface.width as f64,
            height: surface.height as f64,
        };
        if area > CHART_PIXEL_LIMIT
            || !contains(canvas, box_rect)
            || !contains(device_box(page, root), box_rect)
            || !contains(device_box(pane, root), box_rect)
            || damage.is_some_and(|d| !contains(d, box_rect))
        {
            return draw(surface);
        }
        let dev = DeviceRect {
            x: box_rect.x as i32,
            y: box_rect.y as i32,
            width: box_rect.width as u32,
            height: box_rect.height as u32,
        };
        let mode_str = match mode {
            RasterMode::Integer => "integer",
            RasterMode::Fractional => "fractional",
            RasterMode::Coverage => "coverage",
        };
        let key = format!(
            "{mode_str}:{}:{}:{}:{}:{}:{}:{identity}",
            matrix.a,
            matrix.d,
            matrix.e - box_rect.x,
            matrix.f - box_rect.y,
            dev.width,
            dev.height,
        );
        if key.len() > CHART_KEY_LIMIT {
            return draw(surface);
        }
        if let Some(tile) = self.tiles.get(&key) {
            self.hits += 1;
            let paint = PixmapPaint {
                opacity: 1.0,
                blend_mode: tiny_skia::BlendMode::SourceOver,
                quality: FilterQuality::Nearest,
            };
            let mask = surface.effective_mask()?;
            surface.pixmap.draw_pixmap(
                dev.x,
                dev.y,
                tile.pixmap.as_ref(),
                &paint,
                Transform::identity(),
                mask.as_ref().map(|m| m.as_mask()),
            );
            return Ok(());
        }
        self.misses += 1;
        let opaque = has_opaque_base(commands, matrix, box_rect);
        draw(surface)?;
        if opaque {
            self.capture(surface, key, dev);
        }
        Ok(())
    }

    fn capture(&mut self, surface: &RasterSurface, key: String, dev: DeviceRect) {
        let area = (dev.width as usize).saturating_mul(dev.height as usize);
        let byte_len = (area as u64).saturating_mul(4);
        if !surface.has_remaining_budget(byte_len) {
            return;
        }
        while self.pixels.saturating_add(area) > CHART_PIXEL_LIMIT
            || self.keys.saturating_add(key.len()) > CHART_KEY_LIMIT
        {
            let Some(oldest) = self.order.pop_front() else {
                return;
            };
            self.release_key(&oldest);
        }
        let Some(mut pixmap) = Pixmap::new(dev.width, dev.height) else {
            return;
        };
        let src_w = surface.width as usize;
        let dst_w = dev.width as usize;
        let src_data = surface.pixmap.data();
        let dst_data = pixmap.data_mut();
        for row in 0..dev.height as usize {
            let src_off = ((dev.y as usize + row) * src_w + dev.x as usize) * 4;
            let dst_off = row * dst_w * 4;
            dst_data[dst_off..dst_off + dst_w * 4]
                .copy_from_slice(&src_data[src_off..src_off + dst_w * 4]);
        }
        let key_len = key.len();
        self.order.push_back(key.clone());
        self.tiles.insert(
            key,
            CachedChartTile {
                width: dev.width,
                height: dev.height,
                pixmap,
            },
        );
        self.pixels += area;
        self.keys += key_len;
    }

    fn release_key(&mut self, key: &str) {
        if let Some(tile) = self.tiles.remove(key) {
            self.pixels = self
                .pixels
                .saturating_sub((tile.width as usize).saturating_mul(tile.height as usize));
            self.keys = self.keys.saturating_sub(key.len());
        }
    }

    pub fn clear(&mut self) {
        self.order.clear();
        self.tiles.clear();
        self.pixels = 0;
        self.keys = 0;
    }
}
