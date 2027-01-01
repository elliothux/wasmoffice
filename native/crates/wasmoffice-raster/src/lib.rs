//! wasmoffice-raster: Frozen WOSC v2 decoder, 3-tier glyph cache, 26-opcode Vello CPU rasterizer,
//! and G06 atomic retained player with optional `gpu`, `webgpu`, and `wasm` features.

pub mod asset_store;
pub mod cpu_leaf;
pub mod cpu_ops;
pub mod cpu_renderer;
pub mod error;
pub mod glyph_cache;
pub mod hash;
pub mod player;
pub mod player_dirty;
mod player_index;
mod player_overlay;
pub mod wosc;
pub mod wosc_decode;
pub mod wosc_encode;

#[cfg(any(feature = "gpu", feature = "webgpu"))]
pub mod gpu;
#[cfg(all(feature = "gpu", target_arch = "wasm32"))]
mod gpu_ops;

#[cfg(any(feature = "wasm", feature = "node-wasm"))]
mod json_outcome;
#[cfg(feature = "node-wasm")]
pub mod node_wasm;
#[cfg(feature = "test-hooks")]
pub mod test_scenes;
#[cfg(feature = "wasm")]
pub mod wasm;

pub use asset_store::{
    AssetBudget, AssetStats, AssetStore, DEFAULT_MAX_GLYPH_ENTRIES, DEFAULT_MAX_IMAGE_BYTES,
    RenderMetrics,
};
pub use cpu_ops::{PixelRoi, RoiDiff, compare_rgba_roi, decode_png_rgba, encode_rgba_png};
pub use error::RasterError;
pub use glyph_cache::{
    DesignOutlineKey, GlyphCache, GlyphCacheStats, HintedOutlineKey, ParsedFont, RasterStripKey,
    snap_glyph_xy,
};
pub use hash::{crc32_ieee, sha256_chunks, sha256_hex};
pub use player::{
    ApplyOutcome, FaultHook, OverlayPatch, PlayerStats, StageRenderOutcome, TILE_SIZE,
    WindowedPlayer,
};
pub use player_dirty::{
    compute_effective_transforms, node_effective_dirty_rect, node_effective_dirty_rect_with_style,
};
pub use wosc::*;
pub use wosc_decode::decode_wosc_frame;
pub use wosc_encode::encode_wosc_frame;
