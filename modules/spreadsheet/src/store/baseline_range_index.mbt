///|
/// Lazy sparse row-sorted / column-sorted range index cached on immutable
/// `LoadedSheetBaseline` instances so large-area rectangular queries on
/// un-materialized baseline sheets run in `O(log R + Δ)` / `O(log C + Δ)`
/// instead of scanning all `N` baseline cells.

///|
priv struct SparseAxisBucket {
  key : Int32
  entries : Array[(Int32, CellRecord)]
}

///|
priv struct SparseBaselineIndex {
  mut by_row : Array[SparseAxisBucket]?
  mut by_col : Array[SparseAxisBucket]?
}

///|
fn SparseBaselineIndex::empty() -> SparseBaselineIndex {
  { by_row: None, by_col: None, }
}

///|
fn build_axis_buckets(
  cells : @immut_hashmap.HashMap[CellCoord, CellRecord],
  group_by_row : Bool,
) -> Array[SparseAxisBucket] {
  let groups : Map[Int32, Array[(Int32, CellRecord)]] = Map([])
  cells.each((coord, rec) => {
    let (major, minor) = if group_by_row {
      (coord.row, coord.col)
    } else {
      (coord.col, coord.row)
    }
    match groups.get(major) {
      Some(list) => list.push((minor, rec))
      None => groups[major] = [(minor, rec)]
    }
  })
  let buckets : Array[SparseAxisBucket] = Array(capacity=groups.length())
  for key, entries in groups {
    entries.sort_by((a, b) => a.0.compare(b.0))
    buckets.push({ key, entries, })
  }
  buckets.sort_by((a, b) => a.key.compare(b.key))
  buckets
}

///|
fn lower_bound_buckets(
  buckets : Array[SparseAxisBucket],
  target : Int32,
) -> Int32 {
  let mut lo = 0
  let mut hi = buckets.length()
  while lo < hi {
    let mid = lo + (hi - lo) / 2
    if buckets[mid].key < target {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  lo
}

///|
fn lower_bound_entries(
  entries : Array[(Int32, CellRecord)],
  target : Int32,
) -> Int32 {
  let mut lo = 0
  let mut hi = entries.length()
  while lo < hi {
    let mid = lo + (hi - lo) / 2
    if entries[mid].0 < target {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  lo
}

///|
fn scan_axis_buckets(
  buckets : Array[SparseAxisBucket],
  major_lo : Int32,
  major_hi : Int32,
  minor_lo : Int32,
  minor_hi : Int32,
  f : (CellCoord, CellRecord) -> Unit,
) -> Unit {
  let mut bi = lower_bound_buckets(buckets, major_lo)
  let blen = buckets.length()
  while bi < blen {
    let bucket = buckets[bi]
    if bucket.key > major_hi {
      break
    }
    let entries = bucket.entries
    let mut ei = lower_bound_entries(entries, minor_lo)
    let elen = entries.length()
    while ei < elen {
      let (minor, rec) = entries[ei]
      if minor > minor_hi {
        break
      }
      f(rec.coord, rec)
      ei += 1
    }
    bi += 1
  }
}

///|
fn LoadedSheetBaseline::ensure_range_index(
  self : LoadedSheetBaseline,
) -> SparseBaselineIndex {
  match self.range_index {
    Some(idx) => idx
    None => {
      let idx = SparseBaselineIndex::empty()
      self.range_index = Some(idx)
      idx
    }
  }
}

///|
fn LoadedSheetBaseline::for_each_range_indexed(
  self : LoadedSheetBaseline,
  row_lo : Int32,
  col_lo : Int32,
  row_hi : Int32,
  col_hi : Int32,
  f : (CellCoord, CellRecord) -> Unit,
) -> Unit {
  let idx = self.ensure_range_index()
  let row_span = row_hi.to_int64() - row_lo.to_int64() + 1L
  let col_span = col_hi.to_int64() - col_lo.to_int64() + 1L
  if row_span <= col_span {
    let rows = match idx.by_row {
      Some(r) => r
      None => {
        let built = build_axis_buckets(self.cells, true)
        idx.by_row = Some(built)
        built
      }
    }
    scan_axis_buckets(rows, row_lo, row_hi, col_lo, col_hi, f)
  } else {
    let cols = match idx.by_col {
      Some(c) => c
      None => {
        let built = build_axis_buckets(self.cells, false)
        idx.by_col = Some(built)
        built
      }
    }
    scan_axis_buckets(cols, col_lo, col_hi, row_lo, row_hi, f)
  }
}
