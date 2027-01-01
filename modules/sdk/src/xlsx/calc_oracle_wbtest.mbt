///|
/// G07 independent cold-recalculation and serialized-archive completeness oracles.

///|
/// Mismatch reported by the G07 independent cold recalculation oracle.
#derive(Debug, Eq)
priv struct CalcOracleMismatch {
  sheet_name : String
  coord : @store.CellCoord
  actual : @store.CellValue
  expected : @store.CellValue
}

///|
fn cell_values_match(a : @store.CellValue, b : @store.CellValue) -> Bool {
  match (a, b) {
    (Empty, Empty) => true
    (Number(x), Number(y)) =>
      if x.is_nan() && y.is_nan() {
        true
      } else if x == 0.0 && y == 0.0 {
        true
      } else {
        x.reinterpret_as_uint64() == y.reinterpret_as_uint64()
      }
    (Text(x), Text(y)) => x == y
    (Bool(x), Bool(y)) => x == y
    (Error(x), Error(y)) => x == y
    _ => false
  }
}

///|
/// G07 independent oracle: compare every live formula and spill cell against
/// a clean cold recalculation (`CalcWorkbook::recalculate_cold()`).
fn XlsxSession::verify_calc_oracle(
  self : XlsxSession,
) -> Array[CalcOracleMismatch] raise @base.CoreError {
  let engine = self.require_calc_engine()
  let expected_map = engine.workbook().recalculate_cold()
  let mismatches : Array[CalcOracleMismatch] = []
  expected_map.each((key, expected) => {
    let actual = engine.workbook().get_value(key.0, key.1)
    if !cell_values_match(actual, expected) {
      mismatches.push(CalcOracleMismatch::{
        sheet_name: key.0,
        coord: key.1,
        actual,
        expected,
      })
    }
  })
  mismatches.sort_by((a, b) => {
    let c = a.sheet_name.compare(b.sheet_name)
    if c != 0 {
      c
    } else {
      Compare::compare(a.coord, b.coord)
    }
  })
  mismatches
}

///|
fn format_sorted_merge_refs(
  merges : ReadOnlyArray[@store.MergeRange],
) -> String {
  let refs : Array[String] = []
  for mr in merges {
    if mr.start != mr.end {
      refs.push(mr.to_ref())
    }
  }
  refs.sort()
  let out = StringBuilder()
  for i in 0..<refs.length() {
    if i > 0 {
      out.write_char(',')
    }
    out.write_string(refs[i])
  }
  out.to_string()
}

///|
fn doubles_match_bits(a : Array[Double], b : Array[Double]) -> Bool {
  if a.length() != b.length() {
    return false
  }
  for i in 0..<a.length() {
    let x = a[i]
    let y = b[i]
    if x == 0.0 && y == 0.0 {
      continue
    }
    if x.reinterpret_as_uint64() != y.reinterpret_as_uint64() {
      return false
    }
  }
  true
}

///|
fn format_double_list(vals : Array[Double]?) -> String {
  match vals {
    None => "<none>"
    Some(arr) => {
      let out = StringBuilder()
      out.write_char('[')
      for i in 0..<arr.length() {
        if i > 0 {
          out.write_char(',')
        }
        out.write_string(arr[i].to_string())
      }
      out.write_char(']')
      out.to_string()
    }
  }
}

///|
fn format_opt_i32(v : Int32?) -> String {
  match v {
    Some(n) => n.to_string()
    None => "-"
  }
}

///|
fn format_opt_i64(v : Int64?) -> String {
  match v {
    Some(n) => n.to_string()
    None => "-"
  }
}

///|
fn format_drawing_anchor_list(
  anchors : Array[@spxlsx.DrawingAnchorSnapshot],
) -> String {
  let out = StringBuilder()
  out.write_char('[')
  for i in 0..<anchors.length() {
    if i > 0 {
      out.write_char(',')
    }
    let a = anchors[i]
    out.write_string(
      "\{a.drawing_part}#\{a.anchor_index}:\{a.kind}(\{a.edit_as})@\{format_opt_i32(a.from_row)},\{format_opt_i32(a.from_col)}[\{format_opt_i64(a.from_row_offset)},\{format_opt_i64(a.from_col_offset)}]->\{format_opt_i32(a.to_row)},\{format_opt_i32(a.to_col)}[\{format_opt_i64(a.to_row_offset)},\{format_opt_i64(a.to_col_offset)}]",
    )
  }
  out.write_char(']')
  out.to_string()
}

///|
/// G07 complete oracle over serialized `.xlsx` bytes verifying all 8 invariants:
/// 1. Manifest completeness: every `<f>` cell in `saved_bytes` exists in `calc_wb`.
/// 2. Computable accuracy: every computable formula and active spill cell matches `recalculate_cold()`.
/// 3. External-recalc / Manual-dirty safety: invalidated unsupported or Manual-dirty
///    formulas omit `<v>` completely AND `xl/workbook.xml` sets `fullCalcOnLoad="1"`.
/// 4. No stale cache: invalidated unsupported formulas carry no stale cached value.
/// 5. Merge ranges: reopened `<mergeCells>` match live `session_sheet.merge_ranges()`.
/// 6. Chart `<c:numRef><c:f>` & `<c:numCache>`: match `calc_wb.chart_binding(...)`,
///    invalidation state, and (in Automatic mode) `evaluate_chart_series(...)`.
fn XlsxSession::verify_saved_bytes_oracle(
  self : XlsxSession,
  saved_bytes : Bytes,
) -> Array[CalcOracleMismatch] raise @base.CoreError {
  let engine = self.require_calc_engine()
  let calc_wb = engine.workbook()
  let is_manual = calc_wb.calc_env().mode == @formula.CalcMode::Manual
  let expected_map = calc_wb.recalculate_cold()
  let reopened = @spxlsx.XlsxContainer::open_bytes(saved_bytes)
  let saved_full_calc = reopened.workbook_full_calc_on_load()
  let re_state = reopened.initial_state()
  let loaded_sheets : Map[String, @store.SheetState] = Map([])
  let formula_has_v : Map[(String, @store.CellCoord), Bool] = Map([])
  let mismatches : Array[CalcOracleMismatch] = []
  let skip_value_compare : Map[(String, @store.CellCoord), Bool] = Map([])
  let session_state = self.session.state()
  for i in 0..<re_state.sheet_count() {
    let sh = re_state.sheet_at(i)
    let (loaded, _) = reopened.load_sheet(sh)
    loaded_sheets[loaded.name] = loaded
    // Invariant 5: reopened merge ranges match live session sheet merge ranges.
    if session_state.find_sheet(loaded.name) is Some((_, live_sheet)) {
      let actual_merges = format_sorted_merge_refs(loaded.merge_ranges())
      let expected_merges = format_sorted_merge_refs(live_sheet.merge_ranges())
      if actual_merges != expected_merges {
        mismatches.push(CalcOracleMismatch::{
          sheet_name: loaded.name,
          coord: @store.CellCoord::new(row=1, col=1),
          actual: @store.CellValue::Text("merges:\{actual_merges}"),
          expected: @store.CellValue::Text("merges:\{expected_merges}"),
        })
      }
    }
    // Invariant 1: every <f> cell in saved XML must exist in calc_wb's known graph.
    for entry in reopened.sheet_formula_manifest(loaded) {
      let (coord, _expr, has_v) = entry
      formula_has_v[(loaded.name, coord)] = has_v
      if calc_wb.get_formula_text(loaded.name, coord) is None {
        mismatches.push(CalcOracleMismatch::{
          sheet_name: loaded.name,
          coord,
          actual: loaded.cell_value(coord),
          expected: @store.CellValue::Text("missing_from_calc_graph"),
        })
      }
    }
    // Invariant 3 & 4: External-recalc / Manual-dirty cells must omit <v> and set fullCalcOnLoad="1".
    let must_omit : Map[@store.CellCoord, Bool] = Map([])
    for ec in calc_wb.needs_external_recalc_coords(loaded.name) {
      must_omit[ec] = true
    }
    if is_manual {
      for dc in calc_wb.dirty_formula_coords(loaded.name) {
        must_omit[dc] = true
        if calc_wb.spill_range_of(loaded.name, dc) is Some((r1, c1, r2, c2)) {
          for r in r1..<=r2 {
            for c in c1..<=c2 {
              if r != dc.row || c != dc.col {
                let sc = @store.CellCoord::new(row=r, col=c)
                skip_value_compare[(loaded.name, sc)] = true
                let s_val = loaded.cell_value(sc)
                if !(s_val is Empty) {
                  mismatches.push(CalcOracleMismatch::{
                    sheet_name: loaded.name,
                    coord: sc,
                    actual: s_val,
                    expected: @store.CellValue::Empty,
                  })
                }
              }
            }
          }
        }
      }
    }
    must_omit.each((coord, _) => {
      skip_value_compare[(loaded.name, coord)] = true
      let has_v = formula_has_v.get((loaded.name, coord)).unwrap_or(false)
      let saved_val = loaded.cell_value(coord)
      if has_v || !(saved_val is Empty) {
        mismatches.push(CalcOracleMismatch::{
          sheet_name: loaded.name,
          coord,
          actual: if !(saved_val is Empty) {
            saved_val
          } else {
            @store.CellValue::Text("unexpected_v_element")
          },
          expected: @store.CellValue::Empty,
        })
      }
      if !saved_full_calc {
        mismatches.push(CalcOracleMismatch::{
          sheet_name: loaded.name,
          coord,
          actual: @store.CellValue::Text("fullCalcOnLoad=0"),
          expected: @store.CellValue::Text("fullCalcOnLoad=1"),
        })
      }
    })
  }
  // Invariant 2: Computable formulas, active spills, and untouched external caches match cold oracle.
  expected_map.each((key, expected) => {
    if skip_value_compare.contains(key) {
      return
    }
    if is_manual &&
      !calc_wb.dirty_formula_coords(key.0).is_empty() &&
      calc_wb.get_formula_text(key.0, key.1) is None &&
      calc_wb.spill_owner_of(key.0, key.1) is None &&
      calc_wb.get_value(key.0, key.1) is Empty {
      return
    }
    let actual = match loaded_sheets.get(key.0) {
      Some(sheet) => sheet.cell_value(key.1)
      None => @store.CellValue::Empty
    }
    if !cell_values_match(actual, expected) {
      mismatches.push(CalcOracleMismatch::{
        sheet_name: key.0,
        coord: key.1,
        actual,
        expected,
      })
    }
  })
  // Invariant 6: Chart <c:numRef><c:f> and <c:numCache> consistency.
  let dirty_charts : Map[String, Bool] = Map([])
  for cp in calc_wb.dirty_chart_parts() {
    dirty_charts[cp] = true
  }
  for entry in reopened.inspect_chart_num_refs() {
    let (chart_part, series_index, sheet_name, r1, c1, r2, c2, cached_opt) = entry
    let invalidated = calc_wb.is_chart_series_invalidated(
      chart_part, series_index,
    )
    if invalidated {
      if r1 != 0 || c1 != 0 || r2 != 0 || c2 != 0 || cached_opt is Some(_) {
        mismatches.push(CalcOracleMismatch::{
          sheet_name: chart_part,
          coord: @store.CellCoord::new(row=1, col=series_index + 1),
          actual: @store.CellValue::Text(
            "\{sheet_name}!R\{r1}C\{c1}:R\{r2}C\{c2}:\{format_double_list(cached_opt)}",
          ),
          expected: @store.CellValue::Text("#REF!:<none>"),
        })
      }
      continue
    }
    if calc_wb.chart_binding(chart_part, series_index) is Some(b) {
      let ref_coord = @store.CellCoord::new(row=b.range_r1, col=b.range_c1)
      if !@store.eq_sheet_name(sheet_name, b.sheet_name) ||
        r1 != b.range_r1 ||
        c1 != b.range_c1 ||
        r2 != b.range_r2 ||
        c2 != b.range_c2 {
        mismatches.push(CalcOracleMismatch::{
          sheet_name: chart_part,
          coord: ref_coord,
          actual: @store.CellValue::Text(
            "\{sheet_name}!R\{r1}C\{c1}:R\{r2}C\{c2}",
          ),
          expected: @store.CellValue::Text(
            "\{b.sheet_name}!R\{b.range_r1}C\{b.range_c1}:R\{b.range_r2}C\{b.range_c2}",
          ),
        })
        continue
      }
      let mut overlaps_ext = false
      for ec in calc_wb.needs_external_recalc_coords(b.sheet_name) {
        if ec.row >= b.range_r1 &&
          ec.row <= b.range_r2 &&
          ec.col >= b.range_c1 &&
          ec.col <= b.range_c2 {
          overlaps_ext = true
          break
        }
      }
      if overlaps_ext {
        if cached_opt is Some(_) {
          mismatches.push(CalcOracleMismatch::{
            sheet_name: chart_part,
            coord: ref_coord,
            actual: @store.CellValue::Text(format_double_list(cached_opt)),
            expected: @store.CellValue::Text("<none>"),
          })
        }
        continue
      }
      if !is_manual && !dirty_charts.contains(chart_part) {
        let expected_nums : Array[Double] = []
        for cv in calc_wb.evaluate_chart_series(chart_part, series_index) {
          match cv {
            Number(n) if !n.is_nan() && !n.is_inf() => expected_nums.push(n)
            _ => ()
          }
        }
        let ok = match cached_opt {
          Some(actual_nums) => doubles_match_bits(actual_nums, expected_nums)
          None => false
        }
        if !ok {
          mismatches.push(CalcOracleMismatch::{
            sheet_name: chart_part,
            coord: ref_coord,
            actual: @store.CellValue::Text(format_double_list(cached_opt)),
            expected: @store.CellValue::Text(
              format_double_list(Some(expected_nums)),
            ),
          })
        }
      }
    }
  }
  // Invariant 7: Bounds Integrity across calc_wb and session structural grids.
  // Invariant 8: DrawingML chart anchor parity.
  for i in 0..<session_state.sheet_count() {
    let live_sheet = session_state.sheet_at(i)
    let calc_oob = match calc_wb.sheet_grid(live_sheet.name) {
      Some(g) =>
        @store.LiveSpanCursor::has_any_beyond_bounds(
          g,
          @store.MAX_ROW,
          @store.MAX_COL,
        )
      None => false
    }
    let session_oob = match live_sheet.structural_grid_opt() {
      Some(g) =>
        @store.LiveSpanCursor::has_any_beyond_bounds(
          g,
          @store.MAX_ROW,
          @store.MAX_COL,
        )
      None => false
    }
    if calc_oob || session_oob {
      mismatches.push(CalcOracleMismatch::{
        sheet_name: live_sheet.name,
        coord: @store.CellCoord::new(row=1, col=1),
        actual: @store.CellValue::Text("beyond_bounds"),
        expected: @store.CellValue::Text("within_bounds"),
      })
    }
    let actual_anchors = reopened.inspect_sheet_drawing_anchors(
      live_sheet.part_path,
    )
    let expected_anchors = self.container.expected_sheet_drawing_anchors(
      live_sheet,
    )
    for a in actual_anchors {
      if a.kind == "twoCellAnchor" {
        match
          (
            a.from_row,
            a.from_col,
            a.from_row_offset,
            a.from_col_offset,
            a.to_row,
            a.to_col,
            a.to_row_offset,
            a.to_col_offset,
          ) {
          (
            Some(fr),
            Some(fc),
            Some(fro),
            Some(fco),
            Some(tr),
            Some(tc),
            Some(tro),
            Some(tco),
          ) =>
            if tr < fr ||
              (tr == fr && tro < fro) ||
              tc < fc ||
              (tc == fc && tco < fco) {
              mismatches.push(CalcOracleMismatch::{
                sheet_name: live_sheet.name,
                coord: @store.CellCoord::new(row=1, col=1),
                actual: @store.CellValue::Text(
                  "anchor_inverted:\{a.drawing_part}#\{a.anchor_index}",
                ),
                expected: @store.CellValue::Text("ordered_anchor_endpoints"),
              })
            }
          _ =>
            mismatches.push(CalcOracleMismatch::{
              sheet_name: live_sheet.name,
              coord: @store.CellCoord::new(row=1, col=1),
              actual: @store.CellValue::Text(
                "anchor_missing_offsets:\{a.drawing_part}#\{a.anchor_index}",
              ),
              expected: @store.CellValue::Text("complete_anchor_offsets"),
            })
        }
      }
    }
    if actual_anchors != expected_anchors {
      mismatches.push(CalcOracleMismatch::{
        sheet_name: live_sheet.name,
        coord: @store.CellCoord::new(row=1, col=1),
        actual: @store.CellValue::Text(
          "anchors:\{format_drawing_anchor_list(actual_anchors)}",
        ),
        expected: @store.CellValue::Text(
          "anchors:\{format_drawing_anchor_list(expected_anchors)}",
        ),
      })
    }
  }
  mismatches.sort_by((a, b) => {
    let c = a.sheet_name.compare(b.sheet_name)
    if c != 0 {
      c
    } else {
      Compare::compare(a.coord, b.coord)
    }
  })
  mismatches
}

///|
fn make_zip(entries : Array[(String, Bytes)]) -> Bytes raise @base.CoreError {
  @archive.create_zip(entries)
}

///|
fn read_zip_entry(zip : Bytes, name : String) -> Bytes raise @base.CoreError {
  let src = @archive.ByteSource::from_bytes(zip)
  let arch = @archive.ZipArchive::open(src)
  arch.read_entry(name)
}
