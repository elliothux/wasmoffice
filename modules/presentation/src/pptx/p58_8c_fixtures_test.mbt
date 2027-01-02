///|
/// Shared synthetic PPTX archive builders for P58.8C codec/lifecycle tests.

///|
const T8C_P_NS : String = "http://schemas.openxmlformats.org/presentationml/2006/main"

///|
const T8C_A_NS : String = "http://schemas.openxmlformats.org/drawingml/2006/main"

///|
const T8C_R_NS : String = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"

///|
const T8C_C_NS : String = "http://schemas.openxmlformats.org/drawingml/2006/chart"

///|
fn t8c_hdr() -> String {
  "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
}

///|
fn t8c_build_multimaster_pptx() -> Bytes raise @base.CoreError {
  let img_bytes = Bytes::from_array([
    0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x01,
  ])
  let xlsx_bytes = Bytes::from_array([0x50, 0x4b, 0x03, 0x04, 0x11, 0x22])
  let ct = t8c_hdr() +
    "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">" +
    "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>" +
    "<Default Extension=\"xml\" ContentType=\"application/xml\"/>" +
    "<Default Extension=\"png\" ContentType=\"image/png\"/>" +
    "<Default Extension=\"xlsx\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet\"/>" +
    "<Override PartName=\"/ppt/presentation.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml\"/>" +
    "<Override PartName=\"/ppt/theme/theme1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.theme+xml\"/>" +
    "<Override PartName=\"/ppt/theme/theme2.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.theme+xml\"/>" +
    "<Override PartName=\"/ppt/slideMasters/slideMaster1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slideMaster+xml\"/>" +
    "<Override PartName=\"/ppt/slideMasters/slideMaster2.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slideMaster+xml\"/>" +
    "<Override PartName=\"/ppt/slideLayouts/slideLayout1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slideLayout+xml\"/>" +
    "<Override PartName=\"/ppt/slideLayouts/slideLayout2.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slideLayout+xml\"/>" +
    "<Override PartName=\"/ppt/slides/slide1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slide+xml\"/>" +
    "<Override PartName=\"/ppt/slides/slide2.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slide+xml\"/>" +
    "<Override PartName=\"/ppt/notesSlides/notesSlide1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.notesSlide+xml\"/>" +
    "<Override PartName=\"/ppt/charts/chart1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.drawingml.chart+xml\"/>" +
    "<Override PartName=\"/ppt/charts/style1.xml\" ContentType=\"application/vnd.ms-office.chartstyle+xml\"/>" +
    "<Override PartName=\"/ppt/charts/colors1.xml\" ContentType=\"application/vnd.ms-office.chartcolorstyle+xml\"/>" +
    "</Types>"
  let root_rels = t8c_hdr() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"ppt/presentation.xml\"/>" +
    "</Relationships>"
  let pres = t8c_hdr() +
    "<p:presentation xmlns:p=\"\{T8C_P_NS}\" xmlns:a=\"\{T8C_A_NS}\" xmlns:r=\"\{T8C_R_NS}\">" +
    "<p:sldMasterIdLst><p:sldMasterId id=\"2147483648\" r:id=\"rIdM1\"/><p:sldMasterId id=\"2147483649\" r:id=\"rIdM2\"/></p:sldMasterIdLst>" +
    "<p:sldIdLst><p:sldId id=\"256\" r:id=\"rIdS1\"/><p:sldId id=\"257\" r:id=\"rIdS2\"/></p:sldIdLst>" +
    "<p:sldSz cx=\"12192000\" cy=\"6858000\"/></p:presentation>"
  let pres_rels = t8c_hdr() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rIdM1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideMaster\" Target=\"slideMasters/slideMaster1.xml\"/>" +
    "<Relationship Id=\"rIdM2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideMaster\" Target=\"slideMasters/slideMaster2.xml\"/>" +
    "<Relationship Id=\"rIdT1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/theme\" Target=\"theme/theme1.xml\"/>" +
    "<Relationship Id=\"rIdT2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/theme\" Target=\"theme/theme2.xml\"/>" +
    "<Relationship Id=\"rIdS1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide\" Target=\"slides/slide1.xml\"/>" +
    "<Relationship Id=\"rIdS2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide\" Target=\"slides/slide2.xml\"/>" +
    "</Relationships>"
  let theme1 = t8c_hdr() +
    "<a:theme xmlns:a=\"\{T8C_A_NS}\" name=\"Theme1\"><a:themeElements>" +
    "<a:clrScheme name=\"T1\"><a:accent1><a:srgbClr val=\"112233\"/></a:accent1></a:clrScheme>" +
    "<a:fontScheme name=\"T1\"><a:majorFont><a:latin typeface=\"Calibri\"/></a:majorFont><a:minorFont><a:latin typeface=\"Calibri\"/></a:minorFont></a:fontScheme>" +
    "</a:themeElements></a:theme>"
  let theme2 = t8c_hdr() +
    "<a:theme xmlns:a=\"\{T8C_A_NS}\" name=\"Theme2\"><a:themeElements>" +
    "<a:clrScheme name=\"T2\"><a:accent1><a:srgbClr val=\"CC3300\"/></a:accent1></a:clrScheme>" +
    "<a:fontScheme name=\"T2\"><a:majorFont><a:latin typeface=\"Arial\"/></a:majorFont><a:minorFont><a:latin typeface=\"Arial\"/></a:minorFont></a:fontScheme>" +
    "</a:themeElements></a:theme>"
  let master1 = t8c_hdr() +
    "<p:sldMaster xmlns:p=\"\{T8C_P_NS}\" xmlns:a=\"\{T8C_A_NS}\" xmlns:r=\"\{T8C_R_NS}\"><p:cSld><p:spTree/></p:cSld></p:sldMaster>"
  let master1_rels = t8c_hdr() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rIdL1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout\" Target=\"../slideLayouts/slideLayout1.xml\"/>" +
    "<Relationship Id=\"rIdT1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/theme\" Target=\"../theme/theme1.xml\"/>" +
    "</Relationships>"
  let master2_rels = t8c_hdr() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rIdL2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout\" Target=\"../slideLayouts/slideLayout2.xml\"/>" +
    "<Relationship Id=\"rIdT2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/theme\" Target=\"../theme/theme2.xml\"/>" +
    "</Relationships>"
  let layout_xml = t8c_hdr() +
    "<p:sldLayout xmlns:p=\"\{T8C_P_NS}\" xmlns:a=\"\{T8C_A_NS}\" xmlns:r=\"\{T8C_R_NS}\"><p:cSld><p:spTree/></p:cSld></p:sldLayout>"
  let layout1_rels = t8c_hdr() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rIdM\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideMaster\" Target=\"../slideMasters/slideMaster1.xml\"/>" +
    "</Relationships>"
  let layout2_rels = t8c_hdr() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rIdM\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideMaster\" Target=\"../slideMasters/slideMaster2.xml\"/>" +
    "</Relationships>"
  let slide1 = t8c_hdr() +
    "<p:sld xmlns:p=\"\{T8C_P_NS}\" xmlns:a=\"\{T8C_A_NS}\" xmlns:r=\"\{T8C_R_NS}\"><p:cSld><p:spTree>" +
    "<p:nvGrpSpPr><p:cNvPr id=\"1\" name=\"\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/>" +
    "<p:sp><p:nvSpPr><p:cNvPr id=\"2\" name=\"Title\"/><p:cNvSpPr txBox=\"1\"/><p:nvPr/></p:nvSpPr>" +
    "<p:spPr><a:xfrm rot=\"5400000\"><a:off x=\"100000\" y=\"200000\"/><a:ext cx=\"3000000\" cy=\"600000\"/></a:xfrm></p:spPr>" +
    "<p:txBody><a:bodyPr/><a:lstStyle/><a:p><a:r><a:t>Master1 Slide</a:t></a:r></a:p></p:txBody></p:sp>" +
    "<p:pic><p:nvPicPr><p:cNvPr id=\"3\" name=\"Logo\"/><p:cNvPicPr/><p:nvPr/></p:nvPicPr>" +
    "<p:blipFill><a:blip r:embed=\"rIdImg\"/><a:stretch><a:fillRect/></a:stretch></p:blipFill>" +
    "<p:spPr><a:xfrm><a:off x=\"500000\" y=\"900000\"/><a:ext cx=\"1200000\" cy=\"800000\"/></a:xfrm></p:spPr></p:pic>" +
    "<p:graphicFrame><p:nvGraphicFramePr><p:cNvPr id=\"4\" name=\"Chart\"/><p:cNvGraphicFramePr/><p:nvPr/></p:nvGraphicFramePr>" +
    "<p:xfrm><a:off x=\"2000000\" y=\"900000\"/><a:ext cx=\"3000000\" cy=\"2000000\"/></p:xfrm>" +
    "<a:graphic><a:graphicData uri=\"\{T8C_C_NS}\"><c:chart xmlns:c=\"\{T8C_C_NS}\" r:id=\"rIdCh\"/></a:graphicData></a:graphic></p:graphicFrame>" +
    "<p:graphicFrame><p:nvGraphicFramePr><p:cNvPr id=\"5\" name=\"Table\"/><p:cNvGraphicFramePr/><p:nvPr/></p:nvGraphicFramePr>" +
    "<p:xfrm><a:off x=\"100000\" y=\"3200000\"/><a:ext cx=\"4000000\" cy=\"1500000\"/></p:xfrm>" +
    "<a:graphic><a:graphicData uri=\"http://schemas.openxmlformats.org/drawingml/2006/table\">" +
    "<a:tbl><a:tblPr bandRow=\"1\"/><a:tblGrid><a:gridCol w=\"2000000\"/><a:gridCol w=\"2000000\"/></a:tblGrid>" +
    "<a:tr h=\"750000\">" +
    "<a:tc><a:txBody><a:bodyPr/><a:lstStyle/><a:p><a:r><a:t>H1</a:t></a:r></a:p></a:txBody><a:tcPr><a:solidFill><a:srgbClr val=\"DDEEFF\"/></a:solidFill></a:tcPr></a:tc>" +
    "<a:tc><a:txBody><a:bodyPr/><a:lstStyle/><a:p><a:r><a:t>H2</a:t></a:r></a:p></a:txBody><a:tcPr><a:lnL w=\"12700\"/></a:tcPr></a:tc>" +
    "</a:tr>" +
    "<a:tr h=\"750000\">" +
    "<a:tc><a:txBody><a:bodyPr/><a:lstStyle/><a:p><a:r><a:t>R1C1</a:t></a:r></a:p></a:txBody><a:tcPr/></a:tc>" +
    "<a:tc><a:txBody><a:bodyPr/><a:lstStyle/><a:p><a:r><a:t>R1C2</a:t></a:r></a:p></a:txBody><a:tcPr/></a:tc>" +
    "</a:tr></a:tbl></a:graphicData></a:graphic></p:graphicFrame>" +
    "<p:grpSp><p:nvGrpSpPr><p:cNvPr id=\"10\" name=\"Grp\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr>" +
    "<p:grpSpPr><a:xfrm><a:off x=\"100000\" y=\"5000000\"/><a:ext cx=\"2000000\" cy=\"1000000\"/><a:chOff x=\"0\" y=\"0\"/><a:chExt cx=\"1000000\" cy=\"500000\"/></a:xfrm></p:grpSpPr>" +
    "<p:sp><p:nvSpPr><p:cNvPr id=\"11\" name=\"Grouped\"/><p:cNvSpPr txBox=\"1\"/><p:nvPr/></p:nvSpPr>" +
    "<p:spPr><a:xfrm><a:off x=\"100000\" y=\"50000\"/><a:ext cx=\"200000\" cy=\"100000\"/></a:xfrm></p:spPr>" +
    "<p:txBody><a:bodyPr/><a:lstStyle/><a:p><a:r><a:t>Child</a:t></a:r></a:p></p:txBody></p:sp></p:grpSp>" +
    "</p:spTree></p:cSld></p:sld>"
  let slide1_rels = t8c_hdr() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rIdL\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout\" Target=\"../slideLayouts/slideLayout1.xml\"/>" +
    "<Relationship Id=\"rIdImg\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/image\" Target=\"../media/image1.png\"/>" +
    "<Relationship Id=\"rIdCh\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/chart\" Target=\"../charts/chart1.xml\"/>" +
    "<Relationship Id=\"rIdN\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/notesSlide\" Target=\"../notesSlides/notesSlide1.xml\"/>" +
    "</Relationships>"
  let notes1 = t8c_hdr() +
    "<p:notes xmlns:p=\"\{T8C_P_NS}\" xmlns:a=\"\{T8C_A_NS}\" xmlns:r=\"\{T8C_R_NS}\"><p:cSld><p:spTree/></p:cSld></p:notes>"
  let notes1_rels = t8c_hdr() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rIdSl\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide\" Target=\"../slides/slide1.xml\"/>" +
    "</Relationships>"
  let slide2 = t8c_hdr() +
    "<p:sld xmlns:p=\"\{T8C_P_NS}\" xmlns:a=\"\{T8C_A_NS}\" xmlns:r=\"\{T8C_R_NS}\"><p:cSld><p:spTree>" +
    "<p:nvGrpSpPr><p:cNvPr id=\"1\" name=\"\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/>" +
    "<p:sp><p:nvSpPr><p:cNvPr id=\"2\" name=\"Title\"/><p:cNvSpPr txBox=\"1\"/><p:nvPr/></p:nvSpPr>" +
    "<p:spPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"1000000\" cy=\"500000\"/></a:xfrm></p:spPr>" +
    "<p:txBody><a:bodyPr/><a:lstStyle/><a:p><a:r><a:t>Master2 Slide</a:t></a:r></a:p></p:txBody></p:sp>" +
    "</p:spTree></p:cSld></p:sld>"
  let slide2_rels = t8c_hdr() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rIdL\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout\" Target=\"../slideLayouts/slideLayout2.xml\"/>" +
    "</Relationships>"
  let chart1 = t8c_hdr() +
    "<c:chartSpace xmlns:c=\"\{T8C_C_NS}\" xmlns:a=\"\{T8C_A_NS}\" xmlns:r=\"\{T8C_R_NS}\">" +
    "<c:chart><c:plotArea><c:barChart><c:ser><c:tx><c:v>S1</c:v></c:tx>" +
    "<c:cat><c:strRef><c:strCache><c:pt idx=\"0\"><c:v>A</c:v></c:pt></c:strCache></c:strRef></c:cat>" +
    "<c:val><c:numRef><c:f>Sheet1!$A$1:$A$1</c:f><c:numCache><c:pt idx=\"0\"><c:v>10</c:v></c:pt></c:numCache></c:numRef></c:val>" +
    "</c:ser></c:barChart></c:plotArea></c:chart><c:externalData r:id=\"rIdX\"/></c:chartSpace>"
  let chart1_rels = t8c_hdr() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rIdSt\" Type=\"http://schemas.microsoft.com/office/2011/relationships/chartStyle\" Target=\"style1.xml\"/>" +
    "<Relationship Id=\"rIdCo\" Type=\"http://schemas.microsoft.com/office/2011/relationships/chartColorStyle\" Target=\"colors1.xml\"/>" +
    "<Relationship Id=\"rIdX\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/package\" Target=\"../embeddings/book1.xlsx\"/>" +
    "</Relationships>"
  @archive.create_zip([
    ("[Content_Types].xml", @utf8.encode(ct)),
    ("_rels/.rels", @utf8.encode(root_rels)),
    ("ppt/presentation.xml", @utf8.encode(pres)),
    ("ppt/_rels/presentation.xml.rels", @utf8.encode(pres_rels)),
    ("ppt/theme/theme1.xml", @utf8.encode(theme1)),
    ("ppt/theme/theme2.xml", @utf8.encode(theme2)),
    ("ppt/slideMasters/slideMaster1.xml", @utf8.encode(master1)),
    ("ppt/slideMasters/slideMaster2.xml", @utf8.encode(master1)),
    ("ppt/slideMasters/_rels/slideMaster1.xml.rels", @utf8.encode(master1_rels)),
    ("ppt/slideMasters/_rels/slideMaster2.xml.rels", @utf8.encode(master2_rels)),
    ("ppt/slideLayouts/slideLayout1.xml", @utf8.encode(layout_xml)),
    ("ppt/slideLayouts/slideLayout2.xml", @utf8.encode(layout_xml)),
    ("ppt/slideLayouts/_rels/slideLayout1.xml.rels", @utf8.encode(layout1_rels)),
    ("ppt/slideLayouts/_rels/slideLayout2.xml.rels", @utf8.encode(layout2_rels)),
    ("ppt/slides/slide1.xml", @utf8.encode(slide1)),
    ("ppt/slides/_rels/slide1.xml.rels", @utf8.encode(slide1_rels)),
    ("ppt/slides/slide2.xml", @utf8.encode(slide2)),
    ("ppt/slides/_rels/slide2.xml.rels", @utf8.encode(slide2_rels)),
    ("ppt/notesSlides/notesSlide1.xml", @utf8.encode(notes1)),
    ("ppt/notesSlides/_rels/notesSlide1.xml.rels", @utf8.encode(notes1_rels)),
    ("ppt/charts/chart1.xml", @utf8.encode(chart1)),
    ("ppt/charts/_rels/chart1.xml.rels", @utf8.encode(chart1_rels)),
    (
      "ppt/charts/style1.xml",
      @utf8.encode(
        t8c_hdr() +
        "<cs:chartStyle xmlns:cs=\"http://schemas.microsoft.com/office/drawing/2012/chartStyle\"/>",
      ),
    ),
    (
      "ppt/charts/colors1.xml",
      @utf8.encode(
        t8c_hdr() +
        "<cs:colorStyle xmlns:cs=\"http://schemas.microsoft.com/office/drawing/2012/chartStyle\"/>",
      ),
    ),
    ("ppt/embeddings/book1.xlsx", xlsx_bytes),
    ("ppt/media/image1.png", img_bytes),
  ])
}

///|
fn t8c_build_unloaded_exclusive_media_pptx() -> Bytes raise @base.CoreError {
  let shared_png = Bytes::from_array([0x89, 0x50, 0x4e, 0x47, 0x01, 0x01])
  let exclusive_png = Bytes::from_array([0x89, 0x50, 0x4e, 0x47, 0x02, 0x02])
  let ct = t8c_hdr() +
    "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">" +
    "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>" +
    "<Default Extension=\"xml\" ContentType=\"application/xml\"/>" +
    "<Default Extension=\"png\" ContentType=\"image/png\"/>" +
    "<Override PartName=\"/ppt/presentation.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml\"/>" +
    "<Override PartName=\"/ppt/slideLayouts/slideLayout1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slideLayout+xml\"/>" +
    "<Override PartName=\"/ppt/slides/slide1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slide+xml\"/>" +
    "<Override PartName=\"/ppt/slides/slide2.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slide+xml\"/>" +
    "</Types>"
  let root_rels = t8c_hdr() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"ppt/presentation.xml\"/>" +
    "</Relationships>"
  let pres = t8c_hdr() +
    "<p:presentation xmlns:p=\"\{T8C_P_NS}\" xmlns:a=\"\{T8C_A_NS}\" xmlns:r=\"\{T8C_R_NS}\">" +
    "<p:sldIdLst><p:sldId id=\"256\" r:id=\"rIdS1\"/><p:sldId id=\"257\" r:id=\"rIdS2\"/></p:sldIdLst>" +
    "<p:sldSz cx=\"12192000\" cy=\"6858000\"/></p:presentation>"
  let pres_rels = t8c_hdr() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rIdS1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide\" Target=\"slides/slide1.xml\"/>" +
    "<Relationship Id=\"rIdS2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide\" Target=\"slides/slide2.xml\"/>" +
    "</Relationships>"
  let layout_xml = t8c_hdr() +
    "<p:sldLayout xmlns:p=\"\{T8C_P_NS}\" xmlns:a=\"\{T8C_A_NS}\" xmlns:r=\"\{T8C_R_NS}\"><p:cSld><p:spTree/></p:cSld></p:sldLayout>"
  let slide1 = t8c_hdr() +
    "<p:sld xmlns:p=\"\{T8C_P_NS}\" xmlns:a=\"\{T8C_A_NS}\" xmlns:r=\"\{T8C_R_NS}\"><p:cSld><p:spTree>" +
    "<p:nvGrpSpPr><p:cNvPr id=\"1\" name=\"\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/>" +
    "<p:pic><p:nvPicPr><p:cNvPr id=\"2\" name=\"Shared\"/><p:cNvPicPr/><p:nvPr/></p:nvPicPr>" +
    "<p:blipFill><a:blip r:embed=\"rIdShared\"/></p:blipFill>" +
    "<p:spPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"1000\" cy=\"1000\"/></a:xfrm></p:spPr></p:pic>" +
    "</p:spTree></p:cSld></p:sld>"
  let slide1_rels = t8c_hdr() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rIdL\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout\" Target=\"../slideLayouts/slideLayout1.xml\"/>" +
    "<Relationship Id=\"rIdShared\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/image\" Target=\"../media/shared.png\"/>" +
    "</Relationships>"
  let slide2 = t8c_hdr() +
    "<p:sld xmlns:p=\"\{T8C_P_NS}\" xmlns:a=\"\{T8C_A_NS}\" xmlns:r=\"\{T8C_R_NS}\"><p:cSld><p:spTree>" +
    "<p:nvGrpSpPr><p:cNvPr id=\"1\" name=\"\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/>" +
    "<p:pic><p:nvPicPr><p:cNvPr id=\"2\" name=\"Shared\"/><p:cNvPicPr/><p:nvPr/></p:nvPicPr>" +
    "<p:blipFill><a:blip r:embed=\"rIdShared\"/></p:blipFill>" +
    "<p:spPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"1000\" cy=\"1000\"/></a:xfrm></p:spPr></p:pic>" +
    "<p:pic><p:nvPicPr><p:cNvPr id=\"3\" name=\"Exclusive\"/><p:cNvPicPr/><p:nvPr/></p:nvPicPr>" +
    "<p:blipFill><a:blip r:embed=\"rIdExcl\"/></p:blipFill>" +
    "<p:spPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"1000\" cy=\"1000\"/></a:xfrm></p:spPr></p:pic>" +
    "</p:spTree></p:cSld></p:sld>"
  let slide2_rels = t8c_hdr() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rIdL\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout\" Target=\"../slideLayouts/slideLayout1.xml\"/>" +
    "<Relationship Id=\"rIdShared\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/image\" Target=\"../media/shared.png\"/>" +
    "<Relationship Id=\"rIdExcl\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/image\" Target=\"../media/image2.png\"/>" +
    "</Relationships>"
  @archive.create_zip([
    ("[Content_Types].xml", @utf8.encode(ct)),
    ("_rels/.rels", @utf8.encode(root_rels)),
    ("ppt/presentation.xml", @utf8.encode(pres)),
    ("ppt/_rels/presentation.xml.rels", @utf8.encode(pres_rels)),
    ("ppt/slideLayouts/slideLayout1.xml", @utf8.encode(layout_xml)),
    ("ppt/slides/slide1.xml", @utf8.encode(slide1)),
    ("ppt/slides/_rels/slide1.xml.rels", @utf8.encode(slide1_rels)),
    ("ppt/slides/slide2.xml", @utf8.encode(slide2)),
    ("ppt/slides/_rels/slide2.xml.rels", @utf8.encode(slide2_rels)),
    ("ppt/media/shared.png", shared_png),
    ("ppt/media/image2.png", exclusive_png),
  ])
}

///|
fn t8c_build_slide_link_pptx(
  slide1_body : String,
  slide1_extra_rels : Array[(String, String, String, Bool)],
  extra_parts~ : Array[(String, Bytes)] = [],
) -> Bytes raise @base.CoreError {
  let slide2_xml = wrap_slide_xml(make_sp_xml(2U, "Target", "Slide B Target"))
  let slide1_xml = wrap_slide_xml(slide1_body)
  build_test_pptx_bytes(
    [(slide1_xml, slide1_extra_rels), (slide2_xml, [])],
    extra_parts~,
  )
}

///|
fn t8c_build_custshow_pptx(
  extra_pres_tail : String,
  extra_pres_rels~ : String = "",
) -> Bytes raise @base.CoreError {
  let ct = t8c_hdr() +
    "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">" +
    "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>" +
    "<Default Extension=\"xml\" ContentType=\"application/xml\"/>" +
    "<Override PartName=\"/ppt/presentation.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml\"/>" +
    "<Override PartName=\"/ppt/slideLayouts/slideLayout1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slideLayout+xml\"/>" +
    "<Override PartName=\"/ppt/slides/slide1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slide+xml\"/>" +
    "<Override PartName=\"/ppt/slides/slide2.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slide+xml\"/>" +
    "<Override PartName=\"/ppt/slides/slide3.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slide+xml\"/>" +
    "</Types>"
  let root_rels = t8c_hdr() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"ppt/presentation.xml\"/>" +
    "</Relationships>"
  let pres = t8c_hdr() +
    "<p:presentation xmlns:p=\"\{T8C_P_NS}\" xmlns:a=\"\{T8C_A_NS}\" xmlns:r=\"\{T8C_R_NS}\">" +
    "<p:sldIdLst><p:sldId id=\"256\" r:id=\"rId7\"/><p:sldId id=\"257\" r:id=\"rId8\"/><p:sldId id=\"258\" r:id=\"rId9\"/></p:sldIdLst>" +
    "<p:sldSz cx=\"12192000\" cy=\"6858000\"/>" +
    extra_pres_tail +
    "</p:presentation>"
  let pres_rels = t8c_hdr() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rId7\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide\" Target=\"slides/slide1.xml\"/>" +
    "<Relationship Id=\"rId8\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide\" Target=\"slides/slide2.xml\"/>" +
    "<Relationship Id=\"rId9\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide\" Target=\"slides/slide3.xml\"/>" +
    extra_pres_rels +
    "</Relationships>"
  let layout = t8c_hdr() +
    "<p:sldLayout xmlns:p=\"\{T8C_P_NS}\" xmlns:a=\"\{T8C_A_NS}\"><p:cSld><p:spTree/></p:cSld></p:sldLayout>"
  let srels = t8c_hdr() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rIdL\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout\" Target=\"../slideLayouts/slideLayout1.xml\"/>" +
    "</Relationships>"
  @archive.create_zip([
    ("[Content_Types].xml", @utf8.encode(ct)),
    ("_rels/.rels", @utf8.encode(root_rels)),
    ("ppt/presentation.xml", @utf8.encode(pres)),
    ("ppt/_rels/presentation.xml.rels", @utf8.encode(pres_rels)),
    ("ppt/slideLayouts/slideLayout1.xml", @utf8.encode(layout)),
    (
      "ppt/slides/slide1.xml",
      @utf8.encode(wrap_slide_xml(make_sp_xml(2U, "T1", "S1"))),
    ),
    ("ppt/slides/_rels/slide1.xml.rels", @utf8.encode(srels)),
    (
      "ppt/slides/slide2.xml",
      @utf8.encode(wrap_slide_xml(make_sp_xml(2U, "T2", "S2"))),
    ),
    ("ppt/slides/_rels/slide2.xml.rels", @utf8.encode(srels)),
    (
      "ppt/slides/slide3.xml",
      @utf8.encode(wrap_slide_xml(make_sp_xml(2U, "T3", "S3"))),
    ),
    ("ppt/slides/_rels/slide3.xml.rels", @utf8.encode(srels)),
  ])
}

///|
fn t8c_build_dup_sldid_pptx() -> Bytes raise @base.CoreError {
  let ct = t8c_hdr() +
    "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">" +
    "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>" +
    "<Default Extension=\"xml\" ContentType=\"application/xml\"/>" +
    "<Override PartName=\"/ppt/presentation.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml\"/>" +
    "<Override PartName=\"/ppt/slides/slide1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slide+xml\"/>" +
    "</Types>"
  let root_rels = t8c_hdr() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"ppt/presentation.xml\"/>" +
    "</Relationships>"
  let pres = t8c_hdr() +
    "<p:presentation xmlns:p=\"\{T8C_P_NS}\" xmlns:a=\"\{T8C_A_NS}\" xmlns:r=\"\{T8C_R_NS}\">" +
    "<p:sldIdLst><p:sldId id=\"256\" r:id=\"rId7\"/><p:sldId id=\"257\" r:id=\"rId70\"/></p:sldIdLst>" +
    "<p:sldSz cx=\"12192000\" cy=\"6858000\"/>" +
    "</p:presentation>"
  let pres_rels = t8c_hdr() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rId7\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide\" Target=\"slides/slide1.xml\"/>" +
    "<Relationship Id=\"rId70\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide\" Target=\"./slides/Slide1.XML\"/>" +
    "</Relationships>"
  let srels = t8c_hdr() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"/>"
  @archive.create_zip([
    ("[Content_Types].xml", @utf8.encode(ct)),
    ("_rels/.rels", @utf8.encode(root_rels)),
    ("ppt/presentation.xml", @utf8.encode(pres)),
    ("ppt/_rels/presentation.xml.rels", @utf8.encode(pres_rels)),
    (
      "ppt/slides/slide1.xml",
      @utf8.encode(wrap_slide_xml(make_sp_xml(2U, "T1", "S1"))),
    ),
    ("ppt/slides/_rels/slide1.xml.rels", @utf8.encode(srels)),
  ])
}

///|
fn t8c_build_many_slides_with_ext_pptx(
  count : Int32,
) -> Bytes raise @base.CoreError {
  let ct = StringBuilder()
  ct.write_string(
    t8c_hdr() +
    "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">" +
    "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>" +
    "<Default Extension=\"xml\" ContentType=\"application/xml\"/>" +
    "<Override PartName=\"/ppt/presentation.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml\"/>",
  )
  let sld_lst = StringBuilder()
  let cust_lst = StringBuilder()
  let pres_rels = StringBuilder()
  pres_rels.write_string(
    t8c_hdr() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">",
  )
  let entries : Array[(String, Bytes)] = []
  let empty_srels = @utf8.encode(
    t8c_hdr() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"/>",
  )
  for i in 1..<=count {
    let rid = "rId\{i + 6}"
    let sid = 255 + i
    ct.write_string(
      "<Override PartName=\"/ppt/slides/slide\{i}.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slide+xml\"/>",
    )
    sld_lst.write_string("<p:sldId id=\"\{sid}\" r:id=\"\{rid}\"/>")
    cust_lst.write_string("<p:sld r:id=\"\{rid}\"/>")
    pres_rels.write_string(
      "<Relationship Id=\"\{rid}\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide\" Target=\"slides/slide\{i}.xml\"/>",
    )
    entries.push(
      (
        "ppt/slides/slide\{i}.xml",
        @utf8.encode(wrap_slide_xml(make_sp_xml(2U, "T\{i}", "Slide \{i}"))),
      ),
    )
    entries.push(("ppt/slides/_rels/slide\{i}.xml.rels", empty_srels))
  }
  ct.write_string("</Types>")
  pres_rels.write_string(
    "<Relationship Id=\"rIdAlias1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide\" Target=\"slides/slide1.xml\"/>" +
    "</Relationships>",
  )
  let root_rels = t8c_hdr() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"ppt/presentation.xml\"/>" +
    "</Relationships>"
  let pres = t8c_hdr() +
    "<p:presentation xmlns:p=\"\{T8C_P_NS}\" xmlns:a=\"\{T8C_A_NS}\" xmlns:r=\"\{T8C_R_NS}\">" +
    "<p:sldIdLst>\{sld_lst.to_string()}</p:sldIdLst>" +
    "<p:sldSz cx=\"12192000\" cy=\"6858000\"/>" +
    "<p:custShowLst><p:custShow name=\"All\" id=\"1\"><p:sldLst>\{cust_lst.to_string()}</p:sldLst></p:custShow></p:custShowLst>" +
    "<p:extLst><p:ext uri=\"{CAFEBABE}\"><custom:pin xmlns:custom=\"http://example.com/custom\" r:id=\"rIdAlias1\"/></p:ext></p:extLst>" +
    "</p:presentation>"
  let all : Array[(String, Bytes)] = [
    ("[Content_Types].xml", @utf8.encode(ct.to_string())),
    ("_rels/.rels", @utf8.encode(root_rels)),
    ("ppt/presentation.xml", @utf8.encode(pres)),
    ("ppt/_rels/presentation.xml.rels", @utf8.encode(pres_rels.to_string())),
  ]
  for e in entries {
    all.push(e)
  }
  @archive.create_zip(all)
}

///|
fn t8c_delete_slide_checked(
  c : @pptx.PptxContainer,
  ed : @edit.PresentationSession,
  slide_id : @base.NodeId,
) -> @model.PresentationState raise @base.CoreError {
  c.delete_slide(ed, slide_id)
}

///|
fn t8c_load_and_hydrate(
  c : @pptx.PptxContainer,
  ed : @edit.PresentationSession,
  slide_index : Int32,
) -> @model.SlideData raise @base.CoreError {
  let slot = ed.state().slide_at(slide_index).unwrap()
  let (data, layout_part) = c.load_slide(ed.state(), slide_index)
  let master_part = match layout_part {
    Some(lp) => c.master_part_for_layout(lp)
    None => slot.master_part
  }
  ed.hydrate_slide(slot.slide_id, data, layout_part~, master_part~)
  data
}

///|
fn t8c_build_two_slide_text_pptx() -> Bytes raise @base.CoreError {
  build_test_pptx_bytes([
    (wrap_slide_xml(make_sp_xml(2U, "S1", "Slide One")), []),
    (wrap_slide_xml(make_sp_xml(2U, "S2", "Slide Two")), []),
  ])
}

///|
fn t8c_verify_delete_undo_hydrate_combo(
  del_index : Int32,
  pre_mode : String,
) -> Unit raise @base.CoreError {
  let raw = t8c_build_two_slide_text_pptx()
  let (c, ed) = @pptx.PptxContainer::open_bytes(raw)
  guard c.open_metrics().decoded_slide_parts == 0 else {
    raise @base.InvalidTarget(reason="expected lazy open with 0 decoded slides")
  }
  let s0_id = ed.state().slide_at(0).unwrap().slide_id
  let s1_id = ed.state().slide_at(1).unwrap().slide_id
  let other_index : Int32 = 1 - del_index
  let target_id = if del_index == 0 { s0_id } else { s1_id }
  let expected_target = if del_index == 0 { "Slide One" } else { "Slide Two" }
  let expected_other = if del_index == 0 { "Slide Two" } else { "Slide One" }
  if pre_mode == "other" {
    ignore(t8c_load_and_hydrate(c, ed, other_index))
  } else if pre_mode == "target" {
    ignore(t8c_load_and_hydrate(c, ed, del_index))
  }
  ignore(t8c_delete_slide_checked(c, ed, target_id))
  guard ed.state().slide_count() == 1 else {
    raise @base.InvalidTarget(reason="expected 1 slide after delete")
  }
  guard ed.undo() is Some(_) else {
    raise @base.InvalidTarget(reason="expected undo to succeed")
  }
  guard ed.state().slide_count() == 2 && ed.can_redo() else {
    raise @base.InvalidTarget(reason="expected 2 slides + can_redo after undo")
  }
  // Read target (previously absent in redo_stack[0]) and other slide, then retry read.
  let d_target = t8c_load_and_hydrate(c, ed, del_index)
  let d_other = t8c_load_and_hydrate(c, ed, other_index)
  guard d_target.shape_by_id(2U).unwrap().paragraphs ==
    ReadOnlyArray::from_array([expected_target]) else {
    raise @base.InvalidTarget(reason="target text mismatch after undo")
  }
  guard d_other.shape_by_id(2U).unwrap().paragraphs ==
    ReadOnlyArray::from_array([expected_other]) else {
    raise @base.InvalidTarget(reason="other text mismatch after undo")
  }
  let d_retry = t8c_load_and_hydrate(c, ed, del_index)
  guard d_retry.shape_by_id(2U).unwrap().paragraphs ==
    ReadOnlyArray::from_array([expected_target]) else {
    raise @base.InvalidTarget(reason="retry target text mismatch")
  }
  // Save & reopen restored 2-slide deck.
  let (saved_undo, _) = c.save(ed.state())
  let (c_re1, ed_re1) = @pptx.PptxContainer::open_bytes(saved_undo)
  guard ed_re1.state().slide_count() == 2 else {
    raise @base.InvalidTarget(reason="reopened undo deck slide_count != 2")
  }
  let (re1_target, _) = c_re1.load_slide(ed_re1.state(), del_index)
  guard re1_target.shape_by_id(2U).unwrap().paragraphs ==
    ReadOnlyArray::from_array([expected_target]) else {
    raise @base.InvalidTarget(reason="reopened undo target text mismatch")
  }
  // Redo -> Undo -> Read -> set_shape_text -> Save -> Reopen.
  guard ed.redo() is Some(_) else {
    raise @base.InvalidTarget(reason="expected redo to succeed")
  }
  guard ed.state().slide_count() == 1 &&
    ed.state().slide_by_id(target_id) is None else {
    raise @base.InvalidTarget(reason="expected target deleted after redo")
  }
  guard ed.undo() is Some(_) else {
    raise @base.InvalidTarget(reason="expected second undo to succeed")
  }
  let d_after_redo_undo = t8c_load_and_hydrate(c, ed, del_index)
  guard d_after_redo_undo.shape_by_id(2U).unwrap().paragraphs ==
    ReadOnlyArray::from_array([expected_target]) else {
    raise @base.InvalidTarget(reason="text mismatch after redo->undo")
  }
  let edited_label = "Edited_\{del_index}_\{pre_mode}"
  let st_edited = ed.set_shape_text(
    target_id,
    2U,
    ReadOnlyArray::from_array([edited_label]),
  )
  let (saved_edit, _) = c.save(st_edited)
  let (c_re2, ed_re2) = @pptx.PptxContainer::open_bytes(saved_edit)
  guard ed_re2.state().slide_count() == 2 else {
    raise @base.InvalidTarget(reason="reopened edited deck slide_count != 2")
  }
  let (re2_target, _) = c_re2.load_slide(ed_re2.state(), del_index)
  let (re2_other, _) = c_re2.load_slide(ed_re2.state(), other_index)
  guard re2_target.shape_by_id(2U).unwrap().paragraphs ==
    ReadOnlyArray::from_array([edited_label]) else {
    raise @base.InvalidTarget(reason="reopened edited target text mismatch")
  }
  guard re2_other.shape_by_id(2U).unwrap().paragraphs ==
    ReadOnlyArray::from_array([expected_other]) else {
    raise @base.InvalidTarget(reason="reopened edited other text mismatch")
  }
}

///|
fn t8c_verify_cold_link_delete_hydrate_undo() -> Unit raise {
  let slide1_body = "<p:sp>" +
    "<p:nvSpPr><p:cNvPr id=\"2\" name=\"JumpBtn\"><a:hlinkClick r:id=\"rId2\" action=\"ppaction://hlinksldjump\"/></p:cNvPr><p:cNvSpPr txBox=\"1\"/><p:nvPr/></p:nvSpPr>" +
    "<p:spPr><a:xfrm><a:off x=\"100\" y=\"200\"/><a:ext cx=\"3000\" cy=\"1000\"/></a:xfrm></p:spPr>" +
    "<p:txBody><a:bodyPr/><a:lstStyle/><a:p><a:r><a:t>Cold Jump</a:t></a:r></a:p></p:txBody></p:sp>"
  let raw = t8c_build_slide_link_pptx(slide1_body, [
    (
      "rId2", "http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide",
      "slide2.xml", false,
    ),
    (
      "rIdWeb", "http://schemas.openxmlformats.org/officeDocument/2006/relationships/hyperlink",
      "https://example.com", true,
    ),
  ])
  let (c, ed) = @pptx.PptxContainer::open_bytes(raw)
  guard c.open_metrics().decoded_slide_parts == 0 else {
    raise @base.InvalidTarget(reason="expected cold open with 0 decoded slides")
  }
  let s1_id = ed.state().slide_at(0).unwrap().slide_id
  let s2_id = ed.state().slide_at(1).unwrap().slide_id
  // Delete slide2 WITHOUT loading slide1 first: authoritative `PptxContainer::delete_slide`
  // hydrates affected source slide1 from pre-delete bytes before stripping `rId2`.
  ignore(t8c_delete_slide_checked(c, ed, s2_id))
  let s1_base = ed.baseline_state().slide_by_id(s1_id).unwrap().loaded.unwrap()
  guard s1_base.rels.iter().any(r => r.id == "rId2") &&
    s1_base.rels.iter().any(r => r.id == "rIdWeb") else {
    raise @base.InvalidTarget(
      reason="expected baseline slide1 to preserve original rId2 + rIdWeb",
    )
  }
  let s1_head = ed.state().slide_by_id(s1_id).unwrap().loaded.unwrap()
  guard !s1_head.rels.iter().any(r => r.id == "rId2") &&
    s1_head.rels.iter().any(r => r.id == "rIdWeb") else {
    raise @base.InvalidTarget(
      reason="expected stripped slide1 rels in post-delete head",
    )
  }
  // Load & hydrate slide1 in post-delete head: must see stripped rels and never poison undo_stack[0] or baseline!
  let s1_stripped = t8c_load_and_hydrate(c, ed, 0)
  guard !s1_stripped.rels.iter().any(r => r.id == "rId2") &&
    s1_stripped.rels.iter().any(r => r.id == "rIdWeb") else {
    raise @base.InvalidTarget(
      reason="expected stripped slide1 rels in post-delete head",
    )
  }
  // Undo: slide1 in restored head must retain original unstripped rId2 + rIdWeb (unpoisoned)!
  guard ed.undo() is Some(_) else {
    raise @base.InvalidTarget(reason="expected undo to succeed")
  }
  let s1_undo_loaded = ed.state().slide_by_id(s1_id).unwrap().loaded.unwrap()
  guard s1_undo_loaded.rels.iter().any(r => r.id == "rId2") &&
    s1_undo_loaded.rels.iter().any(r => r.id == "rIdWeb") else {
    raise @base.InvalidTarget(
      reason="undo_stack[0] was poisoned or lost original slide1 rels!",
    )
  }
  let s1_restored = t8c_load_and_hydrate(c, ed, 0)
  guard s1_restored.rels.iter().any(r => r.id == "rId2") &&
    s1_restored.rels.iter().any(r => r.id == "rIdWeb") else {
    raise @base.InvalidTarget(
      reason="expected original rId2 + rIdWeb restored after undo",
    )
  }
  // Save immediately after undo -> verify slide2 + original rId2 hyperlink restored.
  let (saved_undo, _) = c.save(ed.state())
  let opc_u = @opc.OpcPackage::open_bytes(saved_undo)
  guard opc_u.has_part("ppt/slides/slide2.xml") &&
    @utf8.decode(opc_u.read_part("ppt/slides/slide1.xml")).contains(
      "r:id=\"rId2\"",
    ) &&
    @utf8.decode(opc_u.read_part("ppt/slides/_rels/slide1.xml.rels")).contains(
      "Id=\"rId2\"",
    ) else {
    raise @base.InvalidTarget(reason="undo save lost slide2 or rId2 hyperlink")
  }
  // Edit slide1 text after undo & save: verifies slide1.rels is unpoisoned (zero dangling rels on surgical save).
  let st_edited = ed.set_shape_text(
    s1_id,
    2U,
    ReadOnlyArray::from_array(["Cold Jump Edited"]),
  )
  let (saved_edit, _) = c.save(st_edited)
  let opc_e = @opc.OpcPackage::open_bytes(saved_edit)
  let edit_s1_xml = @utf8.decode(opc_e.read_part("ppt/slides/slide1.xml"))
  let edit_s1_rels = @utf8.decode(
    opc_e.read_part("ppt/slides/_rels/slide1.xml.rels"),
  )
  guard opc_e.has_part("ppt/slides/slide2.xml") &&
    edit_s1_xml.contains("Cold Jump Edited") &&
    edit_s1_xml.contains("r:id=\"rId2\"") &&
    edit_s1_rels.contains("Id=\"rId2\"") &&
    edit_s1_rels.contains("Id=\"rIdWeb\"") else {
    raise @base.InvalidTarget(
      reason="post-undo edit save corrupted hyperlink or edited text",
    )
  }
  let (c_re, ed_re) = @pptx.PptxContainer::open_bytes(saved_edit)
  guard ed_re.state().slide_count() == 2 else {
    raise @base.InvalidTarget(reason="reopened deck slide_count != 2")
  }
  let (re_s1, _) = c_re.load_slide(ed_re.state(), 0)
  guard re_s1.shape_by_id(2U).unwrap().paragraphs ==
    ReadOnlyArray::from_array(["Cold Jump Edited"]) &&
    re_s1.rels.iter().any(r => r.id == "rId2") else {
    raise @base.InvalidTarget(reason="reopened slide1 text or rId2 mismatch")
  }
}

///|
fn t8c_verify_hydrate_rejects_deleted_or_missing() -> Unit raise @base.CoreError {
  let (c, ed) = @pptx.PptxContainer::open_bytes(t8c_build_two_slide_text_pptx())
  let s1_id = ed.state().slide_at(1).unwrap().slide_id
  let (s0_data, _) = c.load_slide(ed.state(), 0)
  ignore(t8c_delete_slide_checked(c, ed, s1_id))
  for bad_id in [s1_id, @base.NodeId::new(9999UL)] {
    let err = try {
      ed.hydrate_slide(bad_id, s0_data)
      None
    } catch {
      e => Some(e)
    }
    guard err is Some(@base.InvalidTarget(..)) else {
      raise @base.InvalidTarget(
        reason="expected InvalidTarget for hydrate_slide(\{bad_id.value()})",
      )
    }
  }
}
