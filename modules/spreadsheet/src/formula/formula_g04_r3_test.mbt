///|
/// P58.3 Round 3 XLSX Formula Engine tests:
/// 1. ChartSeriesBinding structural shifting on InsertRows, DeleteRows (partial
///    shrink + full wipe -> invalidated), MoveRows, InsertCols, DeleteCols, and
///    exact restore via `restore_chart_bindings` (P0-02)
/// 2. Per-sheet and cross-sheet formula indexing with zero unrelated-sheet scans
///    (`BigSheet` 1,000 formulas untouched while `SmallSheet` + `MidSheet` shift)
///    and exact structural undo restoration via `AxisTransformUndoDelta` (A-01)

///|
fn r3_cc(row : Int32, col : Int32) -> @store.CellCoord {
  @store.CellCoord::new(row~, col~) catch {
    _ => abort("bad test coord")
  }
}

///|
fn r3_assert_num(actual : @store.CellValue, expected : Double) -> Unit raise {
  match actual {
    Number(v) =>
      if v.reinterpret_as_uint64() != expected.reinterpret_as_uint64() {
        fail("expected Number(\{expected}), got Number(\{v})")
      }
    other => fail("expected Number(\{expected}), got \{Repr(other)}")
  }
}

///|
fn r3_assert_matches_cold(wb : @formula.CalcWorkbook) -> Unit raise {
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
        "cold mismatch at \{pair.0}!(\{pair.1.row},\{pair.1.col}): live=\{Repr(actual)} cold=\{Repr(expected)}",
      )
    }
  })
}

///|
test "R3.1 ChartSeriesBinding shifts on insert/delete/move rows and cols and restores exactly" {
  let wb = @formula.CalcWorkbook::new()
  ignore(wb.add_sheet("Data"))
  ignore(wb.add_sheet("Other"))
  wb.set_value("Data", r3_cc(1, 1), Number(10.0))
  wb.set_value("Data", r3_cc(2, 1), Number(20.0))
  wb.set_value("Data", r3_cc(4, 1), Number(40.0))
  wb.register_chart_series(@formula.ChartSeriesBinding::{
    chart_part: "xl/charts/chart1.xml",
    series_index: 0,
    sheet_name: "Data",
    range_r1: 1,
    range_c1: 1,
    range_r2: 2,
    range_c2: 1,
  })
  wb.register_chart_series(@formula.ChartSeriesBinding::{
    chart_part: "xl/charts/chart2.xml",
    series_index: 0,
    sheet_name: "Other",
    range_r1: 1,
    range_c1: 1,
    range_r2: 3,
    range_c2: 1,
  })

  // InsertRows at row 1 shifts Data!$A$1:$A$2 -> Data!$A$2:$A$3 and leaves Other untouched.
  let d_ins_r = wb.insert_rows_with_delta("Data", 1, 1)
  assert_eq(d_ins_r.affected_charts.length(), 1)
  assert_eq(d_ins_r.affected_charts[0].0.range_r1, 1)
  assert_eq(d_ins_r.affected_charts[0].0.range_r2, 2)
  assert_eq(d_ins_r.affected_charts[0].1, false)
  assert_eq(
    wb.chart_binding("xl/charts/chart1.xml", 0),
    Some(@formula.ChartSeriesBinding::{
      chart_part: "xl/charts/chart1.xml",
      series_index: 0,
      sheet_name: "Data",
      range_r1: 2,
      range_c1: 1,
      range_r2: 3,
      range_c2: 1,
    }),
  )
  assert_eq(
    wb.chart_binding("xl/charts/chart2.xml", 0),
    Some(@formula.ChartSeriesBinding::{
      chart_part: "xl/charts/chart2.xml",
      series_index: 0,
      sheet_name: "Other",
      range_r1: 1,
      range_c1: 1,
      range_r2: 3,
      range_c2: 1,
    }),
  )
  assert_eq(
    wb.evaluate_chart_series("xl/charts/chart1.xml", 0),
    ReadOnlyArray::from_array([Number(10.0), Number(20.0)]),
  )

  // MoveRows moves Data!$A$2:$A$3 -> Data!$A$4:$A$5.
  let d_move_r = wb.move_rows_with_delta("Data", 2, 2, 4)
  assert_eq(
    wb.chart_binding("xl/charts/chart1.xml", 0),
    Some(@formula.ChartSeriesBinding::{
      chart_part: "xl/charts/chart1.xml",
      series_index: 0,
      sheet_name: "Data",
      range_r1: 4,
      range_c1: 1,
      range_r2: 5,
      range_c2: 1,
    }),
  )
  assert_eq(
    wb.evaluate_chart_series("xl/charts/chart1.xml", 0),
    ReadOnlyArray::from_array([Number(10.0), Number(20.0)]),
  )
  // Restore exact pre-move binding and verify dirty mark in Manual mode.
  wb.set_calc_mode(@formula.CalcMode::Manual)
  wb.restore_chart_bindings(d_move_r.affected_charts)
  assert_eq(wb.dirty_chart_parts(), ["xl/charts/chart1.xml"])
  assert_eq(
    wb.chart_binding("xl/charts/chart1.xml", 0),
    Some(@formula.ChartSeriesBinding::{
      chart_part: "xl/charts/chart1.xml",
      series_index: 0,
      sheet_name: "Data",
      range_r1: 2,
      range_c1: 1,
      range_r2: 3,
      range_c2: 1,
    }),
  )
  wb.set_calc_mode(@formula.CalcMode::Automatic)

  // InsertCols shifts Data!$A$2:$A$3 -> Data!$C$2:$C$3.
  let d_ins_c = wb.insert_cols_with_delta("Data", 1, 2)
  assert_eq(
    wb.chart_binding("xl/charts/chart1.xml", 0),
    Some(@formula.ChartSeriesBinding::{
      chart_part: "xl/charts/chart1.xml",
      series_index: 0,
      sheet_name: "Data",
      range_r1: 2,
      range_c1: 3,
      range_r2: 3,
      range_c2: 3,
    }),
  )
  wb.restore_chart_bindings(d_ins_c.affected_charts)
  assert_eq(wb.chart_binding("xl/charts/chart1.xml", 0).unwrap().range_c1, 1)

  // Partial DeleteCols shrinks Data!$A$2:$B$3 -> Data!$A$2:$A$3 without invalidating.
  wb.register_chart_series(@formula.ChartSeriesBinding::{
    chart_part: "xl/charts/chart1.xml",
    series_index: 0,
    sheet_name: "Data",
    range_r1: 2,
    range_c1: 1,
    range_r2: 3,
    range_c2: 2,
  })
  let d_del_c = wb.delete_cols_with_delta("Data", 2, 1)
  assert_true(!wb.is_chart_series_invalidated("xl/charts/chart1.xml", 0))
  assert_eq(
    wb.chart_binding("xl/charts/chart1.xml", 0),
    Some(@formula.ChartSeriesBinding::{
      chart_part: "xl/charts/chart1.xml",
      series_index: 0,
      sheet_name: "Data",
      range_r1: 2,
      range_c1: 1,
      range_r2: 3,
      range_c2: 1,
    }),
  )
  wb.restore_chart_bindings(d_del_c.affected_charts)
  assert_eq(wb.chart_binding("xl/charts/chart1.xml", 0).unwrap().range_c2, 2)

  // Partial DeleteRows shrinks Data!$A$2:$B$3 -> Data!$A$2:$B$2 without invalidating.
  let d_partial_r = wb.delete_rows_with_delta("Data", 3, 1)
  assert_true(!wb.is_chart_series_invalidated("xl/charts/chart1.xml", 0))
  assert_eq(wb.chart_binding("xl/charts/chart1.xml", 0).unwrap().range_r1, 2)
  assert_eq(wb.chart_binding("xl/charts/chart1.xml", 0).unwrap().range_r2, 2)
  wb.restore_chart_bindings(d_partial_r.affected_charts)
  assert_eq(wb.chart_binding("xl/charts/chart1.xml", 0).unwrap().range_r2, 3)

  // Full DeleteRows wipes Data!$A$2:$B$3 -> invalidated == true, cache cleared.
  let d_wipe = wb.delete_rows_with_delta("Data", 2, 2)
  assert_true(wb.is_chart_series_invalidated("xl/charts/chart1.xml", 0))
  assert_eq(
    wb.evaluate_chart_series("xl/charts/chart1.xml", 0),
    ReadOnlyArray::from_array([]),
  )

  // Restoring from delta clears invalidation flag and restores exact original coordinates.
  wb.set_calc_mode(@formula.CalcMode::Manual)
  wb.restore_chart_bindings(d_wipe.affected_charts)
  assert_true(!wb.is_chart_series_invalidated("xl/charts/chart1.xml", 0))
  assert_eq(wb.dirty_chart_parts(), ["xl/charts/chart1.xml"])
  assert_eq(
    wb.chart_binding("xl/charts/chart1.xml", 0),
    Some(@formula.ChartSeriesBinding::{
      chart_part: "xl/charts/chart1.xml",
      series_index: 0,
      sheet_name: "Data",
      range_r1: 2,
      range_c1: 1,
      range_r2: 3,
      range_c2: 2,
    }),
  )

  // Restore original chart1 binding after undoing insert_rows.
  wb.restore_chart_bindings(d_ins_r.affected_charts)
  assert_eq(
    wb.chart_binding("xl/charts/chart1.xml", 0),
    Some(@formula.ChartSeriesBinding::{
      chart_part: "xl/charts/chart1.xml",
      series_index: 0,
      sheet_name: "Data",
      range_r1: 1,
      range_c1: 1,
      range_r2: 2,
      range_c2: 1,
    }),
  )
}

///|
test "R3.2 structural edit visits only target sheet and cross-sheet dependents (zero BigSheet scan)" {
  let wb = @formula.CalcWorkbook::new()
  ignore(wb.add_sheet("BigSheet"))
  ignore(wb.add_sheet("SmallSheet"))
  ignore(wb.add_sheet("MidSheet"))
  wb.set_calc_mode(@formula.CalcMode::Manual)

  // Populate 1,000 independent formulas on BigSheet.
  for r in 1..<=1000 {
    wb.set_value("BigSheet", r3_cc(r, 1), Number(r.to_double()))
    assert_eq(wb.set_formula("BigSheet", r3_cc(r, 2), "=A\{r}*2"), Ok(()))
  }

  // Populate 5 formulas on SmallSheet.
  for r in 1..<=5 {
    wb.set_value("SmallSheet", r3_cc(r, 1), Number((r * 10).to_double()))
  }
  assert_eq(wb.set_formula("SmallSheet", r3_cc(1, 2), "=A1+1"), Ok(()))
  assert_eq(wb.set_formula("SmallSheet", r3_cc(2, 2), "=A2+2"), Ok(()))
  assert_eq(wb.set_formula("SmallSheet", r3_cc(3, 2), "=A2+3"), Ok(()))
  assert_eq(wb.set_formula("SmallSheet", r3_cc(4, 2), "=A3+4"), Ok(()))
  assert_eq(wb.set_formula("SmallSheet", r3_cc(5, 2), "=A5+5"), Ok(()))

  // Populate 1 cross-sheet formula on MidSheet referencing SmallSheet!A2 (mixed case).
  assert_eq(
    wb.set_formula("MidSheet", r3_cc(1, 1), "=smallsheet!A2*10"),
    Ok(()),
  )
  wb.set_calc_mode(@formula.CalcMode::Automatic)
  r3_assert_num(wb.get_value("MidSheet", r3_cc(1, 1)), 200.0)
  r3_assert_num(wb.get_value("SmallSheet", r3_cc(3, 2)), 23.0)
  r3_assert_num(wb.get_value("SmallSheet", r3_cc(4, 2)), 34.0)
  r3_assert_num(wb.get_value("BigSheet", r3_cc(500, 2)), 1000.0)

  // Deleting row 2 on SmallSheet must visit <= 6 formulas (NEVER BigSheet's 1,000!).
  let delta = wb.delete_rows_with_delta("SmallSheet", 2, 1)
  assert_true(delta.visited_formula_count <= 6)
  assert_eq(delta.visited_formula_count, 6)
  assert_eq(wb.last_structural_visited_formulas(), 6)
  assert_eq(wb.sheet_formula_coords("BigSheet").length(), 1000)
  assert_eq(wb.sheet_formula_coords("SmallSheet").length(), 4)
  assert_eq(wb.get_value("MidSheet", r3_cc(1, 1)), Error("#REF!"))
  assert_eq(wb.get_value("SmallSheet", r3_cc(2, 2)), Error("#REF!"))
  // Old B4=A3+4 shifted to B3=A2+4 (A2 is now 30 -> 34), old B5=A5+5 shifted to B4=A4+5 (A4 is now 50 -> 55).
  r3_assert_num(wb.get_value("SmallSheet", r3_cc(3, 2)), 34.0)
  r3_assert_num(wb.get_value("SmallSheet", r3_cc(4, 2)), 55.0)
  // BigSheet remains completely live and responsive via untouched HybridDepIndex!
  wb.set_value("BigSheet", r3_cc(500, 1), Number(777.0))
  r3_assert_num(wb.get_value("BigSheet", r3_cc(500, 2)), 1554.0)
  assert_eq(wb.last_stats().evaluated_cells, 1)
  r3_assert_matches_cold(wb)

  // Affected formulas capture only deleted/rewritten formulas (B1 is untouched in refs).
  // Expected: SmallSheet!B2 (deleted), SmallSheet!B3 (A2->#REF!), SmallSheet!B4 (A3->A2),
  // SmallSheet!B5 (A5->A4), MidSheet!A1 (smallsheet!A2->#REF!).
  assert_eq(delta.affected_formulas.length(), 5)

  // Undo: insert row 2 back, restore A2 value, and replay affected_formulas.
  wb.insert_rows("SmallSheet", 2, 1)
  wb.set_value("SmallSheet", r3_cc(2, 1), Number(20.0))
  for entry in delta.affected_formulas {
    assert_eq(wb.set_formula(entry.0, entry.1, entry.2), Ok(()))
  }
  r3_assert_num(wb.get_value("SmallSheet", r3_cc(1, 2)), 11.0)
  r3_assert_num(wb.get_value("SmallSheet", r3_cc(2, 2)), 22.0)
  r3_assert_num(wb.get_value("SmallSheet", r3_cc(3, 2)), 23.0)
  r3_assert_num(wb.get_value("SmallSheet", r3_cc(4, 2)), 34.0)
  r3_assert_num(wb.get_value("SmallSheet", r3_cc(5, 2)), 55.0)
  r3_assert_num(wb.get_value("MidSheet", r3_cc(1, 1)), 200.0)
  r3_assert_matches_cold(wb)

  // Snapshot / restore preserves cross-sheet index too.
  let snap = wb.snapshot()
  ignore(wb.delete_rows_with_delta("SmallSheet", 2, 1))
  assert_eq(wb.get_value("MidSheet", r3_cc(1, 1)), Error("#REF!"))
  wb.restore(snap)
  r3_assert_num(wb.get_value("MidSheet", r3_cc(1, 1)), 200.0)
  let delta2 = wb.delete_rows_with_delta("SmallSheet", 2, 1)
  assert_eq(delta2.visited_formula_count, 6)
  assert_eq(wb.get_value("MidSheet", r3_cc(1, 1)), Error("#REF!"))
}

///|
test "R3.3 cross-sheet index tracks formula overwrites, removals, and shared formulas" {
  let wb = @formula.CalcWorkbook::new()
  ignore(wb.add_sheet("Src"))
  ignore(wb.add_sheet("Dst"))
  ignore(wb.add_sheet("Shared"))
  wb.set_value("Src", r3_cc(1, 1), Number(5.0))
  wb.set_value("Src", r3_cc(2, 1), Number(10.0))
  assert_eq(wb.set_formula("Dst", r3_cc(1, 1), "=Src!A2+1"), Ok(()))
  assert_eq(wb.set_shared_formula("Shared", 1, 1, 3, 1, "=Src!A2*2"), Ok(()))
  r3_assert_num(wb.get_value("Dst", r3_cc(1, 1)), 11.0)
  r3_assert_num(wb.get_value("Shared", r3_cc(1, 1)), 20.0)

  // Overwriting Dst!A1 with a local formula unregisters its cross-sheet dep on Src.
  assert_eq(wb.set_formula("Dst", r3_cc(1, 1), "=42"), Ok(()))
  // Clearing Shared!A3 unregisters only that cell; Shared!A1..A2 remain dependents.
  wb.clear_cell("Shared", r3_cc(3, 1))
  let delta = wb.delete_rows_with_delta("Src", 2, 1)
  // Visited ONLY Shared!A1 and Shared!A2 (Dst!A1 and cleared Shared!A3 excluded).
  assert_eq(delta.visited_formula_count, 2)
  assert_eq(wb.get_value("Shared", r3_cc(1, 1)), Error("#REF!"))
  r3_assert_num(wb.get_value("Dst", r3_cc(1, 1)), 42.0)
  r3_assert_matches_cold(wb)
}
