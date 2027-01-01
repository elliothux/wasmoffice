//! Frozen WOSC v2 scene protocol types matching MoonBit `wasmoffice/layout/scene`.

use serde::{Deserialize, Serialize};

pub const WOSC_MAGIC: u32 = 0x4353_4F57; // "WOSC" little-endian
pub const WOSC_VERSION: u32 = 2;
pub const WOSC_HEADER_LEN: usize = 44;

pub const MAX_RESOURCES_PER_FRAME: usize = 65_536;
pub const MAX_OPS_PER_FRAME: usize = 131_072;
pub const MAX_NODE_RESOURCES: usize = 4_096;
pub const MAX_PATH_SEGS: usize = 65_536;
pub const MAX_STOPS: usize = 4_096;
pub const MAX_GLYPHS_PER_OP: usize = 65_536;
pub const MAX_MASK_PRIMS: usize = 4_096;
pub const MAX_DASHES: usize = 1_024;
pub const MAX_CHART_BARS: usize = 16_384;
pub const MAX_IMAGE_ROW: usize = 4_096;
pub const MAX_OVERLAYS: usize = 16_384;
pub const MAX_TILE_REPS: u32 = 65_536;

#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct Mat2D {
    pub a: f64,
    pub b: f64,
    pub c: f64,
    pub d: f64,
    pub e: f64,
    pub f: f64,
}

impl Mat2D {
    pub const fn identity() -> Self {
        Self {
            a: 1.0,
            b: 0.0,
            c: 0.0,
            d: 1.0,
            e: 0.0,
            f: 0.0,
        }
    }

    pub const fn translate(tx: f64, ty: f64) -> Self {
        Self {
            a: 1.0,
            b: 0.0,
            c: 0.0,
            d: 1.0,
            e: tx,
            f: ty,
        }
    }

    pub const fn scale(sx: f64, sy: f64) -> Self {
        Self {
            a: sx,
            b: 0.0,
            c: 0.0,
            d: sy,
            e: 0.0,
            f: 0.0,
        }
    }

    #[inline]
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

    #[inline]
    pub fn transform_point(self, x: f64, y: f64) -> (f64, f64) {
        (self.a * x + self.c * y + self.e, self.b * x + self.d * y + self.f)
    }

    #[inline]
    pub fn is_finite(self) -> bool {
        self.a.is_finite()
            && self.b.is_finite()
            && self.c.is_finite()
            && self.d.is_finite()
            && self.e.is_finite()
            && self.f.is_finite()
    }
}

impl Default for Mat2D {
    fn default() -> Self {
        Self::identity()
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct Rect {
    pub x: f64,
    pub y: f64,
    pub w: f64,
    pub h: f64,
}

impl Rect {
    pub const fn new(x: f64, y: f64, w: f64, h: f64) -> Self {
        Self { x, y, w, h }
    }

    #[inline]
    pub fn is_finite(self) -> bool {
        self.x.is_finite() && self.y.is_finite() && self.w.is_finite() && self.h.is_finite()
    }

    #[inline]
    pub fn is_empty(self) -> bool {
        self.w <= 0.0 || self.h <= 0.0
    }

    #[inline]
    pub fn right(self) -> f64 {
        self.x + self.w
    }

    #[inline]
    pub fn bottom(self) -> f64 {
        self.y + self.h
    }

    #[inline]
    pub fn intersects(self, other: Self) -> bool {
        !self.is_empty()
            && !other.is_empty()
            && self.x < other.right()
            && self.right() > other.x
            && self.y < other.bottom()
            && self.bottom() > other.y
    }

    #[inline]
    pub fn union(self, other: Self) -> Self {
        if self.is_empty() {
            return other;
        }
        if other.is_empty() {
            return self;
        }
        let x0 = self.x.min(other.x);
        let y0 = self.y.min(other.y);
        let x1 = self.right().max(other.right());
        let y1 = self.bottom().max(other.bottom());
        Self::new(x0, y0, x1 - x0, y1 - y0)
    }

    #[inline]
    pub fn intersect(self, other: Self) -> Option<Self> {
        let x0 = self.x.max(other.x);
        let y0 = self.y.max(other.y);
        let x1 = self.right().min(other.right());
        let y1 = self.bottom().min(other.bottom());
        if x1 > x0 && y1 > y0 {
            Some(Self::new(x0, y0, x1 - x0, y1 - y0))
        } else {
            None
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub struct Rgba8 {
    pub r: u8,
    pub g: u8,
    pub b: u8,
    pub a: u8,
}

impl Rgba8 {
    pub const fn new(r: u8, g: u8, b: u8, a: u8) -> Self {
        Self { r, g, b, a }
    }

    pub const fn to_array(self) -> [u8; 4] {
        [self.r, self.g, self.b, self.a]
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[repr(u8)]
pub enum BlendMode {
    Normal = 0,
    Multiply = 1,
    Difference = 2,
    Overlay = 3,
    Darken = 4,
    SoftLight = 5,
    Color = 6,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[repr(u8)]
pub enum RasterMode {
    Integer = 0,
    Fractional = 1,
    Coverage = 2,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[repr(u8)]
pub enum SampleMode {
    Auto = 0,
    Nearest = 1,
    Linear = 2,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[repr(u8)]
pub enum MaskKind {
    Alpha = 0,
    Luminosity = 1,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
#[repr(u8)]
pub enum ResourceKind {
    FontFace = 0,
    GlyphOutline = 1,
    Image = 2,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
pub struct ResourceRef {
    pub id: u64,
    pub version: u64,
    pub kind: ResourceKind,
}

impl ResourceRef {
    pub const fn font_face(id: u64, version: u64) -> Self {
        Self {
            id,
            version,
            kind: ResourceKind::FontFace,
        }
    }

    pub const fn glyph_outline(id: u64, version: u64) -> Self {
        Self {
            id,
            version,
            kind: ResourceKind::GlyphOutline,
        }
    }

    pub const fn image(id: u64, version: u64) -> Self {
        Self {
            id,
            version,
            kind: ResourceKind::Image,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub enum PathSeg {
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

#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct GradientStop {
    pub offset: f32,
    pub color: Rgba8,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub enum MaskPrim {
    Rect {
        rect: Rect,
        color: Rgba8,
    },
    Radial {
        cx0: f64,
        cy0: f64,
        r0: f64,
        cx1: f64,
        cy1: f64,
        r1: f64,
        stops: Vec<GradientStop>,
    },
    Path {
        even_odd: bool,
        color: Rgba8,
        segs: Vec<PathSeg>,
    },
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub enum ClipSpec {
    Rect(Rect),
    Path {
        even_odd: bool,
        segs: Vec<PathSeg>,
    },
    GradientHalfPlane {
        x0: f64,
        y0: f64,
        x1: f64,
        y1: f64,
        keep_positive: bool,
    },
}

#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct StyleSpec {
    pub fill_alpha: f32,
    pub stroke_alpha: f32,
    pub blend_mode: BlendMode,
    pub line_width: f64,
    pub miter_limit: f64,
    pub cap: u8,
    pub join: u8,
}

impl Default for StyleSpec {
    fn default() -> Self {
        Self {
            fill_alpha: 1.0,
            stroke_alpha: 1.0,
            blend_mode: BlendMode::Normal,
            line_width: 1.0,
            miter_limit: 10.0,
            cap: 0,
            join: 0,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct GlyphPos {
    pub glyph_id: u32,
    pub x: f64,
    pub y: f64,
}

#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct ChartBar {
    pub rect: Rect,
    pub color: Rgba8,
}

/// All 26 WOSC v2 draw opcodes (`0..=13, 15..=26`; `14` is intentionally illegal).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub enum DrawOp {
    FillRect {
        rect: Rect,
        color: Rgba8,
    },
    GradientRect {
        rect: Rect,
        x0: f64,
        y0: f64,
        x1: f64,
        y1: f64,
        has_clip_halfplane: bool,
        stops: Vec<GradientStop>,
    },
    RadialGradientRect {
        rect: Rect,
        cx0: f64,
        cy0: f64,
        r0: f64,
        cx1: f64,
        cy1: f64,
        r1: f64,
        stops: Vec<GradientStop>,
    },
    PatternRect {
        rect: Rect,
        img_id: u64,
        img_ver: u64,
        tile_w: f64,
        tile_h: f64,
        sample_mode: SampleMode,
    },
    StrokeRect {
        rect: Rect,
        stroke_w: f64,
        color: Rgba8,
        raster_mode: RasterMode,
    },
    Glyphs {
        face_id: u64,
        face_ver: u64,
        font_size: f64,
        color: Rgba8,
        integer_snap: bool,
        glyphs: Vec<GlyphPos>,
    },
    Image {
        rect: Rect,
        img_id: u64,
        img_ver: u64,
        sample_mode: SampleMode,
    },
    Path {
        is_stroke: bool,
        even_odd: bool,
        stroke_w: f64,
        color: Rgba8,
        segs: Vec<PathSeg>,
    },
    Transform(Mat2D),
    ClipRect(Rect),
    Style {
        fill_alpha: f32,
        stroke_alpha: f32,
        blend_mode: BlendMode,
    },
    PixelCenters(bool),
    IntegerScreenGlyphs(bool),
    Restore,
    // Opcode 14 is permanently reserved and rejected.
    ClipPath {
        even_odd: bool,
        segs: Vec<PathSeg>,
    },
    Layer {
        opacity: f32,
        blend_mode: BlendMode,
        clip_bounds: Rect,
    },
    Mask {
        mask_kind: MaskKind,
        mask_bounds: Rect,
        prims: Vec<MaskPrim>,
    },
    Tile {
        tile_id: u64,
        rect: Rect,
        rx: u32,
        ry: u32,
        color: Rgba8,
    },
    ChartTile {
        chart_id: u64,
        rect: Rect,
        bars: Vec<ChartBar>,
    },
    OutlinedPath {
        stroke_w: f64,
        fill: Rgba8,
        stroke: Rgba8,
        even_odd: bool,
        segs: Vec<PathSeg>,
    },
    DashedPath {
        stroke_w: f64,
        color: Rgba8,
        dash_offset: f64,
        dashes: Vec<f64>,
        segs: Vec<PathSeg>,
    },
    RectangleDashedPath {
        rect: Rect,
        stroke_w: f64,
        color: Rgba8,
        dash_offset: f64,
        dashes: Vec<f64>,
    },
    TextRule {
        x0: f64,
        y0: f64,
        x1: f64,
        y1: f64,
        thickness: f64,
        color: Rgba8,
        integer_snap: bool,
    },
    ImageRow {
        x: f64,
        y: f64,
        item_w: f64,
        item_h: f64,
        gap: f64,
        images: Vec<(u64, u64)>,
    },
    ImageFrame {
        x: f64,
        y: f64,
        w: f64,
        h: f64,
        border_w: f64,
        border_rgba: Rgba8,
        img_id: u64,
        img_ver: u64,
        sample_mode: SampleMode,
    },
    BitmapGlyph {
        rect: Rect,
        img_id: u64,
        img_ver: u64,
        color: Rgba8,
        integer_snap: bool,
    },
}

impl DrawOp {
    pub fn opcode(&self) -> u8 {
        match self {
            Self::FillRect { .. } => 0,
            Self::GradientRect { .. } => 1,
            Self::RadialGradientRect { .. } => 2,
            Self::PatternRect { .. } => 3,
            Self::StrokeRect { .. } => 4,
            Self::Glyphs { .. } => 5,
            Self::Image { .. } => 6,
            Self::Path { .. } => 7,
            Self::Transform(_) => 8,
            Self::ClipRect(_) => 9,
            Self::Style { .. } => 10,
            Self::PixelCenters(_) => 11,
            Self::IntegerScreenGlyphs(_) => 12,
            Self::Restore => 13,
            Self::ClipPath { .. } => 15,
            Self::Layer { .. } => 16,
            Self::Mask { .. } => 17,
            Self::Tile { .. } => 18,
            Self::ChartTile { .. } => 19,
            Self::OutlinedPath { .. } => 20,
            Self::DashedPath { .. } => 21,
            Self::RectangleDashedPath { .. } => 22,
            Self::TextRule { .. } => 23,
            Self::ImageRow { .. } => 24,
            Self::ImageFrame { .. } => 25,
            Self::BitmapGlyph { .. } => 26,
        }
    }

    pub fn is_state_op(&self) -> bool {
        matches!(
            self,
            Self::Transform(_)
                | Self::ClipRect(_)
                | Self::Style { .. }
                | Self::PixelCenters(_)
                | Self::IntegerScreenGlyphs(_)
                | Self::Restore
                | Self::ClipPath { .. }
                | Self::Layer { .. }
                | Self::Mask { .. }
        )
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct DrawNode {
    pub id: u64,
    pub region_id: u64,
    pub spatial_id: u32,
    pub clip_id: u32,
    pub style_id: u32,
    pub z_order: i32,
    pub bounds: Rect,
    pub resource_refs: Vec<ResourceRef>,
    pub op: DrawOp,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[repr(u8)]
pub enum OverlayKind {
    Caret = 0,
    Selection = 1,
    DragGuide = 2,
}

#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct OverlayItem {
    pub kind: OverlayKind,
    pub rect: Rect,
    pub color: Rgba8,
}

#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct ViewportSpec {
    pub scroll_x: f64,
    pub scroll_y: f64,
    pub width: f64,
    pub height: f64,
    pub zoom: f64,
    pub prefetch_margin: f64,
}

impl ViewportSpec {
    #[inline]
    pub fn is_valid(self) -> bool {
        self.scroll_x.is_finite()
            && self.scroll_y.is_finite()
            && self.width.is_finite()
            && self.height.is_finite()
            && self.zoom.is_finite()
            && self.prefetch_margin.is_finite()
            && self.width >= 0.0
            && self.height >= 0.0
            && self.zoom > 0.0
            && self.prefetch_margin >= 0.0
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub enum SceneDeltaOp {
    SetViewport(ViewportSpec),
    UpsertSpatial { spatial_id: u32, matrix: Mat2D },
    RemoveSpatial(u32),
    UpsertClip { clip_id: u32, clip: ClipSpec },
    RemoveClip(u32),
    UpsertStyle { style_id: u32, style: StyleSpec },
    RemoveStyle(u32),
    InsertNode(DrawNode),
    UpdateNode(DrawNode),
    RemoveNode(u64),
    EvictRegion(u64),
    UpdateOverlay(Vec<OverlayItem>),
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub enum SceneFrame {
    Reset {
        generation: u64,
        doc_version: u64,
        required_resources: Vec<ResourceRef>,
        ops: Vec<SceneDeltaOp>,
    },
    Delta {
        base_generation: u64,
        target_generation: u64,
        doc_version: u64,
        required_resources: Vec<ResourceRef>,
        ops: Vec<SceneDeltaOp>,
    },
}

impl SceneFrame {
    pub fn target_generation(&self) -> u64 {
        match self {
            Self::Reset { generation, .. } => *generation,
            Self::Delta {
                target_generation, ..
            } => *target_generation,
        }
    }

    pub fn doc_version(&self) -> u64 {
        match self {
            Self::Reset { doc_version, .. } | Self::Delta { doc_version, .. } => *doc_version,
        }
    }

    pub fn required_resources(&self) -> &[ResourceRef] {
        match self {
            Self::Reset {
                required_resources, ..
            }
            | Self::Delta {
                required_resources, ..
            } => required_resources,
        }
    }

    pub fn ops(&self) -> &[SceneDeltaOp] {
        match self {
            Self::Reset { ops, .. } | Self::Delta { ops, .. } => ops,
        }
    }
}
