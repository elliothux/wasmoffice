///|
/// Snapshot-isolated compaction and physical cell accounting for `SheetGrid`.

///|
/// Count live and dead physical cells currently residing inside strip storage.
pub fn SheetGrid::count_live_and_dead_physical_cells(
  self : SheetGrid,
) -> (Int32, Int32) {
  let mut live = 0
  let mut dead = 0
  let h = self.config.strip_height
  self.columns.each((col_id, col_store) => {
    let col_live = self.col_axis.is_live_id(col_id)
    col_store.strips.each((strip_key, strip) => {
      if !col_live {
        dead += strip.non_empty_count()
      } else {
        let base = strip_key * h
        strip.each_slot_in_bounds(0, h - 1, (slot, _) => {
          if self.row_axis.is_live_id(base + slot) {
            live += 1
          } else {
            dead += 1
          }
        })
      }
    })
  })
  (live, dead)
}

///|
/// Return `(sparse_strip_count, dense_strip_count)` across all stored columns.
pub fn SheetGrid::strip_counts(self : SheetGrid) -> (Int32, Int32) {
  let mut sparse = 0
  let mut dense = 0
  self.columns.each((_, col_store) => {
    col_store.strips.each((_, strip) => {
      if strip.is_dense() {
        dense += 1
      } else {
        sparse += 1
      }
    })
  })
  (sparse, dense)
}

///|
/// Return a zero-initialized `CompactionStats`.
pub fn CompactionStats::empty() -> CompactionStats {
  CompactionStats::{
    strips_before: 0,
    strips_after: 0,
    dead_cells_removed: 0,
    reclaimed_strips: 0,
    dense_to_sparse_demotions: 0,
  }
}

///|
/// Combine two `CompactionStats` values by summing every counter.
pub fn CompactionStats::add(
  self : CompactionStats,
  other : CompactionStats,
) -> CompactionStats {
  CompactionStats::{
    strips_before: self.strips_before + other.strips_before,
    strips_after: self.strips_after + other.strips_after,
    dead_cells_removed: self.dead_cells_removed + other.dead_cells_removed,
    reclaimed_strips: self.reclaimed_strips + other.reclaimed_strips,
    dense_to_sparse_demotions: self.dense_to_sparse_demotions +
    other.dense_to_sparse_demotions,
  }
}

///|
/// Return a new immutable `SheetGrid` containing only live `(row_id, col_id)` cells,
/// reclaiming dead slots/strips and demoting under-utilized dense strips back to sparse.
/// Retained older snapshots remain untouched and completely readable.
pub fn SheetGrid::compact(self : SheetGrid) -> (SheetGrid, CompactionStats) {
  let h = self.config.strip_height
  let demote_below = self.config.dense_threshold / 2
  let mut strips_before = 0
  let mut strips_after = 0
  let mut dead_cells_removed = 0
  let mut reclaimed_strips = 0
  let mut dense_to_sparse_demotions = 0
  let mut next_columns = @immut_hashmap.HashMap::empty()
  self.columns.each((col_id, col_store) => {
    let col_live = self.col_axis.is_live_id(col_id)
    let mut next_strips = @immut_hashmap.HashMap::empty()
    col_store.strips.each((strip_key, strip) => {
      strips_before += 1
      if !col_live {
        dead_cells_removed += strip.non_empty_count()
        reclaimed_strips += 1
      } else {
        let base = strip_key * h
        let orig_count = strip.non_empty_count()
        let kept_entries : Array[(Int32, CellRecord)] = []
        strip.each_slot_in_bounds(0, h - 1, (slot, rec) => {
          if self.row_axis.is_live_id(base + slot) {
            kept_entries.push((slot, rec))
          }
        })
        let kept_count = kept_entries.length()
        let removed = orig_count - kept_count
        dead_cells_removed += removed
        if kept_count == 0 {
          reclaimed_strips += 1
        } else {
          strips_after += 1
          let next_block = if strip.is_dense() && kept_count < demote_below {
            dense_to_sparse_demotions += 1
            StripBlock::Sparse(entries=ReadOnlyArray::from_array(kept_entries))
          } else if removed == 0 {
            strip
          } else if strip.is_dense() {
            promote_entries_to_dense(kept_entries, h)
          } else {
            StripBlock::Sparse(entries=ReadOnlyArray::from_array(kept_entries))
          }
          next_strips = next_strips.insert(strip_key, next_block)
        }
      }
    })
    if !next_strips.is_empty() {
      next_columns = next_columns.insert(col_id, ColumnStore::{
        strips: next_strips,
      })
    }
  })
  (
    SheetGrid::{
      config: self.config,
      row_axis: self.row_axis,
      col_axis: self.col_axis,
      next_row_id: self.next_row_id,
      next_col_id: self.next_col_id,
      columns: next_columns,
      merge_ranges: self.merge_ranges,
      structural_revision: self.structural_revision,
    },
    CompactionStats::{
      strips_before,
      strips_after,
      dead_cells_removed,
      reclaimed_strips,
      dense_to_sparse_demotions,
    },
  )
}
