///|
pub(all) struct DrawGlyph {
  outline : String
  upem : Int32
  // Native vector outlines can lack an SFNT font's global bounds.
  fontBounds : (Int32, Int32, Int32, Int32)?
  strokeWidth : Double
  x : Double
  y : Double
  scaleX : Double
  scaleY : Double
}

///|
fn draw_glyph_runs(glyphs : Array[DrawGlyph]) -> Array[Json] {
  let runs = []
  let mut start = 0
  while start < glyphs.length() {
    let first = glyphs[start]
    let positions = [(first.outline, first.x, first.y)]
    let mut end = start + 1
    while end < glyphs.length() {
      let glyph = glyphs[end]
      if glyph.upem != first.upem ||
        glyph.fontBounds != first.fontBounds ||
        glyph.strokeWidth != first.strokeWidth ||
        glyph.scaleX != first.scaleX ||
        glyph.scaleY != first.scaleY {
        break
      }
      positions.push((glyph.outline, glyph.x, glyph.y))
      end += 1
    }
    let bounds = match first.fontBounds {
      Some(bounds) => ToJson::to_json(bounds)
      None => Json::null()
    }
    runs.push(
      ToJson::to_json(
        (
          first.upem,
          bounds,
          first.strokeWidth,
          first.scaleX,
          first.scaleY,
          positions,
        ),
      ),
    )
    start = end
  }
  runs
}

///|
#derive(Eq)
pub(all) enum DrawBlend {
  Normal
  Multiply
  Difference
  Overlay
  Darken
  SoftLight
  Color
}

///|
pub const DrawingLayerCount : Int32 = 8

///|
pub extend DrawBlend with Eq::{equal, not_equal}

///|
pub impl ToJson for DrawBlend with fn to_json(self) {
  Json(
    match self {
      Normal => "normal"
      Multiply => "multiply"
      Difference => "difference"
      Overlay => "overlay"
      Darken => "darken"
      SoftLight => "soft-light"
      Color => "color"
    },
  )
}

///|
pub extend DrawBlend with ToJson::{to_json}

///|
#derive(Eq, ToJson)
pub(all) struct DrawStyle {
  fillAlpha : Double
  strokeAlpha : Double
  evenOdd : Bool
  cap : Int32
  join : Int32
  miter : Double
  dash : Array[Double]
  dashOffset : Double
  blend : DrawBlend
}

///|
pub extend DrawStyle with ToJson::{to_json}

///|
pub extend DrawStyle with Eq::{equal, not_equal}

///|
pub fn DrawStyle::default() -> DrawStyle {
  {
    fillAlpha: 1,
    strokeAlpha: 1,
    evenOdd: false,
    cap: 0,
    join: 0,
    miter: 10,
    dash: [],
    dashOffset: 0,
    blend: Normal,
  }
}

///|
#derive(ToJson)
pub(all) struct AxialClip {
  transforms : Array[Matrix]
  startX : Double
  endX : Double
  y : Double
  startBounded : Bool
  endBounded : Bool
}

///|
pub extend AxialClip with ToJson::{to_json}

///|
#derive(ToJson)
pub(all) struct GradientClip {
  axial : AxialClip?
}

///|
pub extend GradientClip with ToJson::{to_json}

///|
pub const TileReplayWork : Int32 = 1048576

///|
pub(all) enum DrawCommand {
  FillRect(Fill, screen_fractional~ : Bool)
  GradientRect(Border, Array[GradientStop])
  RadialGradientRect(Border, Array[GradientStop], circles~ : Array[Double]?)
  PatternRect(Border, Double, Bytes, String, String, screen_device~ : Bool)
  StrokeRect(Border, String, Double, screen_fractional~ : Bool)
  Glyphs(Double, Double, String, Array[DrawGlyph])
  Image(PlacedImage, crop~ : (Border, Border)?, preserve_pixels~ : Bool)
  BitmapGlyph(PlacedImage, ppem_x~ : Int32, ppem_y~ : Int32, opacity~ : Double)
  Path(Array[PathSegment], String, String, Double)
  OutlinedPath(Array[PathSegment], String, String, Double, Array[PathSegment])
  FilledOutline(Array[PathSegment], String, String, Double, Array[PathSegment])
  DashedPath(
    Array[PathSegment],
    String,
    String,
    Double,
    Array[Array[(Double, Double)]],
  )
  RectangleDashedPath(
    Array[PathSegment],
    String,
    String,
    Double,
    Array[(Int32, Double, Double, Double, Bool)],
  )
  TextRule(Array[PathSegment], String, Double)
  Transform(Matrix)
  ClipRect(Border)
  ImageFrame(Border)
  GradientClipRect(Border, GradientClip)
  Style(DrawStyle)
  PixelCenters
  IntegerScreenGlyphs
  ClipPath(Array[PathSegment], Bool)
  GradientClipPath(Array[PathSegment], Bool, GradientClip)
  Restore
  Layer(Double, Array[DrawCommand])
  Mask(
    Array[DrawCommand],
    Array[DrawCommand],
    luminosity~ : Bool,
    backdrop~ : String,
    transfer~ : String,
  )
  Tile(Double, Double, Int32, Int32, Matrix, Double, Double, Array[DrawCommand])
  CachedDrawing(String, Array[DrawCommand])
}

///|
pub impl ToJson for DrawCommand with fn to_json(self) {
  match self {
    FillRect(rect, screen_fractional~) =>
      if screen_fractional {
        { "op": "fillRect", "rect": rect, "screenFractional": true }
      } else {
        { "op": "fillRect", "rect": rect }
      }
    GradientRect(rect, stops) =>
      {
        "op": "gradientRect",
        "rect": rect,
        "stops": drawing_gradient_stops(stops),
      }
    RadialGradientRect(rect, stops, circles~) => {
      let x = rect.x + rect.width / 2
      let y = rect.y + rect.height / 2
      {
        "op": "radialGradientRect",
        "rect": rect,
        "stops": drawing_gradient_stops(stops),
        "circles": circles.unwrap_or([
          x,
          y,
          RADIAL_GRADIENT_INNER_RADIUS,
          x,
          y,
          rect.width.max(rect.height) / 2,
        ]),
      }
    }
    PatternRect(rect, period, mask, zero, one, screen_device~) =>
      {
        "op": "patternRect",
        "rect": rect,
        "period": period,
        "mask": mask.iter().map(byte => byte.to_int()).collect(),
        "zero": zero,
        "one": one,
        "screenDevice": screen_device,
      }
    StrokeRect(rect, color, width, screen_fractional~) => {
      let command = {
        "op": Json("strokeRect"),
        "rect": rect.to_json(),
        "color": Json(color),
        "lineWidth": Json(width),
      }
      if screen_fractional {
        command["screenFractional"] = Json(true)
      }
      Json::object(command)
    }
    Glyphs(x, y, color, glyphs) =>
      {
        "op": "glyphs",
        "x": x,
        "y": y,
        "color": color,
        "runs": draw_glyph_runs(glyphs),
      }
    Image(image, crop~, preserve_pixels~) => {
      let command = { "op": Json("image"), "image": image.to_json() }
      if preserve_pixels && image.interpolate is None {
        command["preservePixels"] = Json(true)
      }
      if crop is Some((clip, visible)) {
        command["crop"] = { "clip": clip, "visible": visible }
      }
      Json::object(command)
    }
    BitmapGlyph(image, ppem_x~, ppem_y~, opacity~) =>
      {
        "op": "bitmapGlyph",
        "image": image,
        "ppemX": ppem_x,
        "ppemY": ppem_y,
        "opacity": opacity,
      }
    Path(path, fill, stroke, width) =>
      path_command_json(path, fill, stroke, width)
    OutlinedPath(path, fill, stroke, width, outline) =>
      path_command_json(path, fill, stroke, width, outline=Some(outline))
    FilledOutline(_, fill, _, _, outline) =>
      path_command_json(outline, fill, "", 0)
    DashedPath(path, fill, stroke, width, pieces) =>
      path_command_json(path, fill, stroke, width, dashes=Some(pieces))
    RectangleDashedPath(path, fill, stroke, width, spans) =>
      path_command_json(path, fill, stroke, width, rectangle_dashes=Some(spans))
    TextRule(path, color, width) =>
      path_command_json(path, "", color, width, text_rule=true)
    Transform(matrix) => { "op": "transform", "matrix": matrix }
    ClipRect(rect) => { "op": "clipRect", "rect": rect }
    ImageFrame(rect) => { "op": "clipRect", "rect": rect, "imageFrame": true }
    GradientClipRect(rect, shading) =>
      { "op": "clipRect", "rect": rect, "shading": shading }
    Style(style) => { "op": "style", "style": style }
    PixelCenters => { "op": "pixelCenters" }
    IntegerScreenGlyphs => { "op": "integerScreenGlyphs" }
    ClipPath(path, even_odd) => clip_path_json(path, even_odd, None)
    GradientClipPath(path, even_odd, shading) =>
      clip_path_json(path, even_odd, Some(shading))
    Restore => { "op": "restore" }
    Layer(opacity, commands) =>
      { "op": "layer", "opacity": opacity, "commands": commands }
    Mask(mask, commands, luminosity~, backdrop~, transfer~) => {
      let json : Json = { "op": "mask", "mask": mask, "commands": commands }
      if json is Object(fields) {
        if luminosity {
          fields["luminosity"] = true
          fields["backdrop"] = ToJson::to_json(backdrop)
        }
        if !transfer.is_empty() {
          fields["transfer"] = ToJson::to_json(transfer)
        }
      }
      json
    }
    Tile(width, height, columns, rows, matrix, x, y, commands) => {
      let tile : Json = {
        "op": "tile",
        "width": width,
        "height": height,
        "columns": columns,
        "rows": rows,
        "matrix": matrix,
        "resolution": { "x": x, "y": y },
        "commands": commands,
      }
      if tile is Object(fields) &&
        columns.to_int64() * rows.to_int64() * commands.length().to_int64() <=
        TileReplayWork.to_int64() {
        fields["replay"] = true
      }
      tile
    }
    CachedDrawing(key, commands) =>
      { "op": "chartTile", "key": key, "commands": commands }
  }
}

///|
pub extend DrawCommand with ToJson::{to_json}

///|
fn path_command_json(
  path : Array[PathSegment],
  fill : String,
  stroke : String,
  width : Double,
  text_rule~ : Bool = false,
  outline~ : Array[PathSegment]? = None,
  dashes~ : Array[Array[(Double, Double)]]? = None,
  rectangle_dashes~ : Array[(Int32, Double, Double, Double, Bool)]? = None,
) -> Json {
  let fields = {
    "op": Json("path"),
    "path": ToJson::to_json(path),
    "fill": Json(fill),
    "stroke": Json(stroke),
    "lineWidth": Json(width),
  }
  if text_rule {
    fields["textRule"] = Json(true)
  }
  if outline is Some(outline) {
    fields["strokeOutline"] = Json(outline)
    if !fill.is_empty() && linear_bounds(path) is Some(bounds) {
      fields["strokeBounds"] = Json(bounds)
    }
  }
  if dashes is Some(pieces) {
    fields["strokeDashes"] = Json(pieces)
    fields["strokeDashesAxisAligned"] = Json(
      pieces.all(points => {
        for i in 1..<points.length() {
          let (ax, ay) = points[i - 1]
          let (bx, by) = points[i]
          if ax != bx && ay != by {
            break false
          }
        } nobreak {
          true
        }
      }),
    )
  }
  if rectangle_dashes is Some(spans) {
    fields["rectangleDashes"] = Json(spans)
  }
  if !stroke.is_empty() {
    let (geometry, non_rectangular) = stroke_geometry(path)
    if geometry is Some(geometry) {
      fields["strokeGeometry"] = Json(geometry)
    }
    if non_rectangular {
      fields["strokeNonRectangular"] = Json(true)
    }
  }
  Json::object(fields)
}

///|
fn clip_path_json(
  path : Array[PathSegment],
  even_odd : Bool,
  shading : GradientClip?,
) -> Json {
  let fields = { "op": Json("clipPath"), "evenOdd": Json(even_odd) }
  if clip_rectangle(path[:]) is Some(rectangle) {
    fields["rectangle"] = Json(rectangle)
  } else {
    fields["path"] = ToJson::to_json(path)
  }
  if shading is Some(shading) {
    fields["shading"] = Json(shading)
  }
  Json::object(fields)
}

///|
pub(all) enum StrokeRaster {
  IntegerStroke
  FractionalStroke
  CoverageStroke
}

///|
pub(all) enum GlyphRaster {
  IntegerGlyphs
  FractionalGlyphs
  CoverageGlyphs
}

///|
pub(all) struct DrawingRegion {
  width : Double
  height : Double
  strokeRaster : StrokeRaster
  glyphRaster : GlyphRaster
  commands : Array[DrawCommand]
  nodes : Array[SceneSpan]
}

///|
pub(all) struct SceneSpan {
  nodeId : String
  start : Int32
  end : Int32
}

///|
/// Keep the region header shared by standard and compact drawing encoders.
pub fn DrawingRegion::encode(self : DrawingRegion, commands : Json) -> Json {
  let fields = {
    "width": Json(self.width),
    "height": Json(self.height),
    "commands": commands,
  }
  if self.commands.get(0) is Some(ClipRect(rect) | GradientClipRect(rect, _)) &&
    rect.x == 0 &&
    rect.y == 0 &&
    rect.width == self.width &&
    rect.height == self.height {
    fields["backingClip"] = Json(true)
    if self.strokeRaster is CoverageStroke {
      fields["deviceClips"] = Json(true)
    }
  }
  match self.strokeRaster {
    IntegerStroke => ()
    FractionalStroke => fields["strokeRaster"] = Json("fractional")
    CoverageStroke => {
      fields["imageSampling"] = Json("coverage")
      fields["strokeRaster"] = Json("coverage")
    }
  }
  match self.glyphRaster {
    IntegerGlyphs => ()
    FractionalGlyphs => fields["glyphRaster"] = Json("fractional")
    CoverageGlyphs => fields["glyphRaster"] = Json("coverage")
  }
  Json::object(fields)
}

///|
pub impl ToJson for DrawingRegion with fn to_json(self) {
  self.encode(Json(self.commands))
}

///|
pub extend DrawingRegion with ToJson::{to_json}

///|
// Reading order and text bounds are independent of the drawing commands.
#derive(ToJson)
pub(all) struct SemanticLine {
  paragraph : Int32
  container : Int32
  baseLevel : Int32
  text : String
  marker : String?
  start : Int32
  end : Int32
  x : Double
  areaX : Double
  areaWidth : Double
  y : Double
  width : Double
  height : Double
  readOnlyReason : String
}

///|
#derive(ToJson)
pub(all) struct SemanticPage {
  lines : Array[SemanticLine]
}

///|
pub extend SemanticLine with ToJson::{to_json}

///|
pub extend SemanticPage with ToJson::{to_json}

///|
/// Produce platform-independent commands in point coordinates, in paint order.
pub fn Layout::drawing(
  self : Layout,
  images : Images,
) -> Array[DrawingRegion] raise @failure.Failure {
  self.positioned().drawing(images)
}

///|
pub fn Layout::semantics(self : Layout) -> Array[SemanticPage] {
  self.collect_semantics(_ => None, page => page)
}

///|
fn[A] Layout::collect_semantics(
  self : Layout,
  retain : (Int32) -> A?,
  encode : (SemanticPage) -> A,
  plain~ : Bool = false,
) -> Array[A] {
  let detached : Map[Int32, Array[PlacedDrawingFrame]] = Map([])
  if !plain {
    for page in self.pages {
      for line in page.lines {
        if line.caretOnly && !line.drawings.is_empty() {
          let drawings = detached.get_or_init(line.paragraph, () => [])
          drawings.append(line.drawings)
        }
      }
    }
  }
  self.pages.mapi((index, page) => {
    if retain(index) is Some(previous) {
      return previous
    }
    let lines : Array[SemanticLine] = []
    let source_lines = self.running[index].lines.filter(line => {
        line.container == -1
      }) +
      page.lines +
      self.running[index].lines.filter(line => line.container == -3) +
      self.running[index].lines.filter(line => line.container == -2)
    let text_drawings = text_box_reading_order(
      source_lines.map(line => line.drawings).flatten(),
    )
    let mut drawing_index = 0
    for line in source_lines {
      if !line.caretOnly {
        // Wrapping detaches drawings for painting; keep their text at the source marker.
        let drawings = detached
          .get(line.paragraph)
          .unwrap_or([])
          .filter(image => image.start >= line.start && image.start < line.end)
        lines.push({ ..line, drawings: line.drawings + drawings, }.semantic())
      }
      for _ in line.drawings {
        let image = text_drawings[drawing_index]
        drawing_index += 1
        if image.content is TextBox(_, text) {
          for nested in text.lines {
            let semantic = nested.semantic()
            lines.push({
              ..semantic,
              paragraph: if [-1, -2].contains(line.container) {
                line.paragraph
              } else {
                semantic.paragraph
              },
              container: if [-1, -2].contains(line.container) {
                line.container
              } else {
                semantic.container
              },
              readOnlyReason: if [-1, -2].contains(line.container) {
                line.readOnlyReason
              } else {
                semantic.readOnlyReason
              },
              x: semantic.x + image.x,
              areaX: semantic.areaX + image.x,
              y: semantic.y + image.y,
            })
          }
        }
      }
    }
    encode({ lines, })
  })
}

///|
/// Reuse serialized semantic pages with equal geometry and displayed source text.
pub fn Layout::semantic_json(
  self : Layout,
  previous : (Array[PageFrame], Array[PageFrame], Array[Json])?,
) -> Array[Json] {
  // Detached drawings can contribute reading-order text to a different page.
  let plain = Layout::has_plain_semantics(self.pages) &&
    Layout::has_plain_semantics(self.running) &&
    previous
    .map(entry => {
      Layout::has_plain_semantics(entry.0) &&
      Layout::has_plain_semantics(entry.1)
    })
    .unwrap_or(false)
  self.collect_semantics(
    index => {
      guard plain &&
        previous is Some((pages, running, values)) &&
        pages.get(index) is Some(page) &&
        running.get(index) is Some(margin) &&
        Layout::same_semantic_lines(page.lines, self.pages[index].lines) &&
        Layout::same_semantic_lines(margin.lines, self.running[index].lines) else {
        return None
      }
      values.get(index)
    },
    page => Json(page),
    plain~,
  )
}

///|
fn Layout::has_plain_semantics(pages : Array[PageFrame]) -> Bool {
  pages.all(page => page.lines.all(line => line.drawings.is_empty()))
}

///|
fn Layout::same_semantic_lines(
  before : Array[Line],
  after : Array[Line],
) -> Bool {
  if physical_equal(before, after) {
    return true
  }
  guard before.length() == after.length() else { return false }
  for i, old in before {
    let line = after[i]
    if !(physical_equal(old, line) ||
      (
        old.drawings.is_empty() &&
        old.caretOnly == line.caretOnly &&
        old.paragraph == line.paragraph &&
        old.container == line.container &&
        old.baseLevel == line.baseLevel &&
        old.markerText == line.markerText &&
        old.start == line.start &&
        old.end == line.end &&
        old.x == line.x &&
        old.areaX == line.areaX &&
        old.areaWidth == line.areaWidth &&
        old.y == line.y &&
        old.width == line.width &&
        old.height == line.height &&
        old.readOnlyReason == line.readOnlyReason &&
        old.same_semantic_text(line)
      )) {
      return false
    }
  }
  true
}

///|
fn Line::same_semantic_text(before : Line, after : Line) -> Bool {
  guard before.text == after.text && before.runs.length() == after.runs.length() else {
    return false
  }
  for i, run in before.runs {
    let next = after.runs[i]
    if run.text != next.text ||
      run.start != next.start ||
      (run.sources is [only] && only.end - only.start == 1) !=
      (next.sources is [only] && only.end - only.start == 1) {
      return false
    }
  }
  true
}

///|
fn Line::semantic(line : Line) -> SemanticLine {
  let semantic : SemanticLine = {
    paragraph: line.paragraph,
    container: line.container,
    baseLevel: line.baseLevel,
    text: line.display_text(),
    marker: if line.markerText.is_empty() {
      None
    } else {
      Some(line.markerText)
    },
    start: line.start,
    end: line.end,
    x: line.x,
    areaX: line.areaX,
    areaWidth: line.areaWidth,
    y: line.y,
    width: line.width,
    height: line.height,
    readOnlyReason: line.readOnlyReason,
  }
  guard line.vertical is Some(matrix) else { return semantic }
  let rect = matrix.rectangle({
    x: line.x,
    y: line.y,
    width: line.width,
    height: line.height,
  })
  {
    ..semantic,
    x: rect.x,
    areaX: rect.x,
    areaWidth: rect.width,
    y: rect.y,
    width: rect.width,
    height: rect.height,
  }
}

///|
pub fn Layout::drawing_images(
  self : Layout,
  images : Images,
) -> Array[String] raise @failure.Failure {
  let keys : Map[String, Unit] = Map([])
  for page in self.pages {
    for line in page.lines {
      for image in line.drawings {
        if image.content is Picture(key, _) {
          keys[images.get(key).identity] = ()
        }
      }
    }
  }
  keys.keys().collect()
}
