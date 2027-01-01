///|
/// Byte-slice PDF lexer and object parser operating directly on source bytes.
///
/// Never decodes stream payloads during parsing; records `(byte_start, byte_len)` only.

///|
fn is_digit(b : Byte) -> Bool {
  b >= b'0' && b <= b'9'
}

///|
fn ascii_bytes_to_string(bytes : Array[Byte]) -> String {
  let buf = StringBuilder()
  for b in bytes {
    buf.write_char(b.to_int().unsafe_to_char())
  }
  buf.to_string()
}

///|
fn ascii_slice_eq(bytes : Bytes, start : Int32, lit : Bytes) -> Bool {
  let n = lit.length()
  if start < 0 || start + n > bytes.length() {
    return false
  }
  for i in 0..<n {
    if bytes[start + i] != lit[i] {
      return false
    }
  }
  true
}

///|
fn is_regular_byte(b : Byte) -> Bool {
  !@model.is_pdf_ws(b) && !@model.is_pdf_delim(b)
}

///|
/// Stateful PDF byte-slice lexer.
priv struct Lexer {
  bytes : Bytes
  mut pos : Int32
  limit : Int32
  max_depth : Int32
  metrics : @model.PdfOpenMetrics?
}

///|
fn Lexer::new(
  bytes : Bytes,
  start~ : Int32 = 0,
  limit? : Int32,
  max_depth~ : Int32 = 64,
  metrics~ : @model.PdfOpenMetrics? = None,
) -> Lexer {
  let end = match limit {
    Some(l) if l <= bytes.length() => l
    _ => bytes.length()
  }
  { bytes, pos: start, limit: end, max_depth, metrics, }
}

///|
fn Lexer::record_bytes(self : Lexer, n : Int32) -> Unit {
  if n > 0 {
    match self.metrics {
      Some(m) => m.add_bytes_read(n)
      None => ()
    }
  }
}

///|
fn Lexer::skip_ws_and_comments(self : Lexer) -> Unit {
  while self.pos < self.limit {
    let b = self.bytes[self.pos]
    if @model.is_pdf_ws(b) {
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
fn Lexer::read_name(self : Lexer) -> String raise @model.PdfError {
  guard self.pos < self.limit && self.bytes[self.pos] == b'/' else {
    raise @model.InvalidSyntax(reason="expected '/'", offset=self.pos)
  }
  self.pos += 1
  let out : Array[Byte] = []
  while self.pos < self.limit {
    let b = self.bytes[self.pos]
    if @model.is_pdf_ws(b) || @model.is_pdf_delim(b) {
      break
    }
    if b == b'#' {
      if self.pos + 2 >= self.limit {
        raise @model.InvalidSyntax(
          reason="truncated hex escape in PDF name",
          offset=self.pos,
        )
      }
      match
        (
          @model.pdf_hex_nibble(self.bytes[self.pos + 1]),
          @model.pdf_hex_nibble(self.bytes[self.pos + 2]),
        ) {
        (Some(hi), Some(lo)) => {
          out.push(((hi << 4) | lo).to_byte())
          self.pos += 3
        }
        _ =>
          raise @model.InvalidSyntax(
            reason="invalid hex escape in PDF name",
            offset=self.pos,
          )
      }
    } else {
      out.push(b)
      self.pos += 1
    }
  }
  ascii_bytes_to_string(out)
}

///|
fn Lexer::read_literal_string(self : Lexer) -> Bytes raise @model.PdfError {
  let start = self.pos
  guard start < self.limit && self.bytes[start] == b'(' else {
    raise @model.InvalidSyntax(reason="expected '('", offset=start)
  }
  self.pos += 1
  let out : Array[Byte] = []
  let mut depth = 1
  while self.pos < self.limit && depth > 0 {
    let b = self.bytes[self.pos]
    self.pos += 1
    if b == b'\\' {
      if self.pos >= self.limit {
        raise @model.InvalidSyntax(
          reason="unterminated escape in literal string",
          offset=self.pos,
        )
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
        0x0D =>
          if self.pos < self.limit && self.bytes[self.pos] == 0x0A {
            self.pos += 1
          }
        0x0A => ()
        c if c >= b'0' && c <= b'7' => {
          let mut val = (c - b'0').to_int()
          let mut count = 1
          while count < 3 && self.pos < self.limit {
            let d = self.bytes[self.pos]
            if d >= b'0' && d <= b'7' {
              val = (val << 3) + (d - b'0').to_int()
              self.pos += 1
              count += 1
            } else {
              break
            }
          }
          out.push((val & 0xFF).to_byte())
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
  if depth != 0 {
    raise @model.InvalidSyntax(
      reason="unterminated literal string",
      offset=start,
    )
  }
  Bytes::from_array(out[:])
}

///|
fn Lexer::read_hex_string(self : Lexer) -> Bytes raise @model.PdfError {
  let start = self.pos
  guard start < self.limit && self.bytes[start] == b'<' else {
    raise @model.InvalidSyntax(reason="expected '<'", offset=start)
  }
  self.pos += 1
  let out : Array[Byte] = []
  let mut pending : Int32? = None
  while self.pos < self.limit {
    let b = self.bytes[self.pos]
    self.pos += 1
    if b == b'>' {
      if pending is Some(hi) {
        out.push((hi << 4).to_byte())
      }
      return Bytes::from_array(out[:])
    }
    if @model.is_pdf_ws(b) {
      continue
    }
    match @model.pdf_hex_nibble(b) {
      Some(n) =>
        match pending {
          None => pending = Some(n)
          Some(hi) => {
            out.push(((hi << 4) | n).to_byte())
            pending = None
          }
        }
      None =>
        raise @model.InvalidSyntax(
          reason="invalid hex digit in PDF hex string",
          offset=self.pos - 1,
        )
    }
  }
  raise @model.InvalidSyntax(reason="unterminated hex string", offset=start)
}

///|
fn Lexer::read_token(self : Lexer) -> String {
  let start = self.pos
  while self.pos < self.limit {
    let b = self.bytes[self.pos]
    if @model.is_pdf_ws(b) || @model.is_pdf_delim(b) {
      break
    }
    self.pos += 1
  }
  let buf = StringBuilder()
  for i in start..<self.pos {
    buf.write_char(self.bytes[i].to_int().unsafe_to_char())
  }
  buf.to_string()
}

///|
fn parse_int64_token(tok : String) -> Int64? {
  let len = tok.length()
  if len == 0 {
    return None
  }
  let mut i = 0
  let mut neg = false
  let first = tok[0]
  if first == '-' {
    neg = true
    i = 1
  } else if first == '+' {
    i = 1
  }
  if i >= len {
    return None
  }
  let mut acc : Int64 = 0L
  while i < len {
    let ch = tok[i]
    if ch < '0' || ch > '9' {
      return None
    }
    let d = (ch.to_int() - '0'.to_int()).to_int64()
    if acc > (9223372036854775807L - d) / 10L {
      return None
    }
    acc = acc * 10L + d
    i += 1
  }
  Some(if neg { -acc } else { acc })
}

///|
fn parse_real_token(tok : String) -> Double? {
  let len = tok.length()
  if len == 0 {
    return None
  }
  let mut i = 0
  let mut neg = false
  let first = tok[0]
  if first == '-' {
    neg = true
    i = 1
  } else if first == '+' {
    i = 1
  }
  if i >= len {
    return None
  }
  let mut int_part = 0.0
  let mut frac_part = 0.0
  let mut frac_scale = 1.0
  let mut seen_dot = false
  let mut seen_digit = false
  while i < len {
    let ch = tok[i]
    if ch == '.' {
      if seen_dot {
        return None
      }
      seen_dot = true
    } else if ch >= '0' && ch <= '9' {
      seen_digit = true
      let d = (ch.to_int() - '0'.to_int()).to_double()
      if seen_dot {
        frac_scale = frac_scale * 0.1
        frac_part = frac_part + d * frac_scale
      } else {
        int_part = int_part * 10.0 + d
      }
    } else {
      return None
    }
    i += 1
  }
  if !seen_digit {
    return None
  }
  let value = int_part + frac_part
  Some(if neg { -value } else { value })
}

///|
fn Lexer::try_read_indirect_ref(
  self : Lexer,
  obj_num : Int64,
) -> @model.PdfObjRef? {
  if obj_num <= 0L || obj_num > 2147483647L {
    return None
  }
  let saved = self.pos
  self.skip_ws_and_comments()
  if self.pos >= self.limit || !is_digit(self.bytes[self.pos]) {
    self.pos = saved
    return None
  }
  let gen_tok = self.read_token()
  guard parse_int64_token(gen_tok) is Some(gen_num) &&
    gen_num >= 0L &&
    gen_num <= 65535L else {
    self.pos = saved
    return None
  }
  self.skip_ws_and_comments()
  if self.pos < self.limit && self.bytes[self.pos] == b'R' {
    let next_pos = self.pos + 1
    if next_pos >= self.limit || !is_regular_byte(self.bytes[next_pos]) {
      self.pos = next_pos
      return Some({ obj_num: obj_num.to_int(), gen_num: gen_num.to_int(), })
    }
  }
  self.pos = saved
  None
}

///|
fn Lexer::parse_value(
  self : Lexer,
  depth : Int32,
) -> @model.PdfValue raise @model.PdfError {
  if depth > self.max_depth {
    raise @model.BudgetExceeded(
      kind="pdf_parse_depth",
      actual=depth,
      limit=self.max_depth,
    )
  }
  self.skip_ws_and_comments()
  if self.pos >= self.limit {
    raise @model.InvalidSyntax(
      reason="unexpected end of input",
      offset=self.pos,
    )
  }
  let b = self.bytes[self.pos]
  if b == b'/' {
    return @model.Name(self.read_name())
  }
  if b == b'(' {
    return @model.Str(self.read_literal_string())
  }
  if b == b'<' {
    if self.pos + 1 < self.limit && self.bytes[self.pos + 1] == b'<' {
      return self.parse_dict(depth + 1)
    }
    return @model.Str(self.read_hex_string())
  }
  if b == b'[' {
    return self.parse_array(depth + 1)
  }
  let start = self.pos
  let tok = self.read_token()
  if tok.is_empty() {
    raise @model.InvalidSyntax(
      reason="unexpected delimiter byte \{b.to_int()}",
      offset=start,
    )
  }
  match tok {
    "null" => @model.Null
    "true" => @model.Bool(true)
    "false" => @model.Bool(false)
    _ =>
      match parse_int64_token(tok) {
        Some(n) =>
          match self.try_read_indirect_ref(n) {
            Some(r) => @model.Ref(r)
            None => @model.Int(n)
          }
        None =>
          match parse_real_token(tok) {
            Some(f) => @model.Real(f)
            None =>
              raise @model.InvalidSyntax(
                reason="unexpected token '\{tok}'",
                offset=start,
              )
          }
      }
  }
}

///|
fn Lexer::parse_array(
  self : Lexer,
  depth : Int32,
) -> @model.PdfValue raise @model.PdfError {
  let start = self.pos
  guard start < self.limit && self.bytes[start] == b'[' else {
    raise @model.InvalidSyntax(reason="expected '['", offset=start)
  }
  self.pos += 1
  let items : Array[@model.PdfValue] = []
  for ;; {
    self.skip_ws_and_comments()
    if self.pos >= self.limit {
      raise @model.InvalidSyntax(reason="unterminated array", offset=start)
    }
    if self.bytes[self.pos] == b']' {
      self.pos += 1
      return @model.Array(ReadOnlyArray::from_array(items))
    }
    items.push(self.parse_value(depth))
  }
}

///|
fn Lexer::parse_dict(
  self : Lexer,
  depth : Int32,
) -> @model.PdfValue raise @model.PdfError {
  let (entries, _, _) = self.parse_dict_with_span(depth)
  @model.Dict(entries)
}

///|
fn Lexer::parse_dict_with_span(
  self : Lexer,
  depth : Int32,
) -> (Array[(String, @model.PdfValue)], Int32, Int32) raise @model.PdfError {
  if depth > self.max_depth {
    raise @model.BudgetExceeded(
      kind="pdf_parse_depth",
      actual=depth,
      limit=self.max_depth,
    )
  }
  let start = self.pos
  guard start + 1 < self.limit &&
    self.bytes[start] == b'<' &&
    self.bytes[start + 1] == b'<' else {
    raise @model.InvalidSyntax(reason="expected '<<'", offset=start)
  }
  self.pos += 2
  let entries : Array[(String, @model.PdfValue)] = []
  for ;; {
    self.skip_ws_and_comments()
    if self.pos >= self.limit {
      raise @model.InvalidSyntax(reason="unterminated dictionary", offset=start)
    }
    if self.pos + 1 < self.limit &&
      self.bytes[self.pos] == b'>' &&
      self.bytes[self.pos + 1] == b'>' {
      self.pos += 2
      return (entries, start, self.pos)
    }
    let key = self.read_name()
    let val = self.parse_value(depth)
    entries.push((key, val))
  }
}

///|
/// Parse an indirect object starting at `offset` (byte position in `bytes`).
/// Returns `(obj_num, gen_num, value, raw_dict_span_opt)`.
/// Never decodes stream payloads; resolves indirect `/Length` via `resolve_length`.
fn parse_indirect_object_at(
  bytes : Bytes,
  offset : Int32,
  max_depth~ : Int32,
  metrics~ : @model.PdfOpenMetrics?,
  resolve_length~ : (@model.PdfObjRef) -> Int32?,
) -> (Int32, Int32, @model.PdfValue, (Int32, Int32)?) raise @model.PdfError {
  let lex = Lexer::new(bytes, start=offset, max_depth~, metrics~)
  lex.skip_ws_and_comments()
  let obj_start = lex.pos
  let obj_tok = lex.read_token()
  guard parse_int64_token(obj_tok) is Some(obj_num_64) &&
    obj_num_64 > 0L &&
    obj_num_64 <= 2147483647L else {
    raise @model.InvalidSyntax(
      reason="expected object number, got '\{obj_tok}'",
      offset=obj_start,
    )
  }
  lex.skip_ws_and_comments()
  let gen_start = lex.pos
  let gen_tok = lex.read_token()
  guard parse_int64_token(gen_tok) is Some(gen_num_64) &&
    gen_num_64 >= 0L &&
    gen_num_64 <= 65535L else {
    raise @model.InvalidSyntax(
      reason="expected generation number, got '\{gen_tok}'",
      offset=gen_start,
    )
  }
  lex.skip_ws_and_comments()
  let kw_start = lex.pos
  let kw = lex.read_token()
  guard kw == "obj" else {
    raise @model.InvalidSyntax(
      reason="expected 'obj' keyword, got '\{kw}'",
      offset=kw_start,
    )
  }
  lex.skip_ws_and_comments()
  let mut raw_dict_span : (Int32, Int32)? = None
  let value = if lex.pos + 1 < lex.limit &&
    lex.bytes[lex.pos] == b'<' &&
    lex.bytes[lex.pos + 1] == b'<' {
    let (entries, ds, de) = lex.parse_dict_with_span(1)
    raw_dict_span = Some((ds, de))
    lex.skip_ws_and_comments()
    if ascii_slice_eq(lex.bytes, lex.pos, b"stream") {
      let after_kw = lex.pos + 6
      let data_start = if after_kw + 1 < lex.limit &&
        lex.bytes[after_kw] == 0x0D &&
        lex.bytes[after_kw + 1] == 0x0A {
        after_kw + 2
      } else if after_kw < lex.limit &&
        (lex.bytes[after_kw] == 0x0A || lex.bytes[after_kw] == 0x0D) {
        after_kw + 1
      } else {
        raise @model.InvalidSyntax(
          reason="missing line ending after 'stream' keyword",
          offset=after_kw,
        )
      }
      let declared_len : Int32? = match
        @model.dict_entries_get(entries, "Length") {
        Some(@model.Int(n)) if n >= 0L && n <= 2147483647L => Some(n.to_int())
        Some(@model.Ref(r)) => resolve_length(r)
        _ => None
      }
      let (byte_len, after_endstream) = find_stream_bounds(
        bytes,
        data_start,
        lex.limit,
        declared_len,
      )
      lex.pos = after_endstream
      @model.Stream(
        dict=entries,
        raw_bytes=b"",
        byte_start=data_start,
        byte_len~,
      )
    } else {
      @model.Dict(entries)
    }
  } else {
    lex.parse_value(0)
  }
  lex.record_bytes(lex.pos - obj_start)
  match metrics {
    Some(m) => m.inc_parsed_objects()
    None => ()
  }
  (obj_num_64.to_int(), gen_num_64.to_int(), value, raw_dict_span)
}

///|
fn find_stream_bounds(
  bytes : Bytes,
  data_start : Int32,
  limit : Int32,
  declared_len : Int32?,
) -> (Int32, Int32) raise @model.PdfError {
  if declared_len is Some(len) {
    let end_pos = data_start + len
    if end_pos >= data_start && end_pos <= limit {
      let mut p = end_pos
      if p + 1 < limit && bytes[p] == 0x0D && bytes[p + 1] == 0x0A {
        p += 2
      } else if p < limit && (bytes[p] == 0x0A || bytes[p] == 0x0D) {
        p += 1
      }
      while p < limit && @model.is_pdf_ws(bytes[p]) {
        p += 1
      }
      if ascii_slice_eq(bytes, p, b"endstream") {
        return (len, p + 9)
      }
    }
  }
  // Fallback scan for 'endstream' when /Length is missing or off by trailing EOL.
  let marker = b"endstream"
  let mlen = marker.length()
  let mut i = data_start
  while i + mlen <= limit {
    if ascii_slice_eq(bytes, i, marker) {
      let mut len = i - data_start
      if len >= 2 && bytes[i - 2] == 0x0D && bytes[i - 1] == 0x0A {
        len -= 2
      } else if len >= 1 && (bytes[i - 1] == 0x0A || bytes[i - 1] == 0x0D) {
        len -= 1
      }
      return (len, i + mlen)
    }
    i += 1
  }
  raise @model.InvalidSyntax(
    reason="unterminated PDF stream (missing 'endstream')",
    offset=data_start,
  )
}
