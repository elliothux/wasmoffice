///|
fn filename_hint_format(filename : String) -> ProbeFormat? {
  let slash = filename.rev_find("/")
  let backslash = filename.rev_find("\\")
  let leaf_start = match (slash, backslash) {
    (Some(a), Some(b)) => a.max(b) + 1
    (Some(a), None) => a + 1
    (None, Some(b)) => b + 1
    (None, None) => 0
  }
  let leaf = filename[leaf_start:].to_owned()
  guard leaf.rev_find(".") is Some(dot) else { return None }
  match leaf[dot + 1:].to_lower() {
    "docx" | "docm" | "dotx" | "dotm" => Some(Docx)
    "xlsx" | "xlsm" | "xltx" | "xltm" => Some(Xlsx)
    "pptx" | "pptm" | "potx" | "potm" | "ppsx" | "ppsm" => Some(Pptx)
    "pdf" => Some(Pdf)
    "md" | "markdown" => Some(Markdown)
    "html" | "htm" => Some(Html)
    "odt" => Some(Odt)
    "ott" => Some(Ott)
    "ods" => Some(Ods)
    "ots" => Some(Ots)
    "odp" => Some(Odp)
    "otp" => Some(Otp)
    "hwpx" => Some(Hwpx)
    "vsdx" | "vsdm" | "vstx" | "vssx" => Some(Vsdx)
    "epub" => Some(Epub)
    "mht" | "mhtml" => Some(Mhtml)
    "eml" => Some(Eml)
    "doc" | "dot" => Some(Doc)
    "xls" | "xlt" => Some(Xls)
    "xlsb" => Some(Xlsb)
    "ppt" | "pot" | "pps" => Some(Ppt)
    "rtf" => Some(Rtf)
    "hwp" => Some(Hwp)
    "msg" => Some(Msg)
    "pages" => Some(Pages)
    "numbers" => Some(Numbers)
    "key" | "keynote" => Some(Keynote)
    _ => None
  }
}

///|
fn mime_hint_format(mime : String) -> ProbeFormat? {
  let base = match mime.find(";") {
    Some(idx) => mime[:idx].to_owned()
    None => mime
  }
  match base.trim(chars=" \t\r\n").to_lower() {
    "application/pdf" => Some(Pdf)
    "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
    | "application/vnd.ms-word.document.macroenabled.12"
    | "application/vnd.openxmlformats-officedocument.wordprocessingml.template"
    | "application/vnd.ms-word.template.macroenabled.12" => Some(Docx)
    "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
    | "application/vnd.ms-excel.sheet.macroenabled.12"
    | "application/vnd.openxmlformats-officedocument.spreadsheetml.template"
    | "application/vnd.ms-excel.template.macroenabled.12" => Some(Xlsx)
    "application/vnd.openxmlformats-officedocument.presentationml.presentation"
    | "application/vnd.ms-powerpoint.presentation.macroenabled.12"
    | "application/vnd.openxmlformats-officedocument.presentationml.template"
    | "application/vnd.ms-powerpoint.template.macroenabled.12"
    | "application/vnd.openxmlformats-officedocument.presentationml.slideshow"
    | "application/vnd.ms-powerpoint.slideshow.macroenabled.12" => Some(Pptx)
    "text/markdown" => Some(Markdown)
    "text/html" => Some(Html)
    "application/vnd.oasis.opendocument.text" => Some(Odt)
    "application/vnd.oasis.opendocument.text-template" => Some(Ott)
    "application/vnd.oasis.opendocument.spreadsheet" => Some(Ods)
    "application/vnd.oasis.opendocument.spreadsheet-template" => Some(Ots)
    "application/vnd.oasis.opendocument.presentation" => Some(Odp)
    "application/vnd.oasis.opendocument.presentation-template" => Some(Otp)
    "application/hwp+zip" => Some(Hwpx)
    "application/vnd.visio" | "application/vnd.ms-visio.drawing.main+xml" =>
      Some(Vsdx)
    "application/epub+zip" => Some(Epub)
    "multipart/related" => Some(Mhtml)
    "message/rfc822" => Some(Eml)
    "application/msword" => Some(Doc)
    "application/vnd.ms-excel" => Some(Xls)
    "application/vnd.ms-excel.sheet.binary.macroenabled.12" => Some(Xlsb)
    "application/vnd.ms-powerpoint" => Some(Ppt)
    "application/rtf" | "text/rtf" => Some(Rtf)
    "application/vnd.hancom.hwp" | "application/x-hwp" => Some(Hwp)
    "application/vnd.ms-outlook" => Some(Msg)
    "application/x-iwork-pages-sffpages" => Some(Pages)
    "application/x-iwork-numbers-sffnumbers" => Some(Numbers)
    "application/x-iwork-keynote-sffkey" => Some(Keynote)
    _ => None
  }
}

///|
fn push_report_diagnostic(
  report : ProbeReport,
  diagnostic : ProbeDiagnostic,
) -> ProbeReport {
  if report.diagnostics.length() >= MaxProbeDiagnostics {
    return { ..report, diagnostics_truncated: true, }
  }
  let diagnostics = report.diagnostics.copy()
  diagnostics.push(diagnostic)
  { ..report, diagnostics, }
}

///|
fn apply_hint_checks(report : ProbeReport, hint : ProbeHint) -> ProbeReport {
  let mismatches = fn(expected : ProbeFormat?) {
    match expected {
      Some(fmt) =>
        (report.format != Unknown && fmt != report.format) ||
        (report.format == Unknown && report.status == Unsupported) ||
        (
          is_markup_format(fmt) &&
          ["pdf", "ole", "zip"].contains(report.container)
        )
      None => false
    }
  }
  let ext_mismatch = match hint.filename {
    Some(name) => mismatches(filename_hint_format(name))
    None => false
  }
  let mime_mismatch = match hint.mime {
    Some(mime) => mismatches(mime_hint_format(mime))
    None => false
  }
  if ext_mismatch || mime_mismatch {
    let message = if ext_mismatch {
      "Filename extension does not match detected container format"
    } else {
      "MIME type hint does not match detected container format"
    }
    return push_report_diagnostic(report, {
      code: "extension-mismatch",
      severity: "warning",
      part: "",
      message,
      action: "trust-container",
    })
  }
  report
}

///|
pub fn probe_bytes(
  bytes : Bytes,
  budget~ : ProbeBudget = ProbeBudget::default(),
  hint~ : ProbeHint = ProbeHint::default(),
) -> ProbeReport raise @failure.Failure {
  probe_source(
    bytes.length().to_int64(),
    (offset, length) => {
      guard offset >= 0L &&
        length >= 0 &&
        offset <= 2147483647L &&
        offset + length.to_int64() <= bytes.length().to_int64() else {
        @failure.reject("malformed-package", "Truncated byte range")
      }
      let start = offset.to_int()
      bytes[start:start + length]
    },
    budget~,
    hint~,
  )
}

///|
pub fn probe_source(
  size : Int64,
  read_at : (Int64, Int32) -> BytesView raise @failure.Failure,
  budget~ : ProbeBudget = ProbeBudget::default(),
  hint~ : ProbeHint = ProbeHint::default(),
  cache? : ProbeCache,
) -> ProbeReport raise @failure.Failure {
  guard size >= 0L else {
    @failure.reject("invalid-source", "Source size must be nonnegative")
  }
  guard budget.max_read_bytes >= 0L &&
    budget.max_range_requests >= 0 &&
    budget.max_metadata_inflate_bytes >= 0 else {
    @failure.reject("invalid-budget", "Probe budgets must be nonnegative")
  }
  let reader = ProbeReader::new(size, read_at, budget, cache?)
  if size == 0L {
    reader.add_diagnostic(
      "empty-input", "error", "", "Input source is empty", "reject",
    )
    return reader.report(
      Unknown,
      Corrupt,
      None,
      "empty",
      ProbeMetadata::empty(),
    )
  }
  let header_len = size.min(1024L).to_int()
  let header = match reader.read(0L, header_len, "header") {
    Ok(bytes) => bytes
    BudgetExceeded => {
      reader.add_diagnostic(
        "probe-budget-exceeded", "warning", "", "Read budget exceeded before reading container header",
        "increase-budget",
      )
      return reader.report(
        Unknown,
        Incomplete,
        None,
        "unknown",
        ProbeMetadata::empty(),
      )
    }
    Truncated => {
      reader.add_diagnostic(
        "truncated-source", "error", "", "Header range is truncated", "reject",
      )
      return reader.report(
        Unknown,
        Corrupt,
        None,
        "unknown",
        ProbeMetadata::empty(),
      )
    }
  }
  reader.header = Some(header)
  let report = if header.length() >= 5 && header[:5] == b"%PDF-" {
    apply_hint_checks(probe_pdf(reader, header), hint)
  } else if header.length() >= 8 &&
    header[:8] == b"\xd0\xcf\x11\xe0\xa1\xb1\x1a\xe1" {
    apply_hint_checks(probe_ole(reader, header), hint)
  } else if header.length() >= 4 &&
    (
      u32_le(header, 0) == 0x04034b50U ||
      u32_le(header, 0) == 0x06054b50U ||
      u32_le(header, 0) == 0x08074b50U
    ) {
    apply_hint_checks(probe_ooxml(reader, hint), hint)
  } else if find_bytes(header, b"%PDF-") is Some(_) {
    apply_hint_checks(probe_pdf(reader, header), hint)
  } else {
    probe_markup(reader, header, hint)
  }
  report
}
