///|
/// Structural row/column edit entry points for `XlsxSession`, enforcing
/// P0-01 capacity/bounds checks and P0-02 allowlist policy pre-commit.

///|
fn check_calc_structural_capacity(
  engine : CalcEngineState,
  sname : String,
  is_row : Bool,
  at : Int32,
  count : Int32,
) -> Unit raise @base.CoreError {
  let limit = if is_row { @store.MAX_ROW } else { @store.MAX_COL }
  if at < 1 || at > limit || count <= 0 || count > limit - at + 1 {
    raise @base.InvalidTarget(
      reason="invalid structural edit bounds: at=\{at}, count=\{count}",
    )
  }
  let eject_start = (limit - count + 1).max(at)
  let calc_wb = engine.hydrated.workbook
  let grid_overflow = match calc_wb.sheet_grid(sname) {
    Some(g) =>
      if is_row {
        @store.LiveSpanCursor::has_any_in_range(
          g,
          eject_start,
          1,
          g.row_axis.len(),
          g.col_axis.len(),
        )
      } else {
        @store.LiveSpanCursor::has_any_in_range(
          g,
          1,
          eject_start,
          g.row_axis.len(),
          g.col_axis.len(),
        )
      }
    None => false
  }
  let chart_overflow = if is_row {
    calc_wb.has_chart_binding_in_rows(sname, eject_start, limit)
  } else {
    calc_wb.has_chart_binding_in_cols(sname, eject_start, limit)
  }
  if grid_overflow || chart_overflow {
    let axis = if is_row { "row" } else { "col" }
    raise @base.ResourceViolation(
      reason="sheet_capacity_overflow: inserting \{count} \{axis}(s) at \{at} on \{sname} would eject non-empty data past \{axis} \{limit}",
      resource=None,
    )
  }
}

///|
/// Insert `count` blank rows at 1-based row `at`, shifting references and keeping single undo history.
pub fn XlsxSession::insert_rows(
  self : XlsxSession,
  sheet_name : String,
  at : Int32,
  count : Int32,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  cancel? : @base.CancellationToken,
) -> Unit raise @base.CoreError {
  self.ensure_open()
  self.prepare_for_edit(sheet_name)
  let (sheet_idx, target_sheet) = self.ensure_sheet_loaded(sheet_name)
  let sname = target_sheet.name
  self.container.check_structural_edit_policy(
    target_sheet,
    sheet_idx,
    @store.SheetAxisOp::InsertRows(at~, count~),
  )
  if self.calc_engine is Some(engine) {
    self.check_unresolved_formula_guard(engine, sname, None)
    check_calc_structural_capacity(engine, sname, true, at, count)
    ignore(
      self.session.insert_rows(
        sname,
        at,
        count,
        permissions~,
        cancel?,
        allow_derived_edit=true,
      ),
    )
    let delta = engine.hydrated.workbook.insert_rows_with_delta(
      sname, at, count,
    )
    engine.struct_undo_deltas[self.session.undo_depth()] = delta
    engine.record_last_eval_outputs()
  } else {
    ignore(self.session.insert_rows(sname, at, count, permissions~, cancel?))
  }
  self.sync_coordinator()
}

///|
/// Delete `count` rows starting at 1-based row `at`, shifting surviving rows and recording undo payload.
pub fn XlsxSession::delete_rows(
  self : XlsxSession,
  sheet_name : String,
  at : Int32,
  count : Int32,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  cancel? : @base.CancellationToken,
) -> Unit raise @base.CoreError {
  self.ensure_open()
  self.prepare_for_edit(sheet_name)
  let (sheet_idx, target_sheet) = self.ensure_sheet_loaded(sheet_name)
  let sname = target_sheet.name
  self.container.check_structural_edit_policy(
    target_sheet,
    sheet_idx,
    @store.SheetAxisOp::DeleteRows(at~, count~),
  )
  if self.calc_engine is Some(engine) {
    self.check_unresolved_formula_guard(engine, sname, None)
    ignore(
      self.session.delete_rows(
        sname,
        at,
        count,
        permissions~,
        cancel?,
        allow_derived_edit=true,
      ),
    )
    let delta = engine.hydrated.workbook.delete_rows_with_delta(
      sname, at, count,
    )
    engine.struct_undo_deltas[self.session.undo_depth()] = delta
    engine.record_last_eval_outputs()
  } else {
    ignore(self.session.delete_rows(sname, at, count, permissions~, cancel?))
  }
  self.sync_coordinator()
}

///|
/// Move `count` rows starting at `from` so the block begins at `to`.
pub fn XlsxSession::move_rows(
  self : XlsxSession,
  sheet_name : String,
  from : Int32,
  count : Int32,
  to : Int32,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  cancel? : @base.CancellationToken,
) -> Unit raise @base.CoreError {
  self.ensure_open()
  self.prepare_for_edit(sheet_name)
  let (sheet_idx, target_sheet) = self.ensure_sheet_loaded(sheet_name)
  let sname = target_sheet.name
  self.container.check_structural_edit_policy(
    target_sheet,
    sheet_idx,
    @store.SheetAxisOp::MoveRows(from~, count~, to~),
  )
  if self.calc_engine is Some(engine) {
    self.check_unresolved_formula_guard(engine, sname, None)
    ignore(
      self.session.move_rows(
        sname,
        from,
        count,
        to,
        permissions~,
        cancel?,
        allow_derived_edit=true,
      ),
    )
    let delta = engine.hydrated.workbook.move_rows_with_delta(
      sname, from, count, to,
    )
    engine.struct_undo_deltas[self.session.undo_depth()] = delta
    engine.record_last_eval_outputs()
  } else {
    ignore(
      self.session.move_rows(sname, from, count, to, permissions~, cancel?),
    )
  }
  self.sync_coordinator()
}

///|
/// Insert `count` blank columns at 1-based column `at`.
pub fn XlsxSession::insert_cols(
  self : XlsxSession,
  sheet_name : String,
  at : Int32,
  count : Int32,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  cancel? : @base.CancellationToken,
) -> Unit raise @base.CoreError {
  self.ensure_open()
  self.prepare_for_edit(sheet_name)
  let (sheet_idx, target_sheet) = self.ensure_sheet_loaded(sheet_name)
  let sname = target_sheet.name
  self.container.check_structural_edit_policy(
    target_sheet,
    sheet_idx,
    @store.SheetAxisOp::InsertCols(at~, count~),
  )
  if self.calc_engine is Some(engine) {
    self.check_unresolved_formula_guard(engine, sname, None)
    check_calc_structural_capacity(engine, sname, false, at, count)
    ignore(
      self.session.insert_cols(
        sname,
        at,
        count,
        permissions~,
        cancel?,
        allow_derived_edit=true,
      ),
    )
    let delta = engine.hydrated.workbook.insert_cols_with_delta(
      sname, at, count,
    )
    engine.struct_undo_deltas[self.session.undo_depth()] = delta
    engine.record_last_eval_outputs()
  } else {
    ignore(self.session.insert_cols(sname, at, count, permissions~, cancel?))
  }
  self.sync_coordinator()
}

///|
/// Delete `count` columns starting at 1-based column `at`.
pub fn XlsxSession::delete_cols(
  self : XlsxSession,
  sheet_name : String,
  at : Int32,
  count : Int32,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  cancel? : @base.CancellationToken,
) -> Unit raise @base.CoreError {
  self.ensure_open()
  self.prepare_for_edit(sheet_name)
  let (sheet_idx, target_sheet) = self.ensure_sheet_loaded(sheet_name)
  let sname = target_sheet.name
  self.container.check_structural_edit_policy(
    target_sheet,
    sheet_idx,
    @store.SheetAxisOp::DeleteCols(at~, count~),
  )
  if self.calc_engine is Some(engine) {
    self.check_unresolved_formula_guard(engine, sname, None)
    ignore(
      self.session.delete_cols(
        sname,
        at,
        count,
        permissions~,
        cancel?,
        allow_derived_edit=true,
      ),
    )
    let delta = engine.hydrated.workbook.delete_cols_with_delta(
      sname, at, count,
    )
    engine.struct_undo_deltas[self.session.undo_depth()] = delta
    engine.record_last_eval_outputs()
  } else {
    ignore(self.session.delete_cols(sname, at, count, permissions~, cancel?))
  }
  self.sync_coordinator()
}

///|
/// Move `count` columns starting at `from` so the block begins at `to`.
/// Rejected pre-commit in calculation mode because `CalcWorkbook` does not expose `move_cols`.
pub fn XlsxSession::move_cols(
  self : XlsxSession,
  sheet_name : String,
  from : Int32,
  count : Int32,
  to : Int32,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  cancel? : @base.CancellationToken,
) -> Unit raise @base.CoreError {
  self.ensure_open()
  self.prepare_for_edit(sheet_name)
  let (sheet_idx, target_sheet) = self.ensure_sheet_loaded(sheet_name)
  let sname = target_sheet.name
  self.container.check_structural_edit_policy(
    target_sheet,
    sheet_idx,
    @store.SheetAxisOp::MoveCols(from~, count~, to~),
  )
  if self.calc_engine is Some(_) {
    raise @base.ResourceViolation(
      reason="move_cols_calc_not_supported: calculation mode does not support move_cols on \{sname}",
      resource=None,
    )
  }
  ignore(self.session.move_cols(sname, from, count, to, permissions~, cancel?))
  self.sync_coordinator()
}
