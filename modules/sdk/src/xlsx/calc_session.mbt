///|
/// Thin SDK calculation-mode coordinator attached to `XlsxSession`.
/// `self.session` (`@edit.WorkbookSession` / `@transaction.DomainSession`) stays
/// the sole transaction, undo/redo, and dirty-state authority; calculation sync,
/// pending save deltas, and structural inverse tracking live in `@spxlsx.XlsxCalcEngine`.

///|
fn XlsxSession::require_calc_engine(
  self : XlsxSession,
) -> @spxlsx.XlsxCalcEngine raise @base.CoreError {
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
fn map_edit_op_to_calc(op : @edit.CellEditOp) -> @spxlsx.XlsxCalcEditOp {
  match op {
    SetNumber(sheet_name~, coord~, value~) =>
      @spxlsx.XlsxCalcEditOp::SetNumber(sheet_name~, coord~, value~)
    SetString(sheet_name~, coord~, value~) =>
      @spxlsx.XlsxCalcEditOp::SetString(sheet_name~, coord~, value~)
    SetBool(sheet_name~, coord~, value~) =>
      @spxlsx.XlsxCalcEditOp::SetBool(sheet_name~, coord~, value~)
    ClearCell(sheet_name~, coord~) =>
      @spxlsx.XlsxCalcEditOp::ClearCell(sheet_name~, coord~)
    SetFormula(sheet_name~, coord~, expr~, ..) =>
      @spxlsx.XlsxCalcEditOp::SetFormula(sheet_name~, coord~, expr~)
    InsertRows(sheet_name~, at~, count~) =>
      @spxlsx.XlsxCalcEditOp::InsertRows(sheet_name~, at~, count~)
    DeleteRows(sheet_name~, at~, count~) =>
      @spxlsx.XlsxCalcEditOp::DeleteRows(sheet_name~, at~, count~)
    MoveRows(sheet_name~, from~, count~, to~) =>
      @spxlsx.XlsxCalcEditOp::MoveRows(sheet_name~, from~, count~, to~)
    InsertCols(sheet_name~, at~, count~) =>
      @spxlsx.XlsxCalcEditOp::InsertCols(sheet_name~, at~, count~)
    DeleteCols(sheet_name~, at~, count~) =>
      @spxlsx.XlsxCalcEditOp::DeleteCols(sheet_name~, at~, count~)
    MoveCols(sheet_name~, from~, count~, to~) =>
      @spxlsx.XlsxCalcEditOp::MoveCols(sheet_name~, from~, count~, to~)
    AddSheet(name~, ..) => @spxlsx.XlsxCalcEditOp::AddSheet(name~)
    RenameSheet(old_name~, new_name~) =>
      @spxlsx.XlsxCalcEditOp::RenameSheet(old_name~, new_name~)
    CopySheet(src_name~, new_name~, ..) =>
      @spxlsx.XlsxCalcEditOp::CopySheet(src_name~, new_name~)
    DeleteSheet(name~) => @spxlsx.XlsxCalcEditOp::DeleteSheet(name~)
    MoveSheet(from_index~, to_index~) =>
      @spxlsx.XlsxCalcEditOp::MoveSheet(from_index~, to_index~)
    CopyRange(src_sheet~, src_range~, dst_sheet~, dst_top_left~) =>
      @spxlsx.XlsxCalcEditOp::CopyRange(
        src_sheet~,
        src_range~,
        dst_sheet~,
        dst_top_left~,
      )
    Batch(sheet_name~, ops~) => {
      let coords : Array[@store.CellCoord] = []
      for item in ops {
        coords.push(item.0)
      }
      @spxlsx.XlsxCalcEditOp::Batch(
        sheet_name~,
        coords=ReadOnlyArray::from_array(coords),
      )
    }
  }
}

///|
/// Return the number of formulas visited by the most recent structural edit in calculation mode.
pub fn XlsxSession::last_structural_visited_formulas(
  self : XlsxSession,
) -> Int32 {
  match self.calc_engine {
    Some(engine) => engine.last_structural_visited_formulas()
    None => 0
  }
}

///|
/// Return target-sheet, cross-sheet candidate, and rewritten formula counts from
/// the most recent structural edit in calculation mode.
pub fn XlsxSession::last_structural_metrics(
  self : XlsxSession,
) -> @formula.StructuralTransformMetrics? {
  match self.calc_engine {
    Some(engine) => Some(engine.last_structural_metrics())
    None => None
  }
}

///|
/// Enable reactive calculation mode without replacing `self.session`,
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
  let engine = @spxlsx.XlsxCalcEngine::hydrate(
    self.container,
    cur_state,
    mode~,
    from_baseline=!any_structural,
  )
  if self.editable_bytes == 0 {
    self.editable_bytes = self.container.bytes_read()
  }
  self.calc_engine = Some(engine)
  self.sync_coordinator()
}

///|
/// Return the active calculation mode, or `None` when running in lightweight mode.
pub fn XlsxSession::calc_mode(self : XlsxSession) -> @formula.CalcMode? {
  match self.calc_engine {
    Some(engine) => Some(engine.calc_mode())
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
  let prev_mode = engine.calc_mode()
  let outputs_changed = engine.set_calc_mode(mode)
  if mode != prev_mode {
    if outputs_changed {
      self.output_epoch += 1UL
    }
    self.sync_coordinator()
  }
}

///|
/// Recalculate all dirty formulas and chart series bindings explicitly.
pub fn XlsxSession::recalculate(
  self : XlsxSession,
) -> @formula.CalcStats raise @base.CoreError {
  let engine = self.require_calc_engine()
  let had_dirty_before = engine.has_dirty_outputs()
  let stats = engine.recalculate()
  let has_dirty_after = engine.has_dirty_outputs()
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
  engine.dirty_formula_coords(sheet_name)
}

///|
/// Return cached point values for `(chart_part, series_index)` from the calculation workbook.
pub fn XlsxSession::chart_series_values(
  self : XlsxSession,
  chart_part : String,
  series_index : Int32,
) -> ReadOnlyArray[@store.CellValue] raise @base.CoreError {
  let engine = self.require_calc_engine()
  engine.chart_series_values(chart_part, series_index)
}

///|
fn XlsxSession::calc_get_cell(
  self : XlsxSession,
  engine : @spxlsx.XlsxCalcEngine,
  sheet_name : String,
  coord : @store.CellCoord,
) -> CellSnapshot raise @base.CoreError {
  let (_, sheet) = self.ensure_sheet_loaded(sheet_name)
  let base_rec = sheet.cell(coord)
  let value = engine.cell_value(sheet.name, coord)
  let formula_expr = match engine.formula_text(sheet.name, coord) {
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
  engine : @spxlsx.XlsxCalcEngine,
  sheet_name : String,
  coord : @store.CellCoord,
  value : @store.CellValue,
  permissions : @base.PermissionSet,
  budget : @base.Budget?,
  cancel : @base.CancellationToken?,
) -> Unit raise @base.CoreError {
  if cancel is Some(tok) {
    tok.check()
  }
  permissions.require(
    @base.Permission::EditContent,
    detail="workbook cell edit requires EditContent permission",
  )
  self.prepare_for_edit(sheet_name)
  let (_, target_sheet) = self.ensure_sheet_loaded(sheet_name)
  let sname = target_sheet.name
  engine.check_unresolved_formula_guard(
    self.session.state(),
    sname,
    Some(coord),
  )
  match value {
    Number(n) => {
      ignore(
        self.session.set_cell_number(
          sname,
          coord,
          n,
          permissions~,
          budget?,
          cancel?,
          allow_derived_edit=true,
        ),
      )
      engine.prune_undo_from(self.session.undo_depth())
      engine.sync_set_number(sname, coord, n)
    }
    Text(s) => {
      ignore(
        self.session.set_cell_string(
          sname,
          coord,
          s,
          permissions~,
          budget?,
          cancel?,
          allow_derived_edit=true,
        ),
      )
      engine.prune_undo_from(self.session.undo_depth())
      engine.sync_set_string(sname, coord, s)
    }
    Bool(b) => {
      ignore(
        self.session.set_cell_bool(
          sname,
          coord,
          b,
          permissions~,
          budget?,
          cancel?,
          allow_derived_edit=true,
        ),
      )
      engine.prune_undo_from(self.session.undo_depth())
      engine.sync_set_bool(sname, coord, b)
    }
    Empty => {
      ignore(
        self.session.clear_cell(
          sname,
          coord,
          permissions~,
          budget?,
          cancel?,
          allow_derived_edit=true,
        ),
      )
      engine.prune_undo_from(self.session.undo_depth())
      engine.sync_clear_cell(sname, coord)
    }
    Error(_) =>
      raise @base.InvalidTarget(reason="cannot write error literal directly")
  }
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
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
) -> Unit raise @base.CoreError {
  let engine = self.require_calc_engine()
  if !@edit.is_valid_xml_1_0_text(formula_expr) {
    raise @base.InvalidTarget(
      reason="formula text contains invalid XML 1.0 characters or lone surrogate",
    )
  }
  let norm = @spxlsx.XlsxCalcEngine::validate_formula_expr(formula_expr)
  let coord = @store.CellCoord::parse_a1(a1_ref)
  if cancel is Some(tok) {
    tok.check()
  }
  permissions.require(
    @base.Permission::EditContent,
    detail="workbook cell edit requires EditContent permission",
  )
  let eff_budget = self.effective_budget(budget)
  self.prepare_for_edit(sheet_name)
  let (_, target_sheet) = self.ensure_sheet_loaded(sheet_name)
  let sname = target_sheet.name
  engine.check_unresolved_formula_guard(
    self.session.state(),
    sname,
    Some(coord),
  )
  ignore(
    self.session.set_cell_formula(
      sname,
      coord,
      norm,
      permissions~,
      budget?=eff_budget,
      cancel?,
    ),
  )
  engine.prune_undo_from(self.session.undo_depth())
  engine.sync_set_formula(sname, coord, norm)
  self.sync_coordinator()
}

///|
fn XlsxSession::calc_apply_undo(
  self : XlsxSession,
  engine : @spxlsx.XlsxCalcEngine,
  change : @edit.WorkbookChange,
) -> Unit raise @base.CoreError {
  engine.sync_undo(
    self.session.state(),
    map_edit_op_to_calc(change.op),
    prev_record=change.prev_record,
    deleted_cells=change.deleted_cells,
    prev_depth=self.session.undo_depth() + 1,
  )
}

///|
fn XlsxSession::calc_apply_redo(
  self : XlsxSession,
  engine : @spxlsx.XlsxCalcEngine,
  change : @edit.WorkbookChange,
) -> Unit raise @base.CoreError {
  engine.sync_redo(
    map_edit_op_to_calc(change.op),
    undo_depth=self.session.undo_depth(),
    state=self.session.state(),
  )
}

///|
fn XlsxSession::calc_save_bytes(
  self : XlsxSession,
  engine : @spxlsx.XlsxCalcEngine,
  cancel : @base.CancellationToken,
) -> (Bytes, @spxlsx.XlsxSaveMetrics) raise @base.CoreError {
  engine.save_with_calc(self.container, self.session.state(), cancel~)
}
