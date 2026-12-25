///|
const MdTableBorders : String = "<od:tcBorders><od:top od:val=\"single\" od:sz=\"4\" od:color=\"808080\"/><od:left od:val=\"single\" od:sz=\"4\" od:color=\"808080\"/><od:bottom od:val=\"single\" od:sz=\"4\" od:color=\"808080\"/><od:right od:val=\"single\" od:sz=\"4\" od:color=\"808080\"/></od:tcBorders>"

///|
fn raw_html_has_active_content(raw : String) -> Bool {
  let l = raw.to_lower()
  [
    "<script", "javascript:", "vbscript:", "<iframe", "<object", "<embed", "<svg",
    "onerror=", "onload=", "onclick=",
  ].any(t => l.contains(t))
}

///|
fn raw_html_opening_skip_tag(raw : String) -> String? {
  let l = raw.trim().to_owned().to_lower()
  if l.has_suffix("/>") {
    return None
  }
  for tag in ["script", "style", "iframe", "object", "svg", "math"] {
    let prefix = "<" + tag
    if l.has_prefix(prefix) && !l.contains("</" + tag) {
      if l.length() == prefix.length() {
        return Some(tag)
      }
      let next = l[prefix.length()].to_int()
      if next == 0x20 ||
        next == 0x09 ||
        next == 0x0D ||
        next == 0x0A ||
        next == 0x3E {
        return Some(tag)
      }
    }
  }
  None
}

///|
fn md_link_title(def : @cmark.LinkDefinition) -> String {
  def.title
  .map(lines => lines.iter().map(l => l.node.v).collect().join(" "))
  .unwrap_or("")
}

///|
fn MarkupImporter::emit_code_paragraph(
  self : MarkupImporter,
  lines : Array[String],
  quote : Int32,
  list : (Int32, Int32)?,
  first : Ref[Bool],
) -> Unit raise @failure.Failure {
  self.open_paragraph(quote~, list~, first=first.val)
  first.val = false
  self.emit_text(
    lines.join("\u2028"),
    CharacterFormat::new(family=Set("Courier New")),
  )
  self.close_paragraph()
}

///|
fn MarkupImporter::md_inline(
  self : MarkupImporter,
  value : @cmark.Inline,
  depth : Int32,
  format : CharacterFormat,
) -> Unit raise @failure.Failure {
  self.visit(depth)
  if self.skip_raw_close is Some(close_tag) {
    match value {
      Inlines(node) =>
        for c in node.v.iter() {
          self.md_inline(c, depth + 1, format)
        }
      RawHtml(node) => {
        let raw = node.v.0.iter().map(t => t.to_string()).collect().join("")
        if raw.trim().to_owned().to_lower().has_prefix("</" + close_tag) {
          self.skip_raw_close = None
        }
      }
      _ => ()
    }
    return
  }
  match value {
    Text(node) => self.emit_text(node.v, format)
    Inlines(node) =>
      for c in node.v.iter() {
        self.md_inline(c, depth + 1, format)
      }
    Emphasis(node) =>
      self.md_inline(node.v.inline, depth + 1, { ..format, italic: Set(true), })
    StrongEmphasis(node) =>
      self.md_inline(node.v.inline, depth + 1, { ..format, bold: Set(true), })
    ExtStrikethrough(node) =>
      self.md_inline(node.v.0, depth + 1, { ..format, strike: Set(true), })
    CodeSpan(node) =>
      self.emit_text(node.v.code(), { ..format, family: Set("Courier New"), })
    Break(node) =>
      if node.v.ty == @cmark.Soft {
        self.emit_text(" ", format)
      } else {
        self.open_paragraph()
        self.output.add("<od:r><od:br/></od:r>")
      }
    Link(node) => {
      if self.pending_link is Some(_) {
        self.md_inline(node.v.text, depth + 1, format)
        return
      }
      let target = match node.v.reference_definition(self.output.defs) {
        Some(LinkDef(def)) =>
          match def.v.dest {
            Some(dest) =>
              self
              .classify_link(dest.v, loc=node.meta.loc)
              .map(t => (t, md_link_title(def.v)))
            None => {
              self.diag(
                "unsafe-link-stripped",
                "warning",
                "Markdown link has no destination",
                "dropped",
                loc=node.meta.loc,
              )
              None
            }
          }
        _ => {
          self.diag(
            "unsafe-link-stripped",
            "warning",
            "Markdown link definition is missing",
            "dropped",
            loc=node.meta.loc,
          )
          None
        }
      }
      let saved = self.pending_link
      self.pending_link = target
      self.md_inline(node.v.text, depth + 1, format)
      self.close_link()
      self.pending_link = saved
    }
    Autolink(node) => {
      if self.pending_link is Some(_) {
        self.emit_text(node.v.link.v, format)
        return
      }
      let raw = (if node.v.is_email { "mailto:" } else { "" }) + node.v.link.v
      let saved = self.pending_link
      self.pending_link = self
        .classify_link(raw, loc=node.meta.loc)
        .map(t => (t, ""))
      self.emit_text(node.v.link.v, format)
      self.close_link()
      self.pending_link = saved
    }
    Image(node) => {
      let alt = node.v.text
        .to_plain_text(break_on_soft=false)
        .iter()
        .map(p => p.iter().collect().join(""))
        .collect()
        .join(" ")
      match node.v.reference_definition(self.output.defs) {
        Some(LinkDef(def)) =>
          match def.v.dest {
            Some(dest) =>
              self.import_image(
                dest.v,
                alt,
                md_link_title(def.v),
                loc=node.meta.loc,
              )
            None =>
              self.drop_with_alt(
                "external-resource-blocked",
                "Markdown image has no source",
                alt,
                loc=node.meta.loc,
              )
          }
        _ =>
          self.drop_with_alt(
            "external-resource-blocked",
            "Markdown image definition is missing",
            alt,
            loc=node.meta.loc,
          )
      }
    }
    RawHtml(node) => {
      let raw = node.v.0.iter().map(t => t.to_string()).collect().join("")
      if raw_html_opening_skip_tag(raw) is Some(tag) {
        self.skip_raw_close = Some(tag)
      }
      self.diag(
        if raw_html_has_active_content(raw) {
          "active-content-stripped"
        } else {
          "html-dropped"
        },
        "warning",
        "Stripped embedded raw HTML from Markdown",
        "dropped",
        loc=node.meta.loc,
      )
    }
    ExtMathSpan(node) => {
      self.diag(
        "math-downgraded",
        "info",
        "Converted Markdown math span to monospace text",
        "downgraded",
        loc=node.meta.loc,
      )
      self.emit_text(node.v.tex(), { ..format, family: Set("Courier New"), })
    }
  }
}

///|
fn MarkupImporter::md_table(
  self : MarkupImporter,
  node : @cmark.Node[@cmark.Table],
  depth : Int32,
) -> Unit raise @failure.Failure {
  self.close_paragraph()
  let aligns : Array[String] = []
  let rows : Array[(Bool, Array[@cmark.Inline])] = []
  let mut cols = node.v.col_count.max(0)
  for entry in node.v.rows.iter() {
    match entry.0.v {
      Sep(seps) =>
        for s in seps.iter() {
          aligns.push(
            match s.v.0.0 {
              Some(@cmark.Center) => "center"
              Some(@cmark.Right) => "right"
              _ => "left"
            },
          )
        }
      Header(cells) => {
        let items = cells.iter().map(c => c.0).collect()
        cols = cols.max(items.length())
        rows.push((true, items))
      }
      Data(cells) => {
        let items = cells.iter().map(c => c.0).collect()
        cols = cols.max(items.length())
        rows.push((false, items))
      }
    }
  }
  if rows.is_empty() || cols == 0 {
    return
  }
  guard rows.length() <= TableGridRows &&
    cols <= TableGridColumns &&
    rows.length().to_int64() * cols.to_int64() <= TableGridCells.to_int64() else {
    @failure.reject("limit-exceeded", "Markdown table exceeds grid budget")
  }
  let widths = self.emit_table_open(cols)
  let prev = self.in_table
  self.in_table = true
  for (is_header, cells) in rows {
    self.output.add(
      if is_header {
        "<od:tr><od:trPr><od:tblHeader/></od:trPr>"
      } else {
        "<od:tr>"
      },
    )
    for c in 0..<cols {
      self.output.add(
        "<od:tc><od:tcPr><od:tcW od:type=\"dxa\" od:w=\"\{widths[c]}\"/>\{MdTableBorders}</od:tcPr>",
      )
      self.open_paragraph(align=aligns.get(c).unwrap_or("left"))
      if cells.get(c) is Some(inline) {
        self.md_inline(
          inline,
          depth + 1,
          if is_header {
            CharacterFormat::new(bold=Set(true))
          } else {
            CharacterFormat::new()
          },
        )
      }
      self.close_paragraph()
      self.output.add("</od:tc>")
    }
    self.output.add("</od:tr>")
  }
  self.in_table = prev
  self.output.afterRule = false
  self.output.add("</od:tbl>")
}

///|
fn MarkupImporter::md_block(
  self : MarkupImporter,
  value : @cmark.Block,
  depth : Int32,
  quote : Int32,
  level : Int32,
  list : (Int32, Int32)?,
  first : Ref[Bool],
  prefix~ : String = "",
) -> Unit raise @failure.Failure {
  self.visit(depth)
  match value {
    BlankLine(_) | LinkRefDefinition(_) => ()
    Blocks(node) =>
      for c in node.v.iter() {
        self.md_block(c, depth + 1, quote, level, list, first, prefix~)
      }
    Paragraph(node) => {
      self.open_paragraph(quote~, list~, first=first.val)
      first.val = false
      if !prefix.is_empty() {
        self.emit_text(prefix, CharacterFormat::new())
      }
      self.md_inline(node.v.inline, depth + 1, CharacterFormat::new())
      self.close_paragraph()
    }
    Heading(node) => {
      self.open_paragraph(
        quote~,
        list~,
        first=first.val,
        heading=node.v.level.max(1).min(6),
      )
      first.val = false
      self.md_inline(
        node.v.inline,
        depth + 1,
        CharacterFormat::new(bold=Set(true)),
      )
      self.close_paragraph()
    }
    BlockQuote(node) =>
      self.md_block(
        node.v.block,
        depth + 1,
        quote + 1,
        level,
        list,
        first,
        prefix~,
      )
    List(node) => {
      let (start, fmt) = match node.v.ty {
        @cmark_base.Unordered(_) => (1, "bullet")
        @cmark_base.Ordered(s, _) => (s.max(1).min(65536), "decimal")
      }
      let lvl = if level >= 9 {
        self.diag(
          "list-depth-clamped",
          "info",
          "Clamped deeply nested list to level 9",
          "clamped",
          loc=node.meta.loc,
        )
        8
      } else {
        level
      }
      let id = self.output.number(lvl, start, fmt)
      for item in node.v.items.iter() {
        let mark = match item.v.ext_task_marker {
          Some(m) => if m.v == 'x' || m.v == 'X' { "☑ " } else { "☐ " }
          None => ""
        }
        self.md_block(
          item.v.block,
          depth + 1,
          quote,
          lvl + 1,
          Some((id, lvl)),
          Ref(true),
          prefix=mark,
        )
      }
    }
    CodeBlock(node) =>
      self.emit_code_paragraph(
        node.v.code.iter().map(l => l.v).collect(),
        quote,
        list,
        first,
      )
    ThematicBreak(_) => {
      self.close_paragraph()
      if self.output.drawings < 256 && self.output.paragraphs < 511 {
        self.output.rule(
          quote * 18 + list.map(p => (p.1 + 1) * 36).unwrap_or(0),
        )
        self.displayable_items += 1
      }
    }
    ExtTable(node) => self.md_table(node, depth)
    HtmlBlock(node) => {
      let raw = node.v.0.iter().map(l => l.v).collect().join("\n")
      self.diag(
        if raw_html_has_active_content(raw) {
          "active-content-stripped"
        } else {
          "html-dropped"
        },
        "warning",
        "Stripped HTML block from Markdown",
        "dropped",
        loc=node.meta.loc,
      )
    }
    ExtMathBlock(node) => {
      self.diag(
        "math-downgraded",
        "info",
        "Converted Markdown math block to monospace paragraph",
        "downgraded",
        loc=node.meta.loc,
      )
      self.emit_code_paragraph(
        node.v.code.iter().map(l => l.v).collect(),
        quote,
        list,
        first,
      )
    }
    ExtFootnoteDefinition(node) => {
      self.diag(
        "footnote-downgraded",
        "info",
        "Inlined Markdown footnote definition as ordinary content",
        "downgraded",
        loc=node.meta.loc,
      )
      self.md_block(node.v.block, depth + 1, quote, level, list, first)
    }
  }
}
