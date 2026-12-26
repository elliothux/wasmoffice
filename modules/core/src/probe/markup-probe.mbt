///|
const MaxMarkupProbeSample : Int64 = 65536L

///|
fn is_markup_format(fmt : ProbeFormat) -> Bool {
  fmt == Markdown || fmt == Html
}

///|
fn has_binary_magic(bytes : BytesView) -> Bool {
  let len = bytes.length()
  if len >= 5 && bytes[:5] == b"%PDF-" {
    return true
  }
  if len >= 4 &&
    (
      bytes[:4] == b"PK\x03\x04" ||
      bytes[:4] == b"PK\x05\x06" ||
      bytes[:4] == b"PK\x07\x08" ||
      bytes[:4] == b"\xd0\xcf\x11\xe0" ||
      bytes[:4] == b"\x7fELF"
    ) {
    return true
  }
  if len >= 8 && bytes[:8] == b"\x89PNG\r\n\x1a\n" {
    return true
  }
  if len >= 3 && bytes[:3] == b"\xff\xd8\xff" {
    return true
  }
  if len >= 6 && (bytes[:6] == b"GIF87a" || bytes[:6] == b"GIF89a") {
    return true
  }
  false
}

///|
fn has_nul_byte(bytes : BytesView) -> Bool {
  for i = 0; i < bytes.length(); i = i + 1 {
    if bytes[i] == b'\x00' {
      return true
    }
  }
  false
}

///|
fn decode_utf8_strict(
  bytes : BytesView,
  allow_truncated_tail~ : Bool = false,
) -> Result[String, (Int32, String)] {
  let len = bytes.length()
  let start = if len >= 3 &&
    bytes[0] == b'\xef' &&
    bytes[1] == b'\xbb' &&
    bytes[2] == b'\xbf' {
    3
  } else {
    0
  }
  let buf = StringBuilder()
  let mut i = start
  while i < len {
    let b0 = bytes[i].to_int()
    if b0 < 0x80 {
      buf.write_char(b0.to_char().unwrap())
      i += 1
    } else if b0 >= 0xC2 && b0 <= 0xDF {
      if i + 1 >= len {
        if allow_truncated_tail {
          break
        }
        return Err((i, "Truncated 2-byte UTF-8 sequence"))
      }
      let b1 = bytes[i + 1].to_int()
      if b1 < 0x80 || b1 > 0xBF {
        return Err((i, "Invalid UTF-8 continuation byte"))
      }
      let cp = ((b0 & 0x1F) << 6) | (b1 & 0x3F)
      buf.write_char(cp.to_char().unwrap())
      i += 2
    } else if b0 >= 0xE0 && b0 <= 0xEF {
      if i + 1 >= len {
        if allow_truncated_tail {
          break
        }
        return Err((i, "Truncated 3-byte UTF-8 sequence"))
      }
      let b1 = bytes[i + 1].to_int()
      let b1_min = if b0 == 0xE0 { 0xA0 } else { 0x80 }
      let b1_max = if b0 == 0xED { 0x9F } else { 0xBF }
      if b1 < b1_min || b1 > b1_max {
        return Err((i, "Overlong or surrogate 3-byte UTF-8 sequence"))
      }
      if i + 2 >= len {
        if allow_truncated_tail {
          break
        }
        return Err((i, "Truncated 3-byte UTF-8 sequence"))
      }
      let b2 = bytes[i + 2].to_int()
      if b2 < 0x80 || b2 > 0xBF {
        return Err((i, "Invalid UTF-8 continuation byte"))
      }
      let cp = ((b0 & 0x0F) << 12) | ((b1 & 0x3F) << 6) | (b2 & 0x3F)
      buf.write_char(cp.to_char().unwrap())
      i += 3
    } else if b0 >= 0xF0 && b0 <= 0xF4 {
      if i + 1 >= len {
        if allow_truncated_tail {
          break
        }
        return Err((i, "Truncated 4-byte UTF-8 sequence"))
      }
      let b1 = bytes[i + 1].to_int()
      let b1_min = if b0 == 0xF0 { 0x90 } else { 0x80 }
      let b1_max = if b0 == 0xF4 { 0x8F } else { 0xBF }
      if b1 < b1_min || b1 > b1_max {
        return Err((i, "Overlong or out-of-range 4-byte UTF-8 sequence"))
      }
      if i + 2 >= len {
        if allow_truncated_tail {
          break
        }
        return Err((i, "Truncated 4-byte UTF-8 sequence"))
      }
      let b2 = bytes[i + 2].to_int()
      if b2 < 0x80 || b2 > 0xBF {
        return Err((i, "Invalid UTF-8 continuation byte"))
      }
      if i + 3 >= len {
        if allow_truncated_tail {
          break
        }
        return Err((i, "Truncated 4-byte UTF-8 sequence"))
      }
      let b3 = bytes[i + 3].to_int()
      if b3 < 0x80 || b3 > 0xBF {
        return Err((i, "Invalid UTF-8 continuation byte"))
      }
      let cp = ((b0 & 0x07) << 18) |
        ((b1 & 0x3F) << 12) |
        ((b2 & 0x3F) << 6) |
        (b3 & 0x3F)
      buf.write_char(cp.to_char().unwrap())
      i += 4
    } else {
      return Err((i, "Invalid UTF-8 byte"))
    }
  }
  Ok(buf.to_string())
}

///|
fn is_ascii_ws(ch : Int32) -> Bool {
  ch == 0x20 || ch == 0x09 || ch == 0x0D || ch == 0x0A || ch == 0x0C
}

///|
fn is_ascii_lower(ch : Int32) -> Bool {
  ch >= 0x61 && ch <= 0x7A
}

///|
fn is_ascii_alnum(ch : Int32) -> Bool {
  is_ascii_lower(ch) || (ch >= 0x30 && ch <= 0x39)
}

///|
fn looks_like_html_prefix(text : String) -> Bool {
  let len = text.length()
  let mut start = 0
  while start < len && is_ascii_ws(text[start].to_int()) {
    start += 1
  }
  let end = (start + 32).min(len)
  let prefix = text[start:end].to_owned().to_lower()
  let plen = prefix.length()
  if prefix.has_prefix("<!doctype html") {
    if plen == 14 {
      return true
    }
    let next = prefix[14].to_int()
    return is_ascii_ws(next) || next == 0x3E
  }
  if prefix.has_prefix("<html") {
    if plen == 5 {
      return true
    }
    let next = prefix[5].to_int()
    return is_ascii_ws(next) || next == 0x3E || next == 0x2F
  }
  false
}

///|
fn has_script_tag(lower : String) -> Bool {
  let needle = "<script"
  let nlen = needle.length()
  let len = lower.length()
  let mut i = 0
  while i <= len - nlen {
    if lower[i:i + nlen] == needle {
      if i + nlen == len {
        return true
      }
      let next = lower[i + nlen].to_int()
      if is_ascii_ws(next) || next == 0x3E || next == 0x2F {
        return true
      }
    }
    i += 1
  }
  false
}

///|
fn has_event_handler_attr(lower : String) -> Bool {
  let len = lower.length()
  let mut in_tag = false
  let mut i = 0
  while i < len {
    let ch = lower[i].to_int()
    if ch == 0x3C {
      in_tag = true
      i += 1
      continue
    }
    if ch == 0x3E {
      in_tag = false
      i += 1
      continue
    }
    if in_tag &&
      ch == 0x6F &&
      i + 4 < len &&
      lower[i + 1].to_int() == 0x6E &&
      i > 0 &&
      (is_ascii_ws(lower[i - 1].to_int()) || lower[i - 1].to_int() == 0x2F) {
      let mut j = i + 2
      while j < len && j - i <= 34 && is_ascii_lower(lower[j].to_int()) {
        j += 1
      }
      if j >= i + 4 {
        let mut k = j
        while k < len && is_ascii_ws(lower[k].to_int()) {
          k += 1
        }
        if k < len && lower[k].to_int() == 0x3D {
          return true
        }
      }
    }
    i += 1
  }
  false
}

///|
fn has_scheme_token(lower : String, scheme : String) -> Bool {
  let slen = scheme.length()
  let len = lower.length()
  let mut i = 0
  while i <= len - slen {
    if lower[i:i + slen] == scheme {
      if i == 0 || !is_ascii_alnum(lower[i - 1].to_int()) {
        return true
      }
    }
    i += 1
  }
  false
}

///|
fn scan_markup_risks(reader : ProbeReader, text : String) -> Unit {
  let lower = text.to_lower()
  if has_script_tag(lower) ||
    has_event_handler_attr(lower) ||
    has_scheme_token(lower, "javascript:") ||
    has_scheme_token(lower, "vbscript:") {
    reader.add_risk(
      "active-content", "", "Markup sample contains script, event handler, or script URI constructs",
    )
  }
  if lower.contains("http://") ||
    lower.contains("https://") ||
    lower.contains("file://") ||
    lower.contains("\\\\") {
    reader.add_risk(
      "external-resource", "", "Markup sample references external or local-path resources",
    )
  }
}

///|
fn read_markup_sample(
  reader : ProbeReader,
  header : BytesView,
) -> (BytesView, Bool) raise @failure.Failure {
  let target_len = reader.size.min(MaxMarkupProbeSample).to_int()
  let extra = (target_len - header.length()).to_int64()
  if extra > 0L &&
    reader.range_requests < reader.budget.max_range_requests &&
    extra <= reader.budget.max_read_bytes - reader.bytes_read {
    match reader.read_window(0L, target_len, "markup-sample") {
      Ok(bytes) => return (bytes, false)
      BudgetExceeded => ()
      Truncated => return (header, true)
    }
  }
  (header, false)
}

///|
fn probe_declared_markup(
  reader : ProbeReader,
  header : BytesView,
  fmt : ProbeFormat,
) -> ProbeReport raise @failure.Failure {
  if has_binary_magic(header) || has_nul_byte(header) {
    reader.add_diagnostic(
      "binary-masquerading-as-text", "error", "", "Binary data or NUL byte found in input declared as text markup",
      "reject",
    )
    return reader.report(
      Unknown,
      Conflict,
      None,
      "binary",
      ProbeMetadata::empty(),
    )
  }
  let (sample, truncated) = read_markup_sample(reader, header)
  if truncated {
    reader.add_diagnostic(
      "truncated-source", "error", "", "Markup source ended before declared length",
      "reject",
    )
    return reader.report(Unknown, Corrupt, None, "text", ProbeMetadata::empty())
  }
  if has_binary_magic(sample) || has_nul_byte(sample) {
    reader.add_diagnostic(
      "binary-masquerading-as-text", "error", "", "Binary data or NUL byte found in input declared as text markup",
      "reject",
    )
    return reader.report(
      Unknown,
      Conflict,
      None,
      "binary",
      ProbeMetadata::empty(),
    )
  }
  let allow_tail = sample.length().to_int64() < reader.size
  match decode_utf8_strict(sample, allow_truncated_tail=allow_tail) {
    Err((offset, message)) => {
      reader.add_diagnostic(
        "invalid-utf8",
        "error",
        "",
        "Invalid UTF-8 at byte offset \{offset}: \{message}",
        "reject",
      )
      reader.report(Unknown, Corrupt, None, "text", ProbeMetadata::empty())
    }
    Ok(text) => {
      scan_markup_risks(reader, text)
      reader.report(fmt, Ok, Some(false), "text", ProbeMetadata::empty())
    }
  }
}

///|
fn probe_markup(
  reader : ProbeReader,
  header : BytesView,
  hint : ProbeHint,
) -> ProbeReport raise @failure.Failure {
  let ext_hint = hint.filename.bind(filename_hint_format)
  let mime_hint = hint.mime.bind(mime_hint_format)
  if ext_hint is Some(e) && mime_hint is Some(m) && e != m {
    reader.add_diagnostic(
      "extension-mismatch", "error", "", "Filename extension conflicts with MIME type hint",
      "reject",
    )
    return reader.report(
      Unknown,
      Conflict,
      None,
      "text",
      ProbeMetadata::empty(),
    )
  }
  let declared_markup = match (ext_hint, mime_hint) {
    (Some(Markdown), _) | (_, Some(Markdown)) => Some(Markdown)
    (Some(Html), _) | (_, Some(Html)) => Some(Html)
    _ => None
  }
  if declared_markup is Some(fmt) {
    return probe_declared_markup(reader, header, fmt)
  }
  let conflicting_binary_hint = (ext_hint is Some(e) && !is_markup_format(e)) ||
    (mime_hint is Some(m) && !is_markup_format(m))
  if !has_binary_magic(header) && !has_nul_byte(header) {
    let allow_tail = header.length().to_int64() < reader.size
    if decode_utf8_strict(header, allow_truncated_tail=allow_tail)
      is Ok(prefix_text) {
      if looks_like_html_prefix(prefix_text) {
        if conflicting_binary_hint {
          reader.add_diagnostic(
            "extension-mismatch", "error", "", "Filename extension or MIME hint conflicts with detected HTML content",
            "reject",
          )
          return reader.report(
            Unknown,
            Conflict,
            None,
            "text",
            ProbeMetadata::empty(),
          )
        }
        return probe_declared_markup(reader, header, Html)
      }
      if probe_ext_text(reader, header, prefix_text, hint) is Some(ext_report) {
        return ext_report
      }
      reader.add_diagnostic(
        "unknown-format", "info", "", "Input header does not match PDF, OLE, or ZIP signatures",
        "reject",
      )
      if !conflicting_binary_hint {
        reader.add_diagnostic(
          "explicit-import-required", "info", "", "Plain text requires explicit format selection for import",
          "choose-format",
        )
      }
      let report = reader.report(
        Unknown,
        Unsupported,
        None,
        if conflicting_binary_hint {
          "unknown"
        } else {
          "text"
        },
        ProbeMetadata::empty(),
      )
      return apply_hint_checks(report, hint)
    }
  }
  reader.add_diagnostic(
    "unknown-format", "info", "", "Input header does not match PDF, OLE, or ZIP signatures",
    "reject",
  )
  let report = reader.report(
    Unknown,
    Unsupported,
    None,
    "unknown",
    ProbeMetadata::empty(),
  )
  apply_hint_checks(report, hint)
}
