///|
/// Structural capacity guards, targeted structural transform sync, and inverse
/// undo/redo delta replay for `XlsxCalcEngine`.

///|
/// Return the number of formulas visited by the most recent structural transform.
pub fn XlsxCalcEngine::last_structural_visited_formulas(
  self : XlsxCalcEngine,
) -> Int32 {
  self.hydrated.workbook.last_structural_visited_formulas()
}

///|
/// Return target-sheet, cross-sheet candidate, and rewritten formula counts from
/// the most recent structural transform.
pub fn XlsxCalcEngine::last_structural_metrics(
  self : XlsxCalcEngine,
) -> @formula.StructuralTransformMetrics {
  self.hydrated.workbook.last_structural_metrics()
}

///|
fn XlsxCalcEngine::check_insert_capacity(
  self : XlsxCalcEngine,
  sheet_name : String,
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
  let calc_wb = self.hydrated.workbook
  let grid_overflow = match calc_wb.sheet_grid(sheet_name) {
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
    calc_wb.has_chart_binding_in_rows(sheet_name, eject_start, limit)
  } else {
    calc_wb.has_chart_binding_in_cols(sheet_name, eject_start, limit)
  }
  if grid_overflow || chart_overflow {
    let axis = if is_row { "row" } else { "col" }
    raise @base.ResourceViolation(
      reason="sheet_capacity_overflow: inserting \{count} \{axis}(s) at \{at} on \{sheet_name} would eject non-empty data past \{axis} \{limit}",
      resource=None,
    )
  }
}

///|
/// Verify sheet bounds and capacity before committing a structural operation.
pub fn XlsxCalcEngine::check_structural_capacity(
  self : XlsxCalcEngine,
  sheet_name : String,
  op : XlsxCalcStructuralOp,
) -> Unit raise @base.CoreError {
  match op {
    InsertRows(at~, count~) =>
      self.check_insert_capacity(sheet_name, true, at, count)
    InsertCols(at~, count~) =>
      self.check_insert_capacity(sheet_name, false, at, count)
    DeleteRows(..) | MoveRows(..) | DeleteCols(..) => ()
  }
}

///|
/// Apply a structural row/column transform to the calculation workbook and record
/// its targeted inverse delta at `undo_depth`.
pub fn XlsxCalcEngine::sync_structural_transform(
  self : XlsxCalcEngine,
  sheet_name : String,
  op : XlsxCalcStructuralOp,
  undo_depth~ : Int32,
) -> Unit {
  self.prune_undo_from(undo_depth)
  let calc_wb = self.hydrated.workbook
  let delta = match op {
    InsertRows(at~, count~) =>
      calc_wb.insert_rows_with_delta(sheet_name, at, count)
    DeleteRows(at~, count~) =>
      calc_wb.delete_rows_with_delta(sheet_name, at, count)
    MoveRows(from~, count~, to~) =>
      calc_wb.move_rows_with_delta(sheet_name, from, count, to)
    InsertCols(at~, count~) =>
      calc_wb.insert_cols_with_delta(sheet_name, at, count)
    DeleteCols(at~, count~) =>
      calc_wb.delete_cols_with_delta(sheet_name, at, count)
  }
  self.struct_undo_deltas[undo_depth] = delta
  self.record_last_eval_outputs()
}

///|
fn XlsxCalcEngine::restore_struct_undo_delta(
  self : XlsxCalcEngine,
  state : @store.WorkbookState,
  prev_depth : Int32,
) -> Unit {
  let calc_wb = self.hydrated.workbook
  guard self.struct_undo_deltas.get(prev_depth) is Some(delta) else { return }
  self.struct_undo_deltas.remove(prev_depth)
  for item in delta.affected_formulas {
    let is_init_ext = self.is_initial_external_formula(item.0, item.1, item.2)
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
  calc_wb.restore_defined_names(delta.affected_defined_names)
  calc_wb.restore_chart_bindings(delta.affected_charts)
}

///|
/// Undo `op` on the calculation workbook using `prev_record`, `deleted_cells`,
/// and the targeted structural undo delta stored at `prev_depth`.
pub fn XlsxCalcEngine::sync_undo(
  self : XlsxCalcEngine,
  state : @store.WorkbookState,
  op : XlsxCalcEditOp,
  prev_record~ : @store.CellRecord?,
  deleted_cells~ : ReadOnlyArray[@store.CellRecord],
  prev_depth~ : Int32,
) -> Unit {
  let calc_wb = self.hydrated.workbook
  match op {
    SetNumber(sheet_name~, coord~, ..)
    | SetString(sheet_name~, coord~, ..)
    | SetBool(sheet_name~, coord~, ..)
    | ClearCell(sheet_name~, coord~)
    | SetFormula(sheet_name~, coord~, ..) =>
      self.apply_prev_record_to_calc(sheet_name, coord, prev_record)
    InsertRows(sheet_name~, at~, count~) => {
      calc_wb.delete_rows(sheet_name, at, count)
      self.restore_struct_undo_delta(state, prev_depth)
      self.record_last_eval_outputs()
    }
    DeleteRows(sheet_name~, at~, count~) => {
      calc_wb.insert_rows(sheet_name, at, count)
      for rec in deleted_cells {
        self.apply_prev_record_to_calc(sheet_name, rec.coord, Some(rec))
      }
      self.restore_struct_undo_delta(state, prev_depth)
      self.record_last_eval_outputs()
    }
    MoveRows(sheet_name~, from~, count~, to~) => {
      calc_wb.move_rows(sheet_name, to, count, from)
      self.restore_struct_undo_delta(state, prev_depth)
      self.record_last_eval_outputs()
    }
    InsertCols(sheet_name~, at~, count~) => {
      calc_wb.delete_cols(sheet_name, at, count)
      self.restore_struct_undo_delta(state, prev_depth)
      self.record_last_eval_outputs()
    }
    DeleteCols(sheet_name~, at~, count~) => {
      calc_wb.insert_cols(sheet_name, at, count)
      for rec in deleted_cells {
        self.apply_prev_record_to_calc(sheet_name, rec.coord, Some(rec))
      }
      self.restore_struct_undo_delta(state, prev_depth)
      self.record_last_eval_outputs()
    }
    MoveCols(..) => ()
    AddSheet(..)
    | RenameSheet(..)
    | CopySheet(..)
    | DeleteSheet(..)
    | MoveSheet(..) => self.restore_undo_snapshot(prev_depth)
    CopyRange(..) | Batch(..) => self.restore_cell_undo_delta(prev_depth)
  }
}

///|
/// Redo `op` on the calculation workbook, reusing the exact commit delta paths
/// and recording any new structural undo delta at `undo_depth`.
pub fn XlsxCalcEngine::sync_redo(
  self : XlsxCalcEngine,
  op : XlsxCalcEditOp,
  undo_depth~ : Int32,
  state? : @store.WorkbookState,
) -> Unit {
  match op {
    SetNumber(sheet_name~, coord~, value~) =>
      self.sync_set_number(sheet_name, coord, value)
    SetString(sheet_name~, coord~, value~) =>
      self.sync_set_string(sheet_name, coord, value)
    SetBool(sheet_name~, coord~, value~) =>
      self.sync_set_bool(sheet_name, coord, value)
    ClearCell(sheet_name~, coord~) => self.sync_clear_cell(sheet_name, coord)
    SetFormula(sheet_name~, coord~, expr~) =>
      self.sync_set_formula(sheet_name, coord, expr)
    InsertRows(sheet_name~, at~, count~) =>
      self.sync_structural_transform(
        sheet_name,
        XlsxCalcStructuralOp::InsertRows(at~, count~),
        undo_depth~,
      )
    DeleteRows(sheet_name~, at~, count~) =>
      self.sync_structural_transform(
        sheet_name,
        XlsxCalcStructuralOp::DeleteRows(at~, count~),
        undo_depth~,
      )
    MoveRows(sheet_name~, from~, count~, to~) =>
      self.sync_structural_transform(
        sheet_name,
        XlsxCalcStructuralOp::MoveRows(from~, count~, to~),
        undo_depth~,
      )
    InsertCols(sheet_name~, at~, count~) =>
      self.sync_structural_transform(
        sheet_name,
        XlsxCalcStructuralOp::InsertCols(at~, count~),
        undo_depth~,
      )
    DeleteCols(sheet_name~, at~, count~) =>
      self.sync_structural_transform(
        sheet_name,
        XlsxCalcStructuralOp::DeleteCols(at~, count~),
        undo_depth~,
      )
    MoveCols(..) => ()
    AddSheet(name~) => self.sync_add_sheet(name, undo_depth~)
    RenameSheet(old_name~, new_name~) =>
      self.sync_rename_sheet(old_name, new_name, undo_depth~)
    CopySheet(src_name~, new_name~) =>
      self.sync_copy_sheet(src_name, new_name, undo_depth~)
    DeleteSheet(name~) => self.sync_delete_sheet(name, undo_depth~)
    MoveSheet(from_index~, to_index~) =>
      self.sync_move_sheet(from_index, to_index, undo_depth~)
    CopyRange(src_sheet~, src_range~, dst_sheet~, dst_top_left~) =>
      if state is Some(st) {
        self.sync_copy_range(
          src_sheet,
          src_range,
          dst_sheet,
          dst_top_left,
          st,
          undo_depth~,
        )
      }
    Batch(sheet_name~, coords~) =>
      if state is Some(st) {
        self.sync_batch_from_state(sheet_name, coords, st, undo_depth~)
      }
  }
}
