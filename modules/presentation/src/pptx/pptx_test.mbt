///|
/// Black-box PPTX codec tests covering lazy open, cross-slide same-name shapes,
/// 300-slide (>256) surgical edit/save/reopen, SmartArt preservation, shared media
/// reference protection, theme edits, and lightweight chart cache + external link detection.

///|
const T_P_NS : String = "http://schemas.openxmlformats.org/presentationml/2006/main"

///|
const T_A_NS : String = "http://schemas.openxmlformats.org/drawingml/2006/main"

///|
const T_R_NS : String = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"

///|
const T_C_NS : String = "http://schemas.openxmlformats.org/drawingml/2006/chart"

///|
const T_DGM_NS : String = "http://schemas.openxmlformats.org/drawingml/2006/diagram"

///|
fn xml_header() -> String {
  "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
}

///|
fn make_sp_xml(
  shape_id : UInt32,
  name : String,
  text : String,
  x~ : Int64 = 457200L,
  y~ : Int64 = 274320L,
  cx~ : Int64 = 8229600L,
  cy~ : Int64 = 1143000L,
  extra_attr~ : String = "",
) -> String {
  "<p:sp\{extra_attr}>" +
  "<p:nvSpPr><p:cNvPr id=\"\{shape_id}\" name=\"\{name}\"/><p:cNvSpPr txBox=\"1\"/><p:nvPr/></p:nvSpPr>" +
  "<p:spPr><a:xfrm><a:off x=\"\{x}\" y=\"\{y}\"/><a:ext cx=\"\{cx}\" cy=\"\{cy}\"/></a:xfrm>" +
  "<a:solidFill><a:schemeClr val=\"accent1\"/></a:solidFill></p:spPr>" +
  "<p:txBody><a:bodyPr/><a:lstStyle/>" +
  "<a:p><a:pPr algn=\"ctr\"/><a:r><a:rPr lang=\"en-US\" b=\"1\"/><a:t>\{text}</a:t></a:r><a:endParaRPr lang=\"en-US\"/></a:p>" +
  "</p:txBody></p:sp>"
}

///|
fn make_pic_xml(shape_id : UInt32, name : String, embed_rid : String) -> String {
  "<p:pic>" +
  "<p:nvPicPr><p:cNvPr id=\"\{shape_id}\" name=\"\{name}\"/><p:cNvPicPr/><p:nvPr/></p:nvPicPr>" +
  "<p:blipFill><a:blip r:embed=\"\{embed_rid}\"/></p:blipFill>" +
  "<p:spPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"914400\" cy=\"914400\"/></a:xfrm></p:spPr>" +
  "</p:pic>"
}

///|
fn make_smartart_xml(
  shape_id : UInt32,
  name : String,
  dm_rid : String,
) -> String {
  "<p:graphicFrame>" +
  "<p:nvGraphicFramePr><p:cNvPr id=\"\{shape_id}\" name=\"\{name}\"/><p:cNvGraphicFramePr/><p:nvPr/></p:nvGraphicFramePr>" +
  "<p:xfrm><a:off x=\"914400\" y=\"1828800\"/><a:ext cx=\"3657600\" cy=\"2743200\"/></p:xfrm>" +
  "<a:graphic><a:graphicData uri=\"\{T_DGM_NS}\">" +
  "<dgm:relIds xmlns:dgm=\"\{T_DGM_NS}\" r:dm=\"\{dm_rid}\"/>" +
  "</a:graphicData></a:graphic></p:graphicFrame>"
}

///|
fn make_chart_frame_xml(
  shape_id : UInt32,
  name : String,
  chart_rid : String,
) -> String {
  "<p:graphicFrame>" +
  "<p:nvGraphicFramePr><p:cNvPr id=\"\{shape_id}\" name=\"\{name}\"/><p:cNvGraphicFramePr/><p:nvPr/></p:nvGraphicFramePr>" +
  "<p:xfrm><a:off x=\"914400\" y=\"1828800\"/><a:ext cx=\"4572000\" cy=\"2743200\"/></p:xfrm>" +
  "<a:graphic><a:graphicData uri=\"\{T_C_NS}\">" +
  "<c:chart xmlns:c=\"\{T_C_NS}\" r:id=\"\{chart_rid}\"/>" +
  "</a:graphicData></a:graphic></p:graphicFrame>"
}

///|
fn wrap_slide_xml(inner : String, extra_ns~ : String = "") -> String {
  xml_header() +
  "<p:sld xmlns:p=\"\{T_P_NS}\" xmlns:a=\"\{T_A_NS}\" xmlns:r=\"\{T_R_NS}\"\{extra_ns}>" +
  "<p:cSld><p:spTree>" +
  "<p:nvGrpSpPr><p:cNvPr id=\"1\" name=\"\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr>" +
  "<p:grpSpPr/>" +
  inner +
  "</p:spTree></p:cSld></p:sld>"
}

///|
/// TEST-ONLY PPTX archive builder supporting arbitrary slide counts, themes,
/// layouts, masters, shared media, SmartArt diagrams, and embedded/external charts.
fn build_test_pptx_bytes(
  slides : Array[(String, Array[(String, String, String, Bool)])],
  extra_parts~ : Array[(String, Bytes)] = [],
  extra_ct~ : String = "",
  accent1_hex~ : String = "4F81BD",
) -> Bytes raise @base.CoreError {
  let ct_buf = StringBuilder()
  ct_buf.write_string(xml_header())
  ct_buf.write_string(
    "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">",
  )
  ct_buf.write_string(
    "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>",
  )
  ct_buf.write_string(
    "<Default Extension=\"xml\" ContentType=\"application/xml\"/>",
  )
  ct_buf.write_string("<Default Extension=\"png\" ContentType=\"image/png\"/>")
  ct_buf.write_string(
    "<Default Extension=\"xlsx\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet\"/>",
  )
  ct_buf.write_string(
    "<Override PartName=\"/ppt/presentation.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml\"/>",
  )
  ct_buf.write_string(
    "<Override PartName=\"/ppt/theme/theme1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.theme+xml\"/>",
  )
  ct_buf.write_string(
    "<Override PartName=\"/ppt/slideMasters/slideMaster1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slideMaster+xml\"/>",
  )
  ct_buf.write_string(
    "<Override PartName=\"/ppt/slideLayouts/slideLayout1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slideLayout+xml\"/>",
  )
  let pres_ids = StringBuilder()
  let pres_rels = StringBuilder()
  pres_rels.write_string(xml_header())
  pres_rels.write_string(
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">",
  )
  pres_rels.write_string(
    "<Relationship Id=\"rIdMaster1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideMaster\" Target=\"slideMasters/slideMaster1.xml\"/>",
  )
  pres_rels.write_string(
    "<Relationship Id=\"rIdTheme1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/theme\" Target=\"theme/theme1.xml\"/>",
  )
  let entries : Array[(String, Bytes)] = []
  for i in 0..<slides.length() {
    let n = i + 1
    let sld_id = 256 + i
    let rid = "rIdSlide\{n}"
    let (xml, rel_list) = slides[i]
    ct_buf.write_string(
      "<Override PartName=\"/ppt/slides/slide\{n}.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slide+xml\"/>",
    )
    pres_ids.write_string("<p:sldId id=\"\{sld_id}\" r:id=\"\{rid}\"/>")
    pres_rels.write_string(
      "<Relationship Id=\"\{rid}\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide\" Target=\"slides/slide\{n}.xml\"/>",
    )
    entries.push(("ppt/slides/slide\{n}.xml", @utf8.encode(xml)))
    let srels = StringBuilder()
    srels.write_string(xml_header())
    srels.write_string(
      "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">",
    )
    srels.write_string(
      "<Relationship Id=\"rIdLayout1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout\" Target=\"../slideLayouts/slideLayout1.xml\"/>",
    )
    for rel in rel_list {
      let mode = if rel.3 { " TargetMode=\"External\"" } else { "" }
      srels.write_string(
        "<Relationship Id=\"\{rel.0}\" Type=\"\{rel.1}\" Target=\"\{rel.2}\"\{mode}/>",
      )
    }
    srels.write_string("</Relationships>")
    entries.push(
      ("ppt/slides/_rels/slide\{n}.xml.rels", @utf8.encode(srels.to_string())),
    )
  }
  ct_buf.write_string(extra_ct)
  ct_buf.write_string("</Types>")
  pres_rels.write_string("</Relationships>")
  let pres_xml = xml_header() +
    "<p:presentation xmlns:p=\"\{T_P_NS}\" xmlns:a=\"\{T_A_NS}\" xmlns:r=\"\{T_R_NS}\">" +
    "<p:sldMasterIdLst><p:sldMasterId id=\"2147483648\" r:id=\"rIdMaster1\"/></p:sldMasterIdLst>" +
    "<p:sldIdLst>\{pres_ids.to_string()}</p:sldIdLst>" +
    "<p:sldSz cx=\"12192000\" cy=\"6858000\" type=\"screen16x9\"/>" +
    "</p:presentation>"
  let root_rels = xml_header() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"ppt/presentation.xml\"/>" +
    "</Relationships>"
  let theme_xml = xml_header() +
    "<a:theme xmlns:a=\"\{T_A_NS}\" name=\"Office Theme\">" +
    "<a:themeElements>" +
    "<a:clrScheme name=\"Office\">" +
    "<a:dk1><a:srgbClr val=\"000000\"/></a:dk1>" +
    "<a:lt1><a:srgbClr val=\"FFFFFF\"/></a:lt1>" +
    "<a:accent1><a:srgbClr val=\"\{accent1_hex}\"/></a:accent1>" +
    "</a:clrScheme>" +
    "<a:fontScheme name=\"Office\">" +
    "<a:majorFont><a:latin typeface=\"Calibri Light\"/></a:majorFont>" +
    "<a:minorFont><a:latin typeface=\"Calibri\"/></a:minorFont>" +
    "</a:fontScheme>" +
    "</a:themeElements></a:theme>"
  let master_xml = xml_header() +
    "<p:sldMaster xmlns:p=\"\{T_P_NS}\" xmlns:a=\"\{T_A_NS}\" xmlns:r=\"\{T_R_NS}\"><p:cSld><p:spTree/></p:cSld></p:sldMaster>"
  let layout_xml = xml_header() +
    "<p:sldLayout xmlns:p=\"\{T_P_NS}\" xmlns:a=\"\{T_A_NS}\" xmlns:r=\"\{T_R_NS}\"><p:cSld><p:spTree/></p:cSld></p:sldLayout>"
  let all_entries : Array[(String, Bytes)] = [
    ("[Content_Types].xml", @utf8.encode(ct_buf.to_string())),
    ("_rels/.rels", @utf8.encode(root_rels)),
    ("ppt/presentation.xml", @utf8.encode(pres_xml)),
    ("ppt/_rels/presentation.xml.rels", @utf8.encode(pres_rels.to_string())),
    ("ppt/theme/theme1.xml", @utf8.encode(theme_xml)),
    ("ppt/slideMasters/slideMaster1.xml", @utf8.encode(master_xml)),
    ("ppt/slideLayouts/slideLayout1.xml", @utf8.encode(layout_xml)),
  ]
  for e in entries {
    all_entries.push(e)
  }
  for ep in extra_parts {
    all_entries.push(ep)
  }
  @archive.create_zip(all_entries)
}

///|
test "PPTX lazy open, cross-slide same-name edit, SmartArt preservation, and theme update" {
  let img_bytes = Bytes::from_array([
    0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a,
  ])
  let dgm_data = @utf8.encode(
    xml_header() +
    "<dgm:dataModel xmlns:dgm=\"\{T_DGM_NS}\"><dgm:ptLst/></dgm:dataModel>",
  )
  let dgm_draw = @utf8.encode(
    xml_header() +
    "<dsp:drawing xmlns:dsp=\"http://schemas.microsoft.com/office/drawing/2008/diagram\"><dsp:spTree/></dsp:drawing>",
  )
  let s1_xml = wrap_slide_xml(
    make_sp_xml(
      2U,
      "Title 1",
      "Slide One Title",
      extra_attr=" ext:keep=\"yes\"",
    ) +
    make_smartart_xml(3U, "Org Chart", "rIdDm1") +
    make_pic_xml(4U, "Logo", "rIdImg1"),
    extra_ns=" xmlns:ext=\"http://example.com/pptx-ext\"",
  )
  let s2_xml = wrap_slide_xml(
    make_sp_xml(2U, "Title 1", "Slide Two Title") +
    make_pic_xml(4U, "Logo", "rIdImg1"),
  )
  let bytes = build_test_pptx_bytes(
    [
      (
        s1_xml,
        [
          (
            "rIdDm1", "http://schemas.openxmlformats.org/officeDocument/2006/relationships/diagramData",
            "../diagrams/data1.xml", false,
          ),
          (
            "rIdDrw1", "http://schemas.microsoft.com/office/2007/relationships/diagramDrawing",
            "../diagrams/drawing1.xml", false,
          ),
          (
            "rIdImg1", "http://schemas.openxmlformats.org/officeDocument/2006/relationships/image",
            "../media/image1.png", false,
          ),
        ],
      ),
      (
        s2_xml,
        [
          (
            "rIdImg1", "http://schemas.openxmlformats.org/officeDocument/2006/relationships/image",
            "../media/image1.png", false,
          ),
        ],
      ),
    ],
    extra_parts=[
      ("ppt/diagrams/data1.xml", dgm_data),
      ("ppt/diagrams/drawing1.xml", dgm_draw),
      ("ppt/media/image1.png", img_bytes),
    ],
  )
  let (container, session) = @pptx.PptxContainer::open_bytes(bytes)
  // Open must NOT decode any slide XML or media binary!
  inspect(container.open_metrics().decoded_slide_parts, content="0")
  inspect(container.open_metrics().decoded_media_parts, content="0")
  let s1_id = session.state().slide_at(0).unwrap().slide_id
  let s2_id = session.state().slide_at(1).unwrap().slide_id
  let (s2_data, s2_layout) = container.load_slide(session.state(), 1)
  session.hydrate_slide(s2_id, s2_data, layout_part=s2_layout)
  inspect(container.open_metrics().decoded_slide_parts, content="1")
  inspect(container.open_metrics().decoded_media_parts, content="0")
  // Edit Slide 2 "Title 1" only + update theme accent1.
  ignore(
    session.set_shape_text(
      s2_id,
      2U,
      ReadOnlyArray::from_array(["Slide Two Edited & Verified"]),
    ),
  )
  ignore(session.set_theme_color("accent1", b'\x12', b'\x34', b'\x56'))
  let (saved, metrics) = container.save(session.state())
  inspect(metrics.rewritten_parts, content="2") // slide2.xml + theme1.xml
  inspect(metrics.deleted_parts, content="0")
  // Independently verify untouched parts are byte-for-byte identical.
  let orig_opc = @opc.OpcPackage::open_bytes(bytes)
  let saved_opc = @opc.OpcPackage::open_bytes(saved)
  inspect(
    saved_opc.read_part("ppt/slides/slide1.xml") ==
    orig_opc.read_part("ppt/slides/slide1.xml"),
    content="true",
  )
  inspect(
    saved_opc.read_part("ppt/slideMasters/slideMaster1.xml") ==
    orig_opc.read_part("ppt/slideMasters/slideMaster1.xml"),
    content="true",
  )
  inspect(
    saved_opc.read_part("ppt/slideLayouts/slideLayout1.xml") ==
    orig_opc.read_part("ppt/slideLayouts/slideLayout1.xml"),
    content="true",
  )
  inspect(
    saved_opc.read_part("ppt/diagrams/data1.xml") == dgm_data,
    content="true",
  )
  inspect(
    saved_opc.read_part("ppt/diagrams/drawing1.xml") == dgm_draw,
    content="true",
  )
  inspect(
    saved_opc.read_part("ppt/media/image1.png") == img_bytes,
    content="true",
  )
  // Reopen saved bytes and confirm updated text + theme + SmartArt + Slide 1 intact.
  let (c2, sess2) = @pptx.PptxContainer::open_bytes(saved)
  assert_eq(
    sess2.state().theme().color("accent1"),
    Some((b'\x12', b'\x34', b'\x56')),
  )
  let (r1, _) = c2.load_slide(sess2.state(), 0)
  let (r2, _) = c2.load_slide(sess2.state(), 1)
  assert_eq(
    r1.shape_by_id(2U).unwrap().paragraphs,
    ReadOnlyArray::from_array(["Slide One Title"]),
  )
  inspect(r1.shape_by_id(3U).unwrap().is_smart_art(), content="true")
  assert_eq(
    r2.shape_by_id(2U).unwrap().paragraphs,
    ReadOnlyArray::from_array(["Slide Two Edited & Verified"]),
  )
  inspect(s1_id != s2_id, content="true")
}

///|
test "PPTX 300-slide deck (>256) edits slide 300 with 1 slide decoded and 1 part rewritten" {
  let slides : Array[(String, Array[(String, String, String, Bool)])] = []
  let img_bytes = Bytes::from_array([
    0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a,
  ])
  for i in 0..<300 {
    let n = i + 1
    slides.push(
      (
        wrap_slide_xml(
          make_sp_xml(2U, "Title 1", "Slide \{n}") +
          make_pic_xml(3U, "Bg", "rIdImg1"),
        ),
        [
          (
            "rIdImg1", "http://schemas.openxmlformats.org/officeDocument/2006/relationships/image",
            "../media/image1.png", false,
          ),
        ],
      ),
    )
  }
  let bytes = build_test_pptx_bytes(slides, extra_parts=[
    ("ppt/media/image1.png", img_bytes),
  ])
  let (container, session) = @pptx.PptxContainer::open_bytes(bytes)
  inspect(session.state().slide_count(), content="300")
  inspect(container.open_metrics().decoded_slide_parts, content="0")
  inspect(container.open_metrics().decoded_media_parts, content="0")
  let last_slot = session.state().slide_at(299).unwrap()
  let (last_data, last_layout) = container.load_slide(session.state(), 299)
  session.hydrate_slide(last_slot.slide_id, last_data, layout_part=last_layout)
  ignore(
    session.set_shape_text(
      last_slot.slide_id,
      2U,
      ReadOnlyArray::from_array(["Slide 300 Updated"]),
    ),
  )
  inspect(container.open_metrics().decoded_slide_parts, content="1")
  inspect(container.open_metrics().decoded_media_parts, content="0")
  let (saved, metrics) = container.save(session.state())
  inspect(metrics.rewritten_parts, content="1")
  inspect(metrics.passthrough_parts >= 300, content="true")
  let (c2, s2) = @pptx.PptxContainer::open_bytes(saved)
  inspect(s2.state().slide_count(), content="300")
  let (re_last, _) = c2.load_slide(s2.state(), 299)
  let (re_first, _) = c2.load_slide(s2.state(), 0)
  assert_eq(
    re_last.shape_by_id(2U).unwrap().paragraphs,
    ReadOnlyArray::from_array(["Slide 300 Updated"]),
  )
  assert_eq(
    re_first.shape_by_id(2U).unwrap().paragraphs,
    ReadOnlyArray::from_array(["Slide 1"]),
  )
}

///|
test "PPTX chart cache parses without workbook and flags external links" {
  let chart_xml = xml_header() +
    "<c:chartSpace xmlns:c=\"\{T_C_NS}\" xmlns:a=\"\{T_A_NS}\" xmlns:r=\"\{T_R_NS}\">" +
    "<c:chart><c:title><c:tx><c:rich><a:p><a:r><a:t>Revenue</a:t></a:r></a:p></c:rich></c:tx></c:title>" +
    "<c:plotArea><c:barChart><c:ser>" +
    "<c:tx><c:v>2027</c:v></c:tx>" +
    "<c:spPr><a:solidFill><a:srgbClr val=\"FF6600\"/></a:solidFill></c:spPr>" +
    "<c:cat><c:strRef><c:strCache><c:pt idx=\"0\"><c:v>Q1</c:v></c:pt><c:pt idx=\"1\"><c:v>Q2</c:v></c:pt></c:strCache></c:strRef></c:cat>" +
    "<c:val><c:numRef><c:f>Sheet1!$B$2:$B$3</c:f><c:numCache><c:pt idx=\"0\"><c:v>12.5</c:v></c:pt><c:pt idx=\"1\"><c:v>30</c:v></c:pt></c:numCache></c:numRef></c:val>" +
    "</c:ser></c:barChart></c:plotArea></c:chart>" +
    "<c:externalData r:id=\"rIdExt1\"/></c:chartSpace>"
  let chart_rels = xml_header() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rIdExt1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/package\" Target=\"https://evil.example/book.xlsx\" TargetMode=\"External\"/>" +
    "</Relationships>"
  let slide_xml = wrap_slide_xml(make_chart_frame_xml(6U, "Chart 1", "rIdCh1"))
  let bytes = build_test_pptx_bytes(
    [
      (
        slide_xml,
        [
          (
            "rIdCh1", "http://schemas.openxmlformats.org/officeDocument/2006/relationships/chart",
            "../charts/chart1.xml", false,
          ),
        ],
      ),
    ],
    extra_parts=[
      ("ppt/charts/chart1.xml", @utf8.encode(chart_xml)),
      ("ppt/charts/_rels/chart1.xml.rels", @utf8.encode(chart_rels)),
    ],
  )
  let (container, session) = @pptx.PptxContainer::open_bytes(bytes)
  let (data, _) = container.load_slide(session.state(), 0)
  let chart_shape = data.shape_by_id(6U).unwrap()
  match chart_shape.kind {
    @model.Chart(external_link~, embedded_xlsx_part~, cache=Some(c), ..) => {
      inspect(external_link, content="true")
      inspect(embedded_xlsx_part is None, content="true")
      inspect(c.title, content="Revenue")
      inspect(c.chart_type, content="bar")
      assert_eq(
        c.categories,
        ReadOnlyArray::from_array([Some("Q1"), Some("Q2")]),
      )
      inspect(c.series[0].name, content="2027")
      inspect(c.series[0].formula_ref, content="Sheet1!$B$2:$B$3")
      assert_eq(
        c.series[0].values,
        ReadOnlyArray::from_array([Some(12.5), Some(30.0)]),
      )
    }
    _ => fail("expected parsed chart shape")
  }
}
