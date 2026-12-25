//! Pure-`std` immutable RGBA tile buffers, allocation/drop accounting, and
//! latest-request stale cancellation tracking.
//!
//! Intentionally avoids external crate dependencies so unit tests run both
//! inside Cargo and standalone via `rustc --edition 2021 --test`.

use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::Arc;

/// Stable cache identity for a single rendered RGBA tile.
#[derive(Clone, Debug, PartialEq, Eq, Hash)]
pub struct TileKey {
    pub document_id: String,
    pub revision: i64,
    pub layout_id: i64,
    pub page: u32,
    pub resource_generation: u64,
    pub scale_bits: u64,
    pub x: u32,
    pub y: u32,
    pub width: u32,
    pub height: u32,
}

impl TileKey {
    #[allow(clippy::too_many_arguments)]
    pub fn new(
        document_id: impl Into<String>,
        revision: i64,
        layout_id: i64,
        page: u32,
        resource_generation: u64,
        scale: f64,
        x: u32,
        y: u32,
        width: u32,
        height: u32,
    ) -> Self {
        Self {
            document_id: document_id.into(),
            revision,
            layout_id,
            page,
            resource_generation,
            scale_bits: (scale + 0.0).to_bits(),
            x,
            y,
            width,
            height,
        }
    }

    pub fn scale(&self) -> f64 {
        f64::from_bits(self.scale_bits)
    }
}

/// Snapshot of live and cumulative tile buffer allocations.
#[derive(Copy, Clone, Debug, Default, PartialEq, Eq)]
pub struct TileMemoryStats {
    pub allocated_buffers: u64,
    pub dropped_buffers: u64,
    pub live_buffers: u64,
    pub live_bytes: u64,
    pub peak_bytes: u64,
}

/// Atomic refcount/byte tracker shared across a worker and its foreground view.
#[derive(Debug, Default)]
pub struct TileTracker {
    allocated_buffers: AtomicU64,
    dropped_buffers: AtomicU64,
    live_buffers: AtomicU64,
    live_bytes: AtomicU64,
    peak_bytes: AtomicU64,
}

impl TileTracker {
    pub fn new() -> Arc<Self> {
        Arc::new(Self::default())
    }

    fn record_alloc(&self, bytes: u64) {
        self.allocated_buffers.fetch_add(1, Ordering::Relaxed);
        self.live_buffers.fetch_add(1, Ordering::Relaxed);
        let next_live = self.live_bytes.fetch_add(bytes, Ordering::Relaxed) + bytes;
        let mut peak = self.peak_bytes.load(Ordering::Relaxed);
        while next_live > peak {
            match self.peak_bytes.compare_exchange_weak(
                peak,
                next_live,
                Ordering::Relaxed,
                Ordering::Relaxed,
            ) {
                Ok(_) => break,
                Err(actual) => peak = actual,
            }
        }
    }

    fn record_drop(&self, bytes: u64) {
        self.dropped_buffers.fetch_add(1, Ordering::Relaxed);
        self.live_buffers.fetch_sub(1, Ordering::Relaxed);
        self.live_bytes.fetch_sub(bytes, Ordering::Relaxed);
    }

    pub fn snapshot(&self) -> TileMemoryStats {
        TileMemoryStats {
            allocated_buffers: self.allocated_buffers.load(Ordering::Relaxed),
            dropped_buffers: self.dropped_buffers.load(Ordering::Relaxed),
            live_buffers: self.live_buffers.load(Ordering::Relaxed),
            live_bytes: self.live_bytes.load(Ordering::Relaxed),
            peak_bytes: self.peak_bytes.load(Ordering::Relaxed),
        }
    }

    pub fn live_buffers(&self) -> u64 {
        self.live_buffers.load(Ordering::Relaxed)
    }

    pub fn live_bytes(&self) -> u64 {
        self.live_bytes.load(Ordering::Relaxed)
    }
}

/// Immutable straight-alpha RGBA8888 tile buffer emitted by the background worker.
///
/// Once constructed, pixel bytes are exposed strictly through `&[u8]`. Cloning
/// the enclosing `Arc<TileBuffer>` shares memory with zero copies, and dropping
/// the final reference deterministically updates [`TileTracker`].
#[derive(Debug)]
pub struct TileBuffer {
    key: TileKey,
    stride: u32,
    pixels: Box<[u8]>,
    tracked_bytes: u64,
    tracker: Arc<TileTracker>,
}

impl TileBuffer {
    pub fn new(
        key: TileKey,
        stride: u32,
        rgba: Vec<u8>,
        tracker: Arc<TileTracker>,
    ) -> Result<Arc<Self>, String> {
        let min_stride = key
            .width
            .checked_mul(4)
            .ok_or_else(|| "tile stride overflow".to_string())?;
        if stride < min_stride {
            return Err(format!(
                "tile stride {stride} smaller than row width {min_stride}"
            ));
        }
        let expected_len = (stride as usize)
            .checked_mul(key.height as usize)
            .ok_or_else(|| "tile byte length overflow".to_string())?;
        if rgba.len() != expected_len {
            return Err(format!(
                "tile pixel byte mismatch: expected {expected_len}, got {}",
                rgba.len()
            ));
        }
        let tracked_bytes = rgba.len() as u64;
        tracker.record_alloc(tracked_bytes);
        Ok(Arc::new(Self {
            key,
            stride,
            pixels: rgba.into_boxed_slice(),
            tracked_bytes,
            tracker,
        }))
    }

    pub fn key(&self) -> &TileKey {
        &self.key
    }

    pub fn stride(&self) -> u32 {
        self.stride
    }

    pub fn byte_len(&self) -> usize {
        self.pixels.len()
    }

    /// Read-only view of the straight-alpha RGBA8888 pixels.
    pub fn pixels(&self) -> &[u8] {
        &self.pixels
    }
}

impl Drop for TileBuffer {
    fn drop(&mut self) {
        self.tracker.record_drop(self.tracked_bytes);
    }
}

/// Complete immutable tile batch produced for a single render request.
#[derive(Clone, Debug)]
pub struct TileBatch {
    pub request_id: u64,
    pub revision: i64,
    pub layout_id: i64,
    pub page: u32,
    pub scale: f64,
    pub page_width_px: u32,
    pub page_height_px: u32,
    pub reused_full: bool,
    pub incremental_dirty_rect: Option<[i32; 4]>,
    pub render_time_us: u64,
    pub tiles: Vec<Arc<TileBuffer>>,
}

impl TileBatch {
    pub fn total_bytes(&self) -> u64 {
        self.tiles.iter().map(|t| t.byte_len() as u64).sum()
    }
}

/// Lock-free monotonic request gate used to cancel superseded render requests.
///
/// Each new request advances `latest_id`; workers check `is_stale(request_id)`
/// before expensive work and before emitting tiles, avoiding stale UI flashes.
#[derive(Debug, Default)]
pub struct RenderRequestGate {
    latest_id: AtomicU64,
    cancelled_count: AtomicU64,
    shutdown: AtomicBool,
}

impl RenderRequestGate {
    pub fn new() -> Arc<Self> {
        Arc::new(Self::default())
    }

    /// Allocate the next monotonic request ID, automatically superseding older IDs.
    pub fn next_request(&self) -> u64 {
        self.latest_id.fetch_add(1, Ordering::AcqRel) + 1
    }

    pub fn latest_id(&self) -> u64 {
        self.latest_id.load(Ordering::Acquire)
    }

    pub fn is_stale(&self, request_id: u64) -> bool {
        self.shutdown.load(Ordering::Acquire) || request_id < self.latest_id.load(Ordering::Acquire)
    }

    pub fn record_cancelled(&self) {
        self.cancelled_count.fetch_add(1, Ordering::Relaxed);
    }

    pub fn cancelled_count(&self) -> u64 {
        self.cancelled_count.load(Ordering::Relaxed)
    }

    pub fn request_shutdown(&self) {
        self.shutdown.store(true, Ordering::Release);
    }

    pub fn is_shutdown(&self) -> bool {
        self.shutdown.load(Ordering::Acquire)
    }
}

/// Slice a full straight-alpha RGBA8888 surface into immutable row-major tiles.
#[allow(clippy::too_many_arguments)]
pub fn slice_rgba_into_tiles(
    full_rgba: &[u8],
    full_width: u32,
    full_height: u32,
    full_stride: u32,
    tile_size: u32,
    document_id: &str,
    revision: i64,
    layout_id: i64,
    page: u32,
    resource_generation: u64,
    scale: f64,
    tracker: &Arc<TileTracker>,
) -> Result<Vec<Arc<TileBuffer>>, String> {
    if full_width == 0 || full_height == 0 || tile_size == 0 {
        return Err("dimensions and tile_size must be positive".to_string());
    }
    let min_stride = full_width
        .checked_mul(4)
        .ok_or_else(|| "surface stride overflow".to_string())?;
    if full_stride < min_stride {
        return Err(format!(
            "surface stride {full_stride} smaller than row width {min_stride}"
        ));
    }
    let required = (full_stride as usize)
        .checked_mul(full_height as usize)
        .ok_or_else(|| "surface byte length overflow".to_string())?;
    if full_rgba.len() < required {
        return Err(format!(
            "surface buffer too short: need {required}, got {}",
            full_rgba.len()
        ));
    }

    let mut tiles = Vec::new();
    let mut y = 0u32;
    while y < full_height {
        let th = tile_size.min(full_height - y);
        let mut x = 0u32;
        while x < full_width {
            let tw = tile_size.min(full_width - x);
            let tile_stride = tw * 4;
            let mut buf = Vec::with_capacity((tile_stride * th) as usize);
            for row in 0..th {
                let src_start = ((y + row) * full_stride + x * 4) as usize;
                let src_end = src_start + tile_stride as usize;
                buf.extend_from_slice(&full_rgba[src_start..src_end]);
            }
            let key = TileKey::new(
                document_id,
                revision,
                layout_id,
                page,
                resource_generation,
                scale,
                x,
                y,
                tw,
                th,
            );
            tiles.push(TileBuffer::new(key, tile_stride, buf, Arc::clone(tracker))?);
            x += tw;
        }
        y += th;
    }
    Ok(tiles)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn tile_buffer_is_immutable_shared_and_tracks_exact_drop_release() {
        let tracker = TileTracker::new();
        let key = TileKey::new("doc-1", 3, 7, 1, 2, 1.5, 0, 0, 2, 2);
        let raw = vec![
            255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 255, 255, 255, 255,
        ];
        let tile = TileBuffer::new(key, 8, raw.clone(), Arc::clone(&tracker)).expect("valid tile");
        assert_eq!(tile.pixels(), raw.as_slice());
        assert_eq!(tracker.live_buffers(), 1);
        assert_eq!(tracker.live_bytes(), 16);
        assert_eq!(Arc::strong_count(&tile), 1);

        let shared = Arc::clone(&tile);
        assert_eq!(Arc::strong_count(&tile), 2);
        assert_eq!(shared.pixels().as_ptr(), tile.pixels().as_ptr());
        assert_eq!(tracker.live_buffers(), 1);

        drop(tile);
        assert_eq!(tracker.live_buffers(), 1);
        assert_eq!(tracker.live_bytes(), 16);

        drop(shared);
        let stats = tracker.snapshot();
        assert_eq!(stats.allocated_buffers, 1);
        assert_eq!(stats.dropped_buffers, 1);
        assert_eq!(stats.live_buffers, 0);
        assert_eq!(stats.live_bytes, 0);
        assert_eq!(stats.peak_bytes, 16);
    }

    #[test]
    fn slice_rgba_into_tiles_covers_non_multiple_edges_and_releases_cleanly() {
        let tracker = TileTracker::new();
        let width = 5u32;
        let height = 3u32;
        let stride = width * 4;
        let mut rgba = Vec::with_capacity((stride * height) as usize);
        for y in 0..height {
            for x in 0..width {
                rgba.extend_from_slice(&[x as u8, y as u8, 128, 255]);
            }
        }
        let tiles = slice_rgba_into_tiles(
            &rgba, width, height, stride, 2, "doc-a", 1, 1, 1, 0, 2.0, &tracker,
        )
        .expect("slice tiles");
        assert_eq!(tiles.len(), 6);
        assert_eq!(tiles[0].key().width, 2);
        assert_eq!(tiles[2].key().width, 1);
        assert_eq!(tiles[5].key().width, 1);
        assert_eq!(tiles[5].key().height, 1);
        assert_eq!(&tiles[5].pixels()[0..4], &[4, 2, 128, 255]);
        assert_eq!(tracker.live_buffers(), 6);
        assert_eq!(tracker.live_bytes(), (width * height * 4) as u64);

        drop(tiles);
        assert_eq!(tracker.live_buffers(), 0);
        assert_eq!(tracker.live_bytes(), 0);
    }

    #[test]
    fn request_gate_marks_superseded_and_shutdown_requests_stale() {
        let gate = RenderRequestGate::new();
        let r1 = gate.next_request();
        let r2 = gate.next_request();
        let r3 = gate.next_request();
        assert!(gate.is_stale(r1));
        assert!(gate.is_stale(r2));
        assert!(!gate.is_stale(r3));
        gate.record_cancelled();
        gate.record_cancelled();
        assert_eq!(gate.cancelled_count(), 2);

        gate.request_shutdown();
        assert!(gate.is_stale(r3));
        assert!(gate.is_shutdown());
    }
}
