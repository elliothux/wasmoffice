///|
/// PDF content stream tokenizer, graphics-state CTM tracker, byte-preserving
/// physical text stripper, inline image (`BI..ID..EI`) skipper, and `Do` site recorder
/// for irreversible physical redaction (`OP-PDF-004`).

///|
priv struct Mat6 {
  a : Double
  b : Double
  c : Double
  d : Double
  e : Double
  f : Double
}

///|
fn Mat6::identity() -> Mat6 {
  { a: 1.0, b: 0.0, c: 0.0, d: 1.0, e: 0.0, f: 0.0, }
}

///|
fn Mat6::mul(self : Mat6, rhs : Mat6) -> Mat6 {
  {
    a: self.a * rhs.a + self.b * rhs.c,
    b: self.a * rhs.b + self.b * rhs.d,
    c: self.c * rhs.a + self.d * rhs.c,
    d: self.c * rhs.b + self.d * rhs.d,
    e: self.e * rhs.a + self.f * rhs.c + rhs.e,
    f: self.e * rhs.b + self.f * rhs.d + rhs.f,
  }
}

///|
fn Mat6::apply(self : Mat6, x : Double, y : Double) -> (Double, Double) {
  (self.a * x + self.c * y + self.e, self.b * x + self.d * y + self.f)
}

///|
fn Mat6::invert(self : Mat6) -> Mat6? {
  let det = self.a * self.d - self.b * self.c
  if det.abs() < 1.0e-12 {
    return None
  }
  let inv = 1.0 / det
  Some({
    a: self.d * inv,
    b: -self.b * inv,
    c: -self.c * inv,
    d: self.a * inv,
    e: (self.c * self.f - self.d * self.e) * inv,
    f: (self.b * self.e - self.a * self.f) * inv,
  })
}

///|
fn mat6_from_pdf_value(val : @model.PdfValue?) -> Mat6 {
  guard val is Some(@model.Array(items)) && items.length() == 6 else {
    return Mat6::identity()
  }
  match
    (
      items[0].as_number(),
      items[1].as_number(),
      items[2].as_number(),
      items[3].as_number(),
      items[4].as_number(),
      items[5].as_number(),
    ) {
    (Some(a), Some(b), Some(c), Some(d), Some(e), Some(f)) =>
      { a, b, c, d, e, f, }
    _ => Mat6::identity()
  }
}

///|
priv enum CToken {
  Num(Double, Bool) // (value, is_int)
  BoolTok(Bool)
  NullTok
  NameTok(String)
  StrTok(Bytes)
  ArrTok(Array[CToken])
  DictTok(Array[(String, CToken)])
  InlineImageTok(Bytes)
  OpTok(String)
}

///|
priv struct DoSite {
  site_idx : Int32
  name : String
  ctm : Mat6
}

///|
priv enum CStmt {
  Raw(Bytes)
  DoCall(site_idx~ : Int32, name~ : String, prefix_ops~ : Bytes)
}

///|
priv struct ContentRedactResult {
  stmts : Array[CStmt]
  boxes : Array[@model.PdfRect]
  do_sites : Array[DoSite]
  text_changed : Bool
  end_ctm : Mat6
  end_ctm_stack : Array[Mat6]
}

///|
fn decode_content_literal(bytes : Bytes, pos_ref : Ref[Int32]) -> Bytes {
  let n = bytes.length()
  let mut p = pos_ref.val + 1
  let out : Array[Byte] = []
  let mut depth = 1
  while p < n && depth > 0 {
    let b = bytes[p]
    p += 1
    if b == b'\\' {
      if p >= n {
        break
      }
      let esc = bytes[p]
      p += 1
      match esc {
        b'n' => out.push(0x0A)
        b'r' => out.push(0x0D)
        b't' => out.push(0x09)
        b'b' => out.push(0x08)
        b'f' => out.push(0x0C)
        b'(' => out.push(b'(')
        b')' => out.push(b')')
        b'\\' => out.push(b'\\')
        0x0D => if p < n && bytes[p] == 0x0A { p += 1 }
        0x0A => ()
        c if c >= b'0' && c <= b'7' => {
          let mut val = (c - b'0').to_int()
          let mut cnt = 1
          while cnt < 3 && p < n {
            let d = bytes[p]
            if d >= b'0' && d <= b'7' {
              val = (val << 3) + (d - b'0').to_int()
              p += 1
              cnt += 1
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
      if p < n && bytes[p] == 0x0A {
        p += 1
      }
      out.push(0x0A)
    } else {
      out.push(b)
    }
  }
  pos_ref.val = p
  Bytes::from_array(out[:])
}

///|
fn decode_content_hex(bytes : Bytes, pos_ref : Ref[Int32]) -> Bytes {
  let n = bytes.length()
  let mut p = pos_ref.val + 1
  let out : Array[Byte] = []
  let mut pending : Int32? = None
  while p < n {
    let b = bytes[p]
    p += 1
    if b == b'>' {
      break
    }
    if @model.is_pdf_ws(b) {
      continue
    }
    if @model.pdf_hex_nibble(b) is Some(nib) {
      match pending {
        None => pending = Some(nib)
        Some(hi) => {
          out.push(((hi << 4) | nib).to_byte())
          pending = None
        }
      }
    }
  }
  if pending is Some(hi) {
    out.push((hi << 4).to_byte())
  }
  pos_ref.val = p
  Bytes::from_array(out[:])
}

///|
fn read_content_name(bytes : Bytes, pos_ref : Ref[Int32]) -> String {
  let n = bytes.length()
  let mut p = pos_ref.val + 1
  let out : Array[Byte] = []
  while p < n {
    let b = bytes[p]
    if @model.is_pdf_ws(b) || @model.is_pdf_delim(b) {
      break
    }
    if b == b'#' && p + 2 < n {
      match
        (
          @model.pdf_hex_nibble(bytes[p + 1]),
          @model.pdf_hex_nibble(bytes[p + 2]),
        ) {
        (Some(hi), Some(lo)) => {
          out.push(((hi << 4) | lo).to_byte())
          p += 3
          continue
        }
        _ => ()
      }
    }
    out.push(b)
    p += 1
  }
  pos_ref.val = p
  let sb = StringBuilder()
  for b in out {
    sb.write_char(b.to_int().unsafe_to_char())
  }
  sb.to_string()
}

///|
fn parse_simple_num(tok : String) -> (Double, Bool)? {
  let len = tok.length()
  if len == 0 {
    return None
  }
  let mut i = 0
  let mut neg = false
  if tok[0] == '-' {
    neg = true
    i = 1
  } else if tok[0] == '+' {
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
  let v = int_part + frac_part
  Some((if neg { -v } else { v }, !seen_dot))
}

///|
fn skip_cws(bytes : Bytes, pos_ref : Ref[Int32]) -> Unit {
  let n = bytes.length()
  while pos_ref.val < n {
    let b = bytes[pos_ref.val]
    if @model.is_pdf_ws(b) {
      pos_ref.val += 1
    } else if b == b'%' {
      pos_ref.val += 1
      while pos_ref.val < n {
        let c = bytes[pos_ref.val]
        pos_ref.val += 1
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
fn is_ei_marker_at(bytes : Bytes, p : Int32, n : Int32) -> Bool {
  p + 1 < n &&
  bytes[p] == b'E' &&
  bytes[p + 1] == b'I' &&
  (
    p + 2 >= n ||
    @model.is_pdf_ws(bytes[p + 2]) ||
    @model.is_pdf_delim(bytes[p + 2])
  )
}

///|
fn find_ei_with_expected_len(
  bytes : Bytes,
  start : Int32,
  expected_len : Int64,
  n : Int32,
) -> Int32? {
  if expected_len < 0L || expected_len > (n - start).to_int64() {
    return None
  }
  let mut p = start + expected_len.to_int()
  let mut skipped = 0
  while p < n && skipped <= 4 && @model.is_pdf_ws(bytes[p]) {
    p += 1
    skipped += 1
  }
  if is_ei_marker_at(bytes, p, n) {
    Some(p + 2)
  } else {
    None
  }
}

///|
fn read_inline_image(
  bytes : Bytes,
  bi_start : Int32,
  pos_ref : Ref[Int32],
  depth : Int32,
) -> CToken {
  let n = bytes.length()
  let mut w : Int32? = None
  let mut h : Int32? = None
  let mut bpc = 8
  let mut cs_comps : Int32? = None
  let mut is_mask = false
  let mut has_filter = false
  let mut pending_key : String? = None
  let mut iters = 0
  while pos_ref.val < n && iters < 256 {
    iters += 1
    guard read_ctoken(bytes, pos_ref, depth + 1) is Some(tok) else { break }
    if tok is OpTok("ID") {
      break
    }
    match pending_key {
      None => if tok is NameTok(k) { pending_key = Some(k) }
      Some(k) => {
        match k {
          "W" | "Width" =>
            if tok is Num(v, _) && v > 0.0 {
              w = Some(v.round().to_int())
            }
          "H" | "Height" =>
            if tok is Num(v, _) && v > 0.0 {
              h = Some(v.round().to_int())
            }
          "BPC" | "BitsPerComponent" =>
            if tok is Num(v, _) && v > 0.0 {
              bpc = v.round().to_int()
            }
          "CS" | "ColorSpace" =>
            if tok is NameTok(cs) {
              cs_comps = match cs {
                "G" | "DeviceGray" => Some(1)
                "RGB" | "DeviceRGB" => Some(3)
                "CMYK" | "DeviceCMYK" => Some(4)
                _ => None
              }
            }
          "IM" | "ImageMask" => if tok is BoolTok(flag) { is_mask = flag }
          "F" | "Filter" => has_filter = true
          _ => ()
        }
        pending_key = None
      }
    }
  }
  // Skip the single whitespace delimiter required after `ID`.
  let cr_before_lf = pos_ref.val + 1 < n &&
    bytes[pos_ref.val] == 0x0D &&
    bytes[pos_ref.val + 1] == 0x0A
  if pos_ref.val < n && @model.is_pdf_ws(bytes[pos_ref.val]) {
    pos_ref.val += 1
  }
  let data_start = pos_ref.val
  let mut ei_end : Int32? = None
  if !has_filter && w is Some(wv) && h is Some(hv) && wv > 0 && hv > 0 {
    let eff_pair : (Int32, Int32)? = if is_mask {
      Some((1, 1))
    } else if cs_comps is Some(cc) {
      Some((cc, if bpc > 0 { bpc } else { 8 }))
    } else {
      None
    }
    if eff_pair is Some((comps, eff_bpc)) {
      let row_bytes = (
          wv.to_int64() * comps.to_int64() * eff_bpc.to_int64() + 7L
        ) /
        8L
      let expected_len = row_bytes * hv.to_int64()
      ei_end = find_ei_with_expected_len(bytes, data_start, expected_len, n)
      if ei_end is None && cr_before_lf {
        ei_end = find_ei_with_expected_len(
          bytes,
          data_start + 1,
          expected_len,
          n,
        )
      }
    }
  }
  let final_end = match ei_end {
    Some(e) => e
    None => {
      let mut found = n
      let mut p = data_start
      while p + 1 < n {
        if (p == data_start || @model.is_pdf_ws(bytes[p - 1])) &&
          is_ei_marker_at(bytes, p, n) {
          found = p + 2
          break
        }
        p += 1
      }
      found
    }
  }
  pos_ref.val = final_end
  let raw = if bi_start >= 0 && final_end <= n && final_end >= bi_start {
    Bytes::from_iter(bytes[bi_start:final_end].iter())
  } else {
    b""
  }
  InlineImageTok(raw)
}

///|
fn read_ctoken(bytes : Bytes, pos_ref : Ref[Int32], depth : Int32) -> CToken? {
  if depth > 32 {
    return None
  }
  skip_cws(bytes, pos_ref)
  let n = bytes.length()
  if pos_ref.val >= n {
    return None
  }
  let b = bytes[pos_ref.val]
  if b == b'(' {
    return Some(StrTok(decode_content_literal(bytes, pos_ref)))
  }
  if b == b'/' {
    return Some(NameTok(read_content_name(bytes, pos_ref)))
  }
  if b == b'<' {
    if pos_ref.val + 1 < n && bytes[pos_ref.val + 1] == b'<' {
      pos_ref.val += 2
      let entries : Array[(String, CToken)] = []
      for ;; {
        skip_cws(bytes, pos_ref)
        if pos_ref.val + 1 >= n ||
          (bytes[pos_ref.val] == b'>' && bytes[pos_ref.val + 1] == b'>') {
          if pos_ref.val + 1 < n {
            pos_ref.val += 2
          }
          return Some(DictTok(entries))
        }
        if bytes[pos_ref.val] == b'/' {
          let k = read_content_name(bytes, pos_ref)
          if read_ctoken(bytes, pos_ref, depth + 1) is Some(v) {
            entries.push((k, v))
          } else {
            return Some(DictTok(entries))
          }
        } else {
          pos_ref.val += 1
        }
      }
    }
    return Some(StrTok(decode_content_hex(bytes, pos_ref)))
  }
  if b == b'[' {
    pos_ref.val += 1
    let items : Array[CToken] = []
    for ;; {
      skip_cws(bytes, pos_ref)
      if pos_ref.val >= n {
        return Some(ArrTok(items))
      }
      if bytes[pos_ref.val] == b']' {
        pos_ref.val += 1
        return Some(ArrTok(items))
      }
      if read_ctoken(bytes, pos_ref, depth + 1) is Some(item) {
        items.push(item)
      } else {
        return Some(ArrTok(items))
      }
    }
  }
  if b == b')' || b == b'>' || b == b']' || b == b'{' || b == b'}' {
    pos_ref.val += 1
    return read_ctoken(bytes, pos_ref, depth + 1)
  }
  let start = pos_ref.val
  while pos_ref.val < n {
    let c = bytes[pos_ref.val]
    if @model.is_pdf_ws(c) || @model.is_pdf_delim(c) {
      break
    }
    pos_ref.val += 1
  }
  let sb = StringBuilder()
  for i in start..<pos_ref.val {
    sb.write_char(bytes[i].to_int().unsafe_to_char())
  }
  let tok = sb.to_string()
  if tok.is_empty() {
    pos_ref.val += 1
    return None
  }
  match tok {
    "BI" => Some(read_inline_image(bytes, start, pos_ref, depth))
    "true" => Some(BoolTok(true))
    "false" => Some(BoolTok(false))
    "null" => Some(NullTok)
    _ =>
      match parse_simple_num(tok) {
        Some((v, is_int)) => Some(Num(v, is_int))
        None => Some(OpTok(tok))
      }
  }
}

///|
fn serialize_ctoken(tok : CToken) -> String {
  match tok {
    Num(v, is_int) =>
      if is_int && v >= -2147483647.0 && v <= 2147483647.0 {
        v.round().to_int().to_string()
      } else {
        @model.format_pdf_num(v)
      }
    BoolTok(true) => "true"
    BoolTok(false) => "false"
    NullTok => "null"
    NameTok(s) => @model.format_pdf_name(s)
    StrTok(b) => @model.serialize_pdf_value(@model.Str(b))
    ArrTok(items) => {
      let sb = StringBuilder()
      sb.write_char('[')
      for i in 0..<items.length() {
        if i > 0 {
          sb.write_char(' ')
        }
        sb.write_string(serialize_ctoken(items[i]))
      }
      sb.write_char(']')
      sb.to_string()
    }
    DictTok(entries) => {
      let sb = StringBuilder()
      sb.write_string("<<")
      for pair in entries {
        sb.write_char(' ')
        sb.write_string(@model.format_pdf_name(pair.0))
        sb.write_char(' ')
        sb.write_string(serialize_ctoken(pair.1))
      }
      sb.write_string(" >>")
      sb.to_string()
    }
    InlineImageTok(_) => ""
    OpTok(op) => op
  }
}
