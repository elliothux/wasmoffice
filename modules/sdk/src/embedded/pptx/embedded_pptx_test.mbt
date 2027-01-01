///|
/// End-to-end black-box tests for `wasmoffice/sdk/embedded/pptx` (P58.5B).

///|
const T_P_NS : String = "http://schemas.openxmlformats.org/presentationml/2006/main"

///|
const T_A_NS : String = "http://schemas.openxmlformats.org/drawingml/2006/main"

///|
const T_R_NS : String = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"

///|
const T_C_NS : String = "http://schemas.openxmlformats.org/drawingml/2006/chart"

///|
fn t_xml_header() -> String {
  "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
}

///|
fn build_embedded_xlsx(
  b2 : Double,
  b3_formula : String,
  b3_cached : Double,
  cat1 : String,
  cat2 : String,
) -> Bytes raise @base.CoreError {
  let ct = t_xml_header() +
    "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">" +
    "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>" +
    "<Default Extension=\"xml\" ContentType=\"application/xml\"/>" +
    "<Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/>" +
    "<Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>" +
    "<Override PartName=\"/xl/sharedStrings.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sharedStrings+xml\"/>" +
    "<Override PartName=\"/xl/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml\"/>" +
    "</Types>"
  let root_rels = t_xml_header() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"
  let wb = t_xml_header() +
    "<workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"\{T_R_NS}\">" +
    "<sheets><sheet name=\"Sheet1\" sheetId=\"1\" r:id=\"rId1\"/></sheets></workbook>"
  let wb_rels = t_xml_header() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/>" +
    "<Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/sharedStrings\" Target=\"sharedStrings.xml\"/>" +
    "<Relationship Id=\"rId3\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/></Relationships>"
  let sst = t_xml_header() +
    "<sst xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" count=\"4\" uniqueCount=\"4\">" +
    "<si><t>Category</t></si><si><t>Revenue</t></si><si><t>\{cat1}</t></si><si><t>\{cat2}</t></si></sst>"
  let styles = t_xml_header() +
    "<styleSheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\">" +
    "<fonts count=\"1\"><font><sz val=\"11\"/></font></fonts>" +
    "<cellXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\"/></cellXfs></styleSheet>"
  let sheet1 = t_xml_header() +
    "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\">" +
    "<dimension ref=\"A1:B3\"/><sheetData>" +
    "<row r=\"1\"><c r=\"A1\" t=\"s\"><v>0</v></c><c r=\"B1\" t=\"s\"><v>1</v></c></row>" +
    "<row r=\"2\"><c r=\"A2\" t=\"s\"><v>2</v></c><c r=\"B2\"><v>\{b2}</v></c></row>" +
    "<row r=\"3\"><c r=\"A3\" t=\"s\"><v>3</v></c><c r=\"B3\"><f>\{b3_formula}</f><v>\{b3_cached}</v></c></row>" +
    "</sheetData></worksheet>"
  @archive.create_zip([
    ("[Content_Types].xml", @utf8.encode(ct)),
    ("_rels/.rels", @utf8.encode(root_rels)),
    ("xl/workbook.xml", @utf8.encode(wb)),
    ("xl/_rels/workbook.xml.rels", @utf8.encode(wb_rels)),
    ("xl/sharedStrings.xml", @utf8.encode(sst)),
    ("xl/styles.xml", @utf8.encode(styles)),
    ("xl/worksheets/sheet1.xml", @utf8.encode(sheet1)),
  ])
}

///|
fn build_chart_xml(
  title : String,
  color_hex : String,
  cat1 : String,
  cat2 : String,
  val1 : String,
  val2 : String,
  ext_rel_id : String,
  formula_ref~ : String = "Sheet1!$B$2:$B$3",
  cat_ref~ : String = "Sheet1!$A$2:$A$3",
) -> String {
  t_xml_header() +
  "<c:chartSpace xmlns:c=\"\{T_C_NS}\" xmlns:a=\"\{T_A_NS}\" xmlns:r=\"\{T_R_NS}\">" +
  "<c:chart>" +
  "<c:title><c:tx><c:rich><a:bodyPr/><a:lstStyle/><a:p><a:r><a:t>\{title}</a:t></a:r></a:p></c:rich></c:tx></c:title>" +
  "<c:plotArea>" +
  "<c:barChart>" +
  "<c:ser>" +
  "<c:idx val=\"0\"/><c:order val=\"0\"/>" +
  "<c:tx><c:strRef><c:f>Sheet1!$B$1</c:f><c:strCache><c:ptCount val=\"1\"/><c:pt idx=\"0\"><c:v>Revenue</c:v></c:pt></c:strCache></c:strRef></c:tx>" +
  "<c:spPr><a:solidFill><a:srgbClr val=\"\{color_hex}\"/></a:solidFill></c:spPr>" +
  "<c:cat><c:strRef><c:f>\{cat_ref}</c:f><c:strCache><c:ptCount val=\"2\"/><c:pt idx=\"0\"><c:v>\{cat1}</c:v></c:pt><c:pt idx=\"1\"><c:v>\{cat2}</c:v></c:pt></c:strCache></c:strRef></c:cat>" +
  "<c:val><c:numRef><c:f>\{formula_ref}</c:f><c:numCache><c:formatCode>General</c:formatCode><c:ptCount val=\"2\"/><c:pt idx=\"0\"><c:v>\{val1}</c:v></c:pt><c:pt idx=\"1\"><c:v>\{val2}</c:v></c:pt></c:numCache></c:numRef></c:val>" +
  "</c:ser>" +
  "<c:axId val=\"1\"/><c:axId val=\"2\"/>" +
  "</c:barChart>" +
  "<c:catAx><c:axId val=\"1\"/><c:pos val=\"b\"/></c:catAx>" +
  "<c:valAx><c:axId val=\"2\"/><c:pos val=\"l\"/></c:valAx>" +
  "</c:plotArea>" +
  "</c:chart>" +
  "<c:externalData r:id=\"\{ext_rel_id}\"/>" +
  "</c:chartSpace>"
}

///|
fn t_chart_frame(shape_id : UInt32, name : String, rid : String) -> String {
  "<p:graphicFrame><p:nvGraphicFramePr><p:cNvPr id=\"\{shape_id}\" name=\"\{name}\"/><p:cNvGraphicFramePr/><p:nvPr/></p:nvGraphicFramePr>" +
  "<p:xfrm><a:off x=\"100\" y=\"100\"/><a:ext cx=\"4000000\" cy=\"3000000\"/></p:xfrm>" +
  "<a:graphic><a:graphicData uri=\"\{T_C_NS}\"><c:chart xmlns:c=\"\{T_C_NS}\" r:id=\"\{rid}\"/></a:graphicData></a:graphic></p:graphicFrame>"
}

///|
fn t_slide(inner : String) -> String {
  t_xml_header() +
  "<p:sld xmlns:p=\"\{T_P_NS}\" xmlns:a=\"\{T_A_NS}\" xmlns:r=\"\{T_R_NS}\">" +
  "<p:cSld><p:spTree>" +
  "<p:nvGrpSpPr><p:cNvPr id=\"1\" name=\"\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/>" +
  inner +
  "</p:spTree></p:cSld></p:sld>"
}

///|
fn t_chart_rels(target : String, external~ : Bool = false) -> Bytes {
  let mode = if external { " TargetMode=\"External\"" } else { "" }
  let xml = t_xml_header() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rIdX\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/package\" Target=\"\{target}\"\{mode}/></Relationships>"
  @utf8.encode(xml)
}

///|
fn build_test_deck(
  extra_parts~ : Array[(String, Bytes)] = [],
) -> (Bytes, Bytes, Bytes, Bytes, Bytes) raise @base.CoreError {
  let wb1 = build_embedded_xlsx(10.0, "B2*2", 20.0, "Q1", "Q2")
  let wb2 = build_embedded_xlsx(5.0, "B2+3", 8.0, "A", "B")
  let chart1 = @utf8.encode(
    build_chart_xml("Sales", "4F81BD", "Q1", "Q2", "10", "20", "rIdX"),
  )
  let chart2 = @utf8.encode(
    build_chart_xml("Costs", "C0504D", "A", "B", "5", "8", "rIdX"),
  )
  let chart3_ext = @utf8.encode(
    build_chart_xml("Remote", "9BBB59", "X", "Y", "1", "2", "rIdX"),
  )
  let ct = t_xml_header() +
    "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">" +
    "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>" +
    "<Default Extension=\"xml\" ContentType=\"application/xml\"/>" +
    "<Default Extension=\"xlsx\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet\"/>" +
    "<Override PartName=\"/ppt/presentation.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml\"/>" +
    "<Override PartName=\"/ppt/theme/theme1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.theme+xml\"/>" +
    "<Override PartName=\"/ppt/slides/slide1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slide+xml\"/>" +
    "<Override PartName=\"/ppt/slides/slide2.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slide+xml\"/>" +
    "<Override PartName=\"/ppt/slides/slide3.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slide+xml\"/>" +
    "</Types>"
  let root_rels = t_xml_header() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"ppt/presentation.xml\"/></Relationships>"
  let pres = t_xml_header() +
    "<p:presentation xmlns:p=\"\{T_P_NS}\" xmlns:a=\"\{T_A_NS}\" xmlns:r=\"\{T_R_NS}\">" +
    "<p:sldIdLst>" +
    "<p:sldId id=\"256\" r:id=\"rIdS1\"/>" +
    "<p:sldId id=\"257\" r:id=\"rIdS2\"/>" +
    "<p:sldId id=\"258\" r:id=\"rIdS3\"/>" +
    "</p:sldIdLst><p:sldSz cx=\"12192000\" cy=\"6858000\"/></p:presentation>"
  let prels = t_xml_header() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rIdTheme1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/theme\" Target=\"theme/theme1.xml\"/>" +
    "<Relationship Id=\"rIdS1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide\" Target=\"slides/slide1.xml\"/>" +
    "<Relationship Id=\"rIdS2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide\" Target=\"slides/slide2.xml\"/>" +
    "<Relationship Id=\"rIdS3\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide\" Target=\"slides/slide3.xml\"/>" +
    "</Relationships>"
  let theme = t_xml_header() +
    "<a:theme xmlns:a=\"\{T_A_NS}\" name=\"Office\"><a:themeElements>" +
    "<a:clrScheme name=\"Office\"><a:accent1><a:srgbClr val=\"4F81BD\"/></a:accent1></a:clrScheme>" +
    "<a:fontScheme name=\"Office\"><a:majorFont><a:latin typeface=\"Calibri\"/></a:majorFont><a:minorFont><a:latin typeface=\"Calibri\"/></a:minorFont></a:fontScheme>" +
    "</a:themeElements></a:theme>"
  let slide1 = t_slide(t_chart_frame(7U, "Chart 1", "rIdC1"))
  let slide1_rels = t_xml_header() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rIdC1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/chart\" Target=\"../charts/chart1.xml\"/></Relationships>"
  let slide2 = t_slide(t_chart_frame(8U, "Chart 2", "rIdC2"))
  let slide2_rels = t_xml_header() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rIdC2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/chart\" Target=\"../charts/chart2.xml\"/></Relationships>"
  let slide3 = t_slide(t_chart_frame(9U, "External Chart", "rIdC3"))
  let slide3_rels = t_xml_header() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rIdC3\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/chart\" Target=\"../charts/chart3.xml\"/></Relationships>"
  let entries : Array[(String, Bytes)] = [
    ("[Content_Types].xml", @utf8.encode(ct)),
    ("_rels/.rels", @utf8.encode(root_rels)),
    ("ppt/presentation.xml", @utf8.encode(pres)),
    ("ppt/_rels/presentation.xml.rels", @utf8.encode(prels)),
    ("ppt/theme/theme1.xml", @utf8.encode(theme)),
    ("ppt/slides/slide1.xml", @utf8.encode(slide1)),
    ("ppt/slides/_rels/slide1.xml.rels", @utf8.encode(slide1_rels)),
    ("ppt/slides/slide2.xml", @utf8.encode(slide2)),
    ("ppt/slides/_rels/slide2.xml.rels", @utf8.encode(slide2_rels)),
    ("ppt/slides/slide3.xml", @utf8.encode(slide3)),
    ("ppt/slides/_rels/slide3.xml.rels", @utf8.encode(slide3_rels)),
    ("ppt/charts/chart1.xml", chart1),
    ("ppt/charts/_rels/chart1.xml.rels", t_chart_rels("../embeddings/wb1.xlsx")),
    ("ppt/embeddings/wb1.xlsx", wb1),
    ("ppt/charts/chart2.xml", chart2),
    ("ppt/charts/_rels/chart2.xml.rels", t_chart_rels("../embeddings/wb2.xlsx")),
    ("ppt/embeddings/wb2.xlsx", wb2),
    ("ppt/charts/chart3.xml", chart3_ext),
    (
      "ppt/charts/_rels/chart3.xml.rels",
      t_chart_rels("https://untrusted.invalid/remote.xlsx", external=true),
    ),
  ]
  for ep in extra_parts {
    entries.push(ep)
  }
  (@archive.create_zip(entries), wb1, chart1, wb2, chart2)
}

///|
fn unzip_part(zip : Bytes, part : String) -> Bytes raise @base.CoreError {
  let arch = @archive.ZipArchive::open(@archive.ByteSource::from_bytes(zip))
  arch.read_entry(part)
}

///|
test "P58.5B 1-3: lazy cache read, recalculated edit, independent unpack, single undo/redo" {
  let (deck, _, _, orig_wb2, orig_chart2) = build_test_deck()
  let session = @sdk_pptx.PptxSession::open_bytes(deck, source_id="deck.pptx")
  let editor = @pptx.PptxEmbeddedChartEditor::new()
  let ids = session.slide_ids()
  let s1 = ids[0]
  let s2 = ids[1]
  // 1. Cache-only read returns [10, 20] with embedded_workbook_opens == 0.
  let c0 = editor.read_cached_series(session, s1, 7U)
  assert_eq(c0.title, "Sales")
  assert_eq(c0.categories, ReadOnlyArray::from_array([Some("Q1"), Some("Q2")]))
  assert_eq(
    c0.series[0].values,
    ReadOnlyArray::from_array([Some(10.0), Some(20.0)]),
  )
  inspect(editor.embedded_workbook_opens(), content="0")
  // 2. Edit B2 = 25 -> lazily opens workbook once, recalculates B3 = 50.
  let id_after_edit = editor.edit_chart_cell_number(
    session,
    s1,
    7U,
    sheet_name="Sheet1",
    coord="B2",
    value=25.0,
  )
  inspect(editor.embedded_workbook_opens(), content="1")
  assert_eq(session.state_snapshot().state_identity(), id_after_edit)
  let c1 = editor.read_cached_series(session, s1, 7U)
  assert_eq(
    c1.series[0].values,
    ReadOnlyArray::from_array([Some(25.0), Some(50.0)]),
  )
  // Save PPTX and independently unpack embedded xlsx, chart1.xml, and untouched chart2/wb2.
  let saved = session.save_bytes()
  let saved_wb1 = unzip_part(saved, "ppt/embeddings/wb1.xlsx")
  let wb1_check = @sdk_xlsx.XlsxSession::open_bytes(saved_wb1)
  assert_eq(
    wb1_check.get_cell("Sheet1", "B2").value,
    @store.CellValue::Number(25.0),
  )
  assert_eq(
    wb1_check.get_cell("Sheet1", "B3").value,
    @store.CellValue::Number(50.0),
  )
  assert_eq(wb1_check.get_cell("Sheet1", "B3").formula_expr, Some("B2*2"))
  wb1_check.close()
  let saved_chart1_xml = @xml.XmlDocument::parse_bytes(
    unzip_part(saved, "ppt/charts/chart1.xml"),
  ).source()
  assert_true(saved_chart1_xml.contains("<c:v>25</c:v>"))
  assert_true(saved_chart1_xml.contains("<c:v>50</c:v>"))
  assert_true(saved_chart1_xml.contains("<c:formatCode>General</c:formatCode>"))
  assert_true(saved_chart1_xml.contains("<a:srgbClr val=\"4F81BD\"/>"))
  assert_true(saved_chart1_xml.contains("<a:t>Sales</a:t>"))
  assert_true(saved_chart1_xml.contains("<c:catAx>"))
  assert_true(saved_chart1_xml.contains("<c:valAx>"))
  // Untouched Chart 2 and workbook 2 remain byte-for-byte identical.
  assert_eq(unzip_part(saved, "ppt/charts/chart2.xml"), orig_chart2)
  assert_eq(unzip_part(saved, "ppt/embeddings/wb2.xlsx"), orig_wb2)
  // Reopen confirms [25, 50] on Chart 1 and [5, 8] on Chart 2.
  let reopened = @sdk_pptx.PptxSession::open_bytes(saved)
  let r_ids = reopened.slide_ids()
  assert_eq(
    editor.read_cached_series(reopened, r_ids[0], 7U).series[0].values,
    ReadOnlyArray::from_array([Some(25.0), Some(50.0)]),
  )
  assert_eq(
    editor.read_cached_series(reopened, r_ids[1], 8U).series[0].values,
    ReadOnlyArray::from_array([Some(5.0), Some(8.0)]),
  )
  reopened.close()
  // 3. Single undo rolls back BOTH cache AND embedded .xlsx bytes (no separate chart undo stack).
  inspect(session.undo(), content="true")
  inspect(session.can_undo(), content="false")
  assert_eq(
    editor.read_cached_series(session, s1, 7U).series[0].values,
    ReadOnlyArray::from_array([Some(10.0), Some(20.0)]),
  )
  let undone_saved = session.save_bytes()
  let undone_wb = @sdk_xlsx.XlsxSession::open_bytes(
    unzip_part(undone_saved, "ppt/embeddings/wb1.xlsx"),
  )
  assert_eq(
    undone_wb.get_cell("Sheet1", "B2").value,
    @store.CellValue::Number(10.0),
  )
  assert_eq(
    undone_wb.get_cell("Sheet1", "B3").value,
    @store.CellValue::Number(20.0),
  )
  undone_wb.close()
  let undone_reopen = @sdk_pptx.PptxSession::open_bytes(undone_saved)
  assert_eq(
    editor.read_cached_series(undone_reopen, undone_reopen.slide_ids()[0], 7U).series[0].values,
    ReadOnlyArray::from_array([Some(10.0), Some(20.0)]),
  )
  undone_reopen.close()
  // Single redo restores BOTH cache AND embedded .xlsx bytes to [25, 50].
  inspect(session.redo(), content="true")
  inspect(session.can_redo(), content="false")
  assert_eq(
    editor.read_cached_series(session, s1, 7U).series[0].values,
    ReadOnlyArray::from_array([Some(25.0), Some(50.0)]),
  )
  let redone_saved = session.save_bytes()
  let redone_wb = @sdk_xlsx.XlsxSession::open_bytes(
    unzip_part(redone_saved, "ppt/embeddings/wb1.xlsx"),
  )
  assert_eq(
    redone_wb.get_cell("Sheet1", "B2").value,
    @store.CellValue::Number(25.0),
  )
  assert_eq(
    redone_wb.get_cell("Sheet1", "B3").value,
    @store.CellValue::Number(50.0),
  )
  redone_wb.close()
  let redone_reopen = @sdk_pptx.PptxSession::open_bytes(redone_saved)
  assert_eq(
    editor.read_cached_series(redone_reopen, redone_reopen.slide_ids()[0], 7U).series[0].values,
    ReadOnlyArray::from_array([Some(25.0), Some(50.0)]),
  )
  redone_reopen.close()
  // Chart 2 still untouched in session.
  assert_eq(
    editor.read_cached_series(session, s2, 8U).series[0].values,
    ReadOnlyArray::from_array([Some(5.0), Some(8.0)]),
  )
  session.close()
}

///|
test "P58.5B string and formula sibling edits update strCache/numCache atomically" {
  let (deck, _, _, orig_wb2, orig_chart2) = build_test_deck()
  let session = @sdk_pptx.PptxSession::open_bytes(deck)
  let editor = @pptx.PptxEmbeddedChartEditor::new()
  let s1 = session.slide_ids()[0]
  // Edit category label A2 -> "Q1-Rev".
  ignore(
    editor.edit_chart_cell_string(
      session,
      s1,
      7U,
      sheet_name="Sheet1",
      coord="A2",
      value="Q1-Rev",
    ),
  )
  let after_str = editor.read_cached_series(session, s1, 7U)
  assert_eq(
    after_str.categories,
    ReadOnlyArray::from_array([Some("Q1-Rev"), Some("Q2")]),
  )
  // Edit formula B3 -> B2*3 (10 * 3 = 30).
  ignore(
    editor.edit_chart_cell_formula(
      session,
      s1,
      7U,
      sheet_name="Sheet1",
      coord="B3",
      expr="=B2*3",
    ),
  )
  let after_formula = editor.read_cached_series(session, s1, 7U)
  assert_eq(
    after_formula.series[0].values,
    ReadOnlyArray::from_array([Some(10.0), Some(30.0)]),
  )
  inspect(editor.embedded_workbook_opens(), content="2")
  let saved = session.save_bytes()
  let chart1_src = @xml.XmlDocument::parse_bytes(
    unzip_part(saved, "ppt/charts/chart1.xml"),
  ).source()
  assert_true(chart1_src.contains("<c:v>Q1-Rev</c:v>"))
  assert_true(chart1_src.contains("<c:v>30</c:v>"))
  assert_eq(unzip_part(saved, "ppt/charts/chart2.xml"), orig_chart2)
  assert_eq(unzip_part(saved, "ppt/embeddings/wb2.xlsx"), orig_wb2)
  // Undo rolls back formula edit only, leaving string edit intact.
  inspect(session.undo(), content="true")
  assert_eq(
    editor.read_cached_series(session, s1, 7U).categories,
    ReadOnlyArray::from_array([Some("Q1-Rev"), Some("Q2")]),
  )
  assert_eq(
    editor.read_cached_series(session, s1, 7U).series[0].values,
    ReadOnlyArray::from_array([Some(10.0), Some(20.0)]),
  )
  session.close()
}

///|
test "P58.5B 4-5: cancel/fault rollback, G02 abort_save, and external-link PermissionDenied" {
  let (deck, orig_wb1, orig_chart1, orig_wb2, orig_chart2) = build_test_deck()
  let session = @sdk_pptx.PptxSession::open_bytes(deck, source_id="deck.pptx")
  let editor = @pptx.PptxEmbeddedChartEditor::new()
  let ids = session.slide_ids()
  let s1 = ids[0]
  let s3 = ids[2]
  let v0 = session.version_id()
  // 5. External-link chart rejected with PermissionDenied (zero workbook open, zero mutation).
  let ext_err = try {
    ignore(
      editor.edit_chart_cell_number(
        session,
        s3,
        9U,
        sheet_name="Sheet1",
        coord="B2",
        value=99.0,
      ),
    )
    None
  } catch {
    e => Some(e)
  }
  inspect(ext_err is Some(@base.PermissionDenied(..)), content="true")
  inspect(editor.embedded_workbook_opens(), content="0")
  assert_eq(session.version_id(), v0)
  // 4a. Cancelled token before edit leaves session intact and never opens workbook.
  let cancelled = @base.CancellationToken::new()
  cancelled.cancel(reason="abort before open")
  let cancel_err = try {
    ignore(
      editor.edit_chart_cell_number(
        session,
        s1,
        7U,
        sheet_name="Sheet1",
        coord="B2",
        value=40.0,
        cancel=cancelled,
      ),
    )
    None
  } catch {
    e => Some(e)
  }
  inspect(cancel_err is Some(@base.Cancelled(..)), content="true")
  inspect(editor.embedded_workbook_opens(), content="0")
  assert_eq(session.version_id(), v0)
  // 4b. Child edit failure (missing sheet) leaves outer session 100% intact.
  let fault_err = try {
    ignore(
      editor.edit_chart_cell_number(
        session,
        s1,
        7U,
        sheet_name="NoSuchSheet",
        coord="B2",
        value=40.0,
      ),
    )
    None
  } catch {
    e => Some(e)
  }
  inspect(fault_err is Some(@base.InvalidTarget(..)), content="true")
  assert_eq(session.version_id(), v0)
  inspect(session.can_undo(), content="false")
  inspect(session.is_dirty(), content="false")
  assert_eq(
    editor.read_cached_series(session, s1, 7U).series[0].values,
    ReadOnlyArray::from_array([Some(10.0), Some(20.0)]),
  )
  let unchanged_saved = session.save_bytes()
  assert_eq(unzip_part(unchanged_saved, "ppt/charts/chart1.xml"), orig_chart1)
  assert_eq(unzip_part(unchanged_saved, "ppt/embeddings/wb1.xlsx"), orig_wb1)
  // 4c. Non-finite number and bad coordinate rejected before opening workbook.
  let opens_before = editor.embedded_workbook_opens()
  let nan_err = try {
    ignore(
      editor.edit_chart_cell_number(
        session,
        s1,
        7U,
        sheet_name="Sheet1",
        coord="B2",
        value=0.0 / 0.0,
      ),
    )
    None
  } catch {
    e => Some(e)
  }
  inspect(nan_err is Some(@base.InvalidTarget(..)), content="true")
  inspect(editor.embedded_workbook_opens(), content=opens_before.to_string())
  // 4d. G02 begin_save / abort_save fault leaves zero confirmed save and Chart 2 untouched.
  ignore(
    editor.edit_chart_cell_number(
      session,
      s1,
      7U,
      sheet_name="Sheet1",
      coord="B2",
      value=35.0,
    ),
  )
  let req = session.begin_save(
    target=@common.SaveTarget::Primary("primary:deck.pptx"),
  )
  inspect(session.pending_save_count(), content="1")
  inspect(session.abort_save(req.request_seq()), content="true")
  inspect(session.pending_save_count(), content="0")
  assert_eq(session.last_confirmed_version(), None)
  inspect(session.is_dirty(), content="true")
  // Cancelled token during begin_save leaves no pending save and preserves chart 2.
  let cancel_save = @base.CancellationToken::new()
  cancel_save.cancel(reason="fault during outer packaging")
  let save_cancel_err = try {
    ignore(
      session.begin_save(
        target=@common.SaveTarget::Primary("primary:deck.pptx"),
        cancel=cancel_save,
      ),
    )
    None
  } catch {
    e => Some(e)
  }
  inspect(save_cancel_err is Some(@base.Cancelled(..)), content="true")
  inspect(session.pending_save_count(), content="0")
  let final_saved = session.save_bytes()
  assert_eq(unzip_part(final_saved, "ppt/charts/chart2.xml"), orig_chart2)
  assert_eq(unzip_part(final_saved, "ppt/embeddings/wb2.xlsx"), orig_wb2)
  session.close()
}

///|
test "P58.5B rejects external formula reference inside local chart XML with PermissionDenied" {
  let wb1 = build_embedded_xlsx(10.0, "B2*2", 20.0, "Q1", "Q2")
  let bad_chart = @utf8.encode(
    build_chart_xml(
      "ExtFormula",
      "4F81BD",
      "Q1",
      "Q2",
      "10",
      "20",
      "rIdX",
      formula_ref="[other.xlsx]Sheet1!$B$2:$B$3",
    ),
  )
  let ct = t_xml_header() +
    "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">" +
    "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>" +
    "<Default Extension=\"xml\" ContentType=\"application/xml\"/>" +
    "<Default Extension=\"xlsx\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet\"/>" +
    "<Override PartName=\"/ppt/presentation.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml\"/>" +
    "<Override PartName=\"/ppt/slides/slide1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slide+xml\"/>" +
    "</Types>"
  let root_rels = t_xml_header() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"ppt/presentation.xml\"/></Relationships>"
  let pres = t_xml_header() +
    "<p:presentation xmlns:p=\"\{T_P_NS}\" xmlns:a=\"\{T_A_NS}\" xmlns:r=\"\{T_R_NS}\">" +
    "<p:sldIdLst><p:sldId id=\"256\" r:id=\"rIdS1\"/></p:sldIdLst><p:sldSz cx=\"12192000\" cy=\"6858000\"/></p:presentation>"
  let prels = t_xml_header() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rIdS1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide\" Target=\"slides/slide1.xml\"/></Relationships>"
  let slide1 = t_slide(t_chart_frame(7U, "Chart 1", "rIdC1"))
  let slide1_rels = t_xml_header() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rIdC1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/chart\" Target=\"../charts/chart1.xml\"/></Relationships>"
  let deck = @archive.create_zip([
    ("[Content_Types].xml", @utf8.encode(ct)),
    ("_rels/.rels", @utf8.encode(root_rels)),
    ("ppt/presentation.xml", @utf8.encode(pres)),
    ("ppt/_rels/presentation.xml.rels", @utf8.encode(prels)),
    ("ppt/slides/slide1.xml", @utf8.encode(slide1)),
    ("ppt/slides/_rels/slide1.xml.rels", @utf8.encode(slide1_rels)),
    ("ppt/charts/chart1.xml", bad_chart),
    ("ppt/charts/_rels/chart1.xml.rels", t_chart_rels("../embeddings/wb1.xlsx")),
    ("ppt/embeddings/wb1.xlsx", wb1),
  ])
  let session = @sdk_pptx.PptxSession::open_bytes(deck)
  let editor = @pptx.PptxEmbeddedChartEditor::new()
  let s1 = session.slide_ids()[0]
  let v0 = session.version_id()
  let err = try {
    ignore(
      editor.edit_chart_cell_number(
        session,
        s1,
        7U,
        sheet_name="Sheet1",
        coord="B2",
        value=12.0,
      ),
    )
    None
  } catch {
    e => Some(e)
  }
  inspect(err is Some(@base.PermissionDenied(..)), content="true")
  inspect(editor.embedded_workbook_opens(), content="0")
  assert_eq(session.version_id(), v0)
  session.close()
}
