///|
/// Reversible persistent structural-grid helpers on `SheetState`.
/// Materializes a persistent `SheetGrid` lazily on the first structural edit
/// so pure cell-edit workloads keep zero structural allocation overhead.

///|
fn merge_min_opt(prev : Int32?, next : Int32) -> Int32? {
  match prev {
    Some(p) => Some(p.min(next))
    None => Some(next)
  }
}

///|
fn SheetState::ensure_structural_grid(self : SheetState) -> SheetGrid {
  match self.structural_grid {
    Some(g) => g.grid
    None => {
      let mut max_r = 0
      let mut max_c = 0
      let cells : Array[(CellCoord, CellRecord)] = []
      self.each_cell((coord, rec) => {
        if coord.row > max_r {
          max_r = coord.row
        }
        if coord.col > max_c {
          max_c = coord.col
        }
        cells.push((coord, rec))
      })
      for mr in self.merge_ranges() {
        if mr.end.row > max_r {
          max_r = mr.end.row
        }
        if mr.end.col > max_c {
          max_c = mr.end.col
        }
      }
      let mut grid = SheetGrid::with_dimensions(rows=max_r, cols=max_c)
      for pair in cells {
        let (next_g, _) = grid.set_cell(pair.0.row, pair.0.col, pair.1)
        grid = next_g
      }
      let merges = self.merge_ranges()
      if !merges.is_empty() {
        grid = SheetGrid::{
          config: grid.config,
          row_axis: grid.row_axis,
          col_axis: grid.col_axis,
          next_row_id: grid.next_row_id,
          next_col_id: grid.next_col_id,
          columns: grid.columns,
          merge_ranges: merges,
          structural_revision: grid.structural_revision,
        }
      }
      grid
    }
  }
}

///|

///|
/// Persistent O(1)-push structural-sharing log of worksheet axis operations.
#derive(Debug, Eq)
pub enum SheetAxisOpLog {
  Empty
  Snoc(
    prev~ : SheetAxisOpLog,
    op~ : SheetAxisOp,
    len~ : Int32,
    digest~ : UInt64,
  )
}

///|
const AXIS_OP_FNV_OFFSET : UInt64 = 0xcbf29ce484222325UL

///|
const AXIS_OP_FNV_PRIME : UInt64 = 0x100000001b3UL

///|
fn axis_op_fnv_u64(hash : UInt64, value : UInt64) -> UInt64 {
  let mut h = hash
  for i in 0..<8 {
    let byte = (value >> (i * 8)) & 0xffUL
    h = (h ^ byte) * AXIS_OP_FNV_PRIME
  }
  h
}

///|
fn axis_op_fnv_i32(hash : UInt64, value : Int32) -> UInt64 {
  axis_op_fnv_u64(hash, value.reinterpret_as_uint().to_uint64())
}

///|
fn hash_axis_op(hash : UInt64, op : SheetAxisOp) -> UInt64 {
  match op {
    InsertRows(at~, count~) =>
      axis_op_fnv_i32(axis_op_fnv_i32(axis_op_fnv_u64(hash, 1UL), at), count)
    DeleteRows(at~, count~) =>
      axis_op_fnv_i32(axis_op_fnv_i32(axis_op_fnv_u64(hash, 2UL), at), count)
    MoveRows(from~, count~, to~) =>
      axis_op_fnv_i32(
        axis_op_fnv_i32(
          axis_op_fnv_i32(axis_op_fnv_u64(hash, 3UL), from),
          count,
        ),
        to,
      )
    InsertCols(at~, count~) =>
      axis_op_fnv_i32(axis_op_fnv_i32(axis_op_fnv_u64(hash, 4UL), at), count)
    DeleteCols(at~, count~) =>
      axis_op_fnv_i32(axis_op_fnv_i32(axis_op_fnv_u64(hash, 5UL), at), count)
    MoveCols(from~, count~, to~) =>
      axis_op_fnv_i32(
        axis_op_fnv_i32(
          axis_op_fnv_i32(axis_op_fnv_u64(hash, 6UL), from),
          count,
        ),
        to,
      )
  }
}

///|
/// Return the empty `SheetAxisOpLog`.
pub fn SheetAxisOpLog::empty() -> SheetAxisOpLog {
  Empty
}

///|
/// Return whether this axis operation log contains no entries.
pub fn SheetAxisOpLog::is_empty(self : SheetAxisOpLog) -> Bool {
  self is Empty
}

///|
/// Return the number of operations recorded in O(1).
pub fn SheetAxisOpLog::length(self : SheetAxisOpLog) -> Int32 {
  match self {
    Empty => 0
    Snoc(len~, ..) => len
  }
}

///|
/// Return the rolling 64-bit FNV-1a digest of the operation sequence in O(1).
pub fn SheetAxisOpLog::digest(self : SheetAxisOpLog) -> UInt64 {
  match self {
    Empty => AXIS_OP_FNV_OFFSET
    Snoc(digest~, ..) => digest
  }
}

///|
/// Append `op` in O(1) without copying prior entries.
pub fn SheetAxisOpLog::push(
  self : SheetAxisOpLog,
  op : SheetAxisOp,
) -> SheetAxisOpLog {
  Snoc(
    prev=self,
    op~,
    len=self.length() + 1,
    digest=hash_axis_op(self.digest(), op),
  )
}

///|
/// Materialize operations in chronological order (oldest first).
pub fn SheetAxisOpLog::to_array(self : SheetAxisOpLog) -> Array[SheetAxisOp] {
  let out : Array[SheetAxisOp] = Array(capacity=self.length())
  let mut cur = self
  while cur is Snoc(prev~, op~, ..) {
    out.push(op)
    cur = prev
  }
  let mut left = 0
  let mut right = out.length() - 1
  while left < right {
    let tmp = out[left]
    out[left] = out[right]
    out[right] = tmp
    left += 1
    right -= 1
  }
  out
}

///|
fn SheetState::with_structural_state(
  self : SheetState,
  grid : SheetGrid,
  min_row : Int32?,
  min_col : Int32?,
  axis_op : SheetAxisOp,
) -> SheetState {
  let next_formula_index = if self.formula_index().is_empty() {
    Some(SheetFormulaIndex::empty())
  } else {
    let arr : Array[(CellCoord, FormulaCell)] = []
    LiveSpanCursor::for_each_range(grid, 1, 1, MAX_ROW, MAX_COL, cell => {
      if cell.record.formula is Some(fc) {
        arr.push((cell.record.coord, fc))
      }
    })
    Some(SheetFormulaIndex::from_formulas(ReadOnlyArray::from_array(arr)))
  }
  SheetState::{
    id: self.id,
    sheet_id: self.sheet_id,
    name: self.name,
    part_path: self.part_path,
    local_baseline: self.local_baseline,
    source_cache: self.source_cache,
    cache_index: self.cache_index,
    locally_loaded: true,
    edited_cells: self.edited_cells,
    edited_cell_count: self.edited_cell_count,
    formula_overrides: self.formula_overrides,
    dirty_coords: self.dirty_coords,
    dirty: true,
    local_formula_index: next_formula_index,
    structural_grid: Some(GridBox::{ grid, }),
    min_struct_row: min_row,
    min_struct_col: min_col,
    axis_op_log: self.axis_op_log.push(axis_op),
  }
}

///|
/// Return the persistent O(1)-push structural axis operation log for this worksheet snapshot.
pub fn SheetState::axis_op_log(self : SheetState) -> SheetAxisOpLog {
  self.axis_op_log
}

///|
/// Return the ordered structural axis operations applied to this worksheet snapshot.
pub fn SheetState::axis_ops(self : SheetState) -> ReadOnlyArray[SheetAxisOp] {
  ReadOnlyArray::from_array(self.axis_op_log.to_array())
}

///|
/// Return whether this worksheet snapshot has undergone structural row/column edits.
pub fn SheetState::has_structural_change(self : SheetState) -> Bool {
  self.structural_grid is Some(_)
}

///|
/// Return the smallest 1-based row touched by structural edits on this worksheet.
pub fn SheetState::min_structural_row(self : SheetState) -> Int32? {
  self.min_struct_row
}

///|
/// Return the smallest 1-based column touched by structural edits on this worksheet.
pub fn SheetState::min_structural_col(self : SheetState) -> Int32? {
  self.min_struct_col
}

///|
/// Return the persistent structural `SheetGrid` if materialized.
pub fn SheetState::structural_grid_opt(self : SheetState) -> SheetGrid? {
  self.structural_grid.map(b => b.grid)
}

///|
fn is_non_empty_live_record(rec : CellRecord) -> Bool {
  !(rec.value is Empty) || rec.formula is Some(_) || rec.style_index is Some(_)
}

///|
/// Return an O(1) upper bound on the number of stored cells on this worksheet
/// when backed by HAMT overlays, or `None` when backed by a materialized `SheetGrid`.
pub fn SheetState::populated_cell_upper_bound(self : SheetState) -> Int64? {
  match self.structural_grid {
    Some(_) => None
    None => {
      let base_len = match self.baseline() {
        Some(b) => b.cell_count.to_int64()
        None => 0L
      }
      Some(base_len + self.edited_cell_count.to_int64())
    }
  }
}

///|
/// Iterate every stored cell inside `(r1, c1)..=(r2, c2)` sparsely without
/// scanning empty cells.
pub fn SheetState::for_each_range(
  self : SheetState,
  r1 : Int32,
  c1 : Int32,
  r2 : Int32,
  c2 : Int32,
  f : (CellCoord, CellRecord) -> Unit,
) -> Unit {
  if r1 > r2 || c1 > c2 || r2 < 1 || c2 < 1 || r1 > MAX_ROW || c1 > MAX_COL {
    return
  }
  let row_lo = r1.max(1)
  let row_hi = r2.min(MAX_ROW)
  let col_lo = c1.max(1)
  let col_hi = c2.min(MAX_COL)
  match self.structural_grid {
    Some(g) =>
      LiveSpanCursor::for_each_range(g.grid, row_lo, col_lo, row_hi, col_hi, cell => {
        f(cell.record.coord, cell.record)
      })
    None => {
      let total_populated = match self.populated_cell_upper_bound() {
        Some(n) => n
        None => 0L
      }
      if total_populated == 0L {
        return
      }
      if row_lo == row_hi && col_lo == col_hi {
        let coord = CellCoord::{ row: row_lo, col: col_lo, }
        if self.cell(coord) is Some(rec) {
          f(coord, rec)
        }
        return
      }
      let area = (row_hi.to_int64() - row_lo.to_int64() + 1L) *
        (col_hi.to_int64() - col_lo.to_int64() + 1L)
      // Constant-bounded point probe when the rectangle is small (<= 1024 cells)
      // and strictly smaller than the sheet's stored cell count.
      if area <= 1024L && area < total_populated {
        for r in row_lo..<=row_hi {
          for c in col_lo..<=col_hi {
            let coord = CellCoord::{ row: r, col: c, }
            if self.cell(coord) is Some(rec) {
              f(coord, rec)
            }
          }
        }
        return
      }
      match self.baseline() {
        Some(base) if base.cell_count > 256 => {
          base.for_each_range_indexed(row_lo, col_lo, row_hi, col_hi, (
            coord,
            rec,
          ) => if !self.edited_cells.contains(coord) { f(coord, rec) })
          if !self.edited_cells.is_empty() {
            if area < self.edited_cell_count.to_int64() && area <= 4096L {
              for r in row_lo..<=row_hi {
                for c in col_lo..<=col_hi {
                  let coord = CellCoord::{ row: r, col: c, }
                  if self.edited_cells.get(coord) is Some(rec) {
                    f(coord, rec)
                  }
                }
              }
            } else {
              self.edited_cells.each((coord, rec) => {
                if coord.row >= row_lo &&
                  coord.row <= row_hi &&
                  coord.col >= col_lo &&
                  coord.col <= col_hi {
                  f(coord, rec)
                }
              })
            }
          }
        }
        _ =>
          self.each_cell((coord, rec) => {
            if coord.row >= row_lo &&
              coord.row <= row_hi &&
              coord.col >= col_lo &&
              coord.col <= col_hi {
              f(coord, rec)
            }
          })
      }
    }
  }
}

///|
/// Return whether any non-empty live cell (value, formula, or style) exists in rows `[r1, r2]`.
pub fn SheetState::has_live_cell_in_rows(
  self : SheetState,
  r1 : Int32,
  r2 : Int32,
) -> Bool {
  if r1 > r2 || r2 < 1 || r1 > MAX_ROW {
    return false
  }
  let lo = r1.max(1)
  let hi = r2.min(MAX_ROW)
  let mut found = false
  match self.structural_grid {
    Some(g) =>
      LiveSpanCursor::for_each_range(g.grid, lo, 1, hi, g.grid.col_axis.len(), cell => {
        if !found && is_non_empty_live_record(cell.record) {
          found = true
        }
      })
    None =>
      self.each_cell((coord, rec) => {
        if !found &&
          coord.row >= lo &&
          coord.row <= hi &&
          is_non_empty_live_record(rec) {
          found = true
        }
      })
  }
  found
}

///|
/// Return whether any non-empty live cell (value, formula, or style) exists in cols `[c1, c2]`.
pub fn SheetState::has_live_cell_in_cols(
  self : SheetState,
  c1 : Int32,
  c2 : Int32,
) -> Bool {
  if c1 > c2 || c2 < 1 || c1 > MAX_COL {
    return false
  }
  let lo = c1.max(1)
  let hi = c2.min(MAX_COL)
  let mut found = false
  match self.structural_grid {
    Some(g) =>
      LiveSpanCursor::for_each_range(g.grid, 1, lo, g.grid.row_axis.len(), hi, cell => {
        if !found && is_non_empty_live_record(cell.record) {
          found = true
        }
      })
    None =>
      self.each_cell((coord, rec) => {
        if !found &&
          coord.col >= lo &&
          coord.col <= hi &&
          is_non_empty_live_record(rec) {
          found = true
        }
      })
  }
  found
}

///|
/// Return whether any merge range intersects rows `[r1, r2]`.
pub fn SheetState::has_merge_in_rows(
  self : SheetState,
  r1 : Int32,
  r2 : Int32,
) -> Bool {
  if r1 > r2 {
    return false
  }
  for mr in self.merge_ranges() {
    if mr.end.row >= r1 && mr.start.row <= r2 {
      return true
    }
  }
  false
}

///|
/// Return whether any merge range intersects columns `[c1, c2]`.
pub fn SheetState::has_merge_in_cols(
  self : SheetState,
  c1 : Int32,
  c2 : Int32,
) -> Bool {
  if c1 > c2 {
    return false
  }
  for mr in self.merge_ranges() {
    if mr.end.col >= c1 && mr.start.col <= c2 {
      return true
    }
  }
  false
}

///|
/// Collect all live cell records inside rows `[at, at + count - 1]` in sorted order.
pub fn SheetState::collect_rows(
  self : SheetState,
  at : Int32,
  count : Int32,
) -> ReadOnlyArray[CellRecord] {
  if count <= 0 || at < 1 || at > MAX_ROW {
    return ReadOnlyArray::from_array([])
  }
  let end_r = if count > MAX_ROW - at + 1 { MAX_ROW } else { at + count - 1 }
  let out : Array[CellRecord] = []
  self.for_each_range(at, 1, end_r, MAX_COL, (_, rec) => out.push(rec))
  out.sort_by((a, b) => Compare::compare(a.coord, b.coord))
  ReadOnlyArray::from_array(out)
}

///|
/// Collect all live cell records inside columns `[at, at + count - 1]` in sorted order.
pub fn SheetState::collect_cols(
  self : SheetState,
  at : Int32,
  count : Int32,
) -> ReadOnlyArray[CellRecord] {
  if count <= 0 || at < 1 || at > MAX_COL {
    return ReadOnlyArray::from_array([])
  }
  let end_c = if count > MAX_COL - at + 1 { MAX_COL } else { at + count - 1 }
  let out : Array[CellRecord] = []
  self.for_each_range(1, at, MAX_ROW, end_c, (_, rec) => out.push(rec))
  out.sort_by((a, b) => Compare::compare(a.coord, b.coord))
  ReadOnlyArray::from_array(out)
}

///|
/// Return a copy of this worksheet with `count` blank rows inserted at 1-based row `at`.
pub fn SheetState::with_insert_rows(
  self : SheetState,
  at : Int32,
  count : Int32,
) -> SheetState {
  if count <= 0 {
    return self
  }
  let (next_g, _) = self.ensure_structural_grid().insert_rows(at, count)
  self.with_structural_state(
    next_g.trim_empty_tail(MAX_ROW, MAX_COL),
    merge_min_opt(self.min_struct_row, at.max(1)),
    self.min_struct_col,
    SheetAxisOp::InsertRows(at~, count~),
  )
}

///|
/// Return a copy of this worksheet with `count` rows deleted starting at 1-based row `at`,
/// along with the removed cell records sorted by coordinate.
pub fn SheetState::with_delete_rows(
  self : SheetState,
  at : Int32,
  count : Int32,
) -> (SheetState, ReadOnlyArray[CellRecord]) {
  if count <= 0 {
    return (self, ReadOnlyArray::from_array([]))
  }
  let deleted = self.collect_rows(at, count)
  let (next_g, _, _) = self.ensure_structural_grid().delete_rows(at, count)
  (
    self.with_structural_state(
      next_g,
      merge_min_opt(self.min_struct_row, at.max(1)),
      self.min_struct_col,
      SheetAxisOp::DeleteRows(at~, count~),
    ),
    deleted,
  )
}

///|
/// Return a copy of this worksheet with `count` rows moved from `from` to `to`.
pub fn SheetState::with_move_rows(
  self : SheetState,
  from : Int32,
  count : Int32,
  to : Int32,
) -> SheetState {
  if count <= 0 {
    return self
  }
  let mut grid = self.ensure_structural_grid()
  if from >= 1 && to >= 1 {
    let req_rows = (from + count - 1).max(to + count - 1)
    if grid.row_axis.len() < req_rows {
      let (expanded, _) = grid.insert_rows(
        grid.row_axis.len() + 1,
        req_rows - grid.row_axis.len(),
      )
      grid = expanded
    }
  }
  let (next_g, _) = grid.move_rows(from, count, to)
  self.with_structural_state(
    next_g,
    merge_min_opt(self.min_struct_row, from.min(to).max(1)),
    self.min_struct_col,
    SheetAxisOp::MoveRows(from~, count~, to~),
  )
}

///|
/// Return a copy of this worksheet with `count` blank columns inserted at 1-based column `at`.
pub fn SheetState::with_insert_cols(
  self : SheetState,
  at : Int32,
  count : Int32,
) -> SheetState {
  if count <= 0 {
    return self
  }
  let (next_g, _) = self.ensure_structural_grid().insert_cols(at, count)
  self.with_structural_state(
    next_g.trim_empty_tail(MAX_ROW, MAX_COL),
    self.min_struct_row,
    merge_min_opt(self.min_struct_col, at.max(1)),
    SheetAxisOp::InsertCols(at~, count~),
  )
}

///|
/// Return a copy of this worksheet with `count` columns deleted starting at 1-based column `at`,
/// along with the removed cell records sorted by coordinate.
pub fn SheetState::with_delete_cols(
  self : SheetState,
  at : Int32,
  count : Int32,
) -> (SheetState, ReadOnlyArray[CellRecord]) {
  if count <= 0 {
    return (self, ReadOnlyArray::from_array([]))
  }
  let deleted = self.collect_cols(at, count)
  let (next_g, _, _) = self.ensure_structural_grid().delete_cols(at, count)
  (
    self.with_structural_state(
      next_g,
      self.min_struct_row,
      merge_min_opt(self.min_struct_col, at.max(1)),
      SheetAxisOp::DeleteCols(at~, count~),
    ),
    deleted,
  )
}

///|
/// Return a copy of this worksheet with `count` columns moved from `from` to `to`.
pub fn SheetState::with_move_cols(
  self : SheetState,
  from : Int32,
  count : Int32,
  to : Int32,
) -> SheetState {
  if count <= 0 {
    return self
  }
  let mut grid = self.ensure_structural_grid()
  if from >= 1 && to >= 1 {
    let req_cols = (from + count - 1).max(to + count - 1)
    if grid.col_axis.len() < req_cols {
      let (expanded, _) = grid.insert_cols(
        grid.col_axis.len() + 1,
        req_cols - grid.col_axis.len(),
      )
      grid = expanded
    }
  }
  let (next_g, _) = grid.move_cols(from, count, to)
  self.with_structural_state(
    next_g,
    self.min_struct_row,
    merge_min_opt(self.min_struct_col, from.min(to).max(1)),
    SheetAxisOp::MoveCols(from~, count~, to~),
  )
}
