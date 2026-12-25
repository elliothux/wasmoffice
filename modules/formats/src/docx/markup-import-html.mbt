///|
fn is_active_html_tag(tag : String) -> Bool {
  ["script", "iframe", "object", "embed", "svg", "math"].contains(tag)
}

///|
fn is_skipped_metadata_tag(tag : String) -> Bool {
  ["style", "head", "meta", "link", "base", "title", "noscript", "template"].contains(
    tag,
  )
}

///|
fn is_html_block_tag(tag : String) -> Bool {
  [
    "div", "p", "h1", "h2", "h3", "h4", "h5", "h6", "blockquote", "ul", "ol", "li",
    "pre", "caption", "section", "article", "main", "header", "footer", "nav", "aside",
    "figure", "figcaption", "address", "details", "summary", "dl", "dt", "dd",
  ].contains(tag)
}

///|
fn is_html_supported_tag(tag : String) -> Bool {
  [
    "html", "body", "div", "p", "h1", "h2", "h3", "h4", "h5", "h6", "blockquote",
    "ul", "ol", "li", "pre", "span", "b", "strong", "i", "em", "u", "s", "strike",
    "del", "sup", "sub", "code", "a", "br", "img", "hr", "table", "caption",
  ].contains(tag)
}

///|
fn apply_tag_only_html_style(
  tag : String,
  original : HtmlContext,
) -> HtmlContext {
  let mut ctx = original
  let mut fmt = original.format
  match tag {
    "caption" => ctx = { ..ctx, align: "center", }
    "th" => {
      fmt = { ..fmt, bold: Set(true), }
      ctx = { ..ctx, align: "center", }
    }
    "b" | "strong" => fmt = { ..fmt, bold: Set(true), }
    "i" | "em" => fmt = { ..fmt, italic: Set(true), }
    "u" => fmt = { ..fmt, underline: Set(true), }
    "s" | "strike" | "del" => fmt = { ..fmt, strike: Set(true), }
    "sup" | "sub" =>
      fmt = {
        ..fmt,
        vertAlign: Set(if tag == "sup" { "superscript" } else { "subscript" }),
      }
    "code" | "pre" => fmt = { ..fmt, family: Set("Courier New"), }
    _ => ()
  }
  if ["h1", "h2", "h3", "h4", "h5", "h6"].contains(tag) {
    ctx = { ..ctx, heading: tag[1].to_int() - 48, }
    fmt = { ..fmt, bold: Set(true), }
  }
  if tag == "pre" {
    ctx = { ..ctx, preserve: true, }
  }
  { ..ctx, format: fmt, }
}

///|
fn MarkupImporter::strip_event_attrs(
  self : MarkupImporter,
  el : @html5.Element,
) -> Unit {
  for attr in el.attributes {
    let l = attr.0.to_lower()
    if l.has_prefix("on") &&
      l.length() >= 4 &&
      l[2:].iter().all(c => c >= 'a' && c <= 'z') {
      self.diag(
        "active-content-stripped",
        "warning",
        "Stripped event handler attribute: " + l,
        "dropped",
      )
    }
  }
}

///|
fn MarkupImporter::scan_skipped_active(
  self : MarkupImporter,
  doc : @html5.Document,
  el : @html5.Element,
  depth : Int32,
) -> Unit {
  if depth > self.limits.maxDepth {
    return
  }
  self.strip_event_attrs(el)
  for child in el.children {
    if doc.get_node(child) is Some(ElementNode(sub)) {
      let tag = sub.tag_name.to_lower()
      if is_active_html_tag(tag) || sub.ns is SVG || sub.ns is MathML {
        self.diag(
          "active-content-stripped",
          "warning",
          "Stripped active element: " + tag,
          "dropped",
        )
      } else {
        self.scan_skipped_active(doc, sub, depth + 1)
      }
    }
  }
}

///|
fn MarkupImporter::check_skipped_or_active(
  self : MarkupImporter,
  doc : @html5.Document,
  el : @html5.Element,
  depth : Int32,
) -> Bool {
  let tag = el.tag_name.to_lower()
  if is_active_html_tag(tag) || el.ns is SVG || el.ns is MathML {
    self.diag(
      "active-content-stripped",
      "warning",
      "Stripped active element: " + tag,
      "dropped",
    )
    return true
  }
  if is_skipped_metadata_tag(tag) {
    self.scan_skipped_active(doc, el, depth + 1)
    return true
  }
  false
}

///|
fn MarkupImporter::html_context(
  self : MarkupImporter,
  doc : @html5.Document,
  id : Int32,
  tag : String,
  original : HtmlContext,
) -> HtmlContext {
  try html_style(doc, id, original) catch {
    _ => {
      self.diag(
        "style-downgraded",
        "info",
        "Ignored unsupported inline CSS style on <\{tag}>",
        "downgraded",
      )
      apply_tag_only_html_style(tag, original)
    }
  } noraise {
    ctx => ctx
  }
}

///|
fn MarkupImporter::html_text(
  self : MarkupImporter,
  text : String,
  ctx : HtmlContext,
) -> Unit raise @failure.Failure {
  if ctx.preserve {
    if self.pendingSpace && self.textStarted {
      self.emit_text(" ", ctx.format, link=ctx.link, ctx~)
    }
    self.pendingSpace = false
    self.emit_text(
      text
      .replace_all(old="\r\n", new="\n")
      .replace_all(old="\r", new="\n")
      .replace_all(old="\n", new="\u2028"),
      ctx.format,
      link=ctx.link,
      ctx~,
    )
    self.textStarted = self.textStarted || !text.is_empty()
    return
  }
  let out = StringBuilder()
  for ch in text {
    if [' ', '\t', '\n', '\r', '\u000c'].contains(ch) {
      self.pendingSpace = true
    } else {
      if self.pendingSpace && self.textStarted {
        out.write_char(' ')
      }
      self.pendingSpace = false
      self.textStarted = true
      out.write_char(ch)
    }
  }
  self.emit_text(out.to_string(), ctx.format, link=ctx.link, ctx~)
}

///|
fn safe_html_cell_props(
  doc : @html5.Document,
  cell : Int32,
  table : Int32,
) -> String {
  try html_cell_properties(doc, cell, table) catch {
    _ => {
      let sz = try html_table_border_size(doc, table) catch {
        _ => 0
      } noraise {
        v => v
      }
      if sz > 0 {
        "<od:tcBorders><od:top od:val=\"single\" od:sz=\"\{sz}\" od:color=\"000000\"/><od:left od:val=\"single\" od:sz=\"\{sz}\" od:color=\"000000\"/><od:bottom od:val=\"single\" od:sz=\"\{sz}\" od:color=\"000000\"/><od:right od:val=\"single\" od:sz=\"\{sz}\" od:color=\"000000\"/></od:tcBorders>"
      } else {
        ""
      }
    }
  } noraise {
    s => s
  }
}

///|
fn MarkupImporter::collect_html_rows(
  self : MarkupImporter,
  doc : @html5.Document,
  table : @html5.Element,
  base_ctx : HtmlContext,
  depth : Int32,
) -> Array[(Int32, HtmlContext, Int32, Bool)] raise @failure.Failure {
  let rows : Array[(Int32, HtmlContext, Int32, Bool)] = []
  let ordered = table.children.filter(c => doc.get_tag_name(c) == Some("thead")) +
    table.children.filter(c => {
      ![Some("thead"), Some("tfoot")].contains(doc.get_tag_name(c))
    }) +
    table.children.filter(c => doc.get_tag_name(c) == Some("tfoot"))
  for child in ordered {
    guard doc.get_node(child) is Some(ElementNode(el)) else { continue }
    let tag = el.tag_name.to_lower()
    if self.check_skipped_or_active(doc, el, depth + 1) ||
      ["colgroup", "col", "caption"].contains(tag) {
      continue
    }
    self.strip_event_attrs(el)
    if tag == "tr" {
      let rctx = self.html_context(doc, child, "tr", base_ctx)
      if !rctx.hidden && !doc.has_attribute(child, "hidden") {
        rows.push((child, rctx, rows.length() + 1, false))
      }
      continue
    }
    if !["thead", "tbody", "tfoot"].contains(tag) {
      continue
    }
    let gctx = self.html_context(doc, child, tag, base_ctx)
    if gctx.hidden || doc.has_attribute(child, "hidden") {
      continue
    }
    let visible : Array[(Int32, HtmlContext)] = []
    for row in el.children {
      guard doc.get_node(row) is Some(ElementNode(rel)) else { continue }
      if self.check_skipped_or_active(doc, rel, depth + 2) ||
        rel.tag_name.to_lower() != "tr" {
        continue
      }
      self.strip_event_attrs(rel)
      self.visit(depth + 2)
      let rctx = self.html_context(doc, row, "tr", gctx)
      if !rctx.hidden && !doc.has_attribute(row, "hidden") {
        visible.push((row, rctx))
      }
    }
    let end = rows.length() + visible.length()
    guard end <= TableGridRows else {
      @failure.reject("limit-exceeded", "HTML table exceeds row budget")
    }
    for (row, rctx) in visible {
      rows.push((row, rctx, end, tag == "thead"))
    }
  }
  rows
}

///|
fn MarkupImporter::emit_html_captions(
  self : MarkupImporter,
  doc : @html5.Document,
  table : @html5.Element,
  base_ctx : HtmlContext,
  depth : Int32,
) -> Unit raise @failure.Failure {
  for child in table.children {
    guard doc.get_node(child) is Some(ElementNode(el)) else { continue }
    if el.tag_name.to_lower() == "caption" {
      let cctx = self.html_context(doc, child, "caption", base_ctx)
      if !cctx.hidden && !doc.has_attribute(child, "hidden") {
        self.html_walk(doc, child, { ..base_ctx, keepNext: true, }, depth + 1)
      }
    }
  }
}

///|
fn MarkupImporter::html_table(
  self : MarkupImporter,
  doc : @html5.Document,
  id : Int32,
  context : HtmlContext,
  depth : Int32,
) -> Unit raise @failure.Failure {
  guard doc.get_node(id) is Some(ElementNode(table)) else { return }
  if self.in_table {
    self.diag(
      "nested-table-unwrapped", "info", "Flattened nested HTML table content", "downgraded",
    )
    for c in table.children {
      self.html_walk(doc, c, context, depth + 1)
    }
    return
  }
  self.close_paragraph()
  let base_ctx = {
    ..context,
    quote: 0,
    level: 0,
    list: None,
    first: Ref(false),
    heading: 0,
    keepNext: false,
  }
  let rows = self.collect_html_rows(doc, table, base_ctx, depth)
  if rows.is_empty() {
    self.emit_html_captions(doc, table, base_ctx, depth)
    return
  }
  let slots = Array::makei(rows.length(), _ => Array::make(TableGridColumns, -1))
  let cells : Array[(Int32, Int32, Int32, Int32, HtmlContext)] = []
  let mut columns = 0
  for r, (row_id, rctx, end, _) in rows {
    guard doc.get_node(row_id) is Some(ElementNode(rel)) else { continue }
    let mut col = 0
    for cid in rel.children {
      guard doc.get_node(cid) is Some(ElementNode(cel)) else { continue }
      let ctag = cel.tag_name.to_lower()
      if self.check_skipped_or_active(doc, cel, depth + 3) ||
        (ctag != "td" && ctag != "th") {
        continue
      }
      self.strip_event_attrs(cel)
      self.visit(depth + 3)
      let cctx = self.html_context(doc, cid, ctag, rctx)
      if cctx.hidden || doc.has_attribute(cid, "hidden") {
        continue
      }
      while col < TableGridColumns && slots[r][col] >= 0 {
        col += 1
      }
      if col >= TableGridColumns {
        @failure.reject("limit-exceeded", "HTML table exceeds column budget")
      }
      let across = try
        html_table_span(doc, cid, "colspan", TableGridColumns)
      catch {
        @failure.Failure(code="limit-exceeded", message~, part~, offset~) =>
          @failure.reject("limit-exceeded", message, part~, offset~)
        _ => 1
      } noraise {
        v => v
      }
      guard col + across <= TableGridColumns else {
        @failure.reject("limit-exceeded", "HTML table exceeds column budget")
      }
      let raw_down = try
        html_table_span(doc, cid, "rowspan", TableGridRows)
      catch {
        _ => 1
      } noraise {
        v => v
      }
      let down = if raw_down == 0 { end - r } else { raw_down.min(end - r) }
      let mut overlap = false
      for rr in r..<(r + down) {
        for cc in col..<(col + across) {
          if slots[rr][cc] >= 0 {
            overlap = true
          }
        }
      }
      if overlap {
        self.diag(
          "table-span-clamped", "warning", "Skipped overlapping HTML table cell span",
          "dropped",
        )
        continue
      }
      let owner = cells.length()
      for rr in r..<(r + down) {
        for cc in col..<(col + across) {
          slots[rr][cc] = owner
        }
      }
      cells.push((cid, r, down, across, cctx))
      col += across
      columns = columns.max(col)
    }
  }
  guard columns > 0 &&
    rows.length().to_int64() * columns.to_int64() <= TableGridCells.to_int64() else {
    @failure.reject("limit-exceeded", "HTML table exceeds cell budget")
  }
  self.emit_html_captions(doc, table, base_ctx, depth)
  let widths = self.emit_table_open(columns)
  self.in_table = true
  for r in 0..<rows.length() {
    self.output.add(
      if rows[r].3 {
        "<od:tr><od:trPr><od:tblHeader/></od:trPr>"
      } else {
        "<od:tr>"
      },
    )
    let mut col = 0
    while col < columns {
      let owner = cells.get(slots[r][col])
      let span = owner.map(c => c.3).unwrap_or(1)
      let width = widths[col:col + span].fold(init=0, (s, w) => s + w)
      self.output.add(
        "<od:tc><od:tcPr><od:tcW od:type=\"dxa\" od:w=\"\{width}\"/>",
      )
      if span > 1 {
        self.output.add("<od:gridSpan od:val=\"\{span}\"/>")
      }
      if owner is Some((cid, sr, rs, _, _)) {
        if rs > 1 {
          self.output.add(
            "<od:vMerge od:val=\"\{if r == sr { "restart" } else { "continue" }}\"/>",
          )
        }
        self.output.add(safe_html_cell_props(doc, cid, id))
      }
      self.output.add("</od:tcPr>")
      let before = self.output.paragraphs
      let cctx = {
        ..owner.map(c => c.4).unwrap_or(base_ctx),
        cellWidth: Some((width.to_double() / 20.0 - 10.8).max(1.0)),
      }
      if owner is Some((cid, sr, _, _, _)) &&
        sr == r &&
        doc.get_node(cid) is Some(ElementNode(cel)) {
        for c in cel.children {
          self.html_walk(doc, c, cctx, depth + 4)
        }
      }
      if self.output.paragraphs == before {
        self.open_paragraph(align=cctx.align, rtl=cctx.rtl)
      }
      self.close_paragraph()
      self.output.add("</od:tc>")
      col += span
    }
    self.output.add("</od:tr>")
  }
  self.in_table = false
  self.output.afterRule = false
  self.output.add("</od:tbl>")
}

///|
fn MarkupImporter::html_rule(
  self : MarkupImporter,
  doc : @html5.Document,
  id : Int32,
  ctx : HtmlContext,
) -> Unit raise @failure.Failure {
  self.close_paragraph()
  guard self.output.drawings < 256 && self.output.paragraphs < 511 else {
    return
  }
  let (percent, width) = try
    html_rule_measure(html_table_style(doc, id, "width").unwrap_or("100%"))
  catch {
    _ => (true, 1.0)
  } noraise {
    v => v
  }
  let weight = try {
    let (rel, sz) = html_rule_measure(
      html_table_style(doc, id, "height").unwrap_or(
        doc.get_attribute(id, "size").unwrap_or("1.5"),
      ),
    )
    if rel || sz > 1584.0 {
      1.5
    } else {
      sz
    }
  } catch {
    _ => 1.5
  } noraise {
    v => v
  }
  let stroke = try
    html_rgb(
      html_table_style(doc, id, "color").unwrap_or("#808080").trim().to_owned(),
    )
  catch {
    _ => "808080"
  } noraise {
    v => v
  }
  let raw_align = html_table_style(doc, id, "text-align")
    .unwrap_or(doc.get_attribute(id, "align").unwrap_or("center"))
    .trim()
    .to_owned()
    .to_lower()
  let align = if ["left", "center", "right"].contains(raw_align) {
    raw_align
  } else {
    "center"
  }
  self.output.rule(
    ctx.quote * 18 + ctx.list.map(p => (p.1 + 1) * 36).unwrap_or(0),
    width=(percent, width),
    stroke~,
    weight~,
    align~,
    cell=ctx.cellWidth,
  )
  self.displayable_items += 1
}

///|
fn MarkupImporter::html_walk(
  self : MarkupImporter,
  doc : @html5.Document,
  id : Int32,
  context : HtmlContext,
  depth : Int32,
) -> Unit raise @failure.Failure {
  self.visit(depth)
  match doc.get_node(id) {
    Some(TextNode(text)) => self.html_text(text, context)
    Some(ElementNode(el)) => {
      if self.check_skipped_or_active(doc, el, depth) {
        return
      }
      let tag = el.tag_name.to_lower()
      self.strip_event_attrs(el)
      if !is_html_supported_tag(tag) {
        self.diag(
          "element-unwrapped",
          "info",
          "Unwrapped unsupported HTML element: <\{tag}>",
          "unwrapped",
        )
      }
      let mut ctx = self.html_context(doc, id, tag, context)
      if ctx.hidden || doc.has_attribute(id, "hidden") {
        return
      }
      if tag == "table" {
        self.html_table(doc, id, ctx, depth)
        return
      }
      if tag == "hr" {
        self.html_rule(doc, id, ctx)
        return
      }
      if tag == "img" {
        let alt = doc.get_attribute(id, "alt").unwrap_or("")
        let w = try html_picture_dimension(doc, id, "width") catch {
          _ => None
        } noraise {
          v => v
        }
        let h = try html_picture_dimension(doc, id, "height") catch {
          _ => None
        } noraise {
          v => v
        }
        self.import_image(
          doc.get_attribute(id, "src").unwrap_or(""),
          alt,
          doc.get_attribute(id, "title").unwrap_or(""),
          width=w,
          height=h,
        )
        self.pendingSpace = false
        self.textStarted = self.textStarted || !alt.is_empty()
        return
      }
      if tag == "a" && ctx.link is None {
        if doc.get_attribute(id, "href") is Some(href) &&
          self.classify_link(href) is Some(target) {
          ctx = {
            ..ctx,
            link: Some((target, doc.get_attribute(id, "title").unwrap_or(""))),
          }
        }
      }
      if tag == "br" {
        self.open_paragraph(
          align=ctx.align,
          rtl=ctx.rtl,
          quote=ctx.quote,
          list=ctx.list,
          first=ctx.first.val,
        )
        ctx.first.val = false
        self.close_link()
        self.output.add("<od:r><od:br/></od:r>")
        self.pendingSpace = false
        self.textStarted = false
        return
      }
      let is_block = is_html_block_tag(tag)
      if is_block {
        self.close_paragraph()
      }
      if tag == "blockquote" {
        ctx = { ..ctx, quote: ctx.quote + 1, }
      }
      if tag == "ul" || tag == "ol" {
        if doc.has_attribute(id, "reversed") {
          self.diag(
            "list-attr-ignored", "info", "Ignored unsupported reversed attribute on <ol>",
            "downgraded",
          )
        }
        let start = try
          @string.parse_int(doc.get_attribute(id, "start").unwrap_or("1"))
        catch {
          _ => 1
        } noraise {
          v => v.max(1).min(65536)
        }
        let lvl = if ctx.level >= 9 { 8 } else { ctx.level }
        let num = self.output.number(
          lvl,
          start,
          if tag == "ul" {
            "bullet"
          } else {
            "decimal"
          },
        )
        ctx = { ..ctx, list: Some((num, lvl)), level: lvl + 1, }
      }
      if tag == "li" && ctx.list is Some(_) {
        ctx = { ..ctx, first: Ref(true), }
      }
      let before = self.output.paragraphs
      for c in el.children {
        self.html_walk(doc, c, ctx, depth + 1)
      }
      if is_block {
        if self.output.paragraphs == before &&
          ["p", "h1", "h2", "h3", "h4", "h5", "h6", "pre", "li", "caption"].contains(
            tag,
          ) {
          self.open_paragraph(
            align=ctx.align,
            rtl=ctx.rtl,
            quote=ctx.quote,
            list=ctx.list,
            first=ctx.first.val,
            heading=ctx.heading,
          )
        }
        self.close_paragraph()
      }
    }
    _ => ()
  }
}
