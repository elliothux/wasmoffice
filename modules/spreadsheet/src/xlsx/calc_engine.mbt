///|
/// Authoritative calculation and save-delta synchronization engine for XLSX sessions.
/// Pairs one hydrated `@formula.CalcWorkbook` with surgical pending save maps
/// and targeted structural undo deltas while the caller owns the single transaction
/// and undo/redo history.

///|
/// Edit operation mirrored into `XlsxCalcEngine` on commit, undo, and redo.
pub(all) enum XlsxCalcEditOp {
  SetNumber(sheet_name~ : String, coord~ : @store.CellCoord, value~ : Double)
  SetString(sheet_name~ : String, coord~ : @store.CellCoord, value~ : String)
  SetBool(sheet_name~ : String, coord~ : @store.CellCoord, value~ : Bool)
  ClearCell(sheet_name~ : String, coord~ : @store.CellCoord)
  SetFormula(sheet_name~ : String, coord~ : @store.CellCoord, expr~ : String)
  InsertRows(sheet_name~ : String, at~ : Int32, count~ : Int32)
  DeleteRows(sheet_name~ : String, at~ : Int32, count~ : Int32)
  MoveRows(sheet_name~ : String, from~ : Int32, count~ : Int32, to~ : Int32)
  InsertCols(sheet_name~ : String, at~ : Int32, count~ : Int32)
  DeleteCols(sheet_name~ : String, at~ : Int32, count~ : Int32)
  MoveCols(sheet_name~ : String, from~ : Int32, count~ : Int32, to~ : Int32)
  AddSheet(name~ : String)
  RenameSheet(old_name~ : String, new_name~ : String)
  CopySheet(src_name~ : String, new_name~ : String)
  DeleteSheet(name~ : String)
  MoveSheet(from_index~ : Int32, to_index~ : Int32)
  CopyRange(
    src_sheet~ : String,
    src_range~ : @store.MergeRange,
    dst_sheet~ : String,
    dst_top_left~ : @store.CellCoord,
  )
  Batch(sheet_name~ : String, coords~ : ReadOnlyArray[@store.CellCoord])
}

///|
/// Structural row/column edit supported by `XlsxCalcEngine`.
pub(all) enum XlsxCalcStructuralOp {
  InsertRows(at~ : Int32, count~ : Int32)
  DeleteRows(at~ : Int32, count~ : Int32)
  MoveRows(from~ : Int32, count~ : Int32, to~ : Int32)
  InsertCols(at~ : Int32, count~ : Int32)
  DeleteCols(at~ : Int32, count~ : Int32)
}

///|
/// Stateful calculation synchronization engine owned by the spreadsheet XLSX domain.
struct XlsxCalcEngine {
  hydrated : HydratedCalcWorkbook
  mut last_saved_full_calc_on_load : Bool
  pending_values : Map[(String, @store.CellCoord), @store.CellValue]
  pending_formulas : Map[(String, @store.CellCoord), String?]
  pending_extra_coords : Map[(String, @store.CellCoord), Bool]
  pending_spill_rects : Map[(String, Int32, Int32, Int32, Int32), Bool]
  struct_undo_deltas : Map[Int32, @formula.AxisTransformUndoDelta]
  cell_undo_deltas : Map[Int32, Array[CalcCellUndoEntry]]
  sheet_undo_snaps : Map[Int32, CalcPendingSnapshot]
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
/// Parse and normalize a formula expression with a leading `=`.
pub fn XlsxCalcEngine::validate_formula_expr(
  expr : String,
) -> String raise @base.CoreError {
  let norm = normalize_formula_expr_eq(expr)
  match @formula.parse_formula(norm) {
    Ok(_) => norm
    Err(msg) =>
      raise @base.InvalidTarget(reason="invalid formula '\{expr}': \{msg}")
  }
}

///|
/// Hydrate a new `XlsxCalcEngine` from `container` and `state`.
/// When `from_baseline` is `true`, replays dirty cell records from `state`
/// onto the hydrated baseline workbook so pre-enable edits remain synced.
pub fn XlsxCalcEngine::hydrate(
  container : XlsxContainer,
  state : @store.WorkbookState,
  mode~ : @formula.CalcMode = @formula.CalcMode::Automatic,
  from_baseline~ : Bool = true,
  dynamic_array_budget? : @formula.DynamicArrayBudget,
  cancel? : @base.CancellationToken,
) -> XlsxCalcEngine raise @base.CoreError {
  let hydrated = container.build_calc_workbook(
    state,
    calc_mode=mode,
    from_baseline~,
    dynamic_array_budget?,
    cancel?,
  )
  let engine = XlsxCalcEngine::{
    hydrated,
    last_saved_full_calc_on_load: hydrated.xml_full_calc_on_load,
    pending_values: Map([]),
    pending_formulas: Map([]),
    pending_extra_coords: Map([]),
    pending_spill_rects: Map([]),
    struct_undo_deltas: Map([]),
    cell_undo_deltas: Map([]),
    sheet_undo_snaps: Map([]),
  }
  if from_baseline {
    for i in 0..<state.sheet_count() {
      let sh = state.sheet_at(i)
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
  engine
}

///|
/// Return the underlying `@formula.CalcWorkbook` for read-only inspection or oracle checks.
pub fn XlsxCalcEngine::workbook(self : XlsxCalcEngine) -> @formula.CalcWorkbook {
  self.hydrated.workbook
}

///|
/// Return the active `@formula.CalcMode`.
pub fn XlsxCalcEngine::calc_mode(self : XlsxCalcEngine) -> @formula.CalcMode {
  self.hydrated.workbook.calc_env().mode
}

///|
/// Return whether any formula cell or chart part is currently dirty.
/// Delegates to `CalcWorkbook::has_dirty_outputs` in O(1) with zero allocations.
pub fn XlsxCalcEngine::has_dirty_outputs(self : XlsxCalcEngine) -> Bool {
  self.hydrated.workbook.has_dirty_outputs()
}

///|
/// Return whether any unsupported formula requires external recalculation.
/// Delegates to `CalcWorkbook::has_external_recalc_needed` in O(1) with zero allocations.
pub fn XlsxCalcEngine::has_external_recalc_needed(
  self : XlsxCalcEngine,
) -> Bool {
  self.hydrated.workbook.has_external_recalc_needed()
}

///|
/// Switch calculation mode between `Automatic` and `Manual`.
/// Returns `true` when switching changed output dirty/evaluated state and callers
/// should advance their output epoch.
pub fn XlsxCalcEngine::set_calc_mode(
  self : XlsxCalcEngine,
  mode : @formula.CalcMode,
) -> Bool {
  let prev_mode = self.calc_mode()
  let had_dirty_before = self.has_dirty_outputs()
  self.hydrated.workbook.set_calc_mode(mode)
  self.record_last_eval_outputs()
  let has_dirty_after = self.has_dirty_outputs()
  let evaluated = !self.hydrated.workbook
    .last_recalc_evaluated_coords()
    .is_empty()
  mode != prev_mode &&
  (
    had_dirty_before != has_dirty_after ||
    (
      prev_mode == @formula.CalcMode::Manual &&
      mode == @formula.CalcMode::Automatic &&
      evaluated
    )
  )
}

///|
/// Recalculate dirty formulas and chart series bindings explicitly.
pub fn XlsxCalcEngine::recalculate(self : XlsxCalcEngine) -> @formula.CalcStats {
  let stats = self.hydrated.workbook.recalculate()
  self.record_last_eval_outputs()
  stats
}

///|
/// Return dirty formula coordinates on `sheet_name`.
pub fn XlsxCalcEngine::dirty_formula_coords(
  self : XlsxCalcEngine,
  sheet_name : String,
) -> Array[@store.CellCoord] {
  self.hydrated.workbook.dirty_formula_coords(sheet_name)
}

///|
/// Return cached point values for `(chart_part, series_index)`.
pub fn XlsxCalcEngine::chart_series_values(
  self : XlsxCalcEngine,
  chart_part : String,
  series_index : Int32,
) -> ReadOnlyArray[@store.CellValue] {
  self.hydrated.workbook.evaluate_chart_series(chart_part, series_index)
}

///|
/// Return the calculated or cached cell value at `(sheet_name, coord)`.
pub fn XlsxCalcEngine::cell_value(
  self : XlsxCalcEngine,
  sheet_name : String,
  coord : @store.CellCoord,
) -> @store.CellValue {
  self.hydrated.workbook.get_value(sheet_name, coord)
}

///|
/// Return the active formula expression at `(sheet_name, coord)`, if any.
pub fn XlsxCalcEngine::formula_text(
  self : XlsxCalcEngine,
  sheet_name : String,
  coord : @store.CellCoord,
) -> String? {
  self.hydrated.workbook.get_formula_text(sheet_name, coord)
}

///|
/// Construct the authoritative `@formula.EffectiveSheetView` backed by this engine
/// so rendering, charts, and save all project from one calculation state.
pub fn XlsxCalcEngine::effective_sheet_view(
  self : XlsxCalcEngine,
  sheet : @store.SheetState,
  content_version~ : UInt64,
) -> @formula.EffectiveSheetView {
  @formula.EffectiveSheetView::from_sheet(
    sheet,
    calc=Some(self.hydrated.workbook),
    content_version~,
    calc_version=self.hydrated.workbook.read_epoch(),
  )
}

///|
/// Reject edits on `sheet_name` (and optionally `coord`) when unresolved formulas
/// prevent sound dependency tracking or recalculation.
pub fn XlsxCalcEngine::check_unresolved_formula_guard(
  self : XlsxCalcEngine,
  state : @store.WorkbookState,
  sheet_name : String,
  coord : @store.CellCoord?,
) -> Unit raise @base.CoreError {
  let canon_name = match state.find_sheet(sheet_name) {
    Some((_, sh)) => sh.name
    None => sheet_name
  }
  let calc_wb = self.hydrated.workbook
  if calc_wb.has_unresolved_formulas(canon_name) {
    let coords = calc_wb.unresolved_formula_coords(canon_name)
    let first_ref = if coords.is_empty() {
      canon_name
    } else {
      "\{canon_name}!\{coords[0].to_a1()}"
    }
    raise @base.UnsupportedConstruct(
      reason="unsupported_formula_recalc: unresolved formula at \{first_ref}",
    )
  }
  let mut blocker : String? = None
  self.hydrated.unparsed_formulas.each((pair, _) => {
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
    raise @base.UnsupportedConstruct(
      reason="unsupported_formula_recalc: unresolved formula at \{bref}",
    )
  }
}

///|
fn XlsxCalcEngine::record_spill_footprint(
  self : XlsxCalcEngine,
  sheet_name : String,
  anchor : @store.CellCoord,
) -> Unit {
  if self.hydrated.workbook.spill_range_of(sheet_name, anchor)
    is Some((r1, c1, r2, c2)) {
    self.pending_spill_rects[(sheet_name, r1, c1, r2, c2)] = true
  }
}

///|
fn XlsxCalcEngine::record_last_eval_outputs(self : XlsxCalcEngine) -> Unit {
  for pair in self.hydrated.workbook.last_recalc_evaluated_coords() {
    self.pending_extra_coords[pair] = true
    self.record_spill_footprint(pair.0, pair.1)
  }
}

///|

///|
/// Return the number of full-workbook sheet undo snapshots currently retained.
pub fn XlsxCalcEngine::sheet_undo_snap_count(self : XlsxCalcEngine) -> Int32 {
  self.sheet_undo_snaps.length()
}

///|
/// Return the number of cell-level undo deltas currently retained.
pub fn XlsxCalcEngine::cell_undo_delta_count(self : XlsxCalcEngine) -> Int32 {
  self.cell_undo_deltas.length()
}

///|
/// Prune stale undo snapshots and deltas at or above `undo_depth` when a new
/// edit branch commits.
pub fn XlsxCalcEngine::prune_undo_from(
  self : XlsxCalcEngine,
  undo_depth : Int32,
) -> Unit {
  prune_pending_snaps_from(self.sheet_undo_snaps, undo_depth)
  prune_cell_deltas_from(self.cell_undo_deltas, undo_depth)
  prune_struct_deltas_from(self.struct_undo_deltas, undo_depth)
}

///|
fn XlsxCalcEngine::is_initial_external_formula(
  self : XlsxCalcEngine,
  sheet_name : String,
  coord : @store.CellCoord,
  expr : String,
) -> Bool {
  match self.hydrated.initial_formulas.get((sheet_name, coord)) {
    Some(init_expr) =>
      init_expr == normalize_formula_expr_eq(expr) &&
      !(self.hydrated.workbook.classify_formula_in_sheet(sheet_name, expr)
      is Computable)
    None => false
  }
}

///|
fn XlsxCalcEngine::sync_value_delta(
  self : XlsxCalcEngine,
  sheet_name : String,
  coord : @store.CellCoord,
  value : @store.CellValue,
) -> Unit {
  self.record_spill_footprint(sheet_name, coord)
  self.hydrated.workbook.apply_value_delta(sheet_name, coord, value)
  self.record_spill_footprint(sheet_name, coord)
  self.pending_values[(sheet_name, coord)] = value
  if self.hydrated.initial_formulas.contains((sheet_name, coord)) ||
    self.pending_formulas.contains((sheet_name, coord)) {
    self.pending_formulas[(sheet_name, coord)] = None
  }
  self.pending_extra_coords[(sheet_name, coord)] = true
  self.record_last_eval_outputs()
}

///|
/// Synchronize a numeric literal edit into the calculation graph and pending save delta.
pub fn XlsxCalcEngine::sync_set_number(
  self : XlsxCalcEngine,
  sheet_name : String,
  coord : @store.CellCoord,
  value : Double,
) -> Unit {
  self.sync_value_delta(sheet_name, coord, @store.CellValue::Number(value))
}

///|
/// Synchronize a string literal edit into the calculation graph and pending save delta.
pub fn XlsxCalcEngine::sync_set_string(
  self : XlsxCalcEngine,
  sheet_name : String,
  coord : @store.CellCoord,
  value : String,
) -> Unit {
  self.sync_value_delta(sheet_name, coord, @store.CellValue::Text(value))
}

///|
/// Synchronize a boolean literal edit into the calculation graph and pending save delta.
pub fn XlsxCalcEngine::sync_set_bool(
  self : XlsxCalcEngine,
  sheet_name : String,
  coord : @store.CellCoord,
  value : Bool,
) -> Unit {
  self.sync_value_delta(sheet_name, coord, @store.CellValue::Bool(value))
}

///|
/// Synchronize clearing a cell into the calculation graph and pending save delta.
pub fn XlsxCalcEngine::sync_clear_cell(
  self : XlsxCalcEngine,
  sheet_name : String,
  coord : @store.CellCoord,
) -> Unit {
  self.sync_value_delta(sheet_name, coord, @store.CellValue::Empty)
}

///|
/// Synchronize a formula cell edit into the calculation graph and pending save delta.
pub fn XlsxCalcEngine::sync_set_formula(
  self : XlsxCalcEngine,
  sheet_name : String,
  coord : @store.CellCoord,
  expr : String,
) -> Unit {
  let norm = normalize_formula_expr_eq(expr)
  self.record_spill_footprint(sheet_name, coord)
  ignore(
    self.hydrated.workbook.apply_formula_delta(sheet_name, coord, Some(norm)),
  )
  self.record_spill_footprint(sheet_name, coord)
  self.pending_values.remove((sheet_name, coord))
  self.pending_formulas[(sheet_name, coord)] = Some(norm)
  self.pending_extra_coords[(sheet_name, coord)] = true
  self.record_last_eval_outputs()
}

///|
fn XlsxCalcEngine::apply_prev_record_to_calc(
  self : XlsxCalcEngine,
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
/// Surgically save `state` synchronized with this engine's pending deltas and
/// O(1) dirty/external-recalc flags.
pub fn XlsxCalcEngine::save_with_calc(
  self : XlsxCalcEngine,
  container : XlsxContainer,
  state : @store.WorkbookState,
  cancel~ : @base.CancellationToken,
) -> (Bytes, XlsxSaveMetrics) raise @base.CoreError {
  let is_manual = self.calc_mode() == @formula.CalcMode::Manual
  let need_full_calc = (is_manual && self.has_dirty_outputs()) ||
    self.has_external_recalc_needed()
  let clear_full_calc = !need_full_calc && self.last_saved_full_calc_on_load
  let extra_coords : Map[(String, @store.CellCoord), Bool] = Map([])
  self.pending_extra_coords.each((k, v) => extra_coords[k] = v)
  let mut expand_err : @base.CoreError? = None
  self.pending_spill_rects.each((rect, _) => {
    if expand_err is Some(_) {
      return
    }
    let (sname, r1, c1, r2, c2) = rect
    check_spill_rect_budget(self.hydrated.workbook, r1, c1, r2, c2, cancel~) catch {
      err => {
        expand_err = Some(err)
        return
      }
    }
    for r in r1..<=r2 {
      for c in c1..<=c2 {
        if (Some(@store.CellCoord::new(row=r, col=c)) catch { _ => None })
          is Some(ck) {
          extra_coords[(sname, ck)] = true
        }
      }
    }
  })
  if expand_err is Some(err) {
    raise err
  }
  let (bytes, metrics) = container.save_with_calc(
    state,
    self.hydrated,
    dirty_values=self.pending_values,
    dirty_formulas=self.pending_formulas,
    tracked_extra_coords=extra_coords,
    clear_full_calc_on_load=clear_full_calc,
    cancel~,
  )
  self.last_saved_full_calc_on_load = need_full_calc
  (bytes, metrics)
}
