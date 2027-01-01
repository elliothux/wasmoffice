///|
/// End-to-end P58.3C XLSX calculation, chart `<c:numCache>`, `<calcPr>`,
/// `Manual`/`Automatic` save, undo/redo, and G07 mutation detection tests.

///|
fn make_calc_xlsx(
  sheet1_xml : String,
  sheet2_xml~ : String = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>999</v></c></row></sheetData></worksheet>",
  chart1_xml~ : String? = None,
  calc_pr_xml~ : String = "",
  workbook_ext_xml~ : String = "",
  sst_xml~ : String? = None,
) -> (Bytes, Bytes) raise @base.CoreError {
  let chart_override = match chart1_xml {
    Some(_) =>
      "<Override PartName=\"/xl/charts/chart1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.drawingml.chart+xml\"/>"
    None => ""
  }
  let sst_override = match sst_xml {
    Some(_) =>
      "<Override PartName=\"/xl/sharedStrings.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sharedStrings+xml\"/>"
    None => ""
  }
  let sst_rel = match sst_xml {
    Some(_) =>
      "<Relationship Id=\"rId3\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/sharedStrings\" Target=\"sharedStrings.xml\"/>"
    None => ""
  }
  let ct = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/worksheets/sheet2.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>\{sst_override}\{chart_override}</Types>"
  let root_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"
  let wb = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"Data\" sheetId=\"1\" r:id=\"rId1\"/><sheet name=\"Notes\" sheetId=\"2\" r:id=\"rId2\"/></sheets>\{calc_pr_xml}\{workbook_ext_xml}</workbook>"
  let wb_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/><Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet2.xml\"/>\{sst_rel}</Relationships>"
  let sheet2_bytes = @utf8.encode(sheet2_xml)
  let entries : Array[(String, Bytes)] = [
    ("[Content_Types].xml", @utf8.encode(ct)),
    ("_rels/.rels", @utf8.encode(root_rels)),
    ("xl/workbook.xml", @utf8.encode(wb)),
    ("xl/_rels/workbook.xml.rels", @utf8.encode(wb_rels)),
    ("xl/worksheets/sheet1.xml", @utf8.encode(sheet1_xml)),
    ("xl/worksheets/sheet2.xml", sheet2_bytes),
  ]
  if sst_xml is Some(sst) {
    entries.push(("xl/sharedStrings.xml", @utf8.encode(sst)))
  }
  if chart1_xml is Some(chart) {
    entries.push(("xl/charts/chart1.xml", @utf8.encode(chart)))
  }
  (make_zip(entries), sheet2_bytes)
}

///|
fn replace_zip_entry_text(
  zip : Bytes,
  target_name : String,
  old_sub : String,
  new_sub : String,
) -> Bytes raise @base.CoreError {
  let src = @archive.ByteSource::from_bytes(zip)
  let arch = @archive.ZipArchive::open(src)
  let entries : Array[(String, Bytes)] = []
  let mut replaced = false
  for name in arch.entry_names() {
    let raw = arch.read_entry(name)
    if name == target_name {
      let text = @xml.XmlDocument::parse_bytes(raw).source()
      match text.find(old_sub) {
        Some(idx) => {
          let mutated = text[:idx].to_owned() +
            new_sub +
            text[idx + old_sub.length():].to_owned()
          entries.push((name, @utf8.encode(mutated)))
          replaced = true
        }
        None =>
          raise @base.InvalidTarget(
            reason="mutation substring not found in \{target_name}: \{old_sub}",
          )
      }
    } else {
      entries.push((name, raw))
    }
  }
  guard replaced else {
    raise @base.InvalidTarget(reason="entry not found: \{target_name}")
  }
  make_zip(entries)
}

///|
test "P58.3C 1: Kulisch34 [1e16, -1e16, 1] exact SUM round-trips through XLSX save and reopen" {
  let sheet1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><dimension ref=\"A1:B3\"/><sheetData><row r=\"1\"><c r=\"A1\"><v>0</v></c><c r=\"B1\"><f>SUM(A1:A3)</f><v>0</v></c></row><row r=\"2\"><c r=\"A2\"><v>0</v></c></row><row r=\"3\"><c r=\"A3\"><v>0</v></c></row></sheetData></worksheet>"
  let (zip, sheet2_bytes) = make_calc_xlsx(sheet1)
  let session = @xlsx.XlsxSession::open_bytes(
    zip,
    calc_mode=@formula.CalcMode::Automatic,
  )
  assert_eq(session.calc_mode(), Some(@formula.CalcMode::Automatic))
  session.set_cell_number("Data", "A1", 1.0e16)
  session.set_cell_number("Data", "A2", -1.0e16)
  session.set_cell_number("Data", "A3", 1.0)
  assert_eq(session.get_cell("Data", "B1").value, @store.CellValue::Number(1.0))
  assert_eq(session.verify_calc_oracle(), [])
  let saved = session
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  assert_eq(read_zip_entry(saved, "xl/worksheets/sheet2.xml"), sheet2_bytes)
  let out_sheet1 = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved, "xl/worksheets/sheet1.xml"),
  ).source()
  assert_true(out_sheet1.contains("<f>SUM(A1:A3)</f><v>1</v>"))
  // Verify raw cached XML value without calculation mode.
  let reopened_raw = @xlsx.XlsxSession::open_bytes(saved)
  assert_eq(
    reopened_raw.get_cell("Data", "B1").value,
    @store.CellValue::Number(1.0),
  )
  // Verify calculation-mode reopen agrees with raw cache.
  let reopened_calc = @xlsx.XlsxSession::open_bytes(
    saved,
    calc_mode=@formula.CalcMode::Automatic,
  )
  assert_eq(
    reopened_calc.get_cell("Data", "B1").value,
    @store.CellValue::Number(1.0),
  )
  assert_eq(reopened_calc.verify_calc_oracle(), [])
  // Also verify direct save_with_calc after CalcWorkbook::insert_rows.
  let container = @spxlsx.XlsxContainer::open_bytes(zip)
  let hydrated = container.build_calc_workbook(
    container.initial_state(),
    calc_mode=@formula.CalcMode::Automatic,
  )
  hydrated.workbook.set_value(
    "Data",
    @store.CellCoord::parse_a1("A1"),
    @store.CellValue::Number(1.0e16),
  )
  hydrated.workbook.set_value(
    "Data",
    @store.CellCoord::parse_a1("A2"),
    @store.CellValue::Number(-1.0e16),
  )
  hydrated.workbook.set_value(
    "Data",
    @store.CellCoord::parse_a1("A3"),
    @store.CellValue::Number(1.0),
  )
  hydrated.workbook.insert_rows("Data", 2, 1)
  assert_eq(
    hydrated.workbook.get_value("Data", @store.CellCoord::parse_a1("B1")),
    @store.CellValue::Number(1.0),
  )
  let (shifted_bytes, _) = container.save_with_calc(
    container.initial_state(),
    hydrated,
  )
  let re_shifted = @xlsx.XlsxSession::open_bytes(shifted_bytes)
  assert_eq(
    re_shifted.get_cell("Data", "B1").value,
    @store.CellValue::Number(1.0),
  )
  assert_eq(re_shifted.get_cell("Data", "B1").formula_expr, Some("SUM(A1:A4)"))
  assert_eq(
    re_shifted.get_cell("Data", "A4").value,
    @store.CellValue::Number(1.0),
  )
}

///|
test "P58.3C 2: Automatic mode syncs formula <v>, chart <c:numCache> (Transitional & Strict), and text/bool/error caches" {
  let sheet1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c><c r=\"B1\"><f>SUM(A1:A2)</f><v>30</v></c><c r=\"D1\"><f>B1*2</f><v>60</v></c></row><row r=\"2\"><c r=\"A2\"><v>20</v></c><c r=\"B2\"><f>A2*3</f><v>60</v></c></row></sheetData></worksheet>"
  let chart1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><c:chartSpace xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\"><c:chart><c:plotArea><c:barChart><c:ser><c:val><c:numRef><c:f>Data!$B$1:$B$2</c:f><c:numCache><c:formatCode>#,##0</c:formatCode><c:ptCount val=\"2\"/><c:pt idx=\"0\"><c:v>30</c:v></c:pt><c:pt idx=\"1\"><c:v>60</c:v></c:pt></c:numCache></c:numRef></c:val><c:xVal><c:numRef><c:f>Data!$A$1:$A$2</c:f></c:numRef></c:xVal></c:ser></c:barChart></c:plotArea></c:chart></c:chartSpace>"
  let (zip, sheet2_bytes) = make_calc_xlsx(sheet1, chart1_xml=Some(chart1))
  let session = @xlsx.XlsxSession::open_bytes(
    zip,
    calc_mode=@formula.CalcMode::Automatic,
  )
  session.set_cell_number("Data", "A1", 25.0)
  assert_eq(
    session.get_cell("Data", "B1").value,
    @store.CellValue::Number(45.0),
  )
  assert_eq(
    session.get_cell("Data", "D1").value,
    @store.CellValue::Number(90.0),
  )
  assert_eq(
    session.chart_series_values("xl/charts/chart1.xml", 0),
    ReadOnlyArray::from_array([
      @store.CellValue::Number(45.0),
      @store.CellValue::Number(60.0),
    ]),
  )
  assert_eq(
    session.chart_series_values("xl/charts/chart1.xml", 1),
    ReadOnlyArray::from_array([
      @store.CellValue::Number(25.0),
      @store.CellValue::Number(20.0),
    ]),
  )
  session.set_cell_formula("Data", "E1", "=CONCAT(\"sum=\", B1)")
  session.set_cell_formula("Data", "E2", "=D1>80")
  session.set_cell_formula("Data", "E3", "=1/0")
  let saved = session
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  assert_eq(session.verify_saved_bytes_oracle(saved), [])
  assert_eq(read_zip_entry(saved, "xl/worksheets/sheet2.xml"), sheet2_bytes)
  let out_sheet1 = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved, "xl/worksheets/sheet1.xml"),
  ).source()
  assert_true(out_sheet1.contains("<c r=\"B1\"><f>SUM(A1:A2)</f><v>45</v></c>"))
  assert_true(out_sheet1.contains("<c r=\"D1\"><f>B1*2</f><v>90</v></c>"))
  assert_true(
    out_sheet1.contains(
      "<c r=\"E1\" t=\"str\"><f>CONCAT(\"sum=\", B1)</f><v>sum=45</v></c>",
    ),
  )
  assert_true(
    out_sheet1.contains("<c r=\"E2\" t=\"b\"><f>D1&gt;80</f><v>1</v></c>"),
  )
  assert_true(
    out_sheet1.contains("<c r=\"E3\" t=\"e\"><f>1/0</f><v>#DIV/0!</v></c>"),
  )
  let out_chart = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved, "xl/charts/chart1.xml"),
  ).source()
  assert_true(
    out_chart.contains(
      "<c:numCache><c:formatCode>#,##0</c:formatCode><c:ptCount val=\"2\"/><c:pt idx=\"0\"><c:v>45</c:v></c:pt><c:pt idx=\"1\"><c:v>60</c:v></c:pt></c:numCache>",
    ),
  )
  assert_true(
    out_chart.contains(
      "<c:f>Data!$A$1:$A$2</c:f><c:numCache><c:ptCount val=\"2\"/><c:pt idx=\"0\"><c:v>25</c:v></c:pt><c:pt idx=\"1\"><c:v>20</c:v></c:pt></c:numCache>",
    ),
  )
  let re = @xlsx.XlsxSession::open_bytes(saved)
  assert_eq(re.get_cell("Data", "B1").value, @store.CellValue::Number(45.0))
  assert_eq(re.get_cell("Data", "D1").value, @store.CellValue::Number(90.0))
  assert_eq(re.get_cell("Data", "E1").value, @store.CellValue::Text("sum=45"))
  assert_eq(re.get_cell("Data", "E2").value, @store.CellValue::Bool(true))
  assert_eq(re.get_cell("Data", "E3").value, @store.CellValue::Error("#DIV/0!"))

  // Strict OOXML chart namespace preserves Strict URI on updated <c:numCache>.
  let strict_chart = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><c:chartSpace xmlns:c=\"http://purl.oclc.org/ooxml/drawingml/chart\"><c:chart><c:plotArea><c:barChart><c:ser><c:val><c:numRef><c:f>Data!$B$1:$B$2</c:f><c:numCache><c:ptCount val=\"2\"/><c:pt idx=\"0\"><c:v>30</c:v></c:pt><c:pt idx=\"1\"><c:v>60</c:v></c:pt></c:numCache></c:numRef></c:val></c:ser></c:barChart></c:plotArea></c:chart></c:chartSpace>"
  let (strict_zip, _) = make_calc_xlsx(sheet1, chart1_xml=Some(strict_chart))
  let strict_session = @xlsx.XlsxSession::open_bytes(
    strict_zip,
    calc_mode=@formula.CalcMode::Automatic,
  )
  strict_session.set_cell_number("Data", "A1", 100.0)
  let strict_saved = strict_session
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let strict_chart_out = @xml.XmlDocument::parse_bytes(
    read_zip_entry(strict_saved, "xl/charts/chart1.xml"),
  ).source()
  assert_true(
    strict_chart_out.contains("http://purl.oclc.org/ooxml/drawingml/chart"),
  )
  assert_true(
    strict_chart_out.contains(
      "<c:numCache><c:ptCount val=\"2\"/><c:pt idx=\"0\"><c:v>120</c:v></c:pt><c:pt idx=\"1\"><c:v>60</c:v></c:pt></c:numCache>",
    ),
  )
}

///|
test "P58.3C 3: Manual -> Automatic -> Manual omits/restores <v>, <c:numCache>, and fullCalcOnLoad" {
  let sheet1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c><c r=\"B1\"><f>SUM(A1:A2)</f><v>30</v></c><c r=\"D1\"><f>B1*2</f><v>60</v></c><c r=\"E1\"><f>5+5</f><v>10</v></c></row><row r=\"2\"><c r=\"A2\"><v>20</v></c><c r=\"B2\"><f>A2*3</f><v>60</v></c></row></sheetData></worksheet>"
  let chart1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><c:chartSpace xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\"><c:chart><c:plotArea><c:barChart><c:ser><c:val><c:numRef><c:f>Data!$B$1:$B$2</c:f><c:numCache><c:ptCount val=\"2\"/><c:pt idx=\"0\"><c:v>30</c:v></c:pt><c:pt idx=\"1\"><c:v>60</c:v></c:pt></c:numCache></c:numRef></c:val></c:ser></c:barChart></c:plotArea></c:chart></c:chartSpace>"
  // Start with NO <calcPr> and an <extLst> to test schema-valid insertion before <extLst>.
  let (zip, _) = make_calc_xlsx(
    sheet1,
    chart1_xml=Some(chart1),
    workbook_ext_xml="<extLst><ext uri=\"{WB}\"><x/></ext></extLst>",
  )
  let session = @xlsx.XlsxSession::open_bytes(
    zip,
    calc_mode=@formula.CalcMode::Automatic,
  )
  session.set_calc_mode(@formula.CalcMode::Manual)
  session.set_cell_number("Data", "A1", 50.0)
  let dirty = session.dirty_formula_coords("Data")
  assert_eq(dirty, [
    @store.CellCoord::parse_a1("B1"),
    @store.CellCoord::parse_a1("D1"),
  ])
  let saved_manual = session
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let m_sheet1 = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved_manual, "xl/worksheets/sheet1.xml"),
  ).source()
  assert_true(m_sheet1.contains("<c r=\"B1\"><f>SUM(A1:A2)</f></c>"))
  assert_true(m_sheet1.contains("<c r=\"D1\"><f>B1*2</f></c>"))
  assert_true(m_sheet1.contains("<c r=\"E1\"><f>5+5</f><v>10</v></c>"))
  let m_chart = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved_manual, "xl/charts/chart1.xml"),
  ).source()
  assert_true(m_chart.contains("<c:f>Data!$B$1:$B$2</c:f>"))
  assert_true(!m_chart.contains("numCache"))
  let m_wb = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved_manual, "xl/workbook.xml"),
  ).source()
  assert_true(m_wb.contains("<calcPr fullCalcOnLoad=\"1\"/><extLst>"))

  // Switch back to Automatic, recalculate, save -> caches restored & fullCalcOnLoad="0".
  session.set_calc_mode(@formula.CalcMode::Automatic)
  ignore(session.recalculate())
  assert_eq(session.dirty_formula_coords("Data"), [])
  assert_eq(session.verify_calc_oracle(), [])
  let saved_auto = session
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  assert_eq(session.verify_saved_bytes_oracle(saved_auto), [])
  let a_sheet1 = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved_auto, "xl/worksheets/sheet1.xml"),
  ).source()
  assert_true(a_sheet1.contains("<c r=\"B1\"><f>SUM(A1:A2)</f><v>70</v></c>"))
  assert_true(a_sheet1.contains("<c r=\"D1\"><f>B1*2</f><v>140</v></c>"))
  let a_chart = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved_auto, "xl/charts/chart1.xml"),
  ).source()
  assert_true(
    a_chart.contains(
      "<c:numCache><c:ptCount val=\"2\"/><c:pt idx=\"0\"><c:v>70</c:v></c:pt><c:pt idx=\"1\"><c:v>60</c:v></c:pt></c:numCache>",
    ),
  )
  let a_wb = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved_auto, "xl/workbook.xml"),
  ).source()
  assert_true(!a_wb.contains("fullCalcOnLoad=\"1\""))
  assert_true(a_wb.contains("fullCalcOnLoad=\"0\""))

  // Switch back to Manual again -> omits <v>, <c:numCache>, sets fullCalcOnLoad="1".
  session.set_calc_mode(@formula.CalcMode::Manual)
  session.set_cell_number("Data", "A1", 100.0)
  let saved_manual2 = session
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let m2_sheet1 = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved_manual2, "xl/worksheets/sheet1.xml"),
  ).source()
  assert_true(m2_sheet1.contains("<c r=\"B1\"><f>SUM(A1:A2)</f></c>"))
  assert_true(m2_sheet1.contains("<c r=\"D1\"><f>B1*2</f></c>"))
  let m2_chart = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved_manual2, "xl/charts/chart1.xml"),
  ).source()
  assert_true(!m2_chart.contains("numCache"))
  let m2_wb = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved_manual2, "xl/workbook.xml"),
  ).source()
  assert_true(m2_wb.contains("fullCalcOnLoad=\"1\""))

  // Reopen Manual-saved archive in Automatic mode and verify fullCalcOnLoad clears to "0".
  let re_auto = @xlsx.XlsxSession::open_bytes(
    saved_manual2,
    calc_mode=@formula.CalcMode::Automatic,
  )
  assert_eq(
    re_auto.get_cell("Data", "B1").value,
    @store.CellValue::Number(120.0),
  )
  assert_eq(
    re_auto.get_cell("Data", "D1").value,
    @store.CellValue::Number(240.0),
  )
  let re_saved = re_auto
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let re_sheet1 = @xml.XmlDocument::parse_bytes(
    read_zip_entry(re_saved, "xl/worksheets/sheet1.xml"),
  ).source()
  assert_true(re_sheet1.contains("<c r=\"B1\"><f>SUM(A1:A2)</f><v>120</v></c>"))
  assert_true(re_sheet1.contains("<c r=\"D1\"><f>B1*2</f><v>240</v></c>"))
  let re_chart = @xml.XmlDocument::parse_bytes(
    read_zip_entry(re_saved, "xl/charts/chart1.xml"),
  ).source()
  assert_true(
    re_chart.contains(
      "<c:numCache><c:ptCount val=\"2\"/><c:pt idx=\"0\"><c:v>120</c:v></c:pt><c:pt idx=\"1\"><c:v>60</c:v></c:pt></c:numCache>",
    ),
  )
  let re_wb = @xml.XmlDocument::parse_bytes(
    read_zip_entry(re_saved, "xl/workbook.xml"),
  ).source()
  assert_true(re_wb.contains("fullCalcOnLoad=\"0\""))
  assert_eq(re_auto.verify_saved_bytes_oracle(re_saved), [])
}

///|
test "P58.3C 4: G07 mutation detection catches stale D1 <v> in saved XLSX output" {
  let sheet1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c><c r=\"B1\"><f>SUM(A1:A2)</f><v>30</v></c><c r=\"D1\"><f>B1*2</f><v>60</v></c></row><row r=\"2\"><c r=\"A2\"><v>20</v></c></row></sheetData></worksheet>"
  let (zip, _) = make_calc_xlsx(sheet1)
  let session = @xlsx.XlsxSession::open_bytes(
    zip,
    calc_mode=@formula.CalcMode::Automatic,
  )
  session.set_cell_number("Data", "A1", 50.0)
  let saved = session
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  assert_eq(session.verify_saved_bytes_oracle(saved), [])
  // Inject fault: simulate skipped D1 recalc by restoring stale <v>60</v>.
  let mutated = replace_zip_entry_text(
    saved, "xl/worksheets/sheet1.xml", "<c r=\"D1\"><f>B1*2</f><v>140</v></c>", "<c r=\"D1\"><f>B1*2</f><v>60</v></c>",
  )
  let mismatches = session.verify_saved_bytes_oracle(mutated)
  assert_eq(mismatches.length(), 1)
  assert_eq(mismatches[0].sheet_name, "Data")
  assert_eq(mismatches[0].coord, @store.CellCoord::parse_a1("D1"))
  assert_eq(mismatches[0].actual, @store.CellValue::Number(60.0))
  assert_eq(mismatches[0].expected, @store.CellValue::Number(140.0))
}

///|
test "P58.3C 5: FORMULATEXT & SEQUENCE round-trip, undo/redo, dirty state, and P58.2 backward compat" {
  let sheet1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c><c r=\"B1\"><f>SUM(A1:A2)</f><v>30</v></c></row><row r=\"2\"><c r=\"A2\"><v>20</v></c></row></sheetData></worksheet>"
  let chart1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><c:chartSpace xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\"><c:chart><c:plotArea><c:barChart><c:ser><c:val><c:numRef><c:f>Data!$A$1:$A$2</c:f></c:numRef></c:val></c:ser></c:barChart></c:plotArea></c:chart></c:chartSpace>"
  let (zip, _) = make_calc_xlsx(sheet1, chart1_xml=Some(chart1))

  // Default open_bytes (calc_mode=None) preserves P58.2 guards!
  let legacy = @xlsx.XlsxSession::open_bytes(zip)
  assert_eq(legacy.calc_mode(), None)
  let mut saw_guard = false
  legacy.set_cell_number("Data", "A1", 99.0) catch {
    @base.ResourceViolation(reason~, ..) =>
      saw_guard = reason.contains("formula_recalc_not_delivered") ||
        reason.contains("derived_cache_recalc_not_delivered")
    _ => ()
  }
  assert_true(saw_guard)

  // Opt-in enable_calculation activates P58.3C cleanly.
  let session = @xlsx.XlsxSession::open_bytes(zip)
  session.enable_calculation(mode=@formula.CalcMode::Automatic)
  assert_true(!session.is_dirty())
  session.set_cell_formula("Data", "E1", "=FORMULATEXT(B1)")
  session.set_cell_formula("Data", "F1", "=SEQUENCE(3, 1, 10, 5)")
  assert_true(session.is_dirty())
  assert_eq(
    session.get_cell("Data", "E1").value,
    @store.CellValue::Text("=SUM(A1:A2)"),
  )
  assert_eq(
    session.get_cell("Data", "F1").value,
    @store.CellValue::Number(10.0),
  )
  assert_eq(
    session.get_cell("Data", "F2").value,
    @store.CellValue::Number(15.0),
  )
  assert_eq(
    session.get_cell("Data", "F3").value,
    @store.CellValue::Number(20.0),
  )
  assert_eq(session.verify_calc_oracle(), [])
  let saved1 = session
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let s1_xml = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved1, "xl/worksheets/sheet1.xml"),
  ).source()
  assert_true(
    s1_xml.contains(
      "<c r=\"E1\" t=\"str\"><f>FORMULATEXT(B1)</f><v>=SUM(A1:A2)</v></c>",
    ),
  )
  let re1 = @xlsx.XlsxSession::open_bytes(saved1)
  assert_eq(
    re1.get_cell("Data", "E1").value,
    @store.CellValue::Text("=SUM(A1:A2)"),
  )
  assert_eq(re1.get_cell("Data", "F1").value, @store.CellValue::Number(10.0))
  assert_eq(re1.get_cell("Data", "F2").value, @store.CellValue::Number(15.0))
  assert_eq(re1.get_cell("Data", "F3").value, @store.CellValue::Number(20.0))

  // Shrink SEQUENCE spill and verify undo/redo + clean save clearing stale F3.
  session.set_cell_formula("Data", "F1", "=SEQUENCE(2, 1, 10, 5)")
  assert_eq(session.get_cell("Data", "F3").value, @store.CellValue::Empty)
  let saved2 = session
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let re2 = @xlsx.XlsxSession::open_bytes(saved2)
  assert_eq(re2.get_cell("Data", "F3").value, @store.CellValue::Empty)

  assert_true(session.undo())
  assert_eq(
    session.get_cell("Data", "F3").value,
    @store.CellValue::Number(20.0),
  )
  assert_true(session.redo())
  assert_eq(session.get_cell("Data", "F3").value, @store.CellValue::Empty)

  // Invalid formula leaves session unchanged.
  let mut saw_invalid = false
  session.set_cell_formula("Data", "G1", "=SUM((") catch {
    @base.InvalidTarget(..) => saw_invalid = true
    _ => ()
  }
  assert_true(saw_invalid)
  assert_eq(session.get_cell("Data", "G1").value, @store.CellValue::Empty)

  // Undo all edits back to clean initial state.
  assert_true(session.undo())
  assert_true(session.undo())
  assert_true(session.undo())
  assert_true(!session.is_dirty())
  assert_eq(session.verify_calc_oracle(), [])
}
