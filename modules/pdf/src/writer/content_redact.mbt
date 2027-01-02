///|
fn find_all_matches(
  haystack : String,
  needle : String,
) -> Array[(Int32, Int32)] {
  let out : Array[(Int32, Int32)] = []
  let hl = haystack.length()
  let nl = needle.length()
  if nl == 0 || nl > hl {
    return out
  }
  let mut i = 0
  while i <= hl - nl {
    let mut matched = true
    for j in 0..<nl {
      if haystack[i + j] != needle[j] {
        matched = false
        break
      }
    }
    if matched {
      out.push((i, i + nl))
      i += nl
    } else {
      i += 1
    }
  }
  out
}

///|
/// Remove every occurrence of any secret in `secrets` from `text`.
/// Returns `(cleaned_text, matched_any)`.
pub fn strip_secrets_from_string(
  text : String,
  secrets : Array[String],
) -> (String, Bool) {
  let mut cur = text
  let mut changed = false
  let mut guard_iters = 0
  while guard_iters < 8 {
    guard_iters += 1
    let mut round_changed = false
    for secret in secrets {
      if secret.is_empty() {
        continue
      }
      let matches = find_all_matches(cur, secret)
      if !matches.is_empty() {
        round_changed = true
        changed = true
        let sb = StringBuilder()
        let mut cursor = 0
        for m in matches {
          let (ms, me) = m
          if ms > cursor {
            sb.write_string(cur[cursor:ms].to_owned())
          }
          cursor = me
        }
        if cursor < cur.length() {
          sb.write_string(cur[cursor:cur.length()].to_owned())
        }
        cur = sb.to_string()
      }
    }
    if !round_changed {
      break
    }
  }
  (cur, changed)
}

///|
priv struct ByteCharSpan {
  u_start : Int32
  u_end : Int32
  b_start : Int32
  b_end : Int32
}

///|
/// Decode PDF string bytes into a `String` while recording exact original byte spans
/// for every decoded character so surviving single-byte non-ASCII glyphs (e.g. WinAnsi `0xE9`)
/// and UTF-16BE / UTF-8 sequences are preserved byte-for-byte.
fn decode_pdf_bytes_with_spans(
  b : Bytes,
) -> (String, Array[ByteCharSpan], Bool) {
  let n = b.length()
  let sb = StringBuilder()
  let spans : Array[ByteCharSpan] = []
  let mut u_pos = 0
  if n >= 2 && b[0] == 0xFE && b[1] == 0xFF {
    let mut i = 2
    while i + 1 < n {
      let cu = (b[i].to_int() << 8) | b[i + 1].to_int()
      if cu >= 0xD800 && cu <= 0xDBFF && i + 3 < n {
        let lo = (b[i + 2].to_int() << 8) | b[i + 3].to_int()
        if lo >= 0xDC00 && lo <= 0xDFFF {
          let cp = 0x10000 + ((cu - 0xD800) << 10) + (lo - 0xDC00)
          sb.write_char(cp.unsafe_to_char())
          spans.push({
            u_start: u_pos,
            u_end: u_pos + 2,
            b_start: i,
            b_end: i + 4,
          })
          u_pos += 2
          i += 4
          continue
        }
      }
      sb.write_char(cu.unsafe_to_char())
      spans.push({ u_start: u_pos, u_end: u_pos + 1, b_start: i, b_end: i + 2, })
      u_pos += 1
      i += 2
    }
    return (sb.to_string(), spans, true)
  }
  let mut i = 0
  while i < n {
    let c = b[i].to_int()
    if c < 0x80 {
      sb.write_char(c.unsafe_to_char())
      spans.push({ u_start: u_pos, u_end: u_pos + 1, b_start: i, b_end: i + 1, })
      u_pos += 1
      i += 1
    } else if c >= 0xC2 &&
      c <= 0xDF &&
      i + 1 < n &&
      (b[i + 1].to_int() & 0xC0) == 0x80 {
      let cp = ((c & 0x1F) << 6) | (b[i + 1].to_int() & 0x3F)
      sb.write_char(cp.unsafe_to_char())
      spans.push({ u_start: u_pos, u_end: u_pos + 1, b_start: i, b_end: i + 2, })
      u_pos += 1
      i += 2
    } else if c >= 0xE0 &&
      c <= 0xEF &&
      i + 2 < n &&
      (b[i + 1].to_int() & 0xC0) == 0x80 &&
      (b[i + 2].to_int() & 0xC0) == 0x80 {
      let cp = ((c & 0x0F) << 12) |
        ((b[i + 1].to_int() & 0x3F) << 6) |
        (b[i + 2].to_int() & 0x3F)
      sb.write_char(cp.unsafe_to_char())
      spans.push({ u_start: u_pos, u_end: u_pos + 1, b_start: i, b_end: i + 3, })
      u_pos += 1
      i += 3
    } else if c >= 0xF0 &&
      c <= 0xF4 &&
      i + 3 < n &&
      (b[i + 1].to_int() & 0xC0) == 0x80 &&
      (b[i + 2].to_int() & 0xC0) == 0x80 &&
      (b[i + 3].to_int() & 0xC0) == 0x80 {
      let cp = ((c & 0x07) << 18) |
        ((b[i + 1].to_int() & 0x3F) << 12) |
        ((b[i + 2].to_int() & 0x3F) << 6) |
        (b[i + 3].to_int() & 0x3F)
      sb.write_char(cp.unsafe_to_char())
      spans.push({ u_start: u_pos, u_end: u_pos + 2, b_start: i, b_end: i + 4, })
      u_pos += 2
      i += 4
    } else {
      sb.write_char(c.unsafe_to_char())
      spans.push({ u_start: u_pos, u_end: u_pos + 1, b_start: i, b_end: i + 1, })
      u_pos += 1
      i += 1
    }
  }
  (sb.to_string(), spans, false)
}

///|
fn strip_secrets_from_pdf_bytes(
  raw : Bytes,
  secrets : Array[String],
) -> (Bytes, Bool, Int32) {
  let (orig_text, _, _) = decode_pdf_bytes_with_spans(raw)
  let orig_len = orig_text.length()
  let mut cur = raw
  let mut changed = false
  let mut iters = 0
  while iters < 8 {
    iters += 1
    let (text, spans, has_bom) = decode_pdf_bytes_with_spans(cur)
    let masked : Array[Bool] = Array::make(text.length(), false)
    let mut round_changed = false
    for secret in secrets {
      if secret.is_empty() {
        continue
      }
      for m in find_all_matches(text, secret) {
        round_changed = true
        changed = true
        for k in m.0..<m.1 {
          masked[k] = true
        }
      }
    }
    if !round_changed {
      break
    }
    let out : Array[Byte] = []
    if has_bom {
      out.push(0xFE)
      out.push(0xFF)
    }
    let mut kept_any = false
    for sp in spans {
      let mut drop = false
      for k in sp.u_start..<sp.u_end {
        if masked[k] {
          drop = true
          break
        }
      }
      if !drop {
        kept_any = true
        for bi in sp.b_start..<sp.b_end {
          out.push(cur[bi])
        }
      }
    }
    cur = if kept_any { Bytes::from_array(out[:]) } else { b"" }
    if cur.is_empty() {
      break
    }
  }
  (cur, changed, orig_len)
}

///|
fn compute_text_bbox(
  ctm : Mat6,
  tm : Mat6,
  font_size : Double,
  text_len : Int32,
) -> @model.PdfRect {
  let combined = tm.mul(ctm)
  let w_local = (text_len.to_double() * font_size * 0.6).max(font_size.max(8.0))
  let y_bot = -0.25 * font_size.max(10.0)
  let y_top = 1.0 * font_size.max(10.0)
  let (x0, y0) = combined.apply(0.0, y_bot)
  let (x1, y1) = combined.apply(w_local, y_bot)
  let (x2, y2) = combined.apply(w_local, y_top)
  let (x3, y3) = combined.apply(0.0, y_top)
  let minx = x0.min(x1).min(x2).min(x3)
  let maxx = x0.max(x1).max(x2).max(x3)
  let miny = y0.min(y1).min(y2).min(y3)
  let maxy = y0.max(y1).max(y2).max(y3)
  { llx: minx, lly: miny, urx: maxx, ury: maxy, }
}

///|
priv struct TjRange {
  item_idx : Int32
  start_u : Int32
  raw : Bytes
  spans : Array[ByteCharSpan]
  has_bom : Bool
}

///|
fn scrub_tj_array(
  items : Array[CToken],
  secrets : Array[String],
) -> (Array[CToken], Bool, Int32) {
  let full_sb = StringBuilder()
  let ranges : Array[TjRange] = []
  let mut total_len = 0
  for i in 0..<items.length() {
    if items[i] is StrTok(b) {
      let (s, spans, has_bom) = decode_pdf_bytes_with_spans(b)
      let start_u = total_len
      full_sb.write_string(s)
      total_len += s.length()
      ranges.push({ item_idx: i, start_u, raw: b, spans, has_bom, })
    }
  }
  let full = full_sb.to_string()
  let masked : Array[Bool] = Array::make(full.length(), false)
  let mut matched = false
  let mut iters = 0
  while iters < 8 {
    iters += 1
    let compact_sb = StringBuilder()
    let compact_to_orig : Array[Int32] = []
    for k in 0..<full.length() {
      if !masked[k] {
        compact_sb.write_char(full[k].to_int().unsafe_to_char())
        compact_to_orig.push(k)
      }
    }
    let compact = compact_sb.to_string()
    let mut round_changed = false
    for secret in secrets {
      if secret.is_empty() {
        continue
      }
      for m in find_all_matches(compact, secret) {
        round_changed = true
        matched = true
        for k in m.0..<m.1 {
          masked[compact_to_orig[k]] = true
        }
      }
    }
    if !round_changed {
      break
    }
  }
  if !matched {
    return (items, false, full.length())
  }
  let out : Array[CToken] = []
  let mut r_idx = 0
  for i in 0..<items.length() {
    if r_idx < ranges.length() && ranges[r_idx].item_idx == i {
      let r = ranges[r_idx]
      r_idx += 1
      let buf : Array[Byte] = []
      if r.has_bom {
        buf.push(0xFE)
        buf.push(0xFF)
      }
      let mut kept_any = false
      for sp in r.spans {
        let mut drop = false
        for k in sp.u_start..<sp.u_end {
          if masked[r.start_u + k] {
            drop = true
            break
          }
        }
        if !drop {
          kept_any = true
          for bi in sp.b_start..<sp.b_end {
            buf.push(r.raw[bi])
          }
        }
      }
      if kept_any {
        out.push(StrTok(Bytes::from_array(buf[:])))
      }
    } else {
      out.push(items[i])
    }
  }
  (out, true, full.length())
}

///|
fn serialize_ops_prefix(ops : Array[CToken]) -> Bytes {
  if ops.is_empty() {
    return b""
  }
  let sb = StringBuilder()
  for t in ops {
    sb.write_string(serialize_ctoken(t))
    sb.write_char(' ')
  }
  let s = sb.to_string()
  let out : Array[Byte] = Array(capacity=s.length())
  append_ascii(out, s)
  Bytes::from_array(out[:])
}

///|
fn serialize_stmt_bytes(ops : Array[CToken], op_name : String) -> Bytes {
  let sb = StringBuilder()
  for t in ops {
    sb.write_string(serialize_ctoken(t))
    sb.write_char(' ')
  }
  sb.write_string(op_name)
  let s = sb.to_string()
  let out : Array[Byte] = Array(capacity=s.length())
  append_ascii(out, s)
  Bytes::from_array(out[:])
}

///|
fn assemble_content_stream(
  stmts : Array[CStmt],
  do_renames : Map[Int32, String],
) -> Bytes {
  let out : Array[Byte] = []
  for i in 0..<stmts.length() {
    if i > 0 {
      out.push(0x0A)
    }
    match stmts[i] {
      Raw(b) => append_bytes(out, b)
      DoCall(site_idx~, name~, prefix_ops~) => {
        append_bytes(out, prefix_ops)
        let eff_name = match do_renames.get(site_idx) {
          Some(n) => n
          None => name
        }
        append_ascii(out, "\{@model.format_pdf_name(eff_name)} Do")
      }
    }
  }
  Bytes::from_array(out[:])
}

///|
fn redact_content_stream_ex(
  decoded : Bytes,
  secrets : Array[String],
  ctm_in~ : Mat6 = Mat6::identity(),
  ctm_stack_in~ : Array[Mat6] = [],
) -> ContentRedactResult {
  let pos_ref : Ref[Int32] = { val: 0, }
  let operands : Array[CToken] = []
  let stmts : Array[CStmt] = []
  let boxes : Array[@model.PdfRect] = []
  let do_sites : Array[DoSite] = []
  let mut text_changed = false
  let ctm_stack : Array[Mat6] = ctm_stack_in.copy()
  let mut ctm = ctm_in
  let mut tm = Mat6::identity()
  let mut tlm = Mat6::identity()
  let mut font_size = 12.0
  let mut leading = 14.0
  let has_secrets = !secrets.is_empty()
  for ;; {
    guard read_ctoken(decoded, pos_ref, 0) is Some(tok) else { break }
    match tok {
      InlineImageTok(raw) => {
        if !raw.is_empty() {
          stmts.push(Raw(raw))
        }
        operands.clear()
      }
      OpTok(op) => {
        match op {
          "q" => {
            ctm_stack.push(ctm)
            stmts.push(Raw(serialize_stmt_bytes(operands, op)))
          }
          "Q" => {
            if ctm_stack.pop() is Some(prev) {
              ctm = prev
            }
            stmts.push(Raw(serialize_stmt_bytes(operands, op)))
          }
          "cm" if operands.length() >= 6 => {
            let n = operands.length()
            if operands[n - 6] is Num(a, _) &&
              operands[n - 5] is Num(b, _) &&
              operands[n - 4] is Num(c, _) &&
              operands[n - 3] is Num(d, _) &&
              operands[n - 2] is Num(e, _) &&
              operands[n - 1] is Num(f, _) {
              ctm = Mat6::{ a, b, c, d, e, f, }.mul(ctm)
            }
            stmts.push(Raw(serialize_stmt_bytes(operands, op)))
          }
          "Do" if operands.length() >= 1 => {
            let n = operands.length()
            if operands[n - 1] is NameTok(xname) {
              let site_idx = do_sites.length()
              do_sites.push({ site_idx, name: xname, ctm, })
              let prefix : Array[CToken] = []
              for k in 0..<(n - 1) {
                prefix.push(operands[k])
              }
              stmts.push(
                DoCall(
                  site_idx~,
                  name=xname,
                  prefix_ops=serialize_ops_prefix(prefix),
                ),
              )
            } else {
              stmts.push(Raw(serialize_stmt_bytes(operands, op)))
            }
          }
          "BT" => {
            tm = Mat6::identity()
            tlm = Mat6::identity()
            stmts.push(Raw(serialize_stmt_bytes(operands, op)))
          }
          "Tf" if operands.length() >= 2 => {
            if operands[operands.length() - 1] is Num(fs, _) {
              font_size = fs.abs().max(1.0)
            }
            stmts.push(Raw(serialize_stmt_bytes(operands, op)))
          }
          "TL" if operands.length() >= 1 => {
            if operands[operands.length() - 1] is Num(tl, _) {
              leading = tl
            }
            stmts.push(Raw(serialize_stmt_bytes(operands, op)))
          }
          "Tm" if operands.length() >= 6 => {
            let n = operands.length()
            if operands[n - 6] is Num(a, _) &&
              operands[n - 5] is Num(b, _) &&
              operands[n - 4] is Num(c, _) &&
              operands[n - 3] is Num(d, _) &&
              operands[n - 2] is Num(e, _) &&
              operands[n - 1] is Num(f, _) {
              tm = { a, b, c, d, e, f, }
              tlm = tm
            }
            stmts.push(Raw(serialize_stmt_bytes(operands, op)))
          }
          "Td" if operands.length() >= 2 => {
            let n = operands.length()
            if operands[n - 2] is Num(tx, _) && operands[n - 1] is Num(ty, _) {
              tlm = Mat6::{ a: 1.0, b: 0.0, c: 0.0, d: 1.0, e: tx, f: ty, }.mul(
                tlm,
              )
              tm = tlm
            }
            stmts.push(Raw(serialize_stmt_bytes(operands, op)))
          }
          "TD" if operands.length() >= 2 => {
            let n = operands.length()
            if operands[n - 2] is Num(tx, _) && operands[n - 1] is Num(ty, _) {
              leading = -ty
              tlm = Mat6::{ a: 1.0, b: 0.0, c: 0.0, d: 1.0, e: tx, f: ty, }.mul(
                tlm,
              )
              tm = tlm
            }
            stmts.push(Raw(serialize_stmt_bytes(operands, op)))
          }
          "T*" => {
            tlm = Mat6::{ a: 1.0, b: 0.0, c: 0.0, d: 1.0, e: 0.0, f: -leading, }.mul(
              tlm,
            )
            tm = tlm
            stmts.push(Raw(serialize_stmt_bytes(operands, op)))
          }
          "Tj" | "'" | "\"" if has_secrets => {
            let n = operands.length()
            if n >= 1 && operands[n - 1] is StrTok(b) {
              let (cleaned, changed, orig_len) = strip_secrets_from_pdf_bytes(
                b, secrets,
              )
              if changed {
                text_changed = true
                boxes.push(compute_text_bbox(ctm, tm, font_size, orig_len))
                if !cleaned.is_empty() {
                  let next_ops : Array[CToken] = []
                  for k in 0..<(n - 1) {
                    next_ops.push(operands[k])
                  }
                  next_ops.push(StrTok(cleaned))
                  stmts.push(Raw(serialize_stmt_bytes(next_ops, op)))
                } else if op == "'" {
                  stmts.push(Raw(b"T*"))
                }
              } else {
                stmts.push(Raw(serialize_stmt_bytes(operands, op)))
              }
            } else {
              stmts.push(Raw(serialize_stmt_bytes(operands, op)))
            }
          }
          "TJ" if has_secrets => {
            let n = operands.length()
            if n >= 1 && operands[n - 1] is ArrTok(arr) {
              let (cleaned_arr, changed, orig_len) = scrub_tj_array(
                arr, secrets,
              )
              if changed {
                text_changed = true
                boxes.push(compute_text_bbox(ctm, tm, font_size, orig_len))
                let mut has_str = false
                for el in cleaned_arr {
                  if el is StrTok(_) {
                    has_str = true
                    break
                  }
                }
                if has_str {
                  stmts.push(
                    Raw(serialize_stmt_bytes([ArrTok(cleaned_arr)], "TJ")),
                  )
                }
              } else {
                stmts.push(Raw(serialize_stmt_bytes(operands, op)))
              }
            } else {
              stmts.push(Raw(serialize_stmt_bytes(operands, op)))
            }
          }
          _ => stmts.push(Raw(serialize_stmt_bytes(operands, op)))
        }
        operands.clear()
      }
      other => operands.push(other)
    }
  }
  {
    stmts,
    boxes,
    do_sites,
    text_changed,
    end_ctm: ctm,
    end_ctm_stack: ctm_stack,
  }
}

///|
/// Physically strip every occurrence of `secrets` from a decoded PDF content stream
/// and return `(rewritten_bytes, redaction_bboxes, modified)`.
pub fn redact_content_stream(
  decoded : Bytes,
  secrets : Array[String],
) -> (Bytes, Array[@model.PdfRect], Bool) {
  if secrets.is_empty() || decoded.is_empty() {
    return (decoded, [], false)
  }
  let res = redact_content_stream_ex(decoded, secrets)
  if !res.text_changed {
    return (decoded, [], false)
  }
  (assemble_content_stream(res.stmts, Map([])), res.boxes, true)
}
