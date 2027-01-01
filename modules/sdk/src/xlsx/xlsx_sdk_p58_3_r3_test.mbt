///|
/// P58.3 Round 3 regression, structural save, `<mergeCells>`, chart `<c:f>`/`<c:strRef>`,
/// derived output identity (`output_epoch`), `AxisTransformUndoDelta` scaling,
/// unmigrated feature guard, and G07 oracle tests.

///|
test "R3 1 (P0-01): plain SDK insert_rows shifts cells & merges, and rejects sheets with formulas" {
  let plain_sheet = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c></row></sheetData><mergeCells count=\"1\"><mergeCell ref=\"A1:B1\"/></mergeCells></worksheet>"
  let (plain_zip, _) = make_calc_xlsx(plain_sheet)
  let s = @xlsx.XlsxSession::open_bytes(plain_zip)
  s.insert_rows("Data", 1, 1)
  assert_true(s.is_dirty())
  assert_eq(s.get_cell("Data", "A1").value, @store.CellValue::Empty)
  assert_eq(s.get_cell("Data", "A2").value, @store.CellValue::Number(10.0))
  let saved = s
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let xml = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved, "xl/worksheets/sheet1.xml"),
  ).source()
  assert_true(
    xml.contains(
      "<mergeCells count=\"1\"><mergeCell ref=\"A2:B2\"/></mergeCells>",
    ),
  )
  let re = @xlsx.XlsxSession::open_bytes(saved)
  assert_eq(re.get_cell("Data", "A1").value, @store.CellValue::Empty)
  assert_eq(re.get_cell("Data", "A2").value, @store.CellValue::Number(10.0))
  let re_c = @spxlsx.XlsxContainer::open_bytes(saved)
  let (loaded_re, _) = re_c.load_sheet(re_c.initial_state().sheet_at(0))
  assert_eq(loaded_re.merge_ranges().length(), 1)
  assert_eq(loaded_re.merge_ranges()[0].to_ref(), "A2:B2")

  // Plain SDK rejects insert_rows on a sheet with formulas without dirtying session.
  let f_sheet = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c><c r=\"B1\"><f>A1+1</f><v>11</v></c></row></sheetData></worksheet>"
  let (f_zip, _) = make_calc_xlsx(f_sheet)
  let fs = @xlsx.XlsxSession::open_bytes(f_zip)
  let mut saw_err = false
  fs.insert_rows("Data", 1, 1) catch {
    @base.ResourceViolation(reason~, ..) =>
      saw_err = reason.contains("formula_recalc_not_delivered")
    _ => ()
  }
  assert_true(saw_err)
  assert_true(!fs.is_dirty())
  fs.close()

  // Plain SDK also rejects insert_rows when a chart derived dependency references the sheet.
  let chart1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><c:chartSpace xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\"><c:chart><c:plotArea><c:barChart><c:ser><c:val><c:numRef><c:f>Data!$A$1:$A$1</c:f><c:numCache><c:ptCount val=\"1\"/><c:pt idx=\"0\"><c:v>10</c:v></c:pt></c:numCache></c:numRef></c:val></c:ser></c:barChart></c:plotArea></c:chart></c:chartSpace>"
  let (c_zip, _) = make_calc_xlsx(plain_sheet, chart1_xml=Some(chart1))
  let cs = @xlsx.XlsxSession::open_bytes(c_zip)
  let mut saw_chart_err = false
  cs.insert_rows("Data", 1, 1) catch {
    @base.ResourceViolation(reason~, ..) =>
      saw_chart_err = reason.contains("derived_cache_recalc_not_delivered")
    _ => ()
  }
  assert_true(saw_chart_err)
  assert_true(!cs.is_dirty())
  cs.close()
}

///|
test "R3 2 (P0-02): calc mode mergeCells insert, shrink, drop, undo, and oracle checks" {
  let sheet1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c></row><row r=\"3\"><c r=\"A3\"><v>30</v></c></row></sheetData><mergeCells count=\"2\"><mergeCell ref=\"A1:B1\"/><mergeCell ref=\"A3:A4\"/></mergeCells><pageMargins left=\"0.7\" right=\"0.7\" top=\"0.75\" bottom=\"0.75\" header=\"0.3\" footer=\"0.3\"/></worksheet>"
  let (zip, _) = make_calc_xlsx(sheet1)
  let s = @xlsx.XlsxSession::open_bytes(
    zip,
    calc_mode=@formula.CalcMode::Automatic,
  )
  // Insert row 1: A1:B1 -> A2:B2, A3:A4 -> A4:A5.
  s.insert_rows("Data", 1, 1)
  let saved1 = s
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  assert_eq(s.verify_saved_bytes_oracle(saved1), [])
  let xml1 = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved1, "xl/worksheets/sheet1.xml"),
  ).source()
  assert_true(xml1.contains("<mergeCell ref=\"A2:B2\"/>"))
  assert_true(xml1.contains("<mergeCell ref=\"A4:A5\"/>"))
  // Verify XSD ordering: mergeCells stays before pageMargins.
  assert_true(
    xml1.find("<mergeCells").unwrap() < xml1.find("<pageMargins").unwrap(),
  )

  // Delete row 2: drops A2:B2 completely, shifts A4:A5 -> A3:A4.
  s.delete_rows("Data", 2, 1)
  let saved2 = s
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  assert_eq(s.verify_saved_bytes_oracle(saved2), [])
  let xml2 = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved2, "xl/worksheets/sheet1.xml"),
  ).source()
  assert_true(!xml2.contains("A2:B2"))
  assert_true(
    xml2.contains("<mergeCells count=\"1\"><mergeCell ref=\"A3:A4\"/>"),
  )

  // Delete row 3: shrinks A3:A4 -> degenerate 1x1 A3, omitted from <mergeCells>.
  s.delete_rows("Data", 3, 1)
  let saved3 = s
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  assert_eq(s.verify_saved_bytes_oracle(saved3), [])
  let xml3 = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved3, "xl/worksheets/sheet1.xml"),
  ).source()
  assert_true(!xml3.contains("<mergeCells"))

  // Delete row 3 again: removes remaining merge completely and deletes <mergeCells>.
  s.delete_rows("Data", 3, 1)
  let saved4 = s
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  assert_eq(s.verify_saved_bytes_oracle(saved4), [])
  let xml4 = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved4, "xl/worksheets/sheet1.xml"),
  ).source()
  assert_true(!xml4.contains("<mergeCells"))

  // Undo all 4 edits restores exact initial merges A1:B1 and A3:A4.
  assert_true(s.undo())
  assert_true(s.undo())
  assert_true(s.undo())
  assert_true(s.undo())
  assert_true(!s.is_dirty())
  let saved_u = s
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  assert_eq(s.verify_saved_bytes_oracle(saved_u), [])
  let xml_u = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved_u, "xl/worksheets/sheet1.xml"),
  ).source()
  assert_true(xml_u.contains("<mergeCell ref=\"A1:B1\"/>"))
  assert_true(xml_u.contains("<mergeCell ref=\"A3:A4\"/>"))

  // Oracle Invariant 5 catches tampered <mergeCells> in saved bytes.
  let tampered = replace_zip_entry_text(
    saved1, "xl/worksheets/sheet1.xml", "ref=\"A2:B2\"", "ref=\"A9:B9\"",
  )
  let mismatches = s.verify_saved_bytes_oracle(tampered)
  assert_true(!mismatches.is_empty())
  s.close()
}

///|
test "R3 3 (P0-03): Manual R1 cannot clear Automatic R2 or recalculated Manual R2" {
  let sheet1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c><c r=\"B1\"><f>A1*2</f><v>2</v></c></row></sheetData></worksheet>"
  let (zip, _) = make_calc_xlsx(sheet1)
  let s1 = @xlsx.XlsxSession::open_bytes(
    zip,
    calc_mode=@formula.CalcMode::Manual,
  )
  s1.set_cell_number("Data", "A1", 7.0)
  let r1 = s1.prepare_save(target=@common.SaveTarget::Primary("primary"))
  s1.set_calc_mode(@formula.CalcMode::Automatic)
  let r2 = s1.prepare_save(target=@common.SaveTarget::Primary("primary"))
  assert_true(r1.version_id() != r2.version_id())
  assert_true(r1.content_hash() != r2.content_hash())
  assert_true(r1.state_identity() != r2.state_identity())
  let ack1 = s1.acknowledge_save(
    @common.SaveReceipt::new(
      request_seq=r1.request_seq(),
      doc_id=r1.doc_id(),
      source_id=r1.source_id(),
      target=r1.target(),
      version_id=r1.version_id(),
      content_hash=r1.content_hash(),
      outcome=@common.SaveOutcome::Confirmed,
    ),
  )
  match ack1 {
    @common.AckResult::StillDirty(..) => ()
    _ => fail("expected StillDirty for R1")
  }
  assert_true(s1.is_dirty())
  let ack2 = s1.acknowledge_save(
    @common.SaveReceipt::new(
      request_seq=r2.request_seq(),
      doc_id=r2.doc_id(),
      source_id=r2.source_id(),
      target=r2.target(),
      version_id=r2.version_id(),
      content_hash=r2.content_hash(),
      outcome=@common.SaveOutcome::Confirmed,
    ),
  )
  assert_eq(ack2, @common.AckResult::DirtyCleared)
  assert_true(!s1.is_dirty())
  s1.close()

  // Still-Manual recalculate() also bumps output epoch so stale Manual R1 cannot clear R2.
  let s2 = @xlsx.XlsxSession::open_bytes(
    zip,
    calc_mode=@formula.CalcMode::Manual,
  )
  s2.set_cell_number("Data", "A1", 7.0)
  let m1 = s2.prepare_save(target=@common.SaveTarget::Primary("primary"))
  ignore(s2.recalculate())
  let m2 = s2.prepare_save(target=@common.SaveTarget::Primary("primary"))
  assert_true(m1.version_id() != m2.version_id())
  assert_true(m1.content_hash() != m2.content_hash())
  assert_true(m1.state_identity() != m2.state_identity())
  let m_ack1 = s2.acknowledge_save(
    @common.SaveReceipt::new(
      request_seq=m1.request_seq(),
      doc_id=m1.doc_id(),
      source_id=m1.source_id(),
      target=m1.target(),
      version_id=m1.version_id(),
      content_hash=m1.content_hash(),
      outcome=@common.SaveOutcome::Confirmed,
    ),
  )
  match m_ack1 {
    @common.AckResult::StillDirty(..) => ()
    _ => fail("expected StillDirty for stale Manual R1")
  }
  assert_true(s2.is_dirty())
  let m_ack2 = s2.acknowledge_save(
    @common.SaveReceipt::new(
      request_seq=m2.request_seq(),
      doc_id=m2.doc_id(),
      source_id=m2.source_id(),
      target=m2.target(),
      version_id=m2.version_id(),
      content_hash=m2.content_hash(),
      outcome=@common.SaveOutcome::Confirmed,
    ),
  )
  assert_eq(m_ack2, @common.AckResult::DirtyCleared)
  assert_true(!s2.is_dirty())
  s2.close()
}

///|
test "R3 4 (A-01): insert_rows -> set A2=9 -> undo -> undo -> redo -> redo -> save -> reopen yields B2=10" {
  let sheet1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c><c r=\"B1\"><f>A1+1</f><v>11</v></c></row></sheetData></worksheet>"
  let (zip, _) = make_calc_xlsx(sheet1)
  let s = @xlsx.XlsxSession::open_bytes(
    zip,
    calc_mode=@formula.CalcMode::Automatic,
  )
  s.insert_rows("Data", 1, 1)
  s.set_cell_number("Data", "A2", 9.0)
  assert_eq(s.get_cell("Data", "B2").value, @store.CellValue::Number(10.0))
  assert_true(s.undo())
  assert_true(s.undo())
  assert_true(!s.is_dirty())
  assert_eq(s.get_cell("Data", "A1").value, @store.CellValue::Number(10.0))
  assert_eq(s.get_cell("Data", "B1").value, @store.CellValue::Number(11.0))
  assert_true(s.redo())
  assert_true(s.redo())
  assert_eq(s.get_cell("Data", "B2").value, @store.CellValue::Number(10.0))
  let saved = s
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  assert_eq(s.verify_saved_bytes_oracle(saved), [])
  let re = @xlsx.XlsxSession::open_bytes(saved)
  assert_eq(re.get_cell("Data", "B2").value, @store.CellValue::Number(10.0))
  assert_eq(re.get_cell("Data", "B2").formula_expr, Some("A2+1"))
  re.close()
  s.close()
}

///|
test "R3 5 (P0-02): chart <c:numRef> & <c:strRef> shift on insert_rows/insert_cols, invalidate on delete, and restore on undo" {
  let sheet1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c><c r=\"B1\" t=\"inlineStr\"><is><t>Jan</t></is></c></row><row r=\"2\"><c r=\"A2\"><v>20</v></c><c r=\"B2\" t=\"inlineStr\"><is><t>Feb</t></is></c></row></sheetData></worksheet>"
  let chart1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><c:chartSpace xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\"><c:chart><c:plotArea><c:barChart><c:ser><c:cat><c:strRef><c:f>Data!$B$1:$B$2</c:f><c:strCache><c:ptCount val=\"2\"/><c:pt idx=\"0\"><c:v>Jan</c:v></c:pt><c:pt idx=\"1\"><c:v>Feb</c:v></c:pt></c:strCache></c:strRef></c:cat><c:val><c:numRef><c:f>Data!$A$1:$A$2</c:f><c:numCache><c:ptCount val=\"2\"/><c:pt idx=\"0\"><c:v>10</c:v></c:pt><c:pt idx=\"1\"><c:v>20</c:v></c:pt></c:numCache></c:numRef></c:val></c:ser></c:barChart></c:plotArea></c:chart></c:chartSpace>"
  let (zip, _) = make_calc_xlsx(sheet1, chart1_xml=Some(chart1))
  let s = @xlsx.XlsxSession::open_bytes(
    zip,
    calc_mode=@formula.CalcMode::Automatic,
  )
  // insert_rows(1, 1): $A$1:$A$2 -> $A$2:$A$3, $B$1:$B$2 -> $B$2:$B$3.
  s.insert_rows("Data", 1, 1)
  let saved_r = s
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let chart_r = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved_r, "xl/charts/chart1.xml"),
  ).source()
  assert_true(chart_r.contains("<c:f>Data!$A$2:$A$3</c:f>"))
  assert_true(chart_r.contains("<c:f>Data!$B$2:$B$3</c:f>"))
  assert_true(chart_r.contains("<c:pt idx=\"0\"><c:v>10</c:v></c:pt>"))
  assert_true(chart_r.contains("<c:pt idx=\"1\"><c:v>20</c:v></c:pt>"))
  assert_true(chart_r.contains("<c:pt idx=\"0\"><c:v>Jan</c:v></c:pt>"))
  assert_true(chart_r.contains("<c:pt idx=\"1\"><c:v>Feb</c:v></c:pt>"))
  assert_eq(s.verify_saved_bytes_oracle(saved_r), [])

  // Undo restores exact original references $A$1:$A$2 and $B$1:$B$2.
  assert_true(s.undo())
  let saved_ur = s
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let chart_ur = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved_ur, "xl/charts/chart1.xml"),
  ).source()
  assert_true(chart_ur.contains("<c:f>Data!$A$1:$A$2</c:f>"))
  assert_true(chart_ur.contains("<c:f>Data!$B$1:$B$2</c:f>"))
  assert_eq(s.verify_saved_bytes_oracle(saved_ur), [])

  // insert_cols(1, 1): $A$1:$A$2 -> $B$1:$B$2, $B$1:$B$2 -> $C$1:$C$2.
  s.insert_cols("Data", 1, 1)
  let saved_c = s
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let chart_c = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved_c, "xl/charts/chart1.xml"),
  ).source()
  assert_true(chart_c.contains("<c:f>Data!$B$1:$B$2</c:f>"))
  assert_true(chart_c.contains("<c:f>Data!$C$1:$C$2</c:f>"))
  assert_eq(s.verify_saved_bytes_oracle(saved_c), [])
  assert_true(s.undo())

  // Deleting rows 1..2 invalidates both chart refs to #REF! and omits caches; undo restores!
  s.delete_rows("Data", 1, 2)
  let saved_inv = s
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let chart_inv = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved_inv, "xl/charts/chart1.xml"),
  ).source()
  assert_true(chart_inv.contains("<c:f>Data!#REF!</c:f>"))
  assert_true(!chart_inv.contains("numCache"))
  assert_true(!chart_inv.contains("strCache"))
  assert_eq(s.verify_saved_bytes_oracle(saved_inv), [])
  assert_true(s.undo())
  let saved_rest = s
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let chart_rest = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved_rest, "xl/charts/chart1.xml"),
  ).source()
  assert_true(chart_rest.contains("<c:f>Data!$A$1:$A$2</c:f>"))
  assert_eq(s.verify_saved_bytes_oracle(saved_rest), [])

  // Oracle Invariant 6 detects tampered chart formula or stale numCache.
  let tampered_chart = replace_zip_entry_text(
    saved_r, "xl/charts/chart1.xml", "Data!$A$2:$A$3", "Data!$A$9:$A$10",
  )
  assert_true(!s.verify_saved_bytes_oracle(tampered_chart).is_empty())
  s.close()
}

///|
test "R3 6 (A-01): BigSheet (500 formulas) + SmallSheet (3 formulas) delete_rows visits <= 5 formulas" {
  let big_buf = StringBuilder()
  big_buf.write_string(
    "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>",
  )
  for r in 1..<=500 {
    big_buf.write_string(
      "<row r=\"\{r}\"><c r=\"A\{r}\"><v>\{r}</v></c><c r=\"B\{r}\"><f>A\{r}*2</f><v>\{r * 2}</v></c></row>",
    )
  }
  big_buf.write_string("</sheetData></worksheet>")
  let small_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c><c r=\"B1\"><f>A1+1</f><v>11</v></c></row><row r=\"2\"><c r=\"A2\"><v>20</v></c><c r=\"B2\"><f>A2+1</f><v>21</v></c></row><row r=\"3\"><c r=\"A3\"><v>30</v></c><c r=\"B3\"><f>A3+1</f><v>31</v></c></row></sheetData></worksheet>"
  let ct = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/worksheets/sheet2.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/></Types>"
  let root_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"
  let wb = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"BigSheet\" sheetId=\"1\" r:id=\"rId1\"/><sheet name=\"SmallSheet\" sheetId=\"2\" r:id=\"rId2\"/></sheets></workbook>"
  let wb_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/><Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet2.xml\"/></Relationships>"
  let zip = make_zip([
    ("[Content_Types].xml", @utf8.encode(ct)),
    ("_rels/.rels", @utf8.encode(root_rels)),
    ("xl/workbook.xml", @utf8.encode(wb)),
    ("xl/_rels/workbook.xml.rels", @utf8.encode(wb_rels)),
    ("xl/worksheets/sheet1.xml", @utf8.encode(big_buf.to_string())),
    ("xl/worksheets/sheet2.xml", @utf8.encode(small_xml)),
  ])
  let s = @xlsx.XlsxSession::open_bytes(
    zip,
    calc_mode=@formula.CalcMode::Automatic,
  )
  s.delete_rows("SmallSheet", 2, 1)
  assert_true(s.last_structural_visited_formulas() <= 5)
  assert_eq(
    s.get_cell("SmallSheet", "B2").value,
    @store.CellValue::Number(31.0),
  )
  assert_true(s.undo())
  assert_true(!s.is_dirty())
  assert_eq(
    s.get_cell("SmallSheet", "B2").value,
    @store.CellValue::Number(21.0),
  )
  assert_eq(
    s.get_cell("SmallSheet", "B3").value,
    @store.CellValue::Number(31.0),
  )
  assert_eq(
    s.get_cell("BigSheet", "B500").value,
    @store.CellValue::Number(1000.0),
  )
  s.close()
}

///|
test "R3 7 (P0-02): worksheet with <autoFilter> rejects insert_rows pre-commit with is_dirty() == false" {
  let sheet1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c><c r=\"B1\"><v>2</v></c></row><row r=\"2\"><c r=\"A2\"><v>3</v></c><c r=\"B2\"><v>4</v></c></row></sheetData><autoFilter ref=\"A1:B2\"/></worksheet>"
  let (zip, _) = make_calc_xlsx(sheet1)
  let s_plain = @xlsx.XlsxSession::open_bytes(zip)
  let mut saw_plain = false
  s_plain.insert_rows("Data", 1, 1) catch {
    @base.ResourceViolation(reason~, ..) =>
      saw_plain = reason.contains("unsupported_structural_migration")
    _ => ()
  }
  assert_true(saw_plain)
  assert_true(!s_plain.is_dirty())
  s_plain.close()

  let s_calc = @xlsx.XlsxSession::open_bytes(
    zip,
    calc_mode=@formula.CalcMode::Automatic,
  )
  let mut saw_calc = false
  s_calc.insert_rows("Data", 1, 1) catch {
    @base.ResourceViolation(reason~, ..) =>
      saw_calc = reason.contains("unsupported_structural_migration")
    _ => ()
  }
  assert_true(saw_calc)
  assert_true(!s_calc.is_dirty())
  s_calc.close()
}

///|
test "R3 8 (SR-1): clean Manual open/switch stays clean and session.version_id matches SaveRequest" {
  let sheet1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>3</v></c><c r=\"B1\"><f>A1+1</f><v>4</v></c></row></sheetData></worksheet>"
  let (zip, _) = make_calc_xlsx(sheet1)

  let s_clean_auto = @xlsx.XlsxSession::open_bytes(
    zip,
    calc_mode=@formula.CalcMode::Automatic,
  )
  assert_true(!s_clean_auto.is_dirty())
  s_clean_auto.set_calc_mode(@formula.CalcMode::Manual)
  assert_true(!s_clean_auto.is_dirty())
  s_clean_auto.close()

  let s = @xlsx.XlsxSession::open_bytes(
    zip,
    calc_mode=@formula.CalcMode::Manual,
  )
  assert_true(!s.is_dirty())
  s.set_cell_number("Data", "A1", 9.0)
  assert_true(s.is_dirty())
  let r1 = s.prepare_save(target=@common.SaveTarget::Primary("primary"))
  assert_eq(s.version_id(), r1.version_id())
  let ack1 = s.acknowledge_save(
    @common.SaveReceipt::new(
      request_seq=r1.request_seq(),
      doc_id=r1.doc_id(),
      source_id=r1.source_id(),
      target=r1.target(),
      version_id=r1.version_id(),
      content_hash=r1.content_hash(),
      outcome=@common.SaveOutcome::Confirmed,
    ),
  )
  assert_eq(ack1, @common.AckResult::DirtyCleared)
  assert_true(!s.is_dirty())

  let v_before = s.version_id()
  let rev_before = s.content_revision()
  s.set_calc_mode(@formula.CalcMode::Automatic)
  assert_true(s.is_dirty())
  assert_true(s.version_id() != v_before)
  assert_true(s.content_revision() != rev_before)
  let r2 = s.prepare_save(target=@common.SaveTarget::Primary("primary"))
  assert_eq(s.version_id(), r2.version_id())
  let ack2 = s.acknowledge_save(
    @common.SaveReceipt::new(
      request_seq=r2.request_seq(),
      doc_id=r2.doc_id(),
      source_id=r2.source_id(),
      target=r2.target(),
      version_id=r2.version_id(),
      content_hash=r2.content_hash(),
      outcome=@common.SaveOutcome::Confirmed,
    ),
  )
  assert_eq(ack2, @common.AckResult::DirtyCleared)
  assert_true(!s.is_dirty())
  assert_eq(s.last_confirmed_version(), Some(s.version_id()))
  s.close()
}

///|
test "R3 9 (SR-2): chart workbook insert_rows -> undo in Automatic clears dirty state and passes oracle" {
  let sheet1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c></row><row r=\"2\"><c r=\"A2\"><v>20</v></c></row></sheetData></worksheet>"
  let chart1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><c:chartSpace xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\"><c:chart><c:plotArea><c:barChart><c:ser><c:val><c:numRef><c:f>Data!$A$1:$A$2</c:f><c:numCache><c:ptCount val=\"2\"/><c:pt idx=\"0\"><c:v>10</c:v></c:pt><c:pt idx=\"1\"><c:v>20</c:v></c:pt></c:numCache></c:numRef></c:val></c:ser></c:barChart></c:plotArea></c:chart></c:chartSpace>"
  let (zip, _) = make_calc_xlsx(sheet1, chart1_xml=Some(chart1))
  let s = @xlsx.XlsxSession::open_bytes(
    zip,
    calc_mode=@formula.CalcMode::Automatic,
  )
  s.insert_rows("Data", 1, 1)
  assert_true(s.is_dirty())
  assert_true(s.undo())
  assert_true(!s.is_dirty())
  let saved = s
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  assert_eq(s.verify_saved_bytes_oracle(saved), [])
  let chart_xml = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved, "xl/charts/chart1.xml"),
  ).source()
  assert_true(chart_xml.contains("<c:f>Data!$A$1:$A$2</c:f>"))
  assert_true(chart_xml.contains("<c:pt idx=\"0\"><c:v>10</c:v></c:pt>"))
  assert_true(chart_xml.contains("<c:pt idx=\"1\"><c:v>20</c:v></c:pt>"))
  s.close()
}

///|
test "R3 10 (SR-3 & SR-4): plain insert_rows + enable_calculation shifts cells and preserves rich-text <si>" {
  let plain_sheet = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c></row></sheetData></worksheet>"
  let (plain_zip, _) = make_calc_xlsx(plain_sheet)
  let s = @xlsx.XlsxSession::open_bytes(plain_zip)
  s.insert_rows("Data", 1, 1)
  s.enable_calculation(mode=@formula.CalcMode::Automatic)
  let saved = s
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  assert_eq(s.verify_saved_bytes_oracle(saved), [])
  let re = @xlsx.XlsxSession::open_bytes(saved)
  assert_eq(re.get_cell("Data", "A1").value, @store.CellValue::Empty)
  assert_eq(re.get_cell("Data", "A2").value, @store.CellValue::Number(10.0))
  re.close()
  s.close()

  // Rich-text <si> survives structural insert_rows in both plain and calc-enabled save without duplicating <si>.
  let ct = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/sharedStrings.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sharedStrings+xml\"/></Types>"
  let root_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"
  let wb = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"Data\" sheetId=\"1\" r:id=\"rId1\"/></sheets></workbook>"
  let wb_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/><Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/sharedStrings\" Target=\"sharedStrings.xml\"/></Relationships>"
  let sst = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><sst xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" count=\"1\" uniqueCount=\"1\"><si><r><t>Bold</t></r><r><t>Plain</t></r></si></sst>"
  let rt_sheet = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\" t=\"s\"><v>0</v></c></row></sheetData></worksheet>"
  let rt_zip = make_zip([
    ("[Content_Types].xml", @utf8.encode(ct)),
    ("_rels/.rels", @utf8.encode(root_rels)),
    ("xl/workbook.xml", @utf8.encode(wb)),
    ("xl/_rels/workbook.xml.rels", @utf8.encode(wb_rels)),
    ("xl/sharedStrings.xml", @utf8.encode(sst)),
    ("xl/worksheets/sheet1.xml", @utf8.encode(rt_sheet)),
  ])
  for enable_calc in [false, true] {
    let rs = @xlsx.XlsxSession::open_bytes(rt_zip)
    rs.insert_rows("Data", 1, 1)
    if enable_calc {
      rs.enable_calculation(mode=@formula.CalcMode::Automatic)
    }
    let out = rs
      .prepare_save(target=@common.SaveTarget::Primary("primary"))
      .output_bytes()
    let out_sheet = @xml.XmlDocument::parse_bytes(
      read_zip_entry(out, "xl/worksheets/sheet1.xml"),
    ).source()
    let out_sst = @xml.XmlDocument::parse_bytes(
      read_zip_entry(out, "xl/sharedStrings.xml"),
    ).source()
    assert_true(out_sheet.contains("<c r=\"A2\" t=\"s\"><v>0</v></c>"))
    assert_true(out_sst.contains("uniqueCount=\"1\""))
    assert_true(
      out_sst.contains("<si><r><t>Bold</t></r><r><t>Plain</t></r></si>"),
    )
    rs.close()
  }
}
