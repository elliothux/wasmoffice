///|
fn parse_wml_runs(
  doc : @xml.Document,
  parent_id : Int32,
  collector : @common.ImportCollector,
) -> (Array[@common.DocxRun], Bool) {
  let runs : Array[@common.DocxRun] = []
  let mut page_break = false
  for child in @common.xml_children(doc, parent_id) {
    match child.name {
      "r" => {
        let mut bold = false
        let mut italic = false
        let mut underline = false
        let mut strike = false
        let mut size_pt : Double? = None
        let mut color : String? = None
        let mut font : String? = None
        let text_buf = StringBuilder()
        for rc in @common.xml_children(doc, child.id) {
          match rc.name {
            "rPr" =>
              for pr in @common.xml_children(doc, rc.id) {
                match pr.name {
                  "b" =>
                    bold = @common.xml_attr(pr, "val").unwrap_or("true") != "0" &&
                      @common.xml_attr(pr, "val").unwrap_or("true") != "false"
                  "i" =>
                    italic = @common.xml_attr(pr, "val").unwrap_or("true") !=
                      "0" &&
                      @common.xml_attr(pr, "val").unwrap_or("true") != "false"
                  "u" =>
                    underline = @common.xml_attr(pr, "val").unwrap_or("single") !=
                      "none"
                  "strike" => strike = true
                  "sz" =>
                    if @common.xml_attr(pr, "val").bind(
                        @common.parse_double_safe,
                      )
                      is Some(v) {
                      size_pt = Some(v / 2.0)
                    }
                  "color" =>
                    color = @common.xml_attr(pr, "val").bind(
                      @common.normalize_hex_color,
                    )
                  "rFonts" => font = @common.xml_attr(pr, "ascii")
                  _ => ()
                }
              }
            "t" => text_buf.write_string(@common.xml_collect_text(doc, rc))
            "tab" => text_buf.write_char('\t')
            "br" =>
              if @common.xml_attr(rc, "type") == Some("page") {
                page_break = true
              } else {
                text_buf.write_char('\n')
              }
            _ => ()
          }
        }
        let text = text_buf.to_string()
        if !text.is_empty() {
          runs.push({
            text,
            bold,
            italic,
            underline,
            strike,
            size_pt,
            color,
            font,
          })
        }
      }
      "hlink" | "hyperlink" => {
        let (inner, pb) = parse_wml_runs(doc, child.id, collector)
        if pb {
          page_break = true
        }
        for r in inner {
          runs.push(r)
        }
      }
      "pict" =>
        collector.loss(
          "wml-pict-degraded",
          "w:pict",
          "word/media",
          "Word 2003 VML drawing geometry was skipped; standalone binData images are imported where available",
          severity="info",
        )
      _ => ()
    }
  }
  (runs, page_break)
}

///|
fn parse_wml_paragraph(
  doc : @xml.Document,
  pnode : @xml.Node,
  builder : @common.DocxBuilder,
  budget : @common.ImportBudget,
  collector : @common.ImportCollector,
) -> Unit raise @failure.Failure {
  budget.charge_objects(1, part="word2003xml-p")
  let mut heading : Int32? = None
  let mut align : String? = None
  for child in @common.xml_children(doc, pnode.id) {
    if child.name == "pPr" {
      for pr in @common.xml_children(doc, child.id) {
        if pr.name == "pStyle" {
          let val = @common.xml_attr(pr, "val").unwrap_or("").to_lower()
          if val.has_prefix("heading") && val.length() > 7 {
            heading = @common.parse_int_safe(val[7:].to_owned())
          }
        } else if pr.name == "jc" {
          align = @common.xml_attr(pr, "val")
        }
      }
    }
  }
  let (runs, page_break) = parse_wml_runs(doc, pnode.id, collector)
  builder.add_paragraph(runs, heading?, align?, page_break~)
}

///|
fn parse_wml_table(
  doc : @xml.Document,
  tnode : @xml.Node,
  builder : @common.DocxBuilder,
  budget : @common.ImportBudget,
  collector : @common.ImportCollector,
) -> Unit raise @failure.Failure {
  let rows : Array[@common.DocxTableRow] = []
  for child in @common.xml_children(doc, tnode.id) {
    if child.name != "tr" {
      continue
    }
    let cells : Array[@common.DocxTableCell] = []
    for tc in @common.xml_children(doc, child.id) {
      if tc.name != "tc" {
        continue
      }
      budget.charge_objects(1, part="word2003xml-tc")
      let mut col_span = 1
      let mut fill : String? = None
      let paras : Array[Array[@common.DocxRun]] = []
      for sub in @common.xml_children(doc, tc.id) {
        if sub.name == "tcPr" {
          for pr in @common.xml_children(doc, sub.id) {
            if pr.name == "gridSpan" {
              col_span = @common.xml_attr(pr, "val")
                .bind(@common.parse_int_safe)
                .unwrap_or(1)
                .max(1)
            } else if pr.name == "shd" {
              fill = @common.xml_attr(pr, "fill").bind(
                @common.normalize_hex_color,
              )
            }
          }
        } else if sub.name == "p" {
          let (runs, _) = parse_wml_runs(doc, sub.id, collector)
          paras.push(runs)
        }
      }
      if paras.is_empty() {
        paras.push([])
      }
      cells.push({ row_span: 1, col_span, paragraphs: paras, fill, })
    }
    if !cells.is_empty() {
      rows.push({ cells, })
    }
  }
  builder.add_table(rows)
}

///|
fn walk_wml_container(
  doc : @xml.Document,
  parent_id : Int32,
  builder : @common.DocxBuilder,
  budget : @common.ImportBudget,
  collector : @common.ImportCollector,
) -> Unit raise @failure.Failure {
  for child in @common.xml_children(doc, parent_id) {
    budget.charge_steps(1, part="word2003xml")
    match child.name {
      "p" => parse_wml_paragraph(doc, child, builder, budget, collector)
      "tbl" => parse_wml_table(doc, child, builder, budget, collector)
      "sect" | "sub-section" =>
        walk_wml_container(doc, child.id, builder, budget, collector)
      "binData" => {
        let name = @common.xml_attr(child, "name").unwrap_or("binData")
        let b64 = @common.xml_collect_text(doc, child)
        let img = @common.decode_base64(b64)
        if !builder.add_image(img, budget, alt=name, part="word2003xml-binData") {
          collector.loss(
            "image-skipped", name, "word/media", "Word 2003 binData payload was unsupported or exceeded pixel budget",
          )
        }
      }
      "macros" | "docOleData" =>
        collector.loss(
          "macro-not-executed",
          child.name,
          "word/document.xml",
          "Word 2003 XML macros/OLE data are diagnostic-only and not imported",
        )
      _ => ()
    }
  }
}

///|
/// Converts WordprocessingML 2003 (`w:wordDocument`) XML bytes into DOCX.
pub fn import_word2003_xml(
  bytes : Bytes,
  budget~ : @common.ImportBudget = @common.ImportBudget::default(),
) -> @common.ImportResult raise @failure.Failure {
  guard bytes.length().to_int64() <= budget.file_bytes else {
    @failure.reject("limit-exceeded", "Word 2003 XML input exceeds file budget")
  }
  let doc = @xml.Document::parse(
    bytes,
    "word2003.xml",
    budget.xml_depth,
    budget.entry_bytes,
  )
  let root = doc.nodes()[0]
  guard root.name == "wordDocument" else {
    @failure.reject(
      "unsupported-format", "Expected WordprocessingML 2003 root element wordDocument",
    )
  }
  let collector = @common.ImportCollector::new()
  let builder = @common.DocxBuilder::new()
  for child in @common.xml_children(doc, root.id) {
    match child.name {
      "body" => walk_wml_container(doc, child.id, builder, budget, collector)
      "docProperties" =>
        if @common.xml_first_child(doc, child.id, "Title") is Some(t) {
          builder.set_title(@common.xml_collect_text(doc, t))
        }
      "macrosPresent" =>
        if @common.xml_collect_text(doc, child).trim(chars=" \t\r\n") == "yes" {
          collector.warn(
            "macro-detected", "w:macrosPresent", "Word 2003 XML declares macrosPresent=yes; macros are not imported or executed",
          )
        }
      "hdr" | "ftr" =>
        collector.loss(
          "header-footer-skipped",
          child.name,
          "word/document.xml",
          "Word 2003 XML header/footer was skipped",
          severity="info",
        )
      "binData" => {
        let name = @common.xml_attr(child, "name").unwrap_or("binData")
        let img = @common.decode_base64(@common.xml_collect_text(doc, child))
        if !builder.add_image(img, budget, alt=name, part="word2003xml-binData") {
          collector.loss(
            "image-skipped", name, "word/media", "Word 2003 binData image was unsupported or exceeded pixel budget",
          )
        }
      }
      _ => ()
    }
  }
  let out = builder.build(budget)
  collector.finish("docx", out)
}

///|
priv struct X2003Style {
  bold : Bool
  italic : Bool
  color : String?
  fill : String?
  num_fmt : String?
}

///|
fn parse_r1c1_axis(
  s : StringView,
  pos : Ref[Int32],
  base_1 : Int32,
  is_row : Bool,
) -> (Int32, Bool)? {
  let len = s.length()
  let mut i = pos.val
  let expected = if is_row { 'R' } else { 'C' }
  let expected_lo = if is_row { 'r' } else { 'c' }
  guard i < len &&
    (
      s[i].to_int() == expected.to_int() ||
      s[i].to_int() == expected_lo.to_int()
    ) else {
    return None
  }
  i += 1
  if i < len && s[i] == '[' {
    i += 1
    let mut neg = false
    if i < len && s[i] == '-' {
      neg = true
      i += 1
    }
    let start = i
    while i < len && is_ascii_digit(s[i].to_int()) {
      i += 1
    }
    guard i > start && i < len && s[i] == ']' else { return None }
    let n = @common.parse_dec_u32(s[start:i]).unwrap_or(-1)
    guard n >= 0 else { return None }
    i += 1
    pos.val = i
    let delta = if neg { -n } else { n }
    return Some((base_1 + delta, false))
  }
  let start = i
  while i < len && is_ascii_digit(s[i].to_int()) {
    i += 1
  }
  if i == start {
    pos.val = i
    return Some((base_1, false))
  }
  let n = @common.parse_dec_u32(s[start:i]).unwrap_or(-1)
  guard n >= 1 else { return None }
  pos.val = i
  Some((n, true))
}

///|
fn is_ident_char(ch : UInt16) -> Bool {
  let c = ch.to_int()
  (c >= 'a'.to_int() && c <= 'z'.to_int()) ||
  (c >= 'A'.to_int() && c <= 'Z'.to_int()) ||
  (c >= '0'.to_int() && c <= '9'.to_int()) ||
  c == '_'.to_int() ||
  c == '.'.to_int()
}

///|
/// Converts an Excel 2003 R1C1 formula (with optional leading `=`) to A1 notation.
pub fn r1c1_to_a1(
  raw : String,
  base_row_0 : Int32,
  base_col_0 : Int32,
) -> (String, Bool) {
  let trimmed = raw.trim(chars=" \t\r\n").to_owned()
  let expr = if trimmed.has_prefix("=") {
    trimmed[1:].to_owned()
  } else {
    trimmed
  }
  let out = StringBuilder()
  let len = expr.length()
  let mut i = 0
  let mut ok = true
  while i < len {
    let ch = expr[i]
    if ch == '"' {
      out.write_char('"')
      i += 1
      while i < len {
        let c = expr[i]
        out.write_char(c.to_int().to_char().unwrap_or(' '))
        i += 1
        if c == '"' {
          if i < len && expr[i] == '"' {
            out.write_char('"')
            i += 1
          } else {
            break
          }
        }
      }
      continue
    }
    if ch == '\'' {
      out.write_char('\'')
      i += 1
      while i < len {
        let c = expr[i]
        out.write_char(c.to_int().to_char().unwrap_or(' '))
        i += 1
        if c == '\'' {
          if i < len && expr[i] == '\'' {
            out.write_char('\'')
            i += 1
          } else {
            break
          }
        }
      }
      continue
    }
    let prev_ident = i > 0 && is_ident_char(expr[i - 1])
    if !prev_ident && (ch == 'R' || ch == 'r') {
      let p : Ref[Int32] = { val: i, }
      if parse_r1c1_axis(expr[:], p, base_row_0 + 1, true) is Some((row, r_abs)) {
        if parse_r1c1_axis(expr[:], p, base_col_0 + 1, false)
          is Some((col, c_abs)) {
          let next_ok = p.val >= len || !is_ident_char(expr[p.val])
          if next_ok {
            if row >= 1 && col >= 1 {
              if c_abs {
                out.write_char('$')
              }
              out.write_string(@common.xlsx_col_letters(col - 1))
              if r_abs {
                out.write_char('$')
              }
              out.write_string(row.to_string())
            } else {
              ok = false
              out.write_string("#REF!")
            }
            i = p.val
            continue
          }
        }
      }
    }
    out.write_char(ch.to_int().to_char().unwrap_or(' '))
    i += 1
  }
  (out.to_string(), ok)
}

///|
/// Converts SpreadsheetML 2003 (`Workbook`) XML bytes into XLSX.
pub fn import_excel2003_xml(
  bytes : Bytes,
  budget~ : @common.ImportBudget = @common.ImportBudget::default(),
) -> @common.ImportResult raise @failure.Failure {
  guard bytes.length().to_int64() <= budget.file_bytes else {
    @failure.reject(
      "limit-exceeded", "Excel 2003 XML input exceeds file budget",
    )
  }
  let doc = @xml.Document::parse(
    bytes,
    "excel2003.xml",
    budget.xml_depth,
    budget.entry_bytes,
  )
  let root = doc.nodes()[0]
  guard root.name == "Workbook" else {
    @failure.reject(
      "unsupported-format", "Expected SpreadsheetML 2003 root element Workbook",
    )
  }
  let collector = @common.ImportCollector::new()
  let builder = @common.XlsxBuilder::new()
  let styles : Map[String, X2003Style] = Map([])
  for child in @common.xml_children(doc, root.id) {
    if child.name == "Styles" {
      for snode in @common.xml_children(doc, child.id) {
        if snode.name != "Style" {
          continue
        }
        guard @common.xml_attr(snode, "ID") is Some(sid) else { continue }
        let mut bold = false
        let mut italic = false
        let mut color : String? = None
        let mut fill : String? = None
        let mut num_fmt : String? = None
        for p in @common.xml_children(doc, snode.id) {
          match p.name {
            "Font" => {
              bold = @common.xml_attr(p, "Bold") == Some("1")
              italic = @common.xml_attr(p, "Italic") == Some("1")
              color = @common.xml_attr(p, "Color").bind(
                @common.normalize_hex_color,
              )
            }
            "Interior" =>
              fill = @common.xml_attr(p, "Color").bind(
                @common.normalize_hex_color,
              )
            "NumberFormat" => num_fmt = @common.xml_attr(p, "Format")
            _ => ()
          }
        }
        styles[sid] = { bold, italic, color, fill, num_fmt, }
      }
    } else if child.name == "Worksheet" {
      let name = @common.xml_attr(child, "Name").unwrap_or("Sheet")
      let sheet = builder.add_sheet(name)
      guard @common.xml_first_child(doc, child.id, "Table") is Some(table) else {
        continue
      }
      let mut col_idx = 0
      let mut row_idx = 0
      for tchild in @common.xml_children(doc, table.id) {
        budget.charge_steps(1, part="excel2003xml")
        if tchild.name == "Column" {
          if @common.xml_attr(tchild, "Index").bind(@common.parse_int_safe)
            is Some(idx) {
            col_idx = (idx - 1).max(0)
          }
          if @common.xml_attr(tchild, "Width").bind(@common.parse_double_safe)
            is Some(w) {
            sheet.set_col_width(col_idx, w / 6.0)
          }
          let span = @common.xml_attr(tchild, "Span")
            .bind(@common.parse_int_safe)
            .unwrap_or(0)
            .max(0)
          col_idx += span + 1
        } else if tchild.name == "Row" {
          if @common.xml_attr(tchild, "Index").bind(@common.parse_int_safe)
            is Some(idx) {
            row_idx = (idx - 1).max(0)
          }
          if @common.xml_attr(tchild, "Height").bind(@common.parse_double_safe)
            is Some(h) {
            sheet.set_row_height(row_idx, h)
          }
          let mut c_idx = 0
          for cnode in @common.xml_children(doc, tchild.id) {
            if cnode.name != "Cell" {
              continue
            }
            if @common.xml_attr(cnode, "Index").bind(@common.parse_int_safe)
              is Some(idx) {
              c_idx = (idx - 1).max(0)
            }
            budget.charge_objects(1, part="excel2003xml-cell")
            let merge_across = @common.xml_attr(cnode, "MergeAcross")
              .bind(@common.parse_int_safe)
              .unwrap_or(0)
              .max(0)
            let merge_down = @common.xml_attr(cnode, "MergeDown")
              .bind(@common.parse_int_safe)
              .unwrap_or(0)
              .max(0)
            if merge_across > 0 || merge_down > 0 {
              sheet.add_merge(
                row_idx,
                c_idx,
                row_idx + merge_down,
                c_idx + merge_across,
              )
            }
            let st = @common.xml_attr(cnode, "StyleID").bind(id => {
              styles.get(id)
            })
            let mut data_type = ""
            let mut data_text = ""
            if @common.xml_first_child(doc, cnode.id, "Data") is Some(dnode) {
              data_type = @common.xml_attr(dnode, "Type").unwrap_or("String")
              data_text = @common.xml_collect_text(doc, dnode)
            }
            let kind : @common.XlsxCellKind = match
              @common.xml_attr(cnode, "Formula") {
              Some(raw_f) => {
                let (expr, conv_ok) = r1c1_to_a1(raw_f, row_idx, c_idx)
                if !conv_ok {
                  collector.loss(
                    "formula-ref-invalid",
                    "\{name}!\{@common.xlsx_cell_ref(row_idx, c_idx)}",
                    "xl/worksheets",
                    "R1C1 formula contained out-of-bounds reference",
                  )
                }
                let cached_num = if data_type == "Number" {
                  @common.parse_double_safe(data_text)
                } else {
                  None
                }
                let cached_bool = if data_type == "Boolean" {
                  Some(data_text == "1" || data_text.to_lower() == "true")
                } else {
                  None
                }
                let cached_err = if data_type == "Error" {
                  Some(data_text)
                } else {
                  None
                }
                let cached_str = if data_type == "String" ||
                  data_type == "DateTime" {
                  Some(data_text)
                } else {
                  None
                }
                Formula(
                  expr~,
                  cached_num~,
                  cached_str~,
                  cached_bool~,
                  cached_err~,
                )
              }
              None =>
                match data_type {
                  "Number" =>
                    match @common.parse_double_safe(data_text) {
                      Some(n) => Number(n)
                      None => Text(data_text)
                    }
                  "Boolean" =>
                    Bool(data_text == "1" || data_text.to_lower() == "true")
                  "Error" => Error(data_text)
                  "" => Empty
                  _ => Text(data_text)
                }
            }
            match kind {
              Empty => ()
              _ =>
                sheet.set_cell(
                  row_idx,
                  c_idx,
                  kind,
                  num_fmt?=st.bind(s => s.num_fmt),
                  bold=st.map(s => s.bold).unwrap_or(false),
                  italic=st.map(s => s.italic).unwrap_or(false),
                  fill?=st.bind(s => s.fill),
                  color?=st.bind(s => s.color),
                )
            }
            c_idx += merge_across + 1
          }
          row_idx += 1
        }
      }
    }
  }
  if builder.sheets.is_empty() {
    ignore(builder.add_sheet("Sheet1"))
  }
  let out = builder.build(budget)
  collector.finish("xlsx", out)
}
