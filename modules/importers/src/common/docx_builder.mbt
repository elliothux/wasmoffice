///|
/// Styled text run emitted by `DocxBuilder`.
pub(all) struct DocxRun {
  text : String
  bold : Bool
  italic : Bool
  underline : Bool
  strike : Bool
  size_pt : Double?
  color : String?
  font : String?
}

///|
pub fn DocxRun::plain(text : String) -> DocxRun {
  {
    text,
    bold: false,
    italic: false,
    underline: false,
    strike: false,
    size_pt: None,
    color: None,
    font: None,
  }
}

///|
/// One cell inside a DOCX table row.
pub(all) struct DocxTableCell {
  row_span : Int32
  col_span : Int32
  paragraphs : Array[Array[DocxRun]]
  fill : String?
}

///|
pub(all) struct DocxTableRow {
  cells : Array[DocxTableCell]
}

///|
priv struct DocxImageAsset {
  rel_id : String
  part_name : String
  ext : String
  content_type : String
  bytes : Bytes
  cx_emu : Int64
  cy_emu : Int64
  alt : String
}

///|
priv enum DocxBlock {
  Para(
    Array[DocxRun],
    heading~ : Int32?,
    list_level~ : Int32?,
    ordered~ : Bool,
    align~ : String?,
    page_break~ : Bool,
  )
  Table(Array[DocxTableRow], col_widths_pt~ : Array[Double])
  Image(DocxImageAsset, page_break~ : Bool)
}

///|
/// Minimal valid OOXML DOCX package builder using `wasmoffice/core`.
struct DocxBuilder {
  blocks : Array[DocxBlock]
  images : Array[DocxImageAsset]
  mut title : String?
  mut has_lists : Bool
}

///|
pub fn DocxBuilder::new() -> DocxBuilder {
  { blocks: [], images: [], title: None, has_lists: false, }
}

///|
pub fn DocxBuilder::set_title(self : DocxBuilder, title : String) -> Unit {
  if !title.trim(chars=" \t\r\n").is_empty() {
    self.title = Some(title.trim(chars=" \t\r\n").to_owned())
  }
}

///|
pub fn DocxBuilder::add_paragraph(
  self : DocxBuilder,
  runs : Array[DocxRun],
  heading? : Int32,
  list_level? : Int32,
  ordered~ : Bool = false,
  align? : String,
  page_break~ : Bool = false,
) -> Unit {
  if list_level is Some(_) {
    self.has_lists = true
  }
  self.blocks.push(
    Para(runs, heading~, list_level~, ordered~, align~, page_break~),
  )
}

///|
pub fn DocxBuilder::add_heading(
  self : DocxBuilder,
  level : Int32,
  text : String,
  page_break~ : Bool = false,
) -> Unit {
  let clamped = level.max(1).min(9)
  self.add_paragraph([DocxRun::plain(text)], heading=clamped, page_break~)
}

///|
pub fn DocxBuilder::add_table(
  self : DocxBuilder,
  rows : Array[DocxTableRow],
  col_widths_pt~ : Array[Double] = [],
) -> Unit {
  if !rows.is_empty() {
    self.blocks.push(Table(rows, col_widths_pt~))
  }
}

///|
/// Validates and embeds a PNG/JPEG image inline. Returns `false` if invalid or over pixel budget.
pub fn DocxBuilder::add_image(
  self : DocxBuilder,
  bytes : Bytes,
  budget : ImportBudget,
  width_pt? : Double,
  height_pt? : Double,
  alt~ : String = "image",
  page_break~ : Bool = false,
  part~ : String = "",
) -> Bool {
  guard validate_image(bytes, budget, part~) is Some(info) else { return false }
  let index = self.images.length() + 1
  let w_pt = width_pt
    .unwrap_or(info.width.to_double() * 0.75)
    .max(1.0)
    .min(468.0)
  let h_pt = match height_pt {
    Some(h) => h.max(1.0)
    None =>
      (info.height.to_double() *
      0.75 *
      (w_pt / (info.width.to_double() * 0.75).max(1.0))).max(1.0)
  }
  let asset : DocxImageAsset = {
    rel_id: "img\{index}",
    part_name: "word/media/image\{index}.\{info.ext}",
    ext: info.ext,
    content_type: info.content_type,
    bytes,
    cx_emu: (w_pt * 12700.0).round().to_int64(),
    cy_emu: (h_pt * 12700.0).round().to_int64(),
    alt,
  }
  self.images.push(asset)
  self.blocks.push(Image(asset, page_break~))
  true
}

///|
fn write_docx_runs(out : StringBuilder, runs : Array[DocxRun]) -> Unit {
  for run in runs {
    if run.text.is_empty() {
      continue
    }
    let has_rpr = run.bold ||
      run.italic ||
      run.underline ||
      run.strike ||
      run.size_pt is Some(_) ||
      run.color is Some(_) ||
      run.font is Some(_)
    out.write_string("<w:r>")
    if has_rpr {
      out.write_string("<w:rPr>")
      if run.font is Some(font) {
        let esc = escape_xml(font)
        out.write_string(
          "<w:rFonts w:ascii=\"\{esc}\" w:hAnsi=\"\{esc}\" w:eastAsia=\"\{esc}\" w:cs=\"\{esc}\"/>",
        )
      }
      if run.bold {
        out.write_string("<w:b/><w:bCs/>")
      }
      if run.italic {
        out.write_string("<w:i/><w:iCs/>")
      }
      if run.underline {
        out.write_string("<w:u w:val=\"single\"/>")
      }
      if run.strike {
        out.write_string("<w:strike/>")
      }
      if run.color is Some(color) {
        out.write_string("<w:color w:val=\"\{escape_xml(color)}\"/>")
      }
      if run.size_pt is Some(pt) {
        let half_pt = (pt * 2.0).round().to_int().max(2).min(400)
        out.write_string(
          "<w:sz w:val=\"\{half_pt}\"/><w:szCs w:val=\"\{half_pt}\"/>",
        )
      }
      out.write_string("</w:rPr>")
    }
    out.write_string("<w:t xml:space=\"preserve\">")
    out.write_string(escape_xml(run.text))
    out.write_string("</w:t></w:r>")
  }
}

///|
fn write_docx_table(
  out : StringBuilder,
  rows : Array[DocxTableRow],
  col_widths_pt : Array[Double],
) -> Unit {
  let mut cols = col_widths_pt.length()
  for row in rows {
    let mut sum = 0
    for cell in row.cells {
      sum += cell.col_span.max(1)
    }
    if sum > cols {
      cols = sum
    }
  }
  if cols <= 0 {
    return
  }
  // Track remaining vertical-merge rows per grid column for <w:vMerge/> continuations.
  let vspan_rem : Array[Int32] = Array::make(cols, 0)
  out.write_string(
    "<w:tbl><w:tblPr><w:tblW w:w=\"0\" w:type=\"auto\"/><w:tblBorders><w:top w:val=\"single\" w:sz=\"4\" w:space=\"0\" w:color=\"auto\"/><w:left w:val=\"single\" w:sz=\"4\" w:space=\"0\" w:color=\"auto\"/><w:bottom w:val=\"single\" w:sz=\"4\" w:space=\"0\" w:color=\"auto\"/><w:right w:val=\"single\" w:sz=\"4\" w:space=\"0\" w:color=\"auto\"/><w:insideH w:val=\"single\" w:sz=\"4\" w:space=\"0\" w:color=\"auto\"/><w:insideV w:val=\"single\" w:sz=\"4\" w:space=\"0\" w:color=\"auto\"/></w:tblBorders></w:tblPr><w:tblGrid>",
  )
  for c in 0..<cols {
    let width_pt = if c < col_widths_pt.length() && col_widths_pt[c] > 0.0 {
      col_widths_pt[c]
    } else {
      468.0 / cols.to_double()
    }
    let twips = (width_pt * 20.0).round().to_int().max(120)
    out.write_string("<w:gridCol w:w=\"\{twips}\"/>")
  }
  out.write_string("</w:tblGrid>")
  for row in rows {
    out.write_string("<w:tr>")
    let mut col = 0
    let mut ci = 0
    while col < cols {
      if vspan_rem[col] > 0 {
        out.write_string("<w:tc><w:tcPr><w:vMerge/></w:tcPr><w:p/></w:tc>")
        vspan_rem[col] -= 1
        col += 1
        continue
      }
      if ci >= row.cells.length() {
        out.write_string("<w:tc><w:tcPr/><w:p/></w:tc>")
        col += 1
        continue
      }
      let cell = row.cells[ci]
      ci += 1
      let cspan = cell.col_span.max(1).min(cols - col)
      let rspan = cell.row_span.max(1)
      out.write_string("<w:tc><w:tcPr>")
      if cspan > 1 {
        out.write_string("<w:gridSpan w:val=\"\{cspan}\"/>")
      }
      if rspan > 1 {
        out.write_string("<w:vMerge w:val=\"restart\"/>")
        for k in 0..<cspan {
          vspan_rem[col + k] = rspan - 1
        }
      }
      if cell.fill is Some(fill) {
        out.write_string(
          "<w:shd w:val=\"clear\" w:color=\"auto\" w:fill=\"\{escape_xml(fill)}\"/>",
        )
      }
      out.write_string("</w:tcPr>")
      if cell.paragraphs.is_empty() {
        out.write_string("<w:p/>")
      } else {
        for para in cell.paragraphs {
          out.write_string("<w:p>")
          write_docx_runs(out, para)
          out.write_string("</w:p>")
        }
      }
      out.write_string("</w:tc>")
      col += cspan
    }
    out.write_string("</w:tr>")
  }
  out.write_string("</w:tbl>")
}

///|
fn docx_styles_xml() -> String {
  let out = StringBuilder()
  out.write_string(
    "<w:styles xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"><w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii=\"Times New Roman\" w:hAnsi=\"Times New Roman\" w:eastAsia=\"Times New Roman\" w:cs=\"Times New Roman\"/><w:sz w:val=\"22\"/><w:szCs w:val=\"22\"/></w:rPr></w:rPrDefault><w:pPrDefault/></w:docDefaults><w:style w:type=\"paragraph\" w:default=\"1\" w:styleId=\"Normal\"><w:name w:val=\"Normal\"/></w:style><w:style w:type=\"character\" w:default=\"1\" w:styleId=\"DefaultParagraphFont\"><w:name w:val=\"Default Paragraph Font\"/></w:style><w:style w:type=\"character\" w:styleId=\"Emphasis\"><w:name w:val=\"Emphasis\"/><w:basedOn w:val=\"DefaultParagraphFont\"/><w:rPr><w:i/><w:iCs/></w:rPr></w:style><w:style w:type=\"character\" w:styleId=\"Strong\"><w:name w:val=\"Strong\"/><w:basedOn w:val=\"DefaultParagraphFont\"/><w:rPr><w:b/><w:bCs/></w:rPr></w:style>",
  )
  for level in 1..<=9 {
    let sz = (36 - (level - 1) * 2).max(20)
    out.write_string(
      "<w:style w:type=\"paragraph\" w:styleId=\"Heading\{level}\"><w:name w:val=\"Heading \{level}\"/><w:basedOn w:val=\"Normal\"/><w:next w:val=\"Normal\"/><w:qFormat/><w:pPr><w:outlineLvl w:val=\"\{level - 1}\"/></w:pPr><w:rPr><w:b/><w:bCs/><w:sz w:val=\"\{sz}\"/><w:szCs w:val=\"\{sz}\"/></w:rPr></w:style>",
    )
  }
  out.write_string("</w:styles>")
  out.to_string()
}

///|
fn docx_numbering_xml() -> String {
  let out = StringBuilder()
  out.write_string(
    "<w:numbering xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"><w:abstractNum w:abstractNumId=\"0\">",
  )
  for lvl in 0..<9 {
    let left = (lvl + 1) * 720
    out.write_string(
      "<w:lvl w:ilvl=\"\{lvl}\"><w:start w:val=\"1\"/><w:numFmt w:val=\"bullet\"/><w:lvlText w:val=\"•\"/><w:lvlJc w:val=\"left\"/><w:pPr><w:ind w:left=\"\{left}\" w:hanging=\"360\"/></w:pPr></w:lvl>",
    )
  }
  out.write_string("</w:abstractNum><w:abstractNum w:abstractNumId=\"1\">")
  for lvl in 0..<9 {
    let left = (lvl + 1) * 720
    out.write_string(
      "<w:lvl w:ilvl=\"\{lvl}\"><w:start w:val=\"1\"/><w:numFmt w:val=\"decimal\"/><w:lvlText w:val=\"%\{lvl + 1}.\"/><w:lvlJc w:val=\"left\"/><w:pPr><w:ind w:left=\"\{left}\" w:hanging=\"360\"/></w:pPr></w:lvl>",
    )
  }
  out.write_string(
    "</w:abstractNum><w:num w:numId=\"1\"><w:abstractNumId w:val=\"0\"/></w:num><w:num w:numId=\"2\"><w:abstractNumId w:val=\"1\"/></w:num></w:numbering>",
  )
  out.to_string()
}

///|
/// Serializes all accumulated blocks into valid OOXML DOCX package bytes.
pub fn DocxBuilder::build(
  self : DocxBuilder,
  budget : ImportBudget,
) -> Bytes raise @failure.Failure {
  let parts : Map[String, Bytes] = Map([])
  let body = StringBuilder()
  body.write_string(
    "<w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\" xmlns:wp=\"http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing\" xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" xmlns:pic=\"http://schemas.openxmlformats.org/drawingml/2006/picture\"><w:body>",
  )
  if self.blocks.is_empty() {
    body.write_string("<w:p/>")
  }
  let mut doc_pr_id = 1
  for block in self.blocks {
    match block {
      Para(runs, heading~, list_level~, ordered~, align~, page_break~) => {
        let has_ppr = heading is Some(_) ||
          list_level is Some(_) ||
          align is Some(_) ||
          page_break
        body.write_string("<w:p>")
        if has_ppr {
          body.write_string("<w:pPr>")
          if heading is Some(lvl) {
            body.write_string(
              "<w:pStyle w:val=\"Heading\{lvl.max(1).min(9)}\"/>",
            )
          }
          if list_level is Some(lvl) {
            let num_id = if ordered { 2 } else { 1 }
            body.write_string(
              "<w:numPr><w:ilvl w:val=\"\{lvl.max(0).min(8)}\"/><w:numId w:val=\"\{num_id}\"/></w:numPr>",
            )
          }
          if page_break {
            body.write_string("<w:pageBreakBefore/>")
          }
          if align is Some(jc) {
            body.write_string("<w:jc w:val=\"\{escape_xml(jc)}\"/>")
          }
          body.write_string("</w:pPr>")
        }
        write_docx_runs(body, runs)
        body.write_string("</w:p>")
      }
      Table(rows, col_widths_pt~) => write_docx_table(body, rows, col_widths_pt)
      Image(asset, page_break~) => {
        let id = doc_pr_id
        doc_pr_id += 1
        let alt = escape_xml(asset.alt)
        body.write_string("<w:p>")
        if page_break {
          body.write_string("<w:pPr><w:pageBreakBefore/></w:pPr>")
        }
        body.write_string(
          "<w:r><w:drawing><wp:inline distT=\"0\" distB=\"0\" distL=\"0\" distR=\"0\"><wp:extent cx=\"\{asset.cx_emu}\" cy=\"\{asset.cy_emu}\"/><wp:docPr id=\"\{id}\" name=\"\{alt}\"/><wp:cNvGraphicFramePr><a:graphicFrameLocks noChangeAspect=\"1\"/></wp:cNvGraphicFramePr><a:graphic><a:graphicData uri=\"http://schemas.openxmlformats.org/drawingml/2006/picture\"><pic:pic><pic:nvPicPr><pic:cNvPr id=\"\{id}\" name=\"\{alt}\"/><pic:cNvPicPr/></pic:nvPicPr><pic:blipFill><a:blip r:embed=\"\{asset.rel_id}\"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill><pic:spPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"\{asset.cx_emu}\" cy=\"\{asset.cy_emu}\"/></a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></pic:spPr></pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>",
        )
      }
    }
  }
  body.write_string(
    "<w:sectPr><w:pgSz w:w=\"12240\" w:h=\"15840\"/><w:pgMar w:top=\"1440\" w:right=\"1440\" w:bottom=\"1440\" w:left=\"1440\" w:header=\"720\" w:footer=\"720\" w:gutter=\"0\"/></w:sectPr></w:body></w:document>",
  )
  parts["word/document.xml"] = @utf8.encode(body.to_string())
  parts["word/styles.xml"] = @utf8.encode(docx_styles_xml())
  parts["word/settings.xml"] = b"<w:settings xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"/>"
  let doc_rels = StringBuilder()
  doc_rels.write_string(
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"styles\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/><Relationship Id=\"settings\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/settings\" Target=\"settings.xml\"/>",
  )
  let types = StringBuilder()
  types.write_string(
    "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>",
  )
  let exts_seen : Set[String] = Set([])
  for img in self.images {
    if !exts_seen.contains(img.ext) {
      exts_seen.insert(img.ext)
      types.write_string(
        "<Default Extension=\"\{img.ext}\" ContentType=\"\{img.content_type}\"/>",
      )
    }
    parts[img.part_name] = img.bytes
    let target = img.part_name[5:].to_owned()
    doc_rels.write_string(
      "<Relationship Id=\"\{img.rel_id}\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/image\" Target=\"\{target}\"/>",
    )
  }
  if self.has_lists {
    parts["word/numbering.xml"] = @utf8.encode(docx_numbering_xml())
    doc_rels.write_string(
      "<Relationship Id=\"numbering\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/numbering\" Target=\"numbering.xml\"/>",
    )
    types.write_string(
      "<Override PartName=\"/word/numbering.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.numbering+xml\"/>",
    )
  }
  doc_rels.write_string("</Relationships>")
  parts["word/_rels/document.xml.rels"] = @utf8.encode(doc_rels.to_string())
  let root_rels = StringBuilder()
  root_rels.write_string(
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"officeDocument\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"word/document.xml\"/>",
  )
  if self.title is Some(title) {
    parts["docProps/core.xml"] = @utf8.encode(
      "<cp:coreProperties xmlns:cp=\"http://schemas.openxmlformats.org/package/2006/metadata/core-properties\" xmlns:dc=\"http://purl.org/dc/elements/1.1/\"><dc:title>\{escape_xml(title)}</dc:title></cp:coreProperties>",
    )
    root_rels.write_string(
      "<Relationship Id=\"coreProps\" Type=\"http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties\" Target=\"docProps/core.xml\"/>",
    )
    types.write_string(
      "<Override PartName=\"/docProps/core.xml\" ContentType=\"application/vnd.openxmlformats-package.core-properties+xml\"/>",
    )
  }
  root_rels.write_string("</Relationships>")
  parts["_rels/.rels"] = @utf8.encode(root_rels.to_string())
  types.write_string(
    "<Override PartName=\"/word/document.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml\"/><Override PartName=\"/word/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml\"/><Override PartName=\"/word/settings.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.settings+xml\"/></Types>",
  )
  parts["[Content_Types].xml"] = @utf8.encode(types.to_string())
  build_zip_package(parts, budget)
}
