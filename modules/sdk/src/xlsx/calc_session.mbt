///|
/// Opt-in P58.3C calculation engine attached to `XlsxSession`.
/// `self.session` (a single `@edit.WorkbookSession` / `@transaction.DomainSession`)
/// remains the sole authoritative transaction, undo/redo, and dirty-state history;
/// this layer applies strictly O(delta) value, formula, and structural deltas
/// onto `@formula.CalcWorkbook` (zero dual undo stack, zero `calc_wb.snapshot()`).

///|
priv struct CalcEngineState {
  hydrated : @spxlsx.HydratedCalcWorkbook
  mut last_saved_full_calc_on_load : Bool
  pending_values : Map[(String, @store.CellCoord), @store.CellValue]
  pending_formulas : Map[(String, @store.CellCoord), String?]
  pending_extra_coords : Map[(String, @store.CellCoord), Bool]
  struct_undo_deltas : Map[Int32, @formula.AxisTransformUndoDelta]
}

///|
fn normalize_formula_expr_eq(expr : String) -> String {
  let trimmed = expr.trim().to_owned()
  if trimmed.has_prefix("=") {
    trimmed
  } else {
    "=" + trimmed
  }
}

///|
fn CalcEngineState::record_spill_footprint(
  self : CalcEngineState,
  sheet_name : String,
  anchor : @store.CellCoord,
) -> Unit {
  if self.hydrated.workbook.spill_range_of(sheet_name, anchor)
    is Some((r1, c1, r2, c2)) {
    for r in r1..<=r2 {
      for c in c1..<=c2 {
        if (Some(@store.CellCoord::new(row=r, col=c)) catch { _ => None })
          is Some(ck) {
          self.pending_extra_coords[(sheet_name, ck)] = true
        }
      }
    }
  }
}

///|
fn CalcEngineState::record_last_eval_outputs(self : CalcEngineState) -> Unit {
  for pair in self.hydrated.workbook.last_recalc_evaluated_coords() {
    self.pending_extra_coords[pair] = true
    self.record_spill_footprint(pair.0, pair.1)
  }
}

///|
fn CalcEngineState::is_initial_external_formula(
  self : CalcEngineState,
  sheet_name : String,
  coord : @store.CellCoord,
  expr : String,
) -> Bool {
  match self.hydrated.initial_formulas.get((sheet_name, coord)) {
    Some(init_expr) =>
      init_expr == normalize_formula_expr_eq(expr) &&
      !(@formula.classify_formula(expr) is Computable)
    None => false
  }
}

///|
fn CalcEngineState::apply_prev_record_to_calc(
  self : CalcEngineState,
  sheet_name : String,
  coord : @store.CellCoord,
  prev_record : @store.CellRecord?,
) -> Unit {
  let calc_wb = self.hydrated.workbook
  self.record_spill_footprint(sheet_name, coord)
  match prev_record {
    Some(rec) =>
      match rec.formula {
        Some(fc) => {
          let is_init_ext = self.is_initial_external_formula(
            sheet_name,
            coord,
            fc.expr,
          )
          ignore(
            calc_wb.apply_formula_delta(
              sheet_name,
              coord,
              Some(fc.expr),
              initial_cached_value=rec.value,
              is_initial_from_file=is_init_ext,
            ),
          )
          self.pending_values.remove((sheet_name, coord))
          self.pending_formulas[(sheet_name, coord)] = Some(
            normalize_formula_expr_eq(fc.expr),
          )
        }
        None => {
          calc_wb.apply_value_delta(sheet_name, coord, rec.value)
          self.pending_values[(sheet_name, coord)] = rec.value
          if self.hydrated.initial_formulas.contains((sheet_name, coord)) {
            self.pending_formulas[(sheet_name, coord)] = None
          } else {
            self.pending_formulas.remove((sheet_name, coord))
          }
        }
      }
    None => {
      calc_wb.apply_value_delta(sheet_name, coord, @store.CellValue::Empty)
      self.pending_values[(sheet_name, coord)] = @store.CellValue::Empty
      if self.hydrated.initial_formulas.contains((sheet_name, coord)) {
        self.pending_formulas[(sheet_name, coord)] = None
      } else {
        self.pending_formulas.remove((sheet_name, coord))
      }
    }
  }
  self.pending_extra_coords[(sheet_name, coord)] = true
  self.record_spill_footprint(sheet_name, coord)
  self.record_last_eval_outputs()
}

///|
fn XlsxSession::require_calc_engine(
  self : XlsxSession,
) -> CalcEngineState raise @base.CoreError {
  self.ensure_open()
  match self.calc_engine {
    Some(engine) => engine
    None =>
      raise @base.InvalidTarget(
        reason="calculation mode is not enabled; call enable_calculation() or open with calc_mode",
      )
  }
}

///|
fn XlsxSession::check_unresolved_formula_guard(
  self : XlsxSession,
  engine : CalcEngineState,
  sheet_name : String,
  coord : @store.CellCoord?,
) -> Unit raise @base.CoreError {
  let state = self.session.state()
  let canon_name = match state.find_sheet(sheet_name) {
    Some((_, sh)) => sh.name
    None => sheet_name
  }
  let calc_wb = engine.hydrated.workbook
  if calc_wb.has_unresolved_formulas(canon_name) {
    let coords = calc_wb.unresolved_formula_coords(canon_name)
    let first_ref = if coords.is_empty() {
      canon_name
    } else {
      "\{canon_name}!\{coords[0].to_a1()}"
    }
    raise @base.ResourceViolation(
      reason="unsupported_formula_recalc: unresolved formula at \{first_ref}",
      resource=None,
    )
  }
  let mut blocker : String? = None
  engine.hydrated.unparsed_formulas.each((pair, _) => {
    if blocker is Some(_) {
      return
    }
    let (f_sheet, f_coord) = pair
    if @store.eq_sheet_name(f_sheet, canon_name) {
      blocker = Some("\{f_sheet}!\{f_coord.to_a1()}")
      return
    }
    if coord is Some(target_coord) {
      if state.find_sheet(f_sheet) is Some((_, fsh)) {
        if fsh.cell(f_coord) is Some(rec) && rec.formula is Some(fc) {
          if fc.depends_on(
              formula_sheet=f_sheet,
              target_sheet=canon_name,
              target=target_coord,
            ) {
            blocker = Some("\{f_sheet}!\{f_coord.to_a1()}")
          }
        }
      }
    }
  })
  if blocker is Some(bref) {
    raise @base.ResourceViolation(
      reason="unsupported_formula_recalc: unresolved formula at \{bref}",
      resource=None,
    )
  }
}

///|
/// Return the number of formulas visited by the most recent structural edit in calculation mode.
pub fn XlsxSession::last_structural_visited_formulas(
  self : XlsxSession,
) -> Int32 {
  match self.calc_engine {
    Some(engine) => engine.hydrated.workbook.last_structural_visited_formulas()
    None => 0
  }
}

///|
/// Enable P58.3C reactive calculation mode without replacing `self.session`,
/// committing synthetic transactions, or resetting `SaveCoordinator`'s baseline.
pub fn XlsxSession::enable_calculation(
  self : XlsxSession,
  mode~ : @formula.CalcMode = @formula.CalcMode::Automatic,
) -> Unit raise @base.CoreError {
  self.ensure_open()
  if self.calc_engine is Some(_) {
    self.set_calc_mode(mode)
    return
  }
  let state = self.session.state()
  let mut any_structural = false
  for i in 0..<state.sheet_count() {
    let sh = state.sheet_at(i)
    if sh.has_structural_change() {
      any_structural = true
    }
    if !sh.is_loaded() {
      let (loaded_sheet, newly_loaded_sst) = self.container.load_sheet(sh)
      if newly_loaded_sst is Some(entries) {
        self.session.hydrate_loaded_shared_strings(entries)
      }
      self.session.hydrate_loaded_sheet(i, loaded_sheet)
    }
  }
  let cur_state = self.session.state()
  let use_baseline = !any_structural
  let hydrated = self.container.build_calc_workbook(
    cur_state,
    calc_mode=mode,
    from_baseline=use_baseline,
  )
  let engine = CalcEngineState::{
    hydrated,
    last_saved_full_calc_on_load: hydrated.xml_full_calc_on_load,
    pending_values: Map([]),
    pending_formulas: Map([]),
    pending_extra_coords: Map([]),
    struct_undo_deltas: Map([]),
  }
  if use_baseline {
    for i in 0..<cur_state.sheet_count() {
      let sh = cur_state.sheet_at(i)
      if !sh.dirty {
        continue
      }
      sh.dirty_coords.each((coord, is_dirty) => {
        if !is_dirty {
          return
        }
        match sh.cell(coord) {
          Some(rec) =>
            match rec.formula {
              Some(fc) => {
                engine.record_spill_footprint(sh.name, coord)
                ignore(
                  hydrated.workbook.apply_formula_delta(
                    sh.name,
                    coord,
                    Some(fc.expr),
                  ),
                )
                engine.pending_formulas[(sh.name, coord)] = Some(
                  normalize_formula_expr_eq(fc.expr),
                )
                engine.pending_extra_coords[(sh.name, coord)] = true
                engine.record_spill_footprint(sh.name, coord)
              }
              None => {
                engine.record_spill_footprint(sh.name, coord)
                hydrated.workbook.apply_value_delta(sh.name, coord, rec.value)
                engine.pending_values[(sh.name, coord)] = rec.value
                engine.pending_extra_coords[(sh.name, coord)] = true
                engine.record_spill_footprint(sh.name, coord)
              }
            }
          None => ()
        }
      })
    }
    engine.record_last_eval_outputs()
  }
  if self.editable_bytes == 0 {
    self.editable_bytes = self.container.bytes_read()
  }
  self.calc_engine = Some(engine)
  self.sync_coordinator()
}

///|
/// Return the active calculation mode, or `None` when running in P58.2 mode.
pub fn XlsxSession::calc_mode(self : XlsxSession) -> @formula.CalcMode? {
  match self.calc_engine {
    Some(engine) => Some(engine.hydrated.workbook.calc_env().mode)
    None => None
  }
}

///|
/// Switch calculation mode between `Automatic` and `Manual`.
/// Switching `Manual -> Automatic` immediately recalculates dirty formulas and charts.
pub fn XlsxSession::set_calc_mode(
  self : XlsxSession,
  mode : @formula.CalcMode,
) -> Unit raise @base.CoreError {
  let engine = self.require_calc_engine()
  let prev_mode = engine.hydrated.workbook.calc_env().mode
  let state = self.session.state()
  let had_dirty_before = engine.has_dirty_outputs(state)
  engine.hydrated.workbook.set_calc_mode(mode)
  engine.record_last_eval_outputs()
  let has_dirty_after = engine.has_dirty_outputs(state)
  let evaluated = !engine.hydrated.workbook
    .last_recalc_evaluated_coords()
    .is_empty()
  if mode != prev_mode {
    if had_dirty_before != has_dirty_after ||
      (
        prev_mode == @formula.CalcMode::Manual &&
        mode == @formula.CalcMode::Automatic &&
        evaluated
      ) {
      self.output_epoch += 1UL
    }
    self.sync_coordinator()
  }
}

///|
/// Configure a real execution-path fault injection hook for G07 oracle testing.
pub fn XlsxSession::set_fault_injection(
  self : XlsxSession,
  fault : @formula.CalcFaultInjection,
) -> Unit raise @base.CoreError {
  let engine = self.require_calc_engine()
  engine.hydrated.workbook.set_fault_injection(fault)
}

///|
/// Recalculate all dirty formulas and chart series bindings explicitly.
pub fn XlsxSession::recalculate(
  self : XlsxSession,
) -> @formula.CalcStats raise @base.CoreError {
  let engine = self.require_calc_engine()
  let state = self.session.state()
  let had_dirty_before = engine.has_dirty_outputs(state)
  let stats = engine.hydrated.workbook.recalculate()
  engine.record_last_eval_outputs()
  let has_dirty_after = engine.has_dirty_outputs(state)
  if stats.evaluated_cells > 0 || (had_dirty_before && !has_dirty_after) {
    self.output_epoch += 1UL
    self.sync_coordinator()
  }
  stats
}

///|
/// Return all formula coordinates on `sheet_name` currently marked dirty (e.g. in `Manual` mode).
pub fn XlsxSession::dirty_formula_coords(
  self : XlsxSession,
  sheet_name : String,
) -> Array[@store.CellCoord] raise @base.CoreError {
  let engine = self.require_calc_engine()
  engine.hydrated.workbook.dirty_formula_coords(sheet_name)
}

///|
/// Return cached point values for `(chart_part, series_index)` from the calculation workbook.
pub fn XlsxSession::chart_series_values(
  self : XlsxSession,
  chart_part : String,
  series_index : Int32,
) -> ReadOnlyArray[@store.CellValue] raise @base.CoreError {
  let engine = self.require_calc_engine()
  engine.hydrated.workbook.evaluate_chart_series(chart_part, series_index)
}

///|
fn XlsxSession::calc_get_cell(
  self : XlsxSession,
  engine : CalcEngineState,
  sheet_name : String,
  coord : @store.CellCoord,
) -> CellSnapshot raise @base.CoreError {
  let (_, sheet) = self.ensure_sheet_loaded(sheet_name)
  let base_rec = sheet.cell(coord)
  let value = engine.hydrated.workbook.get_value(sheet.name, coord)
  let formula_expr = match
    engine.hydrated.workbook.get_formula_text(sheet.name, coord) {
    Some(expr) => Some(expr)
    None =>
      match base_rec {
        Some(rec) => rec.formula.map(fc => fc.expr)
        None => None
      }
  }
  let (style_index, shared_string_index, locked) = match base_rec {
    Some(rec) => (rec.style_index, rec.shared_string_index, rec.locked)
    None => (None, None, true)
  }
  CellSnapshot::{
    sheet_name: sheet.name,
    coord,
    value,
    style_index,
    shared_string_index,
    formula_expr,
    locked,
  }
}

///|
fn XlsxSession::calc_set_value(
  self : XlsxSession,
  engine : CalcEngineState,
  sheet_name : String,
  coord : @store.CellCoord,
  value : @store.CellValue,
  permissions : @base.PermissionSet,
  cancel : @base.CancellationToken?,
) -> Unit raise @base.CoreError {
  self.prepare_for_edit(sheet_name)
  let (_, target_sheet) = self.ensure_sheet_loaded(sheet_name)
  let sname = target_sheet.name
  self.check_unresolved_formula_guard(engine, sname, Some(coord))
  match value {
    Number(n) =>
      ignore(
        self.session.set_cell_number(
          sname,
          coord,
          n,
          permissions~,
          cancel?,
          allow_derived_edit=true,
        ),
      )
    Text(s) =>
      ignore(
        self.session.set_cell_string(
          sname,
          coord,
          s,
          permissions~,
          cancel?,
          allow_derived_edit=true,
        ),
      )
    Bool(b) =>
      ignore(
        self.session.set_cell_bool(
          sname,
          coord,
          b,
          permissions~,
          cancel?,
          allow_derived_edit=true,
        ),
      )
    Empty =>
      ignore(
        self.session.clear_cell(
          sname,
          coord,
          permissions~,
          cancel?,
          allow_derived_edit=true,
        ),
      )
    Error(_) =>
      raise @base.InvalidTarget(reason="cannot write error literal directly")
  }
  engine.record_spill_footprint(sname, coord)
  engine.hydrated.workbook.apply_value_delta(sname, coord, value)
  engine.record_spill_footprint(sname, coord)
  engine.pending_values[(sname, coord)] = value
  if engine.hydrated.initial_formulas.contains((sname, coord)) ||
    engine.pending_formulas.contains((sname, coord)) {
    engine.pending_formulas[(sname, coord)] = None
  }
  engine.pending_extra_coords[(sname, coord)] = true
  engine.record_last_eval_outputs()
  self.sync_coordinator()
}

///|
/// Set a formula expression at `sheet_name!a1_ref` in calculation mode.
pub fn XlsxSession::set_cell_formula(
  self : XlsxSession,
  sheet_name : String,
  a1_ref : String,
  formula_expr : String,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  cancel? : @base.CancellationToken,
) -> Unit raise @base.CoreError {
  let engine = self.require_calc_engine()
  if !@edit.is_valid_xml_1_0_text(formula_expr) {
    raise @base.InvalidTarget(
      reason="formula text contains invalid XML 1.0 characters or lone surrogate",
    )
  }
  let trimmed = formula_expr.trim().to_owned()
  let norm = normalize_formula_expr_eq(trimmed)
  match @formula.parse_formula(norm) {
    Ok(_) => ()
    Err(msg) =>
      raise @base.InvalidTarget(
        reason="invalid formula '\{formula_expr}': \{msg}",
      )
  }
  let coord = @store.CellCoord::parse_a1(a1_ref)
  self.prepare_for_edit(sheet_name)
  let (_, target_sheet) = self.ensure_sheet_loaded(sheet_name)
  let sname = target_sheet.name
  self.check_unresolved_formula_guard(engine, sname, Some(coord))
  ignore(
    self.session.set_cell_formula(sname, coord, norm, permissions~, cancel?),
  )
  engine.record_spill_footprint(sname, coord)
  ignore(engine.hydrated.workbook.apply_formula_delta(sname, coord, Some(norm)))
  engine.record_spill_footprint(sname, coord)
  engine.pending_values.remove((sname, coord))
  engine.pending_formulas[(sname, coord)] = Some(norm)
  engine.pending_extra_coords[(sname, coord)] = true
  engine.record_last_eval_outputs()
  self.sync_coordinator()
}

///|
fn XlsxSession::restore_struct_undo_delta(
  self : XlsxSession,
  engine : CalcEngineState,
  prev_depth : Int32,
) -> Unit raise @base.CoreError {
  let calc_wb = engine.hydrated.workbook
  guard engine.struct_undo_deltas.get(prev_depth) is Some(delta) else { return }
  engine.struct_undo_deltas.remove(prev_depth)
  let state = self.session.state()
  for item in delta.affected_formulas {
    let is_init_ext = engine.is_initial_external_formula(item.0, item.1, item.2)
    let base_val : @store.CellValue? = if is_init_ext {
      match state.find_sheet(item.0) {
        Some((_, sh)) => sh.cell(item.1).map(r => r.value)
        None => None
      }
    } else {
      None
    }
    ignore(
      calc_wb.apply_formula_delta(
        item.0,
        item.1,
        Some(item.2),
        initial_cached_value?=base_val,
        is_initial_from_file=is_init_ext,
      ),
    )
  }
  calc_wb.restore_chart_bindings(delta.affected_charts)
}

///|
fn XlsxSession::calc_apply_undo(
  self : XlsxSession,
  engine : CalcEngineState,
  change : @edit.WorkbookChange,
) -> Unit raise @base.CoreError {
  let calc_wb = engine.hydrated.workbook
  let prev_depth = self.session.undo_depth() + 1
  match change.op {
    SetNumber(sheet_name~, coord~, ..)
    | SetString(sheet_name~, coord~, ..)
    | SetBool(sheet_name~, coord~, ..)
    | ClearCell(sheet_name~, coord~)
    | SetFormula(sheet_name~, coord~, ..) =>
      engine.apply_prev_record_to_calc(sheet_name, coord, change.prev_record)
    InsertRows(sheet_name~, at~, count~) => {
      calc_wb.delete_rows(sheet_name, at, count)
      self.restore_struct_undo_delta(engine, prev_depth)
      engine.record_last_eval_outputs()
    }
    DeleteRows(sheet_name~, at~, count~) => {
      calc_wb.insert_rows(sheet_name, at, count)
      for rec in change.deleted_cells {
        engine.apply_prev_record_to_calc(sheet_name, rec.coord, Some(rec))
      }
      self.restore_struct_undo_delta(engine, prev_depth)
      engine.record_last_eval_outputs()
    }
    MoveRows(sheet_name~, from~, count~, to~) => {
      calc_wb.move_rows(sheet_name, to, count, from)
      self.restore_struct_undo_delta(engine, prev_depth)
      engine.record_last_eval_outputs()
    }
    InsertCols(sheet_name~, at~, count~) => {
      calc_wb.delete_cols(sheet_name, at, count)
      self.restore_struct_undo_delta(engine, prev_depth)
      engine.record_last_eval_outputs()
    }
    DeleteCols(sheet_name~, at~, count~) => {
      calc_wb.insert_cols(sheet_name, at, count)
      for rec in change.deleted_cells {
        engine.apply_prev_record_to_calc(sheet_name, rec.coord, Some(rec))
      }
      self.restore_struct_undo_delta(engine, prev_depth)
      engine.record_last_eval_outputs()
    }
    MoveCols(..) => ()
  }
}

///|
fn XlsxSession::calc_apply_redo(
  self : XlsxSession,
  engine : CalcEngineState,
  change : @edit.WorkbookChange,
) -> Unit {
  let calc_wb = engine.hydrated.workbook
  match change.op {
    SetNumber(sheet_name~, coord~, value~) => {
      engine.record_spill_footprint(sheet_name, coord)
      calc_wb.apply_value_delta(
        sheet_name,
        coord,
        @store.CellValue::Number(value),
      )
      engine.record_spill_footprint(sheet_name, coord)
      engine.pending_values[(sheet_name, coord)] = @store.CellValue::Number(
        value,
      )
      engine.pending_extra_coords[(sheet_name, coord)] = true
    }
    SetString(sheet_name~, coord~, value~) => {
      engine.record_spill_footprint(sheet_name, coord)
      calc_wb.apply_value_delta(
        sheet_name,
        coord,
        @store.CellValue::Text(value),
      )
      engine.record_spill_footprint(sheet_name, coord)
      engine.pending_values[(sheet_name, coord)] = @store.CellValue::Text(value)
      engine.pending_extra_coords[(sheet_name, coord)] = true
    }
    SetBool(sheet_name~, coord~, value~) => {
      engine.record_spill_footprint(sheet_name, coord)
      calc_wb.apply_value_delta(
        sheet_name,
        coord,
        @store.CellValue::Bool(value),
      )
      engine.record_spill_footprint(sheet_name, coord)
      engine.pending_values[(sheet_name, coord)] = @store.CellValue::Bool(value)
      engine.pending_extra_coords[(sheet_name, coord)] = true
    }
    ClearCell(sheet_name~, coord~) => {
      engine.record_spill_footprint(sheet_name, coord)
      calc_wb.apply_value_delta(sheet_name, coord, @store.CellValue::Empty)
      engine.record_spill_footprint(sheet_name, coord)
      engine.pending_values[(sheet_name, coord)] = @store.CellValue::Empty
      engine.pending_extra_coords[(sheet_name, coord)] = true
    }
    SetFormula(sheet_name~, coord~, expr~, ..) => {
      engine.record_spill_footprint(sheet_name, coord)
      ignore(calc_wb.apply_formula_delta(sheet_name, coord, Some(expr)))
      engine.record_spill_footprint(sheet_name, coord)
      engine.pending_values.remove((sheet_name, coord))
      engine.pending_formulas[(sheet_name, coord)] = Some(expr)
      engine.pending_extra_coords[(sheet_name, coord)] = true
    }
    InsertRows(sheet_name~, at~, count~) =>
      engine.struct_undo_deltas[self.session.undo_depth()] = calc_wb.insert_rows_with_delta(
        sheet_name, at, count,
      )
    DeleteRows(sheet_name~, at~, count~) =>
      engine.struct_undo_deltas[self.session.undo_depth()] = calc_wb.delete_rows_with_delta(
        sheet_name, at, count,
      )
    MoveRows(sheet_name~, from~, count~, to~) =>
      engine.struct_undo_deltas[self.session.undo_depth()] = calc_wb.move_rows_with_delta(
        sheet_name, from, count, to,
      )
    InsertCols(sheet_name~, at~, count~) =>
      engine.struct_undo_deltas[self.session.undo_depth()] = calc_wb.insert_cols_with_delta(
        sheet_name, at, count,
      )
    DeleteCols(sheet_name~, at~, count~) =>
      engine.struct_undo_deltas[self.session.undo_depth()] = calc_wb.delete_cols_with_delta(
        sheet_name, at, count,
      )
    MoveCols(..) => ()
  }
  engine.record_last_eval_outputs()
}

///|
fn XlsxSession::calc_save_bytes(
  self : XlsxSession,
  engine : CalcEngineState,
  cancel : @base.CancellationToken,
) -> (Bytes, @spxlsx.XlsxSaveMetrics) raise @base.CoreError {
  let calc_wb = engine.hydrated.workbook
  let is_manual = calc_wb.calc_env().mode == @formula.CalcMode::Manual
  let mut any_dirty_formula = false
  let mut any_ext_recalc = false
  let wb_state = self.session.state()
  for i in 0..<wb_state.sheet_count() {
    let sh = wb_state.sheet_at(i)
    if !calc_wb.dirty_formula_coords(sh.name).is_empty() {
      any_dirty_formula = true
    }
    if !calc_wb.needs_external_recalc_coords(sh.name).is_empty() {
      any_ext_recalc = true
    }
  }
  let any_dirty_chart = !calc_wb.dirty_chart_parts().is_empty()
  let need_full_calc = (is_manual && (any_dirty_formula || any_dirty_chart)) ||
    any_ext_recalc
  let clear_full_calc = !need_full_calc && engine.last_saved_full_calc_on_load
  let (bytes, metrics) = self.container.save_with_calc(
    wb_state,
    engine.hydrated,
    dirty_values=engine.pending_values,
    dirty_formulas=engine.pending_formulas,
    tracked_extra_coords=engine.pending_extra_coords,
    clear_full_calc_on_load=clear_full_calc,
    cancel~,
  )
  engine.last_saved_full_calc_on_load = need_full_calc
  (bytes, metrics)
}
