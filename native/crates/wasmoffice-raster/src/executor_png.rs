//! Streaming PNG working-set budgeting and straight-RGBA unpremultiplication helpers.

use std::io::{self, Write};
use std::sync::{Arc, Mutex};

use tiny_skia::Pixmap;

use crate::budget::{RenderBudgetLimits, RenderOutput, WorkingSetTracker};
use crate::error::RasterError;
use crate::surface::unpremultiply_rgba;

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
