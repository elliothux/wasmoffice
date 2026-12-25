///|
fn detect_legacy_format(
  bytes : Bytes,
  budget : @common.ImportBudget,
) -> String raise @failure.Failure {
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
    return "rtf"
  }
  if is_zip_magic(bytes) {
    return "xlsb"
  }
  if is_ole2(bytes) {
    let doc = open_ole2_unchecked(bytes, budget, "OLE2")
    if doc.find_ci("WordDocument") is Some(_) {
      return "doc"
    }
    if doc.find_ci("Workbook") is Some(_) || doc.find_ci("Book") is Some(_) {
      return "xls"
    }
    if doc.find_ci("PowerPoint Document") is Some(_) {
      return "ppt"
    }
    if doc.find_ci("FileHeader") is Some(_) {
      return "hwp"
    }
    for entry in doc.entries() {
      let lower = entry.path.to_lower()
      if lower.has_prefix("__substg1.0_") ||
        lower.has_prefix("__properties_version1.0") {
        return "msg"
      }
    }
    @failure.reject(
      "unsupported-format", "Unrecognized OLE2 compound document format",
    )
  }
  if s < bytes.length() && bytes[s] == b'<' {
    let sample_end = (s + 4096).min(bytes.length())
    let (head, _) = @common.decode_charset(
      bytes[s:sample_end].to_owned(),
      "utf-8",
    )
    if head.contains("wordDocument") {
      return "word2003xml"
    }
    if head.contains("Workbook") {
      return "excel2003xml"
    }
  }
  @failure.reject("unsupported-format", "Unrecognized legacy document format")
}

///|
/// Dispatches a legacy/binary document to the matching importer by explicit
/// `format` or content-based magic/container inspection.
pub fn import_legacy(
  bytes : Bytes,
  format? : String,
  budget~ : @common.ImportBudget = @common.ImportBudget::default(),
) -> @common.ImportResult raise @failure.Failure {
  let fmt = match format {
    Some(raw) if !raw.trim(chars=" \t\r\n").is_empty() =>
      raw.trim(chars=" \t\r\n").to_owned().to_lower()
    _ => detect_legacy_format(bytes, budget)
  }
  match fmt {
    "rtf" => import_rtf(bytes, budget~)
    "word2003xml" | "word-2003-xml" | "wml" | "wordml" =>
      import_word2003_xml(bytes, budget~)
    "excel2003xml" | "excel-2003-xml" | "spreadsheetml" =>
      import_excel2003_xml(bytes, budget~)
    "doc" | "dot" => import_doc(bytes, budget~)
    "xls" | "xlt" => import_xls(bytes, budget~)
    "xlsb" => import_xlsb(bytes, budget~)
    "ppt" | "pot" | "pps" => import_ppt(bytes, budget~)
    "hwp" => import_hwp(bytes, budget~)
    "msg" => import_msg(bytes, budget~)
    _ =>
      @failure.reject("unsupported-format", "Unsupported legacy format: \{fmt}")
  }
}
