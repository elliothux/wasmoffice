//! Typed ODC2 flat scene AST structs and enums.

use crate::opcodes::*;


#[derive(Copy, Clone, Debug, PartialEq)]
pub struct SceneRect {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

#[derive(Copy, Clone, Debug, PartialEq)]
pub struct SceneMatrix {
    pub a: f64,
    pub b: f64,
    pub c: f64,
    pub d: f64,
    pub e: f64,
    pub f: f64,
}

impl SceneMatrix {
    pub const IDENTITY: Self = Self {
        a: 1.0,
        b: 0.0,
        c: 0.0,
        d: 1.0,
        e: 0.0,
        f: 0.0,
    };

    pub fn multiply(self, other: Self) -> Self {
        Self {
            a: self.a * other.a + self.c * other.b,
            b: self.b * other.a + self.d * other.b,
            c: self.a * other.c + self.c * other.d,
            d: self.b * other.c + self.d * other.d,
            e: self.a * other.e + self.c * other.f + self.e,
            f: self.b * other.e + self.d * other.f + self.f,
        }
    }

    pub fn transform_point(self, x: f64, y: f64) -> (f64, f64) {
        (self.a * x + self.c * y + self.e, self.b * x + self.d * y + self.f)
    }

    pub fn invert(self) -> Option<Self> {
        let det = self.a * self.d - self.b * self.c;
        if !det.is_finite() || det.abs() <= 1e-18 {
            return None;
        }
        let inv = 1.0 / det;
        let out = Self {
            a: self.d * inv,
            b: -self.b * inv,
            c: -self.c * inv,
            d: self.a * inv,
            e: (self.c * self.f - self.d * self.e) * inv,
            f: (self.b * self.e - self.a * self.f) * inv,
        };
        if out.a.is_finite()
            && out.b.is_finite()
            && out.c.is_finite()
            && out.d.is_finite()
            && out.e.is_finite()
            && out.f.is_finite()
        {
            Some(out)
        } else {
            None
        }
    }
}

#[derive(Copy, Clone, Debug, PartialEq, Eq)]
pub enum BlendMode {
    Normal,
    Multiply,
    Difference,
    Overlay,
    Darken,
    SoftLight,
    Color,
}

impl BlendMode {
    pub fn from_code(code: i32) -> Option<Self> {
        match code {
            BLEND_NORMAL => Some(Self::Normal),
            BLEND_MULTIPLY => Some(Self::Multiply),
            BLEND_DIFFERENCE => Some(Self::Difference),
            BLEND_OVERLAY => Some(Self::Overlay),
            BLEND_DARKEN => Some(Self::Darken),
            BLEND_SOFT_LIGHT => Some(Self::SoftLight),
            BLEND_COLOR => Some(Self::Color),
            _ => None,
        }
    }
}

#[derive(Copy, Clone, Debug, PartialEq, Eq)]
pub enum RasterMode {
    Integer,
    Fractional,
    Coverage,
}

impl RasterMode {
    pub(crate) fn from_code(code: i32) -> Option<Self> {
        match code {
            RASTER_INTEGER => Some(Self::Integer),
            RASTER_FRACTIONAL => Some(Self::Fractional),
            RASTER_COVERAGE => Some(Self::Coverage),
            _ => None,
        }
    }
}

#[derive(Clone, Debug, PartialEq)]
pub enum PathSegment {
    Move {
        x: f64,
        y: f64,
    },
    Line {
        x: f64,
        y: f64,
    },
    Cubic {
        x1: f64,
        y1: f64,
        x2: f64,
        y2: f64,
        x: f64,
        y: f64,
    },
    Close,
}

#[derive(Clone, Debug, PartialEq)]
pub struct GradientStop {
    pub position: f64,
    pub color: String,
    pub opacity: f64,
}

#[derive(Clone, Debug, PartialEq)]
pub struct AxialShading {
    pub transforms: Vec<SceneMatrix>,
    pub start_x: f64,
    pub end_x: f64,
    pub y: f64,
    pub start_bounded: bool,
    pub end_bounded: bool,
}

#[derive(Clone, Debug, PartialEq)]
pub struct GradientClip {
    pub axial: AxialShading,
}

#[derive(Clone, Debug, PartialEq)]
pub struct DrawStyle {
    pub fill_alpha: f64,
    pub stroke_alpha: f64,
    pub even_odd: bool,
    pub cap: i32,
    pub join: i32,
    pub miter: f64,
    pub dash: Vec<f64>,
    pub dash_offset: f64,
    pub blend: BlendMode,
}

impl Default for DrawStyle {
    fn default() -> Self {
        Self {
            fill_alpha: 1.0,
            stroke_alpha: 1.0,
            even_odd: false,
            cap: 0,
            join: 0,
            miter: 10.0,
            dash: Vec::new(),
            dash_offset: 0.0,
            blend: BlendMode::Normal,
        }
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct GlyphItem {
    pub outline: String,
    pub x: f64,
    pub y: f64,
}

#[derive(Clone, Debug, PartialEq)]
pub struct GlyphRun {
    pub upem: i32,
    pub font_bounds: Option<[i32; 4]>,
    pub stroke_width: f64,
    pub scale_x: f64,
    pub scale_y: f64,
    pub glyphs: Vec<GlyphItem>,
}

#[derive(Copy, Clone, Debug, PartialEq)]
pub struct ImageCrop {
    pub clip: SceneRect,
    pub visible: SceneRect,
}

#[derive(Clone, Debug, PartialEq)]
pub struct RectangleDashSpan {
    pub edge: i32,
    pub length: f64,
    pub start: f64,
    pub end: f64,
    pub join: bool,
}

#[derive(Clone, Debug, PartialEq)]
pub struct PathPaint {
    pub path: Vec<PathSegment>,
    pub fill: String,
    pub stroke: String,
    pub line_width: f64,
    pub stroke_geometry: String,
    pub stroke_non_rectangular: bool,
}

#[derive(Clone, Debug, PartialEq)]
pub enum ClipTarget {
    Rect([f64; 4]),
    Path(Vec<PathSegment>),
}

#[derive(Clone, Debug, PartialEq)]
pub enum DrawCommand {
    FillRect {
        rect: SceneRect,
        color: String,
        screen_fractional: bool,
    },
    GradientRect {
        rect: SceneRect,
        stops: Vec<GradientStop>,
    },
    RadialGradientRect {
        rect: SceneRect,
        stops: Vec<GradientStop>,
        circles: [f64; 6],
    },
    PatternRect {
        rect: SceneRect,
        period: f64,
        mask: Vec<u8>,
        zero: String,
        one: String,
        screen_device: bool,
    },
    StrokeRect {
        rect: SceneRect,
        color: String,
        line_width: f64,
        screen_fractional: bool,
    },
    Glyphs {
        x: f64,
        y: f64,
        color: String,
        runs: Vec<GlyphRun>,
    },
    Image {
        rect: SceneRect,
        key: String,
        interpolate: Option<bool>,
        preserve_pixels: bool,
        crop: Option<ImageCrop>,
    },
    BitmapGlyph {
        rect: SceneRect,
        key: String,
        interpolate: Option<bool>,
        ppem_x: i32,
        ppem_y: i32,
        opacity: f64,
    },
    ImageRow {
        key: String,
        interpolate: Option<bool>,
        preserve_pixels: bool,
        y: f64,
        width: f64,
        height: f64,
        x_positions: Vec<f64>,
    },
    Path {
        paint: PathPaint,
    },
    OutlinedPath {
        paint: PathPaint,
        outline: Vec<PathSegment>,
        stroke_bounds: Option<[f64; 4]>,
    },
    DashedPath {
        paint: PathPaint,
        pieces: Vec<Vec<(f64, f64)>>,
    },
    RectangleDashedPath {
        paint: PathPaint,
        spans: Vec<RectangleDashSpan>,
    },
    TextRule {
        paint: PathPaint,
    },
    Transform {
        matrix: SceneMatrix,
    },
    ClipRect {
        rect: SceneRect,
        shading: Option<GradientClip>,
    },
    ImageFrame {
        rect: SceneRect,
    },
    Style {
        style: DrawStyle,
    },
    PixelCenters,
    IntegerScreenGlyphs,
    Restore,
    ClipPath {
        even_odd: bool,
        target: ClipTarget,
        shading: Option<GradientClip>,
    },
    Layer {
        opacity: f64,
        commands: Vec<DrawCommand>,
    },
    Mask {
        luminosity: bool,
        backdrop: String,
        transfer: String,
        mask: Vec<DrawCommand>,
        commands: Vec<DrawCommand>,
    },
    Tile {
        width: f64,
        height: f64,
        columns: i32,
        rows: i32,
        matrix: SceneMatrix,
        resolution_x: f64,
        resolution_y: f64,
        replay: bool,
        commands: Vec<DrawCommand>,
    },
    ChartTile {
        key: String,
        commands: Vec<DrawCommand>,
    },
}

#[derive(Clone, Debug, PartialEq)]
pub struct SceneNode {
    pub node_id: String,
    pub byte_offset: usize,
    pub byte_end: usize,
    pub command_count: usize,
    pub content_hash: u64,
    pub bounds: SceneRect,
}

#[derive(Clone, Debug, PartialEq)]
pub struct SceneRegion {
    pub index: usize,
    pub width: f64,
    pub height: f64,
    pub stroke_raster: RasterMode,
    pub glyph_raster: RasterMode,
    pub backing_clip: bool,
    pub nodes: Vec<SceneNode>,
    pub commands: Vec<DrawCommand>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct SceneGrid {
    pub rects: Vec<SceneRect>,
    pub clips: Vec<SceneRect>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct SceneDocument {
    pub wide: bool,
    pub strings: Vec<String>,
    pub regions: Vec<SceneRegion>,
    pub grid: Option<SceneGrid>,
}

/// Raw view over a validated ODC2 scene header for cheap node-level replay/caching.
#[derive(Clone, Debug)]
pub struct SceneRegionHeader {
    pub index: usize,
    pub width: f64,
    pub height: f64,
    pub stroke_raster: RasterMode,
    pub glyph_raster: RasterMode,
    pub backing_clip: bool,
    pub cmd_start: usize,
    pub cmd_end: usize,
    pub nodes: Vec<SceneNode>,
}

#[derive(Clone, Debug)]
pub struct SceneIndex {
    pub wide: bool,
    pub strings: Vec<String>,
    pub regions: Vec<SceneRegionHeader>,
    pub grid: Option<SceneGrid>,
}
