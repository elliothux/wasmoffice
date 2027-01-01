///|
/// Page viewport transform, graphics state stack, color space state,
/// `/ExtGState` resolution, path-geometry helpers, and deterministic 64-bit
/// PDF draw-node ID encoding (`4-bit tag | 20-bit page_index | 40-bit seq`).

///|
const MAX_GRAPHICS_STATE_DEPTH : Int32 = 128

///|
const MAX_PDF_PAGE_INDEX : Int32 = 0xFFFFF

///|
const MAX_PDF_NODE_SEQ : UInt64 = 0xFF_FFFF_FFFFUL

///|
const NODE_TAG_CHROME : UInt64 = 0UL

///|
const NODE_TAG_PATH : UInt64 = 1UL

///|
const NODE_TAG_TEXT : UInt64 = 2UL

///|
const NODE_TAG_IMAGE : UInt64 = 3UL

///|
const NODE_TAG_SCOPE : UInt64 = 4UL

///|
/// Encode a collision-free 64-bit node ID: `4-bit tag | 20-bit page_index | 40-bit seq`.
pub fn make_pdf_node_id(
  tag : UInt64,
  page_index : Int32,
  seq : UInt64,
) -> Result[UInt64, String] {
  if tag > 0xFUL {
    return Err("pdf_node_tag_out_of_range: \{tag}")
  }
  if page_index < 0 || page_index > MAX_PDF_PAGE_INDEX {
    return Err("pdf_page_index_out_of_range: \{page_index}")
  }
  if seq > MAX_PDF_NODE_SEQ {
    return Err("pdf_node_seq_out_of_range: \{seq}")
  }
  Ok((tag << 60) | (page_index.to_uint64() << 40) | seq)
}

///|
/// Compute the effective viewport dimensions and bottom-left-to-top-left affine
/// matrix for a PDF page box (`/CropBox`, fallback `/MediaBox`) and clockwise rotation.
pub fn page_viewport_transform(
  box : @pdf_model.PdfRect,
  rotation : Int32,
) -> (Double, Double, @scene.Mat2D) {
  let nb = box.normalized()
  let bw = (nb.urx - nb.llx).max(0.0)
  let bh = (nb.ury - nb.lly).max(0.0)
  let norm_rot = (rotation % 360 + 360) % 360
  match norm_rot {
    90 => (bh, bw, { a: 0.0, b: 1.0, c: 1.0, d: 0.0, e: -nb.lly, f: -nb.llx, })
    180 => (bw, bh, { a: -1.0, b: 0.0, c: 0.0, d: 1.0, e: nb.urx, f: -nb.lly, })
    270 => (bh, bw, { a: 0.0, b: -1.0, c: -1.0, d: 0.0, e: nb.ury, f: nb.urx, })
    _ => (bw, bh, { a: 1.0, b: 0.0, c: 0.0, d: -1.0, e: -nb.llx, f: nb.ury, })
  }
}

///|
fn mat_apply(m : @scene.Mat2D, x : Double, y : Double) -> (Double, Double) {
  (m.a * x + m.c * y + m.e, m.b * x + m.d * y + m.f)
}

///|
fn mat_scale_factor(m : @scene.Mat2D) -> Double {
  let det = (m.a * m.d - m.b * m.c).abs()
  if det <= 0.0 {
    1.0
  } else {
    det.sqrt()
  }
}

///|
fn mat_is_pure_translation(m : @scene.Mat2D) -> Bool {
  (m.a - 1.0).abs() < 1.0e-6 &&
  m.b.abs() < 1.0e-6 &&
  m.c.abs() < 1.0e-6 &&
  (m.d - 1.0).abs() < 1.0e-6
}

///|
fn clamp01(v : Double) -> Double {
  if v < 0.0 {
    0.0
  } else if v > 1.0 {
    1.0
  } else {
    v
  }
}

///|
fn unit_to_u8(v : Double) -> Byte {
  let c = clamp01(v)
  let n = (c * 255.0 + 0.5).floor().to_int()
  if n < 0 {
    b'\x00'
  } else if n > 255 {
    b'\xFF'
  } else {
    n.to_byte()
  }
}

///|
fn make_rgba(rgb : (Byte, Byte, Byte), alpha : Double) -> @scene.Rgba8 {
  @scene.Rgba8::new(rgb.0, rgb.1, rgb.2, unit_to_u8(alpha))
}

///|
fn tok_as_number(tok : ContentToken) -> Double? {
  match tok {
    Int(n) => Some(n.to_double())
    Real(x) => Some(x)
    _ => None
  }
}

///|
priv enum PdfColorSpace {
  DeviceGray
  DeviceRGB
  Unsupported(String)
}

///|
priv struct GraphicsState {
  ctm : @scene.Mat2D
  fill_cs : PdfColorSpace
  stroke_cs : PdfColorSpace
  fill_rgb : (Byte, Byte, Byte)
  stroke_rgb : (Byte, Byte, Byte)
  fill_alpha : Double
  stroke_alpha : Double
  line_width : Double
  dash_array : Array[Double]
  dash_phase : Double
  font_res_name : String?
  font_size : Double
  char_spacing : Double
  word_spacing : Double
  horiz_scale : Double
  leading : Double
  render_mode : Int32
  rise : Double
}

///|
fn GraphicsState::initial(base_ctm : @scene.Mat2D) -> GraphicsState {
  {
    ctm: base_ctm,
    fill_cs: DeviceGray,
    stroke_cs: DeviceGray,
    fill_rgb: (b'\x00', b'\x00', b'\x00'),
    stroke_rgb: (b'\x00', b'\x00', b'\x00'),
    fill_alpha: 1.0,
    stroke_alpha: 1.0,
    line_width: 1.0,
    dash_array: [],
    dash_phase: 0.0,
    font_res_name: None,
    font_size: 0.0,
    char_spacing: 0.0,
    word_spacing: 0.0,
    horiz_scale: 100.0,
    leading: 0.0,
    render_mode: 0,
    rise: 0.0,
  }
}

///|
fn GraphicsState::clone(self : GraphicsState) -> GraphicsState {
  let dashes : Array[Double] = Array(capacity=self.dash_array.length())
  for d in self.dash_array {
    dashes.push(d)
  }
  { ..self, dash_array: dashes, }
}

///|
priv struct ScopeEntry {
  save_level : Int32
  op : @scene.DrawOp
  bounds : @scene.Rect
  is_mask : Bool
  is_blend_layer : Bool
}

///|
fn map_pdf_blend_mode(name : String) -> @scene.BlendMode? {
  match name {
    "Normal" | "Compatible" => Some(@scene.Normal)
    "Multiply" => Some(@scene.Multiply)
    "Difference" => Some(@scene.Difference)
    "Overlay" => Some(@scene.Overlay)
    "Darken" => Some(@scene.Darken)
    "SoftLight" => Some(@scene.SoftLight)
    "Color" => Some(@scene.Color)
    _ => None
  }
}

///|
fn resolve_color_space_spec(
  container : @pdf_reader.PdfContainer,
  resources : @pdf_model.PdfValue,
  cs_name : String,
) -> PdfColorSpace {
  match cs_name {
    "DeviceGray" | "CalGray" => DeviceGray
    "DeviceRGB" | "CalRGB" => DeviceRGB
    "DeviceCMYK" => Unsupported("/DeviceCMYK")
    _ => {
      let cs_dict = match resources.dict_get("ColorSpace") {
        Some(v) => container.resolve_value(v) catch { _ => @pdf_model.Null }
        None => @pdf_model.Null
      }
      match cs_dict.dict_get(cs_name) {
        None => Unsupported("/\{cs_name}")
        Some(spec_val) => {
          let resolved = container.resolve_value(spec_val) catch {
            _ => @pdf_model.Null
          }
          match resolved {
            @pdf_model.Name("DeviceGray") | @pdf_model.Name("CalGray") =>
              DeviceGray
            @pdf_model.Name("DeviceRGB") | @pdf_model.Name("CalRGB") =>
              DeviceRGB
            @pdf_model.Name(other) => Unsupported("/\{other}")
            @pdf_model.Array(items) if !items.is_empty() => {
              let head = container.resolve_value(items[0]) catch {
                _ => items[0]
              }
              match head {
                @pdf_model.Name("DeviceGray") | @pdf_model.Name("CalGray") =>
                  DeviceGray
                @pdf_model.Name("DeviceRGB") | @pdf_model.Name("CalRGB") =>
                  DeviceRGB
                @pdf_model.Name(other) => Unsupported("/\{other}")
                _ => Unsupported("/\{cs_name}")
              }
            }
            _ => Unsupported("/\{cs_name}")
          }
        }
      }
    }
  }
}

///|
fn transform_rect_bounds(
  m : @scene.Mat2D,
  box : @pdf_model.PdfRect,
) -> @scene.Rect {
  let nb = box.normalized()
  let (x0, y0) = mat_apply(m, nb.llx, nb.lly)
  let (x1, y1) = mat_apply(m, nb.urx, nb.lly)
  let (x2, y2) = mat_apply(m, nb.urx, nb.ury)
  let (x3, y3) = mat_apply(m, nb.llx, nb.ury)
  let min_x = x0.min(x1).min(x2).min(x3)
  let max_x = x0.max(x1).max(x2).max(x3)
  let min_y = y0.min(y1).min(y2).min(y3)
  let max_y = y0.max(y1).max(y2).max(y3)
  {
    x: min_x,
    y: min_y,
    w: (max_x - min_x).max(0.0),
    h: (max_y - min_y).max(0.0),
  }
}

///|
fn try_axis_aligned_rect(
  m : @scene.Mat2D,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
) -> @scene.Rect? {
  let (x0, y0) = mat_apply(m, x, y)
  let (x1, y1) = mat_apply(m, x + w, y)
  let (x2, y2) = mat_apply(m, x + w, y + h)
  let (x3, y3) = mat_apply(m, x, y + h)
  let eps = 1.0e-6
  let horiz = (y0 - y1).abs() <= eps &&
    (x1 - x2).abs() <= eps &&
    (y2 - y3).abs() <= eps &&
    (x3 - x0).abs() <= eps
  let vert = (x0 - x1).abs() <= eps &&
    (y1 - y2).abs() <= eps &&
    (x2 - x3).abs() <= eps &&
    (y3 - y0).abs() <= eps
  if !horiz && !vert {
    return None
  }
  let min_x = x0.min(x1).min(x2).min(x3)
  let max_x = x0.max(x1).max(x2).max(x3)
  let min_y = y0.min(y1).min(y2).min(y3)
  let max_y = y0.max(y1).max(y2).max(y3)
  Some({ x: min_x, y: min_y, w: max_x - min_x, h: max_y - min_y, })
}

///|
fn compute_segs_bounds(
  segs : ReadOnlyArray[@scene.PathSeg],
  pad : Double,
) -> @scene.Rect {
  let mut has = false
  let mut min_x = 0.0
  let mut min_y = 0.0
  let mut max_x = 0.0
  let mut max_y = 0.0
  let include_pt = (px : Double, py : Double) => {
    if !has {
      min_x = px
      max_x = px
      min_y = py
      max_y = py
      has = true
    } else {
      if px < min_x {
        min_x = px
      }
      if px > max_x {
        max_x = px
      }
      if py < min_y {
        min_y = py
      }
      if py > max_y {
        max_y = py
      }
    }
  }
  for seg in segs {
    match seg {
      Move(x, y) | Line(x, y) => include_pt(x, y)
      Cubic(x1, y1, x2, y2, x, y) => {
        include_pt(x1, y1)
        include_pt(x2, y2)
        include_pt(x, y)
      }
      Close => ()
    }
  }
  if !has {
    { x: 0.0, y: 0.0, w: 0.0, h: 0.0, }
  } else {
    {
      x: min_x - pad,
      y: min_y - pad,
      w: (max_x - min_x + pad * 2.0).max(0.0),
      h: (max_y - min_y + pad * 2.0).max(0.0),
    }
  }
}

///|
fn approximate_cmyk_to_rgb(
  c : Double,
  m : Double,
  y : Double,
  k : Double,
) -> (Byte, Byte, Byte) {
  let cc = clamp01(c)
  let mm = clamp01(m)
  let yy = clamp01(y)
  let kk = clamp01(k)
  (
    unit_to_u8((1.0 - cc) * (1.0 - kk)),
    unit_to_u8((1.0 - mm) * (1.0 - kk)),
    unit_to_u8((1.0 - yy) * (1.0 - kk)),
  )
}
