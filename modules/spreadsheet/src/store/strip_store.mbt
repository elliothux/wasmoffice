///|
/// Persistent sparse/dense `256 x 1` vertical column-strip storage and `SheetGrid`.
/// Structural row/column operations mutate only `AxisTree` and `merge_ranges`;
/// untouched `StripBlock`s and `ColumnStore`s are shared across immutable snapshots.

///|
/// Tuning parameters for strip height, sparse-to-dense promotion, and axis B-tree fanout.
#derive(Debug, Eq)
pub struct StripConfig {
  strip_height : Int32
  dense_threshold : Int32
  tree_order : Int32
}

///|
/// Default Day-One strip configuration (`256 x 1` strips, promote at 32, 32-ary axis tree).
pub fn StripConfig::default() -> StripConfig {
  StripConfig::{ strip_height: 256, dense_threshold: 32, tree_order: 32, }
}

///|
/// Construct a validated `StripConfig` (clamping `strip_height >= 1`, `dense_threshold >= 1`,
/// and `tree_order >= 4`).
pub fn StripConfig::new(
  strip_height~ : Int32 = 256,
  dense_threshold~ : Int32 = 32,
  tree_order~ : Int32 = 32,
) -> StripConfig {
  StripConfig::{
    strip_height: strip_height.max(1),
    dense_threshold: dense_threshold.max(1),
    tree_order: tree_order.max(4),
  }
}

///|
/// Immutable vertical column strip indexed by `local_slot = row_id % strip_height`.
#derive(Debug, Eq)
pub(all) enum StripBlock {
  Sparse(entries~ : ReadOnlyArray[(Int32, CellRecord)])
  Dense(slots~ : ReadOnlyArray[CellRecord?], non_empty~ : Int32)
}

///|
/// Return the number of occupied physical slots in this strip.
pub fn StripBlock::non_empty_count(self : StripBlock) -> Int32 {
  match self {
    Sparse(entries~) => entries.length()
    Dense(non_empty~, ..) => non_empty
  }
}

///|
/// Return whether this strip currently uses the dense fixed-slot representation.
pub fn StripBlock::is_dense(self : StripBlock) -> Bool {
  match self {
    Dense(..) => true
    Sparse(..) => false
  }
}

///|
fn find_sparse_slot(
  entries : ReadOnlyArray[(Int32, CellRecord)],
  local_slot : Int32,
) -> Int32 {
  let mut lo = 0
  let mut hi = entries.length()
  while lo < hi {
    let mid = lo + (hi - lo) / 2
    if entries[mid].0 < local_slot {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  lo
}

///|
fn promote_entries_to_dense(
  entries : Array[(Int32, CellRecord)],
  strip_height : Int32,
) -> StripBlock {
  let slots : Array[CellRecord?] = Array::make(strip_height, None)
  for pair in entries {
    slots[pair.0] = Some(pair.1)
  }
  StripBlock::Dense(
    slots=ReadOnlyArray::from_array(slots),
    non_empty=entries.length(),
  )
}

///|
fn StripBlock::set_slot(
  self : StripBlock,
  local_slot : Int32,
  record : CellRecord,
  config : StripConfig,
) -> StripBlock {
  match self {
    Sparse(entries~) => {
      let idx = find_sparse_slot(entries, local_slot)
      let replacing = idx < entries.length() && entries[idx].0 == local_slot
      let next : Array[(Int32, CellRecord)] = Array(
        capacity=if replacing { entries.length() } else { entries.length() + 1 },
      )
      if replacing {
        for i in 0..<entries.length() {
          next.push(if i == idx { (local_slot, record) } else { entries[i] })
        }
      } else {
        for i in 0..<idx {
          next.push(entries[i])
        }
        next.push((local_slot, record))
        for i in idx..<entries.length() {
          next.push(entries[i])
        }
      }
      if next.length() >= config.dense_threshold {
        promote_entries_to_dense(next, config.strip_height)
      } else {
        StripBlock::Sparse(entries=ReadOnlyArray::from_array(next))
      }
    }
    Dense(slots~, non_empty~) => {
      let next : Array[CellRecord?] = roa_to_array(slots)
      let added = next[local_slot] is None
      next[local_slot] = Some(record)
      StripBlock::Dense(
        slots=ReadOnlyArray::from_array(next),
        non_empty=if added { non_empty + 1 } else { non_empty },
      )
    }
  }
}

///|
fn StripBlock::remove_slot(
  self : StripBlock,
  local_slot : Int32,
) -> StripBlock? {
  match self {
    Sparse(entries~) => {
      let idx = find_sparse_slot(entries, local_slot)
      if idx >= entries.length() || entries[idx].0 != local_slot {
        return Some(self)
      }
      if entries.length() == 1 {
        return None
      }
      let next : Array[(Int32, CellRecord)] = Array(
        capacity=entries.length() - 1,
      )
      for i in 0..<entries.length() {
        if i != idx {
          next.push(entries[i])
        }
      }
      Some(StripBlock::Sparse(entries=ReadOnlyArray::from_array(next)))
    }
    Dense(slots~, non_empty~) => {
      if local_slot < 0 ||
        local_slot >= slots.length() ||
        slots[local_slot] is None {
        return Some(self)
      }
      if non_empty <= 1 {
        return None
      }
      let next : Array[CellRecord?] = roa_to_array(slots)
      next[local_slot] = None
      Some(
        StripBlock::Dense(
          slots=ReadOnlyArray::from_array(next),
          non_empty=non_empty - 1,
        ),
      )
    }
  }
}

///|
fn StripBlock::each_slot_in_bounds(
  self : StripBlock,
  local_lo : Int32,
  local_hi : Int32,
  f : (Int32, CellRecord) -> Unit,
) -> Unit {
  if local_lo > local_hi {
    return
  }
  match self {
    Sparse(entries~) => {
      let start_idx = find_sparse_slot(entries, local_lo)
      for i in start_idx..<entries.length() {
        let (slot, rec) = entries[i]
        if slot > local_hi {
          return
        }
        f(slot, rec)
      }
    }
    Dense(slots~, ..) => {
      let lo = local_lo.max(0)
      let hi = local_hi.min(slots.length() - 1)
      for slot in lo..<=hi {
        if slots[slot] is Some(rec) {
          f(slot, rec)
        }
      }
    }
  }
}

///|
/// Immutable persistent map of vertical `StripBlock`s belonging to one stable `col_id`.
pub struct ColumnStore {
  strips : @immut_hashmap.HashMap[Int32, StripBlock]
}

///|
/// Construct an empty `ColumnStore`.
pub fn ColumnStore::empty() -> ColumnStore {
  ColumnStore::{ strips: @immut_hashmap.HashMap::empty(), }
}

///|
/// Return whether this column has no occupied strips.
pub fn ColumnStore::is_empty(self : ColumnStore) -> Bool {
  self.strips.is_empty()
}

///|
/// Return the number of occupied strips in this column.
pub fn ColumnStore::strip_count(self : ColumnStore) -> Int32 {
  self.strips.length()
}

///|
fn ColumnStore::set_cell(
  self : ColumnStore,
  row_id : Int32,
  record : CellRecord,
  config : StripConfig,
) -> ColumnStore {
  let strip_key = row_id / config.strip_height
  let local_slot = row_id % config.strip_height
  let next_strip = match self.strips.get(strip_key) {
    Some(block) => block.set_slot(local_slot, record, config)
    None =>
      if config.dense_threshold <= 1 {
        promote_entries_to_dense([(local_slot, record)], config.strip_height)
      } else {
        StripBlock::Sparse(
          entries=ReadOnlyArray::from_array([(local_slot, record)]),
        )
      }
  }
  ColumnStore::{ strips: self.strips.insert(strip_key, next_strip), }
}

///|
fn ColumnStore::remove_cell(
  self : ColumnStore,
  row_id : Int32,
  config : StripConfig,
) -> ColumnStore? {
  let strip_key = row_id / config.strip_height
  let local_slot = row_id % config.strip_height
  match self.strips.get(strip_key) {
    None => if self.is_empty() { None } else { Some(self) }
    Some(block) => {
      let next_strips = match block.remove_slot(local_slot) {
        Some(updated) => self.strips.insert(strip_key, updated)
        None => self.strips.remove(strip_key)
      }
      if next_strips.is_empty() {
        None
      } else {
        Some(ColumnStore::{ strips: next_strips, })
      }
    }
  }
}

///|
/// Cost metrics returned by `SheetGrid::set_cell`.
#derive(Debug, Eq)
pub struct GridWriteStats {
  touched_strips : Int32
  touched_axis_nodes : Int32
}

///|
/// Reclamation metrics returned by `SheetGrid::compact`.
#derive(Debug, Eq)
pub struct CompactionStats {
  strips_before : Int32
  strips_after : Int32
  dead_cells_removed : Int32
  reclaimed_strips : Int32
  dense_to_sparse_demotions : Int32
}

///|
/// Immutable persistent logical worksheet grid combining `AxisTree` axes with
/// sparse/dense `256 x 1` column strips and logical merge ranges.
pub struct SheetGrid {
  config : StripConfig
  row_axis : AxisTree
  col_axis : AxisTree
  next_row_id : Int32
  next_col_id : Int32
  columns : @immut_hashmap.HashMap[Int32, ColumnStore]
  merge_ranges : ReadOnlyArray[MergeRange]
  structural_revision : UInt64
}

///|
/// Construct an empty `SheetGrid`.
pub fn SheetGrid::empty(
  config~ : StripConfig = StripConfig::default(),
) -> SheetGrid {
  SheetGrid::{
    config,
    row_axis: AxisTree::empty(order=config.tree_order),
    col_axis: AxisTree::empty(order=config.tree_order),
    next_row_id: 1,
    next_col_id: 1,
    columns: @immut_hashmap.HashMap::empty(),
    merge_ranges: ReadOnlyArray::from_array([]),
    structural_revision: 0UL,
  }
}

///|
/// Construct a `SheetGrid` pre-populated with logical dimensions `rows x cols` in `O(1)`.
pub fn SheetGrid::with_dimensions(
  rows~ : Int32,
  cols~ : Int32,
  config~ : StripConfig = StripConfig::default(),
) -> SheetGrid {
  let (row_axis, next_row_id) = AxisTree::with_initial(
    rows,
    order=config.tree_order,
  )
  let (col_axis, next_col_id) = AxisTree::with_initial(
    cols,
    order=config.tree_order,
  )
  SheetGrid::{
    config,
    row_axis,
    col_axis,
    next_row_id,
    next_col_id,
    columns: @immut_hashmap.HashMap::empty(),
    merge_ranges: ReadOnlyArray::from_array([]),
    structural_revision: 0UL,
  }
}

///|
/// Write `record` at 1-based logical `(row, col)`, auto-expanding axes if needed.
/// Returns `(updated_grid, write_stats)`.
pub fn SheetGrid::set_cell(
  self : SheetGrid,
  row : Int32,
  col : Int32,
  record : CellRecord,
) -> (SheetGrid, GridWriteStats) {
  if row < 1 || col < 1 {
    return (self, GridWriteStats::{ touched_strips: 0, touched_axis_nodes: 0, })
  }
  let mut row_axis = self.row_axis
  let mut next_row_id = self.next_row_id
  let mut col_axis = self.col_axis
  let mut next_col_id = self.next_col_id
  let mut touched_axis = 0
  let mut expanded = false
  if row > row_axis.len() {
    let delta = row - row_axis.len()
    let (ra, nr, stats) = row_axis.insert_range(
      row_axis.len() + 1,
      delta,
      next_row_id,
    )
    row_axis = ra
    next_row_id = nr
    touched_axis += stats.touched_nodes
    expanded = true
  }
  if col > col_axis.len() {
    let delta = col - col_axis.len()
    let (ca, nc, stats) = col_axis.insert_range(
      col_axis.len() + 1,
      delta,
      next_col_id,
    )
    col_axis = ca
    next_col_id = nc
    touched_axis += stats.touched_nodes
    expanded = true
  }
  let (row_id, col_id) = match (row_axis.id_at(row), col_axis.id_at(col)) {
    (Some(rid), Some(cid)) => (rid, cid)
    _ =>
      return (
        self,
        GridWriteStats::{ touched_strips: 0, touched_axis_nodes: touched_axis, },
      )
  }
  let normalized = CellRecord::{
    coord: CellCoord::{ row, col, },
    value: record.value,
    raw_number_text: record.raw_number_text,
    formula: record.formula,
    style_index: record.style_index,
    shared_string_index: record.shared_string_index,
    locked: record.locked,
    dirty: record.dirty,
  }
  let col_store = match self.columns.get(col_id) {
    Some(cs) => cs
    None => ColumnStore::empty()
  }
  let next_col_store = col_store.set_cell(row_id, normalized, self.config)
  (
    SheetGrid::{
      config: self.config,
      row_axis,
      col_axis,
      next_row_id,
      next_col_id,
      columns: self.columns.insert(col_id, next_col_store),
      merge_ranges: self.merge_ranges,
      structural_revision: if expanded {
        self.structural_revision + 1UL
      } else {
        self.structural_revision
      },
    },
    GridWriteStats::{ touched_strips: 1, touched_axis_nodes: touched_axis, },
  )
}

///|
/// Clear the cell at 1-based logical `(row, col)`, dropping empty strips and columns.
pub fn SheetGrid::clear_cell(
  self : SheetGrid,
  row : Int32,
  col : Int32,
) -> SheetGrid {
  match (self.row_axis.id_at(row), self.col_axis.id_at(col)) {
    (Some(row_id), Some(col_id)) =>
      match self.columns.get(col_id) {
        None => self
        Some(col_store) => {
          let next_columns = match col_store.remove_cell(row_id, self.config) {
            Some(updated) => self.columns.insert(col_id, updated)
            None => self.columns.remove(col_id)
          }
          SheetGrid::{
            config: self.config,
            row_axis: self.row_axis,
            col_axis: self.col_axis,
            next_row_id: self.next_row_id,
            next_col_id: self.next_col_id,
            columns: next_columns,
            merge_ranges: self.merge_ranges,
            structural_revision: self.structural_revision,
          }
        }
      }
    _ => self
  }
}

///|
/// Insert `count` blank rows at 1-based logical row `at` without rewriting cell strips.
pub fn SheetGrid::insert_rows(
  self : SheetGrid,
  at : Int32,
  count : Int32,
) -> (SheetGrid, AxisMutationStats) {
  if count <= 0 {
    return (self, AxisMutationStats::{ touched_nodes: 0, allocated_nodes: 0, })
  }
  let pos = at.max(1).min(self.row_axis.len() + 1)
  let (next_row_axis, next_row_id, stats) = self.row_axis.insert_range(
    pos,
    count,
    self.next_row_id,
  )
  (
    SheetGrid::{
      config: self.config,
      row_axis: next_row_axis,
      col_axis: self.col_axis,
      next_row_id,
      next_col_id: self.next_col_id,
      columns: self.columns,
      merge_ranges: update_merges_insert_rows(self.merge_ranges, pos, count),
      structural_revision: self.structural_revision + 1UL,
    },
    stats,
  )
}

///|
/// Delete `count` logical rows starting at 1-based row `at`, returning removed `row_id`s.
pub fn SheetGrid::delete_rows(
  self : SheetGrid,
  at : Int32,
  count : Int32,
) -> (SheetGrid, Array[Int32], AxisMutationStats) {
  let total = self.row_axis.len()
  if count <= 0 || total == 0 || at > total || at + count - 1 < 1 {
    return (
      self,
      [],
      AxisMutationStats::{ touched_nodes: 0, allocated_nodes: 0, },
    )
  }
  let lo = at.max(1)
  let hi = (at + count - 1).min(total)
  let actual_count = hi - lo + 1
  let (next_row_axis, removed_ids, stats) = self.row_axis.delete_range(
    lo, actual_count,
  )
  (
    SheetGrid::{
      config: self.config,
      row_axis: next_row_axis,
      col_axis: self.col_axis,
      next_row_id: self.next_row_id,
      next_col_id: self.next_col_id,
      columns: self.columns,
      merge_ranges: update_merges_delete_rows(
        self.merge_ranges,
        lo,
        actual_count,
      ),
      structural_revision: self.structural_revision + 1UL,
    },
    removed_ids,
    stats,
  )
}

///|
/// Move `count` logical rows starting at `from` so the block begins at `to`.
pub fn SheetGrid::move_rows(
  self : SheetGrid,
  from : Int32,
  count : Int32,
  to : Int32,
) -> (SheetGrid, AxisMutationStats) {
  let total = self.row_axis.len()
  if count <= 0 || from < 1 || from + count - 1 > total {
    return (self, AxisMutationStats::{ touched_nodes: 0, allocated_nodes: 0, })
  }
  let target = to.max(1).min(total - count + 1)
  if target == from {
    return (self, AxisMutationStats::{ touched_nodes: 0, allocated_nodes: 0, })
  }
  let (next_row_axis, stats) = self.row_axis.move_range(from, count, target)
  (
    SheetGrid::{
      config: self.config,
      row_axis: next_row_axis,
      col_axis: self.col_axis,
      next_row_id: self.next_row_id,
      next_col_id: self.next_col_id,
      columns: self.columns,
      merge_ranges: update_merges_move_rows(
        self.merge_ranges,
        from,
        count,
        target,
      ),
      structural_revision: self.structural_revision + 1UL,
    },
    stats,
  )
}

///|
/// Insert `count` blank columns at 1-based logical column `at` without rewriting strips.
pub fn SheetGrid::insert_cols(
  self : SheetGrid,
  at : Int32,
  count : Int32,
) -> (SheetGrid, AxisMutationStats) {
  if count <= 0 {
    return (self, AxisMutationStats::{ touched_nodes: 0, allocated_nodes: 0, })
  }
  let pos = at.max(1).min(self.col_axis.len() + 1)
  let (next_col_axis, next_col_id, stats) = self.col_axis.insert_range(
    pos,
    count,
    self.next_col_id,
  )
  (
    SheetGrid::{
      config: self.config,
      row_axis: self.row_axis,
      col_axis: next_col_axis,
      next_row_id: self.next_row_id,
      next_col_id,
      columns: self.columns,
      merge_ranges: update_merges_insert_cols(self.merge_ranges, pos, count),
      structural_revision: self.structural_revision + 1UL,
    },
    stats,
  )
}

///|
/// Delete `count` logical columns starting at 1-based column `at`, returning removed `col_id`s.
pub fn SheetGrid::delete_cols(
  self : SheetGrid,
  at : Int32,
  count : Int32,
) -> (SheetGrid, Array[Int32], AxisMutationStats) {
  let total = self.col_axis.len()
  if count <= 0 || total == 0 || at > total || at + count - 1 < 1 {
    return (
      self,
      [],
      AxisMutationStats::{ touched_nodes: 0, allocated_nodes: 0, },
    )
  }
  let lo = at.max(1)
  let hi = (at + count - 1).min(total)
  let actual_count = hi - lo + 1
  let (next_col_axis, removed_ids, stats) = self.col_axis.delete_range(
    lo, actual_count,
  )
  (
    SheetGrid::{
      config: self.config,
      row_axis: self.row_axis,
      col_axis: next_col_axis,
      next_row_id: self.next_row_id,
      next_col_id: self.next_col_id,
      columns: self.columns,
      merge_ranges: update_merges_delete_cols(
        self.merge_ranges,
        lo,
        actual_count,
      ),
      structural_revision: self.structural_revision + 1UL,
    },
    removed_ids,
    stats,
  )
}

///|
/// Move `count` logical columns starting at `from` so the block begins at `to`.
pub fn SheetGrid::move_cols(
  self : SheetGrid,
  from : Int32,
  count : Int32,
  to : Int32,
) -> (SheetGrid, AxisMutationStats) {
  let total = self.col_axis.len()
  if count <= 0 || from < 1 || from + count - 1 > total {
    return (self, AxisMutationStats::{ touched_nodes: 0, allocated_nodes: 0, })
  }
  let target = to.max(1).min(total - count + 1)
  if target == from {
    return (self, AxisMutationStats::{ touched_nodes: 0, allocated_nodes: 0, })
  }
  let (next_col_axis, stats) = self.col_axis.move_range(from, count, target)
  (
    SheetGrid::{
      config: self.config,
      row_axis: self.row_axis,
      col_axis: next_col_axis,
      next_row_id: self.next_row_id,
      next_col_id: self.next_col_id,
      columns: self.columns,
      merge_ranges: update_merges_move_cols(
        self.merge_ranges,
        from,
        count,
        target,
      ),
      structural_revision: self.structural_revision + 1UL,
    },
    stats,
  )
}

///|
/// Drop empty tail rows/columns beyond `(max_row, max_col)` without mutating
/// `merge_ranges` or `structural_revision`. Occupied overflow cells are preserved.
pub fn SheetGrid::trim_empty_tail(
  self : SheetGrid,
  max_row : Int32,
  max_col : Int32,
) -> SheetGrid {
  let keep_r = max_row.max(0)
  let keep_c = max_col.max(0)
  let mut next_row_axis = self.row_axis
  let mut next_col_axis = self.col_axis
  let mut changed = false
  let row_len = next_row_axis.len()
  let col_len = next_col_axis.len()
  if row_len > keep_r &&
    !LiveSpanCursor::has_any_in_range(self, keep_r + 1, 1, row_len, col_len) {
    let (ra, _, _) = next_row_axis.delete_range(keep_r + 1, row_len - keep_r)
    next_row_axis = ra
    changed = true
  }
  if col_len > keep_c &&
    !LiveSpanCursor::has_any_in_range(
      self,
      1,
      keep_c + 1,
      next_row_axis.len(),
      col_len,
    ) {
    let (ca, _, _) = next_col_axis.delete_range(keep_c + 1, col_len - keep_c)
    next_col_axis = ca
    changed = true
  }
  if !changed {
    return self
  }
  SheetGrid::{
    config: self.config,
    row_axis: next_row_axis,
    col_axis: next_col_axis,
    next_row_id: self.next_row_id,
    next_col_id: self.next_col_id,
    columns: self.columns,
    merge_ranges: self.merge_ranges,
    structural_revision: self.structural_revision,
  }
}

///|
/// Add a normalized merge range, raising `@base.Conflict` if it overlaps an existing merge.
pub fn SheetGrid::merge_cells(
  self : SheetGrid,
  range : MergeRange,
) -> SheetGrid raise @base.CoreError {
  let norm = MergeRange::new(range.start, range.end)
  for existing in self.merge_ranges {
    if merge_ranges_overlap(existing, norm) {
      raise @base.InvalidTarget(
        reason="merge range \{norm.to_ref()} overlaps \{existing.to_ref()}",
      )
    }
  }
  let out : Array[MergeRange] = roa_to_array(self.merge_ranges)
  out.push(norm)
  SheetGrid::{
    config: self.config,
    row_axis: self.row_axis,
    col_axis: self.col_axis,
    next_row_id: self.next_row_id,
    next_col_id: self.next_col_id,
    columns: self.columns,
    merge_ranges: ReadOnlyArray::from_array(out),
    structural_revision: self.structural_revision + 1UL,
  }
}

///|
/// Remove the exact normalized merge range if present.
pub fn SheetGrid::unmerge_cells(
  self : SheetGrid,
  range : MergeRange,
) -> SheetGrid {
  let norm = MergeRange::new(range.start, range.end)
  let out : Array[MergeRange] = []
  let mut removed = false
  for existing in self.merge_ranges {
    if existing == norm {
      removed = true
    } else {
      out.push(existing)
    }
  }
  if !removed {
    return self
  }
  SheetGrid::{
    config: self.config,
    row_axis: self.row_axis,
    col_axis: self.col_axis,
    next_row_id: self.next_row_id,
    next_col_id: self.next_col_id,
    columns: self.columns,
    merge_ranges: ReadOnlyArray::from_array(out),
    structural_revision: self.structural_revision + 1UL,
  }
}
