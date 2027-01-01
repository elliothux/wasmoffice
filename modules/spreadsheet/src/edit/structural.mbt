///|
/// Reversible structural row/column editing helpers for `WorkbookSession`.

///|
fn is_structural_op(op : CellEditOp) -> Bool {
  match op {
    InsertRows(..)
    | DeleteRows(..)
    | MoveRows(..)
    | InsertCols(..)
    | DeleteCols(..)
    | MoveCols(..) => true
    _ => false
  }
}

///|
fn structural_op_sheet_name(op : CellEditOp) -> String {
  match op {
    InsertRows(sheet_name~, ..)
    | DeleteRows(sheet_name~, ..)
    | MoveRows(sheet_name~, ..)
    | InsertCols(sheet_name~, ..)
    | DeleteCols(sheet_name~, ..)
    | MoveCols(sheet_name~, ..) => sheet_name
    _ => ""
  }
}

///|
fn validate_structural_bounds(op : CellEditOp) -> Unit raise @base.CoreError {
  match op {
    InsertRows(at~, count~, ..) | DeleteRows(at~, count~, ..) =>
      if at < 1 ||
        at > @store.MAX_ROW ||
        count <= 0 ||
        count > @store.MAX_ROW - at + 1 {
        raise @base.InvalidTarget(
          reason="invalid structural edit bounds: at=\{at}, count=\{count}",
        )
      }
    InsertCols(at~, count~, ..) | DeleteCols(at~, count~, ..) =>
      if at < 1 ||
        at > @store.MAX_COL ||
        count <= 0 ||
        count > @store.MAX_COL - at + 1 {
        raise @base.InvalidTarget(
          reason="invalid structural edit bounds: at=\{at}, count=\{count}",
        )
      }
    MoveRows(from~, count~, to~, ..) =>
      if from < 1 ||
        from > @store.MAX_ROW ||
        to < 1 ||
        to > @store.MAX_ROW ||
        count <= 0 ||
        count > @store.MAX_ROW - from + 1 ||
        count > @store.MAX_ROW - to + 1 {
        raise @base.InvalidTarget(
          reason="invalid move_rows bounds: from=\{from}, count=\{count}, to=\{to}",
        )
      }
    MoveCols(from~, count~, to~, ..) =>
      if from < 1 ||
        from > @store.MAX_COL ||
        to < 1 ||
        to > @store.MAX_COL ||
        count <= 0 ||
        count > @store.MAX_COL - from + 1 ||
        count > @store.MAX_COL - to + 1 {
        raise @base.InvalidTarget(
          reason="invalid move_cols bounds: from=\{from}, count=\{count}, to=\{to}",
        )
      }
    _ => ()
  }
}

///|
fn check_structural_capacity(
  target_sheet : @store.SheetState,
  op : CellEditOp,
) -> Unit raise @base.CoreError {
  match op {
    InsertRows(at~, count~, ..) => {
      let eject_start = (@store.MAX_ROW - count + 1).max(at)
      if target_sheet.has_live_cell_in_rows(eject_start, @store.MAX_ROW) ||
        target_sheet.has_merge_in_rows(eject_start, @store.MAX_ROW) {
        raise @base.ResourceViolation(
          reason="sheet_capacity_overflow: inserting \{count} row(s) at \{at} on \{target_sheet.name} would eject non-empty data past row \{@store.MAX_ROW}",
          resource=None,
        )
      }
    }
    InsertCols(at~, count~, ..) => {
      let eject_start = (@store.MAX_COL - count + 1).max(at)
      if target_sheet.has_live_cell_in_cols(eject_start, @store.MAX_COL) ||
        target_sheet.has_merge_in_cols(eject_start, @store.MAX_COL) {
        raise @base.ResourceViolation(
          reason="sheet_capacity_overflow: inserting \{count} col(s) at \{at} on \{target_sheet.name} would eject non-empty data past col \{@store.MAX_COL}",
          resource=None,
        )
      }
    }
    _ => ()
  }
}

///|
fn encode_structural_digest(sheet_index : Int32, op : CellEditOp) -> String {
  match op {
    InsertRows(at~, count~, ..) => "s=\{sheet_index}|ins_r:\{at}:\{count}"
    DeleteRows(at~, count~, ..) => "s=\{sheet_index}|del_r:\{at}:\{count}"
    MoveRows(from~, count~, to~, ..) =>
      "s=\{sheet_index}|mov_r:\{from}:\{count}:\{to}"
    InsertCols(at~, count~, ..) => "s=\{sheet_index}|ins_c:\{at}:\{count}"
    DeleteCols(at~, count~, ..) => "s=\{sheet_index}|del_c:\{at}:\{count}"
    MoveCols(from~, count~, to~, ..) =>
      "s=\{sheet_index}|mov_c:\{from}:\{count}:\{to}"
    _ => "s=\{sheet_index}|noop"
  }
}

///|
fn ref_targets_sheet(
  r : @store.FormulaRef,
  formula_sheet : String,
  target_sheet : String,
) -> Bool {
  let ref_sheet = match r {
    Cell(sheet~, ..) => sheet
    Range(sheet~, ..) => sheet
    Cols(sheet~, ..) => sheet
    Rows(sheet~, ..) => sheet
  }
  let effective_sheet = match ref_sheet {
    Some(s) => s
    None => formula_sheet
  }
  @store.eq_sheet_name(effective_sheet, target_sheet)
}

///|
fn check_structural_guards(
  state : @store.WorkbookState,
  target_sheet : @store.SheetState,
) -> Unit raise @base.CoreError {
  let target_formulas = target_sheet.formulas()
  if !target_formulas.is_empty() {
    let first_a1 = target_formulas[0].0.to_a1()
    raise @base.ResourceViolation(
      reason="formula_recalc_not_delivered: cannot perform structural edit on \{target_sheet.name} containing formula at \{target_sheet.name}!\{first_a1}",
      resource=None,
    )
  }
  for i in 0..<state.sheet_count() {
    let sheet = state.sheet_at(i)
    if !sheet.is_loaded() || @store.eq_sheet_name(sheet.name, target_sheet.name) {
      continue
    }
    for pair in sheet.formulas() {
      let (fcoord, fc) = pair
      let mut hits = fc.conservative_volatile_or_unresolved
      if !hits {
        for r in fc.refs {
          if ref_targets_sheet(r, sheet.name, target_sheet.name) {
            hits = true
            break
          }
        }
      }
      if hits {
        raise @base.ResourceViolation(
          reason="formula_recalc_not_delivered: structural edit on \{target_sheet.name} is referenced by formula at \{sheet.name}!\{fcoord.to_a1()}",
          resource=None,
        )
      }
    }
  }
  for entry in state.derived_deps().entries {
    let mut hits = entry.conservative_unresolved ||
      @store.eq_sheet_name(entry.source_sheet, target_sheet.name)
    if !hits {
      for r in entry.refs {
        if ref_targets_sheet(r, entry.source_sheet, target_sheet.name) {
          hits = true
          break
        }
      }
    }
    if hits {
      match entry.kind {
        @store.DerivedDepKind::Formula(sheet~, coord=fcoord) =>
          raise @base.ResourceViolation(
            reason="formula_recalc_not_delivered: structural edit on \{target_sheet.name} affects formula at \{sheet}!\{fcoord.to_a1()}",
            resource=None,
          )
        @store.DerivedDepKind::Chart(part~, formula~) =>
          raise @base.ResourceViolation(
            reason="derived_cache_recalc_not_delivered: structural edit on \{target_sheet.name} affects chart \{part} (\{formula})",
            resource=None,
          )
        @store.DerivedDepKind::ExternalOrOpaqueDerived(part~, detail~) =>
          raise @base.ResourceViolation(
            reason="derived_cache_recalc_not_delivered: structural edit on \{target_sheet.name} affects derived part \{part} (\{detail})",
            resource=None,
          )
      }
    }
  }
}

///|
fn apply_structural_edit_detailed(
  state : @store.WorkbookState,
  op : CellEditOp,
  permissions : @base.PermissionSet,
  allow_derived_edit : Bool,
) -> EditCommitDetail raise @base.CoreError {
  permissions.require(
    @base.Permission::EditContent,
    detail="workbook structural edit requires EditContent permission",
  )
  validate_structural_bounds(op)
  let sheet_name = structural_op_sheet_name(op)
  guard state.find_sheet(sheet_name) is Some((sheet_idx, target_sheet)) else {
    raise @base.InvalidTarget(reason="worksheet not found: \{sheet_name}")
  }
  guard target_sheet.is_loaded() else {
    raise @base.InvalidTarget(
      reason="worksheet not loaded before edit: \{target_sheet.name}",
    )
  }
  guard !state.signed else {
    raise @base.ResourceViolation(
      reason="signed workbook cannot be edited without breaking digital signatures",
      resource=None,
    )
  }
  guard !target_sheet.is_protected() else {
    raise @base.ResourceViolation(
      reason="protected sheet: cannot perform structural edit on \{target_sheet.name}",
      resource=None,
    )
  }
  if !allow_derived_edit {
    check_structural_guards(state, target_sheet)
  }
  check_structural_capacity(target_sheet, op)
  let empty_deleted : ReadOnlyArray[@store.CellRecord] = ReadOnlyArray::from_array([],
  )
  let (next_sheet, deleted_cells) = match op {
    InsertRows(at~, count~, ..) =>
      (target_sheet.with_insert_rows(at, count), empty_deleted)
    DeleteRows(at~, count~, ..) => target_sheet.with_delete_rows(at, count)
    MoveRows(from~, count~, to~, ..) =>
      (target_sheet.with_move_rows(from, count, to), empty_deleted)
    InsertCols(at~, count~, ..) =>
      (target_sheet.with_insert_cols(at, count), empty_deleted)
    DeleteCols(at~, count~, ..) => target_sheet.with_delete_cols(at, count)
    MoveCols(from~, count~, to~, ..) =>
      (target_sheet.with_move_cols(from, count, to), empty_deleted)
    _ => (target_sheet, empty_deleted)
  }
  let next_state = state.with_sheet_at(sheet_idx, next_sheet)
  EditCommitDetail::{
    next_state,
    sheet_index: sheet_idx,
    coord: @store.CellCoord::new(row=1, col=1),
    prev_style: None,
    prev_record: None,
    deleted_cells,
    is_new_cell: false,
  }
}

///|
/// Commit a reversible row insertion on `sheet_name`.
pub fn WorkbookSession::insert_rows(
  self : WorkbookSession,
  sheet_name : String,
  at : Int32,
  count : Int32,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
  allow_derived_edit~ : Bool = false,
) -> @store.WorkbookState raise @base.CoreError {
  self.apply_edit(
    InsertRows(sheet_name~, at~, count~),
    permissions~,
    budget?,
    cancel?,
    allow_derived_edit~,
  )
}

///|
/// Commit a reversible row deletion on `sheet_name`, recording deleted records in `WorkbookChange`.
pub fn WorkbookSession::delete_rows(
  self : WorkbookSession,
  sheet_name : String,
  at : Int32,
  count : Int32,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
  allow_derived_edit~ : Bool = false,
) -> @store.WorkbookState raise @base.CoreError {
  self.apply_edit(
    DeleteRows(sheet_name~, at~, count~),
    permissions~,
    budget?,
    cancel?,
    allow_derived_edit~,
  )
}

///|
/// Commit a reversible row move on `sheet_name`.
pub fn WorkbookSession::move_rows(
  self : WorkbookSession,
  sheet_name : String,
  from : Int32,
  count : Int32,
  to : Int32,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
  allow_derived_edit~ : Bool = false,
) -> @store.WorkbookState raise @base.CoreError {
  self.apply_edit(
    MoveRows(sheet_name~, from~, count~, to~),
    permissions~,
    budget?,
    cancel?,
    allow_derived_edit~,
  )
}

///|
/// Commit a reversible column insertion on `sheet_name`.
pub fn WorkbookSession::insert_cols(
  self : WorkbookSession,
  sheet_name : String,
  at : Int32,
  count : Int32,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
  allow_derived_edit~ : Bool = false,
) -> @store.WorkbookState raise @base.CoreError {
  self.apply_edit(
    InsertCols(sheet_name~, at~, count~),
    permissions~,
    budget?,
    cancel?,
    allow_derived_edit~,
  )
}

///|
/// Commit a reversible column deletion on `sheet_name`, recording deleted records in `WorkbookChange`.
pub fn WorkbookSession::delete_cols(
  self : WorkbookSession,
  sheet_name : String,
  at : Int32,
  count : Int32,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
  allow_derived_edit~ : Bool = false,
) -> @store.WorkbookState raise @base.CoreError {
  self.apply_edit(
    DeleteCols(sheet_name~, at~, count~),
    permissions~,
    budget?,
    cancel?,
    allow_derived_edit~,
  )
}

///|
/// Commit a reversible column move on `sheet_name`.
pub fn WorkbookSession::move_cols(
  self : WorkbookSession,
  sheet_name : String,
  from : Int32,
  count : Int32,
  to : Int32,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
  allow_derived_edit~ : Bool = false,
) -> @store.WorkbookState raise @base.CoreError {
  self.apply_edit(
    MoveCols(sheet_name~, from~, count~, to~),
    permissions~,
    budget?,
    cancel?,
    allow_derived_edit~,
  )
}
