///|
/// Black-box tests for `wasmoffice/spreadsheet/store`.

///|
test "CellCoord parse_a1 and to_a1 bounds and markers" {
  let a1 = @store.CellCoord::parse_a1("A1")
  assert_eq(a1.row, 1)
  assert_eq(a1.col, 1)
  assert_eq(a1.to_a1(), "A1")
  let abs_ref = @store.CellCoord::parse_a1("$xfd$1048576")
  assert_eq(abs_ref.col, 16384)
  assert_eq(abs_ref.row, 1048576)
  assert_eq(abs_ref.to_a1(), "XFD1048576")
  assert_eq(@store.CellCoord::parse_a1("AA$42").to_a1(), "AA42")
  assert_eq(@store.CellCoord::parse_a1("$C7").to_a1(), "C7")
  assert_eq(@store.col_to_letters(27), "AA")
  assert_true(
    (Some(@store.CellCoord::parse_a1("A0")) catch { _ => None }) is None,
  )
  assert_true(
    (Some(@store.CellCoord::parse_a1("XFE1")) catch { _ => None }) is None,
  )
  assert_true(
    (Some(@store.CellCoord::parse_a1("A1048577")) catch { _ => None }) is None,
  )
  assert_true(
    (Some(@store.CellCoord::parse_a1("1A")) catch { _ => None }) is None,
  )
  assert_true(
    (Some(@store.CellCoord::parse_a1("")) catch { _ => None }) is None,
  )
  assert_true(
    (Some(@store.CellCoord::parse_a1(" A1")) catch { _ => None }) is None,
  )
  assert_true(
    (Some(@store.CellCoord::parse_a1("A01")) catch { _ => None }) is None,
  )
}

///|
test "FormulaCell direct refs, cross-sheet case-insensitive matching, and ranges" {
  let f1 = @store.FormulaCell::from_xml(
    expr="C1+C2",
    raw_f_xml="<f>C1+C2</f>",
    cached_value=@store.CellValue::Number(30.0),
  )
  assert_false(f1.conservative_volatile_or_unresolved)
  assert_true(
    f1.depends_on(
      formula_sheet="Sheet1",
      target_sheet="sheet1",
      target=@store.CellCoord::parse_a1("C1"),
    ),
  )
  assert_false(
    f1.depends_on(
      formula_sheet="Sheet1",
      target_sheet="Sheet2",
      target=@store.CellCoord::parse_a1("C1"),
    ),
  )
  assert_false(
    f1.depends_on(
      formula_sheet="Sheet1",
      target_sheet="Sheet1",
      target=@store.CellCoord::parse_a1("D5"),
    ),
  )
  let f2 = @store.FormulaCell::from_xml(
    expr="SUM('My Sheet'!$B$2:$D$5)+Sheet2!A:A+Sheet3!2:3+1E5+LOG10(Z1)+IF(A1>0,\"INDIRECT(B9)\",0)",
    raw_f_xml="<f>...</f>",
    cached_value=@store.CellValue::Number(0.0),
  )
  assert_false(f2.conservative_volatile_or_unresolved)
  assert_true(
    f2.depends_on(
      formula_sheet="Sheet1",
      target_sheet="my sheet",
      target=@store.CellCoord::parse_a1("C4"),
    ),
  )
  assert_true(
    f2.depends_on(
      formula_sheet="Sheet1",
      target_sheet="SHEET2",
      target=@store.CellCoord::parse_a1("A999"),
    ),
  )
  assert_true(
    f2.depends_on(
      formula_sheet="Sheet1",
      target_sheet="sheet3",
      target=@store.CellCoord::parse_a1("G2"),
    ),
  )
  assert_true(
    f2.depends_on(
      formula_sheet="Sheet1",
      target_sheet="Sheet1",
      target=@store.CellCoord::parse_a1("Z1"),
    ),
  )
  assert_false(
    f2.depends_on(
      formula_sheet="Sheet1",
      target_sheet="Sheet1",
      target=@store.CellCoord::parse_a1("B9"),
    ),
  )
  assert_false(
    f2.depends_on(
      formula_sheet="Sheet1",
      target_sheet="Sheet1",
      target=@store.CellCoord::parse_a1("E5"),
    ),
  )
}

///|
test "FormulaCell marks volatile, dynamic, defined names, and 3D ranges conservatively" {
  let samples = [
    "INDIRECT(\"A1\")", "OFFSET(A1,1,0)", "_xlfn.INDIRECT(\"B2\")", "SUM(Sheet1:Sheet3!A1)",
    "SUM('Sheet 1:Sheet 3'!A1:B2)", "TaxRate*A1", "[Book1.xlsx]Sheet1!A1", "Table1[Amount]",
  ]
  for expr in samples {
    let f = @store.FormulaCell::from_xml(
      expr~,
      raw_f_xml="<f>...</f>",
      cached_value=@store.CellValue::Empty,
    )
    assert_true(f.conservative_volatile_or_unresolved)
    assert_true(
      f.depends_on(
        formula_sheet="Sheet1",
        target_sheet="Sheet9",
        target=@store.CellCoord::parse_a1("Z99"),
      ),
    )
  }
}

///|
test "WorkbookState persistent sheet map isolates updates and preserves base shared strings" {
  let s1 = @store.SheetState::unloaded(
    id=@base.NodeId::new(1UL),
    sheet_id=1,
    name="Sheet1",
    part_path="xl/worksheets/sheet1.xml",
  )
  let s2 = @store.SheetState::unloaded(
    id=@base.NodeId::new(2UL),
    sheet_id=2,
    name="Sheet2",
    part_path="xl/worksheets/sheet2.xml",
  )
  let s3 = @store.SheetState::unloaded(
    id=@base.NodeId::new(3UL),
    sheet_id=3,
    name="Sheet3",
    part_path="xl/worksheets/sheet3.xml",
  )
  let wb0 = @store.WorkbookState::new(
    sheets=ReadOnlyArray::from_array([s1, s2, s3]),
    shared_strings=ReadOnlyArray::from_array([
      @store.SharedStringEntry::from_xml(
        text="SharedLabel",
        raw_si_xml="<si><t>SharedLabel</t></si>",
      ),
    ]),
    has_shared_strings_part=true,
  )
  let a1 = @store.CellCoord::parse_a1("A1")
  let edited_s2 = s2.with_cell(
    @store.CellRecord::new(
      coord=a1,
      value=@store.CellValue::Text("UpdatedLabel"),
      dirty=true,
    ),
    dirty=true,
  )
  let wb1 = wb0.with_sheet_at(1, edited_s2)
  assert_eq(wb0.sheet_count(), 3)
  assert_eq(wb1.sheet_count(), 3)
  assert_eq(wb1.sheet_names(), ["Sheet1", "Sheet2", "Sheet3"])
  assert_eq(wb0.sheet_at(1).cell_value(a1), @store.CellValue::Empty)
  assert_eq(
    wb1.sheet_at(1).cell_value(a1),
    @store.CellValue::Text("UpdatedLabel"),
  )
  assert_false(wb0.has_dirty_sheets())
  assert_true(wb1.has_dirty_sheets())
  assert_eq(wb1.find_sheet("sheet2").unwrap().0, 1)
  assert_eq(wb1.shared_string_count(), 1)
  assert_eq(wb1.shared_string_at(0).unwrap().text, "SharedLabel")
  assert_eq(
    wb1.shared_string_at(0).unwrap().raw_si_xml,
    Some("<si><t>SharedLabel</t></si>"),
  )
}

///|
test "FormulaCell::from_shared_master shifts relative refs and preserves $ locks" {
  let slave = @store.FormulaCell::from_shared_master(
    master_expr="A3+$B$3+C$3+$D3",
    master_coord=@store.CellCoord::parse_a1("E3"),
    slave_coord=@store.CellCoord::parse_a1("E4"),
    raw_f_xml="<f t=\"shared\" si=\"0\"/>",
    cached_value=@store.CellValue::Number(0.0),
  )
  assert_false(slave.conservative_volatile_or_unresolved)
  assert_eq(slave.expr, "A4+$B$3+C$3+$D4")
  assert_true(
    slave.depends_on(
      formula_sheet="Sheet1",
      target_sheet="Sheet1",
      target=@store.CellCoord::parse_a1("A4"),
    ),
  )
  assert_false(
    slave.depends_on(
      formula_sheet="Sheet1",
      target_sheet="Sheet1",
      target=@store.CellCoord::parse_a1("A3"),
    ),
  )
  assert_true(
    slave.depends_on(
      formula_sheet="Sheet1",
      target_sheet="Sheet1",
      target=@store.CellCoord::parse_a1("B3"),
    ),
  )
  assert_true(
    slave.depends_on(
      formula_sheet="Sheet1",
      target_sheet="Sheet1",
      target=@store.CellCoord::parse_a1("C3"),
    ),
  )
  assert_true(
    slave.depends_on(
      formula_sheet="Sheet1",
      target_sheet="Sheet1",
      target=@store.CellCoord::parse_a1("D4"),
    ),
  )
  assert_false(
    slave.depends_on(
      formula_sheet="Sheet1",
      target_sheet="Sheet1",
      target=@store.CellCoord::parse_a1("Z9"),
    ),
  )
  // Shifting above row 1 falls back conservatively.
  let oob = @store.FormulaCell::from_shared_master(
    master_expr="A1+B1",
    master_coord=@store.CellCoord::parse_a1("C2"),
    slave_coord=@store.CellCoord::parse_a1("C1"),
    raw_f_xml="<f t=\"shared\" si=\"1\"/>",
    cached_value=@store.CellValue::Empty,
  )
  assert_true(oob.conservative_volatile_or_unresolved)
}

///|
test "MergeRange normalization, DerivedDependencyIndex, and SheetState dirty_coords/formulas" {
  let a1 = @store.CellCoord::parse_a1("A1")
  let b1 = @store.CellCoord::parse_a1("B1")
  let b2 = @store.CellCoord::parse_a1("B2")
  let c1 = @store.CellCoord::parse_a1("C1")
  let mr = @store.MergeRange::new(b2, a1)
  assert_eq(mr.start, a1)
  assert_eq(mr.end, b2)
  assert_eq(mr.to_ref(), "A1:B2")
  assert_false(mr.contains_non_master(a1))
  assert_true(mr.contains_non_master(b1))
  assert_true(mr.contains_non_master(b2))
  assert_false(mr.contains_non_master(c1))
  assert_eq(@store.MergeRange::new(a1, a1).to_ref(), "A1")

  let chart_dep = @store.DerivedDependency::new(
    kind=@store.DerivedDepKind::Chart(
      part="xl/charts/chart1.xml",
      formula="Data!$A$1:$A$2",
    ),
    source_sheet="",
    refs=ReadOnlyArray::from_array([
      @store.FormulaRef::Range(
        sheet=Some("Data"),
        start=a1,
        end=@store.CellCoord::parse_a1("A2"),
      ),
    ]),
    conservative_unresolved=false,
  )
  let pv_dep = @store.DerivedDependency::new(
    kind=@store.DerivedDepKind::ExternalOrOpaqueDerived(
      part="xl/pivotCache/pivotCacheDefinition1.xml",
      detail="worksheetSource Data!C1:D2",
    ),
    source_sheet="Data",
    refs=ReadOnlyArray::from_array([
      @store.FormulaRef::Range(
        sheet=Some("Data"),
        start=c1,
        end=@store.CellCoord::parse_a1("D2"),
      ),
    ]),
    conservative_unresolved=false,
  )
  let idx = @store.DerivedDependencyIndex::from_array([chart_dep]).merge(
    @store.DerivedDependencyIndex::from_array([pv_dep]),
  )
  assert_eq(idx.length(), 2)
  assert_eq(
    idx.find_blocker(target_sheet="data", target_coord=a1),
    Some(
      @store.DerivedDepKind::Chart(
        part="xl/charts/chart1.xml",
        formula="Data!$A$1:$A$2",
      ),
    ),
  )
  assert_true(
    idx.find_blocker(target_sheet="Data", target_coord=c1)
    is Some(@store.DerivedDepKind::ExternalOrOpaqueDerived(..)),
  )
  assert_eq(idx.find_blocker(target_sheet="Other", target_coord=a1), None)

  let s0 = @store.SheetState::unloaded(
    id=@base.NodeId::new(1UL),
    sheet_id=1,
    name="Sheet1",
    part_path="xl/worksheets/sheet1.xml",
  )
  let fc = @store.FormulaCell::from_xml(
    expr="A1+1",
    raw_f_xml="<f>A1+1</f>",
    cached_value=@store.CellValue::Number(2.0),
  )
  let s1 = s0.with_cell(
    @store.CellRecord::new(
      coord=b1,
      value=@store.CellValue::Number(2.0),
      formula=Some(fc),
      dirty=false,
    ),
    dirty=false,
  )
  assert_eq(s1.formulas().length(), 1)
  assert_true(s1.dirty_coords.is_empty())
  let s2 = s1.with_cell(
    @store.CellRecord::new(
      coord=a1,
      value=@store.CellValue::Number(10.0),
      dirty=true,
    ),
    dirty=true,
  )
  assert_eq(s2.formulas().length(), 1)
  assert_eq(s2.dirty_coords.get(a1), Some(true))
  assert_eq(s2.dirty_coords.get(b1), None)
  let s3 = s2.with_cell(
    @store.CellRecord::new(
      coord=a1,
      value=@store.CellValue::Number(10.0),
      dirty=false,
    ),
    dirty=false,
  )
  assert_eq(s3.dirty_coords.get(a1), None)
}

///|
test "FormulaCell parses Unicode unquoted sheet names and keeps Unicode defined names conservative" {
  let cyrillic = @store.FormulaCell::from_xml(
    expr="Лист1!$E$1",
    raw_f_xml="<f>Лист1!$E$1</f>",
    cached_value=@store.CellValue::Empty,
  )
  assert_false(cyrillic.conservative_volatile_or_unresolved)
  assert_true(
    cyrillic.depends_on(
      formula_sheet="Диаграмма1",
      target_sheet="Лист1",
      target=@store.CellCoord::parse_a1("E1"),
    ),
  )
  assert_false(
    cyrillic.depends_on(
      formula_sheet="Диаграмма1",
      target_sheet="Лист1",
      target=@store.CellCoord::parse_a1("Z1"),
    ),
  )

  let cjk = @store.FormulaCell::from_xml(
    expr="工作表1!$A$1:$B$2",
    raw_f_xml="<f>工作表1!$A$1:$B$2</f>",
    cached_value=@store.CellValue::Empty,
  )
  assert_false(cjk.conservative_volatile_or_unresolved)
  assert_true(
    cjk.depends_on(
      formula_sheet="Sheet1",
      target_sheet="工作表1",
      target=@store.CellCoord::parse_a1("B2"),
    ),
  )
  assert_false(
    cjk.depends_on(
      formula_sheet="Sheet1",
      target_sheet="工作表1",
      target=@store.CellCoord::parse_a1("Z9"),
    ),
  )

  let jp = @store.FormulaCell::from_xml(
    expr="シート1!$C$3:シート1!$D$4",
    raw_f_xml="<f>シート1!$C$3:シート1!$D$4</f>",
    cached_value=@store.CellValue::Empty,
  )
  assert_false(jp.conservative_volatile_or_unresolved)
  assert_true(
    jp.depends_on(
      formula_sheet="Sheet1",
      target_sheet="シート1",
      target=@store.CellCoord::parse_a1("D4"),
    ),
  )
  assert_false(
    jp.depends_on(
      formula_sheet="Sheet1",
      target_sheet="シート1",
      target=@store.CellCoord::parse_a1("A1"),
    ),
  )

  // Unicode defined name (no `!`) stays conservative.
  let defined = @store.FormulaCell::from_xml(
    expr="税率*A1",
    raw_f_xml="<f>税率*A1</f>",
    cached_value=@store.CellValue::Empty,
  )
  assert_true(defined.conservative_volatile_or_unresolved)

  // Shared-formula shift preserves Unicode unquoted sheet name.
  let shifted = @store.FormulaCell::from_shared_master(
    master_expr="Лист1!A2+$B$1",
    master_coord=@store.CellCoord::parse_a1("C2"),
    slave_coord=@store.CellCoord::parse_a1("C3"),
    raw_f_xml="<f t=\"shared\" si=\"0\"/>",
    cached_value=@store.CellValue::Empty,
  )
  assert_false(shifted.conservative_volatile_or_unresolved)
  assert_eq(shifted.expr, "Лист1!A3+$B$1")
  assert_true(
    shifted.depends_on(
      formula_sheet="Sheet1",
      target_sheet="Лист1",
      target=@store.CellCoord::parse_a1("A3"),
    ),
  )
  assert_false(
    shifted.depends_on(
      formula_sheet="Sheet1",
      target_sheet="Лист1",
      target=@store.CellCoord::parse_a1("A2"),
    ),
  )
}
