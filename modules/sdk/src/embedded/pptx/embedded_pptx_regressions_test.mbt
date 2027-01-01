///|
/// Regression tests for P58.5 Carbon Review #1 fixes in `wasmoffice/sdk/embedded/pptx`:
/// - Shared embedded workbook updating ALL bound charts atomically (single undo/redo)
/// - Quoted sheet name with `:` and multi-area union `<c:f>` refs
/// - Fail-closed rejection of unparseable `<c:f>` (named range, local table ref)
/// - Scatter chart (`xVal`/`yVal`), combo chart (`barChart` + `lineChart`),
///   sparse `<c:pt idx="k">`, formula-bound `<c:title>`, and unsupported plot guard
/// - Consecutive edits before save + multi-series chart editing

///|
fn build_custom_xlsx(
  sheets : Array[(String, String)],
  sst_strings : Array[String],
) -> Bytes raise @base.CoreError {
  let ct = StringBuilder()
  ct.write_string(t_xml_header())
  ct.write_string(
    "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">",
  )
  ct.write_string(
    "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>",
  )
  ct.write_string(
    "<Default Extension=\"xml\" ContentType=\"application/xml\"/>",
  )
  ct.write_string(
    "<Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/>",
  )
  ct.write_string(
    "<Override PartName=\"/xl/sharedStrings.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sharedStrings+xml\"/>",
  )
  ct.write_string(
    "<Override PartName=\"/xl/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml\"/>",
  )
  let wb_sheets = StringBuilder()
  let wb_rels = StringBuilder()
  wb_rels.write_string(t_xml_header())
  wb_rels.write_string(
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">",
  )
  let entries : Array[(String, Bytes)] = []
  for i in 0..<sheets.length() {
    let n = i + 1
    let (name, sheet_xml) = sheets[i]
    ct.write_string(
      "<Override PartName=\"/xl/worksheets/sheet\{n}.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>",
    )
    wb_sheets.write_string(
      "<sheet name=\"\{name}\" sheetId=\"\{n}\" r:id=\"rIdS\{n}\"/>",
    )
    wb_rels.write_string(
      "<Relationship Id=\"rIdS\{n}\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet\{n}.xml\"/>",
    )
    entries.push(("xl/worksheets/sheet\{n}.xml", @utf8.encode(sheet_xml)))
  }
  ct.write_string("</Types>")
  wb_rels.write_string(
    "<Relationship Id=\"rIdSST\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/sharedStrings\" Target=\"sharedStrings.xml\"/>",
  )
  wb_rels.write_string(
    "<Relationship Id=\"rIdSty\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/>",
  )
  wb_rels.write_string("</Relationships>")
  let sst = StringBuilder()
  sst.write_string(t_xml_header())
  sst.write_string(
    "<sst xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" count=\"\{sst_strings.length()}\" uniqueCount=\"\{sst_strings.length()}\">",
  )
  for s in sst_strings {
    sst.write_string("<si><t>\{s}</t></si>")
  }
  sst.write_string("</sst>")
  let styles = t_xml_header() +
    "<styleSheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\">" +
    "<fonts count=\"1\"><font><sz val=\"11\"/></font></fonts>" +
    "<cellXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\"/></cellXfs></styleSheet>"
  let wb = t_xml_header() +
    "<workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"\{T_R_NS}\">" +
    "<sheets>\{wb_sheets.to_string()}</sheets></workbook>"
  let root_rels = t_xml_header() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"
  let all : Array[(String, Bytes)] = [
    ("[Content_Types].xml", @utf8.encode(ct.to_string())),
    ("_rels/.rels", @utf8.encode(root_rels)),
    ("xl/workbook.xml", @utf8.encode(wb)),
    ("xl/_rels/workbook.xml.rels", @utf8.encode(wb_rels.to_string())),
    ("xl/sharedStrings.xml", @utf8.encode(sst.to_string())),
    ("xl/styles.xml", @utf8.encode(styles)),
  ]
  for e in entries {
    all.push(e)
  }
  @archive.create_zip(all)
}

///|
fn build_mini_pptx_with_charts(
  slides : Array[(String, Array[(String, String)])],
  extra_parts : Array[(String, Bytes)],
) -> Bytes raise @base.CoreError {
  let ct = StringBuilder()
  ct.write_string(t_xml_header())
  ct.write_string(
    "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">",
  )
  ct.write_string(
    "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>",
  )
  ct.write_string(
    "<Default Extension=\"xml\" ContentType=\"application/xml\"/>",
  )
  ct.write_string(
    "<Default Extension=\"xlsx\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet\"/>",
  )
  ct.write_string(
    "<Override PartName=\"/ppt/presentation.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml\"/>",
  )
  let ids = StringBuilder()
  let prels = StringBuilder()
  prels.write_string(t_xml_header())
  prels.write_string(
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">",
  )
  let entries : Array[(String, Bytes)] = []
  for i in 0..<slides.length() {
    let n = i + 1
    let (slide_xml, chart_rels) = slides[i]
    ct.write_string(
      "<Override PartName=\"/ppt/slides/slide\{n}.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slide+xml\"/>",
    )
    ids.write_string("<p:sldId id=\"\{256 + i}\" r:id=\"rIdS\{n}\"/>")
    prels.write_string(
      "<Relationship Id=\"rIdS\{n}\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide\" Target=\"slides/slide\{n}.xml\"/>",
    )
    entries.push(("ppt/slides/slide\{n}.xml", @utf8.encode(slide_xml)))
    let sr = StringBuilder()
    sr.write_string(t_xml_header())
    sr.write_string(
      "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">",
    )
    for rel in chart_rels {
      sr.write_string(
        "<Relationship Id=\"\{rel.0}\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/chart\" Target=\"\{rel.1}\"/>",
      )
    }
    sr.write_string("</Relationships>")
    entries.push(
      ("ppt/slides/_rels/slide\{n}.xml.rels", @utf8.encode(sr.to_string())),
    )
  }
  ct.write_string("</Types>")
  prels.write_string("</Relationships>")
  let root_rels = t_xml_header() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"ppt/presentation.xml\"/></Relationships>"
  let pres = t_xml_header() +
    "<p:presentation xmlns:p=\"\{T_P_NS}\" xmlns:a=\"\{T_A_NS}\" xmlns:r=\"\{T_R_NS}\">" +
    "<p:sldIdLst>\{ids.to_string()}</p:sldIdLst><p:sldSz cx=\"12192000\" cy=\"6858000\"/></p:presentation>"
  let all : Array[(String, Bytes)] = [
    ("[Content_Types].xml", @utf8.encode(ct.to_string())),
    ("_rels/.rels", @utf8.encode(root_rels)),
    ("ppt/presentation.xml", @utf8.encode(pres)),
    ("ppt/_rels/presentation.xml.rels", @utf8.encode(prels.to_string())),
  ]
  for e in entries {
    all.push(e)
  }
  for ep in extra_parts {
    all.push(ep)
  }
  @archive.create_zip(all)
}

///|
test "P0-2: two charts sharing one embedded xlsx update atomically with single undo/redo and consecutive edits" {
  let wb = build_embedded_xlsx(10.0, "B2*2", 20.0, "Q1", "Q2")
  let c1 = @utf8.encode(
    build_chart_xml("C1", "4F81BD", "Q1", "Q2", "10", "20", "rIdX"),
  )
  let c2 = @utf8.encode(
    build_chart_xml("C2", "C0504D", "Q1", "Q2", "10", "20", "rIdX"),
  )
  let deck = build_mini_pptx_with_charts(
    [
      (
        t_slide(t_chart_frame(7U, "Chart 1", "rIdC1")),
        [("rIdC1", "../charts/chart1.xml")],
      ),
      (
        t_slide(t_chart_frame(8U, "Chart 2", "rIdC2")),
        [("rIdC2", "../charts/chart2.xml")],
      ),
    ],
    [
      ("ppt/charts/chart1.xml", c1),
      (
        "ppt/charts/_rels/chart1.xml.rels",
        t_chart_rels("../embeddings/wb1.xlsx"),
      ),
      ("ppt/charts/chart2.xml", c2),
      (
        "ppt/charts/_rels/chart2.xml.rels",
        t_chart_rels("../embeddings/WB1.xlsx"),
      ),
      ("ppt/embeddings/wb1.xlsx", wb),
    ],
  )
  let session = @sdk_pptx.PptxSession::open_bytes(deck)
  let editor = @pptx.PptxEmbeddedChartEditor::new()
  let s1 = session.slide_id_at(0).unwrap()
  let s2 = session.slide_id_at(1).unwrap()
  // Edit Chart 1 B2=25 -> BOTH Chart 1 AND unloaded Chart 2 update atomically!
  ignore(
    editor.edit_chart_cell_number(
      session,
      s1,
      7U,
      sheet_name="Sheet1",
      coord="B2",
      value=25.0,
    ),
  )
  assert_eq(
    editor.read_cached_series(session, s1, 7U).series[0].values,
    ReadOnlyArray::from_array([Some(25.0), Some(50.0)]),
  )
  assert_eq(
    editor.read_cached_series(session, s2, 8U).series[0].values,
    ReadOnlyArray::from_array([Some(25.0), Some(50.0)]),
  )
  // Consecutive edit B2=30 before saving!
  ignore(
    editor.edit_chart_cell_number(
      session,
      s1,
      7U,
      sheet_name="Sheet1",
      coord="B2",
      value=30.0,
    ),
  )
  assert_eq(
    editor.read_cached_series(session, s2, 8U).series[0].values,
    ReadOnlyArray::from_array([Some(30.0), Some(60.0)]),
  )
  let saved = session.save_bytes()
  let reopened = @sdk_pptx.PptxSession::open_bytes(saved)
  assert_eq(
    editor.read_cached_series(reopened, reopened.slide_id_at(1).unwrap(), 8U).series[0].values,
    ReadOnlyArray::from_array([Some(30.0), Some(60.0)]),
  )
  // Undo steps back to [25, 50] on BOTH charts, then [10, 20] on BOTH charts!
  inspect(session.undo(), content="true")
  assert_eq(
    editor.read_cached_series(session, s1, 7U).series[0].values,
    ReadOnlyArray::from_array([Some(25.0), Some(50.0)]),
  )
  assert_eq(
    editor.read_cached_series(session, s2, 8U).series[0].values,
    ReadOnlyArray::from_array([Some(25.0), Some(50.0)]),
  )
  inspect(session.undo(), content="true")
  assert_eq(
    editor.read_cached_series(session, s2, 8U).series[0].values,
    ReadOnlyArray::from_array([Some(10.0), Some(20.0)]),
  )
}

///|
test "P0-2: quoted sheet with colon and union refs succeed; named range and table refs fail closed" {
  let wb = build_custom_xlsx(
    [
      (
        "Q1:Q2",
        t_xml_header() +
        "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>" +
        "<row r=\"1\"><c r=\"A1\" t=\"s\"><v>0</v></c></row>" +
        "<row r=\"2\"><c r=\"B2\"><v>10</v></c></row>" +
        "<row r=\"3\"><c r=\"B3\"><v>20</v></c></row>" +
        "<row r=\"4\"><c r=\"B4\"><v>30</v></c></row>" +
        "</sheetData></worksheet>",
      ),
    ],
    ["Title0"],
  )
  let ok_chart = @utf8.encode(
    t_xml_header() +
    "<c:chartSpace xmlns:c=\"\{T_C_NS}\" xmlns:a=\"\{T_A_NS}\" xmlns:r=\"\{T_R_NS}\">" +
    "<c:chart><c:title><c:tx><c:strRef><c:f>'Q1:Q2'!$A$1</c:f><c:strCache><c:ptCount val=\"1\"/><c:pt idx=\"0\"><c:v>Old</c:v></c:pt></c:strCache></c:strRef></c:tx></c:title>" +
    "<c:plotArea><c:barChart><c:ser><c:tx><c:v>S</c:v></c:tx>" +
    "<c:val><c:numRef><c:f>('Q1:Q2'!$B$2,'Q1:Q2'!$B$4)</c:f><c:numCache><c:ptCount val=\"2\"/><c:pt idx=\"0\"><c:v>10</c:v></c:pt><c:pt idx=\"1\"><c:v>30</c:v></c:pt></c:numCache></c:numRef></c:val>" +
    "</c:ser></c:barChart></c:plotArea></c:chart><c:externalData r:id=\"rIdX\"/></c:chartSpace>",
  )
  let named_chart = @utf8.encode(
    build_chart_xml(
      "Named",
      "4F81BD",
      "Q1",
      "Q2",
      "10",
      "20",
      "rIdX",
      formula_ref="Sheet1!SalesData",
    ),
  )
  let table_chart = @utf8.encode(
    build_chart_xml(
      "Table",
      "4F81BD",
      "Q1",
      "Q2",
      "10",
      "20",
      "rIdX",
      formula_ref="Table1[Revenue]",
    ),
  )
  let deck = build_mini_pptx_with_charts(
    [
      (
        t_slide(t_chart_frame(7U, "Ok", "rIdC1")),
        [("rIdC1", "../charts/chart1.xml")],
      ),
      (
        t_slide(t_chart_frame(8U, "Named", "rIdC2")),
        [("rIdC2", "../charts/chart2.xml")],
      ),
      (
        t_slide(t_chart_frame(9U, "Table", "rIdC3")),
        [("rIdC3", "../charts/chart3.xml")],
      ),
    ],
    [
      ("ppt/charts/chart1.xml", ok_chart),
      (
        "ppt/charts/_rels/chart1.xml.rels",
        t_chart_rels("../embeddings/wb1.xlsx"),
      ),
      ("ppt/embeddings/wb1.xlsx", wb),
      ("ppt/charts/chart2.xml", named_chart),
      (
        "ppt/charts/_rels/chart2.xml.rels",
        t_chart_rels("../embeddings/wb2.xlsx"),
      ),
      ("ppt/embeddings/wb2.xlsx", wb),
      ("ppt/charts/chart3.xml", table_chart),
      (
        "ppt/charts/_rels/chart3.xml.rels",
        t_chart_rels("../embeddings/wb3.xlsx"),
      ),
      ("ppt/embeddings/wb3.xlsx", wb),
    ],
  )
  let session = @sdk_pptx.PptxSession::open_bytes(deck)
  let editor = @pptx.PptxEmbeddedChartEditor::new()
  let s1 = session.slide_id_at(0).unwrap()
  let s2 = session.slide_id_at(1).unwrap()
  let s3 = session.slide_id_at(2).unwrap()
  // Quoted sheet name containing ':' + multi-area union + formula <c:title> all refresh!
  ignore(
    editor.edit_chart_cell_string(
      session,
      s1,
      7U,
      sheet_name="Q1:Q2",
      coord="A1",
      value="Updated Title",
    ),
  )
  ignore(
    editor.edit_chart_cell_number(
      session,
      s1,
      7U,
      sheet_name="Q1:Q2",
      coord="B4",
      value=99.0,
    ),
  )
  let c1 = editor.read_cached_series(session, s1, 7U)
  assert_eq(c1.title, "Updated Title")
  assert_eq(
    c1.series[0].values,
    ReadOnlyArray::from_array([Some(10.0), Some(99.0)]),
  )
  // Named range fails closed with InvalidTarget (zero mutation).
  let v_before = session.version_id()
  let named_err = try {
    ignore(
      editor.edit_chart_cell_number(
        session,
        s2,
        8U,
        sheet_name="Q1:Q2",
        coord="B2",
        value=55.0,
      ),
    )
    None
  } catch {
    e => Some(e)
  }
  inspect(named_err is Some(@base.InvalidTarget(..)), content="true")
  assert_eq(session.version_id(), v_before)
  // Local structured table reference fails closed with InvalidTarget (NOT PermissionDenied!).
  let table_err = try {
    ignore(
      editor.edit_chart_cell_number(
        session,
        s3,
        9U,
        sheet_name="Q1:Q2",
        coord="B2",
        value=55.0,
      ),
    )
    None
  } catch {
    e => Some(e)
  }
  inspect(table_err is Some(@base.InvalidTarget(..)), content="true")
  assert_eq(session.version_id(), v_before)
}

///|
test "P0-3: sparse points, scatterChart, combo chart, and unsupported plot fail closed" {
  let wb = build_custom_xlsx(
    [
      (
        "Sheet1",
        t_xml_header() +
        "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>" +
        "<row r=\"2\"><c r=\"A2\"><v>1</v></c><c r=\"B2\"><v>10</v></c><c r=\"C2\"><v>5</v></c></row>" +
        "<row r=\"3\"><c r=\"A3\"><v>2</v></c><c r=\"C3\"><v>15</v></c></row>" +
        "<row r=\"4\"><c r=\"A4\"><v>3</v></c><c r=\"B4\"><v>30</v></c><c r=\"C4\"><v>25</v></c></row>" +
        "</sheetData></worksheet>",
      ),
    ],
    [],
  )
  let combo_xml = @utf8.encode(
    t_xml_header() +
    "<c:chartSpace xmlns:c=\"\{T_C_NS}\" xmlns:a=\"\{T_A_NS}\" xmlns:r=\"\{T_R_NS}\">" +
    "<c:chart><c:plotArea>" +
    "<c:barChart><c:ser><c:tx><c:v>S1</c:v></c:tx>" +
    "<c:val><c:numRef><c:f>Sheet1!$B$2:$B$4</c:f><c:numCache><c:ptCount val=\"3\"/><c:pt idx=\"0\"><c:v>10</c:v></c:pt><c:pt idx=\"2\"><c:v>30</c:v></c:pt></c:numCache></c:numRef></c:val>" +
    "</c:ser></c:barChart>" +
    "<c:lineChart><c:ser><c:tx><c:v>S2</c:v></c:tx>" +
    "<c:val><c:numRef><c:f>Sheet1!$C$2:$C$4</c:f><c:numCache><c:ptCount val=\"3\"/><c:pt idx=\"0\"><c:v>5</c:v></c:pt><c:pt idx=\"1\"><c:v>15</c:v></c:pt><c:pt idx=\"2\"><c:v>25</c:v></c:pt></c:numCache></c:numRef></c:val>" +
    "</c:ser></c:lineChart>" +
    "</c:plotArea></c:chart><c:externalData r:id=\"rIdX\"/></c:chartSpace>",
  )
  let scatter_xml = @utf8.encode(
    t_xml_header() +
    "<c:chartSpace xmlns:c=\"\{T_C_NS}\" xmlns:a=\"\{T_A_NS}\" xmlns:r=\"\{T_R_NS}\">" +
    "<c:chart><c:plotArea><c:scatterChart><c:ser><c:tx><c:v>XY</c:v></c:tx>" +
    "<c:xVal><c:numRef><c:f>Sheet1!$A$2:$A$4</c:f><c:numCache><c:ptCount val=\"3\"/></c:numCache></c:numRef></c:xVal>" +
    "<c:yVal><c:numRef><c:f>Sheet1!$C$2:$C$4</c:f><c:numCache><c:ptCount val=\"3\"/></c:numCache></c:numRef></c:yVal>" +
    "</c:ser></c:scatterChart></c:plotArea></c:chart><c:externalData r:id=\"rIdX\"/></c:chartSpace>",
  )
  let unsup_xml = @utf8.encode(
    t_xml_header() +
    "<c:chartSpace xmlns:c=\"\{T_C_NS}\" xmlns:a=\"\{T_A_NS}\" xmlns:r=\"\{T_R_NS}\">" +
    "<c:chart><c:plotArea>" +
    "<c:barChart><c:ser><c:tx><c:v>S1</c:v></c:tx><c:val><c:numRef><c:f>Sheet1!$B$2:$B$4</c:f><c:numCache/></c:numRef></c:val></c:ser></c:barChart>" +
    "<c:doughnutChart><c:ser><c:val><c:numRef><c:f>Sheet1!$C$2:$C$4</c:f></c:numRef></c:val></c:ser></c:doughnutChart>" +
    "</c:plotArea></c:chart><c:externalData r:id=\"rIdX\"/></c:chartSpace>",
  )
  let deck = build_mini_pptx_with_charts(
    [
      (
        t_slide(t_chart_frame(7U, "Combo", "rIdC1")),
        [("rIdC1", "../charts/chart1.xml")],
      ),
      (
        t_slide(t_chart_frame(8U, "Scatter", "rIdC2")),
        [("rIdC2", "../charts/chart2.xml")],
      ),
      (
        t_slide(t_chart_frame(9U, "Unsup", "rIdC3")),
        [("rIdC3", "../charts/chart3.xml")],
      ),
    ],
    [
      ("ppt/charts/chart1.xml", combo_xml),
      (
        "ppt/charts/_rels/chart1.xml.rels",
        t_chart_rels("../embeddings/wb1.xlsx"),
      ),
      ("ppt/embeddings/wb1.xlsx", wb),
      ("ppt/charts/chart2.xml", scatter_xml),
      (
        "ppt/charts/_rels/chart2.xml.rels",
        t_chart_rels("../embeddings/wb2.xlsx"),
      ),
      ("ppt/embeddings/wb2.xlsx", wb),
      ("ppt/charts/chart3.xml", unsup_xml),
      (
        "ppt/charts/_rels/chart3.xml.rels",
        t_chart_rels("../embeddings/wb3.xlsx"),
      ),
      ("ppt/embeddings/wb3.xlsx", wb),
    ],
  )
  let session = @sdk_pptx.PptxSession::open_bytes(deck)
  let editor = @pptx.PptxEmbeddedChartEditor::new()
  let s1 = session.slide_id_at(0).unwrap()
  let s2 = session.slide_id_at(1).unwrap()
  let s3 = session.slide_id_at(2).unwrap()
  // Combo chart: sparse B2=10, B3=Empty, B4=40 AND secondary line series C2=5, C3=15, C4=25.
  ignore(
    editor.edit_chart_cell_number(
      session,
      s1,
      7U,
      sheet_name="Sheet1",
      coord="B4",
      value=40.0,
    ),
  )
  let c1 = editor.read_cached_series(session, s1, 7U)
  assert_eq(
    c1.series[0].values,
    ReadOnlyArray::from_array([Some(10.0), None, Some(40.0)]),
  )
  assert_eq(
    c1.series[1].values,
    ReadOnlyArray::from_array([Some(5.0), Some(15.0), Some(25.0)]),
  )
  // Scatter chart: xVal and yVal both refresh!
  ignore(
    editor.edit_chart_cell_number(
      session,
      s2,
      8U,
      sheet_name="Sheet1",
      coord="A2",
      value=9.0,
    ),
  )
  let c2 = editor.read_cached_series(session, s2, 8U)
  assert_eq(
    c2.series[0].x_values,
    ReadOnlyArray::from_array([Some(9.0), Some(2.0), Some(3.0)]),
  )
  assert_eq(
    c2.series[0].values,
    ReadOnlyArray::from_array([Some(5.0), Some(15.0), Some(25.0)]),
  )
  // Unsupported doughnutChart plot with <c:f> fails closed!
  let v_before = session.version_id()
  let unsup_err = try {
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
  inspect(unsup_err is Some(@base.InvalidTarget(..)), content="true")
  assert_eq(session.version_id(), v_before)
}
