///|
/// PDF annotation, AcroForm, redaction, coordinate transform, and write-batch model types.
///
/// Zero OOXML, Office, font, layout, view, or canvas dependencies.

///|
/// Supported annotation subtypes for `OP-PDF-003`.
#derive(Compare, Eq, Hash, Debug)
pub(all) enum PdfAnnotSubtype {
  Text
  FreeText
  Square
  Highlight
}

///|
/// Convert annotation subtype to its PDF `/Subtype` name (without leading `/`).
pub fn PdfAnnotSubtype::to_pdf_name(self : PdfAnnotSubtype) -> String {
  match self {
    Text => "Text"
    FreeText => "FreeText"
    Square => "Square"
    Highlight => "Highlight"
  }
}

///|
/// Parse a PDF `/Subtype` name (without leading `/`) into `PdfAnnotSubtype`.
pub fn PdfAnnotSubtype::from_pdf_name(name : String) -> PdfAnnotSubtype? {
  match name {
    "Text" => Some(Text)
    "FreeText" => Some(FreeText)
    "Square" => Some(Square)
    "Highlight" => Some(Highlight)
    _ => None
  }
}

///|
/// Default RGB color `[0..1]` for each annotation subtype.
pub fn PdfAnnotSubtype::default_color_rgb(
  self : PdfAnnotSubtype,
) -> (Double, Double, Double) {
  match self {
    Text => (1.0, 0.85, 0.2)
    FreeText => (0.15, 0.35, 0.85)
    Square => (0.85, 0.15, 0.15)
    Highlight => (1.0, 0.92, 0.1)
  }
}

///|
/// Validate and clamp an RGB color triple to `[0.0, 1.0]`.
pub fn validate_rgb_color(
  rgb : (Double, Double, Double),
) -> (Double, Double, Double) raise PdfError {
  let (r, g, b) = rgb
  guard !r.is_nan() &&
    !g.is_nan() &&
    !b.is_nan() &&
    !r.is_inf() &&
    !g.is_inf() &&
    !b.is_inf() else {
    raise InvalidTarget(reason="annotation RGB color must be finite")
  }
  let clamp = (v : Double) => {
    if v < 0.0 {
      0.0
    } else if v > 1.0 {
      1.0
    } else {
      v
    }
  }
  (clamp(r), clamp(g), clamp(b))
}

///|
/// Validate that a `PdfRect` contains only finite numbers.
pub fn validate_pdf_rect(rect : PdfRect) -> PdfRect raise PdfError {
  guard !rect.llx.is_nan() &&
    !rect.lly.is_nan() &&
    !rect.urx.is_nan() &&
    !rect.ury.is_nan() &&
    !rect.llx.is_inf() &&
    !rect.lly.is_inf() &&
    !rect.urx.is_inf() &&
    !rect.ury.is_inf() else {
    raise InvalidTarget(reason="PDF rectangle coordinates must be finite")
  }
  rect.normalized()
}

///|
/// Return the effective display box of a page (`/CropBox` if present, else `/MediaBox`).
pub fn page_effective_box(meta : PdfPageMeta) -> PdfRect {
  match meta.crop_box {
    Some(cb) => cb.normalized()
    None => meta.media_box.normalized()
  }
}

///|
fn visual_point_to_user_space(
  sx : Double,
  sy : Double,
  box : PdfRect,
  norm_rot : Int32,
) -> (Double, Double) {
  // Exact inverse of `page_viewport_transform` (top-left y-down viewport space).
  match norm_rot {
    90 => (box.llx + sy, box.lly + sx)
    180 => (box.urx - sx, box.lly + sy)
    270 => (box.urx - sy, box.ury - sx)
    _ => (box.llx + sx, box.ury - sy)
  }
}

///|
fn user_point_to_visual_space(
  ux : Double,
  uy : Double,
  box : PdfRect,
  norm_rot : Int32,
) -> (Double, Double) {
  // Matches `modules/view/src/pdf/interpreter_state.mbt::page_viewport_transform`.
  match norm_rot {
    90 => (uy - box.lly, ux - box.llx)
    180 => (box.urx - ux, uy - box.lly)
    270 => (box.ury - uy, box.urx - ux)
    _ => (ux - box.llx, box.ury - uy)
  }
}

///|
/// Transform a visual viewport rectangle (y-down, origin at displayed top-left)
/// into normalized PDF user-space `/Rect` accounting for `/CropBox` and `/Rotate`.
pub fn visual_rect_to_user_space(
  visual : PdfRect,
  page_box : PdfRect,
  effective_rotate : Int32,
) -> PdfRect raise PdfError {
  let v = validate_pdf_rect(visual)
  let nb = validate_pdf_rect(page_box)
  let norm_rot = normalize_rotation(effective_rotate)
  let (x0, y0) = visual_point_to_user_space(v.llx, v.lly, nb, norm_rot)
  let (x1, y1) = visual_point_to_user_space(v.urx, v.ury, nb, norm_rot)
  let llx = if x0 <= x1 { x0 } else { x1 }
  let urx = if x0 <= x1 { x1 } else { x0 }
  let lly = if y0 <= y1 { y0 } else { y1 }
  let ury = if y0 <= y1 { y1 } else { y0 }
  { llx, lly, urx, ury, }
}

///|
/// Transform a PDF user-space `/Rect` into visual viewport space (y-down).
pub fn user_space_to_visual_rect(
  user : PdfRect,
  page_box : PdfRect,
  effective_rotate : Int32,
) -> PdfRect {
  let u = user.normalized()
  let nb = page_box.normalized()
  let norm_rot = (effective_rotate % 360 + 360) % 360
  let (x0, y0) = user_point_to_visual_space(u.llx, u.lly, nb, norm_rot)
  let (x1, y1) = user_point_to_visual_space(u.urx, u.ury, nb, norm_rot)
  let llx = if x0 <= x1 { x0 } else { x1 }
  let urx = if x0 <= x1 { x1 } else { x0 }
  let lly = if y0 <= y1 { y0 } else { y1 }
  let ury = if y0 <= y1 { y1 } else { y0 }
  { llx, lly, urx, ury, }
}

///|
/// In-memory representation of a supported PDF annotation.
#derive(Eq, Debug)
pub(all) struct PdfAnnotation {
  id : UInt32
  page_id : @base.NodeId
  obj_ref : PdfObjRef?
  subtype : PdfAnnotSubtype
  rect : PdfRect
  visual_rect : PdfRect
  contents : String
  color_rgb : (Double, Double, Double)
}

///|
/// Interactive AcroForm field category.
#derive(Compare, Eq, Hash, Debug)
pub(all) enum PdfFormFieldKind {
  Text
  Button
  Choice
}

///|
/// Convert form field kind to its PDF `/FT` name (without leading `/`).
pub fn PdfFormFieldKind::to_pdf_name(self : PdfFormFieldKind) -> String {
  match self {
    Text => "Tx"
    Button => "Btn"
    Choice => "Ch"
  }
}

///|
/// Parse a PDF `/FT` name (without leading `/`) into `PdfFormFieldKind`.
pub fn PdfFormFieldKind::from_pdf_name(name : String) -> PdfFormFieldKind? {
  match name {
    "Tx" => Some(Text)
    "Btn" => Some(Button)
    "Ch" => Some(Choice)
    _ => None
  }
}

///|
/// Parsed interactive AcroForm field metadata and live value.
#derive(Eq, Debug)
pub(all) struct PdfFormFieldInfo {
  name : String
  field_type : PdfFormFieldKind
  value : String
  default_value : String?
  options : ReadOnlyArray[String]
  obj_ref : PdfObjRef
  widget_refs : ReadOnlyArray[PdfObjRef]
  rect : PdfRect?
  page_index : Int32?
  page_obj_ref : PdfObjRef?
  on_state_name : String?
  read_only : Bool
  required : Bool
  is_radio : Bool
  is_pushbutton : Bool
  flags : Int32
}

///|
/// Normalize a button (`/FT /Btn`) value string against the field's on-state name.
pub fn normalize_button_value(value : String, on_state : String) -> String {
  match value {
    "" | "Off" | "off" | "OFF" | "false" | "FALSE" | "0" => "Off"
    _ => on_state
  }
}

///|
/// Irreversible physical redaction target for `OP-PDF-004`.
#derive(Eq, Debug)
pub(all) enum RedactionTarget {
  TextMarker(page_index~ : Int32, secret_text~ : String, rect~ : PdfRect?)
  ImageRegion(page_index~ : Int32, image_name~ : String, rect~ : PdfRect?)
}

///|
/// Pending physical redaction receipt returned before host replacement/cleanup confirmation.
#derive(Eq, Debug)
pub(all) struct PdfRedactionReceipt {
  redaction_id : UInt64
  redacted_bytes : Bytes
  verified_zero_residue : Bool
  target_count : Int32
}

///|
/// Per-page annotation mutations emitted during incremental writeback.
#derive(Eq, Debug)
pub(all) struct PdfAnnotWriteSet {
  page_id : @base.NodeId
  page_ref : PdfObjRef
  annotations : Array[PdfAnnotation]
  deleted_obj_refs : Array[PdfObjRef]
}

///|
/// Form field mutation emitted during incremental writeback.
#derive(Eq, Debug)
pub(all) struct PdfFormWriteEntry {
  field : PdfFormFieldInfo
  new_value : String
}

///|
/// Decoupled extended source handle for incremental writes covering page tree,
/// annotations, and AcroForm fields without creating a `writer -> reader` dependency.
pub(all) struct PdfIncrementalSourceExt {
  base : PdfIncrementalSource
  pages_root_ref : PdfObjRef
  acroform_ref : PdfObjRef?
  resolve_value : (PdfObjRef) -> PdfValue?
  resolve_raw_dict : (PdfObjRef) -> PdfRawDictResult
}

///|
/// Decoupled source handle for irreversible full-rewrite redaction (`writer/full_rewrite.mbt`).
pub(all) struct PdfFullSource {
  original_bytes : Bytes
  trailer : PdfTrailerMeta
  security : PdfSecurityInfo
  source_version : @base.VersionId
  pages_root_ref : PdfObjRef
  resolve_object : (PdfObjRef) -> PdfValue raise PdfError
  decode_stream : (PdfValue) -> Bytes raise PdfError
  resolve_raw_dict : (PdfObjRef) -> PdfRawDictResult
}

///|
/// Format a finite floating-point number cleanly for PDF syntax without scientific notation.
pub fn format_pdf_num(v : Double) -> String {
  if v.is_nan() || v.is_inf() {
    return "0"
  }
  let rounded_int = v.round()
  if (v - rounded_int).abs() < 1.0e-6 &&
    rounded_int >= -2147483647.0 &&
    rounded_int <= 2147483647.0 {
    return rounded_int.to_int().to_string()
  }
  let neg = v < 0.0
  let av = if neg { -v } else { v }
  let scaled = (av * 1000.0).round().to_int64()
  let int_part = scaled / 1000L
  let frac_part = scaled % 1000L
  let prefix = if neg && scaled != 0L { "-" } else { "" }
  if frac_part == 0L {
    return "\{prefix}\{int_part}"
  }
  let f = frac_part.to_int()
  let d1 = f / 100
  let d2 = f / 10 % 10
  let d3 = f % 10
  if d3 != 0 {
    "\{prefix}\{int_part}.\{d1}\{d2}\{d3}"
  } else if d2 != 0 {
    "\{prefix}\{int_part}.\{d1}\{d2}"
  } else {
    "\{prefix}\{int_part}.\{d1}"
  }
}

///|
/// Format a `PdfRect` as `[llx lly urx ury]` in PDF syntax.
pub fn format_pdf_rect(r : PdfRect) -> String {
  let nr = r.normalized()
  "[\{format_pdf_num(nr.llx)} \{format_pdf_num(nr.lly)} \{format_pdf_num(nr.urx)} \{format_pdf_num(nr.ury)}]"
}

///|
fn is_pure_ascii_string(s : String) -> Bool {
  for i in 0..<s.length() {
    if s[i].to_int() > 127 {
      return false
    }
  }
  true
}

///|
fn hex_nibble_char(v : Int32) -> Char {
  match v & 0xF {
    0 => '0'
    1 => '1'
    2 => '2'
    3 => '3'
    4 => '4'
    5 => '5'
    6 => '6'
    7 => '7'
    8 => '8'
    9 => '9'
    10 => 'A'
    11 => 'B'
    12 => 'C'
    13 => 'D'
    14 => 'E'
    _ => 'F'
  }
}

///|
fn push_hex_byte(sb : StringBuilder, b : Int32) -> Unit {
  sb.write_char(hex_nibble_char((b >> 4) & 0xF))
  sb.write_char(hex_nibble_char(b & 0xF))
}

///|
/// Encode a string as a PDF literal string `(...)` (ASCII) or UTF-16BE hex string `<FEFF...>`.
pub fn format_pdf_string(s : String) -> String {
  let sb = StringBuilder()
  if is_pure_ascii_string(s) {
    sb.write_char('(')
    for i in 0..<s.length() {
      let c = s[i].to_int()
      match c {
        0x5C => sb.write_string("\\\\")
        0x28 => sb.write_string("\\(")
        0x29 => sb.write_string("\\)")
        0x0A => sb.write_string("\\n")
        0x0D => sb.write_string("\\r")
        0x09 => sb.write_string("\\t")
        _ => sb.write_char(c.unsafe_to_char())
      }
    }
    sb.write_char(')')
  } else {
    sb.write_string("<FEFF")
    for i in 0..<s.length() {
      let cu = s[i].to_int()
      push_hex_byte(sb, (cu >> 8) & 0xFF)
      push_hex_byte(sb, cu & 0xFF)
    }
    sb.write_char('>')
  }
  sb.to_string()
}

///|
/// Escape a string for inclusion inside a PDF content-stream literal `(...)` (ASCII safe).
pub fn escape_pdf_content_ascii(s : String) -> String {
  let sb = StringBuilder()
  for i in 0..<s.length() {
    let c = s[i].to_int()
    match c {
      0x5C => sb.write_string("\\\\")
      0x28 => sb.write_string("\\(")
      0x29 => sb.write_string("\\)")
      0x0A => sb.write_char(' ')
      0x0D => ()
      0x09 => sb.write_char(' ')
      x if x >= 32 && x <= 126 => sb.write_char(x.unsafe_to_char())
      _ => sb.write_char('?')
    }
  }
  sb.to_string()
}

///|
/// Decode PDF text string bytes (UTF-16BE BOM, UTF-8, or single-byte fallback) into a `String`.
pub fn pdf_bytes_to_string(b : Bytes) -> String {
  let n = b.length()
  if n >= 2 && b[0] == 0xFE && b[1] == 0xFF {
    let sb = StringBuilder()
    let mut i = 2
    while i + 1 < n {
      let cu = (b[i].to_int() << 8) | b[i + 1].to_int()
      sb.write_char(cu.unsafe_to_char())
      i += 2
    }
    return sb.to_string()
  }
  let sb = StringBuilder()
  let mut i = 0
  while i < n {
    let c = b[i].to_int()
    if c < 0x80 {
      sb.write_char(c.unsafe_to_char())
      i += 1
    } else if c >= 0xC2 && c <= 0xDF && i + 1 < n {
      let c1 = b[i + 1].to_int()
      if (c1 & 0xC0) == 0x80 {
        let cp = ((c & 0x1F) << 6) | (c1 & 0x3F)
        sb.write_char(cp.unsafe_to_char())
        i += 2
      } else {
        sb.write_char(c.unsafe_to_char())
        i += 1
      }
    } else if c >= 0xE0 && c <= 0xEF && i + 2 < n {
      let c1 = b[i + 1].to_int()
      let c2 = b[i + 2].to_int()
      if (c1 & 0xC0) == 0x80 && (c2 & 0xC0) == 0x80 {
        let cp = ((c & 0x0F) << 12) | ((c1 & 0x3F) << 6) | (c2 & 0x3F)
        sb.write_char(cp.unsafe_to_char())
        i += 3
      } else {
        sb.write_char(c.unsafe_to_char())
        i += 1
      }
    } else if c >= 0xF0 && c <= 0xF4 && i + 3 < n {
      let c1 = b[i + 1].to_int()
      let c2 = b[i + 2].to_int()
      let c3 = b[i + 3].to_int()
      if (c1 & 0xC0) == 0x80 && (c2 & 0xC0) == 0x80 && (c3 & 0xC0) == 0x80 {
        let cp = ((c & 0x07) << 18) |
          ((c1 & 0x3F) << 12) |
          ((c2 & 0x3F) << 6) |
          (c3 & 0x3F)
        sb.write_char(cp.unsafe_to_char())
        i += 4
      } else {
        sb.write_char(c.unsafe_to_char())
        i += 1
      }
    } else {
      sb.write_char(c.unsafe_to_char())
      i += 1
    }
  }
  sb.to_string()
}

///|
/// Encode a string as UTF-8 bytes (for exact byte-level residue scanning).
pub fn string_to_utf8_bytes(s : String) -> Bytes {
  let out : Array[Byte] = Array(capacity=s.length())
  let mut i = 0
  let n = s.length()
  while i < n {
    let cu = s[i].to_int()
    let cp = if cu >= 0xD800 && cu <= 0xDBFF && i + 1 < n {
      let lo = s[i + 1].to_int()
      if lo >= 0xDC00 && lo <= 0xDFFF {
        i += 1
        0x10000 + ((cu - 0xD800) << 10) + (lo - 0xDC00)
      } else {
        cu
      }
    } else {
      cu
    }
    i += 1
    if cp < 0x80 {
      out.push(cp.to_byte())
    } else if cp < 0x800 {
      out.push((0xC0 | (cp >> 6)).to_byte())
      out.push((0x80 | (cp & 0x3F)).to_byte())
    } else if cp < 0x10000 {
      out.push((0xE0 | (cp >> 12)).to_byte())
      out.push((0x80 | ((cp >> 6) & 0x3F)).to_byte())
      out.push((0x80 | (cp & 0x3F)).to_byte())
    } else {
      out.push((0xF0 | (cp >> 18)).to_byte())
      out.push((0x80 | ((cp >> 12) & 0x3F)).to_byte())
      out.push((0x80 | ((cp >> 6) & 0x3F)).to_byte())
      out.push((0x80 | (cp & 0x3F)).to_byte())
    }
  }
  Bytes::from_array(out[:])
}

///|
/// Encode a string as UTF-16BE bytes (without BOM) for PDF residue scanning.
pub fn string_to_utf16be_bytes(s : String) -> Bytes {
  let out : Array[Byte] = Array(capacity=s.length() * 2)
  for i in 0..<s.length() {
    let cu = s[i].to_int()
    out.push(((cu >> 8) & 0xFF).to_byte())
    out.push((cu & 0xFF).to_byte())
  }
  Bytes::from_array(out[:])
}

///|
/// Escape a PDF name string (without leading `/`), hex-encoding delimiters, whitespace, and non-ASCII.
pub fn format_pdf_name(name : String) -> String {
  let sb = StringBuilder()
  sb.write_char('/')
  let utf8 = string_to_utf8_bytes(name)
  for i in 0..<utf8.length() {
    let b = utf8[i]
    let bi = b.to_int()
    if bi < 0x21 || bi > 0x7E || b == b'#' || is_pdf_delim(b) {
      sb.write_char('#')
      push_hex_byte(sb, bi)
    } else {
      sb.write_char(bi.unsafe_to_char())
    }
  }
  sb.to_string()
}

///|
/// Serialize a parsed `PdfValue` back to canonical PDF syntax.
pub fn serialize_pdf_value(val : PdfValue) -> String {
  match val {
    Null => "null"
    Bool(true) => "true"
    Bool(false) => "false"
    Int(n) => n.to_string()
    Real(d) => format_pdf_num(d)
    Str(b) => {
      let mut ascii_ok = true
      for i in 0..<b.length() {
        let bi = b[i].to_int()
        if bi < 0x09 || (bi > 0x0D && bi < 0x20) || bi > 0x7E {
          ascii_ok = false
          break
        }
      }
      if ascii_ok {
        let sb = StringBuilder()
        sb.write_char('(')
        for i in 0..<b.length() {
          match b[i] {
            b'\\' => sb.write_string("\\\\")
            b'(' => sb.write_string("\\(")
            b')' => sb.write_string("\\)")
            0x0A => sb.write_string("\\n")
            0x0D => sb.write_string("\\r")
            0x09 => sb.write_string("\\t")
            ch => sb.write_char(ch.to_int().unsafe_to_char())
          }
        }
        sb.write_char(')')
        sb.to_string()
      } else {
        let sb = StringBuilder()
        sb.write_char('<')
        for i in 0..<b.length() {
          push_hex_byte(sb, b[i].to_int())
        }
        sb.write_char('>')
        sb.to_string()
      }
    }
    Name(s) => format_pdf_name(s)
    Array(items) => {
      let sb = StringBuilder()
      sb.write_char('[')
      for i in 0..<items.length() {
        if i > 0 {
          sb.write_char(' ')
        }
        sb.write_string(serialize_pdf_value(items[i]))
      }
      sb.write_char(']')
      sb.to_string()
    }
    Dict(entries) => {
      let sb = StringBuilder()
      sb.write_string("<<")
      for pair in entries {
        let (k, v) = pair
        sb.write_char(' ')
        sb.write_string(format_pdf_name(k))
        sb.write_char(' ')
        sb.write_string(serialize_pdf_value(v))
      }
      sb.write_string(" >>")
      sb.to_string()
    }
    Ref(r) => r.to_pdf_string()
    Stream(..) => "null"
  }
}
