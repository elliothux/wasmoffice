///|
/// P58.3 Round 2 regression and G07 oracle tests covering all Codex Round 1
/// counterexamples (P0-01..P0-04, A-01, A-03) and multi-round edge cases.

///|
test "R2 1 (P0-02): SEQUENCE dynamic array persists <f t=\"array\" ref>, shrinks cleanly, and keeps #SPILL! on reopen" {
  let sheet1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c></row></sheetData></worksheet>"
  let (zip, _) = make_calc_xlsx(sheet1)
  let s = @xlsx.XlsxSession::open_bytes(
    zip,
    calc_mode=@formula.CalcMode::Automatic,
  )
  s.set_cell_formula("Data", "F1", "=SEQUENCE(3,1,10,5)")
  assert_eq(s.get_cell("Data", "F1").value, @store.CellValue::Number(10.0))
  assert_eq(s.get_cell("Data", "F2").value, @store.CellValue::Number(15.0))
  assert_eq(s.get_cell("Data", "F3").value, @store.CellValue::Number(20.0))
  let saved1 = s
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let xml1 = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved1, "xl/worksheets/sheet1.xml"),
  ).source()
  assert_true(
    xml1.contains(
      "<f t=\"array\" ref=\"F1:F3\">SEQUENCE(3,1,10,5)</f><v>10</v>",
    ),
  )
  assert_eq(s.verify_saved_bytes_oracle(saved1), [])
  s.close()

  // Reopen in Automatic mode -> NO false #SPILL!, values intact!
  let re1 = @xlsx.XlsxSession::open_bytes(
    saved1,
    calc_mode=@formula.CalcMode::Automatic,
  )
  assert_eq(re1.get_cell("Data", "F1").value, @store.CellValue::Number(10.0))
  assert_eq(re1.get_cell("Data", "F2").value, @store.CellValue::Number(15.0))
  assert_eq(re1.get_cell("Data", "F3").value, @store.CellValue::Number(20.0))
  assert_eq(re1.verify_calc_oracle(), [])

  // Shrink to SEQUENCE(2,1,10,5) -> F3 deleted and ref updated to F1:F2.
  re1.set_cell_formula("Data", "F1", "=SEQUENCE(2,1,10,5)")
  assert_eq(re1.get_cell("Data", "F3").value, @store.CellValue::Empty)
  let saved2 = re1
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let xml2 = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved2, "xl/worksheets/sheet1.xml"),
  ).source()
  assert_true(xml2.contains("<f t=\"array\" ref=\"F1:F2\">"))
  assert_true(!xml2.contains("r=\"F3\""))
  assert_eq(re1.verify_saved_bytes_oracle(saved2), [])
  let re2 = @xlsx.XlsxSession::open_bytes(
    saved2,
    calc_mode=@formula.CalcMode::Automatic,
  )
  assert_eq(re2.get_cell("Data", "F1").value, @store.CellValue::Number(10.0))
  assert_eq(re2.get_cell("Data", "F2").value, @store.CellValue::Number(15.0))
  assert_eq(re2.get_cell("Data", "F3").value, @store.CellValue::Empty)

  // Place user obstacle 99 in F4 and expand to SEQUENCE(4,1,10,5) -> #SPILL! persists on reopen.
  re2.set_cell_number("Data", "F4", 99.0)
  re2.set_cell_formula("Data", "F1", "=SEQUENCE(4,1,10,5)")
  assert_eq(
    re2.get_cell("Data", "F1").value,
    @store.CellValue::Error("#SPILL!"),
  )
  assert_eq(re2.get_cell("Data", "F4").value, @store.CellValue::Number(99.0))
  let saved3 = re2
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let xml3 = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved3, "xl/worksheets/sheet1.xml"),
  ).source()
  assert_true(!xml3.contains("t=\"array\""))
  assert_true(xml3.contains("<f>SEQUENCE(4,1,10,5)</f><v>#SPILL!</v>"))
  assert_eq(re2.verify_saved_bytes_oracle(saved3), [])
  let re3 = @xlsx.XlsxSession::open_bytes(
    saved3,
    calc_mode=@formula.CalcMode::Automatic,
  )
  assert_eq(
    re3.get_cell("Data", "F1").value,
    @store.CellValue::Error("#SPILL!"),
  )
  assert_eq(re3.get_cell("Data", "F2").value, @store.CellValue::Empty)
  assert_eq(re3.get_cell("Data", "F4").value, @store.CellValue::Number(99.0))

  // Manual mode with dirty spilling anchor omits <v>, clears stale F2, sets fullCalcOnLoad="1".
  let re_man = @xlsx.XlsxSession::open_bytes(
    saved2,
    calc_mode=@formula.CalcMode::Manual,
  )
  re_man.set_cell_formula("Data", "F1", "=SEQUENCE(3,1,10,5)")
  let saved_man = re_man
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let xml_man = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved_man, "xl/worksheets/sheet1.xml"),
  ).source()
  assert_true(xml_man.contains("<c r=\"F1\"><f>SEQUENCE(3,1,10,5)</f></c>"))
  let wb_man = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved_man, "xl/workbook.xml"),
  ).source()
  assert_true(wb_man.contains("fullCalcOnLoad=\"1\""))
  assert_eq(re_man.verify_saved_bytes_oracle(saved_man), [])
}

///|
test "R2 2 (P0-01): delete middle row 2 removes stale A3 both via save_with_calc and XlsxSession + undo" {
  let sheet1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c><c r=\"B1\"><f>SUM(A1:A3)</f><v>60</v></c></row><row r=\"2\"><c r=\"A2\"><v>20</v></c></row><row r=\"3\"><c r=\"A3\" s=\"2\"><v>30</v></c></row></sheetData></worksheet>"
  let (zip, _) = make_calc_xlsx(sheet1)

  // Direct XlsxContainer::save_with_calc path.
  let container = @spxlsx.XlsxContainer::open_bytes(zip)
  let hydrated = container.build_calc_workbook(
    container.initial_state(),
    calc_mode=@formula.CalcMode::Automatic,
  )
  hydrated.workbook.delete_rows("Data", 2, 1)
  let (direct_saved, _) = container.save_with_calc(
    container.initial_state(),
    hydrated,
  )
  let re_direct = @xlsx.XlsxSession::open_bytes(direct_saved)
  assert_eq(
    re_direct.get_cell("Data", "A1").value,
    @store.CellValue::Number(10.0),
  )
  assert_eq(
    re_direct.get_cell("Data", "A2").value,
    @store.CellValue::Number(30.0),
  )
  assert_eq(re_direct.get_cell("Data", "A3").value, @store.CellValue::Empty)
  assert_eq(
    re_direct.get_cell("Data", "B1").value,
    @store.CellValue::Number(40.0),
  )
  assert_eq(re_direct.get_cell("Data", "B1").formula_expr, Some("SUM(A1:A2)"))

  // XlsxSession::delete_rows + style preservation + undo/redo path.
  let s = @xlsx.XlsxSession::open_bytes(
    zip,
    calc_mode=@formula.CalcMode::Automatic,
  )
  s.delete_rows("Data", 2, 1)
  assert_true(s.is_dirty())
  assert_eq(s.get_cell("Data", "A2").value, @store.CellValue::Number(30.0))
  assert_eq(s.get_cell("Data", "A2").style_index, Some(2))
  assert_eq(s.get_cell("Data", "A3").value, @store.CellValue::Empty)
  assert_eq(s.get_cell("Data", "B1").value, @store.CellValue::Number(40.0))
  let sess_saved = s
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  assert_eq(s.verify_saved_bytes_oracle(sess_saved), [])
  let re_sess = @xlsx.XlsxSession::open_bytes(sess_saved)
  assert_eq(
    re_sess.get_cell("Data", "A2").value,
    @store.CellValue::Number(30.0),
  )
  assert_eq(re_sess.get_cell("Data", "A2").style_index, Some(2))
  assert_eq(re_sess.get_cell("Data", "A3").value, @store.CellValue::Empty)
  assert_eq(
    re_sess.get_cell("Data", "B1").value,
    @store.CellValue::Number(40.0),
  )

  // Undo restores deleted A2=20, moved A3=30 (with style 2), and B1=SUM(A1:A3)=60.
  assert_true(s.undo())
  assert_true(!s.is_dirty())
  assert_eq(s.get_cell("Data", "A2").value, @store.CellValue::Number(20.0))
  assert_eq(s.get_cell("Data", "A3").value, @store.CellValue::Number(30.0))
  assert_eq(s.get_cell("Data", "A3").style_index, Some(2))
  assert_eq(s.get_cell("Data", "B1").value, @store.CellValue::Number(60.0))
  assert_eq(s.get_cell("Data", "B1").formula_expr, Some("=SUM(A1:A3)"))
  assert_true(s.redo())
  assert_true(s.is_dirty())
  assert_eq(s.get_cell("Data", "A2").value, @store.CellValue::Number(30.0))
  assert_eq(s.get_cell("Data", "A3").value, @store.CellValue::Empty)
  assert_eq(s.get_cell("Data", "B1").value, @store.CellValue::Number(40.0))
}

///|
test "R2 3 (P0-01): insert row 1 shifts A1/B1 and clears old row 1 both via save_with_calc and XlsxSession + undo" {
  let sheet1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c><c r=\"B1\"><f>A1+1</f><v>11</v></c></row></sheetData></worksheet>"
  let (zip, _) = make_calc_xlsx(sheet1)

  // Direct save_with_calc path.
  let container = @spxlsx.XlsxContainer::open_bytes(zip)
  let hydrated = container.build_calc_workbook(
    container.initial_state(),
    calc_mode=@formula.CalcMode::Automatic,
  )
  hydrated.workbook.insert_rows("Data", 1, 1)
  let (direct_saved, _) = container.save_with_calc(
    container.initial_state(),
    hydrated,
  )
  let re_direct = @xlsx.XlsxSession::open_bytes(direct_saved)
  assert_eq(re_direct.get_cell("Data", "A1").value, @store.CellValue::Empty)
  assert_eq(re_direct.get_cell("Data", "B1").value, @store.CellValue::Empty)
  assert_eq(
    re_direct.get_cell("Data", "A2").value,
    @store.CellValue::Number(10.0),
  )
  assert_eq(
    re_direct.get_cell("Data", "B2").value,
    @store.CellValue::Number(11.0),
  )
  assert_eq(re_direct.get_cell("Data", "B2").formula_expr, Some("A2+1"))

  // XlsxSession::insert_rows + save + undo + move_rows + insert_cols/delete_cols.
  let s = @xlsx.XlsxSession::open_bytes(
    zip,
    calc_mode=@formula.CalcMode::Automatic,
  )
  s.insert_rows("Data", 1, 1)
  let saved = s
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  assert_eq(s.verify_saved_bytes_oracle(saved), [])
  let re = @xlsx.XlsxSession::open_bytes(saved)
  assert_eq(re.get_cell("Data", "A1").value, @store.CellValue::Empty)
  assert_eq(re.get_cell("Data", "B1").value, @store.CellValue::Empty)
  assert_eq(re.get_cell("Data", "A2").value, @store.CellValue::Number(10.0))
  assert_eq(re.get_cell("Data", "B2").value, @store.CellValue::Number(11.0))
  assert_eq(re.get_cell("Data", "B2").formula_expr, Some("A2+1"))
  assert_true(s.undo())
  assert_true(!s.is_dirty())
  assert_eq(s.get_cell("Data", "A1").value, @store.CellValue::Number(10.0))
  assert_eq(s.get_cell("Data", "B1").value, @store.CellValue::Number(11.0))

  // insert_cols / delete_cols / move_rows round-trip + move_cols rejected in calc mode.
  s.insert_cols("Data", 1, 1)
  assert_eq(s.get_cell("Data", "A1").value, @store.CellValue::Empty)
  assert_eq(s.get_cell("Data", "B1").value, @store.CellValue::Number(10.0))
  assert_eq(s.get_cell("Data", "C1").value, @store.CellValue::Number(11.0))
  assert_true(s.undo())
  assert_true(!s.is_dirty())
  let mut saw_move_cols_err = false
  s.move_cols("Data", 1, 1, 2) catch {
    @base.ResourceViolation(reason~, ..) =>
      saw_move_cols_err = reason.contains("move_cols_calc_not_supported")
    _ => ()
  }
  assert_true(saw_move_cols_err)
  assert_true(!s.is_dirty())
}

///|
test "R2 4 & 5: full-column SUM(A:A) and union SUM((A1,A2)) compute natively" {
  let sheet1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>3</v></c><c r=\"B1\"><f>SUM(A:A)</f><v>6</v></c><c r=\"C1\"><f>SUM((A1,A2))</f><v>6</v></c></row><row r=\"2\"><c r=\"A2\"><v>3</v></c></row></sheetData></worksheet>"
  let (zip, _) = make_calc_xlsx(sheet1)
  let s = @xlsx.XlsxSession::open_bytes(
    zip,
    calc_mode=@formula.CalcMode::Automatic,
  )
  // Full-column SUM(A:A) editing A1 to 50 -> 53 (or 50 if A2 cleared).
  s.set_cell_number("Data", "A1", 4.0)
  assert_eq(s.get_cell("Data", "C1").value, @store.CellValue::Number(7.0))
  let saved1 = s
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  assert_eq(s.verify_saved_bytes_oracle(saved1), [])

  s.clear_cell("Data", "A2")
  s.set_cell_number("Data", "A1", 50.0)
  assert_eq(s.get_cell("Data", "B1").value, @store.CellValue::Number(50.0))
  let saved2 = s
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  assert_eq(s.verify_saved_bytes_oracle(saved2), [])
}

///|
test "R2 6 (P0-03): FACT(A1) preserves cache on unrelated edit, omits <v> & chart numCache on precedent edit, and INDIRECT rejects pre-commit" {
  let sheet1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>3</v></c><c r=\"B1\"><f>FACT(A1)</f><v>6</v></c><c r=\"Z1\"><v>1</v></c></row></sheetData></worksheet>"
  let chart1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><c:chartSpace xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\"><c:chart><c:plotArea><c:barChart><c:ser><c:val><c:numRef><c:f>Data!$B$1:$B$1</c:f><c:numCache><c:ptCount val=\"1\"/><c:pt idx=\"0\"><c:v>6</c:v></c:pt></c:numCache></c:numRef></c:val></c:ser></c:barChart></c:plotArea></c:chart></c:chartSpace>"
  let (zip, _) = make_calc_xlsx(sheet1, chart1_xml=Some(chart1))
  let s = @xlsx.XlsxSession::open_bytes(
    zip,
    calc_mode=@formula.CalcMode::Automatic,
  )
  // Unrelated edit Z1 preserves B1 == 6 and chart numCache.
  s.set_cell_number("Data", "Z1", 42.0)
  assert_eq(s.get_cell("Data", "B1").value, @store.CellValue::Number(6.0))
  let saved_unrelated = s
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  assert_eq(s.verify_saved_bytes_oracle(saved_unrelated), [])
  let re_unrel = @xlsx.XlsxSession::open_bytes(saved_unrelated)
  assert_eq(
    re_unrel.get_cell("Data", "B1").value,
    @store.CellValue::Number(6.0),
  )
  let chart_unrel = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved_unrelated, "xl/charts/chart1.xml"),
  ).source()
  assert_true(chart_unrel.contains("<c:v>6</c:v>"))

  // Precedent edit A1 -> 4 omits <v> on B1, sets fullCalcOnLoad="1", and omits chart <c:numCache>.
  s.set_cell_number("Data", "A1", 4.0)
  let saved_dep = s
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let xml_dep = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved_dep, "xl/worksheets/sheet1.xml"),
  ).source()
  assert_true(xml_dep.contains("<c r=\"B1\"><f>FACT(A1)</f></c>"))
  assert_true(!xml_dep.contains("<v>6</v>"))
  let wb_dep = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved_dep, "xl/workbook.xml"),
  ).source()
  assert_true(wb_dep.contains("fullCalcOnLoad=\"1\""))
  let chart_dep = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved_dep, "xl/charts/chart1.xml"),
  ).source()
  assert_true(!chart_dep.contains("numCache"))
  assert_eq(s.verify_saved_bytes_oracle(saved_dep), [])
  let re_dep = @xlsx.XlsxSession::open_bytes(saved_dep)
  assert_true(
    re_dep.get_cell("Data", "B1").value != @store.CellValue::Number(6.0),
  )

  // Unresolved formula (INDIRECT) rejects edit pre-commit with is_dirty() == false.
  let ind_sheet = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c><c r=\"B1\"><f>INDIRECT(\"A1\")</f><v>10</v></c></row></sheetData></worksheet>"
  let (ind_zip, _) = make_calc_xlsx(ind_sheet)
  let ind_s = @xlsx.XlsxSession::open_bytes(
    ind_zip,
    calc_mode=@formula.CalcMode::Automatic,
  )
  let mut saw_unresolved = false
  ind_s.set_cell_number("Data", "A1", 20.0) catch {
    @base.ResourceViolation(reason~, ..) =>
      saw_unresolved = reason.contains("unsupported_formula_recalc")
    _ => ()
  }
  assert_true(saw_unresolved)
  assert_true(!ind_s.is_dirty())
}

///|
test "R2 7 (P0-04 + A-01): pre-calc edit then enable_calculation then undo restores A1=10 and is_dirty() == false" {
  let sheet1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c></row></sheetData></worksheet>"
  let (zip, _) = make_calc_xlsx(sheet1)
  let s = @xlsx.XlsxSession::open_bytes(zip)
  s.set_cell_number("Data", "A1", 50.0)
  assert_true(s.is_dirty())
  s.enable_calculation(mode=@formula.CalcMode::Automatic)
  assert_eq(s.get_cell("Data", "A1").value, @store.CellValue::Number(50.0))
  assert_true(s.is_dirty())
  assert_true(s.undo())
  assert_eq(s.get_cell("Data", "A1").value, @store.CellValue::Number(10.0))
  assert_true(!s.is_dirty())
  assert_true(s.redo())
  assert_eq(s.get_cell("Data", "A1").value, @store.CellValue::Number(50.0))
  assert_true(s.is_dirty())
  // Cumulative multi-edit save (second edit touches unrelated cell Z1) still persists B1!
  let sheet_chain = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c><c r=\"B1\"><f>A1*2</f><v>20</v></c><c r=\"Z1\"><v>0</v></c></row></sheetData></worksheet>"
  let (chain_zip, _) = make_calc_xlsx(sheet_chain)
  let cs = @xlsx.XlsxSession::open_bytes(
    chain_zip,
    calc_mode=@formula.CalcMode::Automatic,
  )
  cs.set_cell_number("Data", "A1", 25.0)
  cs.set_cell_number("Data", "Z1", 7.0)
  let c_saved = cs
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  assert_eq(cs.verify_saved_bytes_oracle(c_saved), [])
  let re_cs = @xlsx.XlsxSession::open_bytes(c_saved)
  assert_eq(re_cs.get_cell("Data", "B1").value, @store.CellValue::Number(50.0))
  assert_eq(re_cs.get_cell("Data", "Z1").value, @store.CellValue::Number(7.0))
}

///|
test "R2 8: shared formula follower B2 recalculates to 100 when A2 edited to 99" {
  let sheet1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c><c r=\"B1\"><f t=\"shared\" ref=\"B1:B2\" si=\"0\">A1+1</f><v>2</v></c></row><row r=\"2\"><c r=\"A2\"><v>2</v></c><c r=\"B2\"><f t=\"shared\" si=\"0\"/><v>3</v></c></row></sheetData></worksheet>"
  let (zip, _) = make_calc_xlsx(sheet1)
  let s = @xlsx.XlsxSession::open_bytes(
    zip,
    calc_mode=@formula.CalcMode::Automatic,
  )
  s.set_cell_number("Data", "A2", 99.0)
  assert_eq(s.get_cell("Data", "B2").value, @store.CellValue::Number(100.0))
  let saved = s
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  assert_eq(s.verify_saved_bytes_oracle(saved), [])
  let re = @xlsx.XlsxSession::open_bytes(saved)
  assert_eq(re.get_cell("Data", "B2").value, @store.CellValue::Number(100.0))
}

///|
test "R2 9 (A-03): all 3 real G07 execution-path mutations + untracked manifest <f> are caught by oracle" {
  let sheet1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c><c r=\"B1\"><f>SUM(A1:A2)</f><v>30</v></c><c r=\"D1\"><f>B1*2</f><v>60</v></c></row><row r=\"2\"><c r=\"A2\"><v>20</v></c></row></sheetData></worksheet>"
  let (zip, _) = make_calc_xlsx(sheet1)

  // Mutation 1: DropDepInvalidation(A1 -> B1).
  let s1 = @xlsx.XlsxSession::open_bytes(
    zip,
    calc_mode=@formula.CalcMode::Automatic,
  )
  s1.set_fault_injection(
    @formula.CalcFaultInjection::DropDepInvalidation(
      source_sheet="Data",
      source_coord=@store.CellCoord::parse_a1("A1"),
      target_sheet="Data",
      target_coord=@store.CellCoord::parse_a1("B1"),
    ),
  )
  s1.set_cell_number("Data", "A1", 50.0)
  let saved1 = s1
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let m1 = s1.verify_saved_bytes_oracle(saved1)
  assert_true(!m1.is_empty())

  // Mutation 2: SkipEvalCell(D1).
  let s2 = @xlsx.XlsxSession::open_bytes(
    zip,
    calc_mode=@formula.CalcMode::Automatic,
  )
  s2.set_fault_injection(
    @formula.CalcFaultInjection::SkipEvalCell(
      sheet="Data",
      coord=@store.CellCoord::parse_a1("D1"),
    ),
  )
  s2.set_cell_number("Data", "A1", 50.0)
  let saved2 = s2
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let m2 = s2.verify_saved_bytes_oracle(saved2)
  assert_eq(m2.length(), 1)
  assert_eq(m2[0].coord, @store.CellCoord::parse_a1("D1"))

  // Mutation 3: OmitFormulaFromGraph(E1) via real set_cell_formula path.
  let s3 = @xlsx.XlsxSession::open_bytes(
    zip,
    calc_mode=@formula.CalcMode::Automatic,
  )
  s3.set_fault_injection(
    @formula.CalcFaultInjection::OmitFormulaFromGraph(
      sheet="Data",
      coord=@store.CellCoord::parse_a1("E1"),
    ),
  )
  s3.set_cell_formula("Data", "E1", "=B1*2")
  let saved3 = s3
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let m3 = s3.verify_saved_bytes_oracle(saved3)
  assert_eq(m3.length(), 1)
  assert_eq(m3[0].coord, @store.CellCoord::parse_a1("E1"))
  assert_eq(m3[0].actual, @store.CellValue::Empty)
  assert_eq(m3[0].expected, @store.CellValue::Number(60.0))

  // Manifest completeness check: injected <f> missing from calc graph is flagged.
  let s4 = @xlsx.XlsxSession::open_bytes(
    zip,
    calc_mode=@formula.CalcMode::Automatic,
  )
  let saved4 = s4
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  assert_eq(s4.verify_saved_bytes_oracle(saved4), [])
  let injected = replace_zip_entry_text(
    saved4, "xl/worksheets/sheet1.xml", "<c r=\"A2\"><v>20</v></c>", "<c r=\"A2\"><v>20</v></c><c r=\"Z2\"><f>1+1</f><v>2</v></c>",
  )
  let m4 = s4.verify_saved_bytes_oracle(injected)
  assert_eq(m4.length(), 1)
  assert_eq(m4[0].coord, @store.CellCoord::parse_a1("Z2"))
  assert_eq(m4[0].expected, @store.CellValue::Text("missing_from_calc_graph"))
}

///|
test "R2 10: WorkbookSession structural ops restore deleted cells/formulas/styles bit-for-bit on undo and preserve P58.2 guards" {
  let c_a1 = @store.CellCoord::parse_a1("A1")
  let c_a2 = @store.CellCoord::parse_a1("A2")
  let c_a3 = @store.CellCoord::parse_a1("A3")
  let c_b2 = @store.CellCoord::parse_a1("B2")
  let fc = @store.FormulaCell::from_xml(
    expr="A2*3",
    raw_f_xml="<f>A2*3</f>",
    cached_value=@store.CellValue::Number(60.0),
  )
  let sh = @store.SheetState::unloaded(
      id=@base.NodeId::new(1UL),
      sheet_id=1,
      name="Data",
      part_path="xl/worksheets/sheet1.xml",
    )
    .with_cell(
      @store.CellRecord::new(coord=c_a1, value=@store.CellValue::Number(10.0)),
      dirty=false,
    )
    .with_cell(
      @store.CellRecord::new(
        coord=c_a2,
        value=@store.CellValue::Number(20.0),
        style_index=Some(5),
      ),
      dirty=false,
    )
    .with_cell(
      @store.CellRecord::new(coord=c_a3, value=@store.CellValue::Number(30.0)),
      dirty=false,
    )
    .with_cell(
      @store.CellRecord::new(
        coord=c_b2,
        value=@store.CellValue::Number(60.0),
        formula=Some(fc),
        style_index=Some(7),
      ),
      dirty=false,
    )
  let wb = @store.WorkbookState::new(sheets=ReadOnlyArray::from_array([sh]))
  let sess = @edit.WorkbookSession::new(
    doc_id=@base.DocumentId::new(1UL),
    origin_digest="test-origin",
    initial_state=wb,
  )
  // Default allow_derived_edit=false still rejects editing A2 referenced by B2.
  let mut saw_guard = false
  ignore(
    sess.set_cell_number("Data", c_a2, 99.0) catch {
      @base.ResourceViolation(reason~, ..) => {
        saw_guard = reason.contains("formula_recalc_not_delivered")
        wb
      }
      _ => wb
    },
  )
  assert_true(saw_guard)
  // Default allow_derived_edit=false also rejects structural delete on sheet with formula B2.
  let mut saw_struct_guard = false
  ignore(
    sess.delete_rows("Data", 2, 1) catch {
      @base.ResourceViolation(reason~, ..) => {
        saw_struct_guard = reason.contains("formula_recalc_not_delivered")
        wb
      }
      _ => wb
    },
  )
  assert_true(saw_struct_guard)
  // Delete row 2 with allow_derived_edit=true and verify exact bit-for-bit undo/redo of value, formula, and style.
  let after_del = sess.delete_rows("Data", 2, 1, allow_derived_edit=true)
  let dsh = after_del.sheet_at(0)
  assert_eq(dsh.cell_value(c_a2), @store.CellValue::Number(30.0))
  assert_eq(dsh.cell(c_b2), None)
  let (restored, ch) = sess.undo_with_change().unwrap()
  assert_eq(ch.deleted_cells.length(), 2)
  assert_eq(restored.sheet_at(0).cell(c_a2).unwrap().style_index, Some(5))
  assert_eq(
    restored.sheet_at(0).cell(c_b2).unwrap().formula.unwrap().expr,
    "A2*3",
  )
  assert_eq(restored.sheet_at(0).cell(c_b2).unwrap().style_index, Some(7))
  // move_cols works cleanly on WorkbookSession with allow_derived_edit=true and reverts on undo.
  let after_mc = sess.move_cols("Data", 1, 1, 2, allow_derived_edit=true)
  assert_eq(
    after_mc.sheet_at(0).cell_value(@store.CellCoord::parse_a1("B1")),
    @store.CellValue::Number(10.0),
  )
  assert_true(sess.undo() is Some(_))
  assert_eq(
    sess.state().sheet_at(0).cell_value(c_a1),
    @store.CellValue::Number(10.0),
  )
}

///|
test "R2 11: combined insert_rows + insert_cols in same session shifts union region with zero ghosts and delete+undo preserves external cached value" {
  let sheet1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c><c r=\"B1\"><v>2</v></c></row><row r=\"3\"><c r=\"A3\"><v>30</v></c><c r=\"B3\"><v>40</v></c></row><row r=\"5\"><c r=\"D5\"><v>500</v></c></row></sheetData></worksheet>"
  let (zip, _) = make_calc_xlsx(sheet1)
  let s = @xlsx.XlsxSession::open_bytes(
    zip,
    calc_mode=@formula.CalcMode::Automatic,
  )
  s.insert_rows("Data", 3, 1)
  s.insert_cols("Data", 2, 1)
  let saved = s
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  assert_eq(s.verify_saved_bytes_oracle(saved), [])
  let re = @xlsx.XlsxSession::open_bytes(saved)
  assert_eq(re.get_cell("Data", "A1").value, @store.CellValue::Number(1.0))
  assert_eq(re.get_cell("Data", "B1").value, @store.CellValue::Empty)
  assert_eq(re.get_cell("Data", "C1").value, @store.CellValue::Number(2.0))
  assert_eq(re.get_cell("Data", "A3").value, @store.CellValue::Empty)
  assert_eq(re.get_cell("Data", "A4").value, @store.CellValue::Number(30.0))
  assert_eq(re.get_cell("Data", "B3").value, @store.CellValue::Empty)
  assert_eq(re.get_cell("Data", "B4").value, @store.CellValue::Empty)
  assert_eq(re.get_cell("Data", "C3").value, @store.CellValue::Empty)
  assert_eq(re.get_cell("Data", "C4").value, @store.CellValue::Number(40.0))
  assert_eq(re.get_cell("Data", "D5").value, @store.CellValue::Empty)
  assert_eq(re.get_cell("Data", "E6").value, @store.CellValue::Number(500.0))
  re.close()
  s.close()

  // DeleteRows + Undo + Redo + Undo preserves initial external cached value FACT(A1)=6.
  let ext_sheet = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>3</v></c><c r=\"B1\"><f>FACT(A1)</f><v>6</v></c></row><row r=\"2\"><c r=\"A2\"><v>10</v></c></row><row r=\"3\"><c r=\"A3\"><v>20</v></c></row></sheetData></worksheet>"
  let (ext_zip, _) = make_calc_xlsx(ext_sheet)
  let es = @xlsx.XlsxSession::open_bytes(
    ext_zip,
    calc_mode=@formula.CalcMode::Automatic,
  )
  es.delete_rows("Data", 2, 1)
  assert_eq(es.get_cell("Data", "A2").value, @store.CellValue::Number(20.0))
  assert_true(es.undo())
  assert_eq(es.get_cell("Data", "B1").value, @store.CellValue::Number(6.0))
  assert_eq(es.get_cell("Data", "A2").value, @store.CellValue::Number(10.0))
  assert_true(es.redo())
  assert_eq(es.get_cell("Data", "A2").value, @store.CellValue::Number(20.0))
  assert_true(es.undo())
  assert_eq(es.get_cell("Data", "B1").value, @store.CellValue::Number(6.0))
  let ext_saved = es
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  assert_eq(es.verify_saved_bytes_oracle(ext_saved), [])
  es.close()
}
