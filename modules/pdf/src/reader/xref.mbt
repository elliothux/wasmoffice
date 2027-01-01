///|
/// PDF header, `startxref`, classic `xref` table, hybrid `/XRefStm`, and PDF 1.5+
/// `/Type /XRef` stream parser.

///|
priv enum XrefEntry {
  Free
  InUse(offset~ : Int32, gen_num~ : Int32)
  Compressed(objstm_num~ : Int32)
}

///|
priv struct XrefTable {
  entries : Map[Int32, XrefEntry]
  latest_trailer_dict : Array[(String, @model.PdfValue)]
  latest_trailer_raw_id : Bytes?
  latest_style : @model.PdfXrefStyle
  last_startxref : Int32
  is_hybrid : Bool
  max_obj_num : Int32
}

///|
fn find_pdf_header(
  bytes : Bytes,
  max_header_scan : Int32,
) -> (Int32, String) raise @model.PdfError {
  let limit = if bytes.length() < max_header_scan {
    bytes.length()
  } else {
    max_header_scan
  }
  let mut i = 0
  while i + 8 <= limit {
    if ascii_slice_eq(bytes, i, b"%PDF-") {
      let maj = bytes[i + 5]
      let dot = bytes[i + 6]
      let min = bytes[i + 7]
      if dot == b'.' &&
        (
          (maj == b'1' && min >= b'0' && min <= b'7') ||
          (maj == b'2' && min == b'0')
        ) {
        let ver = "\{maj.to_int().unsafe_to_char()}.\{min.to_int().unsafe_to_char()}"
        return (i, ver)
      }
    }
    i += 1
  }
  raise @model.InvalidHeader(
    reason="missing valid %PDF-1.x or %PDF-2.0 header within first \{limit} bytes",
  )
}

///|
fn find_startxref(
  bytes : Bytes,
  pdf_offset : Int32,
) -> Int32 raise @model.PdfError {
  let len = bytes.length()
  let scan_window = 4096
  let floor = if len - scan_window > pdf_offset {
    len - scan_window
  } else {
    pdf_offset
  }
  let marker = b"startxref"
  let mlen = marker.length()
  let mut i = len - mlen
  while i >= floor {
    if ascii_slice_eq(bytes, i, marker) {
      let after = i + mlen
      if (i == floor || !is_regular_byte(bytes[i - 1])) &&
        (after >= len || !is_regular_byte(bytes[after])) {
        let lex = Lexer::new(bytes, start=after)
        lex.skip_ws_and_comments()
        let tok = lex.read_token()
        if parse_int64_token(tok) is Some(off) &&
          off >= 0L &&
          off <= 2147483647L {
          return off.to_int()
        }
        raise @model.InvalidXref(reason="invalid startxref offset '\{tok}'")
      }
    }
    i -= 1
  }
  raise @model.InvalidXref(reason="missing startxref marker near end of file")
}

///|
fn record_xref_entry(
  entries : Map[Int32, XrefEntry],
  obj_num : Int32,
  entry : XrefEntry,
  max_obj_num : Int32,
  limits : @model.PdfLimits,
) -> Int32 raise @model.PdfError {
  if !entries.contains(obj_num) {
    if entries.length() >= limits.max_objects {
      raise @model.BudgetExceeded(
        kind="pdf_xref_objects",
        actual=entries.length() + 1,
        limit=limits.max_objects,
      )
    }
    entries[obj_num] = entry
  }
  if obj_num > max_obj_num {
    obj_num
  } else {
    max_obj_num
  }
}

///|
fn slice_bytes(bytes : Bytes, start : Int32, end : Int32) -> Bytes {
  if end <= start {
    return b""
  }
  Bytes::from_iter(bytes[start:end].iter())
}

///|
fn skip_single_value_raw(
  bytes : Bytes,
  start : Int32,
  limit : Int32,
  max_depth : Int32,
) -> Int32 raise @model.PdfError {
  let lex = Lexer::new(bytes, start~, limit~, max_depth~)
  ignore(lex.parse_value(0))
  lex.pos
}

///|
/// Extract the raw verbatim byte slice of top-level `target_key` inside a dictionary span.
fn extract_raw_dict_entry(
  bytes : Bytes,
  dict_start : Int32,
  dict_end : Int32,
  target_key : String,
  max_depth : Int32,
) -> Bytes? raise @model.PdfError {
  let lex = Lexer::new(bytes, start=dict_start, limit=dict_end, max_depth~)
  lex.skip_ws_and_comments()
  guard lex.pos + 1 < lex.limit &&
    bytes[lex.pos] == b'<' &&
    bytes[lex.pos + 1] == b'<' else {
    return None
  }
  lex.pos += 2
  let mut found : Bytes? = None
  for ;; {
    lex.skip_ws_and_comments()
    if lex.pos + 1 >= lex.limit ||
      (bytes[lex.pos] == b'>' && bytes[lex.pos + 1] == b'>') {
      break
    }
    let key = lex.read_name()
    lex.skip_ws_and_comments()
    let val_start = lex.pos
    let val_end = skip_single_value_raw(bytes, val_start, dict_end, max_depth)
    lex.pos = val_end
    if key == target_key {
      found = Some(slice_bytes(bytes, val_start, val_end))
    }
  }
  found
}

///|
fn parse_classic_xref_section(
  bytes : Bytes,
  abs_offset : Int32,
  entries : Map[Int32, XrefEntry],
  max_obj_num_in : Int32,
  limits : @model.PdfLimits,
  metrics : @model.PdfOpenMetrics,
) -> (Array[(String, @model.PdfValue)], Bytes?, Int32) raise @model.PdfError {
  let lex = Lexer::new(
    bytes,
    start=abs_offset,
    max_depth=limits.max_tree_depth,
    metrics=Some(metrics),
  )
  lex.skip_ws_and_comments()
  let kw = lex.read_token()
  guard kw == "xref" else {
    raise @model.InvalidXref(reason="expected 'xref' keyword, got '\{kw}'")
  }
  let mut max_obj_num = max_obj_num_in
  for ;; {
    lex.skip_ws_and_comments()
    if lex.pos >= lex.limit {
      raise @model.InvalidXref(reason="unexpected EOF before 'trailer'")
    }
    let saved = lex.pos
    let tok = lex.read_token()
    if tok == "trailer" {
      break
    }
    guard parse_int64_token(tok) is Some(first_64) &&
      first_64 >= 0L &&
      first_64 <= 2147483647L else {
      raise @model.InvalidXref(
        reason="expected subsection start or 'trailer', got '\{tok}' at \{saved}",
      )
    }
    lex.skip_ws_and_comments()
    let count_tok = lex.read_token()
    guard parse_int64_token(count_tok) is Some(count_64) &&
      count_64 >= 0L &&
      count_64 <= 2147483647L else {
      raise @model.InvalidXref(
        reason="expected subsection count, got '\{count_tok}'",
      )
    }
    let first_obj = first_64.to_int()
    let count = count_64.to_int()
    if count > limits.max_objects {
      raise @model.BudgetExceeded(
        kind="pdf_xref_objects",
        actual=count,
        limit=limits.max_objects,
      )
    }
    for i in 0..<count {
      lex.skip_ws_and_comments()
      let off_tok = lex.read_token()
      lex.skip_ws_and_comments()
      let gen_tok = lex.read_token()
      lex.skip_ws_and_comments()
      let flag_tok = lex.read_token()
      guard parse_int64_token(off_tok) is Some(off_64) &&
        off_64 >= 0L &&
        off_64 <= 2147483647L &&
        parse_int64_token(gen_tok) is Some(gen_64) &&
        gen_64 >= 0L &&
        gen_64 <= 65535L else {
        raise @model.InvalidXref(
          reason="invalid classic xref entry '\{off_tok} \{gen_tok} \{flag_tok}'",
        )
      }
      let obj_num = first_obj + i
      let entry = match flag_tok {
        "n" => InUse(offset=off_64.to_int(), gen_num=gen_64.to_int())
        "f" => Free
        _ =>
          raise @model.InvalidXref(
            reason="invalid xref entry flag '\{flag_tok}' (expected 'n' or 'f')",
          )
      }
      max_obj_num = record_xref_entry(
        entries, obj_num, entry, max_obj_num, limits,
      )
    }
  }
  lex.skip_ws_and_comments()
  let (trailer_dict, ds, de) = lex.parse_dict_with_span(1)
  let raw_id = extract_raw_dict_entry(
    bytes,
    ds,
    de,
    "ID",
    limits.max_tree_depth,
  )
  metrics.inc_xref_sections_parsed()
  lex.record_bytes(lex.pos - abs_offset)
  (trailer_dict, raw_id, max_obj_num)
}

///|
fn read_be_uint64(data : Bytes, pos : Int32, width : Int32) -> UInt64 {
  let mut val = 0UL
  for i in 0..<width {
    val = (val << 8) | data[pos + i].to_uint64()
  }
  val
}

///|
fn parse_xref_stream_section(
  bytes : Bytes,
  abs_offset : Int32,
  entries : Map[Int32, XrefEntry],
  max_obj_num_in : Int32,
  limits : @model.PdfLimits,
  metrics : @model.PdfOpenMetrics,
  cancel : @base.CancellationToken,
) -> (Array[(String, @model.PdfValue)], Bytes?, Int32) raise @model.PdfError {
  let (_, _, obj_val, span_opt) = parse_indirect_object_at(
    bytes,
    abs_offset,
    max_depth=limits.max_tree_depth,
    metrics=Some(metrics),
    resolve_length=_ => None,
  )
  guard obj_val is @model.Stream(dict~, byte_start~, byte_len~, ..) else {
    raise @model.InvalidXref(reason="XRef stream object is not a stream")
  }
  guard @model.dict_entries_get(dict, "Type") is Some(@model.Name("XRef")) else {
    raise @model.InvalidXref(reason="XRef stream missing /Type /XRef")
  }
  guard @model.dict_entries_get(dict, "Size") is Some(@model.Int(size_64)) &&
    size_64 >= 0L &&
    size_64 <= 2147483647L else {
    raise @model.InvalidXref(reason="XRef stream missing valid /Size")
  }
  guard @model.dict_entries_get(dict, "W") is Some(@model.Array(w_arr)) &&
    w_arr.length() == 3 else {
    raise @model.InvalidXref(reason="XRef stream requires /W array of length 3")
  }
  let widths : Array[Int32] = []
  let mut row_size = 0
  for wv in w_arr {
    guard wv is @model.Int(wi) && wi >= 0L && wi <= 8L else {
      raise @model.InvalidXref(reason="invalid /W field width in XRef stream")
    }
    let w = wi.to_int()
    widths.push(w)
    row_size += w
  }
  if row_size <= 0 {
    raise @model.InvalidXref(reason="XRef stream /W sum must be positive")
  }
  let ranges : Array[(Int32, Int32)] = []
  match @model.dict_entries_get(dict, "Index") {
    None => ranges.push((0, size_64.to_int()))
    Some(@model.Array(idx_arr)) => {
      if idx_arr.length() % 2 != 0 {
        raise @model.InvalidXref(
          reason="XRef stream /Index array length must be even",
        )
      }
      let mut i = 0
      while i < idx_arr.length() {
        guard idx_arr[i] is @model.Int(s64) &&
          idx_arr[i + 1] is @model.Int(c64) &&
          s64 >= 0L &&
          c64 >= 0L &&
          s64 <= 2147483647L &&
          c64 <= 2147483647L else {
          raise @model.InvalidXref(reason="invalid /Index entry in XRef stream")
        }
        ranges.push((s64.to_int(), c64.to_int()))
        i += 2
      }
    }
    _ => raise @model.InvalidXref(reason="XRef stream /Index must be an array")
  }
  let decoded = decode_stream_bytes(
    dict,
    bytes[byte_start:byte_start + byte_len],
    limits.max_stream_bytes,
    cancel,
  )
  let mut max_obj_num = max_obj_num_in
  let mut pos = 0
  let w0 = widths[0]
  let w1 = widths[1]
  let w2 = widths[2]
  for rng in ranges {
    let (start_obj, count) = rng
    for i in 0..<count {
      if pos + row_size > decoded.length() {
        raise @model.InvalidXref(
          reason="truncated XRef stream data at offset \{pos}",
        )
      }
      let entry_type = if w0 == 0 {
        1UL
      } else {
        read_be_uint64(decoded, pos, w0)
      }
      let f1 = if w1 == 0 { 0UL } else { read_be_uint64(decoded, pos + w0, w1) }
      let f2 = if w2 == 0 {
        0UL
      } else {
        read_be_uint64(decoded, pos + w0 + w1, w2)
      }
      pos += row_size
      let obj_num = start_obj + i
      let entry = match entry_type {
        0UL => {
          guard f1 <= 2147483647UL && f2 <= 65535UL else {
            raise @model.InvalidXref(
              reason="XRef stream free entry overflow for obj \{obj_num}",
            )
          }
          Free
        }
        1UL => {
          guard f1 <= 2147483647UL && f2 <= 65535UL else {
            raise @model.InvalidXref(
              reason="XRef stream in-use entry overflow for obj \{obj_num}",
            )
          }
          InUse(offset=f1.to_int(), gen_num=f2.to_int())
        }
        2UL => {
          guard f1 <= 2147483647UL && f2 <= 2147483647UL else {
            raise @model.InvalidXref(
              reason="XRef stream compressed entry overflow for obj \{obj_num}",
            )
          }
          Compressed(objstm_num=f1.to_int())
        }
        _ => Free
      }
      max_obj_num = record_xref_entry(
        entries, obj_num, entry, max_obj_num, limits,
      )
    }
  }
  let raw_id = match span_opt {
    Some((ds, de)) =>
      extract_raw_dict_entry(bytes, ds, de, "ID", limits.max_tree_depth)
    None => None
  }
  metrics.inc_xref_sections_parsed()
  (dict, raw_id, max_obj_num)
}

///|
fn parse_xref_chain(
  bytes : Bytes,
  pdf_offset : Int32,
  startxref : Int32,
  limits : @model.PdfLimits,
  metrics : @model.PdfOpenMetrics,
  cancel : @base.CancellationToken,
) -> XrefTable raise @model.PdfError {
  let entries : Map[Int32, XrefEntry] = Map([])
  let visited : Map[Int32, Bool] = Map([])
  let mut max_obj_num = 0
  let mut cur_rel_opt : Int32? = Some(startxref)
  let mut latest_trailer : Array[(String, @model.PdfValue)]? = None
  let mut latest_raw_id : Bytes? = None
  let mut latest_style = @model.PdfXrefStyle::ClassicTable
  let mut is_hybrid = false
  let mut section_count = 0
  while cur_rel_opt is Some(cur_rel) {
    @model.check_pdf_cancel(cancel)
    if visited.contains(cur_rel) {
      raise @model.InvalidXref(
        reason="cycle detected in xref /Prev chain at offset \{cur_rel}",
      )
    }
    visited[cur_rel] = true
    section_count += 1
    if section_count > limits.max_xref_sections {
      raise @model.BudgetExceeded(
        kind="pdf_xref_sections",
        actual=section_count,
        limit=limits.max_xref_sections,
      )
    }
    let abs_off = pdf_offset + cur_rel
    if abs_off < pdf_offset || abs_off >= bytes.length() {
      raise @model.InvalidXref(reason="xref offset \{cur_rel} is out of bounds")
    }
    let lex = Lexer::new(bytes, start=abs_off, max_depth=limits.max_tree_depth)
    lex.skip_ws_and_comments()
    let is_classic = ascii_slice_eq(bytes, lex.pos, b"xref") &&
      (lex.pos + 4 >= bytes.length() || !is_regular_byte(bytes[lex.pos + 4]))
    let (trailer_dict, raw_id) = if is_classic {
      // Parse into a revision-local map so same-revision /XRefStm entries can
      // fill free placeholders per ISO 32000-1 §7.5.8.4 without overriding
      // newer /Prev revisions.
      let section_entries : Map[Int32, XrefEntry] = Map([])
      let (tdict, rid, sec_max) = parse_classic_xref_section(
        bytes, abs_off, section_entries, max_obj_num, limits, metrics,
      )
      max_obj_num = sec_max
      match @model.dict_entries_get(tdict, "XRefStm") {
        Some(@model.Int(stm_64)) if stm_64 >= 0L && stm_64 <= 2147483647L => {
          let stm_rel = stm_64.to_int()
          is_hybrid = true
          if !visited.contains(stm_rel) {
            visited[stm_rel] = true
            section_count += 1
            if section_count > limits.max_xref_sections {
              raise @model.BudgetExceeded(
                kind="pdf_xref_sections",
                actual=section_count,
                limit=limits.max_xref_sections,
              )
            }
            let stm_abs = pdf_offset + stm_rel
            if stm_abs < pdf_offset || stm_abs >= bytes.length() {
              raise @model.InvalidXref(
                reason="/XRefStm offset \{stm_rel} is out of bounds",
              )
            }
            let stm_entries : Map[Int32, XrefEntry] = Map([])
            let (_, _, stm_max) = parse_xref_stream_section(
              bytes, stm_abs, stm_entries, max_obj_num, limits, metrics, cancel,
            )
            max_obj_num = stm_max
            let mut ov_err : @model.PdfError? = None
            stm_entries.each((obj_num, stm_entry) => {
              if ov_err is Some(_) {
                return
              }
              if stm_entry is Free {
                return
              }
              match section_entries.get(obj_num) {
                None =>
                  if section_entries.length() >= limits.max_objects {
                    ov_err = Some(
                      @model.BudgetExceeded(
                        kind="pdf_xref_objects",
                        actual=section_entries.length() + 1,
                        limit=limits.max_objects,
                      ),
                    )
                  } else {
                    section_entries[obj_num] = stm_entry
                  }
                Some(Free) => section_entries[obj_num] = stm_entry
                Some(InUse(..)) | Some(Compressed(..)) => ()
              }
            })
            if ov_err is Some(err) {
              raise err
            }
          }
        }
        _ => ()
      }
      let mut merge_err : @model.PdfError? = None
      section_entries.each((obj_num, entry) => {
        if merge_err is Some(_) {
          return
        }
        max_obj_num = record_xref_entry(
          entries, obj_num, entry, max_obj_num, limits,
        ) catch {
          err => {
            merge_err = Some(err)
            max_obj_num
          }
        }
      })
      if merge_err is Some(err) {
        raise err
      }
      (tdict, rid)
    } else {
      let (tdict, rid, next_max) = parse_xref_stream_section(
        bytes, abs_off, entries, max_obj_num, limits, metrics, cancel,
      )
      max_obj_num = next_max
      (tdict, rid)
    }
    if latest_trailer is None {
      latest_trailer = Some(trailer_dict)
      latest_raw_id = raw_id
      latest_style = if is_classic {
        @model.PdfXrefStyle::ClassicTable
      } else {
        @model.PdfXrefStyle::XRefStream
      }
    }
    cur_rel_opt = match @model.dict_entries_get(trailer_dict, "Prev") {
      Some(@model.Int(p64)) if p64 >= 0L && p64 <= 2147483647L =>
        Some(p64.to_int())
      Some(_) =>
        raise @model.InvalidXref(reason="invalid /Prev offset in xref trailer")
      None => None
    }
  }
  guard latest_trailer is Some(trailer) else {
    raise @model.InvalidXref(reason="no xref trailer found")
  }
  {
    entries,
    latest_trailer_dict: trailer,
    latest_trailer_raw_id: latest_raw_id,
    latest_style,
    last_startxref: startxref,
    is_hybrid,
    max_obj_num,
  }
}
