///|
fn skip_ws_and_bom(text : String) -> StringView {
  let start0 = if text.has_prefix("\u{feff}") { 1 } else { 0 }
  let mut i = start0
  while i < text.length() && is_ascii_ws(text[i].to_int()) {
    i += 1
  }
  text[i:]
}

///|
fn is_header_name_char(ch : Int32) -> Bool {
  (ch >= 'A'.to_int() && ch <= 'Z'.to_int()) ||
  (ch >= 'a'.to_int() && ch <= 'z'.to_int()) ||
  (ch >= '0'.to_int() && ch <= '9'.to_int()) ||
  ch == '-'.to_int()
}

///|
fn looks_like_mime_or_eml(text : String) -> ProbeFormat? {
  let body = skip_ws_and_bom(text).to_owned()
  let mut has_mime_version = false
  let mut has_from = false
  let mut has_to = false
  let mut has_subject = false
  let mut has_date = false
  let mut has_message_id = false
  let mut is_multipart_related = false
  let mut seen_header_count = 0
  let mut saw_blank = false
  let mut cursor = 0
  let mut in_continuation = false
  let mut last_header = ""
  while cursor < body.length() {
    let nl = match body[cursor:].find("\n") {
      Some(rel) => cursor + rel
      None => body.length()
    }
    let raw_line = if nl > cursor && body[nl - 1] == '\r' {
      body[cursor:nl - 1]
    } else {
      body[cursor:nl]
    }
    if raw_line.is_empty() {
      saw_blank = true
      break
    }
    let first = raw_line[0].to_int()
    if (first == ' '.to_int() || first == '\t'.to_int()) && in_continuation {
      if last_header == "content-type" &&
        raw_line.to_owned().to_lower().contains("multipart/related") {
        is_multipart_related = true
      }
      cursor = if nl < body.length() { nl + 1 } else { nl }
      continue
    }
    let colon = match raw_line.find(":") {
      Some(idx) if idx > 0 => idx
      _ => return None
    }
    let name_view = raw_line[:colon]
    for i = 0; i < name_view.length(); i = i + 1 {
      if !is_header_name_char(name_view[i].to_int()) {
        return None
      }
    }
    let name = name_view.to_owned().to_lower()
    let val = raw_line[colon + 1:].to_owned().to_lower()
    last_header = name
    in_continuation = true
    seen_header_count += 1
    match name {
      "mime-version" => has_mime_version = true
      "from" => has_from = true
      "to" => has_to = true
      "subject" => has_subject = true
      "date" => has_date = true
      "message-id" => has_message_id = true
      "content-type" =>
        if val.contains("multipart/related") {
          is_multipart_related = true
        }
      _ => ()
    }
    if seen_header_count > 64 {
      break
    }
    cursor = if nl < body.length() { nl + 1 } else { nl }
  }
  if !saw_blank && seen_header_count < 2 {
    return None
  }
  if is_multipart_related && (has_mime_version || has_from) {
    return Some(Mhtml)
  }
  let email_markers = (if has_from { 1 } else { 0 }) +
    (if has_to { 1 } else { 0 }) +
    (if has_subject { 1 } else { 0 }) +
    (if has_date { 1 } else { 0 }) +
    (if has_message_id { 1 } else { 0 }) +
    (if has_mime_version { 1 } else { 0 })
  if email_markers >= 2 && (has_from || has_message_id || has_mime_version) {
    return Some(Eml)
  }
  None
}

///|
fn detect_ext_text_format(text : String) -> ProbeFormat? {
  let trimmed = skip_ws_and_bom(text).to_owned()
  let lower = trimmed[:trimmed.length().min(2048)].to_owned().to_lower()
  if lower.has_prefix("{\\rtf") {
    return Some(Rtf)
  }
  if lower.has_prefix("<?xml") || lower.has_prefix("<") {
    if lower.contains("progid=\"word.document\"") ||
      lower.contains("progid='word.document'") ||
      lower.contains("http://schemas.microsoft.com/office/word/2003/wordml") {
      return Some(Word2003Xml)
    }
    if lower.contains("progid=\"excel.sheet\"") ||
      lower.contains("progid='excel.sheet'") ||
      lower.contains("urn:schemas-microsoft-com:office:spreadsheet") {
      return Some(Excel2003Xml)
    }
  }
  looks_like_mime_or_eml(text)
}

///|
fn probe_ext_text(
  reader : ProbeReader,
  header : BytesView,
  text : String,
  hint : ProbeHint,
) -> ProbeReport? {
  let _ = header
  guard detect_ext_text_format(text) is Some(fmt) else { return None }
  let (container, risk_msg, diag_code, diag_msg) = match fmt {
    Rtf =>
      (
        "rtf", "RTF import approximates complex controls and embedded objects", "rtf-detected",
        "RTF document detected; requires legacy importer module",
      )
    Word2003Xml =>
      (
        "xml", "Word 2003 XML import approximates legacy layout features", "word2003xml-detected",
        "Word 2003 XML document detected; requires legacy importer module",
      )
    Excel2003Xml =>
      (
        "xml", "Excel 2003 XML import approximates legacy styling and formulas",
        "excel2003xml-detected", "Excel 2003 XML workbook detected; requires legacy importer module",
      )
    Mhtml =>
      (
        "mime", "MHTML is sanitized into DOCX; scripts and remote tracking images are stripped",
        "mhtml-detected", "MHTML archive detected; requires publication importer module",
      )
    Eml =>
      (
        "mime", "EML is sanitized into DOCX; scripts, attachments, and remote images are restricted",
        "eml-detected", "EML message detected; requires publication importer module",
      )
    _ => return None
  }
  reader.add_risk("fidelity-loss", "", risk_msg)
  reader.add_diagnostic(diag_code, "info", "", diag_msg, "import")
  let report = reader.report(
    fmt,
    Ok,
    Some(false),
    container,
    ProbeMetadata::empty(),
  )
  Some(apply_hint_checks(report, hint))
}
