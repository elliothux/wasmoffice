///|
fn classify_main_content_type(content_type : String) -> (ProbeFormat, Bool)? {
  let ct = content_type.to_lower()
  match ct {
    "application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml" =>
      Some((Docx, false))
    "application/vnd.openxmlformats-officedocument.wordprocessingml.template.main+xml" =>
      Some((Docx, false))
    "application/vnd.ms-word.document.macroenabled.main+xml" =>
      Some((Docx, true))
    "application/vnd.ms-word.template.macroenabledtemplate.main+xml" =>
      Some((Docx, true))
    "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml" =>
      Some((Xlsx, false))
    "application/vnd.openxmlformats-officedocument.spreadsheetml.template.main+xml" =>
      Some((Xlsx, false))
    "application/vnd.ms-excel.sheet.macroenabled.main+xml" => Some((Xlsx, true))
    "application/vnd.ms-excel.template.macroenabled.main+xml" =>
      Some((Xlsx, true))
    "application/vnd.ms-excel.sheet.binary.macroenabled.main"
    | "application/vnd.ms-excel.sheet.binary.main"
    | "application/vnd.ms-excel.sheet.binary.macroenabled.12" =>
      Some((Xlsb, true))
    "application/vnd.ms-visio.drawing.main+xml"
    | "application/vnd.ms-visio.template.main+xml"
    | "application/vnd.ms-visio.stencil.main+xml" => Some((Vsdx, false))
    "application/vnd.ms-visio.drawing.macroenabled.main+xml"
    | "application/vnd.ms-visio.template.macroenabled.main+xml"
    | "application/vnd.ms-visio.stencil.macroenabled.main+xml" =>
      Some((Vsdx, true))
    "application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml" =>
      Some((Pptx, false))
    "application/vnd.openxmlformats-officedocument.presentationml.template.main+xml" =>
      Some((Pptx, false))
    "application/vnd.openxmlformats-officedocument.presentationml.slideshow.main+xml" =>
      Some((Pptx, false))
    "application/vnd.ms-powerpoint.presentation.macroenabled.main+xml" =>
      Some((Pptx, true))
    "application/vnd.ms-powerpoint.template.macroenabled.main+xml" =>
      Some((Pptx, true))
    "application/vnd.ms-powerpoint.slideshow.macroenabled.main+xml" =>
      Some((Pptx, true))
    _ => None
  }
}

///|
fn is_safe_zip_path(name : String) -> Bool {
  if name.is_empty() ||
    name.has_prefix("/") ||
    name.contains("\\") ||
    name.contains("\u0000") {
    return false
  }
  let trimmed = if name.has_suffix("/") {
    name[:name.length() - 1]
  } else {
    name[:]
  }
  if trimmed.is_empty() {
    return false
  }
  for seg in trimmed.split("/") {
    if seg.is_empty() || seg == "." || seg == ".." {
      return false
    }
  }
  true
}

///|
fn has_uri_scheme(target : String) -> Bool {
  let lower = target.to_lower()
  lower.has_prefix("http://") ||
  lower.has_prefix("https://") ||
  lower.has_prefix("file://") ||
  lower.has_prefix("ftp://") ||
  lower.has_prefix("javascript:") ||
  lower.has_prefix("vbscript:") ||
  lower.has_prefix("data:") ||
  lower.has_prefix("//") ||
  lower.has_prefix("\\\\")
}

///|
fn resolve_rel_target(owner_part : String, target : String) -> String? {
  if target.is_empty() || target.contains("\\") || target.contains("\u0000") {
    return None
  }
  let parts : Array[String] = []
  let clean = if target.has_prefix("/") {
    target[1:]
  } else {
    if owner_part.rev_find("/") is Some(slash) {
      for seg in owner_part[:slash].split("/") {
        let s = seg.to_owned()
        if !s.is_empty() {
          parts.push(s)
        }
      }
    }
    target[:]
  }
  for seg in clean.split("/") {
    let s = seg.to_owned()
    if s.is_empty() || s == "." {
      continue
    }
    if s == ".." {
      if parts.is_empty() {
        return None
      }
      ignore(parts.pop())
    } else {
      parts.push(s)
    }
  }
  if parts.is_empty() {
    None
  } else {
    Some(parts.join("/"))
  }
}

///|
fn odf_format_from_mime(mime : String) -> ProbeFormat? {
  match mime.trim(chars=" \t\r\n").to_lower() {
    "application/vnd.oasis.opendocument.text" => Some(Odt)
    "application/vnd.oasis.opendocument.text-template" => Some(Ott)
    "application/vnd.oasis.opendocument.spreadsheet" => Some(Ods)
    "application/vnd.oasis.opendocument.spreadsheet-template" => Some(Ots)
    "application/vnd.oasis.opendocument.presentation" => Some(Odp)
    "application/vnd.oasis.opendocument.presentation-template" => Some(Otp)
    _ => None
  }
}

///|
fn check_rels_entry_safety(
  reader : ProbeReader,
  entries : Map[String, ZipEntry],
  lower_names : Map[String, String],
  central_start : Int64,
  owner_part : String,
  rels_part : String,
  visited : Set[String],
) -> ProbeReport? raise @failure.Failure {
  let rels_key = rels_part.to_lower()
  guard lower_names.get(rels_key) is Some(actual) else { return None }
  if visited.contains(rels_key) {
    return Some(
      fail_zip(
        reader,
        Corrupt,
        "cyclic-relationship",
        rels_part,
        "Cyclic relationship reference detected",
        encrypted=Some(false),
      ),
    )
  }
  visited.insert(rels_key)
  let bytes = match read_zip_entry(reader, entries[actual], central_start) {
    Ok(b) => b
    other => return Some(report_entry_read_failure(reader, other, actual))
  }
  let limit = reader.budget.max_metadata_inflate_bytes.to_int64()
  let doc = @xml.Document::parse(bytes, actual, 64, limit) catch {
    _ =>
      return Some(
        fail_zip(
          reader,
          Corrupt,
          "malformed-ooxml-metadata",
          actual,
          "Malformed relationship XML",
          encrypted=Some(false),
        ),
      )
  }
  let rels_ns = "http://schemas.openxmlformats.org/package/2006/relationships"
  for node in doc.nodes() {
    if node.parent != 0 || node.name != "Relationship" || node.uri != rels_ns {
      continue
    }
    guard node.attribute("Target") is Some(raw_target) else { continue }
    let mode = node.attribute("TargetMode").unwrap_or("Internal")
    if mode == "External" {
      reader.add_risk(
        "external-resource", actual, "Package contains external relationship target (never fetched)",
      )
      continue
    }
    if has_uri_scheme(raw_target) {
      return Some(
        fail_zip(
          reader,
          Corrupt,
          "implicit-external-reference",
          actual,
          "Internal relationship target uses an external URI scheme",
          encrypted=Some(false),
        ),
      )
    }
    guard resolve_rel_target(owner_part, raw_target) is Some(resolved) else {
      return Some(
        fail_zip(
          reader,
          Corrupt,
          "relationship-path-traversal",
          actual,
          "Relationship target escapes package root",
          encrypted=Some(false),
        ),
      )
    }
    let resolved_lower = resolved.to_lower()
    if resolved_lower == rels_key || visited.contains(resolved_lower) {
      return Some(
        fail_zip(
          reader,
          Corrupt,
          "cyclic-relationship",
          actual,
          "Relationship points back to itself or an ancestor relationship part",
          encrypted=Some(false),
        ),
      )
    }
  }
  None
}

///|
fn probe_odf_zip(
  reader : ProbeReader,
  entries : Map[String, ZipEntry],
  lower_names : Map[String, String],
  central_start : Int64,
  mime_text : String?,
) -> ProbeReport raise @failure.Failure {
  let inflate_limit = reader.budget.max_metadata_inflate_bytes.to_int64()
  let mime_fmt = mime_text.bind(odf_format_from_mime)
  let mut manifest_fmt : ProbeFormat? = None
  let mut encrypted = false
  if lower_names.get("meta-inf/manifest.xml") is Some(manifest_name) {
    let manifest_bytes = match
      read_zip_entry(reader, entries[manifest_name], central_start) {
      Ok(b) => b
      other => return report_entry_read_failure(reader, other, manifest_name)
    }
    let doc = @xml.Document::parse(
      manifest_bytes, manifest_name, 64, inflate_limit,
    ) catch {
      _ =>
        return fail_zip(
          reader,
          Corrupt,
          "malformed-odf-manifest",
          manifest_name,
          "Malformed ODF META-INF/manifest.xml",
          encrypted=Some(false),
        )
    }
    for node in doc.nodes() {
      if node.name == "encryption-data" {
        encrypted = true
      } else if node.name == "file-entry" {
        let manifest_ns = "urn:oasis:names:tc:opendocument:xmlns:manifest:1.0"
        if node.attribute("full-path", uri=manifest_ns) is Some(fp) {
          if fp == "/" {
            if node.attribute("media-type", uri=manifest_ns) is Some(mt) {
              manifest_fmt = odf_format_from_mime(mt)
            }
          } else if !is_safe_zip_path(fp) {
            return fail_zip(
              reader,
              Corrupt,
              "zip-path-traversal",
              manifest_name,
              "ODF manifest contains unsafe full-path",
              encrypted=Some(false),
            )
          }
        }
      }
    }
  }
  if mime_fmt is Some(a) && manifest_fmt is Some(b) && a != b {
    return fail_zip(
      reader,
      Conflict,
      "odf-mimetype-conflict",
      "META-INF/manifest.xml",
      "ODF mimetype entry disagrees with META-INF/manifest.xml",
      encrypted=Some(encrypted),
    )
  }
  let fmt = match (mime_fmt, manifest_fmt) {
    (Some(f), _) | (_, Some(f)) => f
    _ =>
      return fail_zip(
        reader,
        Unsupported,
        "unsupported-odf-mimetype",
        "mimetype",
        "Unsupported ODF document media type",
        encrypted=Some(encrypted),
      )
  }
  if encrypted {
    reader.add_risk(
      "write-blocked", "META-INF/manifest.xml", "Encrypted ODF container requires decryption before import",
    )
    reader.add_diagnostic(
      "encrypted-odf-container", "info", "META-INF/manifest.xml", "ODF manifest declares encryption-data entries",
      "decrypt",
    )
    return reader.report(
      fmt,
      Encrypted,
      Some(true),
      "zip",
      ProbeMetadata::empty(),
    )
  }
  if lower_names.get("content.xml") is None {
    return fail_zip(
      reader,
      Corrupt,
      "missing-odf-content",
      "content.xml",
      "ODF package is missing content.xml",
      encrypted=Some(false),
    )
  }
  reader.add_risk(
    "fidelity-loss", "content.xml", "ODF import may approximate page styles, complex shapes, and unverified spreadsheet formulas",
  )
  reader.add_diagnostic(
    "odf-package-detected", "info", "mimetype", "ODF package detected; requires odf importer module",
    "import",
  )
  reader.report(fmt, Ok, Some(false), "zip", ProbeMetadata::empty())
}

///|
fn probe_epub_zip(
  reader : ProbeReader,
  entries : Map[String, ZipEntry],
  lower_names : Map[String, String],
  central_start : Int64,
) -> ProbeReport raise @failure.Failure {
  let inflate_limit = reader.budget.max_metadata_inflate_bytes.to_int64()
  if lower_names.get("meta-inf/encryption.xml") is Some(enc_name) {
    match read_zip_entry(reader, entries[enc_name], central_start) {
      Ok(enc_bytes) =>
        if find_bytes(enc_bytes[:], b"EncryptedData") is Some(_) {
          reader.add_risk(
            "write-blocked", enc_name, "Encrypted EPUB resources cannot be imported without decryption",
          )
          reader.add_diagnostic(
            "encrypted-epub-container", "info", enc_name, "EPUB encryption.xml declares encrypted content",
            "decrypt",
          )
          return reader.report(
            Epub,
            Encrypted,
            Some(true),
            "zip",
            ProbeMetadata::empty(),
          )
        }
      other => return report_entry_read_failure(reader, other, enc_name)
    }
  }
  guard lower_names.get("meta-inf/container.xml") is Some(container_name) else {
    return fail_zip(
      reader,
      Corrupt,
      "missing-epub-container",
      "META-INF/container.xml",
      "EPUB package is missing META-INF/container.xml",
      encrypted=Some(false),
    )
  }
  let container_bytes = match
    read_zip_entry(reader, entries[container_name], central_start) {
    Ok(b) => b
    other => return report_entry_read_failure(reader, other, container_name)
  }
  let doc = @xml.Document::parse(
    container_bytes, container_name, 64, inflate_limit,
  ) catch {
    _ =>
      return fail_zip(
        reader,
        Corrupt,
        "malformed-epub-container",
        container_name,
        "Malformed EPUB META-INF/container.xml",
        encrypted=Some(false),
      )
  }
  let mut opf_path : String? = None
  for node in doc.nodes() {
    if node.name == "rootfile" && node.attribute("full-path") is Some(fp) {
      if !is_safe_zip_path(fp) {
        return fail_zip(
          reader,
          Corrupt,
          "zip-path-traversal",
          container_name,
          "EPUB rootfile full-path escapes package",
          encrypted=Some(false),
        )
      }
      opf_path = Some(fp)
      break
    }
  }
  guard opf_path is Some(opf) && lower_names.contains(opf.to_lower()) else {
    return fail_zip(
      reader,
      Corrupt,
      "missing-epub-opf",
      opf_path.unwrap_or(""),
      "EPUB OPF package document is missing",
      encrypted=Some(false),
    )
  }
  reader.add_risk(
    "fidelity-loss", opf, "EPUB chapters are sanitized into DOCX flow; scripts and remote resources are stripped",
  )
  reader.add_diagnostic(
    "epub-package-detected", "info", container_name, "EPUB package detected; requires publication importer module",
    "import",
  )
  reader.report(Epub, Ok, Some(false), "zip", ProbeMetadata::empty())
}

///|
fn probe_hwpx_zip(
  reader : ProbeReader,
  entries : Map[String, ZipEntry],
  lower_names : Map[String, String],
  central_start : Int64,
) -> ProbeReport raise @failure.Failure {
  let inflate_limit = reader.budget.max_metadata_inflate_bytes.to_int64()
  guard lower_names.get("contents/content.hpf") is Some(hpf_name) else {
    return fail_zip(
      reader,
      Corrupt,
      "missing-hwpx-package",
      "Contents/content.hpf",
      "HWPX package is missing Contents/content.hpf",
      encrypted=Some(false),
    )
  }
  let hpf_bytes = match
    read_zip_entry(reader, entries[hpf_name], central_start) {
    Ok(b) => b
    other => return report_entry_read_failure(reader, other, hpf_name)
  }
  let doc = @xml.Document::parse(hpf_bytes, hpf_name, 64, inflate_limit) catch {
    _ =>
      return fail_zip(
        reader,
        Corrupt,
        "malformed-hwpx-package",
        hpf_name,
        "Malformed HWPX Contents/content.hpf",
        encrypted=Some(false),
      )
  }
  if doc.nodes().is_empty() || doc.nodes()[0].name != "package" {
    return fail_zip(
      reader,
      Corrupt,
      "malformed-hwpx-package",
      hpf_name,
      "Invalid HWPX content.hpf root element",
      encrypted=Some(false),
    )
  }
  reader.add_risk(
    "fidelity-loss", hpf_name, "HWPX import preserves paragraphs, tables, and images; complex layout objects may be approximated",
  )
  reader.add_diagnostic(
    "hwpx-package-detected", "info", hpf_name, "HWPX package detected; requires xml-packages importer module",
    "import",
  )
  reader.report(Hwpx, Ok, Some(false), "zip", ProbeMetadata::empty())
}

///|
fn detect_iwork_format(
  lower_names : Map[String, String],
  hint : ProbeHint,
) -> ProbeFormat? {
  let has_iwa = lower_names.contains("index/document.iwa") ||
    lower_names.contains("index.zip")
  let has_legacy_xml = lower_names.contains("index.xml")
  let has_apxl = lower_names.contains("index.apxl") ||
    lower_names.contains("index.apxl.gz")
  let has_iwork_meta = lower_names.contains("metadata/properties.plist") ||
    lower_names.contains("metadata/buildversionhistory.plist")
  let has_preview = lower_names.contains("quicklook/preview.pdf")
  if !has_iwa &&
    !has_legacy_xml &&
    !has_apxl &&
    !(has_iwork_meta && has_preview) {
    return None
  }
  if has_apxl || lower_names.contains("index/presentation.iwa") {
    return Some(Keynote)
  }
  if lower_names.contains("index/calculationengine.iwa") {
    return Some(Numbers)
  }
  if lower_names.contains("index/documentstylesheet.iwa") {
    return Some(Pages)
  }
  // Fall back to hint only when the container is confirmed to be an iWork package.
  match hint.filename.bind(filename_hint_format) {
    Some(Pages) => Some(Pages)
    Some(Numbers) => Some(Numbers)
    Some(Keynote) => Some(Keynote)
    _ =>
      match hint.mime.bind(mime_hint_format) {
        Some(Pages) => Some(Pages)
        Some(Numbers) => Some(Numbers)
        Some(Keynote) => Some(Keynote)
        _ =>
          if has_iwa || has_legacy_xml || has_preview {
            Some(Pages)
          } else {
            None
          }
      }
  }
}

///|
fn probe_non_ooxml_zip(
  reader : ProbeReader,
  entries : Map[String, ZipEntry],
  lower_names : Map[String, String],
  central_start : Int64,
  hint : ProbeHint,
) -> ProbeReport raise @failure.Failure {
  let mut mime_text : String? = None
  if lower_names.get("mimetype") is Some(mime_name) {
    match read_zip_entry(reader, entries[mime_name], central_start) {
      Ok(bytes) => {
        let decoded = @utf8.decode(bytes[:]) catch { _ => "" }
        mime_text = Some(decoded.trim(chars=" \t\r\n").to_owned())
      }
      other => return report_entry_read_failure(reader, other, mime_name)
    }
  }
  if mime_text is Some(mt) {
    if odf_format_from_mime(mt) is Some(_) {
      return probe_odf_zip(
        reader, entries, lower_names, central_start, mime_text,
      )
    }
    let lower_mt = mt.to_lower()
    if lower_mt == "application/epub+zip" {
      return probe_epub_zip(reader, entries, lower_names, central_start)
    }
    if lower_mt == "application/hwp+zip" {
      return probe_hwpx_zip(reader, entries, lower_names, central_start)
    }
  }
  if lower_names.contains("meta-inf/manifest.xml") &&
    (lower_names.contains("content.xml") || lower_names.contains("styles.xml")) {
    return probe_odf_zip(reader, entries, lower_names, central_start, mime_text)
  }
  if lower_names.contains("meta-inf/container.xml") {
    return probe_epub_zip(reader, entries, lower_names, central_start)
  }
  if lower_names.contains("contents/content.hpf") {
    return probe_hwpx_zip(reader, entries, lower_names, central_start)
  }
  if detect_iwork_format(lower_names, hint) is Some(iwork_fmt) {
    let has_preview = lower_names.contains("quicklook/preview.pdf")
    reader.add_risk(
      "fidelity-loss",
      if has_preview {
        "QuickLook/Preview.pdf"
      } else {
        "Index/Document.iwa"
      },
      if has_preview {
        "iWork package provides embedded PDF preview; semantic import requires iwork importer module"
      } else {
        "iWork package has no embedded PDF preview; requires iwork importer module"
      },
    )
    reader.add_diagnostic(
      "iwork-package-detected", "info", "", "Apple iWork package detected; requires iwork importer module",
      "import",
    )
    return reader.report(
      iwork_fmt,
      Ok,
      Some(false),
      "zip",
      ProbeMetadata::empty(),
      has_preview~,
    )
  }
  fail_zip(
    reader,
    Unsupported,
    "non-ooxml-zip",
    "",
    "ZIP archive does not match supported OOXML, ODF, HWPX, EPUB, or iWork containers",
    encrypted=Some(false),
  )
}
