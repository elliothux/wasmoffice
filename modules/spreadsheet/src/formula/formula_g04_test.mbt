///|
/// Comprehensive P58.3C / G04 acceptance test suite covering:
/// 1. Kulisch34 exactness & `[1e16, -1e16, 1]` across mutations/evictions/permutations
/// 2. 8-facet Salsa early cutoff, `FORMULATEXT`, `SEQUENCE`, shared formulas, structure
/// 3. On-demand subscriptions, multi-sheet isolation, and local reverse index
/// 4. Auto/Manual mode, chart series bindings, errors, ROUND, and `CalcEnv`

///|
fn cc(row : Int32, col : Int32) -> @store.CellCoord {
  @store.CellCoord::new(row~, col~) catch {
    _ => abort("bad test coord")
  }
}

///|
fn assert_num(actual : @store.CellValue, expected : Double) -> Unit raise {
  match actual {
    Number(v) =>
      if v.reinterpret_as_uint64() != expected.reinterpret_as_uint64() {
        fail(
          "expected number \{expected} (bits \{expected.reinterpret_as_uint64()}), got \{v} (bits \{v.reinterpret_as_uint64()})",
        )
      }
    other => fail("expected Number(\{expected}), got \{Repr(other)}")
  }
}

///|
fn assert_matches_cold(wb : @formula.CalcWorkbook) -> Unit raise {
  let cold = wb.recalculate_cold()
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
      fail(
        "cold mismatch at \{pair.0}!\{pair.1.to_a1()}: got \{Repr(actual)}, cold=\{Repr(expected)}",
      )
    }
  })
}

///|
fn grid_set_num(
  grid : @store.SheetGrid,
  row : Int32,
  col : Int32,
  val : Double,
) -> @store.SheetGrid {
  let rec = @store.CellRecord::new(coord=cc(row, col), value=Number(val))
  let (next, _) = grid.set_cell(row, col, rec)
  next
}

///|
test "G04.1 Kulisch34 exactness, permutations, eviction, compaction, undo-redo, 512-row cancellation" {
  // All 6 permutations of [1e16, -1e16, 1.0] must yield exact 1.0.
  let perms : Array[Array[Double]] = [
    [1.0e16, -1.0e16, 1.0],
    [1.0e16, 1.0, -1.0e16],
    [-1.0e16, 1.0e16, 1.0],
    [-1.0e16, 1.0, 1.0e16],
    [1.0, 1.0e16, -1.0e16],
    [1.0, -1.0e16, 1.0e16],
  ]
  for p in perms {
    let acc = @formula.Kulisch34::zero()
    for v in p {
      acc.add(v)
    }
    assert_eq(acc.finalize(), 1.0)
    assert_eq(acc.item_count(), 3)
  }

  // Merge and add_inplace must preserve unrounded exactness.
  let a = @formula.Kulisch34::zero()
  a.add(1.0e16)
  a.add(1.0)
  let b = @formula.Kulisch34::zero()
  b.add(-1.0e16)
  assert_eq(a.merge(b).finalize(), 1.0)
  let a2 = a.clone()
  a2.add_inplace(b)
  assert_eq(a2.finalize(), 1.0)

  // Subnormal precision surviving massive cancellation.
  let sub_acc = @formula.Kulisch34::zero()
  let smallest_sub = UInt64::reinterpret_as_double(1UL)
  sub_acc.add(1.0e16)
  sub_acc.add(smallest_sub)
  sub_acc.add(-1.0e16)
  assert_eq(sub_acc.finalize().reinterpret_as_uint64(), 1UL)

  // Exact IEEE-754 round-to-nearest-even tie breaking.
  let half_ulp = 1.0 / 9007199254740992.0 // 2^-53
  let q_ulp = half_ulp / 2.0 // 2^-54
  let tie_even = @formula.Kulisch34::zero()
  tie_even.add(1.0)
  tie_even.add(half_ulp)
  assert_eq(tie_even.finalize(), 1.0) // ties to even (LSB 0)
  let tie_above = @formula.Kulisch34::zero()
  tie_above.add(1.0)
  tie_above.add(half_ulp)
  tie_above.add(q_ulp)
  assert_true(tie_above.finalize() > 1.0)

  // Reversible special counts (NaN, +Inf, -Inf) and exact subtraction.
  let inv = @formula.Kulisch34::zero()
  inv.add(1.0e16)
  inv.add(1.0)
  inv.sub(1.0e16)
  assert_eq(inv.finalize(), 1.0)
  assert_eq(inv.item_count(), 1)
  let inf_acc = @formula.Kulisch34::zero()
  inf_acc.add(1.0 / 0.0)
  assert_true(inf_acc.finalize().is_pos_inf())
  inf_acc.add(-1.0 / 0.0)
  assert_true(inf_acc.finalize().is_nan())
  inf_acc.sub(-1.0 / 0.0)
  assert_true(inf_acc.finalize().is_pos_inf())
  inf_acc.sub(1.0 / 0.0)
  assert_eq(inf_acc.finalize(), 0.0)

  // Sequential write [1e16, -1e16, 1] + eviction + rebuild + undo/redo via CalcWorkbook.
  let wb = @formula.CalcWorkbook::new()
  ignore(wb.add_sheet("Sheet1"))
  wb.set_value("Sheet1", cc(1, 1), Number(1.0e16))
  wb.set_value("Sheet1", cc(2, 1), Number(-1.0e16))
  wb.set_value("Sheet1", cc(3, 1), Number(1.0))
  assert_eq(wb.set_formula("Sheet1", cc(1, 2), "=SUM(A1:A3)"), Ok(()))
  assert_num(wb.get_value("Sheet1", cc(1, 2)), 1.0)
  let snap1 = wb.snapshot()

  // Evict subscription and rebuild cleanly from LiveSpanCursor.
  wb.aggregates().evict_all()
  assert_eq(wb.aggregates().active_accumulator_count(), 0)
  let grid1 = wb.sheet_grid("Sheet1").unwrap()
  assert_eq(wb.aggregates().subscribe_and_sum(1, grid1, 1, 1, 3, 1), Ok(1.0))

  // Write error cell into range -> propagates, clearing restores exact 1.0.
  wb.set_value("Sheet1", cc(2, 1), Error("#DIV/0!"))
  assert_eq(wb.get_value("Sheet1", cc(1, 2)), Error("#DIV/0!"))
  wb.set_value("Sheet1", cc(2, 1), Number(-1.0e16))
  assert_num(wb.get_value("Sheet1", cc(1, 2)), 1.0)

  // Restore snapshot and confirm exactness.
  wb.restore(snap1)
  assert_num(wb.get_value("Sheet1", cc(1, 2)), 1.0)

  // Write [-1e16, 1], then top-insert 1e16, then compact.
  let reg = @formula.TieredAggregateRegistry::new()
  let mut g = @store.SheetGrid::empty()
  g = grid_set_num(g, 1, 1, -1.0e16)
  g = grid_set_num(g, 2, 1, 1.0)
  assert_eq(reg.subscribe_and_sum(1, g, 1, 1, 2, 1), Ok(-9999999999999999.0))
  let (g_ins, _) = g.insert_rows(1, 1)
  let g_top = grid_set_num(g_ins, 1, 1, 1.0e16)
  let (g_comp, _) = g_top.compact()
  reg.on_axis_changed(
    1,
    g_comp.row_axis.generation(),
    g_comp.col_axis.generation(),
  )
  assert_eq(reg.subscribe_and_sum(1, g_comp, 1, 1, 3, 1), Ok(1.0))

  // 512-row cancellation: row 1 = 1e16, rows 2..511 = 1e-16, row 512 = -1e16.
  let wb512 = @formula.CalcWorkbook::new()
  ignore(wb512.add_sheet("Sheet1"))
  let expected_acc = @formula.Kulisch34::zero()
  wb512.set_value("Sheet1", cc(1, 1), Number(1.0e16))
  for r in 2..<=511 {
    wb512.set_value("Sheet1", cc(r, 1), Number(1.0e-16))
    expected_acc.add(1.0e-16)
  }
  wb512.set_value("Sheet1", cc(512, 1), Number(-1.0e16))
  assert_eq(wb512.set_formula("Sheet1", cc(1, 2), "=SUM(A1:A512)"), Ok(()))
  assert_num(wb512.get_value("Sheet1", cc(1, 2)), expected_acc.finalize())
  assert_matches_cold(wb512)
}

///|
test "G04.2 8-facet early cutoff, FORMULATEXT, SEQUENCE spill, shared formulas, structure, IF, SUBTOTAL" {
  let wb = @formula.CalcWorkbook::new()
  ignore(wb.add_sheet("Sheet1"))

  // Early cutoff: A1 changes from =1+1 to =2; B1 (=A1*10) skips eval, C1 (=FORMULATEXT(A1)) updates.
  assert_eq(wb.set_formula("Sheet1", cc(1, 1), "=1+1"), Ok(()))
  assert_eq(wb.set_formula("Sheet1", cc(1, 2), "=A1*10"), Ok(()))
  assert_eq(wb.set_formula("Sheet1", cc(1, 3), "=FORMULATEXT(A1)"), Ok(()))
  assert_num(wb.get_value("Sheet1", cc(1, 2)), 20.0)
  assert_eq(wb.get_value("Sheet1", cc(1, 3)), Text("=1+1"))
  let b1_evals_before = wb.cell_evaluated_count("Sheet1", cc(1, 2))
  let c1_evals_before = wb.cell_evaluated_count("Sheet1", cc(1, 3))
  assert_eq(wb.set_formula("Sheet1", cc(1, 1), "=2"), Ok(()))
  assert_num(wb.get_value("Sheet1", cc(1, 2)), 20.0)
  assert_eq(wb.get_value("Sheet1", cc(1, 3)), Text("=2"))
  assert_eq(wb.cell_evaluated_count("Sheet1", cc(1, 2)), b1_evals_before)
  assert_eq(wb.cell_evaluated_count("Sheet1", cc(1, 3)), c1_evals_before + 1)
  assert_true(wb.last_stats().early_cutoffs >= 1)

  // Dynamic array SEQUENCE spill + downstream SUM(E1#) + #SPILL! obstruction & recovery.
  assert_eq(
    wb.set_formula("Sheet1", cc(1, 5), "=SEQUENCE(2, 1, 10, 5)"),
    Ok(()),
  )
  assert_eq(wb.set_formula("Sheet1", cc(1, 7), "=SUM(E1#)"), Ok(()))
  assert_num(wb.get_value("Sheet1", cc(1, 5)), 10.0)
  assert_num(wb.get_value("Sheet1", cc(2, 5)), 15.0)
  assert_num(wb.get_value("Sheet1", cc(1, 7)), 25.0)

  assert_eq(
    wb.set_formula("Sheet1", cc(1, 5), "=SEQUENCE(4, 1, 10, 5)"),
    Ok(()),
  )
  let reg = wb.get_spill_region("Sheet1", cc(1, 5)).unwrap()
  assert_eq(reg.rows, 4)
  assert_eq(reg.cols, 1)
  assert_num(wb.get_value("Sheet1", cc(4, 5)), 25.0)
  assert_num(wb.get_value("Sheet1", cc(1, 7)), 70.0)

  // Place obstacle at E3 -> #SPILL! (obstacle itself stays intact).
  wb.set_value("Sheet1", cc(3, 5), Number(99.0))
  assert_eq(wb.get_value("Sheet1", cc(1, 5)), Error("#SPILL!"))
  assert_eq(wb.get_value("Sheet1", cc(1, 7)), Error("#SPILL!"))
  assert_num(wb.get_value("Sheet1", cc(3, 5)), 99.0)
  assert_eq(wb.get_value("Sheet1", cc(2, 5)), Empty)

  // Clear obstacle -> spill recovers to 70.
  wb.clear_cell("Sheet1", cc(3, 5))
  assert_num(wb.get_value("Sheet1", cc(1, 5)), 10.0)
  assert_num(wb.get_value("Sheet1", cc(3, 5)), 20.0)
  assert_num(wb.get_value("Sheet1", cc(1, 7)), 70.0)

  // IF lazy branch deps: H1=1 takes I1, so editing J1 does NOT re-evaluate K1.
  wb.set_value("Sheet1", cc(1, 8), Number(1.0))
  wb.set_value("Sheet1", cc(1, 9), Number(42.0))
  wb.set_value("Sheet1", cc(1, 10), Number(7.0))
  assert_eq(wb.set_formula("Sheet1", cc(1, 11), "=IF(H1>0,I1,J1)"), Ok(()))
  assert_num(wb.get_value("Sheet1", cc(1, 11)), 42.0)
  let if_evals = wb.cell_evaluated_count("Sheet1", cc(1, 11))
  wb.set_value("Sheet1", cc(1, 10), Number(999.0))
  assert_eq(wb.cell_evaluated_count("Sheet1", cc(1, 11)), if_evals)

  // Visibility facet: SUBTOTAL(109, ...) reacts to set_row_hidden.
  wb.set_value("Sheet1", cc(1, 12), Number(10.0))
  wb.set_value("Sheet1", cc(2, 12), Number(20.0))
  wb.set_value("Sheet1", cc(3, 12), Number(30.0))
  assert_eq(wb.set_formula("Sheet1", cc(1, 13), "=SUBTOTAL(109,L1:L3)"), Ok(()))
  assert_eq(wb.set_formula("Sheet1", cc(2, 13), "=SUM(L1:L3)"), Ok(()))
  assert_num(wb.get_value("Sheet1", cc(1, 13)), 60.0)
  wb.set_row_hidden("Sheet1", 2, true)
  assert_num(wb.get_value("Sheet1", cc(1, 13)), 40.0)
  assert_num(wb.get_value("Sheet1", cc(2, 13)), 60.0)

  // Shared formula group F1:F50 (=A1*2) with O(1) exception at F25, then structural edits.
  for r in 1..<=50 {
    wb.set_value("Sheet1", cc(r, 1), Number(r.to_double()))
  }
  assert_eq(wb.set_shared_formula("Sheet1", 1, 6, 50, 6, "=A1*2"), Ok(()))
  assert_num(wb.get_value("Sheet1", cc(25, 6)), 50.0)
  assert_eq(wb.set_formula("Sheet1", cc(25, 6), "=999"), Ok(()))
  let grp = wb.shared_group_at("Sheet1", cc(24, 6)).unwrap()
  assert_eq(grp.exceptions.get(cc(25, 6)), Some(true))
  assert_eq(grp.exceptions.get(cc(24, 6)), None)
  assert_num(wb.get_value("Sheet1", cc(25, 6)), 999.0)
  assert_num(wb.get_value("Sheet1", cc(26, 6)), 52.0)
  assert_matches_cold(wb)

  // Insert row at 10, delete row at 15, move rows 2..3 to 5 -> exact parity with cold oracle.
  wb.insert_rows("Sheet1", 10, 1)
  assert_matches_cold(wb)
  wb.delete_rows("Sheet1", 15, 1)
  assert_matches_cold(wb)
  wb.move_rows("Sheet1", 2, 2, 5)
  assert_matches_cold(wb)
}

///|
test "G04.3 on-demand subscriptions, multi-sheet isolation, local reverse index, and delete-row rebuild" {
  let wb = @formula.CalcWorkbook::new()
  let s1 = wb.add_sheet("Sheet1")
  let s2 = wb.add_sheet("Sheet2")
  let s3 = wb.add_sheet("Sheet 3")
  assert_true(s1 != s2 && s2 != s3)

  // Populate 100 subscribed columns (1..100) on Sheet1, leave cols 101..120 unsubscribed.
  for c in 1..<=100 {
    wb.set_value("Sheet1", cc(1, c), Number(c.to_double()))
    wb.set_value("Sheet1", cc(2, c), Number(10.0))
    let col_letters = @store.col_to_letters(c) catch { _ => abort("bad col") }
    assert_eq(
      wb.set_formula(
        "Sheet1",
        cc(3, c),
        "=SUM(\{col_letters}1:\{col_letters}2)",
      ),
      Ok(()),
    )
  }
  for c in 101..<=120 {
    wb.set_value("Sheet1", cc(1, c), Number(c.to_double()))
  }
  // Duplicate formula referencing Sheet1!A1:A2 deduplicates to same SubscriptionId.
  assert_eq(wb.set_formula("Sheet1", cc(4, 1), "=SUM(A1:A2)"), Ok(()))
  let key_a = @formula.AggregateRangeKey::new(s1, 1, 1, 2, 1)
  assert_true(wb.aggregates().subscription_id_of(key_a) is Some(_))

  // Multi-sheet same range coordinates never alias.
  wb.set_value("Sheet2", cc(1, 1), Number(500.0))
  wb.set_value("Sheet2", cc(2, 1), Number(25.0))
  assert_eq(wb.set_formula("Sheet2", cc(3, 1), "=SUM(A1:A2)"), Ok(()))
  wb.set_value("Sheet 3", cc(1, 1), Number(7.0))
  assert_eq(
    wb.set_formula("Sheet1", cc(5, 1), "=Sheet2!A1+'Sheet 3'!$A$1"),
    Ok(()),
  )
  assert_num(wb.get_value("Sheet1", cc(5, 1)), 507.0)
  assert_num(wb.get_value("Sheet2", cc(3, 1)), 525.0)
  assert_num(wb.get_value("Sheet1", cc(3, 1)), 11.0)

  // Unsubscribed columns (101..120) allocate zero accumulators.
  let alloc_cols = wb.aggregates().allocated_columns()
  assert_eq(alloc_cols.length(), 100)
  for c in alloc_cols {
    assert_true(c >= 1 && c <= 100)
  }
  assert_eq(wb.aggregates().active_accumulator_count(), 101) // 100 on Sheet1 + 1 on Sheet2

  // Local edit in col A touches ONLY col A's single deduplicated subscription.
  wb.set_value("Sheet1", cc(1, 1), Number(100.0))
  assert_eq(wb.aggregates().last_edit_touched_subscriptions(), 1)
  assert_num(wb.get_value("Sheet1", cc(3, 1)), 110.0)
  assert_num(wb.get_value("Sheet1", cc(4, 1)), 110.0)
  assert_num(wb.get_value("Sheet2", cc(3, 1)), 525.0)

  // Deleting a row on Sheet1 rebuilds Sheet1 sums without leaked deleted values and leaves Sheet2 intact.
  wb.delete_rows("Sheet1", 2, 1)
  assert_num(wb.get_value("Sheet1", cc(2, 1)), 100.0)
  assert_num(wb.get_value("Sheet2", cc(3, 1)), 525.0)
  assert_matches_cold(wb)

  // Evict all drops active accumulators and allocated columns to 0.
  wb.aggregates().evict_all()
  assert_eq(wb.aggregates().active_accumulator_count(), 0)
  assert_eq(wb.aggregates().allocated_columns().length(), 0)
}

///|
test "G04.4 Auto vs Manual mode, chart series, error propagation, ROUND, precedence, and DateSystem" {
  let wb = @formula.CalcWorkbook::new()
  ignore(wb.add_sheet("Sheet1"))
  wb.set_value("Sheet1", cc(1, 1), Number(10.0))
  assert_eq(wb.set_formula("Sheet1", cc(1, 2), "=A1*2"), Ok(()))
  assert_eq(wb.set_formula("Sheet1", cc(2, 2), "=B1+5"), Ok(()))
  wb.register_chart_series(@formula.ChartSeriesBinding::{
    chart_part: "xl/charts/chart1.xml",
    series_index: 0,
    sheet_name: "Sheet1",
    range_r1: 1,
    range_c1: 2,
    range_r2: 2,
    range_c2: 2,
  })
  assert_eq(wb.dirty_chart_parts().length(), 0)
  assert_eq(
    wb.evaluate_chart_series("xl/charts/chart1.xml", 0),
    ReadOnlyArray::from_array([Number(20.0), Number(25.0)]),
  )

  // Automatic mode updates formulas & charts immediately.
  wb.set_value("Sheet1", cc(1, 1), Number(15.0))
  assert_num(wb.get_value("Sheet1", cc(1, 2)), 30.0)
  assert_num(wb.get_value("Sheet1", cc(2, 2)), 35.0)
  assert_eq(wb.dirty_chart_parts().length(), 0)
  assert_eq(
    wb.evaluate_chart_series("xl/charts/chart1.xml", 0),
    ReadOnlyArray::from_array([Number(30.0), Number(35.0)]),
  )

  // Manual mode marks formulas and charts dirty without changing cached values.
  wb.set_calc_mode(@formula.CalcMode::Manual)
  wb.set_value("Sheet1", cc(1, 1), Number(20.0))
  assert_num(wb.get_value("Sheet1", cc(1, 2)), 30.0)
  assert_eq(wb.dirty_formula_coords("Sheet1"), [cc(1, 2), cc(2, 2)])
  assert_eq(wb.dirty_chart_parts(), ["xl/charts/chart1.xml"])
  assert_eq(
    wb.evaluate_chart_series("xl/charts/chart1.xml", 0),
    ReadOnlyArray::from_array([Number(30.0), Number(35.0)]),
  )

  // Explicit recalculate refreshes both formulas and chart cache.
  ignore(wb.recalculate())
  assert_num(wb.get_value("Sheet1", cc(1, 2)), 40.0)
  assert_num(wb.get_value("Sheet1", cc(2, 2)), 45.0)
  assert_eq(wb.dirty_formula_coords("Sheet1").length(), 0)
  assert_eq(wb.dirty_chart_parts().length(), 0)
  assert_eq(
    wb.evaluate_chart_series("xl/charts/chart1.xml", 0),
    ReadOnlyArray::from_array([Number(40.0), Number(45.0)]),
  )

  // Auto <-> Manual cycling matches cold oracle 100%.
  wb.set_value("Sheet1", cc(1, 1), Number(3.0))
  wb.set_calc_mode(@formula.CalcMode::Automatic)
  assert_num(wb.get_value("Sheet1", cc(2, 2)), 11.0)
  assert_matches_cold(wb)

  // Error propagation, cycles, and Excel functions.
  assert_eq(wb.set_formula("Sheet1", cc(1, 3), "=1/0"), Ok(()))
  assert_eq(wb.get_value("Sheet1", cc(1, 3)), Error("#DIV/0!"))
  assert_eq(wb.set_formula("Sheet1", cc(2, 3), "=AVERAGE(Z1:Z5)"), Ok(()))
  assert_eq(wb.get_value("Sheet1", cc(2, 3)), Error("#DIV/0!"))
  assert_eq(wb.set_formula("Sheet1", cc(3, 3), "=\"abc\"+1"), Ok(()))
  assert_eq(wb.get_value("Sheet1", cc(3, 3)), Error("#VALUE!"))
  assert_eq(wb.set_formula("Sheet1", cc(4, 3), "=UNKNOWNFN(1)"), Ok(()))
  assert_eq(wb.get_value("Sheet1", cc(4, 3)), Error("#NAME?"))
  assert_eq(wb.set_formula("Sheet1", cc(5, 3), "=IFERROR(1/0, 42)"), Ok(()))
  assert_num(wb.get_value("Sheet1", cc(5, 3)), 42.0)

  // Circular reference -> #REF! cleanly without hanging.
  assert_eq(wb.set_formula("Sheet1", cc(1, 4), "=D2+1"), Ok(()))
  assert_eq(wb.set_formula("Sheet1", cc(2, 4), "=D1+1"), Ok(()))
  assert_eq(wb.get_value("Sheet1", cc(1, 4)), Error("#REF!"))
  assert_eq(wb.get_value("Sheet1", cc(2, 4)), Error("#REF!"))

  // ROUND half-away-from-zero, ABS, LEN, CONCAT, MIN, MAX, COUNT, COUNTA, precedence.
  assert_eq(wb.set_formula("Sheet1", cc(1, 5), "=ROUND(2.5,0)"), Ok(()))
  assert_eq(wb.set_formula("Sheet1", cc(2, 5), "=ROUND(-2.5,0)"), Ok(()))
  assert_eq(wb.set_formula("Sheet1", cc(3, 5), "=ROUND(1.25,1)"), Ok(()))
  assert_eq(wb.set_formula("Sheet1", cc(4, 5), "=ROUND(-1.25,1)"), Ok(()))
  assert_eq(wb.set_formula("Sheet1", cc(5, 5), "=ROUND(25,-1)"), Ok(()))
  assert_num(wb.get_value("Sheet1", cc(1, 5)), 3.0)
  assert_num(wb.get_value("Sheet1", cc(2, 5)), -3.0)
  assert_num(wb.get_value("Sheet1", cc(3, 5)), 1.3)
  assert_num(wb.get_value("Sheet1", cc(4, 5)), -1.3)
  assert_num(wb.get_value("Sheet1", cc(5, 5)), 30.0)

  assert_eq(wb.set_formula("Sheet1", cc(6, 5), "=ABS(-7.5)"), Ok(()))
  assert_num(wb.get_value("Sheet1", cc(6, 5)), 7.5)
  assert_eq(
    wb.set_formula("Sheet1", cc(7, 5), "=CONCAT(\"he\",\"\"\"llo\")"),
    Ok(()),
  )
  assert_eq(wb.get_value("Sheet1", cc(7, 5)), Text("he\"llo"))
  assert_eq(wb.set_formula("Sheet1", cc(8, 5), "=LEN(E7)"), Ok(()))
  assert_num(wb.get_value("Sheet1", cc(8, 5)), 6.0)
  assert_eq(wb.set_formula("Sheet1", cc(9, 5), "=-2^2"), Ok(()))
  assert_num(wb.get_value("Sheet1", cc(9, 5)), 4.0)
  assert_eq(wb.set_formula("Sheet1", cc(10, 5), "=2^3^2"), Ok(()))
  assert_num(wb.get_value("Sheet1", cc(10, 5)), 64.0)
  assert_eq(wb.set_formula("Sheet1", cc(11, 5), "=50%"), Ok(()))
  assert_num(wb.get_value("Sheet1", cc(11, 5)), 0.5)
  assert_eq(wb.set_formula("Sheet1", cc(12, 5), "=1.5E-3"), Ok(()))
  assert_num(wb.get_value("Sheet1", cc(12, 5)), 0.0015)

  wb.set_value("Sheet1", cc(1, 6), Number(4.0))
  wb.set_value("Sheet1", cc(2, 6), Text("hi"))
  wb.set_value("Sheet1", cc(3, 6), Number(9.0))
  assert_eq(wb.set_formula("Sheet1", cc(4, 6), "=COUNT(F1:F3)"), Ok(()))
  assert_eq(wb.set_formula("Sheet1", cc(5, 6), "=COUNTA(F1:F3)"), Ok(()))
  assert_eq(wb.set_formula("Sheet1", cc(6, 6), "=MIN(F1:F3)"), Ok(()))
  assert_eq(wb.set_formula("Sheet1", cc(7, 6), "=MAX(F1:F3)"), Ok(()))
  assert_num(wb.get_value("Sheet1", cc(4, 6)), 2.0)
  assert_num(wb.get_value("Sheet1", cc(5, 6)), 3.0)
  assert_num(wb.get_value("Sheet1", cc(6, 6)), 4.0)
  assert_num(wb.get_value("Sheet1", cc(7, 6)), 9.0)

  // CalcEnv Date1900 vs Date1904 difference = 1462 days.
  assert_eq(wb.set_formula("Sheet1", cc(1, 7), "=DATE(2025, 1, 1)"), Ok(()))
  let d1900 = match wb.get_value("Sheet1", cc(1, 7)) {
    Number(n) => n
    other => fail("expected date number, got \{Repr(other)}")
  }
  wb.set_date_system(@formula.DateSystem::Date1904)
  assert_num(wb.get_value("Sheet1", cc(1, 7)), d1900 - 1462.0)

  // Deleted referenced cell turns formula into #REF!.
  wb.set_value("Sheet1", cc(10, 8), Number(77.0))
  assert_eq(wb.set_formula("Sheet1", cc(1, 8), "=H10+1"), Ok(()))
  assert_num(wb.get_value("Sheet1", cc(1, 8)), 78.0)
  wb.delete_rows("Sheet1", 10, 1)
  assert_eq(wb.get_value("Sheet1", cc(1, 8)), Error("#REF!"))
  assert_matches_cold(wb)
}
