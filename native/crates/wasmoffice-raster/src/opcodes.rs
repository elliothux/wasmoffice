//! Canonical ODC2 flat scene format constants and opcode identifiers.
//!
//! Matches `modules/layout/src/flat-scene.mbt` and `packages/wasm/src/abi/scene-operands.ts`.

pub const ODC2_MAGIC: i32 = 0x3243444f;
pub const HEADER_BYTES: usize = 28;
pub const REGION_HEADER_BYTES: usize = 28;
pub const NODE_ENTRY_BYTES: usize = 56;
pub const MAX_STATE_STACK_DEPTH: usize = 128;
pub const MAX_LAYER_DEPTH: usize = 8;
pub const TILE_REPLAY_WORK: i64 = 1_048_576;
pub const MAX_TILE_REPETITIONS: i64 = 4_096;
pub const MAX_CHART_NESTING_DEPTH: usize = 32;

// All 26 ODC2 draw opcodes (0..=13, 15..=26; opcode 14 is unused/reserved).
pub const OP_FILL_RECT: i32 = 0;
pub const OP_GRADIENT_RECT: i32 = 1;
pub const OP_RADIAL_GRADIENT_RECT: i32 = 2;
pub const OP_PATTERN_RECT: i32 = 3;
pub const OP_STROKE_RECT: i32 = 4;
pub const OP_GLYPHS: i32 = 5;
pub const OP_IMAGE: i32 = 6;
pub const OP_PATH: i32 = 7;
pub const OP_TRANSFORM: i32 = 8;
pub const OP_CLIP_RECT: i32 = 9;
pub const OP_STYLE: i32 = 10;
pub const OP_PIXEL_CENTERS: i32 = 11;
pub const OP_INTEGER_SCREEN_GLYPHS: i32 = 12;
pub const OP_RESTORE: i32 = 13;
pub const OP_CLIP_PATH: i32 = 15;
pub const OP_LAYER: i32 = 16;
pub const OP_MASK: i32 = 17;
pub const OP_TILE: i32 = 18;
pub const OP_CHART_TILE: i32 = 19;
pub const OP_OUTLINED_PATH: i32 = 20;
pub const OP_DASHED_PATH: i32 = 21;
pub const OP_RECTANGLE_DASHED_PATH: i32 = 22;
pub const OP_TEXT_RULE: i32 = 23;
pub const OP_IMAGE_ROW: i32 = 24;
pub const OP_IMAGE_FRAME: i32 = 25;
pub const OP_BITMAP_GLYPH: i32 = 26;

// Path segment opcodes.
pub const PATH_MOVE: i32 = 0;
pub const PATH_LINE: i32 = 1;
pub const PATH_CUBIC: i32 = 2;
pub const PATH_CLOSE: i32 = 3;

// Blend mode identifiers.
pub const BLEND_NORMAL: i32 = 0;
pub const BLEND_MULTIPLY: i32 = 1;
pub const BLEND_DIFFERENCE: i32 = 2;
pub const BLEND_OVERLAY: i32 = 3;
pub const BLEND_DARKEN: i32 = 4;
pub const BLEND_SOFT_LIGHT: i32 = 5;
pub const BLEND_COLOR: i32 = 6;

// Raster mode identifiers for region stroke/glyph raster hints.
pub const RASTER_INTEGER: i32 = 0;
pub const RASTER_FRACTIONAL: i32 = 1;
pub const RASTER_COVERAGE: i32 = 2;

// Image sampling modes.
pub const SAMPLE_AUTO: i32 = -1;
pub const SAMPLE_NEAREST: i32 = 0;
pub const SAMPLE_LINEAR: i32 = 1;
