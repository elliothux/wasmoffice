///|
/// Checked dynamic-array spill rectangle helpers for calculation hydration and save.

///|
fn check_spill_rect_budget(
  calc_wb : @formula.CalcWorkbook,
  r1 : Int32,
  c1 : Int32,
  r2 : Int32,
  c2 : Int32,
  cancel? : @base.CancellationToken,
) -> Unit raise @base.CoreError {
  let (_, _, area) = @formula.checked_rect_area(r1, c1, r2, c2)
  ignore(calc_wb.dynamic_array_budget().check_area(area, cancel?))
}

///|
fn collect_initial_spills(
  pending_formulas : Array[
    (@store.CellCoord, @store.CellRecord, @store.FormulaCell),
  ],
  array_budget : @formula.DynamicArrayBudget,
  cumulative_array_cells : Int64,
  cancel? : @base.CancellationToken,
) -> (Array[(@store.CellCoord, Int32, Int32, Int32, Int32)], Int64) raise @base.CoreError {
  let initial_spills : Array[(@store.CellCoord, Int32, Int32, Int32, Int32)] = []
  let mut total = cumulative_array_cells
  for item in pending_formulas {
    let (coord, _, fc) = item
    if fc.formula_type == Some("array") && fc.array_ref is Some(ref_str) {
      if parse_a1_rect(ref_str) is Some((r1, c1, r2, c2)) &&
        (r2 > r1 || c2 > c1) &&
        @formula.classify_formula(fc.expr) is Computable {
        let (_, _, area) = @formula.checked_rect_area(r1, c1, r2, c2)
        total = array_budget.check_area(area, existing_total=total, cancel?)
        initial_spills.push((coord, r1, c1, r2, c2))
      }
    }
  }
  (initial_spills, total)
}

///|
fn build_initial_spill_coord_set(
  initial_spills : Array[(@store.CellCoord, Int32, Int32, Int32, Int32)],
  cancel? : @base.CancellationToken,
) -> Map[@store.CellCoord, Bool] raise @base.CoreError {
  let coords : Map[@store.CellCoord, Bool] = Map([])
  if initial_spills.is_empty() {
    return coords
  }
  let mut visited = 0L
  for sp in initial_spills {
    let (anchor, r1, c1, r2, c2) = sp
    let lo_r = r1.min(r2)
    let hi_r = r1.max(r2)
    let lo_c = c1.min(c2)
    let hi_c = c1.max(c2)
    for r in lo_r..<=hi_r {
      for c in lo_c..<=hi_c {
        if r == anchor.row && c == anchor.col {
          continue
        }
        match cancel {
          Some(tok) if (visited & 1023L) == 0L => tok.check()
          _ => ()
        }
        visited += 1L
        coords[@store.CellCoord::new(row=r, col=c)] = true
      }
    }
  }
  coords
}

///|
fn expand_spill_coords(
  calc_wb : @formula.CalcWorkbook,
  sname : String,
  coord : @store.CellCoord,
  out : Map[@store.CellCoord, Bool],
  cancel? : @base.CancellationToken,
) -> Unit raise @base.CoreError {
  if calc_wb.spill_range_of(sname, coord) is Some((r1, c1, r2, c2)) {
    check_spill_rect_budget(calc_wb, r1, c1, r2, c2, cancel?)
    for r in r1..<=r2 {
      for c in c1..<=c2 {
        out[@store.CellCoord::new(row=r, col=c)] = true
      }
    }
  }
}

///|
fn active_spill_ref_str(
  calc_wb : @formula.CalcWorkbook,
  sname : String,
  coord : @store.CellCoord,
) -> String? raise @base.CoreError {
  match calc_wb.spill_range_of(sname, coord) {
    Some((r1, c1, r2, c2)) =>
      if r2 > r1 || c2 > c1 {
        Some(format_a1_rect(r1, c1, r2, c2))
      } else {
        None
      }
    None => None
  }
}

///|
fn collect_manual_cleared_spills(
  calc_wb : @formula.CalcWorkbook,
  sname : String,
  dirty_f_set : Map[@store.CellCoord, Bool],
  cancel? : @base.CancellationToken,
) -> Map[@store.CellCoord, Bool] raise @base.CoreError {
  let manual_cleared_spill : Map[@store.CellCoord, Bool] = Map([])
  let mut manual_err : @base.CoreError? = None
  dirty_f_set.each((anchor, _) => {
    if manual_err is Some(_) {
      return
    }
    if calc_wb.spill_range_of(sname, anchor) is Some((r1, c1, r2, c2)) {
      check_spill_rect_budget(calc_wb, r1, c1, r2, c2, cancel?) catch {
        err => {
          manual_err = Some(err)
          return
        }
      }
      for r in r1..<=r2 {
        for c in c1..<=c2 {
          if r != anchor.row || c != anchor.col {
            if (Some(@store.CellCoord::new(row=r, col=c)) catch { _ => None })
              is Some(ck) &&
              calc_wb.is_spill_derived_cell(sname, ck) {
              manual_cleared_spill[ck] = true
            }
          }
        }
      }
    }
  })
  if manual_err is Some(err) {
    raise err
  }
  manual_cleared_spill
}
