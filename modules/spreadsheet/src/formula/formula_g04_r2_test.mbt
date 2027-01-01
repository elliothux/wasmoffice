///|
/// P58.3 Round 2 XLSX Formula Engine tests:
/// 1. Whole-column (`A:A`), whole-row (`1:1`), and union (`SUM((A1,A2))`) refs
/// 2. `FormulaCapability` classification and `NeedsExternalRecalc` (`FACT(A1)`)
/// 3. Deduplicated dirty-queue O(delta) recalculation on 2,000 independent formulas
/// 4. Dynamic array spill hydration, shrinking (`cleared_spill_coords`), and `#SPILL!`
/// 5. Real execution-path `CalcFaultInjection` hooks detected by `recalculate_cold()`

///|
fn r2_cc(row : Int32, col : Int32) -> @store.CellCoord {
  @store.CellCoord::new(row~, col~) catch {
    _ => abort("bad test coord")
  }
}

///|
fn r2_assert_num(actual : @store.CellValue, expected : Double) -> Unit raise {
  match actual {
    Number(v) =>
      if v.reinterpret_as_uint64() != expected.reinterpret_as_uint64() {
        fail("expected Number(\{expected}), got Number(\{v})")
      }
    other => fail("expected Number(\{expected}), got \{Repr(other)}")
  }
}

///|
fn r2_has_cold_mismatch(wb : @formula.CalcWorkbook) -> Bool {
  let cold = wb.recalculate_cold()
  let mut mismatch = false
  cold.each((pair, expected) => {
    let actual = wb.get_value(pair.0, pair.1)
    let ok = match (actual, expected) {
      (Number(a), Number(b)) =>
        if a.is_nan() && b.is_nan() {
          true
        } else {
          a.reinterpret_as_uint64() == b.reinterpret_as_uint64()
        }
      _ => actual == expected
    }
    if !ok {
      mismatch = true
    }
  })
  mismatch
}

///|
test "R2.1 whole-column, whole-row, and parenthesized union refs" {
  let wb = @formula.CalcWorkbook::new()
  ignore(wb.add_sheet("Sheet1"))
  wb.set_value("Sheet1", r2_cc(1, 1), Number(4.0))
  wb.set_value("Sheet1", r2_cc(2, 1), Number(3.0))
  wb.set_value("Sheet1", r2_cc(1, 2), Number(10.0))

  // Whole-column A:A and whole-row 1:1 evaluate via LiveSpanCursor and recalc cleanly.
  assert_eq(wb.set_formula("Sheet1", r2_cc(1, 3), "=SUM(A:A)"), Ok(()))
  assert_eq(wb.set_formula("Sheet1", r2_cc(2, 3), "=MIN(A:A)"), Ok(()))
  assert_eq(wb.set_formula("Sheet1", r2_cc(3, 3), "=MAX(A:A)"), Ok(()))
  assert_eq(wb.set_formula("Sheet1", r2_cc(4, 3), "=SUM(1:1)"), Ok(()))
  assert_eq(wb.set_formula("Sheet1", r2_cc(5, 3), "=SUBTOTAL(109,A:A)"), Ok(()))
  r2_assert_num(wb.get_value("Sheet1", r2_cc(1, 3)), 7.0)
  r2_assert_num(wb.get_value("Sheet1", r2_cc(2, 3)), 3.0)
  r2_assert_num(wb.get_value("Sheet1", r2_cc(3, 3)), 4.0)
  // Row 1 contains A1=4, B1=10, C1=7 => 21.
  r2_assert_num(wb.get_value("Sheet1", r2_cc(4, 3)), 21.0)
  r2_assert_num(wb.get_value("Sheet1", r2_cc(5, 3)), 7.0)

  // Parenthesized union refs across SUM/AVERAGE/COUNT/MIN/MAX.
  assert_eq(wb.set_formula("Sheet1", r2_cc(1, 4), "=SUM((A1,A2))"), Ok(()))
  assert_eq(wb.set_formula("Sheet1", r2_cc(2, 4), "=AVERAGE((A1,A2))"), Ok(()))
  assert_eq(wb.set_formula("Sheet1", r2_cc(3, 4), "=COUNT((A1,A2))"), Ok(()))
  assert_eq(wb.set_formula("Sheet1", r2_cc(4, 4), "=MIN((A1,A2))"), Ok(()))
  assert_eq(wb.set_formula("Sheet1", r2_cc(5, 4), "=MAX((A1,A2))"), Ok(()))
  assert_eq(wb.set_formula("Sheet1", r2_cc(6, 4), "=SUM((4,3))"), Ok(()))
  r2_assert_num(wb.get_value("Sheet1", r2_cc(1, 4)), 7.0)
  r2_assert_num(wb.get_value("Sheet1", r2_cc(2, 4)), 3.5)
  r2_assert_num(wb.get_value("Sheet1", r2_cc(3, 4)), 2.0)
  r2_assert_num(wb.get_value("Sheet1", r2_cc(4, 4)), 3.0)
  r2_assert_num(wb.get_value("Sheet1", r2_cc(5, 4)), 4.0)
  r2_assert_num(wb.get_value("Sheet1", r2_cc(6, 4)), 7.0)

  // Editing A1 updates whole-column, whole-row, and union formulas.
  wb.set_value("Sheet1", r2_cc(1, 1), Number(9.0))
  r2_assert_num(wb.get_value("Sheet1", r2_cc(1, 3)), 12.0)
  r2_assert_num(wb.get_value("Sheet1", r2_cc(3, 3)), 9.0)
  // Row 1 now contains A1=9, B1=10, C1=SUM(A:A)=12, D1=SUM((A1,A2))=12 => 43.
  r2_assert_num(wb.get_value("Sheet1", r2_cc(4, 3)), 43.0)
  r2_assert_num(wb.get_value("Sheet1", r2_cc(1, 4)), 12.0)
  r2_assert_num(wb.get_value("Sheet1", r2_cc(2, 4)), 6.0)
  r2_assert_num(wb.get_value("Sheet1", r2_cc(5, 4)), 9.0)

  // Inserting a row keeps whole-column ref A:A intact instead of #REF!.
  wb.insert_rows("Sheet1", 2, 1)
  assert_eq(wb.get_formula_text("Sheet1", r2_cc(1, 3)), Some("=SUM(A:A)"))
  assert_true(!r2_has_cold_mismatch(wb))
  assert_true(wb.has_structural_change("Sheet1"))
  assert_eq(wb.min_structural_row("Sheet1"), Some(2))
  assert_eq(wb.min_structural_col("Sheet1"), None)
  wb.clear_structural_dirty()
  assert_true(!wb.has_structural_change("Sheet1"))

  // Whole-row ref round-trip parsing and rendering.
  match @formula.parse_formula("=SUM($1:$5)") {
    Ok(ast) => assert_eq(ast.to_formula_string(), "=SUM($1:$5)")
    Err(msg) => fail("expected valid whole-row parse, got \{msg}")
  }
}

///|
test "R2.2 formula capability classification and NeedsExternalRecalc for FACT" {
  assert_eq(
    @formula.classify_formula("=SUM((A1,A2))"),
    @formula.FormulaCapability::Computable,
  )
  assert_eq(
    @formula.classify_formula("=FACT(A1)"),
    @formula.FormulaCapability::UnsupportedFunction(["FACT"]),
  )
  assert_true(
    @formula.classify_formula("=INDIRECT(\"A1\")")
    is @formula.FormulaCapability::UnresolvedDeps(_),
  )
  assert_true(
    @formula.classify_formula("=OFFSET(A1,1,0)")
    is @formula.FormulaCapability::UnresolvedDeps(_),
  )
  assert_true(
    @formula.classify_formula("=SUM(Table1[Amount])")
    is @formula.FormulaCapability::UnresolvedDeps(_),
  )

  let wb = @formula.CalcWorkbook::new()
  ignore(wb.add_sheet("Sheet1"))
  wb.set_value("Sheet1", r2_cc(1, 1), Number(3.0))
  assert_eq(
    wb.set_formula(
      "Sheet1",
      r2_cc(1, 2),
      "=FACT(A1)",
      initial_cached_value=Number(6.0),
    ),
    Ok(()),
  )
  assert_eq(
    wb.formula_capability("Sheet1", r2_cc(1, 2)),
    @formula.FormulaCapability::UnsupportedFunction(["FACT"]),
  )
  r2_assert_num(wb.get_value("Sheet1", r2_cc(1, 2)), 6.0)
  assert_true(!wb.is_needs_external_recalc("Sheet1", r2_cc(1, 2)))
  assert_eq(wb.needs_external_recalc_coords("Sheet1"), [])

  // Editing unrelated Z1 preserves baseline cache 6.0 and flag false.
  wb.set_value("Sheet1", r2_cc(1, 26), Number(123.0))
  r2_assert_num(wb.get_value("Sheet1", r2_cc(1, 2)), 6.0)
  assert_true(!wb.is_needs_external_recalc("Sheet1", r2_cc(1, 2)))

  // Downstream formula sees baseline 6.0 before precedent change.
  assert_eq(wb.set_formula("Sheet1", r2_cc(1, 3), "=B1+1"), Ok(()))
  r2_assert_num(wb.get_value("Sheet1", r2_cc(1, 3)), 7.0)

  // Editing precedent A1 marks B1 needs_external_recalc and clears stale 6.0.
  wb.set_value("Sheet1", r2_cc(1, 1), Number(4.0))
  assert_true(wb.is_needs_external_recalc("Sheet1", r2_cc(1, 2)))
  assert_eq(wb.needs_external_recalc_coords("Sheet1"), [r2_cc(1, 2)])
  assert_eq(wb.get_value("Sheet1", r2_cc(1, 2)), Empty)
  // Downstream no longer uses stale 6.0 (Empty + 1 == 1.0).
  r2_assert_num(wb.get_value("Sheet1", r2_cc(1, 3)), 1.0)

  // Unresolved formula loaded from file is tracked without failing.
  assert_eq(
    wb.set_formula(
      "Sheet1",
      r2_cc(2, 2),
      "=SUM(Table1[Amount])",
      initial_cached_value=Number(50.0),
      is_initial_from_file=true,
    ),
    Ok(()),
  )
  assert_true(wb.has_unresolved_formulas("Sheet1"))
  assert_eq(wb.unresolved_formula_coords("Sheet1"), [r2_cc(2, 2)])
  r2_assert_num(wb.get_value("Sheet1", r2_cc(2, 2)), 50.0)
}

///|
test "R2.3 dirty-queue O(delta) recalc across 2000 independent formulas" {
  let wb = @formula.CalcWorkbook::new()
  ignore(wb.add_sheet("Sheet1"))
  wb.set_calc_mode(@formula.CalcMode::Manual)
  for r in 1..<=2000 {
    wb.set_value("Sheet1", r2_cc(r, 1), Number(r.to_double()))
    assert_eq(wb.set_formula("Sheet1", r2_cc(r, 2), "=A\{r}*2"), Ok(()))
  }
  assert_eq(wb.sheet_formula_coords("Sheet1").length(), 2000)
  let init_stats = wb.recalculate()
  assert_eq(init_stats.evaluated_cells, 2000)
  assert_eq(wb.dirty_formula_coords("Sheet1").length(), 0)

  // Switch to Automatic and edit 1 input cell: only 1 formula evaluates/touches.
  wb.set_calc_mode(@formula.CalcMode::Automatic)
  wb.apply_value_delta("Sheet1", r2_cc(1337, 1), Number(50.0))
  assert_eq(wb.last_stats().evaluated_cells, 1)
  assert_eq(wb.last_recalc_touched_formula_count(), 1)
  assert_eq(wb.last_recalc_evaluated_coords(), [("Sheet1", r2_cc(1337, 2))])
  r2_assert_num(wb.get_value("Sheet1", r2_cc(1337, 2)), 100.0)
  r2_assert_num(wb.get_value("Sheet1", r2_cc(1, 2)), 2.0)

  // Incremental grid replacement updates only the passed changed coord.
  let cur_grid = wb.sheet_grid("Sheet1").unwrap()
  let rec = @store.CellRecord::new(coord=r2_cc(42, 1), value=Number(21.0))
  let (next_grid, _) = cur_grid.set_cell(42, 1, rec)
  wb.replace_sheet_grid_incremental("Sheet1", next_grid, [r2_cc(42, 1)])
  assert_eq(wb.last_stats().evaluated_cells, 1)
  assert_eq(wb.last_recalc_touched_formula_count(), 1)
  assert_eq(wb.last_recalc_evaluated_coords(), [("Sheet1", r2_cc(42, 2))])
  r2_assert_num(wb.get_value("Sheet1", r2_cc(42, 2)), 42.0)

  // apply_formula_delta removes a formula without calling snapshot().
  assert_eq(
    wb.apply_formula_delta(
      "Sheet1",
      r2_cc(42, 2),
      None,
      value_if_cleared=Number(99.0),
    ),
    Ok(()),
  )
  assert_eq(wb.get_formula_text("Sheet1", r2_cc(42, 2)), None)
  assert_eq(wb.sheet_formula_coords("Sheet1").length(), 1999)
  r2_assert_num(wb.get_value("Sheet1", r2_cc(42, 2)), 99.0)
}

///|
test "R2.4 dynamic array spill hydration, shrinking, cleared coords, and obstruction" {
  let wb = @formula.CalcWorkbook::new()
  ignore(wb.add_sheet("Sheet1"))
  // Simulate reopened xlsx cells F1:F3 already holding 10, 15, 20.
  wb.set_value("Sheet1", r2_cc(1, 6), Number(10.0))
  wb.set_value("Sheet1", r2_cc(2, 6), Number(15.0))
  wb.set_value("Sheet1", r2_cc(3, 6), Number(20.0))
  wb.register_initial_spill_footprint("Sheet1", r2_cc(1, 6), 1, 6, 3, 6)
  assert_true(!wb.is_spill_derived_cell("Sheet1", r2_cc(1, 6)))
  assert_true(wb.is_spill_derived_cell("Sheet1", r2_cc(2, 6)))
  assert_true(wb.is_spill_derived_cell("Sheet1", r2_cc(3, 6)))
  assert_eq(wb.spill_owner_of("Sheet1", r2_cc(2, 6)), Some(r2_cc(1, 6)))
  assert_eq(wb.spill_owner_of("Sheet1", r2_cc(4, 6)), None)

  // Hydrated F2:F3 are not treated as obstacles for SEQUENCE(3,1,10,5).
  assert_eq(
    wb.set_formula(
      "Sheet1",
      r2_cc(1, 6),
      "=SEQUENCE(3,1,10,5)",
      is_initial_from_file=true,
    ),
    Ok(()),
  )
  r2_assert_num(wb.get_value("Sheet1", r2_cc(1, 6)), 10.0)
  r2_assert_num(wb.get_value("Sheet1", r2_cc(2, 6)), 15.0)
  r2_assert_num(wb.get_value("Sheet1", r2_cc(3, 6)), 20.0)
  assert_eq(wb.spill_range_of("Sheet1", r2_cc(1, 6)), Some((1, 6, 3, 6)))

  // Shrinking to SEQUENCE(2,1,10,5) clears F3 and records it in cleared_spill_coords.
  assert_eq(
    wb.set_formula("Sheet1", r2_cc(1, 6), "=SEQUENCE(2,1,10,5)"),
    Ok(()),
  )
  r2_assert_num(wb.get_value("Sheet1", r2_cc(1, 6)), 10.0)
  r2_assert_num(wb.get_value("Sheet1", r2_cc(2, 6)), 15.0)
  assert_eq(wb.get_value("Sheet1", r2_cc(3, 6)), Empty)
  assert_eq(wb.spill_range_of("Sheet1", r2_cc(1, 6)), Some((1, 6, 2, 6)))
  assert_eq(wb.cleared_spill_coords("Sheet1"), [r2_cc(3, 6)])
  assert_true(!wb.is_spill_derived_cell("Sheet1", r2_cc(3, 6)))

  // Expanding into user-occupied F4=99 produces #SPILL! and spill_range_of == None.
  wb.set_value("Sheet1", r2_cc(4, 6), Number(99.0))
  assert_eq(
    wb.set_formula("Sheet1", r2_cc(1, 6), "=SEQUENCE(4,1,10,5)"),
    Ok(()),
  )
  assert_eq(wb.get_value("Sheet1", r2_cc(1, 6)), Error("#SPILL!"))
  assert_eq(wb.spill_range_of("Sheet1", r2_cc(1, 6)), None)
  r2_assert_num(wb.get_value("Sheet1", r2_cc(4, 6)), 99.0)
}

///|
test "R2.5 real execution-path CalcFaultInjection modes detected by recalculate_cold" {
  // 1. DropDepInvalidation
  let wb1 = @formula.CalcWorkbook::new()
  ignore(wb1.add_sheet("Sheet1"))
  wb1.set_value("Sheet1", r2_cc(1, 1), Number(5.0))
  assert_eq(wb1.set_formula("Sheet1", r2_cc(1, 2), "=A1*2"), Ok(()))
  r2_assert_num(wb1.get_value("Sheet1", r2_cc(1, 2)), 10.0)
  wb1.set_fault_injection(
    @formula.CalcFaultInjection::DropDepInvalidation(
      source_sheet="Sheet1",
      source_coord=r2_cc(1, 1),
      target_sheet="Sheet1",
      target_coord=r2_cc(1, 2),
    ),
  )
  wb1.set_value("Sheet1", r2_cc(1, 1), Number(20.0))
  // Live value stays stale (10.0); cold oracle detects mismatch (40.0).
  r2_assert_num(wb1.get_value("Sheet1", r2_cc(1, 2)), 10.0)
  assert_true(r2_has_cold_mismatch(wb1))

  // 2. SkipEvalCell
  let wb2 = @formula.CalcWorkbook::new()
  ignore(wb2.add_sheet("Sheet1"))
  wb2.set_value("Sheet1", r2_cc(1, 1), Number(5.0))
  assert_eq(wb2.set_formula("Sheet1", r2_cc(1, 2), "=A1*2"), Ok(()))
  wb2.set_fault_injection(
    @formula.CalcFaultInjection::SkipEvalCell(sheet="Sheet1", coord=r2_cc(1, 2)),
  )
  wb2.set_value("Sheet1", r2_cc(1, 1), Number(20.0))
  r2_assert_num(wb2.get_value("Sheet1", r2_cc(1, 2)), 10.0)
  assert_true(r2_has_cold_mismatch(wb2))

  // 3. OmitFormulaFromGraph
  let wb3 = @formula.CalcWorkbook::new()
  ignore(wb3.add_sheet("Sheet1"))
  wb3.set_value("Sheet1", r2_cc(1, 1), Number(5.0))
  wb3.set_fault_injection(
    @formula.CalcFaultInjection::OmitFormulaFromGraph(
      sheet="Sheet1",
      coord=r2_cc(1, 2),
    ),
  )
  assert_eq(wb3.set_formula("Sheet1", r2_cc(1, 2), "=A1*2"), Ok(()))
  assert_eq(wb3.get_value("Sheet1", r2_cc(1, 2)), Empty)
  assert_true(r2_has_cold_mismatch(wb3))
}
