///|
/// Merge-range transformation helpers for structural row and column edits.

///|
fn merge_ranges_overlap(a : MergeRange, b : MergeRange) -> Bool {
  a.start.row <= b.end.row &&
  a.end.row >= b.start.row &&
  a.start.col <= b.end.col &&
  a.end.col >= b.start.col
}

///|
fn map_span_insert(
  start : Int32,
  end : Int32,
  at : Int32,
  count : Int32,
) -> (Int32, Int32) {
  if end < at {
    (start, end)
  } else if start >= at {
    (start + count, end + count)
  } else {
    (start, end + count)
  }
}

///|
fn map_span_delete(
  start : Int32,
  end : Int32,
  at : Int32,
  count : Int32,
) -> (Int32, Int32)? {
  let del_end = at + count - 1
  if end < at {
    Some((start, end))
  } else if start > del_end {
    Some((start - count, end - count))
  } else {
    let next_start = if start < at { start } else { at }
    let next_end = if end > del_end { end - count } else { at - 1 }
    if next_start > next_end {
      None
    } else {
      Some((next_start, next_end))
    }
  }
}

///|
fn map_pos_move(
  old_pos : Int32,
  from : Int32,
  count : Int32,
  to : Int32,
) -> Int32 {
  let from_end = from + count - 1
  if old_pos >= from && old_pos <= from_end {
    to + (old_pos - from)
  } else {
    // Position in the sequence with [from, from_end] removed.
    let rem_pos = if old_pos < from { old_pos } else { old_pos - count }
    if rem_pos < to {
      rem_pos
    } else {
      rem_pos + count
    }
  }
}

///|
fn map_span_move(
  start : Int32,
  end : Int32,
  from : Int32,
  count : Int32,
  to : Int32,
) -> (Int32, Int32)? {
  // Keep a merge range only when every original entry in [start, end] remains
  // contiguous in exact original order after the move.
  let new_start = map_pos_move(start, from, count, to)
  for i in 1..<(end - start + 1) {
    if map_pos_move(start + i, from, count, to) != new_start + i {
      return None
    }
  }
  Some((new_start, new_start + (end - start)))
}

///|
fn update_merges_insert_rows(
  merges : ReadOnlyArray[MergeRange],
  at : Int32,
  count : Int32,
) -> ReadOnlyArray[MergeRange] {
  if merges.is_empty() || count <= 0 {
    return merges
  }
  let out : Array[MergeRange] = Array(capacity=merges.length())
  for mr in merges {
    let (r1, r2) = map_span_insert(mr.start.row, mr.end.row, at, count)
    out.push(MergeRange::{
      start: CellCoord::{ row: r1, col: mr.start.col, },
      end: CellCoord::{ row: r2, col: mr.end.col, },
    })
  }
  ReadOnlyArray::from_array(out)
}

///|
fn update_merges_delete_rows(
  merges : ReadOnlyArray[MergeRange],
  at : Int32,
  count : Int32,
) -> ReadOnlyArray[MergeRange] {
  if merges.is_empty() || count <= 0 {
    return merges
  }
  let out : Array[MergeRange] = []
  for mr in merges {
    if map_span_delete(mr.start.row, mr.end.row, at, count) is Some((r1, r2)) {
      out.push(MergeRange::{
        start: CellCoord::{ row: r1, col: mr.start.col, },
        end: CellCoord::{ row: r2, col: mr.end.col, },
      })
    }
  }
  ReadOnlyArray::from_array(out)
}

///|
fn update_merges_move_rows(
  merges : ReadOnlyArray[MergeRange],
  from : Int32,
  count : Int32,
  to : Int32,
) -> ReadOnlyArray[MergeRange] {
  if merges.is_empty() || count <= 0 {
    return merges
  }
  let out : Array[MergeRange] = []
  for mr in merges {
    if map_span_move(mr.start.row, mr.end.row, from, count, to)
      is Some((r1, r2)) {
      out.push(MergeRange::{
        start: CellCoord::{ row: r1, col: mr.start.col, },
        end: CellCoord::{ row: r2, col: mr.end.col, },
      })
    }
  }
  ReadOnlyArray::from_array(out)
}

///|
fn update_merges_insert_cols(
  merges : ReadOnlyArray[MergeRange],
  at : Int32,
  count : Int32,
) -> ReadOnlyArray[MergeRange] {
  if merges.is_empty() || count <= 0 {
    return merges
  }
  let out : Array[MergeRange] = Array(capacity=merges.length())
  for mr in merges {
    let (c1, c2) = map_span_insert(mr.start.col, mr.end.col, at, count)
    out.push(MergeRange::{
      start: CellCoord::{ row: mr.start.row, col: c1, },
      end: CellCoord::{ row: mr.end.row, col: c2, },
    })
  }
  ReadOnlyArray::from_array(out)
}

///|
fn update_merges_delete_cols(
  merges : ReadOnlyArray[MergeRange],
  at : Int32,
  count : Int32,
) -> ReadOnlyArray[MergeRange] {
  if merges.is_empty() || count <= 0 {
    return merges
  }
  let out : Array[MergeRange] = []
  for mr in merges {
    if map_span_delete(mr.start.col, mr.end.col, at, count) is Some((c1, c2)) {
      out.push(MergeRange::{
        start: CellCoord::{ row: mr.start.row, col: c1, },
        end: CellCoord::{ row: mr.end.row, col: c2, },
      })
    }
  }
  ReadOnlyArray::from_array(out)
}

///|
fn update_merges_move_cols(
  merges : ReadOnlyArray[MergeRange],
  from : Int32,
  count : Int32,
  to : Int32,
) -> ReadOnlyArray[MergeRange] {
  if merges.is_empty() || count <= 0 {
    return merges
  }
  let out : Array[MergeRange] = []
  for mr in merges {
    if map_span_move(mr.start.col, mr.end.col, from, count, to)
      is Some((c1, c2)) {
      out.push(MergeRange::{
        start: CellCoord::{ row: mr.start.row, col: c1, },
        end: CellCoord::{ row: mr.end.row, col: c2, },
      })
    }
  }
  ReadOnlyArray::from_array(out)
}
