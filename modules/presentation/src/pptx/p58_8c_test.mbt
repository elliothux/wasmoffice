///|
/// P58.8C codec/lifecycle tests for `wasmoffice/presentation/pptx`:
/// - Multi-master add/duplicate/reorder/delete with surgical `presentation.xml` & `.rels`
/// - Chart/workbook deep-clone isolation, `notesSlide` non-sharing, shared-media refcounting
/// - Shape bounds (`<p:sp>`, `<p:pic>`, `<p:graphicFrame>`, transformed `<p:grpSp>`)
/// - Picture crop/opacity (`<a:srcRect>`, `<a:alphaModFix>`) on self-closing `<a:blip/>`
/// - Table (`<a:tbl>`) parsing, cell text surgical edit, and formatting preservation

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
test "P58.8C codec: multi-master add/duplicate/move/delete isolates charts, preserves shared media & chart styles" {
  let raw = t8c_build_multimaster_pptx()
  let (c, ed) = @pptx.PptxContainer::open_bytes(raw)
  assert_eq(
    c.available_layouts(),
    ReadOnlyArray::from_array([
      "ppt/slideLayouts/slideLayout1.xml", "ppt/slideLayouts/slideLayout2.xml",
    ]),
  )
  let s1 = ed.state().slide_at(0).unwrap()
  let (s1_data, s1_layout) = c.load_slide(ed.state(), 0)
  let s1_master = c.master_part_for_layout(s1_layout.unwrap())
  assert_eq(s1_master, Some("ppt/slideMasters/slideMaster1.xml"))
  ed.hydrate_slide(
    s1.slide_id,
    s1_data,
    layout_part=s1_layout,
    master_part=s1_master,
  )
  // Add slide with Master 2 layout at index 1.
  let prep_add = c.prepare_add_slide(
    ed.state(),
    layout_part=Some("ppt/slideLayouts/slideLayout2.xml"),
    insert_at=Some(1),
  )
  let st_added = ed.add_slide(
    prep_add.insert_at,
    prep_add.new_slot,
    prep_add.part_overrides,
    prep_add.content_types,
  )
  assert_eq(
    prep_add.new_slot.master_part,
    Some("ppt/slideMasters/slideMaster2.xml"),
  )
  inspect(prep_add.new_slot.slide_id.value() >= 256UL, content="true")
  // Duplicate slide 1 (with pic + chart + notes + table).
  let prep_dup = c.prepare_duplicate_slide(st_added, s1.slide_id)
  let dup_id = prep_dup.new_slot.slide_id
  let st_duped = ed.duplicate_slide(
    s1.slide_id,
    prep_dup.insert_at,
    prep_dup.new_slot,
    prep_dup.part_overrides,
    prep_dup.content_types,
  )
  inspect(st_duped.slide_count(), content="4")
  let dup_data = st_duped.slide_by_id(dup_id).unwrap().loaded.unwrap()
  let dup_chart = dup_data.shape_by_id(4U).unwrap()
  let (dup_chart_part, dup_xlsx_part) = match dup_chart.kind {
    @model.Chart(chart_part~, embedded_xlsx_part~, ..) =>
      (chart_part, embedded_xlsx_part.unwrap())
    _ => fail("expected cloned chart")
  }
  inspect(dup_chart_part != "ppt/charts/chart1.xml", content="true")
  inspect(dup_xlsx_part != "ppt/embeddings/book1.xlsx", content="true")
  // Duplicate must NOT share notesSlide1.xml.
  let dup_has_notes = dup_data.rels
    .iter()
    .any(r => r.target_part.contains("notesSlide"))
  inspect(dup_has_notes, content="false")
  // Reorder duplicate to end.
  let st_moved = ed.move_slide(dup_id, 3)
  assert_eq(st_moved.slide_ids()[3], dup_id)
  // Delete original slide 1: chart1, book1, notesSlide1 deleted; shared image1, style1, colors1, dup chart/wb preserved!
  let prep_del = c.prepare_delete_slide(st_moved, s1.slide_id)
  let st_del = ed.delete_slide(
    s1.slide_id,
    prep_del.deleted_parts,
    prep_del.media_external_refs,
  )
  let (saved, _) = c.save(st_del)
  let opc = @opc.OpcPackage::open_bytes(saved)
  inspect(opc.has_part("ppt/slides/slide1.xml"), content="false")
  inspect(opc.has_part("ppt/notesSlides/notesSlide1.xml"), content="false")
  inspect(opc.has_part("ppt/charts/chart1.xml"), content="false")
  inspect(opc.has_part("ppt/embeddings/book1.xlsx"), content="false")
  inspect(opc.has_part("ppt/media/image1.png"), content="true")
  inspect(opc.has_part("ppt/charts/style1.xml"), content="true")
  inspect(opc.has_part("ppt/charts/colors1.xml"), content="true")
  inspect(opc.has_part(dup_chart_part), content="true")
  inspect(opc.has_part(dup_xlsx_part), content="true")
  // Reopen & verify order, identities, layout/master.
  let (c2, ed2) = @pptx.PptxContainer::open_bytes(saved)
  inspect(ed2.state().slide_count(), content="3")
  assert_eq(ed2.state().slide_ids()[2], dup_id)
  let (_, dup_layout2) = c2.load_slide(ed2.state(), 2)
  assert_eq(dup_layout2, Some("ppt/slideLayouts/slideLayout1.xml"))
}

///|
test "P58.8C codec: bounds (sp/pic/table/grpSp), picture crop/opacity, and table cell surgical round-trip" {
  let raw = t8c_build_multimaster_pptx()
  let (c, ed) = @pptx.PptxContainer::open_bytes(raw)
  let s1_id = ed.state().slide_at(0).unwrap().slide_id
  let (s1_data, s1_layout) = c.load_slide(ed.state(), 0)
  ed.hydrate_slide(s1_id, s1_data, layout_part=s1_layout)
  // Verify parsed table model.
  let tbl = s1_data.shape_by_id(5U).unwrap().table.unwrap()
  inspect(tbl.row_count(), content="2")
  inspect(tbl.col_count(), content="2")
  assert_eq(
    tbl.cell(0, 0).unwrap().paragraphs,
    ReadOnlyArray::from_array(["H1"]),
  )
  assert_eq(
    tbl.cell(0, 0).unwrap().fill,
    Some(@model.Rgb(r=b'\xdd', g=b'\xee', b=b'\xff', a=b'\xff')),
  )
  // Edit bounds on sp (with rot preserved), grouped child, pic crop+opacity, and table cell text.
  ignore(ed.edit_shape_bounds(s1_id, 2U, 300000L, 400000L, 3500000L, 700000L))
  ignore(ed.edit_shape_bounds(s1_id, 11U, 500000L, 5200000L, 600000L, 300000L))
  ignore(
    ed.edit_picture_style(
      s1_id,
      3U,
      crop_l=Some(10000),
      crop_t=Some(5000),
      crop_r=Some(15000),
      opacity_pct=Some(60000),
    ),
  )
  let st = ed.edit_table_cell_text(
    s1_id,
    5U,
    1,
    0,
    ReadOnlyArray::from_array(["Updated R1C1"]),
  )
  let (saved, _) = c.save(st)
  // Inspect raw XML preserves rot on shape 2 and border/fill on untouched table cells.
  let opc = @opc.OpcPackage::open_bytes(saved)
  let slide_xml = @utf8.decode(opc.read_part("ppt/slides/slide1.xml"))
  inspect(slide_xml.contains("rot=\"5400000\""), content="true")
  inspect(slide_xml.contains("DDEEFF"), content="true")
  inspect(slide_xml.contains("<a:lnL w=\"12700\"/>"), content="true")
  inspect(slide_xml.contains("srcRect"), content="true")
  inspect(slide_xml.contains("alphaModFix amt=\"60000\""), content="true")
  // Reopen and verify all semantic values round-trip accurately.
  let (c2, ed2) = @pptx.PptxContainer::open_bytes(saved)
  let (r_data, _) = c2.load_slide(ed2.state(), 0)
  assert_eq(
    r_data.shape_by_id(2U).unwrap().bounds_emu,
    @model.ShapeBoundsEmu::new(x=300000L, y=400000L, cx=3500000L, cy=700000L),
  )
  assert_eq(
    r_data.shape_by_id(11U).unwrap().bounds_emu,
    @model.ShapeBoundsEmu::new(x=500000L, y=5200000L, cx=600000L, cy=300000L),
  )
  assert_eq(
    r_data.shape_by_id(3U).unwrap().picture_style,
    Some({
      crop_l: 10000,
      crop_t: 5000,
      crop_r: 15000,
      crop_b: 0,
      opacity_pct: 60000,
    }),
  )
  let r_tbl = r_data.shape_by_id(5U).unwrap().table.unwrap()
  assert_eq(
    r_tbl.cell(0, 0).unwrap().paragraphs,
    ReadOnlyArray::from_array(["H1"]),
  )
  assert_eq(
    r_tbl.cell(0, 1).unwrap().paragraphs,
    ReadOnlyArray::from_array(["H2"]),
  )
  assert_eq(
    r_tbl.cell(1, 0).unwrap().paragraphs,
    ReadOnlyArray::from_array(["Updated R1C1"]),
  )
  assert_eq(
    r_tbl.cell(1, 1).unwrap().paragraphs,
    ReadOnlyArray::from_array(["R1C2"]),
  )
  // Verify PictureStyle validation rejects out-of-range values and inverted crops.
  let bad_crop = try {
    ignore(@model.PictureStyle::new(crop_l=60000, crop_r=50000))
    None
  } catch {
    e => Some(e)
  }
  inspect(bad_crop is Some(@base.InvalidTarget(..)), content="true")
  let bad_alpha = try {
    ignore(@model.PictureStyle::new(opacity_pct=100001))
    None
  } catch {
    e => Some(e)
  }
  inspect(bad_alpha is Some(@base.InvalidTarget(..)), content="true")
  // Partial update & reset picture style back to defaults cleanly.
  ignore(ed.edit_picture_style(s1_id, 3U, opacity_pct=Some(100000)))
  let st_reset = ed.edit_picture_style(
    s1_id,
    3U,
    crop_l=Some(0),
    crop_t=Some(0),
    crop_r=Some(0),
    crop_b=Some(0),
  )
  let (saved_reset, _) = c.save(st_reset)
  let reset_xml = @utf8.decode(
    @opc.OpcPackage::open_bytes(saved_reset).read_part("ppt/slides/slide1.xml"),
  )
  inspect(reset_xml.contains("alphaModFix"), content="false")
  inspect(reset_xml.contains("srcRect"), content="false")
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
test "P58.8C codec: deleting unloaded slide removes exclusive media and preserves shared media" {
  let raw = t8c_build_unloaded_exclusive_media_pptx()
  let (c, ed) = @pptx.PptxContainer::open_bytes(raw)
  inspect(c.open_metrics().decoded_slide_parts, content="0")
  let slide2 = ed.state().slide_at(1).unwrap()
  inspect(slide2.loaded is None, content="true")
  let prep = c.prepare_delete_slide(ed.state(), slide2.slide_id)
  let st = ed.delete_slide(
    slide2.slide_id,
    prep.deleted_parts,
    prep.media_external_refs,
  )
  let (saved, _) = c.save(st)
  let opc = @opc.OpcPackage::open_bytes(saved)
  inspect(opc.has_part("ppt/slides/slide2.xml"), content="false")
  inspect(opc.has_part("ppt/media/image2.png"), content="false")
  inspect(opc.has_part("ppt/media/shared.png"), content="true")
}

///|
test "P58.8C codec: slide IDs and part paths stay monotonic across undo" {
  let raw = t8c_build_multimaster_pptx()
  let (c, ed) = @pptx.PptxContainer::open_bytes(raw)
  let a = c.prepare_add_slide(ed.state())
  ignore(
    ed.add_slide(a.insert_at, a.new_slot, a.part_overrides, a.content_types),
  )
  inspect(ed.undo() is Some(_), content="true")
  let b = c.prepare_add_slide(ed.state())
  inspect(a.new_slot.slide_id != b.new_slot.slide_id, content="true")
  inspect(a.new_slot.part_path != b.new_slot.part_path, content="true")
  inspect(a.new_slot.rel_id != b.new_slot.rel_id, content="true")
}
