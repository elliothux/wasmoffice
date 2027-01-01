///|
/// Tokenizer for PDF content streams supporting numbers, names (with `#XX` escapes),
/// literal strings (balanced parens, escapes, octal), hex strings, arrays, dicts,
/// and operator keywords, with safe boundary insertion across `/Contents` arrays.

///|
/// Single token parsed from a PDF content stream.
#derive(Eq, Debug)
pub(all) enum ContentToken {
  Int(Int64)
  Real(Double)
  Bool(Bool)
  Null
  Name(String)
  Str(Bytes)
  Array(ReadOnlyArray[ContentToken])
  Dict(Array[(String, ContentToken)])
  Op(String)
}

///|
const MAX_CONTENT_NEST_DEPTH : Int32 = 64

///|
fn is_ascii_digit(b : Byte) -> Bool {
  b >= b'0' && b <= b'9'
}

///|
fn is_octal_digit(b : Byte) -> Bool {
  b >= b'0' && b <= b'7'
}

///|
fn bytes_to_latin1_string(xs : Array[Byte]) -> String {
  let sb = StringBuilder()
  for b in xs {
    sb.write_char(b.to_int().unsafe_to_char())
  }
  sb.to_string()
}

///|
/// Concatenate multiple `/Contents` stream fragments with a newline separator
/// so trailing tokens or `%` comments never fuse across stream boundaries.
pub fn concat_content_streams(parts : Array[Bytes]) -> Bytes {
  if parts.is_empty() {
    return b""
  }
  if parts.length() == 1 {
    return parts[0]
  }
  let mut total = 0
  for i in 0..<parts.length() {
    total += parts[i].length()
    if i + 1 < parts.length() {
      total += 1
    }
  }
  let out : Array[Byte] = Array(capacity=total)
  for i in 0..<parts.length() {
    let p = parts[i]
    for j in 0..<p.length() {
      out.push(p[j])
    }
    if i + 1 < parts.length() {
      out.push(0x0A)
    }
  }
  Bytes::from_array(out[:])
}

///|
priv struct ContentScanner {
  bytes : Bytes
  mut pos : Int32
  limit : Int32
  max_tokens : Int32
  mut emitted : Int32
  diagnostics : Array[PdfPreviewDiagnostic]
}

///|
fn ContentScanner::skip_ws_and_comments(self : ContentScanner) -> Unit {
  while self.pos < self.limit {
    let b = self.bytes[self.pos]
    if @pdf_model.is_pdf_ws(b) {
      self.pos += 1
    } else if b == b'%' {
      self.pos += 1
      while self.pos < self.limit {
        let c = self.bytes[self.pos]
        self.pos += 1
        if c == 0x0A || c == 0x0D {
          break
        }
      }
    } else {
      break
    }
  }
}

///|
fn ContentScanner::record_malformed(
  self : ContentScanner,
  detail : String,
) -> Unit {
  self.diagnostics.push(MalformedContentStream(detail~))
}

///|
fn ContentScanner::read_name(self : ContentScanner) -> String {
  // Caller consumed leading '/'.
  let out : Array[Byte] = []
  while self.pos < self.limit {
    let b = self.bytes[self.pos]
    if @pdf_model.is_pdf_ws(b) || @pdf_model.is_pdf_delim(b) {
      break
    }
    if b == b'#' && self.pos + 2 < self.limit {
      match
        (
          @pdf_model.pdf_hex_nibble(self.bytes[self.pos + 1]),
          @pdf_model.pdf_hex_nibble(self.bytes[self.pos + 2]),
        ) {
        (Some(hi), Some(lo)) => {
          out.push(((hi << 4) | lo).to_byte())
          self.pos += 3
          continue
        }
        _ => ()
      }
    }
    out.push(b)
    self.pos += 1
  }
  bytes_to_latin1_string(out)
}

///|
fn ContentScanner::read_literal_string(self : ContentScanner) -> Bytes {
  // Caller consumed opening '('.
  let out : Array[Byte] = []
  let mut depth = 1
  while self.pos < self.limit && depth > 0 {
    let b = self.bytes[self.pos]
    self.pos += 1
    if b == b'\\' {
      if self.pos >= self.limit {
        self.record_malformed("unterminated escape in literal string")
        break
      }
      let esc = self.bytes[self.pos]
      self.pos += 1
      match esc {
        b'n' => out.push(0x0A)
        b'r' => out.push(0x0D)
        b't' => out.push(0x09)
        b'b' => out.push(0x08)
        b'f' => out.push(0x0C)
        b'(' => out.push(b'(')
        b')' => out.push(b')')
        b'\\' => out.push(b'\\')
        0x0A => ()
        0x0D =>
          if self.pos < self.limit && self.bytes[self.pos] == 0x0A {
            self.pos += 1
          }
        c if is_octal_digit(c) => {
          let mut v = (c - b'0').to_int()
          if self.pos < self.limit && is_octal_digit(self.bytes[self.pos]) {
            v = (v << 3) | (self.bytes[self.pos] - b'0').to_int()
            self.pos += 1
            if self.pos < self.limit && is_octal_digit(self.bytes[self.pos]) {
              v = (v << 3) | (self.bytes[self.pos] - b'0').to_int()
              self.pos += 1
            }
          }
          out.push((v & 0xFF).to_byte())
        }
        other => out.push(other)
      }
    } else if b == b'(' {
      depth += 1
      out.push(b)
    } else if b == b')' {
      depth -= 1
      if depth > 0 {
        out.push(b)
      }
    } else if b == 0x0D {
      if self.pos < self.limit && self.bytes[self.pos] == 0x0A {
        self.pos += 1
      }
      out.push(0x0A)
    } else {
      out.push(b)
    }
  }
  if depth > 0 {
    self.record_malformed("unterminated literal string")
  }
  Bytes::from_array(out[:])
}

///|
fn ContentScanner::read_hex_string(self : ContentScanner) -> Bytes {
  // Caller consumed opening '<'.
  let out : Array[Byte] = []
  let mut pending : Int32? = None
  let mut closed = false
  while self.pos < self.limit {
    let b = self.bytes[self.pos]
    self.pos += 1
    if b == b'>' {
      closed = true
      break
    }
    if @pdf_model.is_pdf_ws(b) {
      continue
    }
    match @pdf_model.pdf_hex_nibble(b) {
      Some(n) =>
        match pending {
          None => pending = Some(n)
          Some(hi) => {
            out.push(((hi << 4) | n).to_byte())
            pending = None
          }
        }
      None => self.record_malformed("invalid hex character in hex string")
    }
  }
  if pending is Some(hi) {
    out.push((hi << 4).to_byte())
  }
  if !closed {
    self.record_malformed("unterminated hex string")
  }
  Bytes::from_array(out[:])
}

///|
fn parse_number_token(word : String) -> ContentToken? {
  let len = word.length()
  if len == 0 {
    return None
  }
  let mut i = 0
  let mut neg = false
  let first = word[0].to_int().to_byte()
  if first == b'-' {
    neg = true
    i = 1
  } else if first == b'+' {
    i = 1
  }
  if i >= len {
    return None
  }
  let mut has_digit = false
  let mut has_dot = false
  let mut int_val : Int64 = 0L
  let mut overflow = false
  let mut real_val : Double = 0.0
  let mut frac_scale : Double = 0.1
  while i < len {
    let b = word[i].to_int().to_byte()
    i += 1
    if is_ascii_digit(b) {
      has_digit = true
      let d = (b - b'0').to_int()
      if has_dot {
        real_val = real_val + d.to_double() * frac_scale
        frac_scale = frac_scale * 0.1
      } else {
        let next = int_val * 10L + d.to_int64()
        if int_val > 922337203685477580L || next < int_val {
          overflow = true
        } else {
          int_val = next
        }
        real_val = real_val * 10.0 + d.to_double()
      }
    } else if b == b'.' && !has_dot {
      has_dot = true
    } else {
      return None
    }
  }
  if !has_digit {
    return None
  }
  if has_dot || overflow {
    Some(Real(if neg { -real_val } else { real_val }))
  } else {
    Some(Int(if neg { -int_val } else { int_val }))
  }
}

///|
fn ContentScanner::read_word(self : ContentScanner) -> String {
  let out : Array[Byte] = []
  while self.pos < self.limit {
    let b = self.bytes[self.pos]
    if @pdf_model.is_pdf_ws(b) || @pdf_model.is_pdf_delim(b) {
      break
    }
    out.push(b)
    self.pos += 1
  }
  bytes_to_latin1_string(out)
}

///|
fn ContentScanner::next_token(
  self : ContentScanner,
  depth : Int32,
) -> ContentToken? {
  if self.emitted >= self.max_tokens {
    self.record_malformed("content stream exceeded max token limit")
    self.pos = self.limit
    return None
  }
  self.skip_ws_and_comments()
  if self.pos >= self.limit {
    return None
  }
  self.emitted += 1
  let b = self.bytes[self.pos]
  match b {
    b'/' => {
      self.pos += 1
      Some(Name(self.read_name()))
    }
    b'(' => {
      self.pos += 1
      Some(Str(self.read_literal_string()))
    }
    b'<' =>
      if self.pos + 1 < self.limit && self.bytes[self.pos + 1] == b'<' {
        self.pos += 2
        if depth >= MAX_CONTENT_NEST_DEPTH {
          self.record_malformed("content stream dictionary nesting too deep")
          return None
        }
        Some(Dict(self.read_dict(depth + 1)))
      } else {
        self.pos += 1
        Some(Str(self.read_hex_string()))
      }
    b'>' =>
      if self.pos + 1 < self.limit && self.bytes[self.pos + 1] == b'>' {
        self.pos += 2
        self.record_malformed("unexpected '>>' in content stream")
        None
      } else {
        self.pos += 1
        self.record_malformed("unexpected '>' in content stream")
        None
      }
    b'[' => {
      self.pos += 1
      if depth >= MAX_CONTENT_NEST_DEPTH {
        self.record_malformed("content stream array nesting too deep")
        return None
      }
      Some(Array(self.read_array(depth + 1)))
    }
    b']' => {
      self.pos += 1
      self.record_malformed("unexpected ']' in content stream")
      None
    }
    b')' | b'{' | b'}' => {
      self.pos += 1
      self.record_malformed("unexpected delimiter in content stream")
      None
    }
    _ => {
      let word = self.read_word()
      match parse_number_token(word) {
        Some(num) => Some(num)
        None =>
          match word {
            "true" => Some(Bool(true))
            "false" => Some(Bool(false))
            "null" => Some(Null)
            _ => Some(Op(word))
          }
      }
    }
  }
}

///|
fn ContentScanner::read_array(
  self : ContentScanner,
  depth : Int32,
) -> ReadOnlyArray[ContentToken] {
  let items : Array[ContentToken] = []
  let mut closed = false
  while self.pos < self.limit {
    self.skip_ws_and_comments()
    if self.pos >= self.limit {
      break
    }
    if self.bytes[self.pos] == b']' {
      self.pos += 1
      closed = true
      break
    }
    match self.next_token(depth) {
      Some(tok) => items.push(tok)
      None => break
    }
  }
  if !closed {
    self.record_malformed("unterminated array in content stream")
  }
  ReadOnlyArray::from_array(items)
}

///|
fn ContentScanner::read_dict(
  self : ContentScanner,
  depth : Int32,
) -> Array[(String, ContentToken)] {
  let entries : Array[(String, ContentToken)] = []
  let mut closed = false
  while self.pos < self.limit {
    self.skip_ws_and_comments()
    if self.pos >= self.limit {
      break
    }
    if self.pos + 1 < self.limit &&
      self.bytes[self.pos] == b'>' &&
      self.bytes[self.pos + 1] == b'>' {
      self.pos += 2
      closed = true
      break
    }
    let key = match self.next_token(depth) {
      Some(Name(k)) => k
      Some(_) => {
        self.record_malformed("non-name key in content stream dictionary")
        continue
      }
      None => break
    }
    let val = match self.next_token(depth) {
      Some(v) => v
      None => {
        self.record_malformed("missing value in content stream dictionary")
        break
      }
    }
    entries.push((key, val))
  }
  if !closed {
    self.record_malformed("unterminated dictionary in content stream")
  }
  entries
}

///|
fn inline_image_expected_len(
  w : Int32,
  h : Int32,
  bpc : Int32,
  cs_comps : Int32,
  has_filter : Bool,
) -> Int64? {
  if has_filter || w <= 0 || h <= 0 || bpc <= 0 || cs_comps <= 0 {
    return None
  }
  let bits_per_row = w.to_int64() * bpc.to_int64() * cs_comps.to_int64()
  let row_bytes = (bits_per_row + 7L) / 8L
  Some(row_bytes * h.to_int64())
}

///|
fn ContentScanner::is_ei_marker_at(
  self : ContentScanner,
  pos : Int32,
  data_start : Int32,
) -> Bool {
  if pos < data_start || pos + 2 > self.limit {
    return false
  }
  if self.bytes[pos] != b'E' || self.bytes[pos + 1] != b'I' {
    return false
  }
  let before_ok = pos == data_start || @pdf_model.is_pdf_ws(self.bytes[pos - 1])
  let after_ok = pos + 2 >= self.limit ||
    @pdf_model.is_pdf_ws(self.bytes[pos + 2]) ||
    @pdf_model.is_pdf_delim(self.bytes[pos + 2])
  before_ok && after_ok
}

///|
fn ContentScanner::skip_inline_image(self : ContentScanner) -> Unit {
  let mut w = 0
  let mut h = 0
  let mut bpc = 8
  let mut cs_comps = 0
  let mut has_filter = false
  let mut last_key : String? = None
  let mut saw_id = false
  while self.pos < self.limit {
    self.skip_ws_and_comments()
    if self.pos >= self.limit {
      break
    }
    match self.next_token(0) {
      Some(Op("ID")) => {
        saw_id = true
        break
      }
      Some(Name(k)) =>
        match last_key {
          None => last_key = Some(k)
          Some("CS") | Some("ColorSpace") => {
            cs_comps = match k {
              "G" | "DeviceGray" | "CalGray" => 1
              "RGB" | "DeviceRGB" | "CalRGB" => 3
              "CMYK" | "DeviceCMYK" => 4
              _ => 0
            }
            last_key = None
          }
          Some("F") | Some("Filter") => {
            has_filter = true
            last_key = None
          }
          _ => last_key = Some(k)
        }
      Some(Int(v)) => {
        match last_key {
          Some("W") | Some("Width") =>
            if v > 0L && v <= 2147483647L {
              w = v.to_int()
            }
          Some("H") | Some("Height") =>
            if v > 0L && v <= 2147483647L {
              h = v.to_int()
            }
          Some("BPC") | Some("BitsPerComponent") =>
            if v > 0L && v <= 16L {
              bpc = v.to_int()
            }
          _ => ()
        }
        last_key = None
      }
      Some(Bool(true)) => {
        if last_key == Some("IM") || last_key == Some("ImageMask") {
          bpc = 1
          cs_comps = 1
        }
        last_key = None
      }
      Some(_) => {
        if last_key == Some("F") || last_key == Some("Filter") {
          has_filter = true
        }
        last_key = None
      }
      None => break
    }
  }
  if !saw_id {
    self.record_malformed("unterminated inline image header (missing ID)")
    return
  }
  // Per ISO 32000-1 §8.9.7, skip the single whitespace byte after ID (or CRLF).
  if self.pos < self.limit && @pdf_model.is_pdf_ws(self.bytes[self.pos]) {
    let ws = self.bytes[self.pos]
    self.pos += 1
    if ws == 0x0D && self.pos < self.limit && self.bytes[self.pos] == 0x0A {
      self.pos += 1
    }
  }
  let data_start = self.pos
  if inline_image_expected_len(w, h, bpc, cs_comps, has_filter) is Some(exp) &&
    exp >= 0L &&
    data_start.to_int64() + exp <= self.limit.to_int64() {
    let mut i = data_start + exp.to_int()
    while i + 2 <= self.limit {
      if self.is_ei_marker_at(i, data_start) {
        self.pos = i + 2
        return
      }
      i += 1
    }
  }
  let mut i = data_start
  while i + 2 <= self.limit {
    if self.is_ei_marker_at(i, data_start) {
      self.pos = i + 2
      return
    }
    i += 1
  }
  self.record_malformed("unterminated inline image (missing EI)")
  self.pos = self.limit
}

///|
/// Tokenize a concatenated PDF content stream into tokens plus malformed-stream diagnostics.
pub fn tokenize_content_stream(
  bytes : Bytes,
  max_tokens~ : Int32 = 1_000_000,
) -> (Array[ContentToken], Array[PdfPreviewDiagnostic]) {
  let scanner : ContentScanner = {
    bytes,
    pos: 0,
    limit: bytes.length(),
    max_tokens,
    emitted: 0,
    diagnostics: [],
  }
  let tokens : Array[ContentToken] = []
  while scanner.pos < scanner.limit {
    scanner.skip_ws_and_comments()
    if scanner.pos >= scanner.limit {
      break
    }
    match scanner.next_token(0) {
      Some(Op("BI")) => {
        tokens.push(Op("BI"))
        scanner.skip_inline_image()
      }
      Some(tok) => tokens.push(tok)
      None => if scanner.emitted >= scanner.max_tokens { break }
    }
  }
  (tokens, scanner.diagnostics)
}
