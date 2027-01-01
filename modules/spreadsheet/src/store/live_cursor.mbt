///|
/// Single authoritative read/iteration view over `SheetGrid`.
/// Resolves live `(row_id, col_id)` exclusively through `row_axis` and `col_axis` so
/// deleted rows/columns can never leak into reads, viewports, aggregations, or exports.

///|
/// Live cell yielded by `LiveSpanCursor` with rewritten logical coordinates.
#derive(Debug, Eq)
pub struct LiveCell {
  row : Int32
  col : Int32
  row_id : Int32
  col_id : Int32
  record : CellRecord
}

///|
/// Authoritative cursor reading live cells in one column over `[row_start, row_end]`.
struct LiveSpanCursor {
  grid : SheetGrid
  col_1based : Int32
  col_id : Int32
  col_store : ColumnStore?
  row_start : Int32
  row_end : Int32
}

///|
/// Construct a `LiveSpanCursor` over `(col_1based, row_start_1based..=row_end_1based)`.
pub fn LiveSpanCursor::new(
  grid : SheetGrid,
  col_1based : Int32,
  row_start_1based : Int32,
  row_end_1based : Int32,
) -> LiveSpanCursor {
  let lo = row_start_1based.max(1)
  let hi = row_end_1based.min(grid.row_axis.len())
  if lo > hi {
    return LiveSpanCursor::{
      grid,
      col_1based,
      col_id: -1,
      col_store: None,
      row_start: lo,
      row_end: hi,
    }
  }
  match grid.col_axis.id_at(col_1based) {
    None =>
      LiveSpanCursor::{
        grid,
        col_1based,
        col_id: -1,
        col_store: None,
        row_start: lo,
        row_end: hi,
      }
    Some(cid) =>
      LiveSpanCursor::{
        grid,
        col_1based,
        col_id: cid,
        col_store: grid.columns.get(cid),
        row_start: lo,
        row_end: hi,
      }
  }
}

///|
fn live_record_at(rec : CellRecord, row : Int32, col : Int32) -> CellRecord {
  CellRecord::{
    coord: CellCoord::{ row, col, },
    value: rec.value,
    raw_number_text: rec.raw_number_text,
    formula: rec.formula,
    style_index: rec.style_index,
    shared_string_index: rec.shared_string_index,
    locked: rec.locked,
    dirty: rec.dirty,
  }
}

///|
fn emit_strip_intersection(
  strip : StripBlock,
  strip_key : Int32,
  strip_height : Int32,
  log_run_start : Int32,
  run_start_id : Int32,
  run_end_id : Int32,
  col_1based : Int32,
  col_id : Int32,
  f : (LiveCell) -> Unit,
) -> Unit {
  let strip_base = strip_key * strip_height
  let local_lo = (run_start_id - strip_base).max(0)
  let local_hi = (run_end_id - strip_base).min(strip_height - 1)
  strip.each_slot_in_bounds(local_lo, local_hi, (slot, rec) => {
    let row_id = strip_base + slot
    let log_row = log_run_start + (row_id - run_start_id)
    f(LiveCell::{
      row: log_row,
      col: col_1based,
      row_id,
      col_id,
      record: live_record_at(rec, log_row, col_1based),
    })
  })
}

///|
/// Iterate every live occupied cell inside this cursor window in ascending logical row order.
pub fn LiveSpanCursor::each(
  self : LiveSpanCursor,
  f : (LiveCell) -> Unit,
) -> Unit {
  let col_store = match self.col_store {
    Some(cs) => cs
    None => return
  }
  if self.row_start > self.row_end || col_store.is_empty() {
    return
  }
  let h = self.grid.config.strip_height
  let occupied_count = col_store.strip_count()
  self.grid.row_axis.each_run_in_range(self.row_start, self.row_end, (
    log_run_start,
    run_start_id,
    run_len,
  ) => {
    let run_end_id = run_start_id + run_len - 1
    let strip_lo = run_start_id / h
    let strip_hi = run_end_id / h
    if strip_hi - strip_lo + 1 <= 2 * occupied_count {
      for sk in strip_lo..<=strip_hi {
        if col_store.strips.get(sk) is Some(strip) {
          emit_strip_intersection(
            strip,
            sk,
            h,
            log_run_start,
            run_start_id,
            run_end_id,
            self.col_1based,
            self.col_id,
            f,
          )
        }
      }
    } else {
      let matching : Array[(Int32, StripBlock)] = []
      col_store.strips.each((sk, strip) => {
        if sk >= strip_lo && sk <= strip_hi {
          matching.push((sk, strip))
        }
      })
      matching.sort_by((a, b) => a.0.compare(b.0))
      for pair in matching {
        emit_strip_intersection(
          pair.1,
          pair.0,
          h,
          log_run_start,
          run_start_id,
          run_end_id,
          self.col_1based,
          self.col_id,
          f,
        )
      }
    }
  })
}

///|
/// Collect all live cells yielded by this cursor into an array.
pub fn LiveSpanCursor::collect(self : LiveSpanCursor) -> Array[LiveCell] {
  let out : Array[LiveCell] = []
  self.each(cell => out.push(cell))
  out
}

///|
/// Visit every live occupied cell in rectangle `(r1, c1)..=(r2, c2)` by delegating
/// each populated live column to `LiveSpanCursor`.
pub fn LiveSpanCursor::for_each_range(
  grid : SheetGrid,
  r1 : Int32,
  c1 : Int32,
  r2 : Int32,
  c2 : Int32,
  f : (LiveCell) -> Unit,
) -> Unit {
  let row_lo = r1.max(1)
  let row_hi = r2.min(grid.row_axis.len())
  let col_lo = c1.max(1)
  let col_hi = c2.min(grid.col_axis.len())
  if row_lo > row_hi || col_lo > col_hi || grid.columns.is_empty() {
    return
  }
  grid.col_axis.each_run_in_range(col_lo, col_hi, (
    log_col_start,
    col_id_start,
    len,
  ) => {
    for off in 0..<len {
      let col_id = col_id_start + off
      if grid.columns.contains(col_id) {
        let log_col = log_col_start + off
        LiveSpanCursor::{
          grid,
          col_1based: log_col,
          col_id,
          col_store: grid.columns.get(col_id),
          row_start: row_lo,
          row_end: row_hi,
        }.each(f)
      }
    }
  })
}

///|
fn strip_has_live_in_bounds(
  strip : StripBlock,
  local_lo : Int32,
  local_hi : Int32,
) -> Bool {
  if local_lo > local_hi {
    return false
  }
  match strip {
    Sparse(entries~) => {
      let start_idx = find_sparse_slot(entries, local_lo)
      start_idx < entries.length() && entries[start_idx].0 <= local_hi
    }
    Dense(slots~, ..) => {
      let lo = local_lo.max(0)
      let hi = local_hi.min(slots.length() - 1)
      for slot in lo..<=hi {
        if slots[slot] is Some(_) {
          return true
        }
      }
      false
    }
  }
}

///|
/// Return whether at least one live occupied cell exists inside `(r1, c1)..=(r2, c2)`.
/// Stops on the first match and touches only populated strips without scanning empty rows.
pub fn LiveSpanCursor::has_any_in_range(
  grid : SheetGrid,
  r1 : Int32,
  c1 : Int32,
  r2 : Int32,
  c2 : Int32,
) -> Bool {
  let row_lo = r1.max(1)
  let row_hi = r2.min(grid.row_axis.len())
  let col_lo = c1.max(1)
  let col_hi = c2.min(grid.col_axis.len())
  if row_lo > row_hi || col_lo > col_hi || grid.columns.is_empty() {
    return false
  }
  let h = grid.config.strip_height
  let mut found = false
  grid.col_axis.each_run_in_range(col_lo, col_hi, (
    _log_col_start,
    col_id_start,
    len,
  ) => {
    if found {
      return
    }
    for off in 0..<len {
      if found {
        return
      }
      let col_id = col_id_start + off
      let col_store = match grid.columns.get(col_id) {
        Some(cs) => cs
        None => continue
      }
      if col_store.is_empty() {
        continue
      }
      let occupied_count = col_store.strip_count()
      grid.row_axis.each_run_in_range(row_lo, row_hi, (
        _log_run_start,
        run_start_id,
        run_len,
      ) => {
        if found {
          return
        }
        let run_end_id = run_start_id + run_len - 1
        let strip_lo = run_start_id / h
        let strip_hi = run_end_id / h
        if strip_hi - strip_lo + 1 <= 2 * occupied_count {
          for sk in strip_lo..<=strip_hi {
            if col_store.strips.get(sk) is Some(strip) {
              let strip_base = sk * h
              let local_lo = (run_start_id - strip_base).max(0)
              let local_hi = (run_end_id - strip_base).min(h - 1)
              if strip_has_live_in_bounds(strip, local_lo, local_hi) {
                found = true
                return
              }
            }
          }
        } else {
          col_store.strips.each((sk, strip) => {
            if found || sk < strip_lo || sk > strip_hi {
              return
            }
            let strip_base = sk * h
            let local_lo = (run_start_id - strip_base).max(0)
            let local_hi = (run_end_id - strip_base).min(h - 1)
            if strip_has_live_in_bounds(strip, local_lo, local_hi) {
              found = true
            }
          })
        }
      })
    }
  })
  found
}

///|
/// Return whether any live occupied cell lies beyond `(max_row, max_col)`.
pub fn LiveSpanCursor::has_any_beyond_bounds(
  grid : SheetGrid,
  max_row : Int32,
  max_col : Int32,
) -> Bool {
  let row_len = grid.row_axis.len()
  let col_len = grid.col_axis.len()
  let row_overflow = row_len > max_row &&
    LiveSpanCursor::has_any_in_range(grid, max_row + 1, 1, row_len, col_len)
  if row_overflow {
    return true
  }
  col_len > max_col &&
  LiveSpanCursor::has_any_in_range(grid, 1, max_col + 1, row_len, col_len)
}

///|
/// Read the live cell record at 1-based logical `(row, col)` via `LiveSpanCursor`.
pub fn SheetGrid::get_cell(
  self : SheetGrid,
  row : Int32,
  col : Int32,
) -> CellRecord? {
  let mut found : CellRecord? = None
  LiveSpanCursor::new(self, col, row, row).each(cell => {
    found = Some(cell.record)
  })
  found
}

///|
/// Return all live cells inside `(r1, c1)..=(r2, c2)` via `LiveSpanCursor`.
pub fn SheetGrid::query_viewport(
  self : SheetGrid,
  r1 : Int32,
  c1 : Int32,
  r2 : Int32,
  c2 : Int32,
) -> Array[(CellCoord, CellRecord)] {
  let out : Array[(CellCoord, CellRecord)] = []
  LiveSpanCursor::for_each_range(self, r1, c1, r2, c2, cell => {
    out.push((cell.record.coord, cell.record))
  })
  out
}

///|
/// Compute the exact integer sum across numeric cells inside `(r1, c1)..=(r2, c2)`
/// via `LiveSpanCursor`.
pub fn SheetGrid::sum_int_range(
  self : SheetGrid,
  r1 : Int32,
  c1 : Int32,
  r2 : Int32,
  c2 : Int32,
) -> Int64 {
  let mut total = 0L
  LiveSpanCursor::for_each_range(self, r1, c1, r2, c2, cell => {
    match cell.record.value {
      Number(v) => total += v.to_int64()
      _ => ()
    }
  })
  total
}

///|
/// Export all live cells sorted by live logical `(row, col)` via `LiveSpanCursor`.
pub fn SheetGrid::export_rows(
  self : SheetGrid,
) -> Array[(CellCoord, CellRecord)] {
  let out = self.query_viewport(1, 1, self.row_axis.len(), self.col_axis.len())
  out.sort_by((a, b) => Compare::compare(a.0, b.0))
  out
}
