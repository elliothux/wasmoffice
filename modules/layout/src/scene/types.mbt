///|
/// Device-independent retained scene graph primitives, shared table entries,
/// overlays, viewport, and residency budgets.

///|
/// Returns true iff `v` is neither NaN nor infinite.
pub fn is_finite_double(v : Double) -> Bool {
  !v.is_nan() && !v.is_inf()
}

///|
/// Returns true iff `v` is neither NaN nor infinite when represented as IEEE f32.
pub fn is_finite_f32_double(v : Double) -> Bool {
  if !is_finite_double(v) {
    return false
  }
  let f = Float::from_double(v)
  let back = f.to_double()
  is_finite_double(back)
}

///|
/// 2D affine matrix `[a c e; b d f; 0 0 1]`.
#derive(Eq, Debug)
pub(all) struct Mat2D {
  a : Double
  b : Double
  c : Double
  d : Double
  e : Double
  f : Double
}

///|
pub fn Mat2D::identity() -> Mat2D {
  { a: 1.0, b: 0.0, c: 0.0, d: 1.0, e: 0.0, f: 0.0, }
}

///|
pub fn Mat2D::translate(tx : Double, ty : Double) -> Mat2D {
  { a: 1.0, b: 0.0, c: 0.0, d: 1.0, e: tx, f: ty, }
}

///|
pub fn Mat2D::scale(sx : Double, sy : Double) -> Mat2D {
  { a: sx, b: 0.0, c: 0.0, d: sy, e: 0.0, f: 0.0, }
}

///|
pub fn Mat2D::multiply(self : Mat2D, other : Mat2D) -> Mat2D {
  {
    a: self.a * other.a + self.c * other.b,
    b: self.b * other.a + self.d * other.b,
    c: self.a * other.c + self.c * other.d,
    d: self.b * other.c + self.d * other.d,
    e: self.a * other.e + self.c * other.f + self.e,
    f: self.b * other.e + self.d * other.f + self.f,
  }
}

///|
pub fn Mat2D::is_finite(self : Mat2D) -> Bool {
  is_finite_double(self.a) &&
  is_finite_double(self.b) &&
  is_finite_double(self.c) &&
  is_finite_double(self.d) &&
  is_finite_double(self.e) &&
  is_finite_double(self.f)
}

///|
/// Axis-aligned rectangle `(x, y, w, h)` in logical scene coordinates.
#derive(Eq, Debug)
pub(all) struct Rect {
  x : Double
  y : Double
  w : Double
  h : Double
}

///|
pub fn Rect::is_finite(self : Rect) -> Bool {
  is_finite_double(self.x) &&
  is_finite_double(self.y) &&
  is_finite_double(self.w) &&
  is_finite_double(self.h)
}

///|
pub fn Rect::intersects(self : Rect, other : Rect) -> Bool {
  if self.w <= 0.0 || self.h <= 0.0 || other.w <= 0.0 || other.h <= 0.0 {
    return false
  }
  self.x < other.x + other.w &&
  self.x + self.w > other.x &&
  self.y < other.y + other.h &&
  self.y + self.h > other.y
}

///|
pub fn Rect::union(self : Rect, other : Rect) -> Rect {
  let x0 = self.x.min(other.x)
  let y0 = self.y.min(other.y)
  let x1 = (self.x + self.w.max(0.0)).max(other.x + other.w.max(0.0))
  let y1 = (self.y + self.h.max(0.0)).max(other.y + other.h.max(0.0))
  { x: x0, y: y0, w: x1 - x0, h: y1 - y0, }
}

///|
pub fn Rect::area(self : Rect) -> Double {
  if self.w <= 0.0 || self.h <= 0.0 {
    0.0
  } else {
    self.w * self.h
  }
}

///|
/// Unpremultiplied 8-bit sRGBA color.
#derive(Eq, Debug)
pub(all) struct Rgba8 {
  r : Byte
  g : Byte
  b : Byte
  a : Byte
}

///|
pub fn Rgba8::new(r : Byte, g : Byte, b : Byte, a : Byte) -> Rgba8 {
  { r, g, b, a, }
}

///|
/// Compositing blend mode (`0..=6`).
#derive(Eq, Hash, Debug)
pub(all) enum BlendMode {
  Normal
  Multiply
  Difference
  Overlay
  Darken
  SoftLight
  Color
}

///|
pub fn BlendMode::to_u8(self : BlendMode) -> Byte {
  match self {
    Normal => b'\x00'
    Multiply => b'\x01'
    Difference => b'\x02'
    Overlay => b'\x03'
    Darken => b'\x04'
    SoftLight => b'\x05'
    Color => b'\x06'
  }
}

///|
pub fn BlendMode::from_u8(raw : Byte) -> BlendMode? {
  match raw {
    b'\x00' => Some(Normal)
    b'\x01' => Some(Multiply)
    b'\x02' => Some(Difference)
    b'\x03' => Some(Overlay)
    b'\x04' => Some(Darken)
    b'\x05' => Some(SoftLight)
    b'\x06' => Some(Color)
    _ => None
  }
}

///|
/// Stroke rasterization alignment mode (`0..=2`).
#derive(Eq, Hash, Debug)
pub(all) enum RasterMode {
  Integer
  Fractional
  Coverage
}

///|
pub fn RasterMode::to_u8(self : RasterMode) -> Byte {
  match self {
    Integer => b'\x00'
    Fractional => b'\x01'
    Coverage => b'\x02'
  }
}

///|
pub fn RasterMode::from_u8(raw : Byte) -> RasterMode? {
  match raw {
    b'\x00' => Some(Integer)
    b'\x01' => Some(Fractional)
    b'\x02' => Some(Coverage)
    _ => None
  }
}

///|
/// Image sampling filter mode (`0=Auto, 1=Nearest, 2=Linear`).
#derive(Eq, Hash, Debug)
pub(all) enum SampleMode {
  Auto
  Nearest
  Linear
}

///|
pub fn SampleMode::to_u8(self : SampleMode) -> Byte {
  match self {
    Auto => b'\x00'
    Nearest => b'\x01'
    Linear => b'\x02'
  }
}

///|
pub fn SampleMode::from_u8(raw : Byte) -> SampleMode? {
  match raw {
    b'\x00' => Some(Auto)
    b'\x01' => Some(Nearest)
    b'\x02' => Some(Linear)
    _ => None
  }
}

///|
/// Mask evaluation channel (`0=Alpha, 1=Luminosity`).
#derive(Eq, Hash, Debug)
pub(all) enum MaskKind {
  Alpha
  Luminosity
}

///|
pub fn MaskKind::to_u8(self : MaskKind) -> Byte {
  match self {
    Alpha => b'\x00'
    Luminosity => b'\x01'
  }
}

///|
pub fn MaskKind::from_u8(raw : Byte) -> MaskKind? {
  match raw {
    b'\x00' => Some(Alpha)
    b'\x01' => Some(Luminosity)
    _ => None
  }
}

///|
/// External immutable resource category (`0=FontFace, 1=GlyphOutline, 2=Image`).
#derive(Eq, Compare, Hash, Debug)
pub(all) enum ResourceKind {
  FontFace
  GlyphOutline
  Image
}

///|
pub fn ResourceKind::to_u8(self : ResourceKind) -> Byte {
  match self {
    FontFace => b'\x00'
    GlyphOutline => b'\x01'
    Image => b'\x02'
  }
}

///|
pub fn ResourceKind::from_u8(raw : Byte) -> ResourceKind? {
  match raw {
    b'\x00' => Some(FontFace)
    b'\x01' => Some(GlyphOutline)
    b'\x02' => Some(Image)
    _ => None
  }
}

///|
/// Versioned reference to a font face, glyph outline, or decoded image resource.
#derive(Eq, Compare, Hash, Debug)
pub(all) struct ResourceRef {
  id : UInt64
  version : UInt64
  kind : ResourceKind
}

///|
pub fn ResourceRef::new(
  id : UInt64,
  version : UInt64,
  kind : ResourceKind,
) -> ResourceRef {
  { id, version, kind, }
}

///|
/// Builds a `ResourceRef` from a core `@base.ResourceId`.
pub fn ResourceRef::from_base_id(
  id : @base.ResourceId,
  version : UInt64,
  kind : ResourceKind,
) -> ResourceRef {
  { id: id.value(), version, kind, }
}

///|
/// Vector path segment.
#derive(Eq, Debug)
pub(all) enum PathSeg {
  Move(Double, Double)
  Line(Double, Double)
  Cubic(Double, Double, Double, Double, Double, Double)
  Close
}

///|
pub fn PathSeg::is_finite(self : PathSeg) -> Bool {
  match self {
    Move(x, y) => is_finite_double(x) && is_finite_double(y)
    Line(x, y) => is_finite_double(x) && is_finite_double(y)
    Cubic(x1, y1, x2, y2, x, y) =>
      is_finite_double(x1) &&
      is_finite_double(y1) &&
      is_finite_double(x2) &&
      is_finite_double(y2) &&
      is_finite_double(x) &&
      is_finite_double(y)
    Close => true
  }
}

///|
/// Gradient color stop (`offset` serialized as f32 on the wire).
#derive(Eq, Debug)
pub(all) struct GradientStop {
  offset : Double
  color : Rgba8
}

///|
pub fn GradientStop::is_finite(self : GradientStop) -> Bool {
  is_finite_f32_double(self.offset)
}

///|
/// Shared clip entry stored in the retained scene table.
#derive(Eq, Debug)
pub(all) enum ClipSpec {
  Rect(Double, Double, Double, Double)
  Path(Bool, ReadOnlyArray[PathSeg])
  GradientHalfPlane(Double, Double, Double, Double, Bool)
}

///|
pub fn ClipSpec::is_finite(self : ClipSpec) -> Bool {
  match self {
    Rect(x, y, w, h) =>
      is_finite_double(x) &&
      is_finite_double(y) &&
      is_finite_double(w) &&
      is_finite_double(h)
    Path(_, segs) => segs.all(seg => seg.is_finite())
    GradientHalfPlane(x0, y0, x1, y1, _) =>
      is_finite_double(x0) &&
      is_finite_double(y0) &&
      is_finite_double(x1) &&
      is_finite_double(y1)
  }
}

///|
/// Shared style entry stored in the retained scene table.
#derive(Eq, Debug)
pub(all) struct StyleSpec {
  fill_alpha : Double
  stroke_alpha : Double
  blend_mode : BlendMode
  line_width : Double
  miter_limit : Double
  cap : Byte
  join : Byte
}

///|
pub fn StyleSpec::is_finite(self : StyleSpec) -> Bool {
  is_finite_f32_double(self.fill_alpha) &&
  is_finite_f32_double(self.stroke_alpha) &&
  is_finite_double(self.line_width) &&
  is_finite_double(self.miter_limit)
}

///|
/// Overlay primitive kind (`0=Caret, 1=Selection, 2=DragGuide`).
#derive(Eq, Hash, Debug)
pub(all) enum OverlayKind {
  Caret
  Selection
  DragGuide
}

///|
pub fn OverlayKind::to_u8(self : OverlayKind) -> Byte {
  match self {
    Caret => b'\x00'
    Selection => b'\x01'
    DragGuide => b'\x02'
  }
}

///|
pub fn OverlayKind::from_u8(raw : Byte) -> OverlayKind? {
  match raw {
    b'\x00' => Some(Caret)
    b'\x01' => Some(Selection)
    b'\x02' => Some(DragGuide)
    _ => None
  }
}

///|
/// Volatile UI overlay item transported independently of content nodes.
#derive(Eq, Debug)
pub(all) struct OverlayItem {
  kind : OverlayKind
  x : Double
  y : Double
  w : Double
  h : Double
  color : Rgba8
}

///|
pub fn OverlayItem::is_finite(self : OverlayItem) -> Bool {
  is_finite_double(self.x) &&
  is_finite_double(self.y) &&
  is_finite_double(self.w) &&
  is_finite_double(self.h)
}

///|
/// Maps a document-space overlay item into screen-space viewport coordinates.
pub fn OverlayItem::transform_by_viewport(
  self : OverlayItem,
  viewport : ViewportSpec,
) -> OverlayItem {
  let rect = viewport.document_to_screen_rect({
    x: self.x,
    y: self.y,
    w: self.w,
    h: self.h,
  })
  {
    kind: self.kind,
    x: rect.x,
    y: rect.y,
    w: rect.w,
    h: rect.h,
    color: self.color,
  }
}

///|
/// Visible viewport rectangle, zoom factor, and prefetch margin in logical units.
#derive(Eq, Debug)
pub(all) struct ViewportSpec {
  scroll_x : Double
  scroll_y : Double
  width : Double
  height : Double
  zoom : Double
  prefetch_margin : Double
}

///|
pub fn ViewportSpec::is_finite(self : ViewportSpec) -> Bool {
  is_finite_double(self.scroll_x) &&
  is_finite_double(self.scroll_y) &&
  is_finite_double(self.width) &&
  is_finite_double(self.height) &&
  is_finite_double(self.zoom) &&
  is_finite_double(self.prefetch_margin)
}

///|
pub fn ViewportSpec::is_valid(self : ViewportSpec) -> Bool {
  self.is_finite() &&
  self.width >= 0.0 &&
  self.height >= 0.0 &&
  self.zoom > 0.0 &&
  self.prefetch_margin >= 0.0
}

///|
/// Authoritative document-space to screen-space affine transform:
/// `screenX = (docX - scroll_x) * zoom`, `screenY = (docY - scroll_y) * zoom`.
pub fn ViewportSpec::to_spatial_matrix(self : ViewportSpec) -> Mat2D {
  {
    a: self.zoom,
    b: 0.0,
    c: 0.0,
    d: self.zoom,
    e: -self.scroll_x * self.zoom,
    f: -self.scroll_y * self.zoom,
  }
}

///|
/// Maps a document-space rectangle into screen-space viewport coordinates.
pub fn ViewportSpec::document_to_screen_rect(
  self : ViewportSpec,
  rect : Rect,
) -> Rect {
  {
    x: (rect.x - self.scroll_x) * self.zoom,
    y: (rect.y - self.scroll_y) * self.zoom,
    w: rect.w * self.zoom,
    h: rect.h * self.zoom,
  }
}

///|
/// Returns the visible content rectangle expanded by `prefetch_margin` in scene units.
pub fn ViewportSpec::prefetch_rect(self : ViewportSpec) -> Rect {
  let inv_zoom = if self.zoom > 0.0 { 1.0 / self.zoom } else { 1.0 }
  let vis_w = self.width * inv_zoom
  let vis_h = self.height * inv_zoom
  let m = self.prefetch_margin.max(0.0)
  {
    x: self.scroll_x - m,
    y: self.scroll_y - m,
    w: vis_w + m * 2.0,
    h: vis_h + m * 2.0,
  }
}

///|
/// Hard residency and per-frame operation budgets enforced by projectors and player.
#derive(Eq, Debug)
pub(all) struct WindowBudget {
  max_resident_nodes : Int32
  max_resident_resources : Int32
  max_resident_bytes : Int32
  max_ops_per_frame : Int32
}

///|
pub fn WindowBudget::default() -> WindowBudget {
  {
    max_resident_nodes: 16384,
    max_resident_resources: 256,
    max_resident_bytes: 16 * 1024 * 1024,
    max_ops_per_frame: 32768,
  }
}
