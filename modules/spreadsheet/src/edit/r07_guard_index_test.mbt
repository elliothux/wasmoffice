///|
/// R07 reverse-index formula guard regression and scaling tests.

///|
fn r07_cc(row : Int32, col : Int32) -> @store.CellCoord {
  @store.CellCoord::new(row~, col~) catch {
    _ => abort("invalid R07 test coord")
  }
}

///|
fn make_fanout_workbook(formula_count : Int32) -> @store.WorkbookState {
  let c1 = r07_cc(1, 3)
  let mut cells = @immut_hashmap.HashMap::empty()
  cells = cells.insert(
    c1,
    @store.CellRecord::new(coord=c1, value=@store.CellValue::Number(10.0)),
  )
  let formulas : Array[(@store.CellCoord, @store.FormulaCell)] = Array(
    capacity=formula_count,
  )
  for i in 1..<=formula_count {
    let coord = r07_cc(i, 1)
    let fc = @store.FormulaCell::from_xml(
      expr="C1+2",
      raw_f_xml="<f>C1+2</f>",
      cached_value=@store.CellValue::Number(12.0),
    )
    cells = cells.insert(
      coord,
      @store.CellRecord::new(
        coord~,
        value=@store.CellValue::Number(12.0),
        formula=Some(fc),
      ),
    )
    formulas.push((coord, fc))
  }
  let s1 = @store.SheetState::unloaded(
    id=@base.NodeId::new(1UL),
    sheet_id=1,
    name="Sheet1",
    part_path="xl/worksheets/sheet1.xml",
  ).with_loaded(
    cells,
    is_protected=false,
    formulas=ReadOnlyArray::from_array(formulas),
  )
  @store.WorkbookState::new(sheets=ReadOnlyArray::from_array([s1]))
}

///|
test "R07 scaling: unrelated Z9 edit checks 0 formulas across 10/1000/10000 formulas while C1 blocks" {
  let c1 = r07_cc(1, 3)
  let z9 = r07_cc(9, 26)
  let a1 = r07_cc(1, 1)
  let scales : Array[Int32] = [10, 1000, 10000]
  for n in scales {
    let wb = make_fanout_workbook(n)
    let session = @edit.WorkbookSession::new(
      doc_id=@base.DocumentId::new(700UL + n.to_uint64()),
      origin_digest="r07-scale-\{n}",
      initial_state=wb,
    )
    ignore(session.set_cell_number("Sheet1", z9, 42.0))
    let z9_checked = session.last_guard_checked_formulas()
    let z9_cand = session.last_guard_index_candidates()
    assert_eq(z9_checked, 0)
    assert_eq(z9_cand, 0)
    assert_eq(
      session.state().sheet_at(0).cell_value(z9),
      @store.CellValue::Number(42.0),
    )
    let ver_before = session.version_id()
    match
      (Ok(session.set_cell_number("Sheet1", c1, 99.0)) catch { e => Err(e) }) {
      Err(@base.UnsupportedConstruct(reason~)) => {
        assert_true(reason.contains("formula_recalc_not_delivered"))
        assert_true(!reason.contains("before P58.3C"))
        assert_true(reason.contains("enable calculation mode"))
      }
      _ => fail("expected UnsupportedConstruct when editing C1 at scale \{n}")
    }
    let c1_checked = session.last_guard_checked_formulas()
    let c1_cand = session.last_guard_index_candidates()
    assert_eq(c1_checked, 1)
    assert_eq(c1_cand, n)
    assert_eq(session.version_id(), ver_before)
    match
      (Ok(session.set_cell_number("Sheet1", a1, 55.0)) catch { e => Err(e) }) {
      Err(@base.UnsupportedConstruct(reason~)) => {
        assert_true(reason.contains("formula_recalc_not_delivered"))
        assert_true(!reason.contains("before P58.3C"))
        assert_true(reason.contains("enable calculation mode"))
      }
      _ => fail("expected UnsupportedConstruct on formula cell A1")
    }
    println(
      "R07 scale n=\{n}: Z9 checked=\{z9_checked} cand=\{z9_cand}; C1 checked=\{c1_checked} cand=\{c1_cand}",
    )
  }
}

///|
test "R07 cross-sheet point/range/col/row/wide refs and sheet rename update reverse index persistently" {
  let a1 = r07_cc(1, 1)
  let b1 = r07_cc(1, 2)
  let b5 = r07_cc(5, 2)
  let c1 = r07_cc(1, 3)
  let d100 = r07_cc(100, 4)
  let m200 = r07_cc(200, 13)
  let z100 = r07_cc(100, 26)
  let aa500 = r07_cc(500, 27)
  let e1 = r07_cc(1, 5)
  let f1 = r07_cc(1, 6)
  let data_sheet = @store.SheetState::unloaded(
    id=@base.NodeId::new(1UL),
    sheet_id=1,
    name="Data",
    part_path="xl/worksheets/sheet1.xml",
  ).with_loaded(@immut_hashmap.HashMap::empty(), is_protected=false)
  let mut sum_cells = @immut_hashmap.HashMap::empty()
  let add_fml = (
    map : @immut_hashmap.HashMap[@store.CellCoord, @store.CellRecord],
    coord : @store.CellCoord,
    expr : String,
  ) => {
    map.insert(
      coord,
      @store.CellRecord::new(
        coord~,
        value=@store.CellValue::Number(0.0),
        formula=Some(
          @store.FormulaCell::from_xml(
            expr~,
            raw_f_xml="<f>\{expr}</f>",
            cached_value=@store.CellValue::Number(0.0),
          ),
        ),
      ),
    )
  }
  sum_cells = add_fml(sum_cells, a1, "Data!C1")
  sum_cells = add_fml(sum_cells, b1, "SUM(Data!B2:B10)")
  sum_cells = add_fml(sum_cells, c1, "SUM(Data!D:D)")
  sum_cells = add_fml(sum_cells, e1, "SUM(Data!20:22)")
  let sum_sheet = @store.SheetState::unloaded(
    id=@base.NodeId::new(2UL),
    sheet_id=2,
    name="Summary",
    part_path="xl/worksheets/sheet2.xml",
  ).with_loaded(sum_cells, is_protected=false)
  let derived = @store.DerivedDependencyIndex::from_array([
    @store.DerivedDependency::new(
      kind=@store.DerivedDepKind::Chart(
        part="xl/charts/chart1.xml",
        formula="Data!$F$1:$F$5",
      ),
      source_sheet="",
      refs=ReadOnlyArray::from_array([
        @store.FormulaRef::Range(sheet=Some("Data"), start=f1, end=r07_cc(5, 6)),
      ]),
      conservative_unresolved=false,
    ),
  ])
  let wb_data = @store.WorkbookState::new(
    sheets=ReadOnlyArray::from_array([data_sheet, sum_sheet]),
    derived_deps=derived,
  )
  let s_data = @edit.WorkbookSession::new(
    doc_id=@base.DocumentId::new(711UL),
    origin_digest="r07-cross-sheet",
    initial_state=wb_data,
  )
  // Unrelated cells outside all tile/stripe buckets -> 0 checks.
  ignore(s_data.set_cell_number("Data", z100, 1.0))
  assert_eq(s_data.last_guard_checked_formulas(), 0)
  ignore(s_data.set_cell_number("Data", aa500, 2.0))
  assert_eq(s_data.last_guard_checked_formulas(), 0)
  // Point, range, whole-col, whole-row, and chart refs all block.
  for target in [c1, b5, d100, r07_cc(21, 20), f1] {
    assert_true(
      (Some(s_data.set_cell_number("Data", target, 9.0)) catch { _ => None })
      is None,
    )
  }
  // Structural edit on Data is blocked by cross-sheet formulas and chart.
  assert_true(
    (Some(s_data.insert_rows("Data", 1, 1)) catch { _ => None }) is None,
  )
  // Rename Data -> Metrics and verify reverse index + derived deps follow the rename.
  let wb_metrics = wb_data.with_sheet_renamed(0, "Metrics")
  let s_metrics = @edit.WorkbookSession::new(
    doc_id=@base.DocumentId::new(712UL),
    origin_digest="r07-rename",
    initial_state=wb_metrics,
  )
  ignore(s_metrics.set_cell_number("Metrics", z100, 3.0))
  assert_eq(s_metrics.last_guard_checked_formulas(), 0)
  for target in [c1, b5, d100, r07_cc(21, 20), f1] {
    assert_true(
      (Some(s_metrics.set_cell_number("Metrics", target, 7.0)) catch {
        _ => None
      })
      is None,
    )
  }
  assert_true(
    (Some(s_metrics.delete_rows("Metrics", 2, 1)) catch { _ => None }) is None,
  )
  // Original pre-rename workbook state remains isolated and still blocks Data!C1.
  assert_true(
    (Some(s_data.set_cell_number("Data", c1, 8.0)) catch { _ => None }) is None,
  )
  // Tall narrow range (col_stripe_ranges) protects interior M200 while AG500 (col 33) checks 0.
  let ag500 = r07_cc(500, 33)
  let wide_sheet = @store.SheetState::unloaded(
    id=@base.NodeId::new(3UL),
    sheet_id=3,
    name="Wide",
    part_path="xl/worksheets/sheet3.xml",
  ).with_loaded(
    add_fml(@immut_hashmap.HashMap::empty(), a1, "SUM(A10:Z2000)"),
    is_protected=false,
  )
  let s_wide = @edit.WorkbookSession::new(
    doc_id=@base.DocumentId::new(713UL),
    origin_digest="r07-wide",
    initial_state=@store.WorkbookState::new(
      sheets=ReadOnlyArray::from_array([wide_sheet]),
    ),
  )
  assert_true(
    (Some(s_wide.set_cell_number("Wide", m200, 1.0)) catch { _ => None })
    is None,
  )
  ignore(s_wide.set_cell_number("Wide", aa500, 2.0))
  // P1-03: non-matching range rect in the same stripe bucket checks 0 formulas.
  assert_eq(s_wide.last_guard_checked_formulas(), 0)
  assert_eq(s_wide.last_guard_index_candidates(), 0)
  ignore(s_wide.set_cell_number("Wide", ag500, 2.0))
  assert_eq(s_wide.last_guard_checked_formulas(), 0)
  // Truly wide range (> 16 row stripes AND > 16 col stripes) enters wide_ranges.
  let huge_sheet = @store.SheetState::unloaded(
    id=@base.NodeId::new(4UL),
    sheet_id=4,
    name="Huge",
    part_path="xl/worksheets/sheet4.xml",
  ).with_loaded(
    add_fml(@immut_hashmap.HashMap::empty(), a1, "SUM(A10:KB2000)"),
    is_protected=false,
  )
  let s_huge = @edit.WorkbookSession::new(
    doc_id=@base.DocumentId::new(714UL),
    origin_digest="r07-huge",
    initial_state=@store.WorkbookState::new(
      sheets=ReadOnlyArray::from_array([huge_sheet]),
    ),
  )
  assert_true(
    (Some(s_huge.set_cell_number("Huge", m200, 1.0)) catch { _ => None })
    is None,
  )
  ignore(s_huge.set_cell_number("Huge", r07_cc(2500, 400), 2.0))
  // P1-03: non-matching wide range rect checks 0 formulas.
  assert_eq(s_huge.last_guard_checked_formulas(), 0)
  assert_eq(s_huge.last_guard_index_candidates(), 0)
}

///|
test "R07 structural edits, undo/redo, fork, volatile formulas, and unloaded-sheet derived deps keep index exact" {
  let c1 = r07_cc(1, 3)
  let c3 = r07_cc(3, 3)
  let c4 = r07_cc(4, 3)
  let d5 = r07_cc(5, 4)
  let e5 = r07_cc(5, 5)
  let z9 = r07_cc(9, 26)
  let cells = @immut_hashmap.HashMap::empty().insert(
    c3,
    @store.CellRecord::new(
      coord=c3,
      value=@store.CellValue::Number(0.0),
      formula=Some(
        @store.FormulaCell::from_xml(
          expr="C1+1",
          raw_f_xml="<f>C1+1</f>",
          cached_value=@store.CellValue::Number(0.0),
        ),
      ),
    ),
  )
  let s1 = @store.SheetState::unloaded(
    id=@base.NodeId::new(1UL),
    sheet_id=1,
    name="Sheet1",
    part_path="xl/worksheets/sheet1.xml",
  ).with_loaded(cells, is_protected=false)
  let session = @edit.WorkbookSession::new(
    doc_id=@base.DocumentId::new(720UL),
    origin_digest="r07-struct-undo",
    initial_state=@store.WorkbookState::new(
      sheets=ReadOnlyArray::from_array([s1]),
    ),
  )
  // Insert row above C3 moves formula cell to C4; undo restores C3.
  let after_ins = session.insert_rows("Sheet1", 1, 1, allow_derived_edit=true)
  assert_eq(after_ins.sheet_at(0).formula_index().first_formula(), Some(c4))
  assert_eq(after_ins.sheet_at(0).formula_index().formula_count(), 1)
  assert_true(
    (Some(session.set_cell_number("Sheet1", c4, 5.0)) catch { _ => None })
    is None,
  )
  // Delete row 4 removes formula -> C1 becomes editable with 0 formula checks.
  let after_del = session.delete_rows("Sheet1", 4, 1, allow_derived_edit=true)
  assert_eq(after_del.sheet_at(0).formula_index().formula_count(), 0)
  ignore(session.set_cell_number("Sheet1", c1, 11.0))
  assert_eq(session.last_guard_checked_formulas(), 0)
  // Undo delete + undo insert restores C3 formula guard.
  ignore(session.undo())
  ignore(session.undo())
  assert_eq(
    session.state().sheet_at(0).formula_index().first_formula(),
    Some(c4),
  )
  ignore(session.undo())
  assert_eq(
    session.state().sheet_at(0).formula_index().first_formula(),
    Some(c3),
  )
  assert_true(
    (Some(session.set_cell_number("Sheet1", c1, 12.0)) catch { _ => None })
    is None,
  )
  // Fork isolation + undo/redo after adding and clearing a formula.
  ignore(session.set_cell_formula("Sheet1", d5, "E5+1"))
  assert_true(
    (Some(session.set_cell_number("Sheet1", e5, 1.0)) catch { _ => None })
    is None,
  )
  let forked = @edit.WorkbookSession::new(
    doc_id=@base.DocumentId::new(721UL),
    origin_digest="r07-fork",
    initial_state=session.state(),
  )
  ignore(session.clear_cell("Sheet1", d5, allow_derived_edit=true))
  ignore(session.set_cell_number("Sheet1", e5, 2.0))
  assert_eq(session.last_guard_checked_formulas(), 0)
  // Forked session still protects E5!
  assert_true(
    (Some(forked.set_cell_number("Sheet1", e5, 3.0)) catch { _ => None })
    is None,
  )
  // Undo restoring D5 blocks E5 again; redo unblocks E5 again.
  ignore(session.undo())
  ignore(session.undo())
  assert_true(
    (Some(session.set_cell_number("Sheet1", e5, 4.0)) catch { _ => None })
    is None,
  )
  ignore(session.redo())
  ignore(session.set_cell_number("Sheet1", e5, 5.0))
  // Conservative volatile formula blocks unrelated Z9 until cleared.
  ignore(session.set_cell_formula("Sheet1", d5, "INDIRECT(\"A1\")"))
  assert_true(
    (Some(session.set_cell_number("Sheet1", z9, 9.0)) catch { _ => None })
    is None,
  )
  ignore(session.clear_cell("Sheet1", d5, allow_derived_edit=true))
  ignore(session.set_cell_number("Sheet1", z9, 9.0))
  assert_eq(session.last_guard_checked_formulas(), 0)
  // Unloaded-sheet formula hydrated via DerivedDependencyIndex protects target across undo.
  let ver_pre = session.version_id()
  let id_pre = session.state_identity()
  session.hydrate_derived_deps(
    @store.DerivedDependencyIndex::from_array([
      @store.DerivedDependency::new(
        kind=@store.DerivedDepKind::Formula(sheet="SheetUnloaded", coord=c1),
        source_sheet="SheetUnloaded",
        refs=ReadOnlyArray::from_array([
          @store.FormulaRef::Cell(sheet=Some("Sheet1"), coord=z9),
        ]),
        conservative_unresolved=false,
      ),
    ]),
  )
  assert_eq(session.version_id(), ver_pre)
  assert_eq(session.state_identity(), id_pre)
  assert_true(
    (Some(session.set_cell_number("Sheet1", z9, 10.0)) catch { _ => None })
    is None,
  )
  ignore(session.undo())
  assert_true(
    (Some(session.set_cell_number("Sheet1", z9, 10.0)) catch { _ => None })
    is None,
  )
}

///|
fn make_shared_range_fanout_workbook(
  formula_count : Int32,
) -> @store.WorkbookState {
  let c1 = r07_cc(1, 3)
  let c2 = r07_cc(2, 3)
  let mut cells = @immut_hashmap.HashMap::empty()
  cells = cells.insert(
    c1,
    @store.CellRecord::new(coord=c1, value=@store.CellValue::Number(10.0)),
  )
  cells = cells.insert(
    c2,
    @store.CellRecord::new(coord=c2, value=@store.CellValue::Number(20.0)),
  )
  let formulas : Array[(@store.CellCoord, @store.FormulaCell)] = Array(
    capacity=formula_count,
  )
  for i in 1..<=formula_count {
    let coord = r07_cc(i, 1)
    let fc = @store.FormulaCell::from_xml(
      expr="=SUM(C1:C2)",
      raw_f_xml="<f>SUM(C1:C2)</f>",
      cached_value=@store.CellValue::Number(30.0),
    )
    cells = cells.insert(
      coord,
      @store.CellRecord::new(
        coord~,
        value=@store.CellValue::Number(30.0),
        formula=Some(fc),
      ),
    )
    formulas.push((coord, fc))
  }
  let s1 = @store.SheetState::unloaded(
    id=@base.NodeId::new(1UL),
    sheet_id=1,
    name="Sheet1",
    part_path="xl/worksheets/sheet1.xml",
  ).with_loaded(
    cells,
    is_protected=false,
    formulas=ReadOnlyArray::from_array(formulas),
  )
  @store.WorkbookState::new(sheets=ReadOnlyArray::from_array([s1]))
}

///|
test "P1-03 shared range deduplication: 10/1000/10000 SUM(C1:C2) formulas check 0 for Z9 and same-bucket D9, block C1" {
  let c1 = r07_cc(1, 3)
  let d9 = r07_cc(9, 4)
  let z9 = r07_cc(9, 26)
  for n in [10, 1000, 10000] {
    let wb = make_shared_range_fanout_workbook(n)
    let session = @edit.WorkbookSession::new(
      doc_id=@base.DocumentId::new(900UL + n.to_uint64()),
      origin_digest="p1-03-shared-range-\{n}",
      initial_state=wb,
    )
    // Different bucket (Z9) -> checked=0, cand=0.
    ignore(session.set_cell_number("Sheet1", z9, 7.0))
    assert_eq(session.last_guard_checked_formulas(), 0)
    assert_eq(session.last_guard_index_candidates(), 0)
    // Same 64x16 bucket as C1:C2 (D9) -> checked=0, cand=0!
    ignore(session.set_cell_number("Sheet1", d9, 13.0))
    assert_eq(session.last_guard_checked_formulas(), 0)
    assert_eq(session.last_guard_index_candidates(), 0)
    // Hit inside C1:C2 -> stops at first blocking formula (checked=1, cand=n).
    let blocked = Ok(session.set_cell_number("Sheet1", c1, 99.0)) catch {
      e => Err(e)
    }
    assert_true(blocked is Err(@base.UnsupportedConstruct(..)))
    assert_eq(session.last_guard_checked_formulas(), 1)
    assert_eq(session.last_guard_index_candidates(), n)
  }
  // Removing one owner leaves remaining owner protecting C1; removing last unblocks C1.
  let wb2 = make_shared_range_fanout_workbook(2)
  let s2 = @edit.WorkbookSession::new(
    doc_id=@base.DocumentId::new(999UL),
    origin_digest="p1-03-remove",
    initial_state=wb2,
  )
  ignore(s2.clear_cell("Sheet1", r07_cc(1, 1), allow_derived_edit=true))
  let still_blocked = Ok(s2.set_cell_number("Sheet1", c1, 5.0)) catch {
    e => Err(e)
  }
  assert_true(still_blocked is Err(@base.UnsupportedConstruct(..)))
  assert_eq(s2.last_guard_checked_formulas(), 1)
  assert_eq(s2.last_guard_index_candidates(), 1)
  ignore(s2.clear_cell("Sheet1", r07_cc(2, 1), allow_derived_edit=true))
  ignore(s2.set_cell_number("Sheet1", c1, 5.0))
  assert_eq(s2.last_guard_checked_formulas(), 0)
  assert_eq(s2.last_guard_index_candidates(), 0)
}
