//! Isolated P45.3 GPUI candidate host architecture.
//!
//! Splits responsibilities cleanly:
//! - [`tile`]: pure-`std` immutable `Arc<TileBuffer>` RGBA tiles, drop tracking,
//!   and lock-free stale request cancellation.
//! - [`viewport`]: pure-`std` P31 foreground geometry cache, local drag preview,
//!   zoom/DPR caret scaling, and IME composition state.
//! - [`worker`]: background thread owning `wasmoffice_host::Session`, range
//!   reading, and `wasmoffice_raster::SceneCache`.

pub mod geometry;
pub mod tile;
pub mod viewport;
pub mod worker;

pub use tile::{
    slice_rgba_into_tiles, RenderRequestGate, TileBatch, TileBuffer, TileKey, TileMemoryStats,
    TileTracker,
};
pub use viewport::{
    AffineMatrix, CaretHit, DragPreviewState, GeometryCaret, GeometryLine, GeometryMergedCell,
    GeometryObject, GeometryPoint, GeometryRect, GeometryTable, ImeCompositionState,
    ObjectTransformSpace, PageGeometryBinding, PageGeometryCache, PageGeometryIndex,
    SelectionRange, TableBoundsSpace, TableCellHit, ViewportCommand, ViewportState,
    ViewportTransform,
};
pub use worker::{run_pdf_edit_undo_save_reopen_parity, DocumentSource, WorkerCommand, WorkerHandle};
