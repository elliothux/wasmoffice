///|
/// All 26 frozen WOSC v2 draw operations (`0..=13, 15..=26`; `14` is illegal),
/// their helper payload types, and `DrawNode`.

///|
/// Primitive shape inside a `Mask` draw operation.
#derive(Eq, Debug)
pub(all) enum MaskPrim {
  Rect(Double, Double, Double, Double, Rgba8)
  Radial(
    Double,
    Double,
    Double,
    Double,
    Double,
    Double,
    ReadOnlyArray[GradientStop],
  )
  Path(Bool, Rgba8, ReadOnlyArray[PathSeg])
}

///|
/// Positioned glyph entry inside a `Glyphs` draw operation.
#derive(Eq, Debug)
pub(all) struct GlyphPos {
  glyph_id : UInt32
  x : Double
  y : Double
}

///|
/// Bar entry inside a `ChartTile` draw operation.
#derive(Eq, Debug)
pub(all) struct ChartBar {
  x : Double
  y : Double
  w : Double
  h : Double
  color : Rgba8
}

///|
/// All 26 frozen WOSC v2 draw operations (`0..=13, 15..=26`; `14` is illegal).
#derive(Eq, Debug)
pub(all) enum DrawOp {
  FillRect(rect~ : Rect, color~ : Rgba8)
  GradientRect(
    rect~ : Rect,
    x0~ : Double,
    y0~ : Double,
    x1~ : Double,
    y1~ : Double,
    has_clip_halfplane~ : Bool,
    stops~ : ReadOnlyArray[GradientStop],
  )
  RadialGradientRect(
    rect~ : Rect,
    cx0~ : Double,
    cy0~ : Double,
    r0~ : Double,
    cx1~ : Double,
    cy1~ : Double,
    r1~ : Double,
    stops~ : ReadOnlyArray[GradientStop],
  )
  PatternRect(
    rect~ : Rect,
    img_id~ : UInt64,
    img_ver~ : UInt64,
    tile_w~ : Double,
    tile_h~ : Double,
    sample_mode~ : SampleMode,
  )
  StrokeRect(
    rect~ : Rect,
    stroke_w~ : Double,
    color~ : Rgba8,
    raster_mode~ : RasterMode,
  )
  Glyphs(
    face_id~ : UInt64,
    face_ver~ : UInt64,
    font_size~ : Double,
    color~ : Rgba8,
    integer_snap~ : Bool,
    glyphs~ : ReadOnlyArray[GlyphPos],
  )
  Image(
    rect~ : Rect,
    img_id~ : UInt64,
    img_ver~ : UInt64,
    sample_mode~ : SampleMode,
  )
  Path(
    is_stroke~ : Bool,
    even_odd~ : Bool,
    stroke_w~ : Double,
    color~ : Rgba8,
    segs~ : ReadOnlyArray[PathSeg],
  )
  Transform(matrix~ : Mat2D)
  ClipRect(rect~ : Rect)
  Style(fill_alpha~ : Double, stroke_alpha~ : Double, blend_mode~ : BlendMode)
  PixelCenters(enabled~ : Bool)
  IntegerScreenGlyphs(enabled~ : Bool)
  Restore
  ClipPath(even_odd~ : Bool, segs~ : ReadOnlyArray[PathSeg])
  Layer(opacity~ : Double, blend_mode~ : BlendMode, clip_bounds~ : Rect)
  Mask(
    mask_kind~ : MaskKind,
    mask_bounds~ : Rect,
    prims~ : ReadOnlyArray[MaskPrim],
  )
  Tile(
    tile_id~ : UInt64,
    rect~ : Rect,
    rx~ : UInt32,
    ry~ : UInt32,
    color~ : Rgba8,
  )
  ChartTile(chart_id~ : UInt64, rect~ : Rect, bars~ : ReadOnlyArray[ChartBar])
  OutlinedPath(
    stroke_w~ : Double,
    fill_color~ : Rgba8,
    stroke_color~ : Rgba8,
    even_odd~ : Bool,
    segs~ : ReadOnlyArray[PathSeg],
  )
  DashedPath(
    stroke_w~ : Double,
    color~ : Rgba8,
    dash_offset~ : Double,
    dashes~ : ReadOnlyArray[Double],
    segs~ : ReadOnlyArray[PathSeg],
  )
  RectangleDashedPath(
    rect~ : Rect,
    stroke_w~ : Double,
    color~ : Rgba8,
    dash_offset~ : Double,
    dashes~ : ReadOnlyArray[Double],
  )
  TextRule(
    x0~ : Double,
    y0~ : Double,
    x1~ : Double,
    y1~ : Double,
    thickness~ : Double,
    color~ : Rgba8,
    integer_snap~ : Bool,
  )
  ImageRow(
    x~ : Double,
    y~ : Double,
    item_w~ : Double,
    item_h~ : Double,
    gap~ : Double,
    images~ : ReadOnlyArray[(UInt64, UInt64)],
  )
  ImageFrame(
    x~ : Double,
    y~ : Double,
    w~ : Double,
    h~ : Double,
    border_w~ : Double,
    border_color~ : Rgba8,
    img_id~ : UInt64,
    img_ver~ : UInt64,
    sample_mode~ : SampleMode,
  )
  BitmapGlyph(
    rect~ : Rect,
    img_id~ : UInt64,
    img_ver~ : UInt64,
    color~ : Rgba8,
    integer_snap~ : Bool,
  )
}

///|
/// Returns the frozen WOSC v2 opcode byte for `self`.
pub fn DrawOp::opcode(self : DrawOp) -> Byte {
  match self {
    FillRect(..) => b'\x00'
    GradientRect(..) => b'\x01'
    RadialGradientRect(..) => b'\x02'
    PatternRect(..) => b'\x03'
    StrokeRect(..) => b'\x04'
    Glyphs(..) => b'\x05'
    Image(..) => b'\x06'
    Path(..) => b'\x07'
    Transform(..) => b'\x08'
    ClipRect(..) => b'\x09'
    Style(..) => b'\x0A'
    PixelCenters(..) => b'\x0B'
    IntegerScreenGlyphs(..) => b'\x0C'
    Restore => b'\x0D'
    ClipPath(..) => b'\x0F'
    Layer(..) => b'\x10'
    Mask(..) => b'\x11'
    Tile(..) => b'\x12'
    ChartTile(..) => b'\x13'
    OutlinedPath(..) => b'\x14'
    DashedPath(..) => b'\x15'
    RectangleDashedPath(..) => b'\x16'
    TextRule(..) => b'\x17'
    ImageRow(..) => b'\x18'
    ImageFrame(..) => b'\x19'
    BitmapGlyph(..) => b'\x1A'
  }
}

///|
fn segs_all_finite(segs : ReadOnlyArray[PathSeg]) -> Bool {
  segs.all(seg => seg.is_finite())
}

///|
fn stops_all_finite(stops : ReadOnlyArray[GradientStop]) -> Bool {
  stops.all(stop => stop.is_finite())
}

///|
fn mask_prim_is_finite(prim : MaskPrim) -> Bool {
  match prim {
    Rect(x, y, w, h, _) =>
      is_finite_double(x) &&
      is_finite_double(y) &&
      is_finite_double(w) &&
      is_finite_double(h)
    Radial(cx0, cy0, r0, cx1, cy1, r1, stops) =>
      is_finite_double(cx0) &&
      is_finite_double(cy0) &&
      is_finite_double(r0) &&
      is_finite_double(cx1) &&
      is_finite_double(cy1) &&
      is_finite_double(r1) &&
      stops_all_finite(stops)
    Path(_, _, segs) => segs_all_finite(segs)
  }
}

///|
/// Returns true iff every numeric field inside `self` is finite.
pub fn DrawOp::is_finite(self : DrawOp) -> Bool {
  match self {
    FillRect(rect~, ..) => rect.is_finite()
    GradientRect(rect~, x0~, y0~, x1~, y1~, stops~, ..) =>
      rect.is_finite() &&
      is_finite_double(x0) &&
      is_finite_double(y0) &&
      is_finite_double(x1) &&
      is_finite_double(y1) &&
      stops_all_finite(stops)
    RadialGradientRect(rect~, cx0~, cy0~, r0~, cx1~, cy1~, r1~, stops~) =>
      rect.is_finite() &&
      is_finite_double(cx0) &&
      is_finite_double(cy0) &&
      is_finite_double(r0) &&
      is_finite_double(cx1) &&
      is_finite_double(cy1) &&
      is_finite_double(r1) &&
      stops_all_finite(stops)
    PatternRect(rect~, tile_w~, tile_h~, ..) =>
      rect.is_finite() && is_finite_double(tile_w) && is_finite_double(tile_h)
    StrokeRect(rect~, stroke_w~, ..) =>
      rect.is_finite() && is_finite_double(stroke_w)
    Glyphs(font_size~, glyphs~, ..) =>
      is_finite_double(font_size) &&
      glyphs.all(g => is_finite_double(g.x) && is_finite_double(g.y))
    Image(rect~, ..) => rect.is_finite()
    Path(stroke_w~, segs~, ..) =>
      is_finite_double(stroke_w) && segs_all_finite(segs)
    Transform(matrix~) => matrix.is_finite()
    ClipRect(rect~) => rect.is_finite()
    Style(fill_alpha~, stroke_alpha~, ..) =>
      is_finite_f32_double(fill_alpha) && is_finite_f32_double(stroke_alpha)
    PixelCenters(..) | IntegerScreenGlyphs(..) | Restore => true
    ClipPath(segs~, ..) => segs_all_finite(segs)
    Layer(opacity~, clip_bounds~, ..) =>
      is_finite_f32_double(opacity) && clip_bounds.is_finite()
    Mask(mask_bounds~, prims~, ..) =>
      mask_bounds.is_finite() && prims.all(mask_prim_is_finite)
    Tile(rect~, ..) => rect.is_finite()
    ChartTile(rect~, bars~, ..) =>
      rect.is_finite() &&
      bars.all(b => {
        is_finite_double(b.x) &&
        is_finite_double(b.y) &&
        is_finite_double(b.w) &&
        is_finite_double(b.h)
      })
    OutlinedPath(stroke_w~, segs~, ..) =>
      is_finite_double(stroke_w) && segs_all_finite(segs)
    DashedPath(stroke_w~, dash_offset~, dashes~, segs~, ..) =>
      is_finite_double(stroke_w) &&
      is_finite_double(dash_offset) &&
      dashes.all(is_finite_double) &&
      segs_all_finite(segs)
    RectangleDashedPath(rect~, stroke_w~, dash_offset~, dashes~, ..) =>
      rect.is_finite() &&
      is_finite_double(stroke_w) &&
      is_finite_double(dash_offset) &&
      dashes.all(is_finite_double)
    TextRule(x0~, y0~, x1~, y1~, thickness~, ..) =>
      is_finite_double(x0) &&
      is_finite_double(y0) &&
      is_finite_double(x1) &&
      is_finite_double(y1) &&
      is_finite_double(thickness)
    ImageRow(x~, y~, item_w~, item_h~, gap~, ..) =>
      is_finite_double(x) &&
      is_finite_double(y) &&
      is_finite_double(item_w) &&
      is_finite_double(item_h) &&
      is_finite_double(gap)
    ImageFrame(x~, y~, w~, h~, border_w~, ..) =>
      is_finite_double(x) &&
      is_finite_double(y) &&
      is_finite_double(w) &&
      is_finite_double(h) &&
      is_finite_double(border_w)
    BitmapGlyph(rect~, ..) => rect.is_finite()
  }
}

///|
/// Retained draw node referencing table entries and versioned resources.
#derive(Eq, Debug)
pub(all) struct DrawNode {
  id : UInt64
  region_id : UInt64
  spatial_id : UInt32
  clip_id : UInt32
  style_id : UInt32
  z_order : Int32
  bounds : Rect
  resource_refs : ReadOnlyArray[ResourceRef]
  op : DrawOp
}
