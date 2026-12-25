//! P27 render budget limits, overflow-safe working-set accounting, and chunked tile planning.

use crate::error::RasterError;

pub const DEFAULT_MAX_EDGE: u32 = 4_096;
pub const DEFAULT_MAX_PIXELS: u64 = 8_388_608;
pub const DEFAULT_MAX_OUTPUT_BYTES: u64 = 32 * 1024 * 1024;
pub const DEFAULT_MAX_WORKING_SET_BYTES: u64 = 96 * 1024 * 1024;

#[derive(Copy, Clone, Debug, Default, PartialEq, Eq)]
pub enum RenderOutput {
    #[default]
    Png,
    Rgba,
}

#[derive(Copy, Clone, Debug, PartialEq, Eq)]
pub struct RenderBudgetLimits {
    pub max_edge: u32,
    pub max_pixels: u64,
    pub max_output_bytes: u64,
    pub max_working_set_bytes: u64,
}

impl Default for RenderBudgetLimits {
    fn default() -> Self {
        Self {
            max_edge: DEFAULT_MAX_EDGE,
            max_pixels: DEFAULT_MAX_PIXELS,
            max_output_bytes: DEFAULT_MAX_OUTPUT_BYTES,
            max_working_set_bytes: DEFAULT_MAX_WORKING_SET_BYTES,
        }
    }
}

impl RenderBudgetLimits {
    pub fn validate(&self) -> Result<(), RasterError> {
        if self.max_edge == 0 {
            return Err(RasterError::InvalidBudget(
                "limits.max_edge must be positive".into(),
            ));
        }
        if self.max_pixels == 0 {
            return Err(RasterError::InvalidBudget(
                "limits.max_pixels must be positive".into(),
            ));
        }
        if self.max_output_bytes == 0 {
            return Err(RasterError::InvalidBudget(
                "limits.max_output_bytes must be positive".into(),
            ));
        }
        if self.max_working_set_bytes == 0 {
            return Err(RasterError::InvalidBudget(
                "limits.max_working_set_bytes must be positive".into(),
            ));
        }
        Ok(())
    }
}

#[derive(Copy, Clone, Debug, PartialEq, Eq)]
pub struct RenderBudgetEstimate {
    pub width: u32,
    pub height: u32,
    pub pixels: u64,
    pub stride: u64,
    pub surface_bytes: u64,
    pub working_set_bytes: u64,
    pub max_output_bytes: u64,
    pub limits: RenderBudgetLimits,
}

/// A single chunk rectangle in device pixels for tiled/chunked rendering.
#[derive(Copy, Clone, Debug, PartialEq, Eq)]
pub struct RenderTile {
    pub x: u32,
    pub y: u32,
    pub width: u32,
    pub height: u32,
}

/// Plan row-major chunk tiles covering `(width, height)` with maximum tile edge `tile_size`.
pub fn plan_render_tiles(
    width: u32,
    height: u32,
    tile_size: u32,
) -> Result<Vec<RenderTile>, RasterError> {
    if width == 0 || height == 0 {
        return Err(RasterError::InvalidOperation(format!(
            "render dimensions must be positive ({width}x{height})"
        )));
    }
    if tile_size == 0 {
        return Err(RasterError::InvalidBudget(
            "tile_size must be positive".into(),
        ));
    }
    let mut tiles = Vec::new();
    let mut y = 0u32;
    while y < height {
        let th = tile_size.min(height - y);
        let mut x = 0u32;
        while x < width {
            let tw = tile_size.min(width - x);
            tiles.push(RenderTile {
                x,
                y,
                width: tw,
                height: th,
            });
            x = x.saturating_add(tw);
        }
        y = y.saturating_add(th);
    }
    Ok(tiles)
}

/// Validate dimensions, multiplication overflow, stride, output cap, and working set
/// BEFORE allocating any pixel buffer. Never downscales.
pub fn validate_and_estimate_render(
    width: u32,
    height: u32,
    output: RenderOutput,
    limits: RenderBudgetLimits,
    working_set_layers: u64,
    extra_bytes: u64,
) -> Result<RenderBudgetEstimate, RasterError> {
    limits.validate()?;
    if working_set_layers == 0 {
        return Err(RasterError::InvalidBudget(
            "working_set_layers must be positive".into(),
        ));
    }
    if width == 0 || height == 0 {
        return Err(RasterError::InvalidOperation(format!(
            "render dimensions must be positive integers ({width}x{height})"
        )));
    }
    if width > limits.max_edge || height > limits.max_edge {
        return Err(RasterError::LimitExceeded(format!(
            "render edge {} exceeds max_edge {}",
            width.max(height),
            limits.max_edge
        )));
    }
    let pixels = u64::from(width)
        .checked_mul(u64::from(height))
        .ok_or_else(|| {
            RasterError::LimitExceeded(format!("render pixel count {width}x{height} overflows u64"))
        })?;
    if pixels > limits.max_pixels {
        return Err(RasterError::LimitExceeded(format!(
            "render pixel count {pixels} exceeds max_pixels {}",
            limits.max_pixels
        )));
    }
    let stride = u64::from(width)
        .checked_mul(4)
        .ok_or_else(|| RasterError::LimitExceeded(format!("render stride for width {width} overflows")))?;
    let surface_bytes = pixels
        .checked_mul(4)
        .ok_or_else(|| RasterError::LimitExceeded(format!("surface bytes for {pixels} pixels overflows")))?;
    if surface_bytes > (i32::MAX as u64) {
        return Err(RasterError::LimitExceeded(format!(
            "surface bytes {surface_bytes} exceeds signed 32-bit buffer limit"
        )));
    }
    if output == RenderOutput::Rgba && surface_bytes > limits.max_output_bytes {
        return Err(RasterError::LimitExceeded(format!(
            "estimated RGBA output bytes {surface_bytes} exceeds max_output_bytes {}",
            limits.max_output_bytes
        )));
    }
    let base_working_set = surface_bytes
        .checked_mul(working_set_layers)
        .ok_or_else(|| {
            RasterError::LimitExceeded(format!(
                "working set ({surface_bytes} * {working_set_layers}) overflows"
            ))
        })?;
    let working_set_bytes = base_working_set.checked_add(extra_bytes).ok_or_else(|| {
        RasterError::LimitExceeded(format!(
            "working set ({base_working_set} + {extra_bytes}) overflows"
        ))
    })?;
    if working_set_bytes > limits.max_working_set_bytes {
        return Err(RasterError::LimitExceeded(format!(
            "estimated working set {working_set_bytes} exceeds max_working_set_bytes {}",
            limits.max_working_set_bytes
        )));
    }
    Ok(RenderBudgetEstimate {
        width,
        height,
        pixels,
        stride,
        surface_bytes,
        working_set_bytes,
        max_output_bytes: limits.max_output_bytes,
        limits,
    })
}

/// Overflow-safe live working-set byte tracker enforcing `max_working_set_bytes` before allocation.
#[derive(Debug)]
pub struct WorkingSetTracker {
    limit_bytes: u64,
    live_bytes: u64,
    peak_bytes: u64,
}

impl WorkingSetTracker {
    pub fn new(limit_bytes: u64) -> Result<Self, RasterError> {
        if limit_bytes == 0 {
            return Err(RasterError::InvalidBudget(
                "limits.max_working_set_bytes must be positive".into(),
            ));
        }
        Ok(Self {
            limit_bytes,
            live_bytes: 0,
            peak_bytes: 0,
        })
    }

    pub fn limit_bytes(&self) -> u64 {
        self.limit_bytes
    }

    pub fn live_bytes(&self) -> u64 {
        self.live_bytes
    }

    pub fn peak_bytes(&self) -> u64 {
        self.peak_bytes
    }

    pub fn remaining_bytes(&self) -> u64 {
        self.limit_bytes.saturating_sub(self.live_bytes)
    }

    pub fn reserve(&mut self, bytes: u64, label: &str) -> Result<u64, RasterError> {
        let next = self.live_bytes.checked_add(bytes).ok_or_else(|| {
            RasterError::LimitExceeded(format!(
                "working set for {label} ({} + {bytes} bytes) overflows",
                self.live_bytes
            ))
        })?;
        if next > self.limit_bytes {
            return Err(RasterError::LimitExceeded(format!(
                "working set for {label} ({} + {bytes} bytes) exceeds max_working_set_bytes {}",
                self.live_bytes, self.limit_bytes
            )));
        }
        self.live_bytes = next;
        if self.live_bytes > self.peak_bytes {
            self.peak_bytes = self.live_bytes;
        }
        Ok(bytes)
    }

    pub fn release(&mut self, bytes: u64) {
        self.live_bytes = self.live_bytes.saturating_sub(bytes);
    }
}
