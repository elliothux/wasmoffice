///|
fn is_pdf_whitespace(b : Byte) -> Bool {
  b == b' ' ||
  b == b'\t' ||
  b == b'\r' ||
  b == b'\n' ||
  b == b'\x00' ||
  b == b'\x0c'
}

///|
fn is_pdf_delimiter(b : Byte) -> Bool {
  is_pdf_whitespace(b) ||
  b == b'<' ||
  b == b'>' ||
  b == b'[' ||
  b == b']' ||
  b == b'(' ||
  b == b')' ||
  b == b'{' ||
  b == b'}' ||
  b == b'/' ||
  b == b'%'
}

///|
fn is_pdf_digit(b : Byte) -> Bool {
  b >= b'0' && b <= b'9'
}

///|
fn skip_pdf_ws_and_comments(data : BytesView, start : Int32) -> Int32 {
  let mut i = start
  let len = data.length()
  while i < len {
    let b = data[i]
    if is_pdf_whitespace(b) {
      i += 1
    } else if b == b'%' {
      i += 1
      while i < len && data[i] != b'\n' && data[i] != b'\r' {
        i += 1
      }
    } else {
      break
    }
  }
  i
}

///|
fn skip_pdf_literal_string(data : BytesView, start : Int32) -> Int32 {
  let len = data.length()
  let mut i = start + 1
  let mut depth = 1
  while i < len && depth > 0 {
    let b = data[i]
    if b == b'\\' {
      i += 2
      continue
    }
    if b == b'(' {
      depth += 1
    } else if b == b')' {
      depth -= 1
    }
    i += 1
  }
  if i > len {
    len
  } else {
    i
  }
}

///|
fn skip_pdf_hex_string(data : BytesView, start : Int32) -> Int32 {
  let len = data.length()
  let mut i = start + 1
  while i < len && data[i] != b'>' {
    i += 1
  }
  if i < len {
    i + 1
  } else {
    len
  }
}

///|
fn skip_pdf_name(data : BytesView, start : Int32) -> Int32 {
  let len = data.length()
  let mut i = start + 1
  while i < len && !is_pdf_delimiter(data[i]) {
    i += 1
  }
  i
}

///|
fn match_pdf_keyword(data : BytesView, pos : Int32, kw : BytesView) -> Bool {
  let klen = kw.length()
  if pos < 0 || pos + klen > data.length() {
    return false
  }
  if pos > 0 && !is_pdf_delimiter(data[pos - 1]) {
    return false
  }
  if pos + klen < data.length() && !is_pdf_delimiter(data[pos + klen]) {
    return false
  }
  data[pos:pos + klen] == kw
}

///|
fn skip_pdf_dict(data : BytesView, start : Int32) -> Int32? {
  let len = data.length()
  if start + 1 >= len || data[start] != b'<' || data[start + 1] != b'<' {
    return None
  }
  let mut i = start + 2
  let mut depth = 1
  while i < len && depth > 0 {
    let b = data[i]
    if is_pdf_whitespace(b) {
      i += 1
    } else if b == b'%' {
      i += 1
      while i < len && data[i] != b'\n' && data[i] != b'\r' {
        i += 1
      }
    } else if b == b'(' {
      i = skip_pdf_literal_string(data, i)
    } else if b == b'<' {
      if i + 1 < len && data[i + 1] == b'<' {
        depth += 1
        i += 2
      } else {
        i = skip_pdf_hex_string(data, i)
      }
    } else if b == b'>' {
      if i + 1 < len && data[i + 1] == b'>' {
        depth -= 1
        i += 2
      } else {
        i += 1
      }
    } else {
      i += 1
    }
  }
  if depth == 0 {
    Some(i)
  } else {
    None
  }
}

///|
fn skip_pdf_array(data : BytesView, start : Int32) -> Int32 {
  let len = data.length()
  let mut i = start + 1
  let mut depth = 1
  while i < len && depth > 0 {
    let b = data[i]
    if is_pdf_whitespace(b) {
      i += 1
    } else if b == b'%' {
      i += 1
      while i < len && data[i] != b'\n' && data[i] != b'\r' {
        i += 1
      }
    } else if b == b'(' {
      i = skip_pdf_literal_string(data, i)
    } else if b == b'<' {
      if i + 1 < len && data[i + 1] == b'<' {
        match skip_pdf_dict(data, i) {
          Some(end) => i = end
          None => return len
        }
      } else {
        i = skip_pdf_hex_string(data, i)
      }
    } else if b == b'[' {
      depth += 1
      i += 1
    } else if b == b']' {
      depth -= 1
      i += 1
    } else {
      i += 1
    }
  }
  i
}

///|
fn read_pdf_atom_end(data : BytesView, start : Int32) -> Int32 {
  let len = data.length()
  let mut i = start
  while i < len && !is_pdf_delimiter(data[i]) {
    i += 1
  }
  i
}

///|
fn is_all_pdf_digits(slice : BytesView) -> Bool {
  if slice.is_empty() {
    return false
  }
  for b in slice {
    if !is_pdf_digit(b) {
      return false
    }
  }
  true
}

///|
fn skip_pdf_value(data : BytesView, start : Int32) -> Int32 {
  let len = data.length()
  let i = skip_pdf_ws_and_comments(data, start)
  if i >= len {
    return len
  }
  let b = data[i]
  if b == b'<' {
    if i + 1 < len && data[i + 1] == b'<' {
      return skip_pdf_dict(data, i).unwrap_or(len)
    }
    return skip_pdf_hex_string(data, i)
  }
  if b == b'[' {
    return skip_pdf_array(data, i)
  }
  if b == b'(' {
    return skip_pdf_literal_string(data, i)
  }
  if b == b'/' {
    return skip_pdf_name(data, i)
  }
  let end1 = read_pdf_atom_end(data, i)
  if end1 == i {
    return i + 1
  }
  if is_all_pdf_digits(data[i:end1]) {
    let s2 = skip_pdf_ws_and_comments(data, end1)
    let end2 = read_pdf_atom_end(data, s2)
    if end2 > s2 && is_all_pdf_digits(data[s2:end2]) {
      let s3 = skip_pdf_ws_and_comments(data, end2)
      if match_pdf_keyword(data, s3, b"R") {
        return s3 + 1
      }
    }
  }
  end1
}

///|
priv struct PdfDictFlags {
  has_encrypt : Bool
  has_root : Bool
  has_info : Bool
  is_xref_stream : Bool
}

///|
fn scan_pdf_dict_flags(dict_slice : BytesView) -> PdfDictFlags {
  let mut has_encrypt = false
  let mut has_root = false
  let mut has_info = false
  let mut is_xref_stream = false
  let len = dict_slice.length()
  if len < 4 || dict_slice[0] != b'<' || dict_slice[1] != b'<' {
    return { has_encrypt, has_root, has_info, is_xref_stream, }
  }
  let mut i = 2
  while i < len {
    i = skip_pdf_ws_and_comments(dict_slice, i)
    if i >= len ||
      (i + 1 < len && dict_slice[i] == b'>' && dict_slice[i + 1] == b'>') {
      break
    }
    if dict_slice[i] != b'/' {
      i += 1
      continue
    }
    let key_end = skip_pdf_name(dict_slice, i)
    let key = dict_slice[i:key_end]
    if key == b"/Encrypt" {
      has_encrypt = true
    } else if key == b"/Root" {
      has_root = true
    } else if key == b"/Info" {
      has_info = true
    } else if key == b"/Type" {
      let v_start = skip_pdf_ws_and_comments(dict_slice, key_end)
      if v_start < len && dict_slice[v_start] == b'/' {
        let v_end = skip_pdf_name(dict_slice, v_start)
        if dict_slice[v_start:v_end] == b"/XRef" {
          is_xref_stream = true
        }
      }
    }
    i = skip_pdf_value(dict_slice, key_end)
  }
  { has_encrypt, has_root, has_info, is_xref_stream, }
}

///|
fn parse_indirect_obj_dict(data : BytesView, start : Int32) -> PdfDictFlags? {
  let i0 = skip_pdf_ws_and_comments(data, start)
  let e1 = read_pdf_atom_end(data, i0)
  if !is_all_pdf_digits(data[i0:e1]) {
    return None
  }
  let i1 = skip_pdf_ws_and_comments(data, e1)
  let e2 = read_pdf_atom_end(data, i1)
  if !is_all_pdf_digits(data[i1:e2]) {
    return None
  }
  let i2 = skip_pdf_ws_and_comments(data, e2)
  if !match_pdf_keyword(data, i2, b"obj") {
    return None
  }
  let i3 = skip_pdf_ws_and_comments(data, i2 + 3)
  let dict_end = skip_pdf_dict(data, i3)
  guard dict_end is Some(end) else { return None }
  Some(scan_pdf_dict_flags(data[i3:end]))
}

///|
fn find_last_trailer_dict(data : BytesView) -> PdfDictFlags? {
  let mut search_from = 0
  if rfind_bytes(data, b"endstream") is Some(end_pos) {
    if (end_pos == 0 || is_pdf_delimiter(data[end_pos - 1])) &&
      (end_pos + 9 == data.length() || is_pdf_delimiter(data[end_pos + 9])) {
      search_from = end_pos + 9
    }
  }
  let mut i = search_from
  let len = data.length()
  let mut last_flags : PdfDictFlags? = None
  while i < len {
    i = skip_pdf_ws_and_comments(data, i)
    if i >= len {
      break
    }
    let b = data[i]
    if b == b'(' {
      i = skip_pdf_literal_string(data, i)
    } else if b == b'<' {
      if i + 1 < len && data[i + 1] == b'<' {
        match skip_pdf_dict(data, i) {
          Some(end) => i = end
          None => break
        }
      } else {
        i = skip_pdf_hex_string(data, i)
      }
    } else if b == b'[' {
      i = skip_pdf_array(data, i)
    } else if b == b'/' {
      i = skip_pdf_name(data, i)
    } else if match_pdf_keyword(data, i, b"trailer") {
      let dict_pos = skip_pdf_ws_and_comments(data, i + 7)
      match skip_pdf_dict(data, dict_pos) {
        Some(end) => {
          last_flags = Some(scan_pdf_dict_flags(data[dict_pos:end]))
          i = end
        }
        None => i += 7
      }
    } else {
      let end = read_pdf_atom_end(data, i)
      i = if end > i { end } else { i + 1 }
    }
  }
  last_flags
}

///|
fn scan_header_xref_stream(header : BytesView) -> PdfDictFlags? {
  let mut i = 0
  let len = header.length()
  while i < len {
    i = skip_pdf_ws_and_comments(header, i)
    if i >= len {
      break
    }
    if is_pdf_digit(header[i]) {
      if parse_indirect_obj_dict(header, i) is Some(flags) {
        if flags.is_xref_stream {
          return Some(flags)
        }
      }
      let end1 = read_pdf_atom_end(header, i)
      i = if end1 > i { end1 } else { i + 1 }
      continue
    }
    if match_pdf_keyword(header, i, b"stream") {
      match find_bytes(header, b"endstream", start=i + 6) {
        Some(end_pos) => i = end_pos + 9
        None => break
      }
      continue
    }
    let b = header[i]
    if b == b'(' {
      i = skip_pdf_literal_string(header, i)
    } else if b == b'<' {
      if i + 1 < len && header[i + 1] == b'<' {
        match skip_pdf_dict(header, i) {
          Some(end) => i = end
          None => break
        }
      } else {
        i = skip_pdf_hex_string(header, i)
      }
    } else {
      let end = read_pdf_atom_end(header, i)
      i = if end > i { end } else { i + 1 }
    }
  }
  None
}

///|
fn inspect_xref_region(region : BytesView) -> PdfDictFlags? {
  let start = skip_pdf_ws_and_comments(region, 0)
  if match_pdf_keyword(region, start, b"xref") {
    return find_last_trailer_dict(region[start + 4:])
  }
  if parse_indirect_obj_dict(region, start) is Some(flags) &&
    flags.is_xref_stream {
    return Some(flags)
  }
  find_last_trailer_dict(region)
}

///|
fn parse_startxref_offset(tail : BytesView, startxref_pos : Int32) -> Int64? {
  let mut i = startxref_pos + 9 // length of "startxref"
  while i < tail.length() && is_pdf_whitespace(tail[i]) {
    i += 1
  }
  if i >= tail.length() || tail[i] < b'0' || tail[i] > b'9' {
    return None
  }
  let mut value = 0L
  while i < tail.length() && tail[i] >= b'0' && tail[i] <= b'9' {
    let digit = (tail[i].to_int() - b'0'.to_int()).to_int64()
    if value > (9223372036854775807L - digit) / 10L {
      return None
    }
    value = value * 10L + digit
    i += 1
  }
  if i < tail.length() && !is_pdf_delimiter(tail[i]) {
    return None
  }
  Some(value)
}

///|
fn probe_pdf(
  reader : ProbeReader,
  header : BytesView,
) -> ProbeReport raise @failure.Failure {
  let tail_size = reader.size.min(65536L).to_int()
  let tail_start = reader.size - tail_size.to_int64()
  let tail = match reader.read_window(tail_start, tail_size, "pdf-trailer") {
    Ok(bytes) => bytes
    BudgetExceeded => {
      reader.add_diagnostic(
        "probe-budget-exceeded", "warning", "", "Read budget exceeded before inspecting PDF trailer",
        "increase-budget",
      )
      return reader.report(Pdf, Incomplete, None, "pdf", ProbeMetadata::empty())
    }
    Truncated => {
      reader.add_diagnostic(
        "truncated-pdf", "error", "", "PDF trailer range is truncated", "reject",
      )
      return reader.report(Pdf, Corrupt, None, "pdf", ProbeMetadata::empty())
    }
  }
  guard rfind_bytes(tail, b"%%EOF") is Some(eof_pos) else {
    reader.add_diagnostic(
      "truncated-pdf", "error", "", "Missing PDF %%EOF trailer marker", "reject",
    )
    return reader.report(Pdf, Corrupt, None, "pdf", ProbeMetadata::empty())
  }
  guard rfind_bytes(tail[:eof_pos], b"startxref") is Some(startxref_pos) else {
    reader.add_diagnostic(
      "truncated-pdf", "error", "", "Missing PDF startxref offset", "reject",
    )
    return reader.report(Pdf, Corrupt, None, "pdf", ProbeMetadata::empty())
  }
  let startxref_abs = tail_start + startxref_pos.to_int64()
  guard parse_startxref_offset(tail, startxref_pos) is Some(xref_offset) &&
    xref_offset >= 0L &&
    xref_offset < startxref_abs else {
    reader.add_diagnostic(
      "invalid-pdf-xref", "error", "", "Invalid PDF startxref offset", "reject",
    )
    return reader.report(Pdf, Corrupt, None, "pdf", ProbeMetadata::empty())
  }
  let mut has_encrypt = false
  let mut has_root = false
  let mut has_info = false
  if xref_offset >= tail_start {
    let region = tail[(xref_offset - tail_start).to_int():startxref_pos]
    if inspect_xref_region(region) is Some(flags) {
      has_encrypt = flags.has_encrypt
      has_root = flags.has_root
      has_info = flags.has_info
    }
  } else {
    let xref_len = (startxref_abs - xref_offset).min(4096L).to_int()
    match reader.read_window(xref_offset, xref_len, "pdf-xref") {
      Ok(xref_head) =>
        if inspect_xref_region(xref_head) is Some(flags) {
          has_encrypt = flags.has_encrypt
          has_root = flags.has_root
          has_info = flags.has_info
        } else if find_last_trailer_dict(tail[:startxref_pos]) is Some(flags) {
          has_encrypt = flags.has_encrypt
          has_root = flags.has_root
          has_info = flags.has_info
        }
      BudgetExceeded => {
        reader.add_diagnostic(
          "probe-budget-exceeded", "warning", "", "Read budget exceeded before inspecting PDF cross-reference dictionary",
          "increase-budget",
        )
        return reader.report(
          Pdf,
          Incomplete,
          None,
          "pdf",
          ProbeMetadata::empty(),
        )
      }
      Truncated => {
        reader.add_diagnostic(
          "invalid-pdf-xref", "error", "", "PDF cross-reference offset is truncated",
          "reject",
        )
        return reader.report(Pdf, Corrupt, None, "pdf", ProbeMetadata::empty())
      }
    }
  }
  if (!has_root || !has_encrypt) &&
    scan_header_xref_stream(header) is Some(flags) {
    if flags.has_encrypt {
      has_encrypt = true
    }
    if flags.has_root {
      has_root = true
    }
    if flags.has_info {
      has_info = true
    }
  }
  let _ = has_info
  if has_encrypt {
    reader.add_risk(
      "write-blocked", "", "Encrypted PDF requires credentials before viewing or editing",
    )
    reader.add_diagnostic(
      "encrypted-pdf", "info", "", "PDF trailer declares an /Encrypt dictionary",
      "decrypt",
    )
    return reader.report(
      Pdf,
      Encrypted,
      Some(true),
      "pdf",
      ProbeMetadata::empty(),
    )
  }
  if !has_root {
    reader.add_diagnostic(
      "missing-pdf-root", "error", "", "PDF trailer/xref does not declare a /Root catalog",
      "reject",
    )
    return reader.report(Pdf, Corrupt, None, "pdf", ProbeMetadata::empty())
  }
  reader.report(Pdf, Ok, Some(false), "pdf", ProbeMetadata::empty())
}
