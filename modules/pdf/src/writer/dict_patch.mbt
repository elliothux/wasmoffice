///|
/// Surgical byte-level PDF `/Page` dictionary patcher.
///
/// Preserves every unrelated key, value, indirect reference, string escape, float literal,
/// unknown extension key, and comment verbatim while updating or inserting `/Rotate`.

///|
priv struct DictScanner {
  bytes : Bytes
  mut pos : Int32
  limit : Int32
}

///|
fn DictScanner::skip_ws_and_comments(self : DictScanner) -> Unit {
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
fn DictScanner::read_name(self : DictScanner) -> String raise @model.PdfError {
  guard self.pos < self.limit && self.bytes[self.pos] == b'/' else {
    raise @model.InvalidSyntax(
      reason="expected '/' in page dictionary",
      offset=self.pos,
    )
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
          reason="truncated name hex escape",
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
            reason="invalid name hex escape",
            offset=self.pos,
          )
      }
    } else {
      out.push(b)
      self.pos += 1
    }
  }
  let sb = StringBuilder()
  for b in out {
    sb.write_char(b.to_int().unsafe_to_char())
  }
  sb.to_string()
}

///|
fn DictScanner::skip_literal_string(
  self : DictScanner,
) -> Unit raise @model.PdfError {
  let start = self.pos
  self.pos += 1
  let mut depth = 1
  while self.pos < self.limit && depth > 0 {
    let b = self.bytes[self.pos]
    self.pos += 1
    if b == b'\\' {
      if self.pos < self.limit {
        self.pos += 1
      }
    } else if b == b'(' {
      depth += 1
    } else if b == b')' {
      depth -= 1
    }
  }
  if depth != 0 {
    raise @model.InvalidSyntax(
      reason="unterminated literal string in dictionary",
      offset=start,
    )
  }
}

///|
fn DictScanner::skip_hex_string(
  self : DictScanner,
) -> Unit raise @model.PdfError {
  let start = self.pos
  self.pos += 1
  while self.pos < self.limit {
    let b = self.bytes[self.pos]
    self.pos += 1
    if b == b'>' {
      return
    }
  }
  raise @model.InvalidSyntax(
    reason="unterminated hex string in dictionary",
    offset=start,
  )
}

///|
fn DictScanner::read_token_raw(self : DictScanner) -> String {
  let start = self.pos
  while self.pos < self.limit {
    let b = self.bytes[self.pos]
    if @model.is_pdf_ws(b) || @model.is_pdf_delim(b) {
      break
    }
    self.pos += 1
  }
  let sb = StringBuilder()
  for i in start..<self.pos {
    sb.write_char(self.bytes[i].to_int().unsafe_to_char())
  }
  sb.to_string()
}

///|
fn is_nonneg_digits(s : String) -> Bool {
  if s.is_empty() {
    return false
  }
  for i in 0..<s.length() {
    if s[i] < '0' || s[i] > '9' {
      return false
    }
  }
  true
}

///|
fn DictScanner::skip_value(
  self : DictScanner,
  depth : Int32,
) -> Unit raise @model.PdfError {
  if depth > 64 {
    raise @model.BudgetExceeded(kind="pdf_dict_depth", actual=depth, limit=64)
  }
  self.skip_ws_and_comments()
  if self.pos >= self.limit {
    raise @model.InvalidSyntax(
      reason="unexpected end of dictionary value",
      offset=self.pos,
    )
  }
  let b = self.bytes[self.pos]
  if b == b'/' {
    ignore(self.read_name())
    return
  }
  if b == b'(' {
    self.skip_literal_string()
    return
  }
  if b == b'<' {
    if self.pos + 1 < self.limit && self.bytes[self.pos + 1] == b'<' {
      self.pos += 2
      for ;; {
        self.skip_ws_and_comments()
        if self.pos + 1 >= self.limit {
          raise @model.InvalidSyntax(
            reason="unterminated nested dictionary",
            offset=self.pos,
          )
        }
        if self.bytes[self.pos] == b'>' && self.bytes[self.pos + 1] == b'>' {
          self.pos += 2
          return
        }
        ignore(self.read_name())
        self.skip_value(depth + 1)
      }
    }
    self.skip_hex_string()
    return
  }
  if b == b'[' {
    self.pos += 1
    for ;; {
      self.skip_ws_and_comments()
      if self.pos >= self.limit {
        raise @model.InvalidSyntax(
          reason="unterminated array in dictionary",
          offset=self.pos,
        )
      }
      if self.bytes[self.pos] == b']' {
        self.pos += 1
        return
      }
      self.skip_value(depth + 1)
    }
  }
  let tok = self.read_token_raw()
  if tok.is_empty() {
    raise @model.InvalidSyntax(
      reason="unexpected delimiter in dictionary",
      offset=self.pos,
    )
  }
  // Consume optional `gen R` suffix when the first token is an object number.
  if is_nonneg_digits(tok) {
    let saved = self.pos
    self.skip_ws_and_comments()
    let gen_tok = self.read_token_raw()
    if is_nonneg_digits(gen_tok) {
      self.skip_ws_and_comments()
      if self.pos < self.limit && self.bytes[self.pos] == b'R' {
        let after = self.pos + 1
        if after >= self.limit ||
          @model.is_pdf_ws(self.bytes[after]) ||
          @model.is_pdf_delim(self.bytes[after]) {
          self.pos = after
          return
        }
      }
    }
    self.pos = saved
  }
}

///|
fn extract_type_name(bytes : Bytes, start : Int32, end : Int32) -> String? {
  let sc : DictScanner = { bytes, pos: start, limit: end, }
  sc.skip_ws_and_comments()
  if sc.pos >= sc.limit || bytes[sc.pos] != b'/' {
    return None
  }
  Some(sc.read_name()) catch {
    _ => None
  }
}

///|
fn append_ascii(out : Array[Byte], s : String) -> Unit {
  for i in 0..<s.length() {
    out.push(s[i].to_int().to_byte())
  }
}

///|
fn append_slice(
  out : Array[Byte],
  src : Bytes,
  start : Int32,
  end : Int32,
) -> Unit {
  for i in start..<end {
    out.push(src[i])
  }
}

///|
/// Verify `raw_dict` is a valid PDF dictionary and return a new raw dictionary
/// preserving every unrelated entry verbatim while removing `remove_keys` and
/// appending `append_raw` key/value pairs (formatted without outer `<< >>`).
pub fn patch_dict_raw(
  raw_dict : Bytes,
  obj_ref : @model.PdfObjRef,
  remove_keys : Array[String],
  append_raw : String,
  require_type? : String,
) -> Bytes raise @model.PdfError {
  let sc : DictScanner = { bytes: raw_dict, pos: 0, limit: raw_dict.length(), }
  sc.skip_ws_and_comments()
  guard sc.pos + 1 < sc.limit &&
    raw_dict[sc.pos] == b'<' &&
    raw_dict[sc.pos + 1] == b'<' else {
    raise @model.InvalidObject(
      obj_num=obj_ref.obj_num,
      gen_num=obj_ref.gen_num,
      reason="target object does not begin with '<<'",
    )
  }
  let inner_start = sc.pos + 2
  sc.pos = inner_start
  let mut matched_type = false
  let remove_ranges : Array[(Int32, Int32)] = []
  let mut close_pos = -1
  for ;; {
    let before_ws = sc.pos
    sc.skip_ws_and_comments()
    if sc.pos + 1 >= sc.limit {
      raise @model.InvalidObject(
        obj_num=obj_ref.obj_num,
        gen_num=obj_ref.gen_num,
        reason="unterminated PDF dictionary",
      )
    }
    if raw_dict[sc.pos] == b'>' && raw_dict[sc.pos + 1] == b'>' {
      close_pos = sc.pos
      break
    }
    let key = sc.read_name()
    let val_start = sc.pos
    sc.skip_value(1)
    let val_end = sc.pos
    if require_type is Some(expected_type) && key == "Type" {
      if extract_type_name(raw_dict, val_start, val_end) == Some(expected_type) {
        matched_type = true
      } else {
        raise @model.InvalidObject(
          obj_num=obj_ref.obj_num,
          gen_num=obj_ref.gen_num,
          reason="target object is not /Type /\{expected_type}",
        )
      }
    }
    let mut should_remove = false
    for rk in remove_keys {
      if key == rk {
        should_remove = true
        break
      }
    }
    if should_remove {
      remove_ranges.push((before_ws, val_end))
    }
  }
  if require_type is Some(expected_type) {
    guard matched_type else {
      raise @model.InvalidObject(
        obj_num=obj_ref.obj_num,
        gen_num=obj_ref.gen_num,
        reason="target object is missing /Type /\{expected_type}",
      )
    }
  }
  let out : Array[Byte] = Array(
    capacity=raw_dict.length() + append_raw.length() + 8,
  )
  append_ascii(out, "<<")
  let mut cursor = inner_start
  for rng in remove_ranges {
    let (rs, re) = rng
    if rs > cursor {
      append_slice(out, raw_dict, cursor, rs)
    }
    cursor = re
  }
  if close_pos > cursor {
    append_slice(out, raw_dict, cursor, close_pos)
  }
  if !append_raw.is_empty() {
    if out.length() > 2 && !@model.is_pdf_ws(out[out.length() - 1]) {
      out.push(b' ')
    }
    append_ascii(out, append_raw)
  }
  if out.length() > 2 && !@model.is_pdf_ws(out[out.length() - 1]) {
    out.push(b' ')
  }
  append_ascii(out, ">>")
  Bytes::from_array(out[:])
}

///|
/// Verify `raw_dict` is a valid `/Type /Page` dictionary and return a new raw dictionary
/// preserving every unrelated entry verbatim while updating or inserting `/Rotate <deg>`.
pub fn patch_page_dict_rotate(
  raw_dict : Bytes,
  obj_ref : @model.PdfObjRef,
  new_rotation : Int32,
) -> Bytes raise @model.PdfError {
  let norm = @model.normalize_rotation(new_rotation)
  patch_dict_raw(
    raw_dict,
    obj_ref,
    ["Rotate"],
    "/Rotate \{norm}",
    require_type="Page",
  )
}
