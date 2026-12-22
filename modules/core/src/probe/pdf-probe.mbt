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
fn has_pdf_name_token(data : BytesView, token : BytesView) -> Bool {
  let tlen = token.length()
  let mut cursor = 0
  while find_bytes(data, token, start=cursor) is Some(pos) {
    let end = pos + tlen
    if end == data.length() || is_pdf_delimiter(data[end]) {
      return true
    }
    cursor = pos + 1
  }
  false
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
  let tail_slice = if xref_offset >= tail_start {
    tail[(xref_offset - tail_start).to_int():startxref_pos]
  } else {
    tail[:startxref_pos]
  }
  let mut has_encrypt = has_pdf_name_token(tail_slice, b"/Encrypt") ||
    has_pdf_name_token(header, b"/Encrypt")
  let mut has_root = has_pdf_name_token(tail_slice, b"/Root") ||
    has_pdf_name_token(header, b"/Root")
  let mut has_info = has_pdf_name_token(tail_slice, b"/Info") ||
    has_pdf_name_token(header, b"/Info")
  if !has_encrypt && !has_root && xref_offset < tail_start {
    let xref_len = (startxref_abs - xref_offset).min(4096L).to_int()
    match reader.read_window(xref_offset, xref_len, "pdf-xref") {
      Ok(xref_head) => {
        if has_pdf_name_token(xref_head, b"/Encrypt") {
          has_encrypt = true
        }
        if has_pdf_name_token(xref_head, b"/Root") {
          has_root = true
        }
        if has_pdf_name_token(xref_head, b"/Info") {
          has_info = true
        }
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
