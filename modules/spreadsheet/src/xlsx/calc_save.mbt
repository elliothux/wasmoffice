///|
/// Calculation-mode workbook hydration and surgical save entry points for formula `<v>`,
/// dynamic-array `<f t="array" ref="...">`, structural shifts, chart `<c:numCache>`,
/// and `xl/workbook.xml` `<calcPr fullCalcOnLoad="..."/>`.

///|
/// Per-cell formula cache directive passed to surgical worksheet serialization.
pub(all) enum FormulaSaveState {
  /// Formula value is converged; serialize updated cached `<v>` (setting `t` and `array_ref` as needed).
  Cached(
    value~ : @store.CellValue,
    formula_expr~ : String?,
    array_ref~ : String?,
  )
  /// Formula is dirty in `Manual` mode or requires external recalc; preserve `<f>` and omit `<v>`.
  OmitCache(formula_expr~ : String?, array_ref~ : String?)
}

///|
/// Metadata for one discovered chart `<c:numRef>` binding.
#derive(Debug, Eq)
pub struct ChartSeriesRef {
  chart_part : String
  series_index : Int32
  sheet_name : String
  range_r1 : Int32
  range_c1 : Int32
  range_r2 : Int32
  range_c2 : Int32
  formula_text : String
  num_ref_node_id : Int32
  initial_values : ReadOnlyArray[@store.CellValue]
}

///|
/// Hydrated calculation context pairing a `@formula.CalcWorkbook` with its
/// workbook XML metadata, initial formula expressions, full file formula manifest,
/// unresolved formulas, and chart series bindings.
pub struct HydratedCalcWorkbook {
  workbook : @formula.CalcWorkbook
  xml_calc_mode : @formula.CalcMode
  xml_date_system : @formula.DateSystem
  xml_full_calc_on_load : Bool
  initial_formulas : Map[(String, @store.CellCoord), String]
  all_file_formulas : Map[(String, @store.CellCoord), String]
  unparsed_formulas : Map[(String, @store.CellCoord), Bool]
  repaired_on_open_coords : ReadOnlyArray[(String, @store.CellCoord)]
  chart_refs : ReadOnlyArray[ChartSeriesRef]
  chart_str_refs : ReadOnlyArray[ChartSeriesRef]
}

///|
/// Return whether `xl/workbook.xml` carries `<calcPr fullCalcOnLoad="1"/>`.
pub fn XlsxContainer::workbook_full_calc_on_load(
  self : XlsxContainer,
) -> Bool raise @base.CoreError {
  let supported = supported_ooxml_uris()
  let wb_doc = self.opc.read_xml(self.workbook_path)
  let (_, _, full_calc) = parse_workbook_calc_meta(wb_doc, supported)
  full_calc
}

///|
/// Return every `<f>` cell parsed from `sheet_state`'s XML part as `(coord, expr, has_v_element)`.
pub fn XlsxContainer::sheet_formula_manifest(
  self : XlsxContainer,
  sheet_state : @store.SheetState,
) -> Array[(@store.CellCoord, String, Bool)] raise @base.CoreError {
  let (loaded_sheet, _) = self.load_sheet(sheet_state)
  let cells_with_v = match self.parsed_sheets.get(loaded_sheet.part_path) {
    Some(p) => p.cells_with_v
    None => Map([])
  }
  let out : Array[(@store.CellCoord, String, Bool)] = []
  for pair in loaded_sheet.formulas() {
    let (coord, fc) = pair
    out.push((coord, fc.expr, cells_with_v.contains(coord)))
  }
  out.sort_by((a, b) => Compare::compare(a.0, b.0))
  out
}

///|
/// Hydrate all worksheets, formulas, dynamic-array spill footprints,
/// workbook `<calcPr>`/`<workbookPr>`, and chart `<c:numRef>` bindings.
pub fn XlsxContainer::build_calc_workbook(
  self : XlsxContainer,
  state : @store.WorkbookState,
  calc_mode? : @formula.CalcMode,
  from_baseline~ : Bool = false,
  dynamic_array_budget? : @formula.DynamicArrayBudget,
  cancel? : @base.CancellationToken,
) -> HydratedCalcWorkbook raise @base.CoreError {
  match cancel {
    Some(tok) => tok.check()
    None => ()
  }
  let supported = supported_ooxml_uris()
  let wb_doc = self.opc.read_xml(self.workbook_path)
  let (xml_calc_mode, xml_date_system, xml_full_calc_on_load) = parse_workbook_calc_meta(
    wb_doc, supported,
  )
  let array_budget = match dynamic_array_budget {
    Some(b) => b
    None => @formula.DynamicArrayBudget::default()
  }
  let calc_wb = @formula.CalcWorkbook::new(dynamic_array_budget=array_budget)
  calc_wb.set_date_system(xml_date_system)
  // Hydrate in Manual mode so dep edges are built once in a single pass.
  calc_wb.set_calc_mode(@formula.CalcMode::Manual)
  for dn in parse_workbook_defined_names(wb_doc, supported) {
    calc_wb.register_defined_name(dn)
  }
  let initial_formulas : Map[(String, @store.CellCoord), String] = Map([])
  let all_file_formulas : Map[(String, @store.CellCoord), String] = Map([])
  let unparsed_formulas : Map[(String, @store.CellCoord), Bool] = Map([])
  let initial_cached_values : Map[(String, @store.CellCoord), @store.CellValue] = Map([],
  )
  let mut cumulative_array_cells = 0L
  for sheet_idx in 0..<state.sheet_count() {
    match cancel {
      Some(tok) => tok.check()
      None => ()
    }
    let header = state.sheet_at(sheet_idx)
    let (loaded_sheet, _) = self.load_sheet(header)
    let effective_sheet = if !from_baseline && header.is_loaded() {
      header
    } else {
      loaded_sheet
    }
    let pending_formulas : Array[
      (@store.CellCoord, @store.CellRecord, @store.FormulaCell),
    ] = []
    let eff_cells = effective_sheet.effective_cells()
    eff_cells.each((coord, rec) => {
      if rec.formula is Some(fc) {
        pending_formulas.push((coord, rec, fc))
      }
    })
    let (initial_spills, next_total) = collect_initial_spills(
      pending_formulas,
      array_budget,
      cumulative_array_cells,
      cancel?,
    )
    cumulative_array_cells = next_total
    let initial_spill_coords = build_initial_spill_coord_set(
      initial_spills,
      cancel?,
    )
    let mut grid = @store.SheetGrid::empty()
    eff_cells.each((coord, rec) => {
      if rec.formula is None &&
        !initial_spill_coords.contains(coord) &&
        !(rec.value is Empty) {
        let (next_grid, _) = grid.set_cell(coord.row, coord.col, rec)
        grid = next_grid
      }
    })
    ignore(calc_wb.add_sheet(effective_sheet.name, grid~))
    for td in self.discover_tables_for_sheet(effective_sheet, supported) {
      calc_wb.register_table(td)
    }
    pending_formulas.sort_by((a, b) => Compare::compare(a.0, b.0))
    for item in pending_formulas {
      let (coord, rec, fc) = item
      let trimmed = fc.expr.trim().to_owned()
      all_file_formulas[(effective_sheet.name, coord)] = trimmed
      initial_cached_values[(effective_sheet.name, coord)] = rec.value
      let res = calc_wb.set_formula(
        effective_sheet.name,
        coord,
        trimmed,
        initial_cached_value=rec.value,
        is_initial_from_file=true,
      )
      match res {
        Ok(_) => {
          if !trimmed.is_empty() {
            initial_formulas[(effective_sheet.name, coord)] = normalize_formula_with_eq(
              trimmed,
            )
          }
          if calc_wb.formula_capability(effective_sheet.name, coord)
            is UnresolvedDeps(_) {
            unparsed_formulas[(effective_sheet.name, coord)] = true
          }
        }
        Err(_) => unparsed_formulas[(effective_sheet.name, coord)] = true
      }
    }
    for sp in initial_spills {
      calc_wb.register_initial_spill_footprint(
        effective_sheet.name,
        sp.0,
        sp.1,
        sp.2,
        sp.3,
        sp.4,
        budget=array_budget,
        cancel?,
      )
    }
  }
  let raw_chart_refs : Array[ChartSeriesRef] = []
  let raw_chart_str_refs : Array[ChartSeriesRef] = []
  for part in self.opc.part_names() {
    if is_chart_part(self.opc, part) {
      let chart_doc = self.opc.read_xml(part)
      @xml.check_document_must_understand(chart_doc, supported)
      discover_chart_refs_in_doc(
        chart_doc, part, supported, calc_wb, raw_chart_refs, raw_chart_str_refs,
      )
    }
  }
  // Single pass populates HybridDepIndex edges and clean chart baselines.
  ignore(calc_wb.recalculate())
  let repaired_on_open : Array[(String, @store.CellCoord)] = []
  for pair in calc_wb.last_recalc_evaluated_coords() {
    let base_v = match initial_cached_values.get(pair) {
      Some(v) => v
      None => @store.CellValue::Empty
    }
    let live_v = calc_wb.get_value(pair.0, pair.1)
    if !calc_values_equal(live_v, base_v) {
      repaired_on_open.push(pair)
    }
  }
  let chart_refs : Array[ChartSeriesRef] = []
  for cr in raw_chart_refs {
    let vals = calc_wb.evaluate_chart_series(cr.chart_part, cr.series_index)
    chart_refs.push(ChartSeriesRef::{
      chart_part: cr.chart_part,
      series_index: cr.series_index,
      sheet_name: cr.sheet_name,
      range_r1: cr.range_r1,
      range_c1: cr.range_c1,
      range_r2: cr.range_r2,
      range_c2: cr.range_c2,
      formula_text: cr.formula_text,
      num_ref_node_id: cr.num_ref_node_id,
      initial_values: vals,
    })
  }
  let chart_str_refs : Array[ChartSeriesRef] = []
  for cr in raw_chart_str_refs {
    let vals = calc_wb.evaluate_chart_series(cr.chart_part, cr.series_index)
    chart_str_refs.push(ChartSeriesRef::{
      chart_part: cr.chart_part,
      series_index: cr.series_index,
      sheet_name: cr.sheet_name,
      range_r1: cr.range_r1,
      range_c1: cr.range_c1,
      range_r2: cr.range_r2,
      range_c2: cr.range_c2,
      formula_text: cr.formula_text,
      num_ref_node_id: cr.num_ref_node_id,
      initial_values: vals,
    })
  }
  let target_mode = match calc_mode {
    Some(m) => m
    None => xml_calc_mode
  }
  calc_wb.set_calc_mode(target_mode)
  HydratedCalcWorkbook::{
    workbook: calc_wb,
    xml_calc_mode,
    xml_date_system,
    xml_full_calc_on_load,
    initial_formulas,
    all_file_formulas,
    unparsed_formulas,
    repaired_on_open_coords: ReadOnlyArray::from_array(repaired_on_open),
    chart_refs: ReadOnlyArray::from_array(chart_refs),
    chart_str_refs: ReadOnlyArray::from_array(chart_str_refs),
  }
}

///|
fn make_calc_record(
  coord : @store.CellCoord,
  val : @store.CellValue,
  f_cell : @store.FormulaCell?,
  style_index : Int32?,
  locked : Bool,
  shared_string_index~ : Int32? = None,
) -> @store.CellRecord {
  @store.CellRecord::new(
    coord~,
    value=val,
    raw_number_text=None,
    formula=f_cell,
    style_index~,
    shared_string_index~,
    locked~,
    dirty=true,
  )
}

///|
fn min_opt_i32(a : Int32?, b : Int32?) -> Int32? {
  match (a, b) {
    (Some(x), Some(y)) => Some(if x < y { x } else { y })
    (Some(x), None) => Some(x)
    (None, Some(y)) => Some(y)
    (None, None) => None
  }
}

///|
fn emit_formula_plan_entry(
  loaded_sheet : @store.SheetState,
  session_sheet : @store.SheetState,
  hydrated : HydratedCalcWorkbook,
  coord : @store.CellCoord,
  is_manual : Bool,
  dirty_f_set : Map[@store.CellCoord, Bool],
  dirty_formulas : Map[(String, @store.CellCoord), String?],
  stale_formula_overrides : Map[(String, @store.CellCoord), @store.CellValue],
  use_session_style : Bool,
  live_dirty_map : Map[@store.CellCoord, @store.CellRecord],
  formula_states : Map[@store.CellCoord, FormulaSaveState],
) -> Unit raise @base.CoreError {
  let calc_wb = hydrated.workbook
  let sname = loaded_sheet.name
  guard calc_wb.get_formula_text(sname, coord) is Some(cur_expr) else { return }
  let base_rec = loaded_sheet.cell(coord)
  let base_val = match base_rec {
    Some(r) => r.value
    None => @store.CellValue::Empty
  }
  let base_had_formula = match base_rec {
    Some(r) => r.formula is Some(_)
    None => false
  }
  let base_array_ref = match base_rec {
    Some(r) =>
      match r.formula {
        Some(fc) => fc.array_ref
        None => None
      }
    None => None
  }
  let base_style = match base_rec {
    Some(r) => r.style_index
    None => None
  }
  let (style_idx, locked) = if use_session_style ||
    session_sheet.dirty_coords.contains(coord) {
    match session_sheet.cell(coord) {
      Some(sr) => (sr.style_index, sr.locked)
      None => (None, true)
    }
  } else {
    match base_rec {
      Some(r) => (r.style_index, r.locked)
      None => (None, true)
    }
  }
  let expr_override : String? = match
    hydrated.initial_formulas.get((sname, coord)) {
    Some(init_expr) => if init_expr == cur_expr { None } else { Some(cur_expr) }
    None => Some(cur_expr)
  }
  let explicit_formula_edit = dirty_formulas.contains((sname, coord))
  let stale_override = stale_formula_overrides.get((sname, coord))
  let is_dirty_manual = is_manual && dirty_f_set.contains(coord)
  let is_ext_recalc = calc_wb.is_needs_external_recalc(sname, coord)
  let next_array_ref : String? = if is_dirty_manual || is_ext_recalc {
    None
  } else {
    active_spill_ref_str(calc_wb, sname, coord)
  }
  let f_cell = Some(
    @store.FormulaCell::from_xml(
      expr=strip_leading_eq_formula(cur_expr),
      raw_f_xml="",
      cached_value=calc_wb.get_value(sname, coord),
      formula_type=next_array_ref.map(_ => "array"),
      array_ref=next_array_ref,
    ),
  )
  if is_dirty_manual || is_ext_recalc {
    formula_states[coord] = FormulaSaveState::OmitCache(
      formula_expr=expr_override,
      array_ref=None,
    )
    live_dirty_map[coord] = make_calc_record(
      coord,
      @store.CellValue::Empty,
      f_cell,
      style_idx,
      locked,
    )
    return
  }
  let out_val = match stale_override {
    Some(ov) => ov
    None => calc_wb.get_value(sname, coord)
  }
  if !base_had_formula ||
    expr_override is Some(_) ||
    base_array_ref != next_array_ref ||
    style_idx != base_style ||
    explicit_formula_edit ||
    stale_override is Some(_) ||
    !calc_values_equal(out_val, base_val) {
    formula_states[coord] = FormulaSaveState::Cached(
      value=out_val,
      formula_expr=expr_override,
      array_ref=next_array_ref,
    )
    live_dirty_map[coord] = make_calc_record(
      coord, out_val, f_cell, style_idx, locked,
    )
  }
}

///|
fn in_structural_region(
  coord : @store.CellCoord,
  min_row_opt : Int32?,
  min_col_opt : Int32?,
) -> Bool {
  match (min_row_opt, min_col_opt) {
    (Some(r), Some(c)) => coord.row >= r || coord.col >= c
    (Some(r), None) => coord.row >= r
    (None, Some(c)) => coord.col >= c
    (None, None) => true
  }
}

///|
fn build_sheet_calc_plan(
  loaded_sheet : @store.SheetState,
  session_sheet : @store.SheetState,
  hydrated : HydratedCalcWorkbook,
  is_manual : Bool,
  dirty_f_set : Map[@store.CellCoord, Bool],
  ext_recalc_set : Map[@store.CellCoord, Bool],
  cleared_spill_set : Map[@store.CellCoord, Bool],
  dirty_values : Map[(String, @store.CellCoord), @store.CellValue],
  dirty_formulas : Map[(String, @store.CellCoord), String?],
  tracked_extra_coords : Map[(String, @store.CellCoord), Bool],
  stale_formula_overrides : Map[(String, @store.CellCoord), @store.CellValue],
  cancel? : @base.CancellationToken,
) -> (Array[@store.CellRecord], Map[@store.CellCoord, FormulaSaveState]) raise @base.CoreError {
  let calc_wb = hydrated.workbook
  let sname = loaded_sheet.name
  let formula_states : Map[@store.CellCoord, FormulaSaveState] = Map([])
  let live_dirty_map : Map[@store.CellCoord, @store.CellRecord] = Map([])
  let use_session_style = session_sheet.has_structural_change()
  let manual_cleared_spill = if is_manual {
    collect_manual_cleared_spills(calc_wb, sname, dirty_f_set, cancel?)
  } else {
    Map([])
  }
  if calc_wb.has_structural_change(sname) ||
    session_sheet.has_structural_change() {
    let min_row_opt = min_opt_i32(
      calc_wb.min_structural_row(sname),
      session_sheet.min_structural_row(),
    )
    let min_col_opt = min_opt_i32(
      calc_wb.min_structural_col(sname),
      session_sheet.min_structural_col(),
    )
    // 1. Delete stale baseline cells inside the structurally affected region.
    loaded_sheet.each_cell((coord, _) => {
      if in_structural_region(coord, min_row_opt, min_col_opt) {
        if calc_wb.get_formula_text(sname, coord) is None &&
          calc_wb.get_value(sname, coord) is Empty {
          live_dirty_map[coord] = make_calc_record(
            coord,
            @store.CellValue::Empty,
            None,
            None,
            true,
          )
        }
      }
    })
    // 2. Emit live non-formula cells in the structurally affected region.
    if calc_wb.sheet_grid(sname) is Some(grid) {
      let visit_live_cell = (cell : @store.LiveCell) => {
        let coord = cell.record.coord
        if calc_wb.get_formula_text(sname, coord) is Some(_) {
          return
        }
        let out_val = if manual_cleared_spill.contains(coord) {
          @store.CellValue::Empty
        } else {
          cell.record.value
        }
        let (style_idx, locked, sst_idx) = if out_val is Empty &&
          (
            manual_cleared_spill.contains(coord) ||
            calc_wb.is_spill_derived_cell(sname, coord)
          ) {
          (None, true, None)
        } else if use_session_style {
          match session_sheet.cell(coord) {
            Some(sr) => {
              let s_idx = if sr.value == out_val {
                sr.shared_string_index
              } else {
                None
              }
              (sr.style_index, sr.locked, s_idx)
            }
            None => (cell.record.style_index, cell.record.locked, None)
          }
        } else {
          let s_idx = if cell.record.value == out_val {
            cell.record.shared_string_index
          } else {
            None
          }
          (cell.record.style_index, cell.record.locked, s_idx)
        }
        let base_rec = loaded_sheet.cell(coord)
        let base_val = match base_rec {
          Some(r) => r.value
          None => @store.CellValue::Empty
        }
        let base_style = match base_rec {
          Some(r) => r.style_index
          None => None
        }
        let base_had_formula = match base_rec {
          Some(r) => r.formula is Some(_)
          None => false
        }
        if base_had_formula ||
          !calc_values_equal(out_val, base_val) ||
          style_idx != base_style {
          live_dirty_map[coord] = make_calc_record(
            coord,
            out_val,
            None,
            style_idx,
            locked,
            shared_string_index=sst_idx,
          )
        }
      }
      for_each_structural_region(
        grid, min_row_opt, min_col_opt, visit_live_cell,
      )
    }
    // 3. Emit all active formula cells across the sheet (handles moved & shifted refs).
    let formula_coord_set : Map[@store.CellCoord, Bool] = Map([])
    for fc in calc_wb.sheet_formula_coords(sname) {
      formula_coord_set[fc] = true
    }
    dirty_f_set.each((fc, _) => formula_coord_set[fc] = true)
    ext_recalc_set.each((fc, _) => formula_coord_set[fc] = true)
    dirty_formulas.each((k, fopt) => {
      if @store.eq_sheet_name(k.0, sname) && fopt is Some(_) {
        formula_coord_set[k.1] = true
      }
    })
    stale_formula_overrides.each((k, _) => {
      if @store.eq_sheet_name(k.0, sname) {
        formula_coord_set[k.1] = true
      }
    })
    formula_coord_set.each((coord, _) => {
      emit_formula_plan_entry(
        loaded_sheet, session_sheet, hydrated, coord, is_manual, dirty_f_set, dirty_formulas,
        stale_formula_overrides, use_session_style, live_dirty_map, formula_states,
      )
    })
  } else {
    // Strictly O(delta) non-structural branch: zero full-sheet scan.
    let candidates : Map[@store.CellCoord, Bool] = Map([])
    dirty_values.each((k, _) => {
      if @store.eq_sheet_name(k.0, sname) {
        candidates[k.1] = true
      }
    })
    dirty_formulas.each((k, _) => {
      if @store.eq_sheet_name(k.0, sname) {
        candidates[k.1] = true
      }
    })
    tracked_extra_coords.each((k, _) => {
      if @store.eq_sheet_name(k.0, sname) {
        candidates[k.1] = true
      }
    })
    stale_formula_overrides.each((k, _) => {
      if @store.eq_sheet_name(k.0, sname) {
        candidates[k.1] = true
      }
    })
    for pair in calc_wb.last_recalc_evaluated_coords() {
      if @store.eq_sheet_name(pair.0, sname) {
        candidates[pair.1] = true
      }
    }
    for pair in hydrated.repaired_on_open_coords {
      if @store.eq_sheet_name(pair.0, sname) {
        candidates[pair.1] = true
      }
    }
    dirty_f_set.each((c, _) => candidates[c] = true)
    ext_recalc_set.each((c, _) => candidates[c] = true)
    cleared_spill_set.each((c, _) => candidates[c] = true)
    manual_cleared_spill.each((c, _) => candidates[c] = true)
    let anchors : Array[@store.CellCoord] = []
    candidates.each((c, _) => anchors.push(c))
    for anchor in anchors {
      expand_spill_coords(calc_wb, sname, anchor, candidates, cancel?)
    }
    candidates.each((coord, _) => {
      if calc_wb.get_formula_text(sname, coord) is Some(_) {
        emit_formula_plan_entry(
          loaded_sheet, session_sheet, hydrated, coord, is_manual, dirty_f_set, dirty_formulas,
          stale_formula_overrides, false, live_dirty_map, formula_states,
        )
        return
      }
      let live_val = if manual_cleared_spill.contains(coord) {
        @store.CellValue::Empty
      } else {
        calc_wb.get_value(sname, coord)
      }
      let base_rec = loaded_sheet.cell(coord)
      let base_val = match base_rec {
        Some(r) => r.value
        None => @store.CellValue::Empty
      }
      let base_had_formula = match base_rec {
        Some(r) => r.formula is Some(_)
        None => false
      }
      let is_spill_clear = live_val is Empty &&
        (
          cleared_spill_set.contains(coord) ||
          manual_cleared_spill.contains(coord)
        )
      let (style_idx, locked) = if is_spill_clear {
        (None, true)
      } else if session_sheet.dirty_coords.contains(coord) {
        match session_sheet.cell(coord) {
          Some(sr) => (sr.style_index, sr.locked)
          None => (None, true)
        }
      } else {
        match base_rec {
          Some(r) => (r.style_index, r.locked)
          None => (None, true)
        }
      }
      let base_style = match base_rec {
        Some(r) => r.style_index
        None => None
      }
      if base_had_formula ||
        !calc_values_equal(live_val, base_val) ||
        style_idx != base_style {
        live_dirty_map[coord] = make_calc_record(
          coord,
          live_val,
          None,
          style_idx,
          locked,
        )
      }
    })
  }
  let live_dirty : Array[@store.CellRecord] = []
  live_dirty_map.each((_, rec) => live_dirty.push(rec))
  live_dirty.sort_by((a, b) => Compare::compare(a.coord, b.coord))
  (live_dirty, formula_states)
}

///|
/// Surgically save `state` synchronized with `hydrated.workbook`:
/// - Strictly O(delta) when no structural mutation occurred on a worksheet
/// - Full affected-region delete/rewrite via `LiveSpanCursor` when structural edits occurred
/// - Emits `<f t="array" ref="...">` for active spills and strips it on `#SPILL!`
/// - Omits `<v>` (and chart `<c:numCache>`) and sets `fullCalcOnLoad="1"` for
///   `Manual`-dirty formulas and invalidated `UnsupportedFunction` formulas
pub fn XlsxContainer::save_with_calc(
  self : XlsxContainer,
  state : @store.WorkbookState,
  hydrated : HydratedCalcWorkbook,
  dirty_values~ : Map[(String, @store.CellCoord), @store.CellValue] = Map([]),
  dirty_formulas~ : Map[(String, @store.CellCoord), String?] = Map([]),
  tracked_extra_coords~ : Map[(String, @store.CellCoord), Bool] = Map([]),
  clear_full_calc_on_load~ : Bool = false,
  stale_formula_overrides~ : Map[(String, @store.CellCoord), @store.CellValue] = Map([],
  ),
  cancel? : @base.CancellationToken,
) -> (Bytes, XlsxSaveMetrics) raise @base.CoreError {
  match cancel {
    Some(tok) => tok.check()
    None => ()
  }
  let supported = supported_ooxml_uris()
  let calc_wb = hydrated.workbook
  let is_manual = calc_wb.calc_env().mode == @formula.CalcMode::Manual
  let dirty_formulas_by_sheet : Map[String, Array[@store.CellCoord]] = Map([])
  let ext_recalc_by_sheet : Map[String, Array[@store.CellCoord]] = Map([])
  let mut any_dirty_formula = false
  let mut any_ext_recalc = false
  let planned_new_strings : Array[String] = []
  let planned_index : Map[String, Int32] = Map([])
  let base_sst_len : Array[Int32] = [0]
  let mut loaded_sst : ParsedSharedStrings? = None
  let ensure_sst : () -> ParsedSharedStrings raise @base.CoreError = () => {
    match loaded_sst {
      Some(p) => p
      None => {
        ignore(self.ensure_shared_strings())
        match self.parsed_sst {
          Some(p) => {
            loaded_sst = Some(p)
            p
          }
          None =>
            raise @base.InvalidTarget(
              reason="cannot plan shared string without loaded sharedStrings.xml",
            )
        }
      }
    }
  }
  let sheet_plans : Array[
    (
      @store.SheetState,
      @store.SheetState,
      @xml.XmlDocument,
      Bool,
      Array[@store.CellRecord],
      Map[@store.CellCoord, FormulaSaveState],
    ),
  ] = []
  for sheet_idx in 0..<state.sheet_count() {
    let sheet_header = state.sheet_at(sheet_idx)
    let is_new_part = !self.initial_sheet_parts.contains(sheet_header.sheet_id)
    let (sheet_doc, loaded_sheet_raw) = if is_new_part {
      let (d, b, _) = self.prepare_sheet_xml_for_save(sheet_header)
      (d, b)
    } else {
      let (ls, _) = self.load_sheet(sheet_header)
      (self.parsed_sheets.get(ls.part_path).unwrap().doc, ls)
    }
    let loaded_sheet = loaded_sheet_raw.with_name(sheet_header.name)
    verify_sheet_save_bounds(
      sheet_header,
      calc_wb.sheet_grid(sheet_header.name),
    )
    let dirty_f_coords = calc_wb.dirty_formula_coords(sheet_header.name)
    let dirty_f_set : Map[@store.CellCoord, Bool] = Map([])
    for fc in dirty_f_coords {
      dirty_f_set[fc] = true
    }
    if !dirty_f_coords.is_empty() {
      dirty_formulas_by_sheet[sheet_header.name] = dirty_f_coords
      any_dirty_formula = true
    }
    let ext_coords = calc_wb.needs_external_recalc_coords(sheet_header.name)
    let ext_recalc_set : Map[@store.CellCoord, Bool] = Map([])
    for ec in ext_coords {
      ext_recalc_set[ec] = true
    }
    if !ext_coords.is_empty() {
      ext_recalc_by_sheet[sheet_header.name] = ext_coords
      any_ext_recalc = true
    }
    let cleared_spill_set : Map[@store.CellCoord, Bool] = Map([])
    for sc in calc_wb.cleared_spill_coords(sheet_header.name) {
      cleared_spill_set[sc] = true
    }
    let (live_dirty, formula_states) = if is_new_part {
      build_new_sheet_calc_plan(
        loaded_sheet, sheet_header, calc_wb, is_manual, dirty_f_set,
      )
    } else {
      build_sheet_calc_plan(
        loaded_sheet,
        sheet_header,
        hydrated,
        is_manual,
        dirty_f_set,
        ext_recalc_set,
        cleared_spill_set,
        dirty_values,
        dirty_formulas,
        tracked_extra_coords,
        stale_formula_overrides,
        cancel?,
      )
    }
    let merges_changed = sheet_header.merge_ranges() !=
      loaded_sheet.merge_ranges()
    if is_new_part || !live_dirty.is_empty() || merges_changed {
      if self.shared_strings_path is Some(_) {
        for rec in live_dirty {
          collect_calc_sst_for_record(
            rec,
            formula_states.contains(rec.coord),
            planned_index,
            ensure_sst,
            base_sst_len,
            planned_new_strings,
          )
        }
      }
      sheet_plans.push(
        (
          loaded_sheet, sheet_header, sheet_doc, is_new_part, live_dirty, formula_states,
        ),
      )
    }
  }
  let updates : Array[@opc.PartUpdate] = []
  let mut sst_ref_delta = 0
  for plan in sheet_plans {
    let (
      loaded_sheet,
      session_sheet,
      sheet_doc,
      is_new_part,
      live_dirty,
      formula_states,
    ) = plan
    let sheet_bytes = serialize_worksheet_surgical(
      sheet_doc,
      session_sheet,
      live_dirty,
      planned_index,
      formula_states=Some(formula_states),
      base_merge_ranges=loaded_sheet.merge_ranges(),
    )
    let ct : String? = if is_new_part {
      Some(WORKSHEET_CONTENT_TYPE)
    } else {
      None
    }
    updates.push(
      @opc.PartUpdate::SetPart(
        name=session_sheet.part_path,
        bytes=sheet_bytes,
        content_type=ct,
      ),
    )
    let init_sst_opt = self.parsed_sheets
      .get(session_sheet.part_path)
      .map(p => p.initial_sst_indices)
    for rec in live_dirty {
      let had_sst = match init_sst_opt {
        Some(m) =>
          match m.get(rec.coord) {
            Some(Some(_)) => true
            _ => false
          }
        None => false
      }
      let has_sst = if formula_states.contains(rec.coord) {
        false
      } else {
        resolved_sst_index(rec, planned_index) is Some(_)
      }
      if !had_sst && has_sst {
        sst_ref_delta += 1
      } else if had_sst && !has_sst {
        sst_ref_delta -= 1
      }
    }
  }
  let should_rewrite_sst = if !planned_new_strings.is_empty() {
    true
  } else if sst_ref_delta != 0 && self.shared_strings_path is Some(_) {
    let parsed_sst = ensure_sst()
    if base_sst_len[0] == 0 {
      base_sst_len[0] = parsed_sst.entries.length()
    }
    parsed_sst.base_ref_count is Some(_)
  } else {
    false
  }
  if should_rewrite_sst {
    guard self.shared_strings_path is Some(sst_path) &&
      loaded_sst is Some(parsed_sst) else {
      raise @base.InvalidTarget(
        reason="cannot serialize shared strings without loaded sharedStrings.xml",
      )
    }
    let sst_bytes = serialize_shared_strings_surgical(
      parsed_sst.doc,
      base_sst_len[0],
      planned_new_strings,
      parsed_sst.base_ref_count,
      sst_ref_delta,
    )
    updates.push(
      @opc.PartUpdate::SetPart(
        name=sst_path,
        bytes=sst_bytes,
        content_type=None,
      ),
    )
  }
  let refs_by_part : Map[String, Array[ChartSeriesRef]] = Map([])
  for cr in hydrated.chart_refs {
    match refs_by_part.get(cr.chart_part) {
      Some(arr) => arr.push(cr)
      None => refs_by_part[cr.chart_part] = [cr]
    }
  }
  for cr in hydrated.chart_str_refs {
    match refs_by_part.get(cr.chart_part) {
      Some(arr) => arr.push(cr)
      None => refs_by_part[cr.chart_part] = [cr]
    }
  }
  let dirty_chart_set : Map[String, Bool] = Map([])
  for cp in calc_wb.dirty_chart_parts() {
    dirty_chart_set[cp] = true
  }
  let chart_parts : Array[String] = []
  refs_by_part.each((part, _) => chart_parts.push(part))
  chart_parts.sort()
  let patched_chart_parts : Map[String, Bool] = Map([])
  for part in chart_parts {
    let chart_doc = self.opc.read_xml(part)
    let part_manual = is_manual && dirty_chart_set.contains(part)
    if patch_chart_part_xml(
        chart_doc,
        refs_by_part[part],
        calc_wb,
        part_manual,
        dirty_values,
        dirty_formulas_by_sheet,
        ext_recalc_by_sheet,
        supported,
      )
      is Some(chart_bytes) {
      patched_chart_parts[part] = true
      updates.push(
        @opc.PartUpdate::SetPart(
          name=part,
          bytes=chart_bytes,
          content_type=None,
        ),
      )
    }
  }
  self.patch_chart_sheet_refs(state, supported, updates, patched_chart_parts)
  let need_full_calc = (
      is_manual && (any_dirty_formula || !dirty_chart_set.is_empty())
    ) ||
    any_ext_recalc
  let wb_doc = self.opc.read_xml(self.workbook_path)
  let calc_wb_bytes = patch_workbook_calc_pr(
    wb_doc, supported, need_full_calc, clear_full_calc_on_load,
  )
  if calc_wb_bytes is Some(wb_bytes) {
    updates.push(
      @opc.PartUpdate::SetPart(
        name=self.workbook_path,
        bytes=wb_bytes,
        content_type=None,
      ),
    )
  }
  self.collect_workbook_topology_updates(
    state,
    supported,
    find_update_bytes(updates, self.workbook_path),
    updates,
  )
  for drawing_update in self.collect_drawing_anchor_updates(state) {
    updates.push(drawing_update)
  }
  let serialized_xml_parts = updates.length()
  let (out_bytes, metrics) = self.opc.save_with_updates(updates, cancel?)
  (
    out_bytes,
    XlsxSaveMetrics::{
      rewritten_parts: metrics.rewritten_parts,
      passthrough_parts: metrics.passthrough_parts,
      deleted_parts: metrics.deleted_parts,
      serialized_xml_parts,
      bytes_read: metrics.bytes_read,
    },
  )
}
