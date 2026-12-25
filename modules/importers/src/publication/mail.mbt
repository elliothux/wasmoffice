///|
priv struct MimeAttachment {
  filename : String
  content_type : String
  size : Int32
}

///|
priv struct MailContext {
  cid_resources : Map[String, Bytes]
  location_resources : Map[String, Bytes]
  attachments : Array[MimeAttachment]
  mut html_body : String?
  mut plain_body : String?
  mut attachment_bytes_total : Int64
}

///|
fn header_lookup(headers : Array[(String, String)], key : String) -> String? {
  let target = key.to_lower()
  for pair in headers {
    if pair.0 == target {
      return Some(pair.1)
    }
  }
  None
}

///|
fn normalize_cid(raw : String) -> String {
  let trimmed = raw.trim(chars=" \t\r\n<>").to_owned().to_lower()
  if trimmed.has_prefix("cid:") {
    trimmed[4:].to_owned()
  } else {
    trimmed
  }
}

///|
fn walk_mime_part(
  raw : Bytes,
  ctx : MailContext,
  budget : @common.ImportBudget,
  collector : @common.ImportCollector,
  depth : Int32,
  prefer_html : Bool,
) -> Unit raise @failure.Failure {
  guard depth <= 16 else {
    collector.loss(
      "mime-depth-exceeded",
      "mime depth \{depth}",
      "word/document.xml",
      "Stopped recursing into deeply nested MIME multipart structure",
    )
    return
  }
  budget.charge_steps(1, part="mime")
  let (headers, body) = @common.split_mime_message(raw)
  let ct_raw = header_lookup(headers, "content-type").unwrap_or(
    "text/plain; charset=utf-8",
  )
  let (media_type, ct_params) = @common.parse_header_params(ct_raw)
  let cte = header_lookup(headers, "content-transfer-encoding").unwrap_or(
    "7bit",
  )
  let disp_raw = header_lookup(headers, "content-disposition").unwrap_or("")
  let (disp, disp_params) = @common.parse_header_params(disp_raw)
  if media_type.has_prefix("multipart/") {
    guard ct_params.get("boundary") is Some(boundary) && !boundary.is_empty() else {
      collector.warn(
        "missing-boundary", "mime", "Multipart MIME entity lacked boundary parameter",
      )
      return
    }
    let children = @common.split_mime_multipart(body, boundary, budget)
    let is_alt = media_type == "multipart/alternative"
    for child in children {
      walk_mime_part(
        child,
        ctx,
        budget,
        collector,
        depth + 1,
        is_alt || prefer_html,
      )
    }
    return
  }
  let decoded = @common.decode_transfer_encoding(body, cte)
  let filename = match disp_params.get("filename") {
    Some(f) => Some(@common.decode_mime_words(f))
    None => ct_params.get("name").map(@common.decode_mime_words)
  }
  if disp == "attachment" ||
    (filename is Some(_) && !media_type.has_prefix("image/")) {
    let fname = filename.unwrap_or("attachment")
    if ctx.attachments.length() >= budget.max_attachments {
      collector.loss(
        "attachment-limit", fname, "word/document.xml", "Skipped attachment metadata beyond max_attachments limit",
      )
      return
    }
    let next_total = ctx.attachment_bytes_total + decoded.length().to_int64()
    if next_total > budget.max_attachment_bytes {
      collector.loss(
        "attachment-size-limit", fname, "word/document.xml", "Attachment exceeded cumulative max_attachment_bytes limit",
      )
      return
    }
    ctx.attachment_bytes_total = next_total
    ctx.attachments.push({
      filename: fname,
      content_type: media_type,
      size: decoded.length(),
    })
    return
  }
  if media_type.has_prefix("image/") {
    if header_lookup(headers, "content-id") is Some(cid_raw) {
      ctx.cid_resources[normalize_cid(cid_raw)] = decoded
    }
    if header_lookup(headers, "content-location") is Some(loc_raw) {
      ctx.location_resources[loc_raw.trim(chars=" \t\r\n").to_owned().to_lower()] = decoded
    }
    return
  }
  if media_type == "text/html" {
    let charset = ct_params.get("charset").unwrap_or("utf-8")
    let (text, fallback) = @common.decode_charset(decoded, charset)
    if fallback {
      collector.warn(
        "charset-fallback",
        "text/html",
        "Unsupported or malformed charset '\{charset}'; applied lossy fallback",
      )
    }
    if ctx.html_body is None || prefer_html {
      ctx.html_body = Some(text)
    }
  } else if media_type == "text/plain" {
    let charset = ct_params.get("charset").unwrap_or("utf-8")
    let (text, fallback) = @common.decode_charset(decoded, charset)
    if fallback {
      collector.warn(
        "charset-fallback",
        "text/plain",
        "Unsupported or malformed charset '\{charset}'; applied lossy fallback",
      )
    }
    if ctx.plain_body is None {
      ctx.plain_body = Some(text)
    }
  } else {
    collector.loss(
      "unsupported-mime-part", media_type, "word/document.xml", "Skipped unsupported MIME part type",
    )
  }
}

///|
fn import_mime_document(
  bytes : Bytes,
  budget : @common.ImportBudget,
  source_kind : String,
  include_headers : Bool,
) -> @common.ImportResult raise @failure.Failure {
  guard bytes.length().to_int64() <= budget.file_bytes else {
    @failure.reject(
      "limit-exceeded",
      "\{source_kind} input exceeds file budget",
    )
  }
  let collector = @common.ImportCollector::new()
  let (top_headers, _) = @common.split_mime_message(bytes)
  let ctx : MailContext = {
    cid_resources: Map([]),
    location_resources: Map([]),
    attachments: [],
    html_body: None,
    plain_body: None,
    attachment_bytes_total: 0L,
  }
  walk_mime_part(bytes, ctx, budget, collector, 0, false)
  let builder = @common.DocxBuilder::new()
  if header_lookup(top_headers, "subject") is Some(subj_raw) {
    let subj = @common.decode_mime_words(subj_raw)
    builder.set_title(subj)
    if include_headers {
      builder.add_heading(1, subj)
    }
  }
  if include_headers {
    for pair in [("From", "from"), ("To", "to"), ("Date", "date")] {
      if header_lookup(top_headers, pair.1) is Some(val_raw) {
        let val = @common.decode_mime_words(val_raw)
        builder.add_paragraph([
          {
            text: "\{pair.0}: ",
            bold: true,
            italic: false,
            underline: false,
            strike: false,
            size_pt: None,
            color: None,
            font: None,
          },
          @common.DocxRun::plain(val),
        ])
      }
    }
  }
  let resolve_img = (src : String) => {
    let lower = src.trim(chars=" \t\r\n").to_owned().to_lower()
    if lower.has_prefix("cid:") {
      return ctx.cid_resources.get(normalize_cid(lower))
    }
    ctx.location_resources.get(lower)
  }
  match ctx.html_body {
    Some(html) =>
      @common.append_sanitized_html(
        html, builder, budget, collector, source_kind, resolve_img,
      )
    None =>
      if ctx.plain_body is Some(plain) {
        for line in plain.split("\n") {
          let trimmed = if line.has_suffix("\r") {
            line[:line.length() - 1].to_owned()
          } else {
            line.to_owned()
          }
          builder.add_paragraph([@common.DocxRun::plain(trimmed)])
        }
      } else {
        collector.warn(
          "empty-body", source_kind, "No text/html or text/plain body found in MIME message",
        )
      }
  }
  if !ctx.attachments.is_empty() {
    builder.add_heading(2, "Attachments")
    for att in ctx.attachments {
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
      source_kind,
      "word/document.xml",
      "Attachments were listed as metadata only and not embedded or executed",
      severity="info",
    )
  }
  let out = builder.build(budget)
  collector.finish("docx", out)
}

///|
/// Converts an MHTML (`multipart/related`) archive into a sanitized DOCX package.
pub fn import_mhtml(
  bytes : Bytes,
  budget~ : @common.ImportBudget = @common.ImportBudget::default(),
) -> @common.ImportResult raise @failure.Failure {
  import_mime_document(bytes, budget, "mhtml", false)
}

///|
/// Converts an EML (RFC 5322 / MIME) message into a sanitized DOCX package.
pub fn import_eml(
  bytes : Bytes,
  budget~ : @common.ImportBudget = @common.ImportBudget::default(),
) -> @common.ImportResult raise @failure.Failure {
  import_mime_document(bytes, budget, "eml", true)
}
