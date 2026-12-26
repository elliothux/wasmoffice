///|
priv enum PptxElement {
  TextShape(
    x_emu~ : Int64,
    y_emu~ : Int64,
    cx_emu~ : Int64,
    cy_emu~ : Int64,
    text~ : String,
    font_size_pt~ : Double,
    color~ : String?,
    bold~ : Bool,
    italic~ : Bool,
    fill~ : String?,
    stroke~ : String?,
    stroke_emu~ : Int64,
    preset~ : String,
    name~ : String,
  )
  Connector(
    x_emu~ : Int64,
    y_emu~ : Int64,
    cx_emu~ : Int64,
    cy_emu~ : Int64,
    flip_h~ : Bool,
    flip_v~ : Bool,
    stroke~ : String,
    stroke_emu~ : Int64,
    name~ : String,
  )
  Table(
    x_emu~ : Int64,
    y_emu~ : Int64,
    cx_emu~ : Int64,
    cy_emu~ : Int64,
    col_widths_emu~ : Array[Int64],
    row_heights_emu~ : Array[Int64],
    rows~ : Array[Array[String]],
    name~ : String,
  )
  Image(
    x_emu~ : Int64,
    y_emu~ : Int64,
    cx_emu~ : Int64,
    cy_emu~ : Int64,
    rel_id~ : String,
    part_name~ : String,
    ext~ : String,
    content_type~ : String,
    bytes~ : Bytes,
    name~ : String,
  )
}

///|
/// One slide inside a `PptxBuilder`.
struct PptxSlideBuilder {
  name : String
  elements : Array[PptxElement]
  mut notes : String?
  mut next_img : Int32
  parent_images : Ref[Int32]
}

///|
pub fn PptxSlideBuilder::add_text_shape(
  self : PptxSlideBuilder,
  x_emu : Int64,
  y_emu : Int64,
  cx_emu : Int64,
  cy_emu : Int64,
  text : String,
  font_size_pt~ : Double = 14.0,
  color? : String,
  bold~ : Bool = false,
  italic~ : Bool = false,
  fill? : String,
  stroke? : String,
  stroke_emu~ : Int64 = 12700L,
  preset~ : String = "rect",
  name~ : String = "Shape",
) -> Unit {
  self.elements.push(
    TextShape(
      x_emu=x_emu.max(0L),
      y_emu=y_emu.max(0L),
      cx_emu=cx_emu.max(12700L),
      cy_emu=cy_emu.max(12700L),
      text~,
      font_size_pt~,
      color~,
      bold~,
      italic~,
      fill~,
      stroke~,
      stroke_emu~,
      preset~,
      name~,
    ),
  )
}

///|
pub fn PptxSlideBuilder::add_connector(
  self : PptxSlideBuilder,
  x1_emu : Int64,
  y1_emu : Int64,
  x2_emu : Int64,
  y2_emu : Int64,
  stroke~ : String = "000000",
  stroke_emu~ : Int64 = 12700L,
  name~ : String = "Connector",
) -> Unit {
  let x_emu = x1_emu.min(x2_emu).max(0L)
  let y_emu = y1_emu.min(y2_emu).max(0L)
  let cx_emu = (x2_emu - x1_emu).abs().max(0L)
  let cy_emu = (y2_emu - y1_emu).abs().max(0L)
  self.elements.push(
    Connector(
      x_emu~,
      y_emu~,
      cx_emu~,
      cy_emu~,
      flip_h=x2_emu < x1_emu,
      flip_v=y2_emu < y1_emu,
      stroke~,
      stroke_emu~,
      name~,
    ),
  )
}

///|
pub fn PptxSlideBuilder::add_table(
  self : PptxSlideBuilder,
  x_emu : Int64,
  y_emu : Int64,
  cx_emu : Int64,
  cy_emu : Int64,
  rows : Array[Array[String]],
  col_widths_emu~ : Array[Int64] = [],
  row_heights_emu~ : Array[Int64] = [],
  name~ : String = "Table",
) -> Unit {
  if rows.is_empty() {
    return
  }
  self.elements.push(
    Table(
      x_emu=x_emu.max(0L),
      y_emu=y_emu.max(0L),
      cx_emu=cx_emu.max(12700L),
      cy_emu=cy_emu.max(12700L),
      col_widths_emu~,
      row_heights_emu~,
      rows~,
      name~,
    ),
  )
}

///|
pub fn PptxSlideBuilder::add_image(
  self : PptxSlideBuilder,
  bytes : Bytes,
  budget : ImportBudget,
  x_emu : Int64,
  y_emu : Int64,
  cx_emu : Int64,
  cy_emu : Int64,
  name~ : String = "Picture",
  part~ : String = "",
) -> Bool {
  guard validate_image(bytes, budget, part~) is Some(_) else { return false }
  guard validate_image_ext(bytes[:]) is Some((ext, content_type)) else {
    return false
  }
  self.parent_images.val += 1
  let global_id = self.parent_images.val
  let local_id = self.next_img
  self.next_img += 1
  self.elements.push(
    Image(
      x_emu=x_emu.max(0L),
      y_emu=y_emu.max(0L),
      cx_emu=cx_emu.max(12700L),
      cy_emu=cy_emu.max(12700L),
      rel_id="img\{local_id}",
      part_name="ppt/media/image\{global_id}.\{ext}",
      ext~,
      content_type~,
      bytes~,
      name~,
    ),
  )
  true
}

///|
fn validate_image_ext(bytes : BytesView) -> (String, String)? {
  if bytes.length() >= 8 && bytes[:8] == b"\x89PNG\r\n\x1a\n" {
    Some(("png", "image/png"))
  } else if bytes.length() >= 3 && bytes[:3] == b"\xff\xd8\xff" {
    Some(("jpg", "image/jpeg"))
  } else {
    None
  }
}

///|
pub fn PptxSlideBuilder::set_notes(
  self : PptxSlideBuilder,
  text : String,
) -> Unit {
  if !text.trim(chars=" \t\r\n").is_empty() {
    self.notes = Some(text)
  }
}

///|
/// Minimal valid OOXML PPTX presentation builder matching `wasmoffice/formats/pptx`.
pub struct PptxBuilder {
  slides : Array[PptxSlideBuilder]
  mut cx_emu : Int64
  mut cy_emu : Int64
  theme_colors : Map[String, String]
  next_image : Ref[Int32]
}

///|
pub fn PptxBuilder::new() -> PptxBuilder {
  {
    slides: [],
    cx_emu: 12_192_000L,
    cy_emu: 6_858_000L,
    theme_colors: Map([
      ("dk1", "000000"),
      ("lt1", "FFFFFF"),
      ("dk2", "1F497D"),
      ("lt2", "EEECE1"),
      ("accent1", "4F81BD"),
      ("accent2", "C0504D"),
      ("accent3", "9BBB59"),
      ("accent4", "8064A2"),
      ("accent5", "4BACC6"),
      ("accent6", "F79646"),
      ("hlink", "0000FF"),
      ("folHlink", "800080"),
    ]),
    next_image: Ref(0),
  }
}

///|
pub fn PptxBuilder::set_slide_size_emu(
  self : PptxBuilder,
  cx_emu : Int64,
  cy_emu : Int64,
) -> Unit {
  if cx_emu > 0L && cy_emu > 0L {
    self.cx_emu = cx_emu
    self.cy_emu = cy_emu
  }
}

///|
pub fn PptxBuilder::set_theme_color(
  self : PptxBuilder,
  slot : String,
  hex : String,
) -> Unit {
  if self.theme_colors.contains(slot) && normalize_hex_color(hex) is Some(norm) {
    self.theme_colors[slot] = norm
  }
}

///|
pub fn PptxBuilder::add_slide(
  self : PptxBuilder,
  name~ : String = "",
) -> PptxSlideBuilder {
  let slide : PptxSlideBuilder = {
    name,
    elements: [],
    notes: None,
    next_img: 1,
    parent_images: self.next_image,
  }
  self.slides.push(slide)
  slide
}

///|
fn pptx_theme_xml(colors : Map[String, String]) -> String {
  let out = StringBuilder()
  out.write_string(
    "<a:theme xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" name=\"wasmoffice\"><a:themeElements><a:clrScheme name=\"Imported\">",
  )
  for
    name in [
      "dk1", "lt1", "dk2", "lt2", "accent1", "accent2", "accent3", "accent4", "accent5",
      "accent6", "hlink", "folHlink",
    ] {
    let val = colors.get(name).unwrap_or("000000")
    out.write_string("<a:\{name}><a:srgbClr val=\"\{val}\"/></a:\{name}>")
  }
  out.write_string(
    "</a:clrScheme><a:fontScheme name=\"Default\"><a:majorFont><a:latin typeface=\"Arial\"/><a:ea typeface=\"\"/><a:cs typeface=\"\"/></a:majorFont><a:minorFont><a:latin typeface=\"Arial\"/><a:ea typeface=\"\"/><a:cs typeface=\"\"/></a:minorFont></a:fontScheme><a:fmtScheme name=\"Default\"><a:fillStyleLst>",
  )
  let fill = "<a:solidFill><a:schemeClr val=\"phClr\"/></a:solidFill>"
  for _ in 0..<3 {
    out.write_string(fill)
  }
  out.write_string("</a:fillStyleLst><a:lnStyleLst>")
  for width in [6350, 12700, 19050] {
    out.write_string(
      "<a:ln w=\"\{width}\">\{fill}<a:prstDash val=\"solid\"/></a:ln>",
    )
  }
  out.write_string("</a:lnStyleLst><a:effectStyleLst>")
  for _ in 0..<3 {
    out.write_string("<a:effectStyle><a:effectLst/></a:effectStyle>")
  }
  out.write_string("</a:effectStyleLst><a:bgFillStyleLst>")
  for _ in 0..<3 {
    out.write_string(fill)
  }
  out.write_string(
    "</a:bgFillStyleLst></a:fmtScheme></a:themeElements></a:theme>",
  )
  out.to_string()
}

///|
fn empty_grp_sp_tree() -> String {
  "<p:spTree><p:nvGrpSpPr><p:cNvPr id=\"1\" name=\"\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"0\" cy=\"0\"/><a:chOff x=\"0\" y=\"0\"/><a:chExt cx=\"0\" cy=\"0\"/></a:xfrm></p:grpSpPr>"
}

///|
fn write_pptx_text_body(
  out : StringBuilder,
  text : String,
  font_size_pt : Double,
  color : String?,
  bold : Bool,
  italic : Bool,
) -> Unit {
  let sz = (font_size_pt * 100.0).round().to_int().max(600).min(14400)
  let clr = color.unwrap_or("000000")
  out.write_string("<p:txBody><a:bodyPr wrap=\"square\"/><a:lstStyle/>")
  let b_attr = if bold { " b=\"1\"" } else { "" }
  let i_attr = if italic { " i=\"1\"" } else { "" }
  for line in text.split("\n") {
    out.write_string(
      "<a:p><a:r><a:rPr lang=\"en-US\" sz=\"\{sz}\"\{b_attr}\{i_attr}><a:solidFill><a:srgbClr val=\"\{escape_xml(clr)}\"/></a:solidFill></a:rPr><a:t>\{escape_xml(line.to_owned())}</a:t></a:r></a:p>",
    )
  }
  out.write_string("</p:txBody>")
}

///|
/// Serializes all slides, shapes, connectors, tables, images, notes, and theme into valid PPTX bytes.
pub fn PptxBuilder::build(
  self : PptxBuilder,
  budget : ImportBudget,
) -> Bytes raise @failure.Failure {
  if self.slides.is_empty() {
    ignore(self.add_slide(name="Slide 1"))
  }
  let p_ns = "http://schemas.openxmlformats.org/presentationml/2006/main"
  let a_ns = "http://schemas.openxmlformats.org/drawingml/2006/main"
  let r_ns = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
  let rel_ns = "http://schemas.openxmlformats.org/package/2006/relationships"
  let parts : Map[String, Bytes] = Map([])
  let types = StringBuilder()
  types.write_string(
    "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>",
  )
  let exts_seen : Set[String] = Set([])
  let pres_rels = StringBuilder()
  pres_rels.write_string(
    "<Relationships xmlns=\"\{rel_ns}\"><Relationship Id=\"master1\" Type=\"\{r_ns}/slideMaster\" Target=\"slideMasters/slideMaster1.xml\"/>",
  )
  let sld_ids = StringBuilder()
  let mut has_notes_master = false
  for idx, slide in self.slides {
    let num = idx + 1
    sld_ids.write_string("<p:sldId id=\"\{256 + idx}\" r:id=\"slide\{num}\"/>")
    pres_rels.write_string(
      "<Relationship Id=\"slide\{num}\" Type=\"\{r_ns}/slide\" Target=\"slides/slide\{num}.xml\"/>",
    )
    types.write_string(
      "<Override PartName=\"/ppt/slides/slide\{num}.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slide+xml\"/>",
    )
    let sld_rels = StringBuilder()
    sld_rels.write_string(
      "<Relationships xmlns=\"\{rel_ns}\"><Relationship Id=\"layout1\" Type=\"\{r_ns}/slideLayout\" Target=\"../slideLayouts/slideLayout1.xml\"/>",
    )
    let sp_xml = StringBuilder()
    sp_xml.write_string(
      "<p:sld xmlns:p=\"\{p_ns}\" xmlns:a=\"\{a_ns}\" xmlns:r=\"\{r_ns}\"><p:cSld name=\"\{escape_xml(slide.name)}\">\{empty_grp_sp_tree()}",
    )
    let mut sp_id = 2
    for elem in slide.elements {
      let cid = sp_id
      sp_id += 1
      match elem {
        TextShape(
          x_emu~,
          y_emu~,
          cx_emu~,
          cy_emu~,
          text~,
          font_size_pt~,
          color~,
          bold~,
          italic~,
          fill~,
          stroke~,
          stroke_emu~,
          preset~,
          name~,
        ) => {
          sp_xml.write_string(
            "<p:sp><p:nvSpPr><p:cNvPr id=\"\{cid}\" name=\"\{escape_xml(name)}\"/><p:cNvSpPr/><p:nvPr/></p:nvSpPr><p:spPr><a:xfrm><a:off x=\"\{x_emu}\" y=\"\{y_emu}\"/><a:ext cx=\"\{cx_emu}\" cy=\"\{cy_emu}\"/></a:xfrm><a:prstGeom prst=\"\{escape_xml(preset)}\"><a:avLst/></a:prstGeom>",
          )
          if fill is Some(f) {
            sp_xml.write_string(
              "<a:solidFill><a:srgbClr val=\"\{escape_xml(f)}\"/></a:solidFill>",
            )
          } else {
            sp_xml.write_string("<a:noFill/>")
          }
          if stroke is Some(st) {
            sp_xml.write_string(
              "<a:ln w=\"\{stroke_emu}\"><a:solidFill><a:srgbClr val=\"\{escape_xml(st)}\"/></a:solidFill></a:ln>",
            )
          }
          sp_xml.write_string("</p:spPr>")
          write_pptx_text_body(sp_xml, text, font_size_pt, color, bold, italic)
          sp_xml.write_string("</p:sp>")
        }
        Connector(
          x_emu~,
          y_emu~,
          cx_emu~,
          cy_emu~,
          flip_h~,
          flip_v~,
          stroke~,
          stroke_emu~,
          name~,
        ) => {
          let fh_attr = if flip_h { " flipH=\"1\"" } else { "" }
          let fv_attr = if flip_v { " flipV=\"1\"" } else { "" }
          sp_xml.write_string(
            "<p:cxnSp><p:nvCxnSpPr><p:cNvPr id=\"\{cid}\" name=\"\{escape_xml(name)}\"/><p:cNvCxnSpPr/><p:nvPr/></p:nvCxnSpPr><p:spPr><a:xfrm\{fh_attr}\{fv_attr}><a:off x=\"\{x_emu}\" y=\"\{y_emu}\"/><a:ext cx=\"\{cx_emu}\" cy=\"\{cy_emu}\"/></a:xfrm><a:prstGeom prst=\"line\"><a:avLst/></a:prstGeom><a:ln w=\"\{stroke_emu}\"><a:solidFill><a:srgbClr val=\"\{escape_xml(stroke)}\"/></a:solidFill></a:ln></p:spPr></p:cxnSp>",
          )
        }
        Table(
          x_emu~,
          y_emu~,
          cx_emu~,
          cy_emu~,
          col_widths_emu~,
          row_heights_emu~,
          rows~,
          name~,
        ) => {
          let mut cols = col_widths_emu.length()
          for row in rows {
            if row.length() > cols {
              cols = row.length()
            }
          }
          if cols <= 0 {
            continue
          }
          sp_xml.write_string(
            "<p:graphicFrame><p:nvGraphicFramePr><p:cNvPr id=\"\{cid}\" name=\"\{escape_xml(name)}\"/><p:cNvGraphicFramePr><a:graphicFrameLocks noGrp=\"1\"/></p:cNvGraphicFramePr><p:nvPr/></p:nvGraphicFramePr><p:xfrm><a:off x=\"\{x_emu}\" y=\"\{y_emu}\"/><a:ext cx=\"\{cx_emu}\" cy=\"\{cy_emu}\"/></p:xfrm><a:graphic><a:graphicData uri=\"http://schemas.openxmlformats.org/drawingml/2006/table\"><a:tbl><a:tblPr/><a:tblGrid>",
          )
          for c in 0..<cols {
            let w = if c < col_widths_emu.length() && col_widths_emu[c] > 0L {
              col_widths_emu[c]
            } else {
              (cx_emu / cols.to_int64()).max(12700L)
            }
            sp_xml.write_string("<a:gridCol w=\"\{w}\"/>")
          }
          sp_xml.write_string("</a:tblGrid>")
          for ri, row in rows {
            let h = if ri < row_heights_emu.length() && row_heights_emu[ri] > 0L {
              row_heights_emu[ri]
            } else {
              (cy_emu / rows.length().to_int64()).max(12700L)
            }
            sp_xml.write_string("<a:tr h=\"\{h}\">")
            for c in 0..<cols {
              let txt = if c < row.length() { row[c] } else { "" }
              sp_xml.write_string(
                "<a:tc><a:txBody><a:bodyPr/><a:lstStyle/><a:p><a:r><a:rPr lang=\"en-US\" sz=\"1200\"/><a:t>\{escape_xml(txt)}</a:t></a:r></a:p></a:txBody><a:tcPr/></a:tc>",
              )
            }
            sp_xml.write_string("</a:tr>")
          }
          sp_xml.write_string(
            "</a:tbl></a:graphicData></a:graphic></p:graphicFrame>",
          )
        }
        Image(
          x_emu~,
          y_emu~,
          cx_emu~,
          cy_emu~,
          rel_id~,
          part_name~,
          ext~,
          content_type~,
          bytes~,
          name~,
        ) => {
          if !exts_seen.contains(ext) {
            exts_seen.insert(ext)
            types.write_string(
              "<Default Extension=\"\{ext}\" ContentType=\"\{content_type}\"/>",
            )
          }
          parts[part_name] = bytes
          let target = "../" + part_name[4:].to_owned()
          sld_rels.write_string(
            "<Relationship Id=\"\{rel_id}\" Type=\"\{r_ns}/image\" Target=\"\{target}\"/>",
          )
          sp_xml.write_string(
            "<p:pic><p:nvPicPr><p:cNvPr id=\"\{cid}\" name=\"\{escape_xml(name)}\"/><p:cNvPicPr/><p:nvPr/></p:nvPicPr><p:blipFill><a:blip r:embed=\"\{rel_id}\"/><a:stretch><a:fillRect/></a:stretch></p:blipFill><p:spPr><a:xfrm><a:off x=\"\{x_emu}\" y=\"\{y_emu}\"/><a:ext cx=\"\{cx_emu}\" cy=\"\{cy_emu}\"/></a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></p:spPr></p:pic>",
          )
        }
      }
    }
    sp_xml.write_string(
      "</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sld>",
    )
    parts["ppt/slides/slide\{num}.xml"] = @utf8.encode(sp_xml.to_string())
    if slide.notes is Some(note_text) {
      has_notes_master = true
      sld_rels.write_string(
        "<Relationship Id=\"notes1\" Type=\"\{r_ns}/notesSlide\" Target=\"../notesSlides/notesSlide\{num}.xml\"/>",
      )
      parts["ppt/notesSlides/notesSlide\{num}.xml"] = @utf8.encode(
        "<p:notes xmlns:p=\"\{p_ns}\" xmlns:a=\"\{a_ns}\" xmlns:r=\"\{r_ns}\"><p:cSld>\{empty_grp_sp_tree()}<p:sp><p:nvSpPr><p:cNvPr id=\"2\" name=\"Notes\"/><p:cNvSpPr/><p:nvPr><p:ph type=\"body\" idx=\"1\"/></p:nvPr></p:nvSpPr><p:spPr/><p:txBody><a:bodyPr/><a:lstStyle/><a:p><a:r><a:rPr lang=\"en-US\"/><a:t>\{escape_xml(note_text)}</a:t></a:r></a:p></p:txBody></p:sp></p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:notes>",
      )
      parts["ppt/notesSlides/_rels/notesSlide\{num}.xml.rels"] = @utf8.encode(
        "<Relationships xmlns=\"\{rel_ns}\"><Relationship Id=\"slide1\" Type=\"\{r_ns}/slide\" Target=\"../slides/slide\{num}.xml\"/></Relationships>",
      )
      types.write_string(
        "<Override PartName=\"/ppt/notesSlides/notesSlide\{num}.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.notesSlide+xml\"/>",
      )
    }
    sld_rels.write_string("</Relationships>")
    parts["ppt/slides/_rels/slide\{num}.xml.rels"] = @utf8.encode(
      sld_rels.to_string(),
    )
  }
  let _ = has_notes_master
  pres_rels.write_string("</Relationships>")
  types.write_string(
    "<Override PartName=\"/ppt/presentation.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml\"/><Override PartName=\"/ppt/slideLayouts/slideLayout1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slideLayout+xml\"/><Override PartName=\"/ppt/slideMasters/slideMaster1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slideMaster+xml\"/><Override PartName=\"/ppt/theme/theme1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.theme+xml\"/></Types>",
  )
  parts["[Content_Types].xml"] = @utf8.encode(types.to_string())
  parts["_rels/.rels"] = @utf8.encode(
    "<Relationships xmlns=\"\{rel_ns}\"><Relationship Id=\"officeDocument\" Type=\"\{r_ns}/officeDocument\" Target=\"ppt/presentation.xml\"/></Relationships>",
  )
  parts["ppt/presentation.xml"] = @utf8.encode(
    "<p:presentation xmlns:p=\"\{p_ns}\" xmlns:r=\"\{r_ns}\"><p:sldMasterIdLst><p:sldMasterId id=\"2147483648\" r:id=\"master1\"/></p:sldMasterIdLst><p:sldIdLst>\{sld_ids.to_string()}</p:sldIdLst><p:sldSz cx=\"\{self.cx_emu}\" cy=\"\{self.cy_emu}\"/><p:notesSz cx=\"6858000\" cy=\"9144000\"/></p:presentation>",
  )
  parts["ppt/_rels/presentation.xml.rels"] = @utf8.encode(pres_rels.to_string())
  parts["ppt/slideLayouts/slideLayout1.xml"] = @utf8.encode(
    "<p:sldLayout xmlns:p=\"\{p_ns}\" xmlns:a=\"\{a_ns}\" type=\"blank\" preserve=\"1\"><p:cSld name=\"Blank\">\{empty_grp_sp_tree()}</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sldLayout>",
  )
  parts["ppt/slideLayouts/_rels/slideLayout1.xml.rels"] = @utf8.encode(
    "<Relationships xmlns=\"\{rel_ns}\"><Relationship Id=\"master1\" Type=\"\{r_ns}/slideMaster\" Target=\"../slideMasters/slideMaster1.xml\"/></Relationships>",
  )
  parts["ppt/slideMasters/slideMaster1.xml"] = @utf8.encode(
    "<p:sldMaster xmlns:p=\"\{p_ns}\" xmlns:a=\"\{a_ns}\" xmlns:r=\"\{r_ns}\"><p:cSld>\{empty_grp_sp_tree()}</p:spTree></p:cSld><p:clrMap accent1=\"accent1\" accent2=\"accent2\" accent3=\"accent3\" accent4=\"accent4\" accent5=\"accent5\" accent6=\"accent6\" bg1=\"lt1\" bg2=\"lt2\" folHlink=\"folHlink\" hlink=\"hlink\" tx1=\"dk1\" tx2=\"dk2\"/><p:sldLayoutIdLst><p:sldLayoutId id=\"2147483649\" r:id=\"layout1\"/></p:sldLayoutIdLst><p:txStyles><p:titleStyle/><p:bodyStyle/><p:otherStyle/></p:txStyles></p:sldMaster>",
  )
  parts["ppt/slideMasters/_rels/slideMaster1.xml.rels"] = @utf8.encode(
    "<Relationships xmlns=\"\{rel_ns}\"><Relationship Id=\"layout1\" Type=\"\{r_ns}/slideLayout\" Target=\"../slideLayouts/slideLayout1.xml\"/><Relationship Id=\"theme1\" Type=\"\{r_ns}/theme\" Target=\"../theme/theme1.xml\"/></Relationships>",
  )
  parts["ppt/theme/theme1.xml"] = @utf8.encode(
    pptx_theme_xml(self.theme_colors),
  )
  build_zip_package(parts, budget)
}
