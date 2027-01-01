///|
/// End-to-end SDK regression tests for Codex Round 2 & 3 P0-01 and P0-04.

///|
fn p0_read_sheet_xml(bytes : Bytes) -> String raise @base.CoreError {
  @xml.XmlDocument::parse_bytes(
    read_zip_entry(bytes, "xl/worksheets/sheet1.xml"),
  ).source()
}

///|
fn p0_seed_xlsx() -> Bytes raise @base.CoreError {
  let sheet1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"C1\"><v>2</v></c></row></sheetData></worksheet>"
  let (zip, _) = make_calc_xlsx(sheet1)
  zip
}

///|
test "P0-01 over-budget dynamic array clears stale spill cells, strips array ref, recovers on C1=2, and roundtrips Undo/Redo/Save" {
  let zip = p0_seed_xlsx()
  let s = XlsxSession::open_bytes(zip, calc_mode=@formula.CalcMode::Automatic)
  s.set_cell_formula("Data", "A1", "=SEQUENCE(C1,1,10,5)")
  s.set_cell_formula("Data", "B1", "=A2+1")
  assert_eq(s.get_cell("Data", "A1").value, @store.CellValue::Number(10.0))
  assert_eq(s.get_cell("Data", "A2").value, @store.CellValue::Number(15.0))
  assert_eq(s.get_cell("Data", "B1").value, @store.CellValue::Number(16.0))

  // Over-budget: C1=1000001 -> A1=#NUM!, A2=Empty, B1=1, no stale array ref or A2=15 in XML.
  s.set_cell_number("Data", "C1", 1000001.0)
  assert_eq(s.get_cell("Data", "A1").value, @store.CellValue::Error("#NUM!"))
  assert_eq(s.get_cell("Data", "A2").value, @store.CellValue::Empty)
  assert_eq(s.get_cell("Data", "B1").value, @store.CellValue::Number(1.0))
  assert_eq(
    s
    .effective_sheet_view("Data")
    .cell_display(@store.CellCoord::parse_a1("A2")),
    @store.CellValue::Empty,
  )
  let saved_over = s
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let xml_over = p0_read_sheet_xml(saved_over)
  assert_true(!xml_over.contains("t=\"array\""))
  assert_true(!xml_over.contains("ref=\"A1:A2\""))
  assert_true(!xml_over.contains("<v>15</v>"))
  let re_over = XlsxSession::open_bytes(
    saved_over,
    calc_mode=@formula.CalcMode::Automatic,
  )
  assert_eq(
    re_over.get_cell("Data", "A1").value,
    @store.CellValue::Error("#NUM!"),
  )
  assert_eq(re_over.get_cell("Data", "A2").value, @store.CellValue::Empty)
  assert_eq(re_over.get_cell("Data", "B1").value, @store.CellValue::Number(1.0))
  re_over.close()

  // Recover: C1=2 -> A1=10, A2=15, B1=16 automatically (deps were retained on #NUM!).
  s.set_cell_number("Data", "C1", 2.0)
  assert_eq(s.get_cell("Data", "A1").value, @store.CellValue::Number(10.0))
  assert_eq(s.get_cell("Data", "A2").value, @store.CellValue::Number(15.0))
  assert_eq(s.get_cell("Data", "B1").value, @store.CellValue::Number(16.0))

  // Undo -> back to over-budget (#NUM!, Empty, 1).
  assert_true(s.undo())
  assert_eq(s.get_cell("Data", "A1").value, @store.CellValue::Error("#NUM!"))
  assert_eq(s.get_cell("Data", "A2").value, @store.CellValue::Empty)
  assert_eq(s.get_cell("Data", "B1").value, @store.CellValue::Number(1.0))

  // Redo -> back to normal (10, 15, 16) + Save & Reopen match.
  assert_true(s.redo())
  assert_eq(s.get_cell("Data", "A1").value, @store.CellValue::Number(10.0))
  assert_eq(s.get_cell("Data", "A2").value, @store.CellValue::Number(15.0))
  assert_eq(s.get_cell("Data", "B1").value, @store.CellValue::Number(16.0))
  let saved_rec = s
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  assert_eq(s.verify_saved_bytes_oracle(saved_rec), [])
  let xml_rec = p0_read_sheet_xml(saved_rec)
  assert_true(xml_rec.contains("t=\"array\" ref=\"A1:A2\""))
  let re_rec = XlsxSession::open_bytes(
    saved_rec,
    calc_mode=@formula.CalcMode::Automatic,
  )
  assert_eq(re_rec.get_cell("Data", "A1").value, @store.CellValue::Number(10.0))
  assert_eq(re_rec.get_cell("Data", "A2").value, @store.CellValue::Number(15.0))
  assert_eq(re_rec.get_cell("Data", "B1").value, @store.CellValue::Number(16.0))
  re_rec.close()
  s.close()
}

///|
test "P0-04 manual overwrite of derived spill cell with equal value keeps Link A == Link B and handles Undo/Redo, A2=77, clear_cell, and Manual save" {
  let zip = p0_seed_xlsx()

  // Link A: overwrite A2=15 (equal value!), verify #SPILL! and no array ref, then C1=1.
  let sa = XlsxSession::open_bytes(zip, calc_mode=@formula.CalcMode::Automatic)
  sa.set_cell_formula("Data", "A1", "=SEQUENCE(C1,1,10,5)")
  sa.set_cell_formula("Data", "B1", "=A2+1")
  assert_eq(sa.get_cell("Data", "A1").value, @store.CellValue::Number(10.0))
  assert_eq(sa.get_cell("Data", "A2").value, @store.CellValue::Number(15.0))
  assert_eq(sa.get_cell("Data", "B1").value, @store.CellValue::Number(16.0))

  sa.set_cell_number("Data", "A2", 15.0)
  assert_eq(sa.get_cell("Data", "A1").value, @store.CellValue::Error("#SPILL!"))
  assert_eq(sa.get_cell("Data", "A2").value, @store.CellValue::Number(15.0))
  assert_eq(sa.get_cell("Data", "B1").value, @store.CellValue::Number(16.0))
  let saved_blocked = sa
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let xml_blocked = p0_read_sheet_xml(saved_blocked)
  assert_true(!xml_blocked.contains("t=\"array\""))
  assert_true(!xml_blocked.contains("ref=\"A1:A2\""))

  // Link A continues directly: C1=1 -> A1=10, A2=15, B1=16.
  sa.set_cell_number("Data", "C1", 1.0)
  assert_eq(sa.get_cell("Data", "A1").value, @store.CellValue::Number(10.0))
  assert_eq(sa.get_cell("Data", "A2").value, @store.CellValue::Number(15.0))
  assert_eq(sa.get_cell("Data", "B1").value, @store.CellValue::Number(16.0))

  // Link B: reopen saved_blocked, then C1=1 -> MUST match Link A identically!
  let sb = XlsxSession::open_bytes(
    saved_blocked,
    calc_mode=@formula.CalcMode::Automatic,
  )
  sb.set_cell_number("Data", "C1", 1.0)
  assert_eq(sb.get_cell("Data", "A1").value, @store.CellValue::Number(10.0))
  assert_eq(sb.get_cell("Data", "A2").value, @store.CellValue::Number(15.0))
  assert_eq(sb.get_cell("Data", "B1").value, @store.CellValue::Number(16.0))
  sb.close()

  // Undo C1=1 -> back to #SPILL!, Undo A2=15 -> A1 re-spills 10/15, Redo A2=15 -> #SPILL!.
  assert_true(sa.undo())
  assert_eq(sa.get_cell("Data", "A1").value, @store.CellValue::Error("#SPILL!"))
  assert_true(sa.undo())
  assert_eq(sa.get_cell("Data", "A1").value, @store.CellValue::Number(10.0))
  assert_eq(sa.get_cell("Data", "A2").value, @store.CellValue::Number(15.0))
  assert_eq(sa.get_cell("Data", "B1").value, @store.CellValue::Number(16.0))
  assert_true(sa.redo())
  assert_eq(sa.get_cell("Data", "A1").value, @store.CellValue::Error("#SPILL!"))
  assert_eq(sa.get_cell("Data", "A2").value, @store.CellValue::Number(15.0))
  assert_eq(sa.get_cell("Data", "B1").value, @store.CellValue::Number(16.0))

  // Control: manual A2=77 -> A1=#SPILL!, A2=77, B1=78, and C1=1 -> A1=10, A2=77, B1=78.
  sa.set_cell_number("Data", "A2", 77.0)
  assert_eq(sa.get_cell("Data", "A1").value, @store.CellValue::Error("#SPILL!"))
  assert_eq(sa.get_cell("Data", "A2").value, @store.CellValue::Number(77.0))
  assert_eq(sa.get_cell("Data", "B1").value, @store.CellValue::Number(78.0))
  sa.set_cell_number("Data", "C1", 1.0)
  assert_eq(sa.get_cell("Data", "A1").value, @store.CellValue::Number(10.0))
  assert_eq(sa.get_cell("Data", "A2").value, @store.CellValue::Number(77.0))
  assert_eq(sa.get_cell("Data", "B1").value, @store.CellValue::Number(78.0))
  sa.close()

  // Control: clear_cell(A2) on derived spill cell keeps Link A == Link B.
  let sc = XlsxSession::open_bytes(zip, calc_mode=@formula.CalcMode::Automatic)
  sc.set_cell_formula("Data", "A1", "=SEQUENCE(C1,1,10,5)")
  sc.set_cell_formula("Data", "B1", "=A2+1")
  sc.clear_cell("Data", "A2")
  assert_eq(sc.get_cell("Data", "A1").value, @store.CellValue::Number(10.0))
  assert_eq(sc.get_cell("Data", "A2").value, @store.CellValue::Number(15.0))
  assert_eq(sc.get_cell("Data", "B1").value, @store.CellValue::Number(16.0))
  let saved_cleared = sc
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  sc.set_cell_number("Data", "C1", 1.0)
  let sd = XlsxSession::open_bytes(
    saved_cleared,
    calc_mode=@formula.CalcMode::Automatic,
  )
  sd.set_cell_number("Data", "C1", 1.0)
  assert_eq(sc.get_cell("Data", "A1").value, @store.CellValue::Number(10.0))
  assert_eq(sc.get_cell("Data", "A2").value, @store.CellValue::Empty)
  assert_eq(sc.get_cell("Data", "B1").value, @store.CellValue::Number(1.0))
  assert_eq(sd.get_cell("Data", "A1").value, sc.get_cell("Data", "A1").value)
  assert_eq(sd.get_cell("Data", "A2").value, sc.get_cell("Data", "A2").value)
  assert_eq(sd.get_cell("Data", "B1").value, sc.get_cell("Data", "B1").value)
  sc.close()
  sd.close()

  // Control: Manual mode save after manual A2=15 preserves physical A2=15.
  let sm = XlsxSession::open_bytes(zip, calc_mode=@formula.CalcMode::Automatic)
  sm.set_cell_formula("Data", "A1", "=SEQUENCE(C1,1,10,5)")
  sm.set_cell_formula("Data", "B1", "=A2+1")
  sm.set_calc_mode(@formula.CalcMode::Manual)
  sm.set_cell_number("Data", "A2", 15.0)
  let saved_manual = sm
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let xml_manual = p0_read_sheet_xml(saved_manual)
  assert_true(xml_manual.contains("<c r=\"A2\"><v>15</v></c>"))
  sm.close()
}

///|
test "P0-03 XlsxSession re-entrant mutation inside for_each_range halts immediately and raises" {
  let zip = p0_seed_xlsx()
  let s = XlsxSession::open_bytes(zip, calc_mode=@formula.CalcMode::Automatic)
  s.set_cell_formula("Data", "A1", "=SEQUENCE(2,1,10,5)")
  let view = s.effective_sheet_view("Data")
  let emitted : Array[(String, @store.CellValue)] = []
  let res : Result[Unit, @base.CoreError] = Ok(
    view.for_each_range(1, 1, 5, 1, cell => {
      emitted.push((cell.coord.to_a1(), cell.value))
      if cell.coord.row == 1 {
        s.set_cell_formula("Data", "A1", "=SEQUENCE(3,1,40,5)") catch {
          err => abort("unexpected mutation error: \{Repr(err)}")
        }
      }
    }),
  ) catch {
    err => Err(err)
  }
  assert_true(res is Err(@base.InvalidTarget(..)))
  assert_eq(emitted, [("A1", @store.CellValue::Number(10.0))])

  // Mutation on the last emitted cell (A3) still raises InvalidTarget.
  let view2 = s.effective_sheet_view("Data")
  let emitted2 : Array[(String, @store.CellValue)] = []
  let res2 : Result[Unit, @base.CoreError] = Ok(
    view2.for_each_range(1, 1, 3, 1, cell => {
      emitted2.push((cell.coord.to_a1(), cell.value))
      if cell.coord.row == 3 {
        s.set_cell_number("Data", "C1", 9.0) catch {
          err => abort("unexpected mutation error: \{Repr(err)}")
        }
      }
    }),
  ) catch {
    err => Err(err)
  }
  assert_true(res2 is Err(@base.InvalidTarget(..)))
  assert_eq(emitted2, [
    ("A1", @store.CellValue::Number(40.0)),
    ("A2", @store.CellValue::Number(45.0)),
    ("A3", @store.CellValue::Number(50.0)),
  ])
  s.close()
}

///|
fn make_p1_01_spill_xlsx(rows : Int32) -> Bytes raise @base.CoreError {
  let sb = StringBuilder()
  sb.write_string(
    "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>",
  )
  for r in 1..<=rows {
    let base = r * 10
    sb.write_string(
      "<row r=\"\{r}\"><c r=\"A\{r}\"><f t=\"array\" ref=\"A\{r}:B\{r}\">SEQUENCE(1,2,\{base},1)</f><v>\{base}</v></c><c r=\"B\{r}\"><v>\{base + 1}</v></c><c r=\"C\{r}\"><v>\{r * 100}</v></c></row>",
    )
  }
  sb.write_string("</sheetData></worksheet>")
  let (zip, _) = make_calc_xlsx(sb.to_string())
  zip
}

///|
test "P1-01 XlsxSession::open_bytes handles 10, 100, and 1000 dynamic-array spill rows cleanly" {
  let scales : Array[Int32] = [10, 100, 1000]
  for rows in scales {
    let zip = make_p1_01_spill_xlsx(rows)
    let s = XlsxSession::open_bytes(zip, calc_mode=@formula.CalcMode::Automatic)
    let mid = rows / 2
    let checks : Array[Int32] = [1, mid, rows]
    for r in checks {
      let base = (r * 10).to_double()
      assert_eq(
        s.get_cell("Data", "A\{r}").value,
        @store.CellValue::Number(base),
      )
      assert_eq(
        s.get_cell("Data", "B\{r}").value,
        @store.CellValue::Number(base + 1.0),
      )
      assert_eq(
        s.get_cell("Data", "C\{r}").value,
        @store.CellValue::Number((r * 100).to_double()),
      )
    }
    s.close()
  }
}
