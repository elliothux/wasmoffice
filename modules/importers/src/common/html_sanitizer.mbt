///|
priv struct HtmlStyle {
  bold : Bool
  italic : Bool
  underline : Bool
  strike : Bool
}

///|
fn is_remote_uri(uri : String) -> Bool {
  let lower = uri.trim(chars=" \t\r\n").to_owned().to_lower()
  lower.has_prefix("http://") ||
  lower.has_prefix("https://") ||
  lower.has_prefix("//") ||
  lower.has_prefix("ftp://")
}

///|
fn is_unsafe_uri(uri : String) -> Bool {
  let lower = uri.trim(chars=" \t\r\n").to_owned().to_lower()
  lower.has_prefix("javascript:") ||
  lower.has_prefix("vbscript:") ||
  lower.has_prefix("file:") ||
  (lower.has_prefix("data:") && !lower.has_prefix("data:image/"))
}

///|
fn parse_html_attrs(tag_body : StringView) -> Map[String, String] {
  let attrs : Map[String, String] = Map([])
  let len = tag_body.length()
  let mut i = 0
  while i < len {
    while i < len &&
          (
            tag_body[i] == ' ' ||
            tag_body[i] == '\t' ||
            tag_body[i] == '\r' ||
            tag_body[i] == '\n' ||
            tag_body[i] == '/'
          ) {
      i += 1
    }
    if i >= len {
      break
    }
    let name_start = i
    while i < len &&
          tag_body[i] != '=' &&
          tag_body[i] != ' ' &&
          tag_body[i] != '\t' &&
          tag_body[i] != '\r' &&
          tag_body[i] != '\n' &&
          tag_body[i] != '/' {
      i += 1
    }
    let name = tag_body[name_start:i].to_owned().to_lower()
    while i < len &&
          (
            tag_body[i] == ' ' ||
            tag_body[i] == '\t' ||
            tag_body[i] == '\r' ||
            tag_body[i] == '\n'
          ) {
      i += 1
    }
    if i >= len || tag_body[i] != '=' {
      continue
    }
    i += 1
    while i < len &&
          (
            tag_body[i] == ' ' ||
            tag_body[i] == '\t' ||
            tag_body[i] == '\r' ||
            tag_body[i] == '\n'
          ) {
      i += 1
    }
    let val = if i < len && (tag_body[i] == '"' || tag_body[i] == '\'') {
      let quote = tag_body[i]
      i += 1
      let v_start = i
      while i < len && tag_body[i] != quote {
        i += 1
      }
      let s = tag_body[v_start:i]
      if i < len {
        i += 1
      }
      decode_xml_entities(s)
    } else {
      let v_start = i
      while i < len &&
            tag_body[i] != ' ' &&
            tag_body[i] != '\t' &&
            tag_body[i] != '\r' &&
            tag_body[i] != '\n' {
        i += 1
      }
      decode_xml_entities(tag_body[v_start:i])
    }
    // Security: strip all inline DOM event handler attributes unconditionally.
    if name.has_prefix("on") && name.length() >= 3 {
      continue
    }
    if !name.is_empty() {
      attrs[name] = val
    }
  }
  attrs
}

///|
fn decode_data_image_uri(uri : String) -> Bytes? {
  let trimmed = uri.trim(chars=" \t\r\n").to_owned()
  let lower = trimmed.to_lower()
  if !lower.has_prefix("data:image/png;base64,") &&
    !lower.has_prefix("data:image/jpeg;base64,") &&
    !lower.has_prefix("data:image/jpg;base64,") {
    return None
  }
  match trimmed.find(",") {
    Some(comma) => Some(decode_base64(trimmed[comma + 1:].to_owned()))
    None => None
  }
}

///|
/// Sanitizes HTML/XHTML markup directly into `DocxBuilder` blocks without any
/// network fetches, stripping scripts, event attributes, unsafe URIs, and remote images.
pub fn append_sanitized_html(
  html : String,
  builder : DocxBuilder,
  budget : ImportBudget,
  collector : ImportCollector,
  source_part : String,
  resolve_image : (String) -> Bytes?,
  page_break_first~ : Bool = false,
) -> Unit raise @failure.Failure {
  let style_stack : Array[HtmlStyle] = [
    { bold: false, italic: false, underline: false, strike: false, },
  ]
  let list_stack : Array[Bool] = []
  let mut pending_runs : Array[DocxRun] = []
  let mut pending_heading : Int32? = None
  let mut pending_list_level : Int32? = None
  let mut pending_ordered = false
  let mut pending_page_break = page_break_first
  let mut skip_tag : String? = None
  let mut in_table = false
  let mut table_rows : Array[DocxTableRow] = []
  let mut current_row : Array[DocxTableCell] = []
  let mut current_cell_runs : Array[DocxRun] = []
  let mut current_cell_rspan = 1
  let mut current_cell_cspan = 1
  let mut in_cell = false
  let mut emitted_title = false
  let cur_style = () => style_stack[style_stack.length() - 1]
  let flush_para = () => {
    let has_text = pending_runs.iter().any(r => !r.text.is_empty())
    if has_text {
      builder.add_paragraph(
        pending_runs,
        heading?=pending_heading,
        list_level?=pending_list_level,
        ordered=pending_ordered,
        page_break=pending_page_break,
      )
      pending_page_break = false
    }
    pending_runs = []
    pending_heading = None
    pending_list_level = None
    pending_ordered = false
  }
  let push_text = (text : String) => {
    let cleaned = decode_xml_entities(text[:])
    if cleaned.is_empty() {
      return
    }
    // Collapse consecutive ASCII whitespace outside pre blocks loosely into single spaces.
    let buf = StringBuilder()
    let mut prev_ws = false
    for ch in cleaned {
      if ch == ' ' || ch == '\t' || ch == '\r' || ch == '\n' {
        if !prev_ws {
          buf.write_char(' ')
          prev_ws = true
        }
      } else {
        buf.write_char(ch)
        prev_ws = false
      }
    }
    let norm = buf.to_string()
    if norm.is_empty() {
      return
    }
    let st = cur_style()
    let run : DocxRun = {
      text: norm,
      bold: st.bold,
      italic: st.italic,
      underline: st.underline,
      strike: st.strike,
      size_pt: None,
      color: None,
      font: None,
    }
    if in_cell {
      current_cell_runs.push(run)
    } else {
      pending_runs.push(run)
    }
  }
  let len = html.length()
  let mut i = 0
  while i < len {
    budget.charge_steps(1, part=source_part)
    guard html[i:].find("<") is Some(rel_lt) else {
      if skip_tag is None {
        push_text(html[i:].to_owned())
      }
      break
    }
    if rel_lt > 0 && skip_tag is None {
      push_text(html[i:i + rel_lt].to_owned())
    }
    let tag_start = i + rel_lt
    if html[tag_start:].has_prefix("<!--") {
      match html[tag_start:].find("-->") {
        Some(end) => {
          i = tag_start + end + 3
          continue
        }
        None => break
      }
    }
    if html[tag_start:].has_prefix("<![CDATA[") {
      match html[tag_start:].find("]]>") {
        Some(end) => {
          if skip_tag is None {
            push_text(html[tag_start + 9:tag_start + end].to_owned())
          }
          i = tag_start + end + 3
          continue
        }
        None => break
      }
    }
    guard html[tag_start:].find(">") is Some(rel_gt) else { break }
    let raw_tag = html[tag_start + 1:tag_start + rel_gt]
    i = tag_start + rel_gt + 1
    let trimmed = raw_tag.trim(chars=" \t\r\n")
    if trimmed.is_empty() || trimmed.has_prefix("!") || trimmed.has_prefix("?") {
      continue
    }
    let is_close = trimmed.has_prefix("/")
    let body = if is_close {
      trimmed[1:].trim(chars=" \t\r\n")
    } else {
      trimmed
    }
    let mut name_end = 0
    while name_end < body.length() &&
          body[name_end] != ' ' &&
          body[name_end] != '\t' &&
          body[name_end] != '\r' &&
          body[name_end] != '\n' &&
          body[name_end] != '/' {
      name_end += 1
    }
    let tag = body[:name_end].to_owned().to_lower()
    if skip_tag is Some(st) {
      if is_close && tag == st {
        skip_tag = None
      }
      continue
    }
    if is_close {
      match tag {
        "b" | "strong" | "i" | "em" | "u" | "s" | "del" =>
          if style_stack.length() > 1 {
            ignore(style_stack.pop())
          }
        "p"
        | "div"
        | "blockquote"
        | "h1"
        | "h2"
        | "h3"
        | "h4"
        | "h5"
        | "h6"
        | "li"
        | "pre" => if !in_cell { flush_para() }
        "ul" | "ol" => {
          flush_para()
          ignore(list_stack.pop())
        }
        "td" | "th" =>
          if in_cell {
            current_row.push({
              row_span: current_cell_rspan,
              col_span: current_cell_cspan,
              paragraphs: [current_cell_runs],
              fill: None,
            })
            current_cell_runs = []
            current_cell_rspan = 1
            current_cell_cspan = 1
            in_cell = false
          }
        "tr" =>
          if in_table && !current_row.is_empty() {
            table_rows.push({ cells: current_row, })
            current_row = []
          }
        "table" =>
          if in_table {
            if !current_row.is_empty() {
              table_rows.push({ cells: current_row, })
              current_row = []
            }
            if !table_rows.is_empty() {
              builder.add_table(table_rows)
            }
            table_rows = []
            in_table = false
          }
        _ => ()
      }
      continue
    }
    let attrs = parse_html_attrs(body[name_end:])
    // Strip unsafe href values on anchors while keeping readable text.
    if tag == "a" {
      if attrs.get("href") is Some(href) && is_unsafe_uri(href) {
        collector.loss(
          "unsafe-uri-stripped",
          "\{source_part} <a href>",
          "word/document.xml",
          "Removed unsafe hyperlink scheme",
        )
      }
      continue
    }
    match tag {
      "script" | "style" | "noscript" => {
        collector.loss(
          "active-content-stripped",
          "\{source_part} <\{tag}>",
          "word/document.xml",
          "Stripped disallowed <\{tag}> block during HTML sanitization",
        )
        skip_tag = Some(tag)
      }
      "iframe" | "object" | "embed" =>
        collector.loss(
          "active-content-stripped",
          "\{source_part} <\{tag}>",
          "word/document.xml",
          "Stripped embedded <\{tag}> element during HTML sanitization",
        )
      "title" =>
        if !emitted_title {
          emitted_title = true
          skip_tag = Some("title")
        }
      "b" | "strong" => style_stack.push({ ..cur_style(), bold: true, })
      "i" | "em" => style_stack.push({ ..cur_style(), italic: true, })
      "u" => style_stack.push({ ..cur_style(), underline: true, })
      "s" | "del" => style_stack.push({ ..cur_style(), strike: true, })
      "br" =>
        if in_cell {
          current_cell_runs.push(DocxRun::plain("\n"))
        } else {
          pending_runs.push(DocxRun::plain("\n"))
        }
      "h1" | "h2" | "h3" | "h4" | "h5" | "h6" => {
        flush_para()
        pending_heading = Some(tag[1].to_int() - '0'.to_int())
      }
      "p" | "div" | "blockquote" | "pre" => if !in_cell { flush_para() }
      "ul" => {
        flush_para()
        list_stack.push(false)
      }
      "ol" => {
        flush_para()
        list_stack.push(true)
      }
      "li" => {
        flush_para()
        if !list_stack.is_empty() {
          pending_list_level = Some(list_stack.length() - 1)
          pending_ordered = list_stack[list_stack.length() - 1]
        }
      }
      "table" => {
        flush_para()
        in_table = true
        table_rows = []
        current_row = []
      }
      "tr" => if in_table { current_row = [] }
      "td" | "th" =>
        if in_table {
          in_cell = true
          current_cell_runs = []
          current_cell_rspan = attrs
            .get("rowspan")
            .bind(parse_int_safe)
            .unwrap_or(1)
            .max(1)
          current_cell_cspan = attrs
            .get("colspan")
            .bind(parse_int_safe)
            .unwrap_or(1)
            .max(1)
        }
      "img" => {
        flush_para()
        let src = attrs.get("src").unwrap_or("")
        let alt = attrs.get("alt").unwrap_or("image")
        if src.is_empty() {
          continue
        }
        if is_remote_uri(src) {
          collector.loss(
            "remote-image-blocked",
            "\{source_part} <img src=\"\{src}\">",
            "word/document.xml",
            "Blocked remote image fetch for security and privacy",
          )
          continue
        }
        if is_unsafe_uri(src) {
          collector.loss(
            "unsafe-uri-stripped",
            "\{source_part} <img src>",
            "word/document.xml",
            "Stripped unsafe image URI scheme",
          )
          continue
        }
        let img_bytes = if src.to_lower().has_prefix("data:image/") {
          decode_data_image_uri(src)
        } else {
          resolve_image(src)
        }
        match img_bytes {
          Some(bytes) =>
            if !builder.add_image(
                bytes,
                budget,
                alt~,
                page_break=pending_page_break,
                part=source_part,
              ) {
              collector.loss(
                "image-skipped",
                "\{source_part} <img src=\"\{src}\">",
                "word/media",
                "Image format unsupported, corrupt, or exceeds pixel budget",
              )
            } else {
              pending_page_break = false
            }
          None =>
            collector.loss(
              "missing-resource",
              "\{source_part} <img src=\"\{src}\">",
              "word/media",
              "Referenced inline or packaged image was not found",
            )
        }
      }
      _ => ()
    }
  }
  if in_table {
    if in_cell {
      current_row.push({
        row_span: current_cell_rspan,
        col_span: current_cell_cspan,
        paragraphs: [current_cell_runs],
        fill: None,
      })
    }
    if !current_row.is_empty() {
      table_rows.push({ cells: current_row, })
    }
    if !table_rows.is_empty() {
      builder.add_table(table_rows)
    }
  }
  flush_para()
}
