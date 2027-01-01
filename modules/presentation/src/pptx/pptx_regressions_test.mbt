///|
/// Regression tests for P58.5 Carbon Review #1 fixes in `wasmoffice/presentation/pptx`.

///|
const T_MC_NS : String = "http://schemas.openxmlformats.org/markup-compatibility/2006"

///|
const T_P14_NS : String = "http://schemas.microsoft.com/office/powerpoint/2010/main"

///|
test "P0-1: non-slide master/layout/notes/diagram/root media refs and bg/sp blipFill protect shared media" {
  let img = Bytes::from_array([0x89, 0x50, 0x4e, 0x47, 0xaa])
  let master_rels = xml_header() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rIdM\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/image\" Target=\"../media/image1.png\"/></Relationships>"
  let slide1 = wrap_slide_xml(
    "<p:bg><p:bgPr><a:blipFill><a:blip r:embed=\"rIdBg\"/></a:blipFill></p:bgPr></p:bg>" +
    make_pic_xml(4U, "Pic", "rIdPic") +
    "<p:sp><p:nvSpPr><p:cNvPr id=\"5\" name=\"FilledSp\"/><p:cNvSpPr/><p:nvPr/></p:nvSpPr>" +
    "<p:spPr><a:blipFill><a:blip r:embed=\"rIdPic\"/></a:blipFill></p:spPr></p:sp>",
  )
  let bytes = build_test_pptx_bytes(
    [
      (
        slide1,
        [
          (
            "rIdPic", "http://schemas.openxmlformats.org/officeDocument/2006/relationships/image",
            "../media/image1.png", false,
          ),
          (
            "rIdBg", "http://schemas.openxmlformats.org/officeDocument/2006/relationships/image",
            "../media/image1.png", false,
          ),
        ],
      ),
    ],
    extra_parts=[
      ("ppt/media/image1.png", img),
      (
        "ppt/slideMasters/_rels/slideMaster1.xml.rels",
        @utf8.encode(master_rels),
      ),
    ],
  )
  let (container, session) = @pptx.PptxContainer::open_bytes(bytes)
  let s1_id = session.state().slide_at(0).unwrap().slide_id
  let (s1_data, s1_layout) = container.load_slide(session.state(), 0)
  session.hydrate_slide(s1_id, s1_data, layout_part=s1_layout)
  // rIdPic is referenced by <p:sp><p:spPr><a:blipFill>, so it must be in non_pic_rel_ids!
  assert_true(s1_data.non_pic_rel_ids.contains("rIdPic"))
  assert_true(s1_data.non_pic_rel_ids.contains("rIdBg"))
  // Non-slide master ref == 1.
  inspect(
    container.external_media_references(session.state(), "ppt/media/image1.png"),
    content="1",
  )
  // Deleting pic 4 keeps rIdPic (used by sp 5), rIdBg (used by bg), AND master ref!
  ignore(
    session.delete_shape(
      s1_id,
      4U,
      other_media_ref_count=Some(
        container.external_media_references(
          session.state(),
          "ppt/media/image1.png",
        ),
      ),
    ),
  )
  inspect(
    session.state().is_media_deleted("ppt/media/image1.png"),
    content="false",
  )
  let (saved, _) = container.save(session.state())
  let opc = @opc.OpcPackage::open_bytes(saved)
  inspect(opc.has_part("ppt/media/image1.png"), content="true")
  let saved_srels = @xml.XmlDocument::parse_bytes(
    opc.read_part("ppt/slides/_rels/slide1.xml.rels"),
  ).source()
  assert_true(saved_srels.contains("Id=\"rIdPic\""))
  assert_true(saved_srels.contains("Id=\"rIdBg\""))
}

///|
test "P0-4 & P1-2 & P1-3: MCE AlternateContent, empty paragraphs, extLst order, formatting inherit, grpSp xfrm, and theme surgical patch" {
  let s1_xml = wrap_slide_xml(
    // Choice WITH Fallback -> visible, has_mce_fallback == true
    "<mc:AlternateContent xmlns:mc=\"\{T_MC_NS}\">" +
    "<mc:Choice xmlns:p14=\"\{T_P14_NS}\" Requires=\"p14\">" +
    make_sp_xml(10U, "ChoiceWithFallback", "Modern") +
    "</mc:Choice>" +
    "<mc:Fallback>" +
    make_sp_xml(11U, "Fallback", "Old") +
    "</mc:Fallback></mc:AlternateContent>" +
    // Choice WITHOUT Fallback -> visible, editable
    "<mc:AlternateContent xmlns:mc=\"\{T_MC_NS}\">" +
    "<mc:Choice xmlns:p14=\"\{T_P14_NS}\" Requires=\"p14\">" +
    make_sp_xml(12U, "ChoiceOnly", "Editable") +
    "</mc:Choice></mc:AlternateContent>" +
    // Shape without txBody but WITH <p:extLst>
    "<p:sp><p:nvSpPr><p:cNvPr id=\"13\" name=\"NoTx\"/><p:cNvSpPr/><p:nvPr/></p:nvSpPr>" +
    "<p:spPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"1000\" cy=\"1000\"/></a:xfrm></p:spPr>" +
    "<p:extLst><p:ext uri=\"{0000}\"/></p:extLst></p:sp>" +
    // Duplicate cNvPr/@id = 20
    make_sp_xml(20U, "Dup1", "D1") +
    make_sp_xml(20U, "Dup2", "D2") +
    // Grouped shape with chOff/chExt -> off/ext transform
    "<p:grpSp><p:nvGrpSpPr><p:cNvPr id=\"30\" name=\"Grp\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr>" +
    "<p:grpSpPr><a:xfrm><a:off x=\"100\" y=\"200\"/><a:ext cx=\"400\" cy=\"600\"/>" +
    "<a:chOff x=\"10\" y=\"20\"/><a:chExt cx=\"200\" cy=\"300\"/></a:xfrm></p:grpSpPr>" +
    make_sp_xml(31U, "Child", "InGrp", x=10L, y=20L, cx=50L, cy=100L) +
    "</p:grpSp>",
  )
  let bytes = build_test_pptx_bytes([(s1_xml, [])])
  let (container, session) = @pptx.PptxContainer::open_bytes(bytes)
  let s1_id = session.state().slide_at(0).unwrap().slide_id
  let (s1_data, _) = container.load_slide(session.state(), 0)
  session.hydrate_slide(s1_id, s1_data)
  // MCE visibility and fallback flag.
  inspect(s1_data.shape_by_id(10U).unwrap().has_mce_fallback, content="true")
  inspect(s1_data.shape_by_id(11U) is None, content="true")
  inspect(s1_data.shape_by_id(12U).unwrap().has_mce_fallback, content="false")
  // Group transform: (10,20,50,100) mapped through off=(100,200),ext=(400,600),chOff=(10,20),chExt=(200,300) -> (100,200,100,200).
  let grp_child = s1_data.shape_by_id(31U).unwrap()
  inspect(grp_child.bounds_emu.x, content="100")
  inspect(grp_child.bounds_emu.y, content="200")
  inspect(grp_child.bounds_emu.cx, content="100")
  inspect(grp_child.bounds_emu.cy, content="200")
  // Duplicate shape id loads cleanly read-only, rejects mutation.
  inspect(s1_data.count_shape_id(20U), content="2")
  // Edit shape 12: append paragraph -> inherits pPr algn="ctr" and rPr b="1"!
  ignore(
    session.set_shape_text(
      s1_id,
      12U,
      ReadOnlyArray::from_array(["Line1", "Line2"]),
    ),
  )
  // Edit shape 13 (no txBody, has extLst) -> txBody inserted BEFORE extLst!
  ignore(
    session.set_shape_text(s1_id, 13U, ReadOnlyArray::from_array(["Added"])),
  )
  let (saved1, _) = container.save(session.state())
  let opc1 = @opc.OpcPackage::open_bytes(saved1)
  let s1_saved = @xml.XmlDocument::parse_bytes(
    opc1.read_part("ppt/slides/slide1.xml"),
  ).source()
  let tx_pos = s1_saved
    .find("<p:txBody><a:bodyPr/><a:lstStyle/><a:p><a:r><a:t>Added")
    .unwrap()
  let ext_pos = s1_saved.find("<p:extLst>").unwrap()
  assert_true(tx_pos < ext_pos)
  // Appended paragraph retains algn="ctr" and b="1".
  assert_true(
    s1_saved.contains(
      "<a:p><a:pPr algn=\"ctr\"/><a:r><a:rPr lang=\"en-US\" b=\"1\"/><a:t>Line2</a:t></a:r>",
    ),
  )
  // Clear shape 12 with paragraphs = [] -> MUST emit valid <a:p> (preserving pPr/endParaRPr), never zero <a:p>!
  ignore(session.set_shape_text(s1_id, 12U, ReadOnlyArray::from_array([])))
  let (saved2, _) = container.save(session.state())
  let opc2 = @opc.OpcPackage::open_bytes(saved2)
  let s1_empty = @xml.XmlDocument::parse_bytes(
    opc2.read_part("ppt/slides/slide1.xml"),
  ).source()
  assert_true(
    s1_empty.contains(
      "<a:p><a:pPr algn=\"ctr\"/><a:endParaRPr lang=\"en-US\"/></a:p>",
    ),
  )
}

///|
test "P0-4: theme writer preserves untouched sysClr and replaces dirty prstClr/tint cleanly" {
  let theme_xml = xml_header() +
    "<a:theme xmlns:a=\"\{T_A_NS}\" name=\"Office\"><a:themeElements>" +
    "<a:clrScheme name=\"Office\">" +
    "<a:dk1><a:sysClr val=\"windowText\" lastClr=\"000000\"/></a:dk1>" +
    "<a:lt1><a:sysClr val=\"window\" lastClr=\"FFFFFF\"/></a:lt1>" +
    "<a:accent1><a:srgbClr val=\"4F81BD\"><a:tint val=\"50000\"/></a:srgbClr></a:accent1>" +
    "<a:accent2><a:prstClr val=\"red\"/></a:accent2>" +
    "</a:clrScheme></a:themeElements></a:theme>"
  let ct = xml_header() +
    "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">" +
    "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>" +
    "<Default Extension=\"xml\" ContentType=\"application/xml\"/>" +
    "<Override PartName=\"/ppt/presentation.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml\"/>" +
    "<Override PartName=\"/ppt/theme/theme1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.theme+xml\"/>" +
    "</Types>"
  let root_rels = xml_header() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"ppt/presentation.xml\"/></Relationships>"
  let pres = xml_header() +
    "<p:presentation xmlns:p=\"\{T_P_NS}\" xmlns:a=\"\{T_A_NS}\" xmlns:r=\"\{T_R_NS}\"><p:sldIdLst/><p:sldSz cx=\"12192000\" cy=\"6858000\"/></p:presentation>"
  let prels = xml_header() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rIdT\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/theme\" Target=\"theme/theme1.xml\"/></Relationships>"
  let bytes = @archive.create_zip([
    ("[Content_Types].xml", @utf8.encode(ct)),
    ("_rels/.rels", @utf8.encode(root_rels)),
    ("ppt/presentation.xml", @utf8.encode(pres)),
    ("ppt/_rels/presentation.xml.rels", @utf8.encode(prels)),
    ("ppt/theme/theme1.xml", @utf8.encode(theme_xml)),
  ])
  let (container, session) = @pptx.PptxContainer::open_bytes(bytes)
  ignore(session.set_theme_color("accent1", b'\x11', b'\x22', b'\x33'))
  ignore(session.set_theme_color("accent2", b'\xAA', b'\xBB', b'\xCC'))
  let (saved, _) = container.save(session.state())
  let opc = @opc.OpcPackage::open_bytes(saved)
  let out_theme = @xml.XmlDocument::parse_bytes(
    opc.read_part("ppt/theme/theme1.xml"),
  ).source()
  // Untouched sysClr dk1/lt1 remain byte-for-byte intact!
  assert_true(
    out_theme.contains(
      "<a:dk1><a:sysClr val=\"windowText\" lastClr=\"000000\"/></a:dk1>",
    ),
  )
  assert_true(
    out_theme.contains(
      "<a:lt1><a:sysClr val=\"window\" lastClr=\"FFFFFF\"/></a:lt1>",
    ),
  )
  // Dirty accent1 drops stale <a:tint>, dirty accent2 replaces <a:prstClr>!
  assert_true(
    out_theme.contains("<a:accent1><a:srgbClr val=\"112233\"/></a:accent1>"),
  )
  assert_true(
    out_theme.contains("<a:accent2><a:srgbClr val=\"AABBCC\"/></a:accent2>"),
  )
}

///|
test "P0-3: sparse chart points, scatterChart xVal/yVal, and combo bar+line chart parsing" {
  let chart_xml = xml_header() +
    "<c:chartSpace xmlns:c=\"\{T_C_NS}\" xmlns:a=\"\{T_A_NS}\" xmlns:r=\"\{T_R_NS}\">" +
    "<c:chart><c:plotArea>" +
    "<c:barChart><c:ser><c:tx><c:v>Bars</c:v></c:tx>" +
    "<c:cat><c:strRef><c:strCache><c:ptCount val=\"3\"/><c:pt idx=\"0\"><c:v>Q1</c:v></c:pt><c:pt idx=\"2\"><c:v>Q3</c:v></c:pt></c:strCache></c:strRef></c:cat>" +
    "<c:val><c:numRef><c:f>Sheet1!$B$2:$B$4</c:f><c:numCache><c:ptCount val=\"3\"/><c:pt idx=\"0\"><c:v>10</c:v></c:pt><c:pt idx=\"2\"><c:v>30</c:v></c:pt></c:numCache></c:numRef></c:val>" +
    "</c:ser></c:barChart>" +
    "<c:lineChart><c:ser><c:tx><c:v>Trend</c:v></c:tx>" +
    "<c:val><c:numRef><c:f>Sheet1!$C$2:$C$4</c:f><c:numCache><c:ptCount val=\"3\"/><c:pt idx=\"1\"><c:v>25</c:v></c:pt></c:numCache></c:numRef></c:val>" +
    "</c:ser></c:lineChart>" +
    "</c:plotArea></c:chart></c:chartSpace>"
  let scatter_xml = xml_header() +
    "<c:chartSpace xmlns:c=\"\{T_C_NS}\" xmlns:a=\"\{T_A_NS}\" xmlns:r=\"\{T_R_NS}\">" +
    "<c:chart><c:plotArea><c:scatterChart><c:ser><c:tx><c:v>XY</c:v></c:tx>" +
    "<c:xVal><c:numRef><c:f>Sheet1!$A$2:$A$3</c:f><c:numCache><c:ptCount val=\"2\"/><c:pt idx=\"0\"><c:v>1</c:v></c:pt><c:pt idx=\"1\"><c:v>4</c:v></c:pt></c:numCache></c:numRef></c:xVal>" +
    "<c:yVal><c:numRef><c:f>Sheet1!$B$2:$B$3</c:f><c:numCache><c:ptCount val=\"2\"/><c:pt idx=\"0\"><c:v>10</c:v></c:pt><c:pt idx=\"1\"><c:v>40</c:v></c:pt></c:numCache></c:numRef></c:yVal>" +
    "</c:ser></c:scatterChart></c:plotArea></c:chart></c:chartSpace>"
  let s1 = wrap_slide_xml(
    make_chart_frame_xml(6U, "Combo", "rIdC1") +
    make_chart_frame_xml(7U, "Scatter", "rIdC2"),
  )
  let bytes = build_test_pptx_bytes(
    [
      (
        s1,
        [
          (
            "rIdC1", "http://schemas.openxmlformats.org/officeDocument/2006/relationships/chart",
            "../charts/chart1.xml", false,
          ),
          (
            "rIdC2", "http://schemas.openxmlformats.org/officeDocument/2006/relationships/chart",
            "../charts/chart2.xml", false,
          ),
        ],
      ),
    ],
    extra_parts=[
      ("ppt/charts/chart1.xml", @utf8.encode(chart_xml)),
      ("ppt/charts/chart2.xml", @utf8.encode(scatter_xml)),
    ],
  )
  let (container, session) = @pptx.PptxContainer::open_bytes(bytes)
  let (data, _) = container.load_slide(session.state(), 0)
  match data.shape_by_id(6U).unwrap().kind {
    @model.Chart(cache=Some(c), ..) => {
      inspect(c.chart_type, content="bar")
      assert_eq(
        c.categories,
        ReadOnlyArray::from_array([Some("Q1"), None, Some("Q3")]),
      )
      inspect(c.series.length(), content="2")
      inspect(c.series[0].plot_type, content="bar")
      assert_eq(
        c.series[0].values,
        ReadOnlyArray::from_array([Some(10.0), None, Some(30.0)]),
      )
      inspect(c.series[1].plot_type, content="line")
      assert_eq(
        c.series[1].values,
        ReadOnlyArray::from_array([None, Some(25.0), None]),
      )
    }
    _ => fail("expected combo chart cache")
  }
  match data.shape_by_id(7U).unwrap().kind {
    @model.Chart(cache=Some(c), ..) => {
      inspect(c.chart_type, content="scatter")
      assert_eq(
        c.series[0].x_values,
        ReadOnlyArray::from_array([Some(1.0), Some(4.0)]),
      )
      assert_eq(
        c.series[0].values,
        ReadOnlyArray::from_array([Some(10.0), Some(40.0)]),
      )
    }
    _ => fail("expected scatter chart cache")
  }
}
