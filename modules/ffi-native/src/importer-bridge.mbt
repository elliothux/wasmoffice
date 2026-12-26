///|
priv struct ImporterContext {
  output : @common.OutputBytes
  mut closed : Bool
}

///|
#derive(ToJson)
priv struct NativeImportResponse {
  targetFormat : String
  template : Bool
  previewOnly : Bool
  previewAvailable : Bool
  diagnostics : Array[@imp_common.ImportDiagnostic]
  lossReport : Array[@imp_common.ImportLossItem]
}

///|
fn ImporterContext::new() -> ImporterContext {
  { output: @common.OutputBytes::new(), closed: false, }
}

///|
fn parse_imp_opt_i64(
  fields : Map[String, Json],
  key : String,
  fallback : Int64,
) -> Int64 raise @failure.Failure {
  match fields.get(key) {
    None | Some(Null) => fallback
    Some(Number(v, ..)) => {
      let i = v.to_int64()
      guard v >= 0.0 && v <= 9007199254740991.0 && i.to_double() == v else {
        @failure.reject("invalid-operation", "Invalid budget field: \{key}")
      }
      i.min(fallback)
    }
    _ => @failure.reject("invalid-operation", "Invalid budget field: \{key}")
  }
}

///|
fn parse_imp_opt_i32(
  fields : Map[String, Json],
  key : String,
  fallback : Int32,
) -> Int32 raise @failure.Failure {
  match fields.get(key) {
    None | Some(Null) => fallback
    Some(Number(v, ..)) => {
      let i = v.to_int()
      guard v >= 0.0 && v <= 2147483647.0 && i.to_double() == v else {
        @failure.reject("invalid-operation", "Invalid budget field: \{key}")
      }
      i.min(fallback)
    }
    _ => @failure.reject("invalid-operation", "Invalid budget field: \{key}")
  }
}

///|
fn parse_imp_budget(
  json : Json,
) -> @imp_common.ImportBudget raise @failure.Failure {
  let d = @imp_common.ImportBudget::default()
  guard json is Object(root) else { return d }
  match root.get("budget") {
    None | Some(Null) => d
    Some(Object(b)) => {
      let max_inflate = parse_imp_opt_i64(
        b,
        "maxInflateBytes",
        d.total_inflate_bytes,
      )
      let max_output = parse_imp_opt_i64(
        b,
        "maxOutputBytes",
        d.max_output_bytes,
      )
      {
        ..d,
        total_inflate_bytes: max_inflate,
        entry_bytes: d.entry_bytes.min(max_inflate),
        max_objects: parse_imp_opt_i32(b, "maxObjects", d.max_objects),
        max_pixels: parse_imp_opt_i64(b, "maxPixels", d.max_pixels),
        max_steps: parse_imp_opt_i32(b, "maxSteps", d.max_steps),
        max_output_bytes: max_output,
      }
    }
    _ => @failure.reject("invalid-operation", "Invalid budget object")
  }
}

///|
fn parse_imp_opt_string(
  fields : Map[String, Json],
  key : String,
) -> String? raise @failure.Failure {
  match fields.get(key) {
    None | Some(Null) => None
    Some(String(s)) => Some(s)
    _ => @failure.reject("invalid-operation", "Invalid string field: \{key}")
  }
}

///|
fn parse_imp_opt_bool(
  fields : Map[String, Json],
  key : String,
) -> Bool raise @failure.Failure {
  match fields.get(key) {
    None | Some(Null) => false
    Some(True) => true
    Some(False) => false
    _ => @failure.reject("invalid-operation", "Invalid boolean field: \{key}")
  }
}

///|
fn detect_native_import_format(
  bytes : Bytes,
  budget : @imp_common.ImportBudget,
) -> String? {
  if bytes.length() >= 4 &&
    bytes[0] == b'P' &&
    bytes[1] == b'K' &&
    (bytes[2] == b'\x03' || bytes[2] == b'\x05' || bytes[2] == b'\x07') {
    let zip = @imp_common.SafeZip::open(bytes, budget) catch {
      _ => return None
    }
    defer zip.close()
    let mime_opt = zip.read_ci("mimetype") catch { _ => None }
    if mime_opt is Some(raw) {
      let (mt, _) = @imp_common.decode_charset(raw, "utf-8")
      let lower = mt.trim(chars=" \t\r\n").to_owned().to_lower()
      if lower.contains("opendocument.text") {
        return Some("odt")
      }
      if lower.contains("opendocument.spreadsheet") {
        return Some("ods")
      }
      if lower.contains("opendocument.presentation") {
        return Some("odp")
      }
      if lower.contains("epub") {
        return Some("epub")
      }
    }
    if zip.find_ci("META-INF/container.xml") is Some(_) {
      return Some("epub")
    }
    if zip.find_ci("Contents/header.xml") is Some(_) ||
      zip.find_ci("Contents/content.hpf") is Some(_) ||
      zip.find_ci("Contents/section0.xml") is Some(_) {
      return Some("hwpx")
    }
    if zip.find_ci("visio/document.xml") is Some(_) ||
      zip.find_ci("visio/pages/pages.xml") is Some(_) {
      return Some("vsdx")
    }
    if zip.find_ci("xl/workbook.bin") is Some(_) {
      return Some("xlsb")
    }
    let names = zip.names() catch { _ => [] }
    for name in names {
      let lower = name.to_lower()
      if lower.contains(".pages/") || lower.has_suffix("pages.iwa") {
        return Some("pages")
      }
      if lower.contains(".numbers/") || lower.has_suffix("numbers.iwa") {
        return Some("numbers")
      }
      if lower.contains(".key/") ||
        lower.contains(".keynote/") ||
        lower.has_suffix("keynote.iwa") {
        return Some("keynote")
      }
    }
    return None
  }
  if bytes.length() >= 8 && bytes[:8] == b"\xd0\xcf\x11\xe0\xa1\xb1\x1a\xe1" {
    return Some("legacy")
  }
  let mut s = 0
  while s < bytes.length() &&
        (
          bytes[s] == b' ' ||
          bytes[s] == b'\t' ||
          bytes[s] == b'\r' ||
          bytes[s] == b'\n'
        ) {
    s += 1
  }
  if s + 5 <= bytes.length() && bytes[s:s + 5] == b"{\\rtf" {
    return Some("rtf")
  }
  if s < bytes.length() && bytes[s] == b'<' {
    let end = (s + 4096).min(bytes.length())
    let (head, _) = @imp_common.decode_charset(bytes[s:end].to_owned(), "utf-8")
    if head.contains("wordDocument") {
      return Some("word2003xml")
    }
    if head.contains("Workbook") {
      return Some("excel2003xml")
    }
  }
  let (headers, _) = @imp_common.split_mime_message(bytes)
  for pair in headers {
    if pair.0 == "content-type" &&
      pair.1.to_lower().contains("multipart/related") {
      return Some("mhtml")
    }
    if pair.0 == "from" || pair.0 == "subject" || pair.0 == "mime-version" {
      return Some("eml")
    }
  }
  None
}

///|
fn ImporterContext::call(
  self : ImporterContext,
  input : String,
  inputs : @common.InputBytes,
) -> String {
  self.output.clear()
  @common.response(() => {
    errdefer self.output.clear()
    guard !self.closed else {
      @failure.reject("closed-session", "Session is closed")
    }
    let req = @common.parse_request(input)
    guard req is Object(fields) else {
      @failure.reject("invalid-operation", "Expected JSON request object")
    }
    let op = @common.field_string(req, "operation")
    guard op == "importBytes" else {
      @failure.reject("invalid-operation", "Unknown importer operation: \{op}")
    }
    let slot = @common.field_int(req, "bytes")
    let bytes = inputs.read({ value: slot, }, @common.InputByteBudget)
    let budget = parse_imp_budget(req)
    let prefer_preview = parse_imp_opt_bool(fields, "preferPreview")
    let fmt = match parse_imp_opt_string(fields, "format") {
      Some(s) if !s.trim(chars=" \t\r\n").is_empty() =>
        s.trim(chars=" \t\r\n").to_owned().to_lower()
      _ =>
        match detect_native_import_format(bytes, budget) {
          Some(detected) => detected
          None =>
            @failure.reject(
              "unsupported-format", "Could not detect external import format",
            )
        }
    }
    let res = match fmt {
      "odt" | "ott" => @imp_odf.import_odt(bytes, budget~)
      "ods" | "ots" => @imp_odf.import_ods(bytes, budget~)
      "odp" | "otp" => @imp_odf.import_odp(bytes, budget~)
      "hwpx" => @imp_xml.import_hwpx(bytes, budget~)
      "vsdx" | "vsdm" | "vstx" | "vssx" => @imp_xml.import_vsdx(bytes, budget~)
      "epub" => @imp_pub.import_epub(bytes, budget~)
      "mhtml" | "mht" => @imp_pub.import_mhtml(bytes, budget~)
      "eml" => @imp_pub.import_eml(bytes, budget~)
      "legacy" => @imp_legacy.import_legacy(bytes, budget~)
      "rtf"
      | "word2003xml"
      | "word-2003-xml"
      | "wml"
      | "wordml"
      | "excel2003xml"
      | "excel-2003-xml"
      | "spreadsheetml"
      | "doc"
      | "dot"
      | "xls"
      | "xlt"
      | "xlsb"
      | "ppt"
      | "pot"
      | "pps"
      | "hwp"
      | "msg" => @imp_legacy.import_legacy(bytes, format=fmt, budget~)
      "pages" | "numbers" | "keynote" | "key" =>
        @imp_iwork.import_iwork(bytes, format=fmt, prefer_preview~, budget~)
      _ =>
        @failure.reject(
          "unsupported-format",
          "Unsupported import format: \{fmt}",
        )
    }
    ignore(self.output.add(res.package_bytes))
    let preview_available = res.preview_pdf_bytes is Some(_)
    if !res.preview_only && res.preview_pdf_bytes is Some(pdf) {
      ignore(self.output.add(pdf))
    }
    let resp : NativeImportResponse = {
      targetFormat: res.target_format,
      template: res.template,
      previewOnly: res.preview_only,
      previewAvailable: preview_available,
      diagnostics: res.diagnostics,
      lossReport: res.loss_report,
    }
    ToJson::to_json(resp)
  })
}

///|
fn ImporterContext::take_output(self : ImporterContext, slot : Int32) -> Bytes? {
  self.output.take(slot)
}

///|
fn ImporterContext::close(self : ImporterContext) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  self.output.clear()
}
