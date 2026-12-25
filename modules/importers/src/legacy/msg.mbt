///|
fn read_mapi_string(
  doc : @archive.CompoundDocument,
  prefix : String,
  prop_hex : String,
  budget : @common.ImportBudget,
) -> String? raise @failure.Failure {
  let u_name = "\{prefix}__substg1.0_\{prop_hex}001F"
  if doc.find_ci(u_name) is Some(entry) {
    let raw = charge_ole2_read(doc, entry, budget)
    return Some(decode_utf16le_trim_nul(raw[:], budget, entry.path))
  }
  let a_name = "\{prefix}__substg1.0_\{prop_hex}001E"
  if doc.find_ci(a_name) is Some(entry) {
    let raw = charge_ole2_read(doc, entry, budget)
    return Some(decode_cp1252_trim_nul(raw[:]))
  }
  None
}

///|
fn read_mapi_html(
  doc : @archive.CompoundDocument,
  budget : @common.ImportBudget,
) -> String? raise @failure.Failure {
  if doc.find_ci("__substg1.0_10130102") is Some(entry) {
    let raw = charge_ole2_read(doc, entry, budget)
    let (decoded, _) = @common.decode_charset(raw, "utf-8")
    return Some(decoded)
  }
  read_mapi_string(doc, "", "1013", budget)
}

///|
priv struct MsgAttachment {
  filename : String
  content_type : String
  size : Int32
}

///|
/// Converts an Outlook OLE2 MSG file into a sanitized DOCX package,
/// reusing the shared HTML sanitizer and listing attachments as metadata only.
pub fn import_msg(
  bytes : Bytes,
  budget~ : @common.ImportBudget = @common.ImportBudget::default(),
) -> @common.ImportResult raise @failure.Failure {
  let doc = open_ole2_unchecked(bytes, budget, "MSG")
  let has_msg_streams = doc
    .entries()
    .iter()
    .any(e => {
      let lower = e.path.to_lower()
      lower.has_prefix("__substg1.0_") ||
      lower.has_prefix("__properties_version1.0")
    })
  guard has_msg_streams else {
    @failure.reject(
      "malformed-package", "OLE2 container has no Outlook MAPI message streams",
    )
  }
  let collector = @common.ImportCollector::new()
  let builder = @common.DocxBuilder::new()
  let subject = read_mapi_string(doc, "", "0037", budget)
  if subject is Some(s) && !s.is_empty() {
    builder.set_title(s)
    builder.add_heading(1, s)
  }
  let from_name = read_mapi_string(doc, "", "0C1A", budget)
  let from_email = read_mapi_string(doc, "", "0C1F", budget)
  let to_display = read_mapi_string(doc, "", "0E04", budget)
  match (from_name, from_email) {
    (Some(n), Some(e)) if !n.is_empty() && !e.is_empty() =>
      builder.add_paragraph([
        {
          text: "From: ",
          bold: true,
          italic: false,
          underline: false,
          strike: false,
          size_pt: None,
          color: None,
          font: None,
        },
        @common.DocxRun::plain("\{n} <\{e}>"),
      ])
    (Some(n), _) if !n.is_empty() =>
      builder.add_paragraph([@common.DocxRun::plain("From: \{n}")])
    (_, Some(e)) if !e.is_empty() =>
      builder.add_paragraph([@common.DocxRun::plain("From: \{e}")])
    _ => ()
  }
  if to_display is Some(t) && !t.is_empty() {
    builder.add_paragraph([@common.DocxRun::plain("To: \{t}")])
  }
  // Collect attachment metadata and inline cid: image payloads safely.
  let attach_dirs : Set[String] = Set([])
  for entry in doc.entries() {
    let lower = entry.path.to_lower()
    if entry.kind == @archive.Storage &&
      lower.has_prefix("__attach_version1.0_") &&
      !lower.contains("/") {
      attach_dirs.insert(entry.path)
    }
  }
  let cid_images : Map[String, Bytes] = Map([])
  let attachments : Array[MsgAttachment] = []
  let mut attach_bytes_total = 0L
  for dir in attach_dirs {
    let prefix = "\{dir}/"
    let fname = match read_mapi_string(doc, prefix, "3707", budget) {
      Some(long_name) if !long_name.is_empty() => long_name
      _ => read_mapi_string(doc, prefix, "3704", budget).unwrap_or("attachment")
    }
    let mime = read_mapi_string(doc, prefix, "370E", budget).unwrap_or(
      "application/octet-stream",
    )
    let cid = read_mapi_string(doc, prefix, "3712", budget)
    let bin_entry = doc.find_ci("\{prefix}__substg1.0_37010102")
    let bin_size = match bin_entry {
      Some(e) => e.size
      None => 0
    }
    if attachments.length() >= budget.max_attachments {
      collector.loss(
        "attachment-limit", fname, "word/document.xml", "Skipped MSG attachment beyond max_attachments limit",
      )
      continue
    }
    if attach_bytes_total + bin_size.to_int64() > budget.max_attachment_bytes {
      collector.loss(
        "attachment-size-limit", fname, "word/document.xml", "MSG attachment exceeded cumulative max_attachment_bytes limit",
      )
      continue
    }
    attach_bytes_total += bin_size.to_int64()
    if cid is Some(cid_raw) && !cid_raw.is_empty() {
      if bin_entry is Some(e) {
        let img = charge_ole2_read(doc, e, budget)
        let norm = cid_raw.trim(chars=" \t\r\n<>").to_owned().to_lower()
        cid_images[norm] = img
      }
    }
    attachments.push({ filename: fname, content_type: mime, size: bin_size, })
  }
  let html_body = read_mapi_html(doc, budget)
  let plain_body = read_mapi_string(doc, "", "1000", budget)
  let resolve_img = (src : String) => {
    let lower = src.trim(chars=" \t\r\n").to_owned().to_lower()
    if lower.has_prefix("cid:") {
      cid_images.get(lower[4:].trim(chars=" \t\r\n<>").to_owned())
    } else {
      None
    }
  }
  match html_body {
    Some(html) if !html.is_empty() =>
      @common.append_sanitized_html(
        html, builder, budget, collector, "msg:1013", resolve_img,
      )
    _ =>
      if plain_body is Some(plain) && !plain.is_empty() {
        for line in plain.split("\n") {
          let trimmed = if line.has_suffix("\r") {
            line[:line.length() - 1].to_owned()
          } else {
            line.to_owned()
          }
          budget.charge_objects(1, part="msg-body")
          builder.add_paragraph([@common.DocxRun::plain(trimmed)])
        }
      } else {
        collector.warn(
          "empty-body", "msg", "MSG file had neither HTML (1013) nor plain text (1000) body",
        )
      }
  }
  if !attachments.is_empty() {
    builder.add_heading(2, "Attachments")
    for att in attachments {
      builder.add_paragraph(
        [
          @common.DocxRun::plain(
            "\{att.filename} (\{att.content_type}, \{att.size} bytes)",
          ),
        ],
        list_level=0,
      )
    }
    collector.loss(
      "attachments-metadata-only",
      "__attach_version1.0_*",
      "word/document.xml",
      "MSG attachments were recorded as metadata only and never embedded or executed",
      severity="info",
    )
  }
  let out = builder.build(budget)
  collector.finish("docx", out)
}
