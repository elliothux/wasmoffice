///|
/// Thin structural row/column edit delegators for `XlsxSession`.
/// Pre-commit capacity checks and post-commit calculation sync live in
/// `@spxlsx.XlsxCalcEngine`.

///|
fn XlsxSession::apply_structural_edit(
  self : XlsxSession,
  sheet_name : String,
  axis_op : @store.SheetAxisOp,
  calc_op : @spxlsx.XlsxCalcStructuralOp,
  permissions : @base.PermissionSet,
  budget : @base.Budget?,
  cancel : @base.CancellationToken?,
) -> Unit raise @base.CoreError {
  self.ensure_open()
  if cancel is Some(tok) {
    tok.check()
  }
  permissions.require(
    @base.Permission::EditContent,
    detail="workbook structural edit requires EditContent permission",
  )
  let eff_budget = self.effective_budget(budget)
  self.prepare_for_edit(sheet_name)
  let (sheet_idx, target_sheet) = self.ensure_sheet_loaded(sheet_name)
  let sname = target_sheet.name
  self.container.check_structural_edit_policy(target_sheet, sheet_idx, axis_op)
  if self.calc_engine is Some(engine) {
    engine.check_unresolved_formula_guard(self.session.state(), sname, None)
    engine.check_structural_capacity(sname, calc_op)
    match calc_op {
      InsertRows(at~, count~) =>
        ignore(
          self.session.insert_rows(
            sname,
            at,
            count,
            permissions~,
            budget?=eff_budget,
            cancel?,
            allow_derived_edit=true,
          ),
        )
      DeleteRows(at~, count~) =>
        ignore(
          self.session.delete_rows(
            sname,
            at,
            count,
            permissions~,
            budget?=eff_budget,
            cancel?,
            allow_derived_edit=true,
          ),
        )
      MoveRows(from~, count~, to~) =>
        ignore(
          self.session.move_rows(
            sname,
            from,
            count,
            to,
            permissions~,
            budget?=eff_budget,
            cancel?,
            allow_derived_edit=true,
          ),
        )
      InsertCols(at~, count~) =>
        ignore(
          self.session.insert_cols(
            sname,
            at,
            count,
            permissions~,
            budget?=eff_budget,
            cancel?,
            allow_derived_edit=true,
          ),
        )
      DeleteCols(at~, count~) =>
        ignore(
          self.session.delete_cols(
            sname,
            at,
            count,
            permissions~,
            budget?=eff_budget,
            cancel?,
            allow_derived_edit=true,
          ),
        )
    }
    engine.sync_structural_transform(
      sname,
      calc_op,
      undo_depth=self.session.undo_depth(),
    )
  } else {
    match calc_op {
      InsertRows(at~, count~) =>
        ignore(
          self.session.insert_rows(
            sname,
            at,
            count,
            permissions~,
            budget?=eff_budget,
            cancel?,
          ),
        )
      DeleteRows(at~, count~) =>
        ignore(
          self.session.delete_rows(
            sname,
            at,
            count,
            permissions~,
            budget?=eff_budget,
            cancel?,
          ),
        )
      MoveRows(from~, count~, to~) =>
        ignore(
          self.session.move_rows(
            sname,
            from,
            count,
            to,
            permissions~,
            budget?=eff_budget,
            cancel?,
          ),
        )
      InsertCols(at~, count~) =>
        ignore(
          self.session.insert_cols(
            sname,
            at,
            count,
            permissions~,
            budget?=eff_budget,
            cancel?,
          ),
        )
      DeleteCols(at~, count~) =>
        ignore(
          self.session.delete_cols(
            sname,
            at,
            count,
            permissions~,
            budget?=eff_budget,
            cancel?,
          ),
        )
    }
  }
  self.sync_coordinator()
}

///|
/// Insert `count` blank rows at 1-based row `at`, shifting references and keeping single undo history.
pub fn XlsxSession::insert_rows(
  self : XlsxSession,
  sheet_name : String,
  at : Int32,
  count : Int32,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
) -> Unit raise @base.CoreError {
  self.apply_structural_edit(
    sheet_name,
    @store.SheetAxisOp::InsertRows(at~, count~),
    @spxlsx.XlsxCalcStructuralOp::InsertRows(at~, count~),
    permissions,
    budget,
    cancel,
  )
}

///|
/// Delete `count` rows starting at 1-based row `at`, shifting surviving rows and recording undo payload.
pub fn XlsxSession::delete_rows(
  self : XlsxSession,
  sheet_name : String,
  at : Int32,
  count : Int32,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
) -> Unit raise @base.CoreError {
  self.apply_structural_edit(
    sheet_name,
    @store.SheetAxisOp::DeleteRows(at~, count~),
    @spxlsx.XlsxCalcStructuralOp::DeleteRows(at~, count~),
    permissions,
    budget,
    cancel,
  )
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
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
) -> Unit raise @base.CoreError {
  self.apply_structural_edit(
    sheet_name,
    @store.SheetAxisOp::MoveRows(from~, count~, to~),
    @spxlsx.XlsxCalcStructuralOp::MoveRows(from~, count~, to~),
    permissions,
    budget,
    cancel,
  )
}

///|
/// Insert `count` blank columns at 1-based column `at`.
pub fn XlsxSession::insert_cols(
  self : XlsxSession,
  sheet_name : String,
  at : Int32,
  count : Int32,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
) -> Unit raise @base.CoreError {
  self.apply_structural_edit(
    sheet_name,
    @store.SheetAxisOp::InsertCols(at~, count~),
    @spxlsx.XlsxCalcStructuralOp::InsertCols(at~, count~),
    permissions,
    budget,
    cancel,
  )
}

///|
/// Delete `count` columns starting at 1-based column `at`.
pub fn XlsxSession::delete_cols(
  self : XlsxSession,
  sheet_name : String,
  at : Int32,
  count : Int32,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
) -> Unit raise @base.CoreError {
  self.apply_structural_edit(
    sheet_name,
    @store.SheetAxisOp::DeleteCols(at~, count~),
    @spxlsx.XlsxCalcStructuralOp::DeleteCols(at~, count~),
    permissions,
    budget,
    cancel,
  )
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
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
) -> Unit raise @base.CoreError {
  self.ensure_open()
  if cancel is Some(tok) {
    tok.check()
  }
  permissions.require(
    @base.Permission::EditContent,
    detail="workbook structural edit requires EditContent permission",
  )
  let eff_budget = self.effective_budget(budget)
  self.prepare_for_edit(sheet_name)
  let (sheet_idx, target_sheet) = self.ensure_sheet_loaded(sheet_name)
  let sname = target_sheet.name
  self.container.check_structural_edit_policy(
    target_sheet,
    sheet_idx,
    @store.SheetAxisOp::MoveCols(from~, count~, to~),
  )
  if self.calc_engine is Some(_) {
    raise @base.UnsupportedConstruct(
      reason="move_cols_calc_not_supported: calculation mode does not support move_cols on \{sname}",
    )
  }
  ignore(
    self.session.move_cols(
      sname,
      from,
      count,
      to,
      permissions~,
      budget?=eff_budget,
      cancel?,
    ),
  )
  self.sync_coordinator()
}
