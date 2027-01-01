///|
/// Persistent 32-ary logical row/column axis B-tree mapping 1-based logical indices
/// (`1..len`) to monotonic, never-reused `AxisId` values (`Int32`) in `O(log_B R)` time
/// with structural sharing and bounded-depth fractional `OrderKey` reverse lookup.

///|
/// Node touch and allocation counters returned by structural `AxisTree` mutations.
#derive(Debug, Eq)
pub struct AxisMutationStats {
  touched_nodes : Int32
  allocated_nodes : Int32
}

///|
/// Persistent 32-ary logical axis mapping 1-based positions to unique, monotonic `AxisId`s.
struct AxisTree {
  root : RunNode?
  id_map : IdRunMap
  order : Int32
  generation : UInt64
}

///|
/// Construct an empty `AxisTree` with the given B-tree node order (clamped to `>= 4`).
pub fn AxisTree::empty(order~ : Int32 = 32) -> AxisTree {
  AxisTree::{
    root: None,
    id_map: IdRunMap::empty(),
    order: order.max(4),
    generation: 0UL,
  }
}

///|
/// Bulk-construct an initial logical axis `1..count` with IDs `1..count`.
/// Returns `(tree, next_unused_id)`.
pub fn AxisTree::with_initial(
  count : Int32,
  order~ : Int32 = 32,
) -> (AxisTree, Int32) {
  let clamped_order = order.max(4)
  if count <= 0 {
    return (AxisTree::empty(order=clamped_order), 1)
  }
  let init_key = OrderKey::midpoint()
  let run = AxisRun::{ key: init_key, start_id: 1, len: count, }
  let leaf = make_run_leaf(ReadOnlyArray::from_array([run]))
  let touched = [0]
  let allocated = [0]
  let id_map = IdRunMap::empty().upsert(
    IdRunEntry::{ start_id: 1, len: count, key: init_key, },
    clamped_order,
    touched,
    allocated,
  )
  (
    AxisTree::{
      root: Some(leaf),
      id_map,
      order: clamped_order,
      generation: 0UL,
    },
    count + 1,
  )
}

///|
/// Return the number of live logical entries in this axis.
pub fn AxisTree::len(self : AxisTree) -> Int32 {
  match self.root {
    None => 0
    Some(r) => run_node_total(r)
  }
}

///|
/// Return the monotonic structural generation counter.
pub fn AxisTree::generation(self : AxisTree) -> UInt64 {
  self.generation
}

///|
/// Return the current B-tree height (`0` for an empty axis).
pub fn AxisTree::tree_height(self : AxisTree) -> Int32 {
  match self.root {
    None => 0
    Some(r) => run_node_height(r)
  }
}

///|
/// Return the number of contiguous ID runs stored in the B-tree.
pub fn AxisTree::run_count(self : AxisTree) -> Int32 {
  match self.root {
    None => 0
    Some(r) => run_node_count(r)
  }
}

///|
/// Return the maximum base-65536 `OrderKey` digit depth across live runs.
pub fn AxisTree::max_key_digits(self : AxisTree) -> Int32 {
  match self.root {
    None => 0
    Some(r) => run_node_max_key_digits(r)
  }
}

///|
/// Resolve the unique `AxisId` at `logical_index_1based`, or `None` if out of bounds.
pub fn AxisTree::id_at(self : AxisTree, logical_index_1based : Int32) -> Int32? {
  match self.root {
    None => None
    Some(r) => {
      if logical_index_1based < 1 || logical_index_1based > run_node_total(r) {
        return None
      }
      match run_node_at_logical(r, logical_index_1based - 1) {
        Some((_, off, run)) => Some(run.start_id + off)
        None => None
      }
    }
  }
}

///|
/// Return whether `axis_id` is currently live on this axis.
pub fn AxisTree::is_live_id(self : AxisTree, axis_id : Int32) -> Bool {
  self.id_map.find(axis_id) is Some(_)
}

///|
/// Resolve the current 1-based logical index of `axis_id`, or `None` if absent or deleted.
pub fn AxisTree::logical_index_of(self : AxisTree, axis_id : Int32) -> Int32? {
  match (self.root, self.id_map.find(axis_id)) {
    (Some(r), Some(entry)) =>
      match run_node_prefix_before_key(r, entry.key) {
        Some(prefix) => Some(prefix + (axis_id - entry.start_id) + 1)
        None => None
      }
    _ => None
  }
}

///|
/// Visit only live runs intersecting `[start_1based, end_1based_inclusive]`,
/// invoking `f(logical_start_1based, start_id, len)` for each clipped slice.
pub fn AxisTree::each_run_in_range(
  self : AxisTree,
  start_1based : Int32,
  end_1based_inclusive : Int32,
  f : (Int32, Int32, Int32) -> Unit,
) -> Unit {
  match self.root {
    None => ()
    Some(r) => {
      let total = run_node_total(r)
      let lo = start_1based.max(1)
      let hi = end_1based_inclusive.min(total)
      if lo > hi {
        return
      }
      run_node_each_in_range(r, 1, lo, hi, f)
    }
  }
}

///|
/// Return all live `AxisId`s in `[start_1based, end_1based_inclusive]` in logical order.
pub fn AxisTree::slice_ids(
  self : AxisTree,
  start_1based : Int32,
  end_1based_inclusive : Int32,
) -> Array[Int32] {
  let out : Array[Int32] = []
  self.each_run_in_range(start_1based, end_1based_inclusive, (_, sid, len) => {
    for i in 0..<len {
      out.push(sid + i)
    }
  })
  out
}

///|
fn AxisTree::raw_insert_run_at_rank(
  self : AxisTree,
  rank : Int32,
  run : AxisRun,
  touched : Array[Int32],
  allocated : Array[Int32],
) -> AxisTree {
  let next_root = match self.root {
    None => {
      touched[0] = touched[0] + 1
      allocated[0] = allocated[0] + 1
      make_run_leaf(ReadOnlyArray::from_array([run]))
    }
    Some(r) =>
      match run_insert_at_rank(r, rank, run, self.order, touched, allocated) {
        Single(nr) => nr
        Split(l, rr) => {
          allocated[0] = allocated[0] + 1
          make_run_internal(ReadOnlyArray::from_array([l, rr]))
        }
      }
  }
  let next_id_map = self.id_map.upsert(
    IdRunEntry::{ start_id: run.start_id, len: run.len, key: run.key, },
    self.order,
    touched,
    allocated,
  )
  AxisTree::{
    root: Some(next_root),
    id_map: next_id_map,
    order: self.order,
    generation: self.generation,
  }
}

///|
fn AxisTree::raw_replace_run_at_rank(
  self : AxisTree,
  rank : Int32,
  old_start_id : Int32,
  replacement : AxisRun,
  touched : Array[Int32],
  allocated : Array[Int32],
) -> AxisTree {
  let next_root = match self.root {
    None => return self
    Some(r) => run_replace_at_rank(r, rank, replacement, touched, allocated)
  }
  let map_after_old = if old_start_id != replacement.start_id {
    self.id_map.remove(old_start_id, self.order, touched, allocated)
  } else {
    self.id_map
  }
  let next_id_map = map_after_old.upsert(
    IdRunEntry::{
      start_id: replacement.start_id,
      len: replacement.len,
      key: replacement.key,
    },
    self.order,
    touched,
    allocated,
  )
  AxisTree::{
    root: Some(next_root),
    id_map: next_id_map,
    order: self.order,
    generation: self.generation,
  }
}

///|
fn AxisTree::raw_remove_run_at_rank(
  self : AxisTree,
  rank : Int32,
  touched : Array[Int32],
  allocated : Array[Int32],
) -> (AxisTree, AxisRun?) {
  let min_fanout = (self.order / 2).max(2)
  match self.root {
    None => (self, None)
    Some(r) => {
      let (nr_opt, removed_opt) = run_remove_at_rank(
        r,
        rank,
        min_fanout,
        self.order,
        touched,
        allocated,
      )
      match removed_opt {
        None => (self, None)
        Some(removed) => {
          let unwrapped = match nr_opt {
            Some(Internal(children~, ..)) if children.length() == 1 =>
              Some(children[0])
            other => other
          }
          let next_id_map = self.id_map.remove(
            removed.start_id,
            self.order,
            touched,
            allocated,
          )
          (
            AxisTree::{
              root: unwrapped,
              id_map: next_id_map,
              order: self.order,
              generation: self.generation,
            },
            Some(removed),
          )
        }
      }
    }
  }
}

///|
fn AxisTree::key_at_rank(self : AxisTree, rank : Int32) -> OrderKey? {
  match self.root {
    None => None
    Some(r) =>
      if rank < 0 || rank >= run_node_count(r) {
        None
      } else {
        match run_node_at_rank(r, rank) {
          Some((_, run)) => Some(run.key)
          None => None
        }
      }
  }
}

///|
/// Insert `new_slices` (`(start_id, len)`) at run rank `ins_rank`, allocating bounded-depth
/// `OrderKey`s and rebalancing the smallest enclosing window if `MAX_ORDER_KEY_DIGITS` is hit.
fn AxisTree::insert_runs_at_rank(
  self : AxisTree,
  ins_rank : Int32,
  new_slices : Array[(Int32, Int32)],
  touched : Array[Int32],
  allocated : Array[Int32],
) -> AxisTree {
  if new_slices.is_empty() {
    return self
  }
  let left_key = self.key_at_rank(ins_rank - 1)
  let right_key = self.key_at_rank(ins_rank)
  match space_order_keys(left_key, right_key, new_slices.length()) {
    Some(keys) => {
      let mut tree = self
      for i in 0..<new_slices.length() {
        let (sid, len) = new_slices[i]
        tree = tree.raw_insert_run_at_rank(
          ins_rank + i,
          AxisRun::{ key: keys[i], start_id: sid, len, },
          touched,
          allocated,
        )
      }
      tree
    }
    None => {
      let n_runs = self.run_count()
      let mut radius = 8
      while true {
        let lo = (ins_rank - radius).max(0)
        let hi = (ins_rank + radius - 1).min(n_runs - 1)
        let lb = self.key_at_rank(lo - 1)
        let rb = self.key_at_rank(hi + 1)
        let existing_count = if hi >= lo { hi - lo + 1 } else { 0 }
        let total = existing_count + new_slices.length()
        match space_order_keys(lb, rb, total) {
          Some(keys) => {
            let mut tree = self
            let left_existing = (ins_rank - lo).max(0)
            // Update left window keys in-place.
            for i in 0..<left_existing {
              let rank = lo + i
              match tree.root {
                Some(r) =>
                  if run_node_at_rank(r, rank) is Some((_, old_run)) {
                    let updated = AxisRun::{
                      key: keys[i],
                      start_id: old_run.start_id,
                      len: old_run.len,
                    }
                    tree = tree.raw_replace_run_at_rank(
                      rank,
                      old_run.start_id,
                      updated,
                      touched,
                      allocated,
                    )
                  }
                None => ()
              }
            }
            // Update right window keys in-place before inserting new runs.
            let right_existing = existing_count - left_existing
            for j in 0..<right_existing {
              let rank = ins_rank + j
              let key_idx = left_existing + new_slices.length() + j
              match tree.root {
                Some(r) =>
                  if run_node_at_rank(r, rank) is Some((_, old_run)) {
                    let updated = AxisRun::{
                      key: keys[key_idx],
                      start_id: old_run.start_id,
                      len: old_run.len,
                    }
                    tree = tree.raw_replace_run_at_rank(
                      rank,
                      old_run.start_id,
                      updated,
                      touched,
                      allocated,
                    )
                  }
                None => ()
              }
            }
            // Insert new runs into the freed middle slots.
            for k in 0..<new_slices.length() {
              let (sid, len) = new_slices[k]
              tree = tree.raw_insert_run_at_rank(
                ins_rank + k,
                AxisRun::{ key: keys[left_existing + k], start_id: sid, len, },
                touched,
                allocated,
              )
            }
            return tree
          }
          None => {
            if lo == 0 && hi == n_runs - 1 {
              abort("AxisTree: OrderKey rebalance failed across full axis")
            }
            radius = radius * 2
          }
        }
      }
      self
    }
  }
}

///|
/// Ensure a run boundary exists immediately before `logical_pos_1based`.
/// Returns `(updated_tree, run_rank_at_pos)`.
fn AxisTree::split_at_logical(
  self : AxisTree,
  logical_pos_1based : Int32,
  touched : Array[Int32],
  allocated : Array[Int32],
) -> (AxisTree, Int32) {
  let total = self.len()
  if logical_pos_1based <= 1 {
    return (self, 0)
  }
  if logical_pos_1based > total {
    return (self, self.run_count())
  }
  match self.root {
    None => (self, 0)
    Some(r) =>
      match run_node_at_logical(r, logical_pos_1based - 1) {
        None => (self, self.run_count())
        Some((rank, off, run)) =>
          if off == 0 {
            (self, rank)
          } else {
            let left_run = AxisRun::{
              key: run.key,
              start_id: run.start_id,
              len: off,
            }
            let right_slice = (run.start_id + off, run.len - off)
            let t1 = self.raw_replace_run_at_rank(
              rank,
              run.start_id,
              left_run,
              touched,
              allocated,
            )
            let t2 = t1.insert_runs_at_rank(
              rank + 1,
              [right_slice],
              touched,
              allocated,
            )
            (t2, rank + 1)
          }
      }
  }
}

///|
/// Insert `count` fresh logical entries starting at `at_1based` (clamped to `1..=len+1`),
/// allocating IDs `[next_id, next_id + count)`. Returns `(tree, next_unused_id, stats)`.
pub fn AxisTree::insert_range(
  self : AxisTree,
  at_1based : Int32,
  count : Int32,
  next_id : Int32,
) -> (AxisTree, Int32, AxisMutationStats) {
  if count <= 0 {
    return (
      self,
      next_id,
      AxisMutationStats::{ touched_nodes: 0, allocated_nodes: 0, },
    )
  }
  let touched = [0]
  let allocated = [0]
  let pos = at_1based.max(1).min(self.len() + 1)
  let (split_tree, ins_rank) = self.split_at_logical(pos, touched, allocated)
  let inserted = split_tree.insert_runs_at_rank(
    ins_rank,
    [(next_id, count)],
    touched,
    allocated,
  )
  (
    AxisTree::{
      root: inserted.root,
      id_map: inserted.id_map,
      order: inserted.order,
      generation: self.generation + 1UL,
    },
    next_id + count,
    AxisMutationStats::{
      touched_nodes: touched[0],
      allocated_nodes: allocated[0],
    },
  )
}

///|
/// Delete `count` logical entries starting at `at_1based`, returning the updated tree,
/// the removed `AxisId`s in logical order, and mutation statistics.
pub fn AxisTree::delete_range(
  self : AxisTree,
  at_1based : Int32,
  count : Int32,
) -> (AxisTree, Array[Int32], AxisMutationStats) {
  let total = self.len()
  if count <= 0 || total == 0 || at_1based > total || at_1based + count - 1 < 1 {
    return (
      self,
      [],
      AxisMutationStats::{ touched_nodes: 0, allocated_nodes: 0, },
    )
  }
  let lo = at_1based.max(1)
  let hi = (at_1based + count - 1).min(total)
  let touched = [0]
  let allocated = [0]
  let (t1, start_rank) = self.split_at_logical(lo, touched, allocated)
  let del_len = hi - lo + 1
  let (t2, end_rank) = t1.split_at_logical(lo + del_len, touched, allocated)
  let removed_ids : Array[Int32] = Array(capacity=del_len)
  let mut tree = t2
  for _ in start_rank..<end_rank {
    let (next_tree, rem_opt) = tree.raw_remove_run_at_rank(
      start_rank, touched, allocated,
    )
    tree = next_tree
    if rem_opt is Some(r) {
      for i in 0..<r.len {
        removed_ids.push(r.start_id + i)
      }
    }
  }
  (
    AxisTree::{
      root: tree.root,
      id_map: tree.id_map,
      order: tree.order,
      generation: self.generation + 1UL,
    },
    removed_ids,
    AxisMutationStats::{
      touched_nodes: touched[0],
      allocated_nodes: allocated[0],
    },
  )
}

///|
/// Move `count` logical entries starting at `from_1based` so that after the move,
/// the moved block begins at `to_1based` (`1 <= to_1based <= len - count + 1`).
/// Cell storage is untouched; only axis tree structure changes.
pub fn AxisTree::move_range(
  self : AxisTree,
  from_1based : Int32,
  count : Int32,
  to_1based : Int32,
) -> (AxisTree, AxisMutationStats) {
  let total = self.len()
  if count <= 0 || from_1based < 1 || from_1based + count - 1 > total {
    return (self, AxisMutationStats::{ touched_nodes: 0, allocated_nodes: 0, })
  }
  let target = to_1based.max(1).min(total - count + 1)
  if target == from_1based {
    return (self, AxisMutationStats::{ touched_nodes: 0, allocated_nodes: 0, })
  }
  let touched = [0]
  let allocated = [0]
  let (t1, start_rank) = self.split_at_logical(from_1based, touched, allocated)
  let (t2, end_rank) = t1.split_at_logical(
    from_1based + count,
    touched,
    allocated,
  )
  let moved_slices : Array[(Int32, Int32)] = []
  let mut tree = t2
  for _ in start_rank..<end_rank {
    let (next_tree, rem_opt) = tree.raw_remove_run_at_rank(
      start_rank, touched, allocated,
    )
    tree = next_tree
    if rem_opt is Some(r) {
      moved_slices.push((r.start_id, r.len))
    }
  }
  let (t3, ins_rank) = tree.split_at_logical(target, touched, allocated)
  let final_tree = t3.insert_runs_at_rank(
    ins_rank, moved_slices, touched, allocated,
  )
  (
    AxisTree::{
      root: final_tree.root,
      id_map: final_tree.id_map,
      order: final_tree.order,
      generation: self.generation + 1UL,
    },
    AxisMutationStats::{
      touched_nodes: touched[0],
      allocated_nodes: allocated[0],
    },
  )
}
