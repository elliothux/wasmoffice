///|
priv struct GraphicsState {
  matrix : @layout.Matrix
  fill : String
  stroke : String
  width : Double
  style : @layout.DrawStyle
  text : @pdflite.PdfContentTextState
  font : SourceFont?
  clips : Int32
  fillSpace : InputColorSpace
  strokeSpace : InputColorSpace
  softMask : SoftMask?
  fillPattern : TilingPattern?
}

///|
priv struct SoftMask {
  group : @syntax.PdfObject
  resources : @syntax.PdfObject
  state : GraphicsState
  luminosity : Bool
  backdrop : String
  transfer : String
}

///|
priv struct MarkedText {
  visible : Bool
  glyph : Int32
  replacement : String?
  span : Int32
  chunk : Int32
  offset : Int32
}

///|
priv struct ContentContext {
  extraction : PdfExtractionData?
  searchOnly : Bool
  sources : Array[PdfSourceObject]
  mut collectSource : Bool
  session : PdfSession
  page : SourcePage
  probe : @layout.TextProbe
  supplied : @layout.TextProbe
  profile : Map[String, String]
  images : @layout.Images
  commands : Array[@layout.DrawCommand]
  diagnostics : Array[String]
  spans : Array[TextSpan]
  chunks : Array[String]
  mut units : Int32
  mut textComplete : Bool
  mut displayComplete : Bool
  fonts : Map[String, SourceFont]
  nativeOutlines : Map[String, @layout.Outline]
  strokeGlyphs : Map[(Int32, UInt32), Array[@layout.PathSegment]]
  nativeOutlineBytes : Ref[Int32]
  preparedStrokePoints : Ref[Int32]
  colors : Map[Int32, InputColorSpace]
  mut optional : Map[Int32, Bool]?
  imageKeys : Array[String]
  jpeg : Map[String, JpegImage]
  flateImages : Map[String, FlateImage]
  deferredImages : Map[String, DeferredPdfImage]
  forms : Map[String, Bool]
  marked : Array[MarkedText]
  mut nesting : Int32
  max_image_bytes : Int64?
  mut decoded_image_bytes : Int64
  defer_flate_decode : Bool
}

///|
fn checked_image_sum(a : Int64, b : Int64) -> Int64 raise @failure.Failure {
  if a < 0L || b < 0L || a > 9223372036854775807L - b {
    @failure.reject("limit-exceeded", "Decoded PDF image size overflow")
  }
  a + b
}

///|
fn ContentContext::check_image_bytes(
  self : ContentContext,
  bytes : Int64,
) -> Unit raise @failure.Failure {
  if bytes < 0L {
    @failure.reject("limit-exceeded", "Decoded PDF image size overflow")
  }
  if self.max_image_bytes is Some(max_bytes) &&
    (max_bytes < 0L || bytes > max_bytes - self.decoded_image_bytes) {
    @failure.reject(
      "limit-exceeded", "Decoded PDF image exceeds maxImageBytes budget",
    )
  }
}

///|
fn ContentContext::reserve_image_bytes(
  self : ContentContext,
  rgba_bytes : Int64,
) -> Unit raise @failure.Failure {
  self.check_image_bytes(rgba_bytes)
  self.decoded_image_bytes += rgba_bytes
}

///|
fn matrix(value : @geometry.TransformMatrix) -> @layout.Matrix {
  { a: value.a, b: value.b, c: value.c, d: value.d, e: value.e, f: value.f, }
}

///|
fn geometry_matrix(value : @layout.Matrix) -> @geometry.TransformMatrix {
  { a: value.a, b: value.b, c: value.c, d: value.d, e: value.e, f: value.f, }
}

///|
fn ContentContext::scope(
  self : ContentContext,
  command : @layout.DrawCommand,
) -> Unit raise @failure.Failure {
  if command is Transform(matrix) {
    ignore(matrix.inverse())
  }
  if command is ClipPath(path, _) {
    ignore(path_in(path, @layout.Matrix::identity()))
  }
  guard self.nesting < 32 else {
    @failure.reject("limit-exceeded", "PDF drawing stack exceeds budget")
  }
  self.extraction_scope(command)
  self.commands.push(command)
  self.nesting += 1
}

///|
fn ContentContext::restore(self : ContentContext) -> Unit {
  self.extraction_restore()
  self.commands.push(@layout.Restore)
  self.nesting -= 1
}

///|
fn ContentContext::append(
  self : ContentContext,
  text : String,
) -> Unit raise @failure.Failure {
  guard text.length() <= 262144 - self.units else {
    @failure.reject("limit-exceeded", "PDF page text exceeds budget")
  }
  self.chunks.push(text)
  self.units += text.length()
}

///|
fn path_in(
  path : Array[@layout.PathSegment],
  transform : @layout.Matrix,
) -> Array[@layout.PathSegment] raise @failure.Failure {
  path.map(segment => {
    match segment {
      Move(x, y) => {
        let (x, y) = checked_point(transform, x, y)
        @layout.Move(x, y)
      }
      Line(x, y) => {
        let (x, y) = checked_point(transform, x, y)
        @layout.Line(x, y)
      }
      Cubic(x1, y1, x2, y2, x, y) => {
        let (x1, y1) = checked_point(transform, x1, y1)
        let (x2, y2) = checked_point(transform, x2, y2)
        let (x, y) = checked_point(transform, x, y)
        @layout.Cubic(x1, y1, x2, y2, x, y)
      }
      Close => @layout.Close
    }
  })
}

///|
fn checked_point(
  matrix : @layout.Matrix,
  x : Double,
  y : Double,
) -> (Double, Double) raise @failure.Failure {
  let point = matrix.point(x, y)
  guard [x, y, point.0, point.1].all(value => {
    !value.is_nan() && !value.is_inf() && value.abs() <= 1000000000
  }) else {
    @failure.reject("limit-exceeded", "PDF path coordinates exceed budget")
  }
  point
}

///|
fn rgb(values : Array[Double]) -> String raise @failure.Failure {
  let values = if values.length() == 1 {
    [values[0], values[0], values[0]]
  } else {
    values
  }
  guard values.length() == 3 else {
    @failure.reject("unsupported-pdf", "Unsupported PDF color space")
  }
  let out = StringBuilder()
  for value in values {
    guard !value.is_nan() && !value.is_inf() else {
      @failure.reject("invalid-pdf", "Invalid PDF color")
    }
    out.write_string(
      (value.max(0).min(1) * 255)
      .round()
      .to_int()
      .to_string(radix=16)
      .pad_start(2, '0'),
    )
  }
  out.to_string()
}

///|
fn ext_state(
  context : ContentContext,
  resources : @syntax.PdfObject,
  name : @pdfcore.PdfName,
  state : GraphicsState,
) -> GraphicsState raise {
  let document = context.session.document
  let object = get(
    document,
    get(document, resources, "ExtGState"),
    @utf8.decode_lossy(name.bytes())[1:].to_owned(),
  )
  guard object is PdfDictionary(entries) else {
    @failure.reject("invalid-pdf", "Missing ExtGState resource")
  }
  let mut style = state.style
  let mut width = state.width
  for (key, value) in entries {
    let value = resolve(document, value)
    match @utf8.decode_lossy(key.bytes()) {
      "/Type" => ()
      "/ca" | "/CA" as key => {
        let alpha = number(value)
        guard alpha >= 0 && alpha <= 1 else {
          @failure.reject("invalid-pdf", "Invalid PDF transparency")
        }
        style = if key == "/ca" {
          { ..style, fillAlpha: alpha, }
        } else {
          { ..style, strokeAlpha: alpha, }
        }
      }
      "/BM" => {
        let value = match value {
          PdfArray([single]) => single
          _ => value
        }
        guard value is PdfNameObject(name) else {
          @failure.reject("unsupported-pdf", "Unsupported PDF blend mode")
        }
        let blend : @layout.DrawBlend = match @utf8.decode_lossy(name.bytes()) {
          "/Normal" | "/Compatible" => Normal
          "/Multiply" => Multiply
          "/Difference" => Difference
          "/Overlay" => Overlay
          "/Darken" => Darken
          "/SoftLight" => SoftLight
          "/Color" => Color
          _ => @failure.reject("unsupported-pdf", "Unsupported PDF blend mode")
        }
        style = { ..style, blend, }
      }
      "/LW" => width = number(value)
      "/LC" => style = { ..style, cap: integer(value), }
      "/LJ" => style = { ..style, join: integer(value), }
      "/ML" => style = { ..style, miter: number(value), }
      "/D" => {
        guard value is PdfArray([PdfArray(items), offset]) else {
          @failure.reject("invalid-pdf", "Invalid PDF dash array")
        }
        style = {
          ..style,
          dash: items.map(number),
          dashOffset: number(offset),
        }
      }
      "/SMask" if is_name(value, "None") || value is PdfDictionary(_) => ()
      "/AIS" | "/OP" | "/op" if value == @syntax.PdfBoolean(false) => ()
      "/SA" if value is PdfBoolean(_) => ()
      "/OPM" if value == @syntax.PdfInteger(0) || value == @syntax.PdfInteger(1) =>
        ()
      "/BG2" | "/UCR2" | "/TR2" | "/HT" if is_name(value, "Default") => ()
      // Smoothness is a rasterizer quality hint; vector commands retain their geometry.
      "/SM" if number(value) >= 0 && number(value) <= 1 => ()
      "/TK" if value == @syntax.PdfBoolean(true) => ()
      "/AAPL:AA" if value is PdfBoolean(_) => ()
      _ =>
        @failure.reject(
          "unsupported-pdf", "Unsupported PDF graphics state property",
        )
    }
  }
  let result = { ..state, style, width, }
  let mask = get(document, object, "SMask")
  if mask == @syntax.PdfNull {
    result
  } else {
    { ..result, softMask: read_soft_mask(context, mask, resources, result), }
  }
}

///|
fn check_style(
  style : @layout.DrawStyle,
  width : Double,
  matrix? : @layout.Matrix,
) -> Unit raise @failure.Failure {
  let scale = if width != 0 && matrix is Some(matrix) {
    // Largest singular value bounds the transformed pen in every direction.
    let x = matrix.a * matrix.a + matrix.b * matrix.b
    let y = matrix.c * matrix.c + matrix.d * matrix.d
    let cross = matrix.a * matrix.c + matrix.b * matrix.d
    ((x + y + ((x - y) * (x - y) + 4 * cross * cross).sqrt()) / 2).sqrt()
  } else {
    1.0
  }
  guard !style.dashOffset.is_nan() &&
    !style.dashOffset.is_inf() &&
    style.dashOffset.abs() <= 1000000000 &&
    width >= 0 &&
    width <= 1000000000 &&
    width * scale <= 14400 &&
    [0, 1, 2].contains(style.cap) &&
    [0, 1, 2].contains(style.join) &&
    style.miter >= 1 &&
    style.miter <= 1000000 &&
    style.dash.length() <= 256 &&
    style.dash.all(value => {
      value >= 0 && value <= 1000000000 && !value.is_nan() && !value.is_inf()
    }) &&
    (style.dash.is_empty() || style.dash.any(value => value > 0)) else {
    @failure.reject("invalid-pdf", "Invalid PDF stroke style")
  }
}
