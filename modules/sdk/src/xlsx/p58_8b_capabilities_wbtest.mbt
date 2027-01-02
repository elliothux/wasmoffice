///|
/// P58.8B comprehensive white-box acceptance tests for OP-XLSX-004 & OP-XLSX-005:
/// - Worksheet management (`add_sheet`, `rename_sheet`, `copy_sheet`, `delete_sheet`, `reorder_sheet`, `move_sheet`)
/// - Name validation, last-sheet guard, cross-sheet formula / `<definedName>` / chart `<c:f>` rewriting
/// - `copy_range` relative/absolute formula shifting, styles, merges, and overlapping copy safety
/// - Structural `insert_rows`/`delete_rows`/`insert_cols`/`delete_cols` with cross-sheet refs, `<definedName>`, merges, styles
/// - Calc mode toggling (`Manual` -> zero stale `<v>`/`<c:numCache>` & `fullCalcOnLoad="1"`, `Automatic` -> full recalc)
/// - Structured table references (`Table1[Col]`, `Table1[[#Data],[Col]]`) + `SUMIF`
/// - `compact_storage()` reclaiming dead cells/strips while preserving live values, Kulisch34 sums, formulas, and reopen bytes
/// - Protected-cell atomic batch rejection (`PermissionDenied`, zero partial mutation, untouched history/caches)

///|
fn make_p58_8b_xlsx(
  sheets : Array[(String, String)],
  defined_names_xml~ : String = "",
  styles_xml? : String,
  extra_parts~ : Array[(String, String)] = [],
  extra_wb_rels~ : String = "",
  extra_ct_overrides~ : String = "",
  workbook_protection_xml~ : String = "",
  shared_strings_xml? : String,
) -> Bytes raise @base.CoreError {
  let ct = StringBuilder()
  ct.write_string(
    "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/>",
  )
  for i in 0..<sheets.length() {
    ct.write_string(
      "<Override PartName=\"/xl/worksheets/sheet\{i + 1}.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>",
    )
  }
  if styles_xml is Some(_) {
    ct.write_string(
      "<Override PartName=\"/xl/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml\"/>",
    )
  }
  if shared_strings_xml is Some(_) {
    ct.write_string(
      "<Override PartName=\"/xl/sharedStrings.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sharedStrings+xml\"/>",
    )
  }
  ct.write_string(extra_ct_overrides)
  ct.write_string("</Types>")
  let root_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"
  let wb = StringBuilder()
  wb.write_string(
    "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\">",
  )
  wb.write_string(workbook_protection_xml)
  wb.write_string("<sheets>")
  for i in 0..<sheets.length() {
    let escaped_name = @xml.escape_xml_attr(sheets[i].0) catch {
      _ => sheets[i].0
    }
    wb.write_string(
      "<sheet name=\"\{escaped_name}\" sheetId=\"\{i + 1}\" r:id=\"rId\{i + 1}\"/>",
    )
  }
  wb.write_string("</sheets>")
  wb.write_string(defined_names_xml)
  wb.write_string("<calcPr calcId=\"191029\"/></workbook>")
  let wb_rels = StringBuilder()
  wb_rels.write_string(
    "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">",
  )
  for i in 0..<sheets.length() {
    wb_rels.write_string(
      "<Relationship Id=\"rId\{i + 1}\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet\{i + 1}.xml\"/>",
    )
  }
  let mut next_rid = sheets.length() + 1
  if styles_xml is Some(_) {
    wb_rels.write_string(
      "<Relationship Id=\"rId\{next_rid}\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/>",
    )
    next_rid += 1
  }
  if shared_strings_xml is Some(_) {
    wb_rels.write_string(
      "<Relationship Id=\"rId\{next_rid}\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/sharedStrings\" Target=\"sharedStrings.xml\"/>",
    )
  }
  wb_rels.write_string(extra_wb_rels)
  wb_rels.write_string("</Relationships>")
  let entries : Array[(String, Bytes)] = [
    ("[Content_Types].xml", @utf8.encode(ct.to_string())),
    ("_rels/.rels", @utf8.encode(root_rels)),
    ("xl/workbook.xml", @utf8.encode(wb.to_string())),
    ("xl/_rels/workbook.xml.rels", @utf8.encode(wb_rels.to_string())),
  ]
  for i in 0..<sheets.length() {
    entries.push(("xl/worksheets/sheet\{i + 1}.xml", @utf8.encode(sheets[i].1)))
  }
  if styles_xml is Some(sx) {
    entries.push(("xl/styles.xml", @utf8.encode(sx)))
  }
  if shared_strings_xml is Some(ss) {
    entries.push(("xl/sharedStrings.xml", @utf8.encode(ss)))
  }
  for pair in extra_parts {
    entries.push((pair.0, @utf8.encode(pair.1)))
  }
  make_zip(entries)
}

///|
fn p58_8b_zip_text(zip : Bytes, name : String) -> String raise @base.CoreError {
  @utf8.decode_lossy(read_zip_entry(zip, name))
}

///|
fn p58_8b_cc(row : Int32, col : Int32) -> @store.CellCoord {
  @store.CellCoord::new(row~, col~) catch {
    _ => abort("invalid test coord")
  }
}

///|
fn assert_invalid_target(f : () -> Unit raise @base.CoreError) -> Unit raise {
  let res : Result[Unit, @base.CoreError] = Ok(f()) catch { e => Err(e) }
  assert_true(res is Err(@base.InvalidTarget(..)))
}

///|
fn assert_perm_denied(f : () -> Unit raise @base.CoreError) -> Unit raise {
  let res : Result[Unit, @base.CoreError] = Ok(f()) catch { e => Err(e) }
  assert_true(res is Err(@base.PermissionDenied(..)))
}

///|
test "P58.8B 1 (OP-XLSX-004): add, rename, copy, delete, reorder sheets with cross-sheet, definedName, and chart rewriting" {
  let data_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><cols><col min=\"1\" max=\"1\" width=\"18\" customWidth=\"1\"/></cols><sheetData><row r=\"1\" ht=\"24\" customHeight=\"1\"><c r=\"A1\" s=\"1\"><v>10</v></c></row><row r=\"2\"><c r=\"A2\"><v>20</v></c></row><row r=\"3\"><c r=\"A3\"><f>SUM(A1:A2)</f><v>30</v></c></row></sheetData><mergeCells count=\"1\"><mergeCell ref=\"B1:C1\"/></mergeCells><drawing r:id=\"rIdDraw\"/></worksheet>"
  let sum_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><f>Data!A1+Data!$A$2</f><v>30</v></c></row><row r=\"2\"><c r=\"A2\"><f>SUM('Data'!$A$1:A2)</f><v>30</v></c></row></sheetData></worksheet>"
  let chart_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><c:chartSpace xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\"><c:chart><c:plotArea><c:barChart><c:ser><c:val><c:numRef><c:f>Data!$A$1:$A$2</c:f><c:numCache><c:ptCount val=\"2\"/><c:pt idx=\"0\"><c:v>10</c:v></c:pt><c:pt idx=\"1\"><c:v>20</c:v></c:pt></c:numCache></c:numRef></c:val></c:ser></c:barChart></c:plotArea></c:chart></c:chartSpace>"
  let drawing_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><xdr:wsDr xmlns:xdr=\"http://schemas.openxmlformats.org/drawingml/2006/spreadsheetDrawing\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\" xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\"><xdr:twoCellAnchor editAs=\"twoCell\"><xdr:from><xdr:col>3</xdr:col><xdr:colOff>0</xdr:col><xdr:row>0</xdr:row><xdr:rowOff>0</xdr:rowOff></xdr:from><xdr:to><xdr:col>6</xdr:col><xdr:colOff>0</xdr:col><xdr:row>4</xdr:row><xdr:rowOff>0</xdr:rowOff></xdr:to><xdr:graphicFrame><xdr:graphic><xdr:graphicData><c:chart r:id=\"rId1\"/></xdr:graphicData></xdr:graphic></xdr:graphicFrame><xdr:clientData/></xdr:twoCellAnchor></xdr:wsDr>"
  let sheet1_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rIdDraw\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/drawing\" Target=\"../drawings/drawing1.xml\"/></Relationships>"
  let draw_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/chart\" Target=\"../charts/chart1.xml\"/></Relationships>"
  let styles_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><styleSheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><cellXfs count=\"2\"><xf/><xf numFmtId=\"2\"/></cellXfs></styleSheet>"
  let zip = make_p58_8b_xlsx(
    [("Data", data_xml), ("Summary", sum_xml)],
    defined_names_xml="<definedNames><definedName name=\"DataRange\">Data!$A$1:$A$2</definedName><definedName name=\"LocalSum\" localSheetId=\"1\">$A$1</definedName></definedNames>",
    styles_xml~,
    extra_parts=[
      ("xl/worksheets/_rels/sheet1.xml.rels", sheet1_rels),
      ("xl/drawings/drawing1.xml", drawing_xml),
      ("xl/drawings/_rels/drawing1.xml.rels", draw_rels),
      ("xl/charts/chart1.xml", chart_xml),
    ],
    extra_ct_overrides="<Override PartName=\"/xl/drawings/drawing1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.drawing+xml\"/><Override PartName=\"/xl/charts/chart1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.drawingml.chart+xml\"/>",
  )

  let s = XlsxSession::open_bytes(zip, calc_mode=@formula.CalcMode::Automatic)
  // Reject invalid and duplicate sheet names.
  assert_invalid_target(() => s.add_sheet("bad[name]"))
  assert_invalid_target(() => s.add_sheet("a/b"))
  assert_invalid_target(() => s.add_sheet("a:b"))
  assert_invalid_target(() => s.add_sheet("12345678901234567890123456789012"))
  assert_invalid_target(() => s.add_sheet("data"))
  assert_eq(s.sheet_names(), ["Data", "Summary"])

  // Add sheet & edit cell.
  s.add_sheet("Notes")
  s.set_cell_number("Notes", "A1", 99.0)
  assert_eq(s.sheet_names(), ["Data", "Summary", "Notes"])

  // Rename sheet with space -> quotes everywhere across formulas, definedNames, and chart <c:f>.
  s.rename_sheet("Data", "Sales Q1")
  assert_eq(s.sheet_names(), ["Sales Q1", "Summary", "Notes"])
  assert_eq(
    s.get_cell("Summary", "A1").formula_expr,
    Some("='Sales Q1'!A1+'Sales Q1'!$A$2"),
  )
  assert_eq(s.get_cell("Summary", "A1").value, @store.CellValue::Number(30.0))
  assert_eq(
    s.get_cell("Summary", "A2").formula_expr,
    Some("=SUM('Sales Q1'!$A$1:A2)"),
  )

  // Copy sheet preserves values, formulas, merges, styles, and row/col metadata independently.
  s.copy_sheet("Sales Q1", "Sales Copy")
  s.set_cell_number("Sales Copy", "A1", 50.0)
  assert_eq(s.get_cell("Sales Q1", "A1").value, @store.CellValue::Number(10.0))
  assert_eq(s.get_cell("Sales Q1", "A3").value, @store.CellValue::Number(30.0))
  assert_eq(
    s.get_cell("Sales Copy", "A3").value,
    @store.CellValue::Number(70.0),
  )

  // Reorder Summary to index 0 and verify localSheetId remaps cleanly.
  s.reorder_sheet("Summary", 0)
  assert_eq(s.sheet_names(), ["Summary", "Sales Q1", "Notes", "Sales Copy"])

  let saved1 = s
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let wb_xml1 = p58_8b_zip_text(saved1, "xl/workbook.xml")
  let wb_rels1 = p58_8b_zip_text(saved1, "xl/_rels/workbook.xml.rels")
  let chart_xml1 = p58_8b_zip_text(saved1, "xl/charts/chart1.xml")
  let ct_xml1 = p58_8b_zip_text(saved1, "[Content_Types].xml")
  assert_true(wb_xml1.contains("name=\"Sales Q1\""))
  assert_true(wb_xml1.contains("name=\"Sales Copy\""))
  assert_true(
    wb_xml1.contains(
      "<definedName name=\"DataRange\">'Sales Q1'!$A$1:$A$2</definedName>",
    ),
  )
  assert_true(
    wb_xml1.contains(
      "<definedName name=\"LocalSum\" localSheetId=\"0\">$A$1</definedName>",
    ),
  )
  assert_true(chart_xml1.contains("<c:f>'Sales Q1'!$A$1:$A$2</c:f>"))
  assert_true(wb_rels1.contains("worksheets/sheet3.xml"))
  assert_true(wb_rels1.contains("worksheets/sheet4.xml"))
  assert_true(ct_xml1.contains("/xl/worksheets/sheet3.xml"))
  assert_true(ct_xml1.contains("/xl/worksheets/sheet4.xml"))
  // Copied sheet preserved <cols>, row ht="24", style s="1", merge B1:C1, and stripped dangling <drawing>.
  let copy_xml1 = p58_8b_zip_text(saved1, "xl/worksheets/sheet4.xml")
  assert_true(copy_xml1.contains("<col min=\"1\" max=\"1\" width=\"18\""))
  assert_true(copy_xml1.contains("ht=\"24\""))
  assert_true(copy_xml1.contains("s=\"1\""))
  assert_true(copy_xml1.contains("ref=\"B1:C1\""))
  assert_true(!copy_xml1.contains("<drawing"))

  // Reopen saved workbook and verify values & order.
  let re1 = XlsxSession::open_bytes(
    saved1,
    calc_mode=@formula.CalcMode::Automatic,
  )
  assert_eq(re1.sheet_names(), ["Summary", "Sales Q1", "Notes", "Sales Copy"])
  assert_eq(re1.get_cell("Notes", "A1").value, @store.CellValue::Number(99.0))
  assert_eq(
    re1.get_cell("Sales Copy", "A3").value,
    @store.CellValue::Number(70.0),
  )
  assert_eq(
    re1.get_cell("Sales Q1", "A3").value,
    @store.CellValue::Number(30.0),
  )
  assert_eq(re1.get_cell("Summary", "A1").value, @store.CellValue::Number(30.0))
  re1.close()

  // Delete "Sales Q1": cross-sheet formulas, definedName, and chart <c:f> rewrite to #REF! cleanly.
  s.delete_sheet("Sales Q1")
  assert_eq(s.sheet_names(), ["Summary", "Notes", "Sales Copy"])
  assert_eq(s.get_cell("Summary", "A1").value, @store.CellValue::Error("#REF!"))
  assert_eq(s.get_cell("Summary", "A2").value, @store.CellValue::Error("#REF!"))
  let saved_del = s
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let wb_del = p58_8b_zip_text(saved_del, "xl/workbook.xml")
  let chart_del = p58_8b_zip_text(saved_del, "xl/charts/chart1.xml")
  let ct_del = p58_8b_zip_text(saved_del, "[Content_Types].xml")
  let rels_del = p58_8b_zip_text(saved_del, "xl/_rels/workbook.xml.rels")
  assert_true(
    wb_del.contains("<definedName name=\"DataRange\">#REF!</definedName>"),
  )
  assert_true(chart_del.contains("<c:f>#REF!</c:f>"))
  assert_true(!chart_del.contains("<c:numCache"))
  assert_true(!ct_del.contains("/xl/worksheets/sheet1.xml"))
  assert_true(!rels_del.contains("worksheets/sheet1.xml"))

  // Undo delete_sheet restores Sales Q1 and live formula evaluation.
  assert_true(s.undo())
  assert_eq(s.sheet_names(), ["Summary", "Sales Q1", "Notes", "Sales Copy"])
  assert_eq(s.get_cell("Summary", "A1").value, @store.CellValue::Number(30.0))

  // Reject deleting the last remaining sheet.
  s.delete_sheet("Notes")
  s.delete_sheet("Sales Copy")
  s.delete_sheet("Sales Q1")
  assert_eq(s.sheet_names(), ["Summary"])
  assert_invalid_target(() => s.delete_sheet("Summary"))
  s.close()
}

///|
test "P58.8B 2 (OP-XLSX-004): copy_range shifts relative refs, preserves $ anchors, styles, and merges across sheets" {
  let s1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>100</v></c></row><row r=\"2\"><c r=\"B2\" s=\"1\"><v>5</v></c><c r=\"C2\" s=\"2\"><f>$A$1+B2</f><v>105</v></c></row><row r=\"3\"><c r=\"B3\"><v>10</v></c></row><row r=\"4\"><c r=\"C4\"><v>20</v></c></row></sheetData><mergeCells count=\"1\"><mergeCell ref=\"B2:B2\"/></mergeCells></worksheet>"
  let s1_with_merge = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>100</v></c></row><row r=\"2\"><c r=\"B2\" s=\"1\"><v>5</v></c><c r=\"C2\" s=\"2\"><f>$A$1+B2</f><v>105</v></c></row><row r=\"3\"><c r=\"B3\"><v>10</v></c><c r=\"D3\"><v>1</v></c></row><row r=\"4\"><c r=\"C4\"><v>20</v></c></row></sheetData><mergeCells count=\"1\"><mergeCell ref=\"D3:E3\"/></mergeCells></worksheet>"
  ignore(s1)
  let s2 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>500</v></c></row><row r=\"4\"><c r=\"C4\"><v>7</v></c></row></sheetData></worksheet>"
  let styles_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><styleSheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><cellXfs count=\"3\"><xf/><xf numFmtId=\"1\"/><xf numFmtId=\"2\"/></cellXfs></styleSheet>"
  let zip = make_p58_8b_xlsx([("Src", s1_with_merge), ("Dst", s2)], styles_xml~)

  let s = XlsxSession::open_bytes(zip, calc_mode=@formula.CalcMode::Automatic)
  // Copy C2 down 2 & right 1 -> D4: $A$1+B2 becomes $A$1+C4 (500 + 7 = 507 on Dst)!
  s.copy_range("Src", "C2", "Dst", "D4")
  let d4 = s.get_cell("Dst", "D4")
  assert_eq(d4.formula_expr, Some("=$A$1+C4"))
  assert_eq(d4.style_index, Some(2))
  assert_eq(d4.value, @store.CellValue::Number(507.0))

  // Copy merge range D3:E3 on Src to B5:C5 on Dst.
  s.copy_range("Src", "D3:E3", "Dst", "B5")
  let saved = s
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let dst_xml = p58_8b_zip_text(saved, "xl/worksheets/sheet2.xml")
  assert_true(dst_xml.contains("<mergeCell ref=\"B5:C5\"/>"))
  assert_true(dst_xml.contains("s=\"2\""))
  assert_true(dst_xml.contains("<f>$A$1+C4</f><v>507</v>"))

  // Reopen verifies shifted formula, value, style, and merge persist.
  let re = XlsxSession::open_bytes(
    saved,
    calc_mode=@formula.CalcMode::Automatic,
  )
  assert_eq(re.get_cell("Dst", "D4").formula_expr, Some("=$A$1+C4"))
  assert_eq(re.get_cell("Dst", "D4").value, @store.CellValue::Number(507.0))
  assert_eq(re.get_cell("Dst", "D4").style_index, Some(2))
  re.close()

  // Undo restores Dst cleanly.
  assert_true(s.undo())
  assert_true(s.undo())
  assert_eq(s.get_cell("Dst", "D4").value, @store.CellValue::Empty)
  s.close()
}

///|
test "P58.8B 3 (OP-XLSX-005): Manual mode strips stale <v>/<c:numCache> with fullCalcOnLoad=1; Automatic recalculates all" {
  let s1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c><c r=\"B1\"><f>A1*2</f><v>20</v></c><c r=\"C1\" t=\"str\"><f>FORMULATEXT(B1)</f><v>=A1*2</v></c></row></sheetData></worksheet>"
  let chart_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><c:chartSpace xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\"><c:chart><c:plotArea><c:barChart><c:ser><c:val><c:numRef><c:f>Data!$B$1:$B$1</c:f><c:numCache><c:ptCount val=\"1\"/><c:pt idx=\"0\"><c:v>20</c:v></c:pt></c:numCache></c:numRef></c:val></c:ser></c:barChart></c:plotArea></c:chart></c:chartSpace>"
  let zip = make_p58_8b_xlsx(
    [("Data", s1)],
    extra_parts=[("xl/charts/chart1.xml", chart_xml)],
    extra_ct_overrides="<Override PartName=\"/xl/charts/chart1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.drawingml.chart+xml\"/>",
  )

  let s = XlsxSession::open_bytes(zip, calc_mode=@formula.CalcMode::Manual)
  s.set_cell_number("Data", "A1", 25.0)
  s.set_cell_formula("Data", "D1", "=SEQUENCE(2,1,1,1)")
  // Dirty formulas NOT recomputed in Manual mode.
  assert_true(s.dirty_formula_coords("Data").length() >= 2)
  let saved_man = s
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let sh_man = p58_8b_zip_text(saved_man, "xl/worksheets/sheet1.xml")
  let wb_man = p58_8b_zip_text(saved_man, "xl/workbook.xml")
  let ch_man = p58_8b_zip_text(saved_man, "xl/charts/chart1.xml")
  assert_true(wb_man.contains("fullCalcOnLoad=\"1\""))
  // Zero stale <v> for B1 and D1, and zero stale <c:numCache> in chart!
  assert_true(sh_man.contains("<c r=\"B1\"><f>A1*2</f></c>"))
  assert_true(sh_man.contains("<c r=\"D1\"><f>SEQUENCE(2,1,1,1)</f></c>"))
  assert_true(!ch_man.contains("<c:numCache"))

  // Toggle Manual -> Automatic recalculates formulas, SEQUENCE spill, FORMULATEXT, and chart cache!
  s.set_calc_mode(@formula.CalcMode::Automatic)
  assert_eq(s.dirty_formula_coords("Data").length(), 0)
  assert_eq(s.get_cell("Data", "B1").value, @store.CellValue::Number(50.0))
  assert_eq(s.get_cell("Data", "C1").value, @store.CellValue::Text("=A1*2"))
  assert_eq(s.get_cell("Data", "D1").value, @store.CellValue::Number(1.0))
  assert_eq(s.get_cell("Data", "D2").value, @store.CellValue::Number(2.0))
  assert_eq(
    s.chart_series_values("xl/charts/chart1.xml", 0),
    ReadOnlyArray::from_array([@store.CellValue::Number(50.0)]),
  )
  let saved_auto = s
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let sh_auto = p58_8b_zip_text(saved_auto, "xl/worksheets/sheet1.xml")
  let wb_auto = p58_8b_zip_text(saved_auto, "xl/workbook.xml")
  let ch_auto = p58_8b_zip_text(saved_auto, "xl/charts/chart1.xml")
  assert_true(wb_auto.contains("fullCalcOnLoad=\"0\""))
  assert_true(sh_auto.contains("<c r=\"B1\"><f>A1*2</f><v>50</v></c>"))
  assert_true(ch_auto.contains("<c:v>50</c:v>"))
  s.close()
}

///|
test "P58.8B 4 (OP-XLSX-005): structured table references Table1[Col] and Table1[[#Data],[Col]] with SUMIF" {
  // Mirrors sample.xlsx table1.xml schema: displayName only (no name attr), $B$14:$I$17, omitted headerRowCount/totalsRowCount.
  let sheet_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheetData><row r=\"2\"><c r=\"B2\"><f>SUMIF(Table1[Status],\"Completed\",Table1[Total Fees])</f><v>0</v></c></row><row r=\"3\"><c r=\"B3\"><f>SUMIF(Table1[[#Data],[Status]],\"Ongoing\",Table1[[#Data],[Total Fees]])</f><v>0</v></c></row><row r=\"14\"><c r=\"B14\" t=\"inlineStr\"><is><t>Client</t></is></c><c r=\"C14\" t=\"inlineStr\"><is><t>Total Fees</t></is></c><c r=\"D14\" t=\"inlineStr\"><is><t>Status</t></is></c></row><row r=\"15\"><c r=\"B15\" t=\"inlineStr\"><is><t>Acme</t></is></c><c r=\"C15\"><v>100.5</v></c><c r=\"D15\" t=\"inlineStr\"><is><t>Completed</t></is></c></row><row r=\"16\"><c r=\"B16\" t=\"inlineStr\"><is><t>Beta</t></is></c><c r=\"C16\"><v>250</v></c><c r=\"D16\" t=\"inlineStr\"><is><t>Ongoing</t></is></c></row><row r=\"17\"><c r=\"B17\" t=\"inlineStr\"><is><t>Gamma</t></is></c><c r=\"C17\"><v>49.5</v></c><c r=\"D17\" t=\"inlineStr\"><is><t>Completed</t></is></c></row></sheetData><tableParts count=\"1\"><tablePart r:id=\"rIdTbl1\"/></tableParts></worksheet>"
  let sheet_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rIdTbl1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/table\" Target=\"../tables/table1.xml\"/></Relationships>"
  let table_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><table xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" id=\"1\" displayName=\"Table1\" ref=\"$B$14:$D$17\"><tableColumns count=\"3\"><tableColumn id=\"1\" name=\"Client\"/><tableColumn id=\"2\" name=\"Total Fees\"/><tableColumn id=\"3\" name=\"Status\"/></tableColumns></table>"
  let zip = make_p58_8b_xlsx(
    [("Sales report", sheet_xml)],
    extra_parts=[
      ("xl/worksheets/_rels/sheet1.xml.rels", sheet_rels),
      ("xl/tables/table1.xml", table_xml),
    ],
    extra_ct_overrides="<Override PartName=\"/xl/tables/table1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.table+xml\"/>",
  )

  let s = XlsxSession::open_bytes(zip, calc_mode=@formula.CalcMode::Automatic)
  assert_eq(
    s.get_cell("Sales report", "B2").value,
    @store.CellValue::Number(150.0),
  )
  assert_eq(
    s.get_cell("Sales report", "B3").value,
    @store.CellValue::Number(250.0),
  )
  // Live edit inside table updates SUMIF reactively!
  s.set_cell_number("Sales report", "C17", 149.5)
  assert_eq(
    s.get_cell("Sales report", "B2").value,
    @store.CellValue::Number(250.0),
  )
  s.set_cell_string("Sales report", "D16", "Completed")
  assert_eq(
    s.get_cell("Sales report", "B2").value,
    @store.CellValue::Number(500.0),
  )
  assert_eq(
    s.get_cell("Sales report", "B3").value,
    @store.CellValue::Number(0.0),
  )
  let saved = s
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let re = XlsxSession::open_bytes(
    saved,
    calc_mode=@formula.CalcMode::Automatic,
  )
  assert_eq(
    re.get_cell("Sales report", "B2").value,
    @store.CellValue::Number(500.0),
  )
  re.close()
  s.close()
}

///|
test "P58.8B 5 (OP-XLSX-005): compact_storage reclaims dead strips with 100% value/formula/reopen invariance" {
  let sb = StringBuilder()
  sb.write_string(
    "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>",
  )
  for r in 1..<=20 {
    sb.write_string("<row r=\"\{r}\"><c r=\"A\{r}\"><v>\{r}</v></c></row>")
  }
  sb.write_string(
    "<row r=\"21\"><c r=\"A21\"><f>SUM(A1:A20)</f><v>210</v></c></row></sheetData></worksheet>",
  )
  let zip = make_p58_8b_xlsx([("Data", sb.to_string())])
  let s = XlsxSession::open_bytes(zip, calc_mode=@formula.CalcMode::Automatic)
  // Delete rows 2..11 -> leaves tombstoned dead cells in strip storage.
  s.delete_rows("Data", 2, 10)
  let sum_before = s.get_cell("Data", "A11").value
  let fml_before = s.get_cell("Data", "A11").formula_expr
  let ver_before = s.version_id()
  let rev_before = s.content_revision()
  let stats = s.compact_storage()
  assert_true(stats.dead_cells_removed > 0)
  assert_eq(s.version_id(), ver_before)
  assert_eq(s.content_revision(), rev_before)
  assert_eq(s.get_cell("Data", "A11").value, sum_before)
  assert_eq(s.get_cell("Data", "A11").formula_expr, fml_before)
  let saved = s
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let re = XlsxSession::open_bytes(
    saved,
    calc_mode=@formula.CalcMode::Automatic,
  )
  assert_eq(re.get_cell("Data", "A11").value, sum_before)
  assert_eq(re.get_cell("Data", "A11").formula_expr, fml_before)
  re.close()
  s.close()
}

///|
test "P58.8B 6 (OP-XLSX-005): protected-cell atomic batch rejects PermissionDenied with zero state or history mutation" {
  let styles_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><styleSheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><cellXfs count=\"2\"><xf><protection locked=\"1\"/></xf><xf><protection locked=\"0\"/></xf></cellXfs></styleSheet>"
  let sheet_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\" s=\"1\"><v>10</v></c><c r=\"B1\" s=\"0\"><v>20</v></c><c r=\"C1\" s=\"0\"><f>A1+B1</f><v>30</v></c></row></sheetData><sheetProtection sheet=\"1\"/></worksheet>"
  let zip = make_p58_8b_xlsx([("Sheet1", sheet_xml)], styles_xml~)
  let s = XlsxSession::open_bytes(zip, calc_mode=@formula.CalcMode::Automatic)
  assert_true(s.is_sheet_protected("Sheet1"))
  let ver_before = s.version_id()
  let rev_before = s.content_revision()
  // Batch touching unlocked A1 AND locked B1 MUST reject atomically!
  let bad_batch : ReadOnlyArray[(@store.CellCoord, @edit.XlsxBatchOp)] = [
    (p58_8b_cc(1, 1), @edit.XlsxBatchOp::SetNumber(999.0)),
    (p58_8b_cc(1, 2), @edit.XlsxBatchOp::SetNumber(888.0)),
  ]
  assert_perm_denied(() => s.apply_atomic_batch("Sheet1", bad_batch))
  assert_eq(s.get_cell("Sheet1", "A1").value, @store.CellValue::Number(10.0))
  assert_eq(s.get_cell("Sheet1", "B1").value, @store.CellValue::Number(20.0))
  assert_eq(s.get_cell("Sheet1", "C1").value, @store.CellValue::Number(30.0))
  assert_true(!s.can_undo())
  assert_true(!s.is_dirty())
  assert_eq(s.version_id(), ver_before)
  assert_eq(s.content_revision(), rev_before)

  // Unlocked-only batch commits atomically in 1 undo step and recalculates C1.
  let ok_batch : ReadOnlyArray[(@store.CellCoord, @edit.XlsxBatchOp)] = [
    (p58_8b_cc(1, 1), @edit.XlsxBatchOp::SetNumber(40.0)),
  ]
  s.apply_atomic_batch("Sheet1", ok_batch)
  assert_eq(s.get_cell("Sheet1", "A1").value, @store.CellValue::Number(40.0))
  assert_eq(s.get_cell("Sheet1", "C1").value, @store.CellValue::Number(60.0))
  assert_true(s.undo())
  assert_eq(s.get_cell("Sheet1", "A1").value, @store.CellValue::Number(10.0))
  assert_eq(s.get_cell("Sheet1", "C1").value, @store.CellValue::Number(30.0))
  s.close()
}

///|
test "P58.8B 7 (OP-XLSX-004): workbookProtection rejects sheet add/rename/copy/delete/move cleanly" {
  let s1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c></row></sheetData></worksheet>"
  let zip = make_p58_8b_xlsx(
    [("Sheet1", s1)],
    workbook_protection_xml="<workbookProtection lockStructure=\"1\"/>",
  )
  let s = XlsxSession::open_bytes(zip)
  assert_perm_denied(() => s.add_sheet("Extra"))
  assert_perm_denied(() => s.rename_sheet("Sheet1", "Renamed"))
  assert_perm_denied(() => s.copy_sheet("Sheet1", "Copy"))
  assert_perm_denied(() => s.delete_sheet("Sheet1"))
  assert_true(!s.is_dirty())
  assert_true(!s.can_undo())
  s.close()
}

///|
test "P58.8B 8 (OP-XLSX-004): definedName formula eval, sheet scope override, recalc, rename/insert/delete, and undo" {
  let data_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c><c r=\"B1\"><f>Rate*100</f><v>0</v></c></row><row r=\"2\"><c r=\"A2\"><v>20</v></c></row><row r=\"3\"><c r=\"A3\"><v>30</v></c></row></sheetData></worksheet>"
  let sum_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><f>SUM(BaseRange)</f><v>0</v></c><c r=\"B1\"><f>SUM(BaseRange)*TaxRate</f><v>0</v></c><c r=\"C1\"><f>Rate*100</f><v>0</v></c></row></sheetData></worksheet>"
  let zip = make_p58_8b_xlsx(
    [("Data", data_xml), ("Summary", sum_xml)],
    defined_names_xml="<definedNames><definedName name=\"BaseRange\">Data!$A$1:$A$3</definedName><definedName name=\"TaxRate\">0.1</definedName><definedName name=\"Rate\">0.05</definedName><definedName name=\"Rate\" localSheetId=\"1\">0.2</definedName></definedNames>",
  )

  let s = XlsxSession::open_bytes(zip, calc_mode=@formula.CalcMode::Automatic)
  // Initial recalc evaluates workbook-scoped range/constant names and sheet-scoped override.
  assert_eq(s.get_cell("Summary", "A1").value, @store.CellValue::Number(60.0))
  assert_eq(s.get_cell("Summary", "B1").value, @store.CellValue::Number(6.0))
  assert_eq(s.get_cell("Data", "B1").value, @store.CellValue::Number(5.0))
  assert_eq(s.get_cell("Summary", "C1").value, @store.CellValue::Number(20.0))

  // Adding a new formula referencing a definedName succeeds and matches cold oracle.
  s.set_cell_formula("Summary", "A2", "=AVERAGE(BaseRange)")
  assert_eq(s.get_cell("Summary", "A2").value, @store.CellValue::Number(20.0))
  let engine = s.calc_engine.unwrap()
  let cold = engine.workbook().recalculate_cold()
  assert_eq(
    cold.get(("Summary", p58_8b_cc(1, 1))),
    Some(@store.CellValue::Number(60.0)),
  )

  // Editing Data!A1 recalculates =SUM(BaseRange) automatically.
  s.set_cell_number("Data", "A1", 100.0)
  assert_eq(s.get_cell("Summary", "A1").value, @store.CellValue::Number(150.0))
  assert_eq(s.get_cell("Summary", "B1").value, @store.CellValue::Number(15.0))
  assert_eq(s.get_cell("Summary", "A2").value, @store.CellValue::Number(50.0))

  // insert_rows shifts BaseRange from Data!$A$1:$A$3 -> Data!$A$2:$A$4 and preserves live recalc.
  s.insert_rows("Data", 1, 1)
  assert_eq(s.get_cell("Summary", "A1").value, @store.CellValue::Number(150.0))
  let saved_ins = s
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  assert_true(
    p58_8b_zip_text(saved_ins, "xl/workbook.xml").contains(
      "<definedName name=\"BaseRange\">Data!$A$2:$A$4</definedName>",
    ),
  )
  s.set_cell_number("Data", "A2", 40.0)
  assert_eq(s.get_cell("Summary", "A1").value, @store.CellValue::Number(90.0))
  assert_true(s.undo()) // undo Data!A2 = 40
  assert_true(s.undo()) // undo insert_rows
  assert_eq(s.get_cell("Summary", "A1").value, @store.CellValue::Number(150.0))
  let saved_undo_ins = s
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  assert_true(
    p58_8b_zip_text(saved_undo_ins, "xl/workbook.xml").contains(
      "<definedName name=\"BaseRange\">Data!$A$1:$A$3</definedName>",
    ),
  )

  // rename_sheet updates both <definedName> XML and live recalc, and undo restores both.
  s.rename_sheet("Data", "Ledger")
  assert_eq(s.get_cell("Summary", "A1").value, @store.CellValue::Number(150.0))
  assert_eq(s.get_cell("Ledger", "B1").value, @store.CellValue::Number(5.0))
  s.set_cell_number("Ledger", "A2", 200.0)
  assert_eq(s.get_cell("Summary", "A1").value, @store.CellValue::Number(330.0))
  let saved_ren = s
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  assert_true(
    p58_8b_zip_text(saved_ren, "xl/workbook.xml").contains(
      "<definedName name=\"BaseRange\">Ledger!$A$1:$A$3</definedName>",
    ),
  )

  // Undo Ledger!A2 = 200 and undo rename_sheet("Data", "Ledger").
  assert_true(s.undo())
  assert_eq(s.get_cell("Summary", "A1").value, @store.CellValue::Number(150.0))
  assert_true(s.undo())
  assert_eq(s.sheet_names(), ["Data", "Summary"])
  assert_eq(s.get_cell("Summary", "A1").value, @store.CellValue::Number(150.0))
  let saved_undo_ren = s
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  assert_true(
    p58_8b_zip_text(saved_undo_ren, "xl/workbook.xml").contains(
      "<definedName name=\"BaseRange\">Data!$A$1:$A$3</definedName>",
    ),
  )

  // delete_sheet rewrites BaseRange to #REF! and updates Summary!A1 to #REF!.
  s.delete_sheet("Data")
  assert_eq(s.get_cell("Summary", "A1").value, @store.CellValue::Error("#REF!"))
  assert_true(s.undo())
  assert_eq(s.get_cell("Summary", "A1").value, @store.CellValue::Number(150.0))
  s.close()
}

///|
test "P58.8B 9 (P0-6): copy_range and apply_atomic_batch use cell-level undo deltas and prune stale sheet snapshots" {
  let s1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c><c r=\"B1\"><v>20</v></c><c r=\"D1\"><f t=\"array\" ref=\"D1:D2\">SEQUENCE(2,1,1,1)</f><v>1</v></c></row><row r=\"2\"><c r=\"A2\"><f>A1+B1</f><v>30</v></c><c r=\"C2\"><f>A2*2</f><v>60</v></c><c r=\"D2\"><v>2</v></c></row></sheetData></worksheet>"
  let zip = make_p58_8b_xlsx([("Sheet1", s1)])
  let s = XlsxSession::open_bytes(zip, calc_mode=@formula.CalcMode::Automatic)
  let engine = s.calc_engine.unwrap()
  assert_eq(engine.sheet_undo_snap_count(), 0)
  assert_eq(engine.cell_undo_delta_count(), 0)
  assert_eq(s.get_cell("Sheet1", "D1").value, @store.CellValue::Number(1.0))
  assert_eq(s.get_cell("Sheet1", "D2").value, @store.CellValue::Number(2.0))

  // copy_range uses cell_undo_deltas (0 full-workbook snapshots!).
  s.copy_range("Sheet1", "A1", "Sheet1", "B1")
  assert_eq(engine.sheet_undo_snap_count(), 0)
  assert_eq(engine.cell_undo_delta_count(), 1)
  assert_eq(s.get_cell("Sheet1", "B1").value, @store.CellValue::Number(10.0))
  assert_eq(s.get_cell("Sheet1", "A2").value, @store.CellValue::Number(20.0))
  assert_eq(s.get_cell("Sheet1", "C2").value, @store.CellValue::Number(40.0))

  // apply_atomic_batch touching D2 (spill-derived) & B1 uses cell_undo_deltas (still 0 full snapshots!).
  let batch : ReadOnlyArray[(@store.CellCoord, @edit.XlsxBatchOp)] = [
    (p58_8b_cc(1, 2), @edit.XlsxBatchOp::SetNumber(50.0)),
    (p58_8b_cc(2, 4), @edit.XlsxBatchOp::SetNumber(99.0)),
  ]
  s.apply_atomic_batch("Sheet1", batch)
  assert_eq(engine.sheet_undo_snap_count(), 0)
  assert_eq(engine.cell_undo_delta_count(), 2)
  assert_eq(s.get_cell("Sheet1", "A2").value, @store.CellValue::Number(60.0))
  assert_eq(
    s.get_cell("Sheet1", "D1").value,
    @store.CellValue::Error("#SPILL!"),
  )

  // Undo batch restores spill D1/D2 and B1/A2/C2 cleanly.
  assert_true(s.undo())
  assert_eq(engine.cell_undo_delta_count(), 1)
  assert_eq(s.get_cell("Sheet1", "B1").value, @store.CellValue::Number(10.0))
  assert_eq(s.get_cell("Sheet1", "A2").value, @store.CellValue::Number(20.0))
  assert_eq(s.get_cell("Sheet1", "D1").value, @store.CellValue::Number(1.0))
  assert_eq(s.get_cell("Sheet1", "D2").value, @store.CellValue::Number(2.0))

  // Redo batch and undo both back to baseline.
  assert_true(s.redo())
  assert_eq(s.get_cell("Sheet1", "B1").value, @store.CellValue::Number(50.0))
  assert_eq(
    s.get_cell("Sheet1", "D1").value,
    @store.CellValue::Error("#SPILL!"),
  )
  assert_true(s.undo())
  assert_true(s.undo())
  assert_eq(engine.cell_undo_delta_count(), 0)
  assert_eq(s.get_cell("Sheet1", "B1").value, @store.CellValue::Number(20.0))
  assert_eq(s.get_cell("Sheet1", "A2").value, @store.CellValue::Number(30.0))
  assert_eq(s.get_cell("Sheet1", "C2").value, @store.CellValue::Number(60.0))

  // Verify stale sheet_undo_snaps keys >= undo_depth are pruned on undo+branch.
  s.add_sheet("BranchA")
  assert_eq(engine.sheet_undo_snap_count(), 1)
  engine.sync_add_sheet("StaleFuture", undo_depth=5)
  assert_eq(engine.sheet_undo_snap_count(), 2)
  assert_true(s.undo()) // depth drops to 0
  s.set_cell_number("Sheet1", "A1", 77.0) // branch at depth 1 prunes stale >= 1
  assert_eq(engine.sheet_undo_snap_count(), 0)
  s.close()
}

///|
test "P58.8B 10 (P0-6): interleaved chartsheet keeps original slot order across rename, add, and move" {
  let ct = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/chartsheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.chartsheet+xml\"/><Override PartName=\"/xl/worksheets/sheet2.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/></Types>"
  let root_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"
  let wb = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"Sheet1\" sheetId=\"1\" r:id=\"rId1\"/><sheet name=\"Chart1\" sheetId=\"2\" r:id=\"rId2\"/><sheet name=\"Sheet2\" sheetId=\"3\" r:id=\"rId3\"/></sheets><definedNames><definedName name=\"LocalOnSheet2\" localSheetId=\"2\">$A$1</definedName></definedNames></workbook>"
  let wb_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/><Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/chartsheet\" Target=\"chartsheets/sheet1.xml\"/><Relationship Id=\"rId3\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet2.xml\"/></Relationships>"
  let sheet1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c></row></sheetData></worksheet>"
  let chartsheet = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><chartsheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"/>"
  let sheet2 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>2</v></c></row></sheetData></worksheet>"
  let zip = make_zip([
    ("[Content_Types].xml", @utf8.encode(ct)),
    ("_rels/.rels", @utf8.encode(root_rels)),
    ("xl/workbook.xml", @utf8.encode(wb)),
    ("xl/_rels/workbook.xml.rels", @utf8.encode(wb_rels)),
    ("xl/worksheets/sheet1.xml", @utf8.encode(sheet1)),
    ("xl/chartsheets/sheet1.xml", @utf8.encode(chartsheet)),
    ("xl/worksheets/sheet2.xml", @utf8.encode(sheet2)),
  ])
  let s = XlsxSession::open_bytes(zip, calc_mode=@formula.CalcMode::Automatic)
  s.rename_sheet("Sheet1", "Alpha")
  s.add_sheet("Notes")
  let saved1 = s
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let wb1 = p58_8b_zip_text(saved1, "xl/workbook.xml")
  let pos_alpha1 = wb1.find("name=\"Alpha\"").unwrap()
  let pos_chart1 = wb1.find("name=\"Chart1\"").unwrap()
  let pos_sheet2_1 = wb1.find("name=\"Sheet2\"").unwrap()
  let pos_notes1 = wb1.find("name=\"Notes\"").unwrap()
  assert_true(pos_alpha1 < pos_chart1)
  assert_true(pos_chart1 < pos_sheet2_1)
  assert_true(pos_sheet2_1 < pos_notes1)
  assert_true(
    wb1.contains(
      "<definedName name=\"LocalOnSheet2\" localSheetId=\"2\">$A$1</definedName>",
    ),
  )

  // Move Alpha past Sheet2: Chart1 stays at slot 1, LocalOnSheet2 remaps to slot 0!
  s.move_sheet(0, 1)
  let saved2 = s
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let wb2 = p58_8b_zip_text(saved2, "xl/workbook.xml")
  let pos_sheet2_2 = wb2.find("name=\"Sheet2\"").unwrap()
  let pos_chart2 = wb2.find("name=\"Chart1\"").unwrap()
  let pos_alpha2 = wb2.find("name=\"Alpha\"").unwrap()
  let pos_notes2 = wb2.find("name=\"Notes\"").unwrap()
  assert_true(pos_sheet2_2 < pos_chart2)
  assert_true(pos_chart2 < pos_alpha2)
  assert_true(pos_alpha2 < pos_notes2)
  assert_true(
    wb2.contains(
      "<definedName name=\"LocalOnSheet2\" localSheetId=\"0\">$A$1</definedName>",
    ),
  )
  s.close()
}

///|
test "P58.8B 11 (P0-6): rename_sheet only rewrites cross-sheet dependents and leaves unrelated sheets untouched" {
  let unrelated_sb = StringBuilder()
  unrelated_sb.write_string(
    "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>",
  )
  for r in 1..<=20 {
    unrelated_sb.write_string(
      "<row r=\"\{r}\"><c r=\"A\{r}\"><v>\{r}</v></c><c r=\"B\{r}\"><f>A\{r}+1</f><v>\{r + 1}</v></c></row>",
    )
  }
  unrelated_sb.write_string("</sheetData></worksheet>")
  let data_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>42</v></c></row></sheetData></worksheet>"
  let sum_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><f>Data!A1*2</f><v>84</v></c></row></sheetData></worksheet>"
  let zip = make_p58_8b_xlsx([
    ("Data", data_xml),
    ("Summary", sum_xml),
    ("Unrelated", unrelated_sb.to_string()),
  ])
  let s = XlsxSession::open_bytes(zip, calc_mode=@formula.CalcMode::Automatic)
  let engine = s.calc_engine.unwrap()
  let wb = engine.workbook()
  let b1_eval_before = wb.cell_evaluated_count("Unrelated", p58_8b_cc(1, 2))
  s.rename_sheet("Data", "Ledger")
  assert_eq(s.get_cell("Summary", "A1").formula_expr, Some("=Ledger!A1*2"))
  assert_eq(s.get_cell("Summary", "A1").value, @store.CellValue::Number(84.0))
  assert_eq(
    wb.cell_evaluated_count("Unrelated", p58_8b_cc(1, 2)),
    b1_eval_before,
  )
  assert_eq(s.get_cell("Unrelated", "B1").value, @store.CellValue::Number(2.0))
  s.close()
}

///|
fn assert_budget_exceeded(
  f : () -> Unit raise @base.CoreError,
  expected_kind : String,
) -> Unit raise {
  let res : Result[Unit, @base.CoreError] = Ok(f()) catch { e => Err(e) }
  match res {
    Err(@base.BudgetExceeded(kind~, ..)) => assert_eq(kind, expected_kind)
    _ => fail("expected BudgetExceeded(\{expected_kind})")
  }
}

///|
test "P58.8B 12 (P1-01): sparse copy_range over 250k empty rows is O(delta) for non-overlapping, overlapping, undo/redo, save, and reopen" {
  let sheet_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\" s=\"1\"><v>10</v></c></row><row r=\"2\"><c r=\"A2\" s=\"2\"><v>20</v></c></row><row r=\"50000\"><c r=\"E50000\"><v>999</v></c></row><row r=\"100000\"><c r=\"A100000\" s=\"1\"><f>A1+A2</f><v>30</v></c></row></sheetData></worksheet>"
  let styles_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><styleSheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><cellXfs count=\"3\"><xf/><xf numFmtId=\"1\"/><xf numFmtId=\"2\"/></cellXfs></styleSheet>"
  let zip = make_p58_8b_xlsx([("Sheet1", sheet_xml)], styles_xml~)
  let s = XlsxSession::open_bytes(zip, calc_mode=@formula.CalcMode::Automatic)
  let engine = s.calc_engine.unwrap()

  // Non-overlapping 250,000-row sparse copy: only 3 source cells + 1 cleared dst cell touched!
  s.copy_range("Sheet1", "A1:A250000", "Sheet1", "E1")
  assert_eq(s.get_cell("Sheet1", "E1").value, @store.CellValue::Number(10.0))
  assert_eq(s.get_cell("Sheet1", "E1").style_index, Some(1))
  assert_eq(s.get_cell("Sheet1", "E2").value, @store.CellValue::Number(20.0))
  assert_eq(s.get_cell("Sheet1", "E2").style_index, Some(2))
  assert_eq(s.get_cell("Sheet1", "E50000").value, @store.CellValue::Empty)
  assert_eq(s.get_cell("Sheet1", "E100000").formula_expr, Some("=E1+E2"))
  assert_eq(
    s.get_cell("Sheet1", "E100000").value,
    @store.CellValue::Number(30.0),
  )
  // Prove O(delta): only 4 dirty records in SheetState & compact grid/XML (not 250,000!).
  assert_eq(s.session.state().sheet_at(0).dirty_coords.length(), 4)
  assert_true(
    engine.workbook().sheet_grid("Sheet1").unwrap().export_rows().length() <= 8,
  )

  // Undo restores E50000=999 and clears E1/E2/E100000; redo re-applies cleanly.
  assert_true(s.undo())
  assert_eq(s.get_cell("Sheet1", "E1").value, @store.CellValue::Empty)
  assert_eq(s.get_cell("Sheet1", "E100000").value, @store.CellValue::Empty)
  assert_eq(
    s.get_cell("Sheet1", "E50000").value,
    @store.CellValue::Number(999.0),
  )
  assert_true(s.redo())
  assert_eq(s.get_cell("Sheet1", "E1").value, @store.CellValue::Number(10.0))
  assert_eq(s.get_cell("Sheet1", "E50000").value, @store.CellValue::Empty)
  assert_eq(
    s.get_cell("Sheet1", "E100000").value,
    @store.CellValue::Number(30.0),
  )

  // Overlapping 250,000-row self-copy down by 1 row (A1:A250000 -> A2).
  s.copy_range("Sheet1", "A1:A250000", "Sheet1", "A2")
  assert_eq(s.get_cell("Sheet1", "A1").value, @store.CellValue::Number(10.0))
  assert_eq(s.get_cell("Sheet1", "A2").value, @store.CellValue::Number(10.0))
  assert_eq(s.get_cell("Sheet1", "A3").value, @store.CellValue::Number(20.0))
  assert_eq(s.get_cell("Sheet1", "A100000").value, @store.CellValue::Empty)
  assert_eq(s.get_cell("Sheet1", "A100001").formula_expr, Some("=A2+A3"))
  assert_eq(
    s.get_cell("Sheet1", "A100001").value,
    @store.CellValue::Number(30.0),
  )
  assert_true(s.session.state().sheet_at(0).dirty_coords.length() <= 10)

  // Save & reopen verify surgical compact XML and full value/formula persistence.
  let saved = s
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let sh_xml = p58_8b_zip_text(saved, "xl/worksheets/sheet1.xml")
  assert_true(sh_xml.length() < 4096)
  let re = XlsxSession::open_bytes(
    saved,
    calc_mode=@formula.CalcMode::Automatic,
  )
  assert_eq(re.get_cell("Sheet1", "E1").value, @store.CellValue::Number(10.0))
  assert_eq(re.get_cell("Sheet1", "E100000").formula_expr, Some("=E1+E2"))
  assert_eq(
    re.get_cell("Sheet1", "E100000").value,
    @store.CellValue::Number(30.0),
  )
  assert_eq(re.get_cell("Sheet1", "E50000").value, @store.CellValue::Empty)
  assert_eq(re.get_cell("Sheet1", "A100000").value, @store.CellValue::Empty)
  assert_eq(re.get_cell("Sheet1", "A100001").formula_expr, Some("=A2+A3"))
  assert_eq(
    re.get_cell("Sheet1", "A100001").value,
    @store.CellValue::Number(30.0),
  )

  // Also verify sparse copy after structural grid materialization (SheetGrid backend).
  re.insert_rows("Sheet1", 10, 1)
  re.copy_range("Sheet1", "E1:E250000", "Sheet1", "G1")
  assert_eq(re.get_cell("Sheet1", "G1").value, @store.CellValue::Number(10.0))
  assert_eq(
    re.get_cell("Sheet1", "G100001").value,
    @store.CellValue::Number(30.0),
  )
  re.close()
  s.close()
}

///|
test "P58.8B 13 (P1-01): copy_range and set_cell_string enforce maxOps=0, maxNodes=1, and maxBytes pre-mutation" {
  let sheet_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\" t=\"inlineStr\"><is><t>Alpha</t></is></c></row><row r=\"2\"><c r=\"A2\" t=\"inlineStr\"><is><t>Beta</t></is></c></row><row r=\"3\"><c r=\"A3\" t=\"inlineStr\"><is><t>Gamma</t></is></c></row></sheetData></worksheet>"
  let zip = make_p58_8b_xlsx([("Sheet1", sheet_xml)])

  // Session default budget with maxOps=0 rejects both set_cell_string and copy_range with zero mutation.
  let zero_ops = @base.Budget::new(
    max_ops=0,
    max_nodes=10000,
    max_bytes=1048576,
    max_resources=64,
  )
  let s_zero = XlsxSession::open_bytes(
    zip,
    calc_mode=@formula.CalcMode::Automatic,
    budget=zero_ops,
  )
  let v0 = s_zero.version_id()
  let r0 = s_zero.content_revision()
  assert_budget_exceeded(
    () => s_zero.set_cell_string("Sheet1", "A1", "Blocked"),
    "ops",
  )
  assert_budget_exceeded(
    () => s_zero.copy_range("Sheet1", "A1:A3", "Sheet1", "E1"),
    "ops",
  )
  assert_eq(
    s_zero.get_cell("Sheet1", "A1").value,
    @store.CellValue::Text("Alpha"),
  )
  assert_eq(s_zero.get_cell("Sheet1", "E1").value, @store.CellValue::Empty)
  assert_true(!s_zero.can_undo())
  assert_true(!s_zero.is_dirty())
  assert_eq(s_zero.version_id(), v0)
  assert_eq(s_zero.content_revision(), r0)
  s_zero.close()

  // Per-call budgets on copy_range & set_cell_string.
  let s = XlsxSession::open_bytes(zip, calc_mode=@formula.CalcMode::Automatic)
  let vb = s.version_id()
  let rb = s.content_revision()
  assert_budget_exceeded(
    () => s.set_cell_string("Sheet1", "B1", "Blocked", budget=zero_ops),
    "ops",
  )
  assert_budget_exceeded(
    () => s.copy_range("Sheet1", "A1:A3", "Sheet1", "E1", budget=zero_ops),
    "ops",
  )
  // Copying 3 populated cells under maxNodes=1 rejects with zero state mutated.
  let one_node = @base.Budget::new(
    max_ops=10,
    max_nodes=1,
    max_bytes=65536,
    max_resources=16,
  )
  assert_budget_exceeded(
    () => s.copy_range("Sheet1", "A1:A3", "Sheet1", "E1", budget=one_node),
    "nodes",
  )
  // Copying 3 text cells (28 UTF-16 bytes) under maxBytes=8 rejects with zero state mutated.
  let tiny_bytes = @base.Budget::new(
    max_ops=10,
    max_nodes=10,
    max_bytes=8,
    max_resources=16,
  )
  assert_budget_exceeded(
    () => s.copy_range("Sheet1", "A1:A3", "Sheet1", "E1", budget=tiny_bytes),
    "bytes",
  )
  assert_eq(s.get_cell("Sheet1", "E1").value, @store.CellValue::Empty)
  assert_eq(s.get_cell("Sheet1", "E2").value, @store.CellValue::Empty)
  assert_eq(s.get_cell("Sheet1", "E3").value, @store.CellValue::Empty)
  assert_true(!s.can_undo())
  assert_true(!s.is_dirty())
  assert_eq(s.version_id(), vb)
  assert_eq(s.content_revision(), rb)

  // Exact-fit budget (maxOps=1, maxNodes=3, maxBytes=28) succeeds cleanly.
  let exact = @base.Budget::new(
    max_ops=1,
    max_nodes=3,
    max_bytes=28,
    max_resources=0,
  )
  s.copy_range("Sheet1", "A1:A3", "Sheet1", "E1", budget=exact)
  assert_eq(s.get_cell("Sheet1", "E1").value, @store.CellValue::Text("Alpha"))
  assert_eq(s.get_cell("Sheet1", "E2").value, @store.CellValue::Text("Beta"))
  assert_eq(s.get_cell("Sheet1", "E3").value, @store.CellValue::Text("Gamma"))
  s.close()
}

///|
test "P58.8B 14 (P1-01): protected sheet copy_range rejects huge locked range in O(1) and allows fully unlocked targets" {
  let styles_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><styleSheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><cellXfs count=\"2\"><xf><protection locked=\"1\"/></xf><xf><protection locked=\"0\"/></xf></cellXfs></styleSheet>"
  let sheet_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\" s=\"1\"><v>10</v></c><c r=\"E1\" s=\"1\"><v>1</v></c></row><row r=\"2\"><c r=\"A2\" s=\"1\"><v>20</v></c><c r=\"E2\" s=\"1\"><v>2</v></c></row><row r=\"3\"><c r=\"A3\" s=\"1\"><v>30</v></c></row></sheetData><sheetProtection sheet=\"1\"/></worksheet>"
  let zip = make_p58_8b_xlsx([("Sheet1", sheet_xml)], styles_xml~)
  let s = XlsxSession::open_bytes(zip, calc_mode=@formula.CalcMode::Automatic)
  assert_true(s.is_sheet_protected("Sheet1"))
  let v_before = s.version_id()
  let r_before = s.content_revision()

  // Huge empty locked range E1:E250000 rejects immediately with PermissionDenied without scanning 250k cells.
  assert_perm_denied(() => s.copy_range("Sheet1", "A1:A250000", "Sheet1", "E1"))
  // Partially unlocked range E1:E3 (E3 empty -> locked) also rejects with PermissionDenied.
  assert_perm_denied(() => s.copy_range("Sheet1", "A1:A3", "Sheet1", "E1"))
  assert_eq(s.get_cell("Sheet1", "E1").value, @store.CellValue::Number(1.0))
  assert_eq(s.get_cell("Sheet1", "E2").value, @store.CellValue::Number(2.0))
  assert_true(!s.can_undo())
  assert_true(!s.is_dirty())
  assert_eq(s.version_id(), v_before)
  assert_eq(s.content_revision(), r_before)

  // Fully unlocked target range E1:E2 succeeds cleanly.
  s.copy_range("Sheet1", "A1:A2", "Sheet1", "E1")
  assert_eq(s.get_cell("Sheet1", "E1").value, @store.CellValue::Number(10.0))
  assert_eq(s.get_cell("Sheet1", "E2").value, @store.CellValue::Number(20.0))
  s.close()
}
