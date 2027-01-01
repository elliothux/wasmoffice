///|
/// PDF font resource resolution against `@fonts.LayoutFontEnv`, `/ToUnicode` CMap
/// parsing, and `WinAnsiEncoding` / `MacRomanEncoding` / `/Differences` decoding.

///|
priv enum PdfFontEncoding {
  WinAnsi
  MacRoman
  IdentityTwoByte
}

///|
priv struct ResolvedPdfFont {
  base_font : String
  matched_face : @fonts.FontFaceMetrics?
  weight : Int32
  italic : Bool
  encoding : PdfFontEncoding
  differences : Map[Int32, String]
  to_unicode : Map[UInt32, String]
  to_unicode_bytes : Int32
  first_char : Int32
  widths : Array[Double]
}

///|
let win_ansi_80_9f : ReadOnlyArray[Int32] = [
  0x20AC, 0x0081, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, 0x02C6, 0x2030,
  0x0160, 0x2039, 0x0152, 0x008D, 0x017D, 0x008F, 0x0090, 0x2018, 0x2019, 0x201C,
  0x201D, 0x2022, 0x2013, 0x2014, 0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x009D,
  0x017E, 0x0178,
]

///|
let mac_roman_80_ff : ReadOnlyArray[Int32] = [
  0x00C4, 0x00C5, 0x00C7, 0x00C9, 0x00D1, 0x00D6, 0x00DC, 0x00E1, 0x00E0, 0x00E2,
  0x00E4, 0x00E3, 0x00E5, 0x00E7, 0x00E9, 0x00E8, 0x00EA, 0x00EB, 0x00ED, 0x00EC,
  0x00EE, 0x00EF, 0x00F1, 0x00F3, 0x00F2, 0x00F4, 0x00F6, 0x00F5, 0x00FA, 0x00F9,
  0x00FB, 0x00FC, 0x2020, 0x00B0, 0x00A2, 0x00A3, 0x00A7, 0x2022, 0x00B6, 0x00DF,
  0x00AE, 0x00A9, 0x2122, 0x00B4, 0x00A8, 0x2260, 0x00C6, 0x00D8, 0x221E, 0x00B1,
  0x2264, 0x2265, 0x00A5, 0x00B5, 0x2202, 0x2211, 0x220F, 0x03C0, 0x222B, 0x00AA,
  0x00BA, 0x03A9, 0x00E6, 0x00F8, 0x00BF, 0x00A1, 0x00AC, 0x221A, 0x0192, 0x2248,
  0x2206, 0x00AB, 0x00BB, 0x2026, 0x00A0, 0x00C0, 0x00C3, 0x00D5, 0x0152, 0x0153,
  0x2013, 0x2014, 0x201C, 0x201D, 0x2018, 0x2019, 0x00F7, 0x25CA, 0x00FF, 0x0178,
  0x2044, 0x20AC, 0x2039, 0x203A, 0xFB01, 0xFB02, 0x2021, 0x00B7, 0x201A, 0x201E,
  0x2030, 0x00C2, 0x00CA, 0x00C1, 0x00CB, 0x00C8, 0x00CD, 0x00CE, 0x00CF, 0x00CC,
  0x00D3, 0x00D4, 0xF8FF, 0x00D2, 0x00DA, 0x00DB, 0x00D9, 0x0131, 0x02C6, 0x02DC,
  0x00AF, 0x02D8, 0x02D9, 0x02DA, 0x00B8, 0x02DD, 0x02DB, 0x02C7,
]

///|
fn scalar_char_or_replacement(cp : Int32) -> Char {
  if cp >= 0 && cp <= 0x10FFFF && !(cp >= 0xD800 && cp <= 0xDFFF) {
    cp.unsafe_to_char()
  } else {
    '\u{FFFD}'
  }
}

///|
fn decode_single_byte(encoding : PdfFontEncoding, b : Int32) -> String {
  let code = match encoding {
    MacRoman =>
      if b >= 0x80 && b <= 0xFF {
        mac_roman_80_ff[b - 0x80]
      } else {
        b
      }
    _ => if b >= 0x80 && b <= 0x9F { win_ansi_80_9f[b - 0x80] } else { b }
  }
  scalar_char_or_replacement(code).to_string()
}

///|
fn adobe_glyph_name_to_unicode(name : String) -> String? {
  match name {
    "space" => Some(" ")
    "nbspace" => Some("\u{00A0}")
    "exclam" => Some("!")
    "quotedbl" => Some("\"")
    "numbersign" => Some("#")
    "dollar" => Some("$")
    "percent" => Some("%")
    "ampersand" => Some("&")
    "quotesingle" => Some("'")
    "parenleft" => Some("(")
    "parenright" => Some(")")
    "asterisk" => Some("*")
    "plus" => Some("+")
    "comma" => Some(",")
    "hyphen" | "minus" => Some("-")
    "period" => Some(".")
    "slash" => Some("/")
    "colon" => Some(":")
    "semicolon" => Some(";")
    "less" => Some("<")
    "equal" => Some("=")
    "greater" => Some(">")
    "question" => Some("?")
    "at" => Some("@")
    "bracketleft" => Some("[")
    "backslash" => Some("\\")
    "bracketright" => Some("]")
    "underscore" => Some("_")
    "braceleft" => Some("{")
    "bar" => Some("|")
    "braceright" => Some("}")
    "fi" => Some("fi")
    "fl" => Some("fl")
    "endash" => Some("\u{2013}")
    "emdash" => Some("\u{2014}")
    "bullet" => Some("\u{2022}")
    "ellipsis" => Some("\u{2026}")
    "Euro" => Some("\u{20AC}")
    "quoteleft" => Some("\u{2018}")
    "quoteright" => Some("\u{2019}")
    "quotedblleft" => Some("\u{201C}")
    "quotedblright" => Some("\u{201D}")
    "copyright" => Some("\u{00A9}")
    "registered" => Some("\u{00AE}")
    "trademark" => Some("\u{2122}")
    "degree" => Some("\u{00B0}")
    "plusminus" => Some("\u{00B1}")
    "eacute" => Some("\u{00E9}")
    "Eacute" => Some("\u{00C9}")
    "egrave" => Some("\u{00E8}")
    "agrave" => Some("\u{00E0}")
    "aacute" => Some("\u{00E1}")
    "udieresis" => Some("\u{00FC}")
    "odieresis" => Some("\u{00F6}")
    "adieresis" => Some("\u{00E4}")
    "germandbls" => Some("\u{00DF}")
    "ccedilla" => Some("\u{00E7}")
    "ntilde" => Some("\u{00F1}")
    _ =>
      if name.length() == 1 {
        Some(name)
      } else if name.length() == 7 && name.has_prefix("uni") {
        match parse_hex_u32_slice(name, 3, 7) {
          Some(cp) =>
            Some(
              scalar_char_or_replacement(cp.reinterpret_as_int()).to_string(),
            )
          None => None
        }
      } else {
        None
      }
  }
}

///|
fn parse_hex_u32_slice(s : String, start : Int32, end : Int32) -> UInt32? {
  if start >= end || end > s.length() {
    return None
  }
  let mut acc = 0U
  for i in start..<end {
    match @pdf_model.pdf_hex_nibble(s[i].to_int().to_byte()) {
      Some(n) => acc = (acc << 4) | n.reinterpret_as_uint()
      None => return None
    }
  }
  Some(acc)
}

///|
fn hex_bytes_to_u32(bytes : Bytes) -> UInt32 {
  let mut acc = 0U
  for i in 0..<bytes.length() {
    acc = (acc << 8) | bytes[i].to_uint()
  }
  acc
}

///|
fn hex_bytes_to_utf16be_string(bytes : Bytes) -> String {
  let sb = StringBuilder()
  let mut i = 0
  while i + 1 < bytes.length() {
    let unit = (bytes[i].to_int() << 8) | bytes[i + 1].to_int()
    i += 2
    if unit >= 0xD800 && unit <= 0xDBFF && i + 1 < bytes.length() {
      let low = (bytes[i].to_int() << 8) | bytes[i + 1].to_int()
      if low >= 0xDC00 && low <= 0xDFFF {
        i += 2
        let cp = 0x10000 + ((unit - 0xD800) << 10) + (low - 0xDC00)
        sb.write_char(scalar_char_or_replacement(cp))
        continue
      }
    }
    sb.write_char(scalar_char_or_replacement(unit))
  }
  if bytes.length() == 1 {
    sb.write_char(scalar_char_or_replacement(bytes[0].to_int()))
  }
  sb.to_string()
}

///|
fn increment_last_byte(bytes : Bytes, delta : Int32) -> Bytes {
  let arr : Array[Byte] = Array(capacity=bytes.length())
  for i in 0..<bytes.length() {
    arr.push(bytes[i])
  }
  if !arr.is_empty() {
    let mut carry = delta
    let mut i = arr.length() - 1
    while i >= 0 && carry > 0 {
      let sum = arr[i].to_int() + carry
      arr[i] = (sum & 0xFF).to_byte()
      carry = sum >> 8
      i -= 1
    }
  }
  Bytes::from_array(arr[:])
}

///|
/// Parse a `/ToUnicode` CMap stream (`beginbfchar` / `beginbfrange` / `codespacerange`).
fn parse_tounicode_cmap(data : Bytes) -> (Map[UInt32, String], Int32) {
  let (tokens, _) = tokenize_content_stream(data)
  let mapping : Map[UInt32, String] = Map([])
  let mut code_bytes = 1
  let mut i = 0
  while i < tokens.length() {
    match tokens[i] {
      Op("begincodespacerange") => {
        i += 1
        while i < tokens.length() {
          match tokens[i] {
            Op("endcodespacerange") => {
              i += 1
              break
            }
            Str(lo) => {
              if lo.length() > code_bytes {
                code_bytes = lo.length()
              }
              i += 1
              if i < tokens.length() && tokens[i] is Str(_) {
                i += 1
              }
            }
            _ => i += 1
          }
        }
      }
      Op("beginbfchar") => {
        i += 1
        while i < tokens.length() {
          match tokens[i] {
            Op("endbfchar") => {
              i += 1
              break
            }
            Str(src) => {
              if src.length() > code_bytes {
                code_bytes = src.length()
              }
              i += 1
              if i < tokens.length() {
                if tokens[i] is Str(dst) {
                  mapping[hex_bytes_to_u32(src)] = hex_bytes_to_utf16be_string(
                    dst,
                  )
                }
                i += 1
              }
            }
            _ => i += 1
          }
        }
      }
      Op("beginbfrange") => {
        i += 1
        while i < tokens.length() {
          match tokens[i] {
            Op("endbfrange") => {
              i += 1
              break
            }
            Str(lo_b) if i + 2 < tokens.length() => {
              if lo_b.length() > code_bytes {
                code_bytes = lo_b.length()
              }
              let hi_tok = tokens[i + 1]
              let dst_tok = tokens[i + 2]
              i += 3
              guard hi_tok is Str(hi_b) else { continue }
              let lo = hex_bytes_to_u32(lo_b)
              let hi = hex_bytes_to_u32(hi_b)
              if hi < lo || hi - lo > 4096U {
                continue
              }
              match dst_tok {
                Str(dst_start) => {
                  let count = (hi - lo).reinterpret_as_int()
                  for k in 0..<=count {
                    let cur = increment_last_byte(dst_start, k)
                    mapping[lo + k.reinterpret_as_uint()] = hex_bytes_to_utf16be_string(
                      cur,
                    )
                  }
                }
                Array(arr) => {
                  let count = (hi - lo)
                    .reinterpret_as_int()
                    .min(arr.length() - 1)
                  for k in 0..<=count {
                    if arr[k] is Str(dst_item) {
                      mapping[lo + k.reinterpret_as_uint()] = hex_bytes_to_utf16be_string(
                        dst_item,
                      )
                    }
                  }
                }
                _ => ()
              }
            }
            _ => i += 1
          }
        }
      }
      _ => i += 1
    }
  }
  (mapping, if code_bytes >= 2 { 2 } else { 1 })
}

///|
fn strip_subset_prefix(name : String) -> String {
  if name.length() > 7 && name[6] == '+' {
    let mut all_upper = true
    for i in 0..<6 {
      let c = name[i]
      if c < 'A' || c > 'Z' {
        all_upper = false
        break
      }
    }
    if all_upper {
      let sb = StringBuilder()
      for i in 7..<name.length() {
        sb.write_char(scalar_char_or_replacement(name[i].to_int()))
      }
      return sb.to_string()
    }
  }
  name
}

///|
fn parse_base_font_style(base_font : String) -> (String, Int32, Bool) {
  let clean = strip_subset_prefix(base_font)
  let norm = @fonts.normalize_family_name(clean)
  let is_bold = norm.contains("bold") ||
    norm.contains("black") ||
    norm.contains("heavy")
  let is_italic = norm.contains("italic") || norm.contains("oblique")
  let weight = if is_bold { 700 } else { 400 }
  let family = match clean {
    "Helvetica-Bold" | "Helvetica-Oblique" | "Helvetica-BoldOblique" =>
      "Helvetica"
    "Times-Roman" | "Times-Bold" | "Times-Italic" | "Times-BoldItalic" =>
      "Times"
    "Courier-Bold" | "Courier-Oblique" | "Courier-BoldOblique" => "Courier"
    _ => clean
  }
  (family, weight, is_italic)
}

///|
fn face_matches_pdf_font(
  face : @fonts.FontFaceMetrics,
  base_font : String,
  stripped_family : String,
) -> Bool {
  let face_norm = @fonts.normalize_family_name(face.family)
  let raw_norm = @fonts.normalize_family_name(base_font)
  let clean_norm = @fonts.normalize_family_name(strip_subset_prefix(base_font))
  let fam_norm = @fonts.normalize_family_name(stripped_family)
  face_norm == raw_norm || face_norm == clean_norm || face_norm == fam_norm
}

///|
fn resolve_pdf_font(
  container : @pdf_reader.PdfContainer,
  font_val : @pdf_model.PdfValue,
  res_name : String,
  font_env : @fonts.LayoutFontEnv,
  budget : PdfPreviewBudget,
  diagnostics : Array[PdfPreviewDiagnostic],
  seen_missing_fonts : Map[String, Bool],
) -> ResolvedPdfFont {
  let dict = resolve_or_null(container, font_val)
  let base_font = match dict.dict_get("BaseFont") {
    Some(v) =>
      match resolve_or_null(container, v) {
        @pdf_model.Name(s) => s
        _ => res_name
      }
    None => res_name
  }
  let subtype = match dict.dict_get("Subtype") {
    Some(v) =>
      match resolve_or_null(container, v) {
        @pdf_model.Name(s) => s
        _ => ""
      }
    None => ""
  }
  let (stripped_family, name_weight, name_italic) = parse_base_font_style(
    base_font,
  )
  let weight = match dict.dict_get("FontDescriptor") {
    Some(fd_ref) => {
      let fd = resolve_or_null(container, fd_ref)
      match fd.dict_get("FontWeight") {
        Some(@pdf_model.Int(w)) if w >= 100L && w <= 900L => w.to_int()
        Some(@pdf_model.Real(w)) if w >= 100.0 && w <= 900.0 => w.to_int()
        _ => name_weight
      }
    }
    None => name_weight
  }
  let clean_base = strip_subset_prefix(base_font)
  let candidate_face = match
    font_env.primary_face_metrics(
      preferred_family=clean_base,
      weight~,
      italic=name_italic,
    ) {
    Some(f) if face_matches_pdf_font(f, base_font, stripped_family) => Some(f)
    _ =>
      match
        font_env.primary_face_metrics(
          preferred_family=stripped_family,
          weight~,
          italic=name_italic,
        ) {
        Some(f) if face_matches_pdf_font(f, base_font, stripped_family) =>
          Some(f)
        _ => None
      }
  }
  if candidate_face is None && !seen_missing_fonts.contains(base_font) {
    seen_missing_fonts[base_font] = true
    diagnostics.push(MissingFont(font_name=base_font))
  }
  let (encoding, differences) = parse_font_encoding(container, dict, subtype)
  let (to_unicode, to_unicode_bytes) = match dict.dict_get("ToUnicode") {
    Some(tu_val) => {
      let resolved_tu = resolve_or_null(container, tu_val)
      if resolved_tu is @pdf_model.Stream(..) {
        let cmap_bytes = container.decode_stream(
          resolved_tu,
          max_bytes=budget.max_stream_bytes,
          is_content=false,
          is_image=false,
        ) catch {
          _ => b""
        }
        parse_tounicode_cmap(cmap_bytes)
      } else {
        (Map([]), if encoding is IdentityTwoByte { 2 } else { 1 })
      }
    }
    None => (Map([]), if encoding is IdentityTwoByte { 2 } else { 1 })
  }
  let first_char = match dict.dict_get("FirstChar") {
    Some(v) =>
      match resolve_or_null(container, v) {
        @pdf_model.Int(n) if n >= 0L && n <= 255L => n.to_int()
        _ => 0
      }
    None => 0
  }
  let widths : Array[Double] = []
  match dict.dict_get("Widths") {
    Some(w_val) =>
      if resolve_or_null(container, w_val) is @pdf_model.Array(items) {
        for item in items {
          match item {
            @pdf_model.Int(n) => widths.push(n.to_double())
            @pdf_model.Real(x) => widths.push(x)
            _ => widths.push(500.0)
          }
        }
      }
    None => ()
  }
  {
    base_font,
    matched_face: candidate_face,
    weight,
    italic: name_italic,
    encoding,
    differences,
    to_unicode,
    to_unicode_bytes,
    first_char,
    widths,
  }
}

///|
fn parse_font_encoding(
  container : @pdf_reader.PdfContainer,
  font_dict : @pdf_model.PdfValue,
  subtype : String,
) -> (PdfFontEncoding, Map[Int32, String]) {
  let diffs : Map[Int32, String] = Map([])
  match font_dict.dict_get("Encoding") {
    None =>
      if subtype == "Type0" {
        (IdentityTwoByte, diffs)
      } else {
        (WinAnsi, diffs)
      }
    Some(enc_val) => {
      let resolved = container.resolve_value(enc_val) catch {
        _ => @pdf_model.Null
      }
      match resolved {
        @pdf_model.Name("MacRomanEncoding") => (MacRoman, diffs)
        @pdf_model.Name("WinAnsiEncoding") => (WinAnsi, diffs)
        @pdf_model.Name("Identity-H") | @pdf_model.Name("Identity-V") =>
          (IdentityTwoByte, diffs)
        @pdf_model.Dict(_) => {
          let base = match resolved.dict_get("BaseEncoding") {
            Some(@pdf_model.Name("MacRomanEncoding")) => MacRoman
            _ => WinAnsi
          }
          match resolved.dict_get("Differences") {
            Some(diff_val) =>
              if resolve_or_null(container, diff_val) is @pdf_model.Array(items) {
                let mut code = 0
                for item in items {
                  match item {
                    @pdf_model.Int(n) if n >= 0L && n <= 255L =>
                      code = n.to_int()
                    @pdf_model.Name(glyph_name) => {
                      if adobe_glyph_name_to_unicode(glyph_name) is Some(u) {
                        diffs[code] = u
                      }
                      code += 1
                    }
                    _ => ()
                  }
                }
              }
            None => ()
          }
          (base, diffs)
        }
        _ =>
          if subtype == "Type0" {
            (IdentityTwoByte, diffs)
          } else {
            (WinAnsi, diffs)
          }
      }
    }
  }
}

///|
fn ResolvedPdfFont::decode_code_items(
  self : ResolvedPdfFont,
  raw : Bytes,
) -> Array[(Int32, String)] {
  let items : Array[(Int32, String)] = []
  let two_byte = self.encoding is IdentityTwoByte || self.to_unicode_bytes == 2
  if two_byte {
    let mut i = 0
    while i + 1 < raw.length() {
      let code = (raw[i].to_int() << 8) | raw[i + 1].to_int()
      let cluster = match self.to_unicode.get(code.reinterpret_as_uint()) {
        Some(s) => s
        None => scalar_char_or_replacement(code).to_string()
      }
      items.push((code, cluster))
      i += 2
    }
  } else {
    for i in 0..<raw.length() {
      let code = raw[i].to_int()
      let cluster = match self.to_unicode.get(code.reinterpret_as_uint()) {
        Some(s) => s
        None =>
          match self.differences.get(code) {
            Some(s) => s
            None => decode_single_byte(self.encoding, code)
          }
      }
      items.push((code, cluster))
    }
  }
  items
}

///|
fn ResolvedPdfFont::width_for_code(
  self : ResolvedPdfFont,
  code : Int32,
) -> Double? {
  let idx = code - self.first_char
  if idx >= 0 && idx < self.widths.length() {
    Some(self.widths[idx])
  } else {
    None
  }
}
