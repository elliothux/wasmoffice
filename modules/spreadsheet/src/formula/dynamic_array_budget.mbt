///|
/// Checked wide-integer area helpers and `DynamicArrayBudget` enforcement
/// preventing O(area) dynamic-array expansion or allocation before budget checks.

///|
/// Resource budget governing dynamic-array rectangle expansion and materialization.
#derive(Debug, Eq)
pub(all) struct DynamicArrayBudget {
  max_cells_per_array : Int64
  max_total_array_cells : Int64
}

///|
/// Default workbook dynamic-array cell limits (1M per array, 4M cumulative).
pub fn DynamicArrayBudget::default() -> DynamicArrayBudget {
  { max_cells_per_array: 1_000_000L, max_total_array_cells: 4_000_000L, }
}

///|
/// Construct a custom `DynamicArrayBudget` (e.g. tiny limits for tests).
pub fn DynamicArrayBudget::new(
  max_cells_per_array~ : Int64,
  max_total_array_cells~ : Int64,
) -> DynamicArrayBudget {
  { max_cells_per_array, max_total_array_cells, }
}

///|
fn clamp_i64_to_i32(v : Int64) -> Int32 {
  if v > 2_147_483_647L {
    2_147_483_647
  } else if v < -2_147_483_648L {
    -2_147_483_648
  } else {
    v.to_int()
  }
}

///|
fn checked_mul_nonneg_i64(a : Int64, b : Int64) -> Int64? {
  if a < 0L || b < 0L {
    return None
  }
  if a == 0L || b == 0L {
    return Some(0L)
  }
  if a > 9_223_372_036_854_775_807L / b {
    return None
  }
  Some(a * b)
}

///|
fn checked_add_nonneg_i64(a : Int64, b : Int64) -> Int64? {
  if a < 0L || b < 0L {
    return None
  }
  if a > 9_223_372_036_854_775_807L - b {
    return None
  }
  Some(a + b)
}

///|
fn sub_nonneg_i64(a : Int64, b : Int64) -> Int64 {
  if a <= b {
    0L
  } else {
    a - b
  }
}

///|
fn spill_region_area(reg : SpillRegion) -> Int64 {
  if reg.rows <= 0 || reg.cols <= 0 {
    return 0L
  }
  match checked_mul_nonneg_i64(reg.rows.to_int64(), reg.cols.to_int64()) {
    Some(a) => a
    None => 9_223_372_036_854_775_807L
  }
}

///|
fn clone_spill_regions_by_sheet(
  src : Map[Int32, Map[CellKey, SpillRegion]],
) -> Map[Int32, Map[CellKey, SpillRegion]] {
  let out : Map[Int32, Map[CellKey, SpillRegion]] = Map([])
  src.each((sid, regs) => {
    let copy_regs : Map[CellKey, SpillRegion] = Map([])
    regs.each((k, v) => copy_regs[k] = v)
    out[sid] = copy_regs
  })
  out
}

///|
fn CalcWorkbook::put_spill_region(
  self : CalcWorkbook,
  anchor : CellKey,
  reg : SpillRegion,
) -> Unit {
  let old_area = match self.spill_regions.get(anchor) {
    Some(old) => {
      self.unindex_spill_region(anchor, old)
      spill_region_area(old)
    }
    None => 0L
  }
  let new_area = spill_region_area(reg)
  let base = sub_nonneg_i64(self.total_spill_cells, old_area)
  self.total_spill_cells = match checked_add_nonneg_i64(base, new_area) {
    Some(v) => v
    None => 9_223_372_036_854_775_807L
  }
  self.spill_regions[anchor] = reg
  let sheet_map = match self.spill_regions_by_sheet.get(anchor.sheet_id) {
    Some(m) => m
    None => {
      let created : Map[CellKey, SpillRegion] = Map([])
      self.spill_regions_by_sheet[anchor.sheet_id] = created
      created
    }
  }
  sheet_map[anchor] = reg
  self.index_spill_region(anchor, reg)
  self.bump_read_epoch()
}

///|
fn CalcWorkbook::remove_spill_region(
  self : CalcWorkbook,
  anchor : CellKey,
) -> Unit {
  match self.spill_regions.get(anchor) {
    None => ()
    Some(old) => {
      self.unindex_spill_region(anchor, old)
      self.total_spill_cells = sub_nonneg_i64(
        self.total_spill_cells,
        spill_region_area(old),
      )
      self.spill_regions.remove(anchor)
      match self.spill_regions_by_sheet.get(anchor.sheet_id) {
        Some(sheet_map) => {
          sheet_map.remove(anchor)
          if sheet_map.is_empty() {
            self.spill_regions_by_sheet.remove(anchor.sheet_id)
          }
        }
        None => ()
      }
      self.bump_read_epoch()
    }
  }
}

///|
/// Compute checked `(rows, cols, area)` in wide `Int64` arithmetic before allocation.
/// Raises `OutOfBounds` for coordinates outside `[1..=MAX_ROW, 1..=MAX_COL]` or
/// `BudgetExceeded` on `Int64` overflow.
pub fn checked_rect_area(
  r1 : Int32,
  c1 : Int32,
  r2 : Int32,
  c2 : Int32,
) -> (Int64, Int64, Int64) raise @base.CoreError {
  let lo_r = r1.min(r2)
  let hi_r = r1.max(r2)
  let lo_c = c1.min(c2)
  let hi_c = c1.max(c2)
  if lo_r < 1 {
    raise @base.OutOfBounds(index=lo_r, len=@store.MAX_ROW)
  }
  if hi_r > @store.MAX_ROW {
    raise @base.OutOfBounds(index=hi_r, len=@store.MAX_ROW)
  }
  if lo_c < 1 {
    raise @base.OutOfBounds(index=lo_c, len=@store.MAX_COL)
  }
  if hi_c > @store.MAX_COL {
    raise @base.OutOfBounds(index=hi_c, len=@store.MAX_COL)
  }
  let rows = hi_r.to_int64() - lo_r.to_int64() + 1L
  let cols = hi_c.to_int64() - lo_c.to_int64() + 1L
  match checked_mul_nonneg_i64(rows, cols) {
    Some(area) => (rows, cols, area)
    None =>
      raise @base.BudgetExceeded(
        kind="dynamic_array_area_overflow",
        actual=2_147_483_647,
        limit=2_147_483_647,
      )
  }
}

///|
/// Validate a single dynamic-array `area` and cumulative `existing_total + area`
/// against `self` and an optional cancellation token before allocating or looping.
pub fn DynamicArrayBudget::check_area(
  self : DynamicArrayBudget,
  area : Int64,
  existing_total~ : Int64 = 0L,
  cancel? : @base.CancellationToken,
) -> Int64 raise @base.CoreError {
  match cancel {
    Some(tok) => tok.check()
    None => ()
  }
  if self.max_cells_per_array < 0L {
    raise @base.BudgetExceeded(
      kind="negative_limit:dynamic_array_cells",
      actual=clamp_i64_to_i32(self.max_cells_per_array),
      limit=0,
    )
  }
  if self.max_total_array_cells < 0L {
    raise @base.BudgetExceeded(
      kind="negative_limit:dynamic_array_total_cells",
      actual=clamp_i64_to_i32(self.max_total_array_cells),
      limit=0,
    )
  }
  if area < 0L {
    raise @base.BudgetExceeded(
      kind="negative_actual:dynamic_array_cells",
      actual=clamp_i64_to_i32(area),
      limit=0,
    )
  }
  if existing_total < 0L {
    raise @base.BudgetExceeded(
      kind="negative_actual:dynamic_array_total_cells",
      actual=clamp_i64_to_i32(existing_total),
      limit=0,
    )
  }
  if area > self.max_cells_per_array {
    raise @base.BudgetExceeded(
      kind="dynamic_array_cells",
      actual=clamp_i64_to_i32(area),
      limit=clamp_i64_to_i32(self.max_cells_per_array),
    )
  }
  let next_total = match checked_add_nonneg_i64(existing_total, area) {
    Some(v) => v
    None =>
      raise @base.BudgetExceeded(
        kind="dynamic_array_total_cells",
        actual=2_147_483_647,
        limit=clamp_i64_to_i32(self.max_total_array_cells),
      )
  }
  if next_total > self.max_total_array_cells {
    raise @base.BudgetExceeded(
      kind="dynamic_array_total_cells",
      actual=clamp_i64_to_i32(next_total),
      limit=clamp_i64_to_i32(self.max_total_array_cells),
    )
  }
  next_total
}

///|
/// Configure the `DynamicArrayBudget` enforced by this workbook.
pub fn CalcWorkbook::set_dynamic_array_budget(
  self : CalcWorkbook,
  budget : DynamicArrayBudget,
) -> Unit {
  if self.dynamic_array_budget_val != budget {
    self.dynamic_array_budget_val = budget
    self.bump_read_epoch()
  }
}

///|
/// Return the active `DynamicArrayBudget` configured on this workbook.
pub fn CalcWorkbook::dynamic_array_budget(
  self : CalcWorkbook,
) -> DynamicArrayBudget {
  self.dynamic_array_budget_val
}

///|
/// Return how many coordinates were materialized/visited by the most recent
/// dynamic-array registration or spill update (`0L` when rejected pre-allocation).
pub fn CalcWorkbook::last_array_visited_coords(self : CalcWorkbook) -> Int64 {
  self.last_array_visited_coords_val
}

///|
/// Return the most recent `BudgetExceeded` / `Cancelled` / `OutOfBounds` error
/// raised by dynamic-array evaluation or registration, if any.
pub fn CalcWorkbook::last_array_error(self : CalcWorkbook) -> @base.CoreError? {
  self.last_array_error_val
}

///|
fn CalcWorkbook::current_total_array_cells(
  self : CalcWorkbook,
  excluding_anchor~ : CellKey? = None,
) -> Int64 {
  match excluding_anchor {
    None => self.total_spill_cells
    Some(excl) =>
      match self.spill_regions.get(excl) {
        Some(old) =>
          sub_nonneg_i64(self.total_spill_cells, spill_region_area(old))
        None => self.total_spill_cells
      }
  }
}

///|
/// Return total active materialized dynamic-array cells across all sheets.
pub fn CalcWorkbook::total_array_cells(self : CalcWorkbook) -> Int64 {
  self.current_total_array_cells()
}

///|
fn capture_core_error(f : () -> Unit raise @base.CoreError) -> @base.CoreError? {
  try {
    f()
    None
  } catch {
    err => Some(err)
  }
}

///|
fn CalcWorkbook::record_array_failure(
  self : CalcWorkbook,
  err : @base.CoreError,
) -> Unit {
  self.last_array_visited_coords_val = 0L
  self.last_array_error_val = Some(err)
}

///|
fn CalcWorkbook::run_array_guard(
  self : CalcWorkbook,
  f : () -> Unit raise @base.CoreError,
) -> Unit raise @base.CoreError {
  match capture_core_error(f) {
    Some(err) => {
      self.record_array_failure(err)
      raise err
    }
    None => ()
  }
}

///|
/// Register an initial hydrated dynamic-array spill footprint loaded from an `.xlsx`
/// `<f t="array" ref="...">` element after enforcing `checked_rect_area`,
/// `DynamicArrayBudget` (per-array and cumulative), and optional `CancellationToken`.
/// Leaves workbook state completely unchanged on error and records `0L` visited coords.
pub fn CalcWorkbook::register_initial_spill_footprint(
  self : CalcWorkbook,
  sheet_name : String,
  anchor : @store.CellCoord,
  r1 : Int32,
  c1 : Int32,
  r2 : Int32,
  c2 : Int32,
  budget? : DynamicArrayBudget,
  cancel? : @base.CancellationToken,
) -> Unit raise @base.CoreError {
  let active_budget = match budget {
    Some(b) => b
    None => self.dynamic_array_budget_val
  }
  let mut area = 0L
  self.run_array_guard(() => {
    let (_, _, a) = checked_rect_area(r1, c1, r2, c2)
    area = a
  })
  let existing_sid = self.find_sheet_id(sheet_name)
  let excl = match existing_sid {
    Some(sid) =>
      Some(CellKey::{ sheet_id: sid, row: anchor.row, col: anchor.col, })
    None => None
  }
  let existing_total = self.current_total_array_cells(excluding_anchor=excl)
  self.run_array_guard(() => {
    ignore(active_budget.check_area(area, existing_total~, cancel?))
  })
  let lo_r = r1.min(r2)
  let hi_r = r1.max(r2)
  let lo_c = c1.min(c2)
  let hi_c = c1.max(c2)
  let sid = self.ensure_sheet(sheet_name)
  let anchor_key = CellKey::{ sheet_id: sid, row: anchor.row, col: anchor.col, }
  let values : Array[@store.CellValue] = []
  let footprint : Array[CellKey] = []
  let mut visited = 0L
  for r in lo_r..<=hi_r {
    for c in lo_c..<=hi_c {
      match cancel {
        Some(tok) if (visited & 4095L) == 0L =>
          self.run_array_guard(() => tok.check())
        _ => ()
      }
      values.push(self.raw_grid_value(sid, r, c))
      if r != anchor.row || c != anchor.col {
        footprint.push(CellKey::{ sheet_id: sid, row: r, col: c, })
      }
      visited += 1L
    }
  }
  // Commit ownership only after cancellation checks and value materialization succeed.
  match self.formulas.get(anchor_key) {
    Some(entry) => {
      for old_ck in entry.spill_footprint {
        if self.spill_owner.get(old_ck) == Some(anchor_key) {
          self.spill_owner.remove(old_ck)
        }
      }
      entry.spill_footprint = footprint
    }
    None => ()
  }
  for ck in footprint {
    self.spill_owner[ck] = anchor_key
  }
  self.put_spill_region(anchor_key, SpillRegion::{
    anchor: make_coord(lo_r, lo_c),
    rows: hi_r - lo_r + 1,
    cols: hi_c - lo_c + 1,
    values: ReadOnlyArray::from_array(values),
  })
  ignore(self.next_rev())
  self.last_array_visited_coords_val = visited
  self.last_array_error_val = None
}
