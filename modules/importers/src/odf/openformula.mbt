///|
fn split_odf_sheet_cell(part : StringView) -> (String, String, Bool) {
  let raw = part.trim(chars=" \t").to_owned()
  if raw.is_empty() {
    return ("", "", false)
  }
  let mut in_quote = false
  let mut dot_pos = -1
  let mut i = 0
  while i < raw.length() {
    let ch = raw[i]
    if ch == '\'' {
      if in_quote && i + 1 < raw.length() && raw[i + 1] == '\'' {
        i += 2
        continue
      }
      in_quote = !in_quote
      i += 1
      continue
    }
    if ch == '.' && !in_quote {
      dot_pos = i
      break
    }
    i += 1
  }
  if dot_pos < 0 {
    return ("", raw, false)
  }
  let raw_sheet = raw[:dot_pos].to_owned()
  let cell = raw[dot_pos + 1:].to_owned()
  let external = raw_sheet.to_lower().contains("file://") ||
    raw_sheet.to_lower().contains("http://") ||
    raw_sheet.to_lower().contains("https://")
  // Strip leading `$` on sheet references (ODF absolute sheet ref has no Excel equivalent).
  let sheet = if raw_sheet.has_prefix("$") && raw_sheet.length() > 1 {
    raw_sheet[1:].to_owned()
  } else {
    raw_sheet
  }
  (sheet, cell, external)
}

///|
fn convert_odf_ref(inner : String, warnings : Array[String]) -> String {
  let mut in_quote = false
  let mut colon_pos = -1
  let mut i = 0
  while i < inner.length() {
    let ch = inner[i]
    if ch == '\'' {
      if in_quote && i + 1 < inner.length() && inner[i + 1] == '\'' {
        i += 2
        continue
      }
      in_quote = !in_quote
      i += 1
      continue
    }
    if ch == ':' && !in_quote {
      colon_pos = i
      break
    }
    i += 1
  }
  if colon_pos < 0 {
    let (sheet, cell, ext) = split_odf_sheet_cell(inner[:])
    if ext {
      warnings.push(
        "External formula reference preserved without fetch: [\{inner}]",
      )
      return cell
    }
    if sheet.is_empty() {
      cell
    } else {
      "\{sheet}!\{cell}"
    }
  } else {
    let (s1, c1, ext1) = split_odf_sheet_cell(inner[:colon_pos])
    let (s2, c2, ext2) = split_odf_sheet_cell(inner[colon_pos + 1:])
    if ext1 || ext2 {
      warnings.push(
        "External range reference preserved without fetch: [\{inner}]",
      )
      return "\{c1}:\{c2}"
    }
    if s1.is_empty() && s2.is_empty() {
      "\{c1}:\{c2}"
    } else if !s1.is_empty() && (s2.is_empty() || s1 == s2) {
      "\{s1}!\{c1}:\{c2}"
    } else if s1.is_empty() && !s2.is_empty() {
      "\{s2}!\{c1}:\{c2}"
    } else {
      "\{s1}:\{s2}!\{c1}:\{c2}"
    }
  }
}

///|
fn strip_known_fn_prefix(expr : String, warnings : Array[String]) -> String {
  let prefixes = [
    ("COM.MICROSOFT.", false),
    ("ORG.OPENOFFICE.", true),
    ("ORG.LIBREOFFICE.", true),
  ]
  let mut out = expr
  for item in prefixes {
    let (prefix, warn) = item
    if out.to_upper().contains(prefix) {
      let buf = StringBuilder()
      let upper = out.to_upper()
      let plen = prefix.length()
      let mut i = 0
      let mut in_str = false
      while i < out.length() {
        let ch = out[i]
        if ch == '"' {
          in_str = !in_str
          buf.write_char('"')
          i += 1
          continue
        }
        if !in_str && i + plen <= upper.length() && upper[i:i + plen] == prefix {
          if warn {
            warnings.push("Stripped ODF function prefix \{prefix}")
          }
          i += plen
          continue
        }
        if out.get_char(i) is Some(c) {
          buf.write_char(c)
          i += if c.to_int() > 0xffff { 2 } else { 1 }
        } else {
          i += 1
        }
      }
      out = buf.to_string()
    }
  }
  out
}

///|
/// Converts an OpenFormula string (e.g. `of:=SUM([.A1:.A3]; [Sheet2.B1])`) into
/// Excel OOXML formula syntax (`SUM(A1:A3, Sheet2!B1)`) following ONLYOFFICE
/// `formulasconvert_odf.cpp` conventions.
pub fn convert_openformula(raw : String) -> (String, Array[String]) {
  let warnings : Array[String] = []
  let trimmed = raw.trim(chars=" \t\r\n").to_owned()
  let lower = trimmed.to_lower()
  let body = if lower.has_prefix("of:=") {
    trimmed[4:].to_owned()
  } else if lower.has_prefix("oooc:=") {
    trimmed[6:].to_owned()
  } else if lower.has_prefix("msoxl:=") {
    return (trimmed[7:].to_owned(), warnings)
  } else if lower.has_prefix("=") {
    trimmed[1:].to_owned()
  } else {
    warnings.push("Formula lacked recognized OpenFormula prefix")
    trimmed
  }
  let out = StringBuilder()
  let mut i = 0
  let mut in_str = false
  while i < body.length() {
    let ch = body[i]
    if in_str {
      out.write_char(ch.to_int().to_char().unwrap_or(' '))
      if ch == '"' {
        if i + 1 < body.length() && body[i + 1] == '"' {
          out.write_char('"')
          i += 2
          continue
        }
        in_str = false
      }
      i += 1
      continue
    }
    if ch == '"' {
      in_str = true
      out.write_char('"')
      i += 1
      continue
    }
    if ch == '[' {
      let start = i + 1
      let mut j = start
      let mut in_q = false
      while j < body.length() {
        let jc = body[j]
        if jc == '\'' {
          if in_q && j + 1 < body.length() && body[j + 1] == '\'' {
            j += 2
            continue
          }
          in_q = !in_q
          j += 1
          continue
        }
        if jc == ']' && !in_q {
          break
        }
        j += 1
      }
      if j < body.length() {
        out.write_string(convert_odf_ref(body[start:j].to_owned(), warnings))
        i = j + 1
        continue
      }
      warnings.push("Unterminated bracket reference in OpenFormula")
      out.write_char('[')
      i += 1
      continue
    }
    if ch == ';' {
      out.write_char(',')
      i += 1
      continue
    }
    if body.get_char(i) is Some(c) {
      out.write_char(c)
      i += if c.to_int() > 0xffff { 2 } else { 1 }
    } else {
      i += 1
    }
  }
  let normalized = strip_known_fn_prefix(out.to_string(), warnings)
  (normalized, warnings)
}
