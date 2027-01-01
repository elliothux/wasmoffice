///|
/// Authoritative read-only worksheet view merging physical records,
/// formula display values, active dynamic-array spill regions, and
/// manual-mode staleness metadata without duplicate coordinates or full-sheet scans.

///|
/// Effective cell record emitted by `EffectiveSheetView::for_each_range`.
#derive(Debug, Eq)
pub struct EffectiveCell {
  coord : @store.CellCoord
  value : @store.CellValue
  has_formula : Bool
  is_spill_derived : Bool
}

///|
priv enum EffectiveSheetSource {
  Grid(@store.SheetGrid)
  Sheet(@store.SheetState)
}

///|
/// Read-only view binding a worksheet's physical source, merge ranges,
/// content/calculation versions, optional `CalcWorkbook`, and manual staleness.
struct EffectiveSheetView {
  source : EffectiveSheetSource
  name : String
  merges : ReadOnlyArray[@store.MergeRange]
  calc : CalcWorkbook?
  workbook_id_val : UInt64?
  captured_read_epoch : UInt64
  content_ver : UInt64
  calc_ver : UInt64
  stale_manual : Bool
  mut last_visited_spill_regions : Int32
}

///|
/// Return the monotonically advancing internal calculation revision.
pub fn CalcWorkbook::calc_revision(self : CalcWorkbook) -> UInt64 {
  self.rev
}

///|
/// Return whether `sheet_name` has any dirty formulas awaiting recalculation.
pub fn CalcWorkbook::has_dirty_formulas(
  self : CalcWorkbook,
  sheet_name : String,
) -> Bool {
  let mut found = false
  self.dirty_formula_set.each((pair, _) => {
    if !found && @store.eq_sheet_name(pair.0, sheet_name) {
      found = true
    }
  })
  found
}

///|
fn compute_is_stale_manual(calc : CalcWorkbook?, sheet_name : String) -> Bool {
  match calc {
    Some(wb) =>
      wb.env.mode == CalcMode::Manual && wb.has_dirty_formulas(sheet_name)
    None => false
  }
}

///|
/// Construct an `EffectiveSheetView` backed by a `SheetState`.
pub fn EffectiveSheetView::from_sheet(
  sheet : @store.SheetState,
  calc~ : CalcWorkbook? = None,
  content_version~ : UInt64,
  calc_version~ : UInt64,
) -> EffectiveSheetView {
  let (workbook_id_val, captured_read_epoch) = match calc {
    Some(wb) => (Some(wb.workbook_id()), wb.read_epoch())
    None => (None, 0UL)
  }
  {
    source: Sheet(sheet),
    name: sheet.name,
    merges: sheet.merge_ranges(),
    calc,
    workbook_id_val,
    captured_read_epoch,
    content_ver: content_version,
    calc_ver: calc_version,
    stale_manual: compute_is_stale_manual(calc, sheet.name),
    last_visited_spill_regions: 0,
  }
}

///|
/// Construct an `EffectiveSheetView` backed by a `SheetGrid`.
pub fn EffectiveSheetView::from_grid(
  sheet_name : String,
  grid : @store.SheetGrid,
  calc~ : CalcWorkbook? = None,
  content_version~ : UInt64,
  calc_version~ : UInt64,
) -> EffectiveSheetView {
  let (workbook_id_val, captured_read_epoch) = match calc {
    Some(wb) => (Some(wb.workbook_id()), wb.read_epoch())
    None => (None, 0UL)
  }
  {
    source: Grid(grid),
    name: sheet_name,
    merges: grid.merge_ranges,
    calc,
    workbook_id_val,
    captured_read_epoch,
    content_ver: content_version,
    calc_ver: calc_version,
    stale_manual: compute_is_stale_manual(calc, sheet_name),
    last_visited_spill_regions: 0,
  }
}

///|
pub fn EffectiveSheetView::sheet_name(self : EffectiveSheetView) -> String {
  self.name
}

///|
pub fn EffectiveSheetView::content_version(self : EffectiveSheetView) -> UInt64 {
  self.content_ver
}

///|
pub fn EffectiveSheetView::calc_version(self : EffectiveSheetView) -> UInt64 {
  self.calc_ver
}

///|
pub fn EffectiveSheetView::is_stale_manual(self : EffectiveSheetView) -> Bool {
  self.stale_manual
}

///|
pub fn EffectiveSheetView::merge_ranges(
  self : EffectiveSheetView,
) -> ReadOnlyArray[@store.MergeRange] {
  self.merges
}

///|
/// Return the backing `CalcWorkbook` identifier captured at view creation, if any.
pub fn EffectiveSheetView::workbook_id(self : EffectiveSheetView) -> UInt64? {
  self.workbook_id_val
}

///|
/// Return whether the backing `CalcWorkbook` is still at the monotonic read epoch
/// captured when this view was constructed.
pub fn EffectiveSheetView::is_fresh(self : EffectiveSheetView) -> Bool {
  match self.calc {
    Some(wb) => wb.read_epoch() == self.captured_read_epoch
    None => true
  }
}

///|
/// Reject reads from a view whose backing `CalcWorkbook` has mutated since construction.
pub fn EffectiveSheetView::require_fresh(
  self : EffectiveSheetView,
) -> Unit raise @base.CoreError {
  if !self.is_fresh() {
    let actual = match self.calc {
      Some(wb) => wb.read_epoch()
      None => self.captured_read_epoch
    }
    raise @base.InvalidTarget(
      reason="stale_effective_sheet_view: captured read_epoch=\{self.captured_read_epoch}, actual=\{actual}",
    )
  }
}

///|
/// Return the number of spill regions scanned by the most recent `for_each_range` call.
pub fn EffectiveSheetView::last_visited_spill_regions(
  self : EffectiveSheetView,
) -> Int32 {
  self.last_visited_spill_regions
}

///|
/// Return whether `self` and `other` reference the exact same underlying sheet
/// storage object, workbook identifier, and captured monotonic read epoch.
pub fn EffectiveSheetView::same_source(
  self : EffectiveSheetView,
  other : EffectiveSheetView,
) -> Bool {
  if self.workbook_id_val != other.workbook_id_val ||
    self.captured_read_epoch != other.captured_read_epoch {
    return false
  }
  match (self.source, other.source) {
    (Grid(a), Grid(b)) => physical_equal(a, b)
    (Sheet(a), Sheet(b)) => physical_equal(a, b)
    _ => false
  }
}

///|
fn EffectiveSheetView::physical_record(
  self : EffectiveSheetView,
  coord : @store.CellCoord,
) -> @store.CellRecord? {
  match self.source {
    Grid(grid) => grid.get_cell(coord.row, coord.col)
    Sheet(sheet) => sheet.cell(coord)
  }
}

///|
fn resolve_spill_value_for_key(
  wb : CalcWorkbook,
  anchor_key : CellKey,
  coord : @store.CellCoord,
) -> @store.CellValue? {
  match wb.spill_regions.get(anchor_key) {
    Some(reg) => {
      let dr = coord.row - reg.anchor.row
      let dc = coord.col - reg.anchor.col
      if dr >= 0 && dr < reg.rows && dc >= 0 && dc < reg.cols {
        let idx = dr * reg.cols + dc
        if idx >= 0 && idx < reg.values.length() {
          return Some(reg.values[idx])
        }
      }
      None
    }
    None => None
  }
}

///|
fn EffectiveSheetView::resolve_cell(
  self : EffectiveSheetView,
  coord : @store.CellCoord,
  phys : @store.CellRecord?,
  sid_opt : Int32?,
) -> EffectiveCell {
  let phys_val = match phys {
    Some(rec) => rec.value
    None => @store.CellValue::Empty
  }
  let phys_has_formula = match phys {
    Some(rec) => rec.formula is Some(_)
    None => false
  }
  match (self.calc, sid_opt) {
    (Some(wb), Some(sid)) => {
      let key = CellKey::{ sheet_id: sid, row: coord.row, col: coord.col, }
      match wb.formulas.get(key) {
        Some(entry) => {
          let value = if entry.cached_value is Empty &&
            !entry.needs_external_recalc &&
            entry.eval_count == 0 {
            phys_val
          } else {
            entry.cached_value
          }
          return { coord, value, has_formula: true, is_spill_derived: false, }
        }
        None => ()
      }
      match wb.spill_owner.get(key) {
        Some(anchor_key) =>
          match resolve_spill_value_for_key(wb, anchor_key, coord) {
            Some(spill_val) =>
              return {
                coord,
                value: spill_val,
                has_formula: false,
                is_spill_derived: true,
              }
            None => ()
          }
        None => ()
      }
      if !phys_has_formula {
        match wb.cleared_spills.get(sid) {
          Some(cleared) if cleared.contains(coord) &&
            wb.raw_grid_value(sid, coord.row, coord.col) is Empty =>
            return {
              coord,
              value: @store.CellValue::Empty,
              has_formula: false,
              is_spill_derived: false,
            }
          _ => ()
        }
      }
      {
        coord,
        value: phys_val,
        has_formula: phys_has_formula,
        is_spill_derived: false,
      }
    }
    _ =>
      {
        coord,
        value: phys_val,
        has_formula: phys_has_formula,
        is_spill_derived: false,
      }
  }
}

///|
/// Return the authoritative display value at `coord`, merging physical cell
/// data, formula cached/calculated values, and active dynamic-array spills.
pub fn EffectiveSheetView::cell_display(
  self : EffectiveSheetView,
  coord : @store.CellCoord,
) -> @store.CellValue raise @base.CoreError {
  self.require_fresh()
  let sid_opt = match self.calc {
    Some(wb) => wb.find_sheet_id(self.name)
    None => None
  }
  self.resolve_cell(coord, self.physical_record(coord), sid_opt).value
}

///|
/// Visit every visible physical cell AND every visible derived spill cell
/// overlapping `[r1..=r2, c1..=c2]` with zero duplicate coordinates.
/// Complexity is `O(visible physical cells + intersecting 64-row spill buckets + tall spills + visible intersecting spill cells)`,
/// switching to per-cell owner probing when the window area is at most the candidate spill count.
/// Raises `@base.InvalidTarget` and halts emission immediately if the backing
/// `CalcWorkbook` mutates re-entrantly during iteration.
pub fn EffectiveSheetView::for_each_range(
  self : EffectiveSheetView,
  r1 : Int32,
  c1 : Int32,
  r2 : Int32,
  c2 : Int32,
  f : (EffectiveCell) -> Unit,
) -> Unit raise @base.CoreError {
  self.require_fresh()
  self.last_visited_spill_regions = 0
  if r2 < r1 || c2 < c1 {
    return
  }
  let sid_opt = match self.calc {
    Some(wb) => wb.find_sheet_id(self.name)
    None => None
  }
  let mut stale_during_iter = false
  let emit_cell = (cell : EffectiveCell) => {
    if stale_during_iter || !self.is_fresh() {
      stale_during_iter = true
      return
    }
    f(cell)
    if !self.is_fresh() {
      stale_during_iter = true
    }
  }
  let seen : Map[@store.CellCoord, Bool] = Map([])
  let emit_physical = (rec : @store.CellRecord) => {
    if stale_during_iter || !self.is_fresh() {
      stale_during_iter = true
      return
    }
    if seen.contains(rec.coord) {
      return
    }
    seen[rec.coord] = true
    emit_cell(self.resolve_cell(rec.coord, Some(rec), sid_opt))
  }
  match self.source {
    Grid(grid) =>
      @store.LiveSpanCursor::for_each_range(grid, r1, c1, r2, c2, cell => {
        emit_physical(cell.record)
      })
    Sheet(sheet) =>
      match sheet.structural_grid_opt() {
        Some(grid) =>
          @store.LiveSpanCursor::for_each_range(grid, r1, c1, r2, c2, cell => {
            emit_physical(cell.record)
          })
        None =>
          for row in r1..<=r2 {
            if stale_during_iter || !self.is_fresh() {
              stale_during_iter = true
              break
            }
            for col in c1..<=c2 {
              if stale_during_iter || !self.is_fresh() {
                stale_during_iter = true
                break
              }
              let coord = @store.CellCoord::new(row~, col~) catch {
                _ => continue
              }
              match sheet.cell(coord) {
                Some(rec) => emit_physical(rec)
                None => ()
              }
            }
          }
      }
  }
  if stale_during_iter || !self.is_fresh() {
    self.require_fresh()
  }
  match (self.calc, sid_opt) {
    (Some(wb), Some(sid)) =>
      match wb.spill_regions_by_sheet.get(sid) {
        None => ()
        Some(sheet_spills) if sheet_spills.is_empty() => ()
        Some(sheet_spills) => {
          let b1 = spill_row_bucket(r1)
          let b2 = spill_row_bucket(r2)
          let w_rows = r2.to_int64() - r1.to_int64() + 1L
          let w_cols = c2.to_int64() - c1.to_int64() + 1L
          let win_area_opt = checked_mul_nonneg_i64(w_rows, w_cols)
          let tall_map_opt = wb.spill_tall_by_sheet.get(sid)
          let matching_buckets : Array[Map[CellKey, SpillRegion]] = []
          let mut candidate_count = match tall_map_opt {
            Some(tm) => tm.length().to_int64()
            None => 0L
          }
          let mut use_owner_probe = match win_area_opt {
            Some(win_area) => win_area <= candidate_count
            None => false
          }
          if !use_owner_probe {
            match wb.spill_row_buckets.get(sid) {
              None => ()
              Some(sheet_buckets) => {
                let span_buckets = b2.to_int64() - b1.to_int64() + 1L
                if span_buckets <= sheet_buckets.length().to_int64() {
                  for b in b1..<=b2 {
                    if stale_during_iter || !self.is_fresh() {
                      stale_during_iter = true
                      break
                    }
                    match sheet_buckets.get(b) {
                      Some(bm) => {
                        matching_buckets.push(bm)
                        candidate_count += bm.length().to_int64()
                        match win_area_opt {
                          Some(win_area) if win_area <= candidate_count => {
                            use_owner_probe = true
                            break
                          }
                          _ => ()
                        }
                      }
                      None => ()
                    }
                  }
                } else {
                  sheet_buckets.each((b, bm) => {
                    if use_owner_probe || stale_during_iter || !self.is_fresh() {
                      if !use_owner_probe {
                        stale_during_iter = true
                      }
                      return
                    }
                    if b >= b1 && b <= b2 {
                      matching_buckets.push(bm)
                      candidate_count += bm.length().to_int64()
                      match win_area_opt {
                        Some(win_area) if win_area <= candidate_count =>
                          use_owner_probe = true
                        _ => ()
                      }
                    }
                  })
                }
              }
            }
          }
          if stale_during_iter || !self.is_fresh() {
            self.require_fresh()
          }
          if !use_owner_probe && candidate_count == 0L {
            return
          }
          if use_owner_probe {
            for row in r1..<=r2 {
              if stale_during_iter || !self.is_fresh() {
                stale_during_iter = true
                break
              }
              for col in c1..<=c2 {
                if stale_during_iter || !self.is_fresh() {
                  stale_during_iter = true
                  break
                }
                let coord = @store.CellCoord::new(row~, col~) catch {
                  _ => continue
                }
                if seen.contains(coord) {
                  continue
                }
                let key = CellKey::{ sheet_id: sid, row, col, }
                match wb.spill_owner.get(key) {
                  Some(anchor_key) =>
                    match resolve_spill_value_for_key(wb, anchor_key, coord) {
                      Some(reg_val) => {
                        seen[coord] = true
                        emit_cell({
                          coord,
                          value: reg_val,
                          has_formula: false,
                          is_spill_derived: true,
                        })
                      }
                      None => ()
                    }
                  None =>
                    match sheet_spills.get(key) {
                      Some(reg) => {
                        seen[coord] = true
                        let reg_val = if reg.values.is_empty() {
                          @store.CellValue::Empty
                        } else {
                          reg.values[0]
                        }
                        let (val, has_formula) = match wb.formulas.get(key) {
                          Some(entry) => (entry.cached_value, true)
                          None => (reg_val, false)
                        }
                        emit_cell({
                          coord,
                          value: val,
                          has_formula,
                          is_spill_derived: false,
                        })
                      }
                      None => ()
                    }
                }
              }
            }
          } else {
            let seen_anchors : Map[CellKey, Bool] = Map([])
            let visit_region = (anchor_key : CellKey, reg : SpillRegion) => {
              if stale_during_iter || !self.is_fresh() {
                stale_during_iter = true
                return
              }
              if seen_anchors.contains(anchor_key) {
                return
              }
              seen_anchors[anchor_key] = true
              self.last_visited_spill_regions += 1
              let sr1 = reg.anchor.row
              let sc1 = reg.anchor.col
              let sr2 = sr1 + reg.rows - 1
              let sc2 = sc1 + reg.cols - 1
              let ir1 = r1.max(sr1)
              let ir2 = r2.min(sr2)
              let ic1 = c1.max(sc1)
              let ic2 = c2.min(sc2)
              if ir1 > ir2 || ic1 > ic2 {
                return
              }
              for row in ir1..<=ir2 {
                if stale_during_iter || !self.is_fresh() {
                  stale_during_iter = true
                  return
                }
                for col in ic1..<=ic2 {
                  if stale_during_iter || !self.is_fresh() {
                    stale_during_iter = true
                    return
                  }
                  let coord = @store.CellCoord::new(row~, col~) catch {
                    _ => continue
                  }
                  if seen.contains(coord) {
                    continue
                  }
                  seen[coord] = true
                  let is_anchor = row == anchor_key.row && col == anchor_key.col
                  let idx = (row - sr1) * reg.cols + (col - sc1)
                  let reg_val = if idx >= 0 && idx < reg.values.length() {
                    reg.values[idx]
                  } else {
                    @store.CellValue::Empty
                  }
                  if is_anchor {
                    let (val, has_formula) = match wb.formulas.get(anchor_key) {
                      Some(entry) => (entry.cached_value, true)
                      None => (reg_val, false)
                    }
                    emit_cell({
                      coord,
                      value: val,
                      has_formula,
                      is_spill_derived: false,
                    })
                  } else {
                    emit_cell({
                      coord,
                      value: reg_val,
                      has_formula: false,
                      is_spill_derived: true,
                    })
                  }
                }
              }
            }
            for bm in matching_buckets {
              if stale_during_iter || !self.is_fresh() {
                stale_during_iter = true
                break
              }
              bm.each(visit_region)
            }
            if !stale_during_iter {
              match tall_map_opt {
                Some(tall_map) => tall_map.each(visit_region)
                None => ()
              }
            }
          }
        }
      }
    _ => ()
  }
  if stale_during_iter || !self.is_fresh() {
    self.require_fresh()
  }
}
