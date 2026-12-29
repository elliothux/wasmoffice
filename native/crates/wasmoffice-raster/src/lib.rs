//! Pure ODC2 flat scene CPU rasterizer backed by `tiny-skia`.
//!
//! Contains zero mutable document state and has no dependency on `wasmoffice-sys`.

pub mod budget;
pub mod cache;
pub mod chart_cache;
pub mod color;
pub mod cursor;
mod cursor_index;
mod cursor_types;
pub mod error;
pub mod executor;
mod executor_helpers;
mod executor_png;
pub mod opcodes;
pub mod path;
mod raster_hints;
pub mod surface;
mod surface_mask;
mod surface_paint;

#[cfg(test)]
mod tests;
#[cfg(test)]
mod tests_odc2_parity;
#[cfg(test)]
mod tests_regression;

pub use budget::{
    DEFAULT_MAX_EDGE, DEFAULT_MAX_OUTPUT_BYTES, DEFAULT_MAX_PIXELS,
    DEFAULT_MAX_WORKING_SET_BYTES, RenderBudgetEstimate, RenderBudgetLimits, RenderOutput,
    RenderTile, WorkingSetTracker, plan_render_tiles, validate_and_estimate_render,
};
pub use cache::{CacheKey, CachedNode, CachedRenderResult, SceneCache};
pub use chart_cache::{CHART_KEY_LIMIT, CHART_PIXEL_LIMIT, ChartTileCache};
pub use color::{clamp_byte, parse_css_color};
pub use cursor::{
    AxialShading, BlendMode, ClipTarget, DrawCommand, DrawStyle, GlyphItem, GlyphRun,
    GradientClip, GradientStop, ImageCrop, PathPaint, PathSegment, RasterMode, RectangleDashSpan,
    SceneCursor, SceneDocument, SceneGrid, SceneIndex, SceneMatrix, SceneNode, SceneRect,
    SceneRegion, SceneRegionHeader, decode_node_commands, decode_region_commands, decode_scene,
    parse_scene_index,
};
pub use error::RasterError;
pub use executor::{
    ExecuteOptions, ExecutedRgbaScene, ExecutedScene, encode_png_rgba, execute_flat_scene,
    execute_flat_scene_rgba, execute_flat_scene_rgba_with_cache,
};
pub use opcodes::*;
pub use path::{
    ParsedGradientStop, interpolate_gradient_stops, parse_gradient_stops, parse_svg_path,
    rect_to_skia_path, sample_linear_gradient, sample_radial_gradient, segments_to_skia_path,
};
pub use surface::{
    CompositeOp, DecodedRasterImage, MaskTransferOptions, RasterSurface, RenderBackground,
    unpremultiply_rgba,
};
pub use surface_mask::TrackedMask;
