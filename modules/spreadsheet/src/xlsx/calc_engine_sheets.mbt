///|
/// Worksheet management, `copy_range`, atomic batch sync, and undo/redo
/// snapshot restoration for `XlsxCalcEngine`.

///|
priv struct CalcPendingSnapshot {
  calc_snap : @formula.CalcWorkbookSnapshot
  pending_values : Map[(String, @store.CellCoord), @store.CellValue]
  pending_formulas : Map[(String, @store.CellCoord), String?]
  pending_extra_coords : Map[(String, @store.CellCoord), Bool]
  pending_spill_rects : Map[(String, Int32, Int32, Int32, Int32), Bool]
}

///|
priv struct CalcCellUndoEntry {
  sheet_name : String
  coord : @store.CellCoord
  prev_calc_formula : String?
  prev_calc_value : @store.CellValue
  prev_is_init_ext : Bool
  prev_pending_value : @store.CellValue?
  prev_pending_formula : String??
  prev_pending_extra : Bool
}

///|
fn prune_pending_snaps_from(
  map : Map[Int32, CalcPendingSnapshot],
  min_depth : Int32,
) -> Unit {
  let drop : Array[Int32] = []
  map.each((k, _) => if k >= min_depth { drop.push(k) })
  for k in drop {
    map.remove(k)
  }
}

///|
fn prune_cell_deltas_from(
  map : Map[Int32, Array[CalcCellUndoEntry]],
  min_depth : Int32,
) -> Unit {
  let drop : Array[Int32] = []
  map.each((k, _) => if k >= min_depth { drop.push(k) })
  for k in drop {
    map.remove(k)
  }
}

///|
fn prune_struct_deltas_from(
  map : Map[Int32, @formula.AxisTransformUndoDelta],
  min_depth : Int32,
) -> Unit {
  let drop : Array[Int32] = []
  map.each((k, _) => if k >= min_depth { drop.push(k) })
  for k in drop {
    map.remove(k)
  }
}

///|
fn XlsxCalcEngine::capture_cell_undo_entry(
  self : XlsxCalcEngine,
  sheet_name : String,
  coord : @store.CellCoord,
) -> CalcCellUndoEntry {
  let calc_wb = self.hydrated.workbook
  let key = (sheet_name, coord)
  let prev_is_spill = calc_wb.is_spill_derived_cell(sheet_name, coord)
  let prev_calc_formula = if prev_is_spill {
    None
  } else {
    calc_wb.get_formula_text(sheet_name, coord)
  }
  let prev_calc_value = if prev_is_spill {
    @store.CellValue::Empty
  } else {
    calc_wb.get_value(sheet_name, coord)
  }
  let prev_is_init_ext = match prev_calc_formula {
    Some(expr) => self.is_initial_external_formula(sheet_name, coord, expr)
    None => false
  }
  CalcCellUndoEntry::{
    sheet_name,
    coord,
    prev_calc_formula,
    prev_calc_value,
    prev_is_init_ext,
    prev_pending_value: self.pending_values.get(key),
    prev_pending_formula: self.pending_formulas.get(key),
    prev_pending_extra: self.pending_extra_coords.contains(key),
  }
}

///|
fn XlsxCalcEngine::restore_cell_undo_delta(
  self : XlsxCalcEngine,
  prev_depth : Int32,
) -> Unit {
  guard self.cell_undo_deltas.get(prev_depth) is Some(entries) else { return }
  self.cell_undo_deltas.remove(prev_depth)
  let saved_mode = self.calc_mode()
  let calc_wb = self.hydrated.workbook
  if saved_mode == @formula.CalcMode::Automatic {
    calc_wb.set_calc_mode(@formula.CalcMode::Manual)
  }
  for i = entries.length() - 1; i >= 0; i = i - 1 {
    let entry = entries[i]
    let key = (entry.sheet_name, entry.coord)
    self.record_spill_footprint(entry.sheet_name, entry.coord)
    match entry.prev_calc_formula {
      Some(expr) =>
        ignore(
          calc_wb.apply_formula_delta(
            entry.sheet_name,
            entry.coord,
            Some(expr),
            initial_cached_value=entry.prev_calc_value,
            is_initial_from_file=entry.prev_is_init_ext,
          ),
        )
      None =>
        calc_wb.apply_value_delta(
          entry.sheet_name,
          entry.coord,
          entry.prev_calc_value,
        )
    }
    match entry.prev_pending_value {
      Some(v) => self.pending_values[key] = v
      None => self.pending_values.remove(key)
    }
    match entry.prev_pending_formula {
      Some(opt) => self.pending_formulas[key] = opt
      None => self.pending_formulas.remove(key)
    }
    if entry.prev_pending_extra {
      self.pending_extra_coords[key] = true
    } else {
      self.pending_extra_coords.remove(key)
    }
    self.record_spill_footprint(entry.sheet_name, entry.coord)
  }
  if saved_mode == @formula.CalcMode::Automatic {
    calc_wb.set_calc_mode(@formula.CalcMode::Automatic)
  }
  self.record_last_eval_outputs()
}

///|
fn clone_pending_values(
  src : Map[(String, @store.CellCoord), @store.CellValue],
) -> Map[(String, @store.CellCoord), @store.CellValue] {
  let out : Map[(String, @store.CellCoord), @store.CellValue] = Map([])
  src.each((k, v) => out[k] = v)
  out
}

///|
fn clone_pending_formulas(
  src : Map[(String, @store.CellCoord), String?],
) -> Map[(String, @store.CellCoord), String?] {
  let out : Map[(String, @store.CellCoord), String?] = Map([])
  src.each((k, v) => out[k] = v)
  out
}

///|
fn clone_pending_extra(
  src : Map[(String, @store.CellCoord), Bool],
) -> Map[(String, @store.CellCoord), Bool] {
  let out : Map[(String, @store.CellCoord), Bool] = Map([])
  src.each((k, v) => out[k] = v)
  out
}

///|
fn clone_pending_spills(
  src : Map[(String, Int32, Int32, Int32, Int32), Bool],
) -> Map[(String, Int32, Int32, Int32, Int32), Bool] {
  let out : Map[(String, Int32, Int32, Int32, Int32), Bool] = Map([])
  src.each((k, v) => out[k] = v)
  out
}

///|
fn XlsxCalcEngine::capture_undo_snapshot(
  self : XlsxCalcEngine,
  undo_depth : Int32,
) -> Unit {
  self.prune_undo_from(undo_depth)
  self.sheet_undo_snaps[undo_depth] = CalcPendingSnapshot::{
    calc_snap: self.hydrated.workbook.snapshot(),
    pending_values: clone_pending_values(self.pending_values),
    pending_formulas: clone_pending_formulas(self.pending_formulas),
    pending_extra_coords: clone_pending_extra(self.pending_extra_coords),
    pending_spill_rects: clone_pending_spills(self.pending_spill_rects),
  }
}

///|
fn XlsxCalcEngine::restore_undo_snapshot(
  self : XlsxCalcEngine,
  prev_depth : Int32,
) -> Unit {
  guard self.sheet_undo_snaps.get(prev_depth) is Some(snap) else { return }
  self.sheet_undo_snaps.remove(prev_depth)
  self.hydrated.workbook.restore(snap.calc_snap)
  self.pending_values.clear()
  snap.pending_values.each((k, v) => self.pending_values[k] = v)
  self.pending_formulas.clear()
  snap.pending_formulas.each((k, v) => self.pending_formulas[k] = v)
  self.pending_extra_coords.clear()
  snap.pending_extra_coords.each((k, v) => self.pending_extra_coords[k] = v)
  self.pending_spill_rects.clear()
  snap.pending_spill_rects.each((k, v) => self.pending_spill_rects[k] = v)
}

///|
fn rekey_map_values_sheet(
  src : Map[(String, @store.CellCoord), @store.CellValue],
  old_name : String,
  new_name : String?,
) -> Unit {
  let staged : Array[((String, @store.CellCoord), @store.CellValue)] = []
  let remove : Array[(String, @store.CellCoord)] = []
  src.each((k, v) => {
    if @store.eq_sheet_name(k.0, old_name) {
      remove.push(k)
      if new_name is Some(target) {
        staged.push(((target, k.1), v))
      }
    }
  })
  for k in remove {
    src.remove(k)
  }
  for pair in staged {
    src[pair.0] = pair.1
  }
}

///|
fn rekey_map_formulas_sheet(
  src : Map[(String, @store.CellCoord), String?],
  old_name : String,
  new_name : String?,
) -> Unit {
  let staged : Array[((String, @store.CellCoord), String?)] = []
  let remove : Array[(String, @store.CellCoord)] = []
  src.each((k, v) => {
    if @store.eq_sheet_name(k.0, old_name) {
      remove.push(k)
      if new_name is Some(target) {
        staged.push(((target, k.1), v))
      }
    }
  })
  for k in remove {
    src.remove(k)
  }
  for pair in staged {
    src[pair.0] = pair.1
  }
}

///|
fn rekey_map_extra_sheet(
  src : Map[(String, @store.CellCoord), Bool],
  old_name : String,
  new_name : String?,
) -> Unit {
  let staged : Array[(String, @store.CellCoord)] = []
  let remove : Array[(String, @store.CellCoord)] = []
  src.each((k, _) => {
    if @store.eq_sheet_name(k.0, old_name) {
      remove.push(k)
      if new_name is Some(target) {
        staged.push((target, k.1))
      }
    }
  })
  for k in remove {
    src.remove(k)
  }
  for k in staged {
    src[k] = true
  }
}

///|
fn rekey_map_spills_sheet(
  src : Map[(String, Int32, Int32, Int32, Int32), Bool],
  old_name : String,
  new_name : String?,
) -> Unit {
  let staged : Array[(String, Int32, Int32, Int32, Int32)] = []
  let remove : Array[(String, Int32, Int32, Int32, Int32)] = []
  src.each((k, _) => {
    if @store.eq_sheet_name(k.0, old_name) {
      remove.push(k)
      if new_name is Some(target) {
        staged.push((target, k.1, k.2, k.3, k.4))
      }
    }
  })
  for k in remove {
    src.remove(k)
  }
  for k in staged {
    src[k] = true
  }
}

///|
/// Sync adding an empty sheet and capture its undo snapshot at `undo_depth`.
pub fn XlsxCalcEngine::sync_add_sheet(
  self : XlsxCalcEngine,
  name : String,
  undo_depth~ : Int32,
) -> Unit {
  self.capture_undo_snapshot(undo_depth)
  ignore(self.hydrated.workbook.add_sheet(name))
}

///|
/// Sync renaming a worksheet, re-keying pending save maps and capturing rewritten formulas.
pub fn XlsxCalcEngine::sync_rename_sheet(
  self : XlsxCalcEngine,
  old_name : String,
  new_name : String,
  undo_depth~ : Int32,
) -> Unit {
  self.capture_undo_snapshot(undo_depth)
  rekey_map_values_sheet(self.pending_values, old_name, Some(new_name))
  rekey_map_formulas_sheet(self.pending_formulas, old_name, Some(new_name))
  rekey_map_extra_sheet(self.pending_extra_coords, old_name, Some(new_name))
  rekey_map_spills_sheet(self.pending_spill_rects, old_name, Some(new_name))
  let rewritten = self.hydrated.workbook.rename_sheet(old_name, new_name)
  for item in rewritten {
    self.pending_formulas[(item.0, item.1)] = Some(item.2)
    self.pending_extra_coords[(item.0, item.1)] = true
  }
  self.record_last_eval_outputs()
}

///|
/// Sync cloning a worksheet and capturing its undo snapshot at `undo_depth`.
pub fn XlsxCalcEngine::sync_copy_sheet(
  self : XlsxCalcEngine,
  src_name : String,
  new_name : String,
  undo_depth~ : Int32,
) -> Unit {
  self.capture_undo_snapshot(undo_depth)
  ignore(self.hydrated.workbook.copy_sheet(src_name, new_name))
  self.record_last_eval_outputs()
}

///|
/// Sync deleting a worksheet, purging pending maps and recording `#REF!` rewrites.
pub fn XlsxCalcEngine::sync_delete_sheet(
  self : XlsxCalcEngine,
  name : String,
  undo_depth~ : Int32,
) -> Unit {
  self.capture_undo_snapshot(undo_depth)
  let rewritten = self.hydrated.workbook.delete_sheet(name)
  rekey_map_values_sheet(self.pending_values, name, None)
  rekey_map_formulas_sheet(self.pending_formulas, name, None)
  rekey_map_extra_sheet(self.pending_extra_coords, name, None)
  rekey_map_spills_sheet(self.pending_spill_rects, name, None)
  for item in rewritten {
    self.pending_formulas[(item.0, item.1)] = Some(item.2)
    self.pending_extra_coords[(item.0, item.1)] = true
  }
  self.record_last_eval_outputs()
}

///|
/// Sync reordering worksheets in `CalcWorkbook`.
pub fn XlsxCalcEngine::sync_move_sheet(
  self : XlsxCalcEngine,
  from_index : Int32,
  to_index : Int32,
  undo_depth~ : Int32,
) -> Unit {
  self.capture_undo_snapshot(undo_depth)
  self.hydrated.workbook.move_sheet(from_index, to_index)
}

///|
/// Sync copying values and shifted formulas sparsely across a rectangular range from `state`.
pub fn XlsxCalcEngine::sync_copy_range(
  self : XlsxCalcEngine,
  src_sheet : String,
  src_range : @store.MergeRange,
  dst_sheet : String,
  dst_top_left : @store.CellCoord,
  state : @store.WorkbookState,
  undo_depth~ : Int32,
) -> Unit {
  self.prune_undo_from(undo_depth)
  let dr = dst_top_left.row - src_range.start.row
  let dc = dst_top_left.col - src_range.start.col
  let dst_r1 = dst_top_left.row
  let dst_c1 = dst_top_left.col
  let dst_r2 = (src_range.end.row.to_int64() + dr.to_int64())
    .min(@store.MAX_ROW.to_int64())
    .to_int()
  let dst_c2 = (src_range.end.col.to_int64() + dc.to_int64())
    .min(@store.MAX_COL.to_int64())
    .to_int()
  guard state.find_sheet(dst_sheet) is Some((_, dst_st)) else { return }
  let calc_wb = self.hydrated.workbook
  let seen : Map[@store.CellCoord, Bool] = Map([])
  let affected_coords : Array[@store.CellCoord] = []
  let add_coord = (coord : @store.CellCoord) => {
    if !seen.contains(coord) {
      seen[coord] = true
      affected_coords.push(coord)
    }
  }
  // Collect ONLY populated/dirty records in dst_st inside dst_rect (O(#populated_in_dst)).
  dst_st.for_each_range(dst_r1, dst_c1, dst_r2, dst_c2, (coord, rec) => {
    let meaningful = !(rec.value is @store.CellValue::Empty) ||
      rec.formula is Some(_) ||
      rec.style_index is Some(_) ||
      !rec.locked ||
      dst_st.dirty_coords.contains(coord)
    if meaningful {
      add_coord(coord)
    }
  })
  // Collect ONLY previously populated cells in calc_wb inside dst_rect (O(#populated_in_calc_dst)).
  if calc_wb.sheet_grid(dst_st.name) is Some(grid) {
    @store.LiveSpanCursor::for_each_range(
      grid,
      dst_r1,
      dst_c1,
      dst_r2,
      dst_c2,
      cell => add_coord(cell.record.coord),
    )
  }
  affected_coords.sort_by((a, b) => Compare::compare(a, b))
  let undo_entries : Array[CalcCellUndoEntry] = Array(
    capacity=affected_coords.length(),
  )
  let saved_mode = self.calc_mode()
  if saved_mode == @formula.CalcMode::Automatic {
    calc_wb.set_calc_mode(@formula.CalcMode::Manual)
  }
  for dcoord in affected_coords {
    undo_entries.push(self.capture_cell_undo_entry(dst_st.name, dcoord))
    self.record_spill_footprint(dst_st.name, dcoord)
    match dst_st.cell(dcoord) {
      Some(rec) =>
        match rec.formula {
          Some(fc) => {
            let norm = normalize_formula_expr_eq(fc.expr)
            ignore(calc_wb.apply_formula_delta(dst_st.name, dcoord, Some(norm)))
            self.pending_values.remove((dst_st.name, dcoord))
            self.pending_formulas[(dst_st.name, dcoord)] = Some(norm)
            self.pending_extra_coords[(dst_st.name, dcoord)] = true
          }
          None => {
            calc_wb.apply_value_delta(dst_st.name, dcoord, rec.value)
            self.pending_values[(dst_st.name, dcoord)] = rec.value
            if self.hydrated.initial_formulas.contains((dst_st.name, dcoord)) ||
              self.pending_formulas.contains((dst_st.name, dcoord)) {
              self.pending_formulas[(dst_st.name, dcoord)] = None
            }
            self.pending_extra_coords[(dst_st.name, dcoord)] = true
          }
        }
      None => {
        calc_wb.apply_value_delta(dst_st.name, dcoord, @store.CellValue::Empty)
        self.pending_values[(dst_st.name, dcoord)] = @store.CellValue::Empty
        if self.hydrated.initial_formulas.contains((dst_st.name, dcoord)) ||
          self.pending_formulas.contains((dst_st.name, dcoord)) {
          self.pending_formulas[(dst_st.name, dcoord)] = None
        }
        self.pending_extra_coords[(dst_st.name, dcoord)] = true
      }
    }
    self.record_spill_footprint(dst_st.name, dcoord)
  }
  ignore(src_sheet)
  self.cell_undo_deltas[undo_depth] = undo_entries
  if saved_mode == @formula.CalcMode::Automatic {
    calc_wb.set_calc_mode(@formula.CalcMode::Automatic)
  }
  self.record_last_eval_outputs()
}

///|
/// Sync an atomic batch commit into `CalcWorkbook` and pending save maps.
pub fn XlsxCalcEngine::sync_batch_from_state(
  self : XlsxCalcEngine,
  sheet_name : String,
  coords : ReadOnlyArray[@store.CellCoord],
  state : @store.WorkbookState,
  undo_depth~ : Int32,
) -> Unit {
  self.prune_undo_from(undo_depth)
  guard state.find_sheet(sheet_name) is Some((_, sh)) else { return }
  let undo_entries : Array[CalcCellUndoEntry] = []
  let seen : Map[@store.CellCoord, Bool] = Map([])
  let saved_mode = self.calc_mode()
  let calc_wb = self.hydrated.workbook
  if saved_mode == @formula.CalcMode::Automatic {
    calc_wb.set_calc_mode(@formula.CalcMode::Manual)
  }
  for coord in coords {
    match sh.cell(coord) {
      Some(rec) => {
        if !seen.contains(coord) {
          seen[coord] = true
          undo_entries.push(self.capture_cell_undo_entry(sh.name, coord))
        }
        self.record_spill_footprint(sh.name, coord)
        match rec.formula {
          Some(fc) => {
            let norm = normalize_formula_expr_eq(fc.expr)
            ignore(calc_wb.apply_formula_delta(sh.name, coord, Some(norm)))
            self.pending_values.remove((sh.name, coord))
            self.pending_formulas[(sh.name, coord)] = Some(norm)
            self.pending_extra_coords[(sh.name, coord)] = true
          }
          None => {
            calc_wb.apply_value_delta(sh.name, coord, rec.value)
            self.pending_values[(sh.name, coord)] = rec.value
            if self.hydrated.initial_formulas.contains((sh.name, coord)) ||
              self.pending_formulas.contains((sh.name, coord)) {
              self.pending_formulas[(sh.name, coord)] = None
            }
            self.pending_extra_coords[(sh.name, coord)] = true
          }
        }
        self.record_spill_footprint(sh.name, coord)
      }
      None => ()
    }
  }
  self.cell_undo_deltas[undo_depth] = undo_entries
  if saved_mode == @formula.CalcMode::Automatic {
    calc_wb.set_calc_mode(@formula.CalcMode::Automatic)
  }
  self.record_last_eval_outputs()
}

///|
fn build_new_sheet_calc_plan(
  loaded_sheet : @store.SheetState,
  sheet_header : @store.SheetState,
  calc_wb : @formula.CalcWorkbook,
  is_manual : Bool,
  dirty_f_set : Map[@store.CellCoord, Bool],
) -> (Array[@store.CellRecord], Map[@store.CellCoord, FormulaSaveState]) raise @base.CoreError {
  let recs = build_full_sheet_dirty_records(loaded_sheet, sheet_header)
  let fstates : Map[@store.CellCoord, FormulaSaveState] = Map([])
  for rec in recs {
    if rec.formula is Some(_) {
      let is_dirty_manual = is_manual && dirty_f_set.contains(rec.coord)
      let is_ext = calc_wb.is_needs_external_recalc(
        sheet_header.name,
        rec.coord,
      )
      let expr_opt = calc_wb.get_formula_text(sheet_header.name, rec.coord)
      if is_dirty_manual || is_ext {
        fstates[rec.coord] = FormulaSaveState::OmitCache(
          formula_expr=expr_opt,
          array_ref=None,
        )
      } else {
        fstates[rec.coord] = FormulaSaveState::Cached(
          value=calc_wb.get_value(sheet_header.name, rec.coord),
          formula_expr=expr_opt,
          array_ref=active_spill_ref_str(calc_wb, sheet_header.name, rec.coord),
        )
      }
    }
  }
  (recs, fstates)
}

///|
/// Compact physical `SheetGrid` storage inside the calculation workbook without
/// modifying any logical cell value, formula, spill, or calculation revision.
pub fn XlsxCalcEngine::compact_storage(
  self : XlsxCalcEngine,
) -> @store.CompactionStats {
  self.hydrated.workbook.compact_storage()
}
