///|
/// P58.3 Round 4 regression tests for:
/// - P0-01: row/column capacity, bounds, int32 overflow, and save integrity guards
/// - P0-02: strict allowlist-based XLSX structural capability policy and stale `<dimension>` removal

///|
fn make_r4_xlsx(
  sheet1_xml : String,
  sheet2_xml~ : String = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>999</v></c></row></sheetData></worksheet>",
  defined_names_xml~ : String = "",
  sheet1_rels_xml~ : String? = None,
  extra_overrides~ : String = "",
  extra_parts~ : Array[(String, Bytes)] = [],
) -> Bytes raise @base.CoreError {
  let ct = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/worksheets/sheet2.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>\{extra_overrides}</Types>"
  let root_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"
  let wb = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"Data\" sheetId=\"1\" r:id=\"rId1\"/><sheet name=\"Notes\" sheetId=\"2\" r:id=\"rId2\"/></sheets>\{defined_names_xml}</workbook>"
  let wb_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/><Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet2.xml\"/></Relationships>"
  let entries : Array[(String, Bytes)] = [
    ("[Content_Types].xml", @utf8.encode(ct)),
    ("_rels/.rels", @utf8.encode(root_rels)),
    ("xl/workbook.xml", @utf8.encode(wb)),
    ("xl/_rels/workbook.xml.rels", @utf8.encode(wb_rels)),
    ("xl/worksheets/sheet1.xml", @utf8.encode(sheet1_xml)),
    ("xl/worksheets/sheet2.xml", @utf8.encode(sheet2_xml)),
  ]
  if sheet1_rels_xml is Some(rels) {
    entries.push(("xl/worksheets/_rels/sheet1.xml.rels", @utf8.encode(rels)))
  }
  for ep in extra_parts {
    entries.push(ep)
  }
  make_zip(entries)
}

///|
fn is_capacity_overflow_err(f : () -> Unit raise @base.CoreError) -> Bool {
  let mut matched = false
  f() catch {
    @base.ResourceViolation(reason~, ..) =>
      matched = reason.contains("sheet_capacity_overflow")
    _ => ()
  }
  matched
}

///|
fn is_policy_reject_err(f : () -> Unit raise @base.CoreError) -> Bool {
  let mut matched = false
  f() catch {
    @base.UnsupportedConstruct(reason~) =>
      matched = reason.contains("unsupported_structural_migration")
    _ => ()
  }
  matched
}

///|
fn is_invalid_bounds_err(f : () -> Unit raise @base.CoreError) -> Bool {
  let mut matched = false
  f() catch {
    @base.InvalidTarget(..) => matched = true
    _ => ()
  }
  matched
}

///|
test "R4 P0-01A: A1048576=17 rejects insert_rows pre-commit in plain and calc modes" {
  let sheet1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1048576\"><c r=\"A1048576\"><v>17</v></c></row></sheetData></worksheet>"
  let zip = make_r4_xlsx(sheet1)
  // Plain mode.
  let sp = XlsxSession::open_bytes(zip)
  let vp = sp.version_id()
  assert_true(is_capacity_overflow_err(() => sp.insert_rows("Data", 1, 1)))
  assert_true(!sp.is_dirty())
  assert_eq(sp.version_id(), vp)
  assert_eq(
    sp.get_cell("Data", "A1048576").value,
    @store.CellValue::Number(17.0),
  )
  sp.close()
  // Calc mode.
  let sc = XlsxSession::open_bytes(zip, calc_mode=@formula.CalcMode::Automatic)
  let vc = sc.version_id()
  assert_true(is_capacity_overflow_err(() => sc.insert_rows("Data", 1, 1)))
  assert_true(!sc.is_dirty())
  assert_eq(sc.version_id(), vc)
  assert_eq(
    sc.get_cell("Data", "A1048576").value,
    @store.CellValue::Number(17.0),
  )
  sc.close()
}

///|
test "R4 P0-01B: XFD1=17 rejects insert_cols pre-commit in plain and calc modes" {
  let sheet1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"XFD1\"><v>17</v></c></row></sheetData></worksheet>"
  let zip = make_r4_xlsx(sheet1)
  // Plain mode.
  let sp = XlsxSession::open_bytes(zip)
  let vp = sp.version_id()
  assert_true(is_capacity_overflow_err(() => sp.insert_cols("Data", 1, 1)))
  assert_true(!sp.is_dirty())
  assert_eq(sp.version_id(), vp)
  assert_eq(sp.get_cell("Data", "XFD1").value, @store.CellValue::Number(17.0))
  sp.close()
  // Calc mode.
  let sc = XlsxSession::open_bytes(zip, calc_mode=@formula.CalcMode::Automatic)
  let vc = sc.version_id()
  assert_true(is_capacity_overflow_err(() => sc.insert_cols("Data", 1, 1)))
  assert_true(!sc.is_dirty())
  assert_eq(sc.version_id(), vc)
  assert_eq(sc.get_cell("Data", "XFD1").value, @store.CellValue::Number(17.0))
  sc.close()
}

///|
test "R4 P0-01C: A1048575=17 allows first insert_rows, rejects second, and undoes cleanly" {
  let sheet1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1048575\"><c r=\"A1048575\"><v>17</v></c></row></sheetData></worksheet>"
  let zip = make_r4_xlsx(sheet1)
  let s = XlsxSession::open_bytes(zip, calc_mode=@formula.CalcMode::Automatic)
  s.insert_rows("Data", 1, 1)
  assert_eq(s.get_cell("Data", "A1048575").value, @store.CellValue::Empty)
  assert_eq(
    s.get_cell("Data", "A1048576").value,
    @store.CellValue::Number(17.0),
  )
  let saved = s
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  assert_eq(s.verify_saved_bytes_oracle(saved), [])
  let re = XlsxSession::open_bytes(saved)
  assert_eq(
    re.get_cell("Data", "A1048576").value,
    @store.CellValue::Number(17.0),
  )
  re.close()
  // Second insert would eject A1048576.
  let v_after_first = s.version_id()
  assert_true(is_capacity_overflow_err(() => s.insert_rows("Data", 1, 1)))
  assert_eq(s.version_id(), v_after_first)
  assert_eq(
    s.get_cell("Data", "A1048576").value,
    @store.CellValue::Number(17.0),
  )
  // Undo restores A1048575=17 and clean state.
  assert_true(s.undo())
  assert_true(!s.is_dirty())
  assert_eq(
    s.get_cell("Data", "A1048575").value,
    @store.CellValue::Number(17.0),
  )
  assert_eq(s.get_cell("Data", "A1048576").value, @store.CellValue::Empty)
  s.close()
}

///|
test "R4 P0-01D: spill, merge, chart, and int32 overflow capacity guards" {
  // 1. Dynamic-array spill onto F1048576 blocks insert_rows.
  let spill_sheet = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1048575\"><c r=\"F1048575\"><f>SEQUENCE(2,1)</f><v>1</v></c></row></sheetData></worksheet>"
  let spill_zip = make_r4_xlsx(spill_sheet)
  let ss = XlsxSession::open_bytes(
    spill_zip,
    calc_mode=@formula.CalcMode::Automatic,
  )
  assert_eq(
    ss.get_cell("Data", "F1048576").value,
    @store.CellValue::Number(2.0),
  )
  assert_true(is_capacity_overflow_err(() => ss.insert_rows("Data", 1, 1)))
  assert_true(!ss.is_dirty())
  ss.close()

  // 2. Merge A1048575:A1048576 blocks insert_rows.
  let merge_sheet = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c></row></sheetData><mergeCells count=\"1\"><mergeCell ref=\"A1048575:A1048576\"/></mergeCells></worksheet>"
  let merge_zip = make_r4_xlsx(merge_sheet)
  let ms = XlsxSession::open_bytes(merge_zip)
  assert_true(is_capacity_overflow_err(() => ms.insert_rows("Data", 1, 1)))
  assert_true(!ms.is_dirty())
  ms.close()

  // 3. Chart Data!$A$1048575:$A$1048576 blocks insert_rows in calc mode.
  let chart_sheet = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c></row></sheetData></worksheet>"
  let chart_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><c:chartSpace xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\"><c:chart><c:plotArea><c:barChart><c:ser><c:val><c:numRef><c:f>Data!$A$1048575:$A$1048576</c:f></c:numRef></c:val></c:ser></c:barChart></c:plotArea></c:chart></c:chartSpace>"
  let (chart_zip, _) = make_calc_xlsx(chart_sheet, chart1_xml=Some(chart_xml))
  let cs = XlsxSession::open_bytes(
    chart_zip,
    calc_mode=@formula.CalcMode::Automatic,
  )
  assert_true(is_capacity_overflow_err(() => cs.insert_rows("Data", 1, 1)))
  assert_true(!cs.is_dirty())
  cs.close()

  // 4. Int32 overflow / out-of-bounds edit counts rejected cleanly.
  let bs = XlsxSession::open_bytes(merge_zip)
  assert_true(
    is_invalid_bounds_err(() => bs.insert_rows("Data", 1, 2000000000)),
  )
  assert_true(is_invalid_bounds_err(() => bs.delete_rows("Data", 1048576, 2)))
  assert_true(
    is_invalid_bounds_err(() => bs.move_rows("Data", 1048575, 2, 1048576)),
  )
  assert_true(
    is_invalid_bounds_err(() => bs.insert_cols("Data", 1, 2000000000)),
  )
  assert_true(is_invalid_bounds_err(() => bs.delete_cols("Data", 16384, 2)))
  assert_true(
    is_invalid_bounds_err(() => bs.move_cols("Data", 16383, 2, 16384)),
  )
  assert_true(!bs.is_dirty())
  bs.close()
}

///|
test "R4 P0-02A: comments + vmlDrawing / legacyDrawing rejected in plain and calc modes" {
  let sheet1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c></row></sheetData><legacyDrawing r:id=\"rId2\"/></worksheet>"
  let sheet1_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/comments\" Target=\"../comments1.xml\"/><Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/vmlDrawing\" Target=\"../drawings/vmlDrawing1.vml\"/></Relationships>"
  let comments_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><comments xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><authors><author>A</author></authors><commentList><comment ref=\"A1\" authorId=\"0\"><text><t>hi</t></text></comment></commentList></comments>"
  let vml_xml = "<xml/>"
  let zip = make_r4_xlsx(
    sheet1,
    sheet1_rels_xml=Some(sheet1_rels),
    extra_overrides="<Override PartName=\"/xl/comments1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.comments+xml\"/>",
    extra_parts=[
      ("xl/comments1.xml", @utf8.encode(comments_xml)),
      ("xl/drawings/vmlDrawing1.vml", @utf8.encode(vml_xml)),
    ],
  )
  let sp = XlsxSession::open_bytes(zip)
  assert_true(is_policy_reject_err(() => sp.insert_rows("Data", 1, 1)))
  assert_true(!sp.is_dirty())
  sp.close()
  let sc = XlsxSession::open_bytes(zip, calc_mode=@formula.CalcMode::Automatic)
  assert_true(is_policy_reject_err(() => sc.insert_rows("Data", 1, 1)))
  assert_true(!sc.is_dirty())
  sc.close()
}

///|
test "R4 P0-02B: hyperlinks rejected pre-commit in plain and calc modes" {
  let sheet1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c></row></sheetData><hyperlinks><hyperlink ref=\"A1\" location=\"B2\"/></hyperlinks></worksheet>"
  let zip = make_r4_xlsx(sheet1)
  let sp = XlsxSession::open_bytes(zip)
  assert_true(is_policy_reject_err(() => sp.insert_rows("Data", 1, 1)))
  assert_true(!sp.is_dirty())
  sp.close()
  let sc = XlsxSession::open_bytes(zip, calc_mode=@formula.CalcMode::Automatic)
  assert_true(is_policy_reject_err(() => sc.insert_rows("Data", 1, 1)))
  assert_true(!sc.is_dirty())
  sc.close()
}

///|
test "R4 P0-02C: row and col attribute allowlist respects affected axis and coordinate" {
  // Hidden row 1 blocks insert_rows at 1, allows insert_rows at 5, allows insert_cols at 1.
  let row_sheet = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\" hidden=\"1\"><c r=\"A1\"><v>10</v></c></row></sheetData></worksheet>"
  let row_zip = make_r4_xlsx(row_sheet)
  let sr1 = XlsxSession::open_bytes(row_zip)
  assert_true(is_policy_reject_err(() => sr1.insert_rows("Data", 1, 1)))
  assert_true(!sr1.is_dirty())
  sr1.insert_rows("Data", 5, 1)
  assert_true(sr1.is_dirty())
  sr1.close()
  let sr2 = XlsxSession::open_bytes(row_zip)
  sr2.insert_cols("Data", 1, 1)
  assert_eq(sr2.get_cell("Data", "B1").value, @store.CellValue::Number(10.0))
  sr2.close()

  // Hidden col 2 allows insert_rows at 1, blocks insert_cols at 1.
  let col_sheet = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><cols><col min=\"2\" max=\"2\" hidden=\"1\"/></cols><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c></row></sheetData></worksheet>"
  let col_zip = make_r4_xlsx(col_sheet)
  let sc1 = XlsxSession::open_bytes(col_zip)
  assert_true(is_policy_reject_err(() => sc1.insert_cols("Data", 1, 1)))
  assert_true(!sc1.is_dirty())
  sc1.insert_rows("Data", 1, 1)
  assert_eq(sc1.get_cell("Data", "A2").value, @store.CellValue::Number(10.0))
  sc1.close()
}

///|
test "R4 P0-02D: computable definedNames migrate on insert_rows; dynamic names rejected; scalar/other-sheet allowed" {
  let sheet1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c></row></sheetData></worksheet>"
  let migrate_zip = make_r4_xlsx(
    sheet1,
    defined_names_xml="<definedNames><definedName name=\"Target\">Data!$A$2</definedName></definedNames>",
  )
  let sm = XlsxSession::open_bytes(
    migrate_zip,
    calc_mode=@formula.CalcMode::Automatic,
  )
  sm.insert_rows("Data", 1, 1)
  let saved_m = sm
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let wb_xml_m = p58_8b_zip_text(saved_m, "xl/workbook.xml")
  assert_true(
    wb_xml_m.contains("<definedName name=\"Target\">Data!$A$3</definedName>"),
  )
  assert_true(sm.undo())
  let saved_u = sm
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let wb_xml_u = p58_8b_zip_text(saved_u, "xl/workbook.xml")
  assert_true(
    wb_xml_u.contains("<definedName name=\"Target\">Data!$A$2</definedName>"),
  )
  sm.close()

  let bad_zip = make_r4_xlsx(
    sheet1,
    defined_names_xml="<definedNames><definedName name=\"DynTarget\">OFFSET(Data!$A$2,1,0)</definedName></definedNames>",
  )
  let sp = XlsxSession::open_bytes(bad_zip)
  assert_true(is_policy_reject_err(() => sp.insert_rows("Data", 1, 1)))
  assert_true(!sp.is_dirty())
  sp.close()
  let sc = XlsxSession::open_bytes(
    bad_zip,
    calc_mode=@formula.CalcMode::Automatic,
  )
  assert_true(is_policy_reject_err(() => sc.insert_rows("Data", 1, 1)))
  assert_true(!sc.is_dirty())
  sc.close()

  let ok_zip = make_r4_xlsx(
    sheet1,
    defined_names_xml="<definedNames><definedName name=\"Const\">42</definedName><definedName name=\"Other\">Notes!$A$1</definedName></definedNames>",
  )
  let ok_s = XlsxSession::open_bytes(
    ok_zip,
    calc_mode=@formula.CalcMode::Automatic,
  )
  ok_s.insert_rows("Data", 1, 1)
  assert_eq(ok_s.get_cell("Data", "A2").value, @store.CellValue::Number(10.0))
  ok_s.close()
}

///|
test "R4 P0-02E: extLst rejected; chart-only drawing allowed in calc mode; picture drawing rejected" {
  // 1. Unknown worksheet extension <extLst> / <x14:sparklineGroups> rejected.
  let ext_sheet = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c></row></sheetData><extLst><ext uri=\"{05C60535-1F16-4fd2-B633-F4F36F0B64E0}\" xmlns:x14=\"http://schemas.microsoft.com/office/spreadsheetml/2009/9/main\"><x14:sparklineGroups/></ext></extLst></worksheet>"
  let ext_zip = make_r4_xlsx(ext_sheet)
  let es = XlsxSession::open_bytes(ext_zip)
  assert_true(is_policy_reject_err(() => es.insert_rows("Data", 1, 1)))
  assert_true(!es.is_dirty())
  es.close()

  // 2. Real chart drawing succeeds in calc mode, shifts merge & chart ref, passes oracle.
  let chart_sheet = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c><c r=\"C1\"><v>5</v></c></row><row r=\"2\"><c r=\"A2\"><v>20</v></c></row></sheetData><mergeCells count=\"1\"><mergeCell ref=\"C1:D1\"/></mergeCells><drawing r:id=\"rId1\"/></worksheet>"
  let sheet_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/drawing\" Target=\"../drawings/drawing1.xml\"/></Relationships>"
  let chart_drawing = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><xdr:wsDr xmlns:xdr=\"http://schemas.openxmlformats.org/drawingml/2006/spreadsheetDrawing\" xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><xdr:twoCellAnchor><xdr:from><xdr:col>5</xdr:col><xdr:colOff>0</xdr:colOff><xdr:row>3</xdr:row><xdr:rowOff>0</xdr:rowOff></xdr:from><xdr:to><xdr:col>12</xdr:col><xdr:colOff>0</xdr:colOff><xdr:row>17</xdr:row><xdr:rowOff>0</xdr:rowOff></xdr:to><xdr:graphicFrame><a:graphic><a:graphicData><c:chart r:id=\"rId1\"/></a:graphicData></a:graphic></xdr:graphicFrame></xdr:twoCellAnchor></xdr:wsDr>"
  let draw_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/chart\" Target=\"../charts/chart1.xml\"/></Relationships>"
  let chart1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><c:chartSpace xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\"><c:chart><c:plotArea><c:barChart><c:ser><c:val><c:numRef><c:f>Data!$A$1:$A$2</c:f><c:numCache><c:ptCount val=\"2\"/><c:pt idx=\"0\"><c:v>10</c:v></c:pt><c:pt idx=\"1\"><c:v>20</c:v></c:pt></c:numCache></c:numRef></c:val></c:ser></c:barChart></c:plotArea></c:chart></c:chartSpace>"
  let chart_zip = make_r4_xlsx(
    chart_sheet,
    sheet1_rels_xml=Some(sheet_rels),
    extra_overrides="<Override PartName=\"/xl/drawings/drawing1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.drawing+xml\"/><Override PartName=\"/xl/charts/chart1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.drawingml.chart+xml\"/>",
    extra_parts=[
      ("xl/drawings/drawing1.xml", @utf8.encode(chart_drawing)),
      ("xl/drawings/_rels/drawing1.xml.rels", @utf8.encode(draw_rels)),
      ("xl/charts/chart1.xml", @utf8.encode(chart1)),
    ],
  )
  let cs = XlsxSession::open_bytes(
    chart_zip,
    calc_mode=@formula.CalcMode::Automatic,
  )
  cs.insert_rows("Data", 1, 1)
  let saved = cs
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  assert_eq(cs.verify_saved_bytes_oracle(saved), [])
  let sh_xml = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved, "xl/worksheets/sheet1.xml"),
  ).source()
  let ch_xml = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved, "xl/charts/chart1.xml"),
  ).source()
  assert_true(sh_xml.contains("<mergeCell ref=\"C2:D2\"/>"))
  assert_true(ch_xml.contains("<c:f>Data!$A$2:$A$3</c:f>"))
  cs.close()

  // 3. Non-chart <xdr:pic> drawing rejected pre-commit.
  let pic_drawing = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><xdr:wsDr xmlns:xdr=\"http://schemas.openxmlformats.org/drawingml/2006/spreadsheetDrawing\"><xdr:twoCellAnchor><xdr:pic/></xdr:twoCellAnchor></xdr:wsDr>"
  let pic_zip = make_r4_xlsx(
    chart_sheet,
    sheet1_rels_xml=Some(sheet_rels),
    extra_overrides="<Override PartName=\"/xl/drawings/drawing1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.drawing+xml\"/>",
    extra_parts=[("xl/drawings/drawing1.xml", @utf8.encode(pic_drawing))],
  )
  let ps = XlsxSession::open_bytes(
    pic_zip,
    calc_mode=@formula.CalcMode::Automatic,
  )
  assert_true(is_policy_reject_err(() => ps.insert_rows("Data", 1, 1)))
  assert_true(!ps.is_dirty())
  ps.close()
}

///|
test "R4 P0-02F: stale dimension element is stripped on structural save" {
  let sheet1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><dimension ref=\"A1:D1\"/><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c><c r=\"D1\"><v>40</v></c></row></sheetData></worksheet>"
  let zip = make_r4_xlsx(sheet1)
  let s = XlsxSession::open_bytes(zip, calc_mode=@formula.CalcMode::Automatic)
  s.insert_rows("Data", 1, 1)
  let saved = s
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  assert_eq(s.verify_saved_bytes_oracle(saved), [])
  let sh_xml = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved, "xl/worksheets/sheet1.xml"),
  ).source()
  assert_true(!sh_xml.contains("<dimension"))
  let re = XlsxSession::open_bytes(saved)
  assert_eq(re.get_cell("Data", "A2").value, @store.CellValue::Number(10.0))
  assert_eq(re.get_cell("Data", "D2").value, @store.CellValue::Number(40.0))
  re.close()
  s.close()
}

///|
test "R4 SR-R4-2: move_rows past sheet length expands grid, passes oracle, and undoes cleanly" {
  let sheet1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c><c r=\"C1\"><f>A1+1</f><v>11</v></c></row><row r=\"2\"><c r=\"A2\"><v>20</v></c></row></sheetData></worksheet>"
  let zip = make_r4_xlsx(sheet1)
  let s = XlsxSession::open_bytes(zip, calc_mode=@formula.CalcMode::Automatic)
  s.move_rows("Data", 1, 1, 5)
  assert_eq(s.get_cell("Data", "A1").value, @store.CellValue::Number(20.0))
  assert_eq(s.get_cell("Data", "A2").value, @store.CellValue::Empty)
  assert_eq(s.get_cell("Data", "C1").value, @store.CellValue::Empty)
  assert_eq(s.get_cell("Data", "A5").value, @store.CellValue::Number(10.0))
  assert_eq(s.get_cell("Data", "C5").value, @store.CellValue::Number(11.0))
  assert_eq(s.get_cell("Data", "C5").formula_expr, Some("=A5+1"))
  let saved = s
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  assert_eq(s.verify_saved_bytes_oracle(saved), [])
  let re = XlsxSession::open_bytes(saved)
  assert_eq(re.get_cell("Data", "A1").value, @store.CellValue::Number(20.0))
  assert_eq(re.get_cell("Data", "A5").value, @store.CellValue::Number(10.0))
  assert_eq(re.get_cell("Data", "C5").value, @store.CellValue::Number(11.0))
  assert_eq(re.get_cell("Data", "C5").formula_expr, Some("A5+1"))
  re.close()
  assert_true(s.undo())
  assert_true(!s.is_dirty())
  assert_eq(s.get_cell("Data", "A1").value, @store.CellValue::Number(10.0))
  assert_eq(s.get_cell("Data", "A2").value, @store.CellValue::Number(20.0))
  assert_eq(s.get_cell("Data", "C1").value, @store.CellValue::Number(11.0))
  assert_eq(s.get_cell("Data", "C1").formula_expr, Some("=A1+1"))
  assert_eq(s.get_cell("Data", "A5").value, @store.CellValue::Empty)
  assert_eq(s.get_cell("Data", "C5").value, @store.CellValue::Empty)
  s.close()
}

///|
test "R4 SR-R4-1: localSheetId resolves against raw workbook sheets including leading chartsheet" {
  let ct = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/chartsheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.chartsheet+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/></Types>"
  let root_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"
  let wb = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"CoverChart\" sheetId=\"1\" r:id=\"rId1\"/><sheet name=\"Data\" sheetId=\"2\" r:id=\"rId2\"/></sheets><definedNames><definedName name=\"LocalOnData\" localSheetId=\"1\">$A$1</definedName></definedNames></workbook>"
  let wb_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/chartsheet\" Target=\"chartsheets/sheet1.xml\"/><Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/></Relationships>"
  let chartsheet = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><chartsheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"/>"
  let sheet1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c></row></sheetData></worksheet>"
  let zip = make_zip([
    ("[Content_Types].xml", @utf8.encode(ct)),
    ("_rels/.rels", @utf8.encode(root_rels)),
    ("xl/workbook.xml", @utf8.encode(wb)),
    ("xl/_rels/workbook.xml.rels", @utf8.encode(wb_rels)),
    ("xl/chartsheets/sheet1.xml", @utf8.encode(chartsheet)),
    ("xl/worksheets/sheet1.xml", @utf8.encode(sheet1)),
  ])
  let sp = XlsxSession::open_bytes(zip)
  sp.insert_rows("Data", 1, 1)
  let saved_p = sp
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  assert_true(
    p58_8b_zip_text(saved_p, "xl/workbook.xml").contains(
      "<definedName name=\"LocalOnData\" localSheetId=\"1\">$A$2</definedName>",
    ),
  )
  sp.close()
  let sc = XlsxSession::open_bytes(zip, calc_mode=@formula.CalcMode::Automatic)
  sc.insert_rows("Data", 1, 1)
  let saved_c = sc
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  assert_true(
    p58_8b_zip_text(saved_c, "xl/workbook.xml").contains(
      "<definedName name=\"LocalOnData\" localSheetId=\"1\">$A$2</definedName>",
    ),
  )
  sc.close()
}
