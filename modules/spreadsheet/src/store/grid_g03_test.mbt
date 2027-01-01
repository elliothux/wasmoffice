///|
/// G03 acceptance tests for `AxisTree`, `StripBlock`, `ColumnStore`,
/// `LiveSpanCursor`, and `SheetGrid` in `wasmoffice/spreadsheet/store`.

///|
fn mk_coord(row : Int32, col : Int32) -> @store.CellCoord {
  try! @store.CellCoord::new(row~, col~)
}

///|
fn make_int_record(row : Int32, col : Int32, v : Int64) -> @store.CellRecord {
  @store.CellRecord::new(
    coord=mk_coord(row, col),
    value=@store.CellValue::Number(v.to_double()),
  )
}

///|
fn make_text_record(row : Int32, col : Int32, s : String) -> @store.CellRecord {
  @store.CellRecord::new(
    coord=mk_coord(row, col),
    value=@store.CellValue::Text(s),
  )
}

///|
fn next_rng(state : Array[UInt64]) -> UInt64 {
  let mut x = state[0]
  x = x ^ (x << 13)
  x = x ^ (x >> 7)
  x = x ^ (x << 17)
  state[0] = x
  x
}

///|
fn rng_int(state : Array[UInt64], bound : Int32) -> Int32 {
  if bound <= 1 {
    return 0
  }
  (next_rng(state) % bound.to_int64().reinterpret_as_uint64())
  .reinterpret_as_int64()
  .to_int()
}

///|
/// Simple independent 2D array oracle for differential testing of `SheetGrid`.
priv struct OracleGrid {
  rows : Array[Array[@store.CellRecord?]]
  merges : Array[@store.MergeRange]
}

///|
fn OracleGrid::new(r : Int32, c : Int32) -> OracleGrid {
  let rows : Array[Array[@store.CellRecord?]] = Array(capacity=r)
  for _ in 0..<r {
    rows.push(Array::make(c, None))
  }
  OracleGrid::{ rows, merges: [], }
}

///|
fn OracleGrid::clone(self : OracleGrid) -> OracleGrid {
  let rows : Array[Array[@store.CellRecord?]] = Array(
    capacity=self.rows.length(),
  )
  for row in self.rows {
    rows.push(row.copy())
  }
  OracleGrid::{ rows, merges: self.merges.copy(), }
}

///|
fn OracleGrid::row_count(self : OracleGrid) -> Int32 {
  self.rows.length()
}

///|
fn OracleGrid::col_count(self : OracleGrid) -> Int32 {
  if self.rows.is_empty() {
    0
  } else {
    self.rows[0].length()
  }
}

///|
fn OracleGrid::ensure_size(self : OracleGrid, r : Int32, c : Int32) -> Unit {
  if c > self.col_count() {
    let add_c = c - self.col_count()
    for row in self.rows {
      for _ in 0..<add_c {
        row.push(None)
      }
    }
  }
  let target_c = self.col_count().max(c)
  while self.rows.length() < r {
    self.rows.push(Array::make(target_c, None))
  }
}

///|
fn OracleGrid::set_cell(
  self : OracleGrid,
  r : Int32,
  c : Int32,
  rec : @store.CellRecord,
) -> Unit {
  self.ensure_size(r, c)
  self.rows[r - 1][c - 1] = Some(
    @store.CellRecord::new(
      coord=mk_coord(r, c),
      value=rec.value,
      raw_number_text=rec.raw_number_text,
      formula=rec.formula,
      style_index=rec.style_index,
      shared_string_index=rec.shared_string_index,
      locked=rec.locked,
      dirty=rec.dirty,
    ),
  )
}

///|
fn OracleGrid::clear_cell(self : OracleGrid, r : Int32, c : Int32) -> Unit {
  if r >= 1 && r <= self.row_count() && c >= 1 && c <= self.col_count() {
    self.rows[r - 1][c - 1] = None
  }
}

///|
fn oracle_map_insert(
  s : Int32,
  e : Int32,
  at : Int32,
  cnt : Int32,
) -> (Int32, Int32) {
  if e < at {
    (s, e)
  } else if s >= at {
    (s + cnt, e + cnt)
  } else {
    (s, e + cnt)
  }
}

///|
fn oracle_map_delete(
  s : Int32,
  e : Int32,
  at : Int32,
  cnt : Int32,
) -> (Int32, Int32)? {
  let del_end = at + cnt - 1
  if e < at {
    Some((s, e))
  } else if s > del_end {
    Some((s - cnt, e - cnt))
  } else {
    let ns = if s < at { s } else { at }
    let ne = if e > del_end { e - cnt } else { at - 1 }
    if ns > ne {
      None
    } else {
      Some((ns, ne))
    }
  }
}

///|
fn oracle_pos_move(pos : Int32, from : Int32, cnt : Int32, to : Int32) -> Int32 {
  if pos >= from && pos <= from + cnt - 1 {
    to + (pos - from)
  } else {
    let rem = if pos < from { pos } else { pos - cnt }
    if rem < to {
      rem
    } else {
      rem + cnt
    }
  }
}

///|
fn oracle_map_move(
  s : Int32,
  e : Int32,
  from : Int32,
  cnt : Int32,
  to : Int32,
) -> (Int32, Int32)? {
  let ns = oracle_pos_move(s, from, cnt, to)
  for i in 1..<(e - s + 1) {
    if oracle_pos_move(s + i, from, cnt, to) != ns + i {
      return None
    }
  }
  Some((ns, ns + (e - s)))
}

///|
fn OracleGrid::insert_rows(self : OracleGrid, at : Int32, cnt : Int32) -> Unit {
  if cnt <= 0 {
    return
  }
  let pos = at.max(1).min(self.row_count() + 1)
  let cols = self.col_count()
  let next : Array[Array[@store.CellRecord?]] = []
  for i in 0..<(pos - 1) {
    next.push(self.rows[i])
  }
  for _ in 0..<cnt {
    next.push(Array::make(cols, None))
  }
  for i in (pos - 1)..<self.rows.length() {
    next.push(self.rows[i])
  }
  self.rows.clear()
  for row in next {
    self.rows.push(row)
  }
  let nm : Array[@store.MergeRange] = []
  for mr in self.merges {
    let (r1, r2) = oracle_map_insert(mr.start.row, mr.end.row, pos, cnt)
    nm.push(
      @store.MergeRange::new(
        mk_coord(r1, mr.start.col),
        mk_coord(r2, mr.end.col),
      ),
    )
  }
  self.merges.clear()
  for mr in nm {
    self.merges.push(mr)
  }
}

///|
fn OracleGrid::delete_rows(self : OracleGrid, at : Int32, cnt : Int32) -> Unit {
  let total = self.row_count()
  if cnt <= 0 || total == 0 || at > total || at + cnt - 1 < 1 {
    return
  }
  let lo = at.max(1)
  let hi = (at + cnt - 1).min(total)
  let actual = hi - lo + 1
  let next : Array[Array[@store.CellRecord?]] = []
  for i in 0..<(lo - 1) {
    next.push(self.rows[i])
  }
  for i in hi..<total {
    next.push(self.rows[i])
  }
  self.rows.clear()
  for row in next {
    self.rows.push(row)
  }
  let nm : Array[@store.MergeRange] = []
  for mr in self.merges {
    if oracle_map_delete(mr.start.row, mr.end.row, lo, actual) is Some((r1, r2)) {
      nm.push(
        @store.MergeRange::new(
          mk_coord(r1, mr.start.col),
          mk_coord(r2, mr.end.col),
        ),
      )
    }
  }
  self.merges.clear()
  for mr in nm {
    self.merges.push(mr)
  }
}

///|
fn OracleGrid::move_rows(
  self : OracleGrid,
  from : Int32,
  cnt : Int32,
  to : Int32,
) -> Unit {
  let total = self.row_count()
  if cnt <= 0 || from < 1 || from + cnt - 1 > total {
    return
  }
  let target = to.max(1).min(total - cnt + 1)
  if target == from {
    return
  }
  let moved : Array[Array[@store.CellRecord?]] = []
  let rem : Array[Array[@store.CellRecord?]] = []
  for i in 0..<total {
    if i >= from - 1 && i < from - 1 + cnt {
      moved.push(self.rows[i])
    } else {
      rem.push(self.rows[i])
    }
  }
  let next : Array[Array[@store.CellRecord?]] = []
  for i in 0..<(target - 1) {
    next.push(rem[i])
  }
  for row in moved {
    next.push(row)
  }
  for i in (target - 1)..<rem.length() {
    next.push(rem[i])
  }
  self.rows.clear()
  for row in next {
    self.rows.push(row)
  }
  let nm : Array[@store.MergeRange] = []
  for mr in self.merges {
    if oracle_map_move(mr.start.row, mr.end.row, from, cnt, target)
      is Some((r1, r2)) {
      nm.push(
        @store.MergeRange::new(
          mk_coord(r1, mr.start.col),
          mk_coord(r2, mr.end.col),
        ),
      )
    }
  }
  self.merges.clear()
  for mr in nm {
    self.merges.push(mr)
  }
}

///|
fn OracleGrid::insert_cols(self : OracleGrid, at : Int32, cnt : Int32) -> Unit {
  if cnt <= 0 {
    return
  }
  let pos = at.max(1).min(self.col_count() + 1)
  for ri in 0..<self.rows.length() {
    let old = self.rows[ri]
    let next : Array[@store.CellRecord?] = []
    for ci in 0..<(pos - 1) {
      next.push(old[ci])
    }
    for _ in 0..<cnt {
      next.push(None)
    }
    for ci in (pos - 1)..<old.length() {
      next.push(old[ci])
    }
    self.rows[ri] = next
  }
  let nm : Array[@store.MergeRange] = []
  for mr in self.merges {
    let (c1, c2) = oracle_map_insert(mr.start.col, mr.end.col, pos, cnt)
    nm.push(
      @store.MergeRange::new(
        mk_coord(mr.start.row, c1),
        mk_coord(mr.end.row, c2),
      ),
    )
  }
  self.merges.clear()
  for mr in nm {
    self.merges.push(mr)
  }
}

///|
fn OracleGrid::delete_cols(self : OracleGrid, at : Int32, cnt : Int32) -> Unit {
  let total = self.col_count()
  if cnt <= 0 || total == 0 || at > total || at + cnt - 1 < 1 {
    return
  }
  let lo = at.max(1)
  let hi = (at + cnt - 1).min(total)
  let actual = hi - lo + 1
  for ri in 0..<self.rows.length() {
    let old = self.rows[ri]
    let next : Array[@store.CellRecord?] = []
    for ci in 0..<(lo - 1) {
      next.push(old[ci])
    }
    for ci in hi..<total {
      next.push(old[ci])
    }
    self.rows[ri] = next
  }
  let nm : Array[@store.MergeRange] = []
  for mr in self.merges {
    if oracle_map_delete(mr.start.col, mr.end.col, lo, actual) is Some((c1, c2)) {
      nm.push(
        @store.MergeRange::new(
          mk_coord(mr.start.row, c1),
          mk_coord(mr.end.row, c2),
        ),
      )
    }
  }
  self.merges.clear()
  for mr in nm {
    self.merges.push(mr)
  }
}

///|
fn OracleGrid::move_cols(
  self : OracleGrid,
  from : Int32,
  cnt : Int32,
  to : Int32,
) -> Unit {
  let total = self.col_count()
  if cnt <= 0 || from < 1 || from + cnt - 1 > total {
    return
  }
  let target = to.max(1).min(total - cnt + 1)
  if target == from {
    return
  }
  for ri in 0..<self.rows.length() {
    let old = self.rows[ri]
    let moved : Array[@store.CellRecord?] = []
    let rem : Array[@store.CellRecord?] = []
    for ci in 0..<total {
      if ci >= from - 1 && ci < from - 1 + cnt {
        moved.push(old[ci])
      } else {
        rem.push(old[ci])
      }
    }
    let next : Array[@store.CellRecord?] = []
    for ci in 0..<(target - 1) {
      next.push(rem[ci])
    }
    for cell in moved {
      next.push(cell)
    }
    for ci in (target - 1)..<rem.length() {
      next.push(rem[ci])
    }
    self.rows[ri] = next
  }
  let nm : Array[@store.MergeRange] = []
  for mr in self.merges {
    if oracle_map_move(mr.start.col, mr.end.col, from, cnt, target)
      is Some((c1, c2)) {
      nm.push(
        @store.MergeRange::new(
          mk_coord(mr.start.row, c1),
          mk_coord(mr.end.row, c2),
        ),
      )
    }
  }
  self.merges.clear()
  for mr in nm {
    self.merges.push(mr)
  }
}

///|
fn oracle_overlaps(a : @store.MergeRange, b : @store.MergeRange) -> Bool {
  a.start.row <= b.end.row &&
  a.end.row >= b.start.row &&
  a.start.col <= b.end.col &&
  a.end.col >= b.start.col
}

///|
fn assert_grid_matches_oracle(
  grid : @store.SheetGrid,
  oracle : OracleGrid,
) -> Unit raise {
  let nr = oracle.row_count()
  let nc = oracle.col_count()
  assert_eq(grid.row_axis.len(), nr)
  assert_eq(grid.col_axis.len(), nc)
  let got_merges : Array[@store.MergeRange] = []
  for mr in grid.merge_ranges {
    got_merges.push(mr)
  }
  assert_eq(got_merges, oracle.merges)
  // Check exact forward/reverse AxisId bijection.
  for r in 1..<=nr {
    let rid = grid.row_axis.id_at(r).unwrap()
    assert_eq(grid.row_axis.logical_index_of(rid), Some(r))
  }
  for c in 1..<=nc {
    let cid = grid.col_axis.id_at(c).unwrap()
    assert_eq(grid.col_axis.logical_index_of(cid), Some(c))
  }
  // Point reads + full export + viewport + exact integer sum.
  let expected_export : Array[(@store.CellCoord, @store.CellRecord)] = []
  let mut expected_sum = 0L
  for r in 1..<=nr {
    for c in 1..<=nc {
      let exp = oracle.rows[r - 1][c - 1].map(rec => {
        @store.CellRecord::new(coord=mk_coord(r, c), value=rec.value)
      })
      let got = grid.get_cell(r, c)
      assert_eq(got, exp)
      if exp is Some(rec) {
        expected_export.push((rec.coord, rec))
        match rec.value {
          Number(v) => expected_sum += v.to_int64()
          _ => ()
        }
      }
    }
  }
  assert_eq(grid.export_rows(), expected_export)
  assert_eq(grid.sum_int_range(1, 1, nr, nc), expected_sum)
  if nr >= 2 && nc >= 2 {
    let vr1 = 2
    let vr2 = nr.min(5)
    let vc1 = 2
    let vc2 = nc.min(5)
    let mut vp_sum = 0L
    let vp_exp : Array[(@store.CellCoord, @store.CellRecord)] = []
    for r in vr1..<=vr2 {
      for c in vc1..<=vc2 {
        if oracle.rows[r - 1][c - 1] is Some(rec) {
          let norm = @store.CellRecord::new(
            coord=mk_coord(r, c),
            value=rec.value,
          )
          vp_exp.push((norm.coord, norm))
          match rec.value {
            Number(v) => vp_sum += v.to_int64()
            _ => ()
          }
        }
      }
    }
    let vp_got = grid.query_viewport(vr1, vc1, vr2, vc2)
    vp_got.sort_by((a, b) => Compare::compare(a.0, b.0))
    assert_eq(vp_got, vp_exp)
    assert_eq(grid.sum_int_range(vr1, vc1, vr2, vc2), vp_sum)
  }
}

///|
test "G03 Test 1: 150-step differential oracle with undo/redo and merges" {
  let cfg = @store.StripConfig::new(
    strip_height=8,
    dense_threshold=4,
    tree_order=8,
  )
  let mut grid = @store.SheetGrid::with_dimensions(rows=10, cols=6, config=cfg)
  let mut oracle = OracleGrid::new(10, 6)
  let grid_undo : Array[@store.SheetGrid] = []
  let oracle_undo : Array[OracleGrid] = []
  let grid_redo : Array[@store.SheetGrid] = []
  let oracle_redo : Array[OracleGrid] = []
  let rng : Array[UInt64] = [0x9E3779B97F4A7C15UL]
  for step in 0..<150 {
    let op = rng_int(rng, 12)
    if op == 10 && !grid_undo.is_empty() {
      grid_redo.push(grid)
      oracle_redo.push(oracle)
      grid = grid_undo.pop().unwrap()
      oracle = oracle_undo.pop().unwrap()
    } else if op == 11 && !grid_redo.is_empty() {
      grid_undo.push(grid)
      oracle_undo.push(oracle)
      grid = grid_redo.pop().unwrap()
      oracle = oracle_redo.pop().unwrap()
    } else {
      grid_undo.push(grid)
      oracle_undo.push(oracle.clone())
      grid_redo.clear()
      oracle_redo.clear()
      let nr = oracle.row_count()
      let nc = oracle.col_count()
      match op {
        0 | 1 | 2 => {
          let r = 1 + rng_int(rng, nr.max(1) + 2)
          let c = 1 + rng_int(rng, nc.max(1) + 1)
          let rec = if step % 5 == 0 {
            make_text_record(r, c, "s\{step}")
          } else {
            make_int_record(r, c, (step + 1).to_int64() * 3L - 10L)
          }
          let (ng, _) = grid.set_cell(r, c, rec)
          grid = ng
          oracle.set_cell(r, c, rec)
        }
        3 =>
          if nr > 0 && nc > 0 {
            let r = 1 + rng_int(rng, nr)
            let c = 1 + rng_int(rng, nc)
            grid = grid.clear_cell(r, c)
            oracle.clear_cell(r, c)
          }
        4 => {
          let at = 1 + rng_int(rng, nr + 1)
          let cnt = 1 + rng_int(rng, 3)
          let (ng, _) = grid.insert_rows(at, cnt)
          grid = ng
          oracle.insert_rows(at, cnt)
        }
        5 =>
          if nr > 2 {
            let at = 1 + rng_int(rng, nr)
            let cnt = 1 + rng_int(rng, (nr - at + 1).min(3))
            let (ng, removed_ids, _) = grid.delete_rows(at, cnt)
            assert_eq(removed_ids.length(), cnt)
            for rid in removed_ids {
              assert_eq(ng.row_axis.logical_index_of(rid), None)
            }
            grid = ng
            oracle.delete_rows(at, cnt)
          }
        6 =>
          if nr > 2 {
            let cnt = 1 + rng_int(rng, nr.min(3))
            let from = 1 + rng_int(rng, nr - cnt + 1)
            let to = 1 + rng_int(rng, nr - cnt + 1)
            let (ng, _) = grid.move_rows(from, cnt, to)
            grid = ng
            oracle.move_rows(from, cnt, to)
          }
        7 => {
          let at = 1 + rng_int(rng, nc + 1)
          let cnt = 1 + rng_int(rng, 2)
          let (ng, _) = grid.insert_cols(at, cnt)
          grid = ng
          oracle.insert_cols(at, cnt)
        }
        8 =>
          if nc > 2 {
            let at = 1 + rng_int(rng, nc)
            let cnt = 1 + rng_int(rng, (nc - at + 1).min(2))
            let (ng, removed_ids, _) = grid.delete_cols(at, cnt)
            assert_eq(removed_ids.length(), cnt)
            for cid in removed_ids {
              assert_eq(ng.col_axis.logical_index_of(cid), None)
            }
            grid = ng
            oracle.delete_cols(at, cnt)
          }
        9 =>
          if nc > 2 {
            let cnt = 1 + rng_int(rng, nc.min(2))
            let from = 1 + rng_int(rng, nc - cnt + 1)
            let to = 1 + rng_int(rng, nc - cnt + 1)
            let (ng, _) = grid.move_cols(from, cnt, to)
            grid = ng
            oracle.move_cols(from, cnt, to)
          }
        _ =>
          if nr >= 2 && nc >= 2 {
            let r1 = 1 + rng_int(rng, nr)
            let c1 = 1 + rng_int(rng, nc)
            let r2 = (r1 + rng_int(rng, 2)).min(nr)
            let c2 = (c1 + rng_int(rng, 2)).min(nc)
            let mr = @store.MergeRange::new(mk_coord(r1, c1), mk_coord(r2, c2))
            let mut overlaps = false
            for ex in oracle.merges {
              if oracle_overlaps(ex, mr) {
                overlaps = true
              }
            }
            if overlaps {
              let rejected = try {
                ignore(grid.merge_cells(mr))
                false
              } catch {
                _ => true
              }
              assert_true(rejected)
            } else {
              grid = grid.merge_cells(mr)
              oracle.merges.push(mr)
            }
          }
      }
    }
    assert_grid_matches_oracle(grid, oracle)
    assert_true(grid.row_axis.max_key_digits() <= 12)
    assert_true(grid.col_axis.max_key_digits() <= 12)
  }
}

///|
test "G03 Test 2: snapshot-isolated compaction, zero ghost leakage, and cross-sheet isolation" {
  let mut s0 = @store.SheetGrid::with_dimensions(rows=2000, cols=2)
  let mut total_s0 = 0L
  for r in 1..<=2000 {
    let v = r.to_int64()
    total_s0 += v
    let (ng, _) = s0.set_cell(r, 1, make_int_record(r, 1, v))
    s0 = ng
  }
  let s0_export = s0.export_rows()
  assert_eq(s0_export.length(), 2000)
  assert_eq(s0.sum_int_range(1, 1, 2000, 1), total_s0)

  // Delete middle 1,000 rows (501..=1500) -> s1.
  let (s1, deleted_ids, _) = s0.delete_rows(501, 1000)
  assert_eq(deleted_ids.length(), 1000)
  let mut expected_s1 = 0L
  for r in 1..<=500 {
    expected_s1 += r.to_int64()
  }
  for r in 1501..<=2000 {
    expected_s1 += r.to_int64()
  }
  // Before compaction, LiveSpanCursor MUST already exclude all deleted rows.
  assert_eq(s1.sum_int_range(1, 1, 1000, 1), expected_s1)
  assert_eq(s1.query_viewport(499, 1, 502, 1).length(), 4)
  assert_eq(s1.export_rows().length(), 1000)
  let (live_b, dead_b) = s1.count_live_and_dead_physical_cells()
  assert_eq(live_b, 1000)
  assert_eq(dead_b, 1000)

  // Compact s1 -> s2.
  let (s2, stats) = s1.compact()
  assert_eq(stats.dead_cells_removed, 1000)
  assert_true(stats.reclaimed_strips > 0)
  assert_eq(stats.strips_before - stats.strips_after, stats.reclaimed_strips)
  let (live_a, dead_a) = s2.count_live_and_dead_physical_cells()
  assert_eq(live_a, 1000)
  assert_eq(dead_a, 0)
  assert_eq(s2.export_rows(), s1.export_rows())
  assert_eq(s2.sum_int_range(1, 1, 1000, 1), expected_s1)

  // Historical snapshot s0 MUST remain 100% intact bit-for-bit.
  assert_eq(s0.export_rows(), s0_export)
  assert_eq(s0.sum_int_range(1, 1, 2000, 1), total_s0)
  assert_eq(s0.count_live_and_dead_physical_cells(), (2000, 0))

  // Verify dense -> sparse demotion on compaction when a dense strip drops below threshold / 2.
  let (d0, _) = {
    let mut g = @store.SheetGrid::with_dimensions(rows=40, cols=1)
    for r in 1..<=35 {
      let (ng, _) = g.set_cell(r, 1, make_int_record(r, 1, r.to_int64()))
      g = ng
    }
    (g, 0)
  }
  assert_eq(d0.strip_counts(), (0, 1))
  let (d1, _, _) = d0.delete_rows(11, 25)
  let (d2, dstats) = d1.compact()
  assert_eq(dstats.dense_to_sparse_demotions, 1)
  assert_eq(d2.strip_counts(), (1, 0))
  assert_eq(d2.sum_int_range(1, 1, 15, 1), 55L)
  assert_eq(d0.sum_int_range(1, 1, 40, 1), 630L)

  // Cross-sheet isolation: two independent SheetGrids never alias strips or IDs.
  let (other_a, _) = @store.SheetGrid::with_dimensions(rows=5, cols=2).set_cell(
    1,
    1,
    make_int_record(1, 1, 111L),
  )
  let (other_b, _) = @store.SheetGrid::with_dimensions(rows=5, cols=2).set_cell(
    1,
    1,
    make_int_record(1, 1, 222L),
  )
  assert_eq(other_a.sum_int_range(1, 1, 5, 2), 111L)
  assert_eq(other_b.sum_int_range(1, 1, 5, 2), 222L)
}

///|
test "G03 Test 3: 10k -> 100k -> 1M row scaling and adversarial OrderKey depth cap" {
  let sizes = [10000, 100000, 1000000]
  for n in sizes {
    let mut g = @store.SheetGrid::with_dimensions(rows=n, cols=2)
    let (g1, _) = g.set_cell(1, 1, make_int_record(1, 1, 101L))
    let (g2, _) = g1.set_cell(n / 2, 1, make_int_record(n / 2, 1, 202L))
    let (g3, _) = g2.set_cell(n, 1, make_int_record(n, 1, 303L))
    g = g3
    let (after_ins, ins_stats) = g.insert_rows(1, 1)
    assert_true(ins_stats.touched_nodes <= 16)
    assert_eq(after_ins.row_axis.len(), n + 1)
    assert_eq(after_ins.get_cell(1, 1), None)
    assert_eq(after_ins.get_cell(2, 1), Some(make_int_record(2, 1, 101L)))
    assert_eq(
      after_ins.get_cell(n / 2 + 1, 1),
      Some(make_int_record(n / 2 + 1, 1, 202L)),
    )
    assert_eq(
      after_ins.get_cell(n + 1, 1),
      Some(make_int_record(n + 1, 1, 303L)),
    )
    // Sparse wide sum across 1M rows must still be exact and visit only occupied strips.
    assert_eq(after_ins.sum_int_range(1, 1, n + 1, 1), 606L)
    // Original snapshot still reads pre-insert positions.
    assert_eq(g.get_cell(1, 1), Some(make_int_record(1, 1, 101L)))
    assert_eq(g.get_cell(n, 1), Some(make_int_record(n, 1, 303L)))
    // Also check exact strip count stayed identical (insert_rows never rewrites strips).
    assert_eq(after_ins.strip_counts(), g.strip_counts())
    println(
      "G03 scale n=\{n}: touched_nodes=\{ins_stats.touched_nodes} alloc_nodes=\{ins_stats.allocated_nodes} height=\{after_ins.row_axis.tree_height()} runs=\{after_ins.row_axis.run_count()}",
    )
  }

  // Adversarial 2,000 consecutive front-inserts force bounded-depth OrderKey rebalancing.
  let (adv0, nid0) = @store.AxisTree::with_initial(1)
  let mut adv = adv0
  let mut nid = nid0
  let mut max_touched = 0
  for _ in 0..<2000 {
    let (next_t, next_id, stats) = adv.insert_range(1, 1, nid)
    adv = next_t
    nid = next_id
    if stats.touched_nodes > max_touched {
      max_touched = stats.touched_nodes
    }
  }
  assert_eq(adv.len(), 2001)
  assert_true(adv.max_key_digits() <= 12)
  assert_eq(adv.id_at(1), Some(2001))
  assert_eq(adv.id_at(2001), Some(1))
  assert_eq(adv.logical_index_of(1), Some(2001))
  assert_eq(adv.logical_index_of(2001), Some(1))
  println(
    "G03 adversarial 2000 front-inserts: height=\{adv.tree_height()} runs=\{adv.run_count()} max_key_digits=\{adv.max_key_digits()} max_touched=\{max_touched}",
  )
}

///|
test "G03 Test 4: StripConfig parameter sweep across strip_height and dense_threshold" {
  let configs = [
    @store.StripConfig::new(strip_height=64, dense_threshold=16, tree_order=32),
    @store.StripConfig::new(strip_height=256, dense_threshold=32, tree_order=32),
    @store.StripConfig::new(
      strip_height=1024,
      dense_threshold=64,
      tree_order=32,
    ),
  ]
  let mut ref_export : Array[(@store.CellCoord, @store.CellRecord)]? = None
  for cfg in configs {
    let mut g = @store.SheetGrid::with_dimensions(rows=512, cols=4, config=cfg)
    let mut expected_sum = 0L
    // Col 1: dense (200 contiguous rows).
    for r in 1..<=200 {
      let v = r.to_int64()
      expected_sum += v
      let (ng, _) = g.set_cell(r, 1, make_int_record(r, 1, v))
      g = ng
    }
    // Col 2 & 3: multi-column sparse (every 20th row).
    for r = 1; r <= 500; r = r + 20 {
      let v2 = r.to_int64() * 2L
      let v3 = r.to_int64() * 3L
      expected_sum += v2 + v3
      let (ng2, _) = g.set_cell(r, 2, make_int_record(r, 2, v2))
      let (ng3, _) = ng2.set_cell(r, 3, make_int_record(r, 3, v3))
      g = ng3
    }
    // Col 4: ultra-sparse (2 distant cells).
    let (ng4, _) = g.set_cell(1, 4, make_int_record(1, 4, 7L))
    let (ng5, _) = ng4.set_cell(500, 4, make_int_record(500, 4, 13L))
    g = ng5
    expected_sum += 20L
    assert_eq(g.sum_int_range(1, 1, 512, 4), expected_sum)
    let exp = g.export_rows()
    match ref_export {
      None => ref_export = Some(exp)
      Some(prev) => assert_eq(exp, prev)
    }
    let (sp, dn) = g.strip_counts()
    assert_true(sp > 0)
    assert_true(dn > 0)
    println(
      "G03 cfg h=\{cfg.strip_height} thr=\{cfg.dense_threshold}: sparse=\{sp} dense=\{dn} sum=\{expected_sum}",
    )
  }
}
