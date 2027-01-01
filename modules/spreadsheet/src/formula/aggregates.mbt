///|
priv struct SubscriptionSlot {
  id : SubscriptionId
  key : AggregateRangeKey
  mut acc : Kulisch34?
  mut numeric_count : Int32
  mut non_empty_count : Int32
  errors : Map[(Int32, Int32), String]
  bound_col_ids : Array[Int32]
  mut row_axis_gen : UInt64
  mut col_axis_gen : UInt64
  mut structural_rev : UInt64
  mut last_used_tick : UInt64
  mut initialized : Bool
}

///|
fn SubscriptionSlot::clone(self : SubscriptionSlot) -> SubscriptionSlot {
  let errors : Map[(Int32, Int32), String] = Map([])
  self.errors.each((k, v) => errors[k] = v)
  SubscriptionSlot::{
    id: self.id,
    key: self.key,
    acc: match self.acc {
      Some(a) => Some(a.clone())
      None => None
    },
    numeric_count: self.numeric_count,
    non_empty_count: self.non_empty_count,
    errors,
    bound_col_ids: self.bound_col_ids.copy(),
    row_axis_gen: self.row_axis_gen,
    col_axis_gen: self.col_axis_gen,
    structural_rev: self.structural_rev,
    last_used_tick: self.last_used_tick,
    initialized: self.initialized,
  }
}

///|
/// Immutable snapshot of a `TieredAggregateRegistry` for undo/redo restoration.
struct AggregateRegistrySnapshot {
  max_accumulators : Int32
  next_id : Int32
  tick : UInt64
  slots : Map[Int32, SubscriptionSlot]
  key_to_id : Map[AggregateRangeKey, SubscriptionId]
  reverse_index : SharedRangeBucketIndex
  allocations : Int32
  rebuilds : Int32
  evictions : Int32
}

///|
/// Demand-driven registry allocating `Kulisch34` accumulators solely for
/// actively subscribed ranges, with optional LRU eviction and exact
/// `LiveSpanCursor` rebuilds.
struct TieredAggregateRegistry {
  mut max_accumulators : Int32
  mut next_id : Int32
  mut tick : UInt64
  mut slots : Map[Int32, SubscriptionSlot]
  mut key_to_id : Map[AggregateRangeKey, SubscriptionId]
  mut reverse_index : SharedRangeBucketIndex
  mut last_edit_touched : Int32
  mut allocations : Int32
  mut rebuilds : Int32
  mut evictions : Int32
}

///|
/// Construct a `TieredAggregateRegistry` (`max_accumulators <= 0` means unbounded).
pub fn TieredAggregateRegistry::new(
  max_accumulators~ : Int32 = 4096,
) -> TieredAggregateRegistry {
  TieredAggregateRegistry::{
    max_accumulators,
    next_id: 1,
    tick: 0UL,
    slots: Map([]),
    key_to_id: Map([]),
    reverse_index: SharedRangeBucketIndex::new(),
    last_edit_touched: 0,
    allocations: 0,
    rebuilds: 0,
    evictions: 0,
  }
}

///|
/// Capture a deep snapshot of current subscriptions and resident accumulators.
pub fn TieredAggregateRegistry::snapshot(
  self : TieredAggregateRegistry,
) -> AggregateRegistrySnapshot {
  let slots : Map[Int32, SubscriptionSlot] = Map([])
  self.slots.each((k, s) => slots[k] = s.clone())
  let key_to_id : Map[AggregateRangeKey, SubscriptionId] = Map([])
  self.key_to_id.each((k, id) => key_to_id[k] = id)
  AggregateRegistrySnapshot::{
    max_accumulators: self.max_accumulators,
    next_id: self.next_id,
    tick: self.tick,
    slots,
    key_to_id,
    reverse_index: self.reverse_index.clone(),
    allocations: self.allocations,
    rebuilds: self.rebuilds,
    evictions: self.evictions,
  }
}

///|
/// Restore registry state from `snap`.
pub fn TieredAggregateRegistry::restore(
  self : TieredAggregateRegistry,
  snap : AggregateRegistrySnapshot,
) -> Unit {
  self.max_accumulators = snap.max_accumulators
  self.next_id = snap.next_id
  self.tick = snap.tick
  let slots : Map[Int32, SubscriptionSlot] = Map([])
  snap.slots.each((k, s) => slots[k] = s.clone())
  self.slots = slots
  let key_to_id : Map[AggregateRangeKey, SubscriptionId] = Map([])
  snap.key_to_id.each((k, id) => key_to_id[k] = id)
  self.key_to_id = key_to_id
  self.reverse_index = snap.reverse_index.clone()
  self.last_edit_touched = 0
  self.allocations = snap.allocations
  self.rebuilds = snap.rebuilds
  self.evictions = snap.evictions
}

///|
fn TieredAggregateRegistry::next_tick(self : TieredAggregateRegistry) -> UInt64 {
  self.tick += 1UL
  self.tick
}

///|
/// Return the number of currently resident `Kulisch34` accumulators.
pub fn TieredAggregateRegistry::active_accumulator_count(
  self : TieredAggregateRegistry,
) -> Int32 {
  let mut count = 0
  self.slots.each((_, slot) => {
    if slot.initialized && slot.acc is Some(_) {
      count += 1
    }
  })
  count
}

///|
/// Return cumulative `Kulisch34` accumulator allocations performed.
pub fn TieredAggregateRegistry::allocation_count(
  self : TieredAggregateRegistry,
) -> Int32 {
  self.allocations
}

///|
/// Return cumulative rebuilds from `LiveSpanCursor`.
pub fn TieredAggregateRegistry::rebuild_count(
  self : TieredAggregateRegistry,
) -> Int32 {
  self.rebuilds
}

///|
/// Return cumulative evictions performed.
pub fn TieredAggregateRegistry::eviction_count(
  self : TieredAggregateRegistry,
) -> Int32 {
  self.evictions
}

///|
/// Return the sorted unique logical columns that currently own resident accumulators.
pub fn TieredAggregateRegistry::allocated_columns(
  self : TieredAggregateRegistry,
) -> Array[Int32] {
  let seen : Map[Int32, Bool] = Map([])
  self.slots.each((_, slot) => {
    if slot.initialized && slot.acc is Some(_) {
      for c in slot.key.c1..<=slot.key.c2 {
        seen[c] = true
      }
    }
  })
  let cols : Array[Int32] = []
  seen.each((c, _) => cols.push(c))
  cols.sort()
  cols
}

///|
/// Return the number of subscriptions touched by the most recent `on_cell_changed`.
pub fn TieredAggregateRegistry::last_edit_touched_subscriptions(
  self : TieredAggregateRegistry,
) -> Int32 {
  self.last_edit_touched
}

///|
/// Look up the deduplicated `SubscriptionId` for `key`, if registered.
pub fn TieredAggregateRegistry::subscription_id_of(
  self : TieredAggregateRegistry,
  key : AggregateRangeKey,
) -> SubscriptionId? {
  self.key_to_id.get(key)
}

///|
/// Clear the reverse index bindings owned by `slot`.
fn TieredAggregateRegistry::unbind_slot_cols(
  self : TieredAggregateRegistry,
  slot : SubscriptionSlot,
) -> Unit {
  for cid in slot.bound_col_ids {
    self.reverse_index.remove_from_bucket(slot.key.sheet_id, cid, slot.id.0)
  }
  slot.bound_col_ids.clear()
}

///|
fn TieredAggregateRegistry::evict_slot(
  self : TieredAggregateRegistry,
  slot : SubscriptionSlot,
) -> Unit {
  if slot.acc is Some(_) || slot.initialized {
    self.evictions += 1
  }
  slot.acc = None
  slot.numeric_count = 0
  slot.non_empty_count = 0
  slot.errors.clear()
  slot.initialized = false
  self.unbind_slot_cols(slot)
}

///|
/// Evict a single subscription's resident accumulator so the next read rebuilds cleanly.
pub fn TieredAggregateRegistry::evict(
  self : TieredAggregateRegistry,
  sub_id : SubscriptionId,
) -> Unit {
  match self.slots.get(sub_id.0) {
    Some(slot) => self.evict_slot(slot)
    None => ()
  }
}

///|
/// Evict all resident accumulators across all sheets.
pub fn TieredAggregateRegistry::evict_all(
  self : TieredAggregateRegistry,
) -> Unit {
  self.slots.each((_, slot) => self.evict_slot(slot))
}

///|
fn TieredAggregateRegistry::evict_one_lru(
  self : TieredAggregateRegistry,
  except_id : Int32,
) -> Bool {
  let mut victim : SubscriptionSlot? = None
  self.slots.each((id, slot) => {
    if id != except_id && slot.initialized && slot.acc is Some(_) {
      match victim {
        None => victim = Some(slot)
        Some(cur) =>
          if slot.last_used_tick < cur.last_used_tick {
            victim = Some(slot)
          }
      }
    }
  })
  match victim {
    Some(v) => {
      self.evict_slot(v)
      true
    }
    None => false
  }
}

///|
/// Advance generation metadata for subscriptions strictly inside `(old_rows, old_cols)`
/// after a pure tail append that shifted zero existing logical coordinates.
/// Evicts only subscriptions whose bounds extend beyond `(old_rows, old_cols)`.
pub fn TieredAggregateRegistry::advance_tail_append(
  self : TieredAggregateRegistry,
  sheet_id : Int32,
  old_rows : Int32,
  old_cols : Int32,
  new_row_gen : UInt64,
  new_col_gen : UInt64,
  new_structural_rev : UInt64,
) -> Unit {
  self.slots.each((_, slot) => {
    if slot.key.sheet_id == sheet_id && slot.initialized {
      if slot.key.r2 <= old_rows && slot.key.c2 <= old_cols {
        slot.row_axis_gen = new_row_gen
        slot.col_axis_gen = new_col_gen
        slot.structural_rev = new_structural_rev
      } else {
        self.evict_slot(slot)
      }
    }
  })
}

///|
/// Invalidate subscriptions on `sheet_id` whose recorded axis generations no longer match.
pub fn TieredAggregateRegistry::on_axis_changed(
  self : TieredAggregateRegistry,
  sheet_id : Int32,
  new_row_gen : UInt64,
  new_col_gen : UInt64,
) -> Unit {
  self.slots.each((_, slot) => {
    if slot.key.sheet_id == sheet_id {
      if slot.row_axis_gen != new_row_gen || slot.col_axis_gen != new_col_gen {
        self.evict_slot(slot)
      }
    }
  })
}

///|
fn first_error_in_map(errors : Map[(Int32, Int32), String]) -> String? {
  let mut best_key : (Int32, Int32)? = None
  let mut best_err : String? = None
  errors.each((k, e) => {
    match best_key {
      None => {
        best_key = Some(k)
        best_err = Some(e)
      }
      Some(bk) =>
        if k.0 < bk.0 || (k.0 == bk.0 && k.1 < bk.1) {
          best_key = Some(k)
          best_err = Some(e)
        }
    }
  })
  best_err
}

///|
fn TieredAggregateRegistry::ensure_slot(
  self : TieredAggregateRegistry,
  key : AggregateRangeKey,
) -> SubscriptionSlot {
  match self.key_to_id.get(key) {
    Some(sid) => self.slots.get(sid.0).unwrap()
    None => {
      let sid = SubscriptionId(self.next_id)
      self.next_id += 1
      let slot = SubscriptionSlot::{
        id: sid,
        key,
        acc: None,
        numeric_count: 0,
        non_empty_count: 0,
        errors: Map([]),
        bound_col_ids: [],
        row_axis_gen: 0UL,
        col_axis_gen: 0UL,
        structural_rev: 0UL,
        last_used_tick: self.next_tick(),
        initialized: false,
      }
      self.key_to_id[key] = sid
      self.slots[sid.0] = slot
      slot
    }
  }
}

///|
fn TieredAggregateRegistry::rebuild_slot(
  self : TieredAggregateRegistry,
  slot : SubscriptionSlot,
  grid : @store.SheetGrid,
) -> Kulisch34 {
  if self.max_accumulators > 0 {
    while self.active_accumulator_count() >= self.max_accumulators &&
          !(slot.initialized && slot.acc is Some(_)) {
      if !self.evict_one_lru(slot.id.0) {
        break
      }
    }
  }
  self.unbind_slot_cols(slot)
  slot.errors.clear()
  slot.numeric_count = 0
  slot.non_empty_count = 0
  let acc = match slot.acc {
    Some(existing) => {
      existing.reset()
      existing
    }
    None => {
      self.allocations += 1
      Kulisch34::zero()
    }
  }
  let key = slot.key
  let live_col_ids : Array[Int32] = []
  let col_lo = key.c1.max(1)
  let col_hi = key.c2.min(grid.col_axis.len())
  if col_lo <= col_hi {
    grid.col_axis.each_run_in_range(col_lo, col_hi, (_, col_id_start, len) => {
      for off in 0..<len {
        let cid = col_id_start + off
        live_col_ids.push(cid)
        slot.bound_col_ids.push(cid)
      }
    })
    self.reverse_index.insert_with_keys(key, live_col_ids, slot.id.0)
  }
  @store.LiveSpanCursor::for_each_range(grid, key.r1, key.c1, key.r2, key.c2, cell => {
    match cell.record.value {
      Empty => ()
      Number(v) => {
        acc.add(v)
        slot.numeric_count += 1
        slot.non_empty_count += 1
      }
      Text(_) | Bool(_) => slot.non_empty_count += 1
      Error(e) => {
        slot.errors[(cell.row, cell.col)] = e
        slot.non_empty_count += 1
      }
    }
  })
  slot.acc = Some(acc)
  slot.row_axis_gen = grid.row_axis.generation()
  slot.col_axis_gen = grid.col_axis.generation()
  slot.structural_rev = grid.structural_revision
  slot.last_used_tick = self.next_tick()
  slot.initialized = true
  self.rebuilds += 1
  acc
}

///|
/// Ensure subscription for `(sheet_id, r1..=r2, c1..=c2)` is warm and return its
/// exact `Kulisch34` summary (rebuilding via `LiveSpanCursor` on miss or mismatch).
pub fn TieredAggregateRegistry::subscribe_and_summary(
  self : TieredAggregateRegistry,
  sheet_id : Int32,
  grid : @store.SheetGrid,
  r1 : Int32,
  c1 : Int32,
  r2 : Int32,
  c2 : Int32,
) -> AggregateSummary {
  let key = AggregateRangeKey::new(sheet_id, r1, c1, r2, c2)
  let slot = self.ensure_slot(key)
  let row_gen = grid.row_axis.generation()
  let col_gen = grid.col_axis.generation()
  let acc = if slot.initialized &&
    slot.row_axis_gen == row_gen &&
    slot.col_axis_gen == col_gen &&
    slot.structural_rev == grid.structural_revision {
    match slot.acc {
      Some(existing) => {
        slot.last_used_tick = self.next_tick()
        existing
      }
      None => self.rebuild_slot(slot, grid)
    }
  } else {
    self.rebuild_slot(slot, grid)
  }
  let first_err = first_error_in_map(slot.errors)
  let sum_result = match first_err {
    Some(e) => Err(e)
    None => Ok(acc.finalize())
  }
  AggregateSummary::{
    sum_result,
    numeric_count: slot.numeric_count,
    non_empty_count: slot.non_empty_count,
    first_error: first_err,
  }
}

///|
/// Subscribe to `(sheet_id, r1..=r2, c1..=c2)` and return the exact `Kulisch34` sum
/// or propagated cell error.
pub fn TieredAggregateRegistry::subscribe_and_sum(
  self : TieredAggregateRegistry,
  sheet_id : Int32,
  grid : @store.SheetGrid,
  r1 : Int32,
  c1 : Int32,
  r2 : Int32,
  c2 : Int32,
) -> Result[Double, String] {
  self.subscribe_and_summary(sheet_id, grid, r1, c1, r2, c2).sum_result
}

///|
/// Clone the exact unrounded `Kulisch34` accumulator for a subscribed range,
/// rebuilding via `LiveSpanCursor` on miss or axis-generation mismatch.
pub fn TieredAggregateRegistry::subscribe_and_kulisch(
  self : TieredAggregateRegistry,
  sheet_id : Int32,
  grid : @store.SheetGrid,
  r1 : Int32,
  c1 : Int32,
  r2 : Int32,
  c2 : Int32,
) -> Result[(Kulisch34, Int32, Int32), String] {
  let key = AggregateRangeKey::new(sheet_id, r1, c1, r2, c2)
  let slot = self.ensure_slot(key)
  let row_gen = grid.row_axis.generation()
  let col_gen = grid.col_axis.generation()
  let acc = if slot.initialized &&
    slot.row_axis_gen == row_gen &&
    slot.col_axis_gen == col_gen &&
    slot.structural_rev == grid.structural_revision {
    match slot.acc {
      Some(existing) => {
        slot.last_used_tick = self.next_tick()
        existing
      }
      None => self.rebuild_slot(slot, grid)
    }
  } else {
    self.rebuild_slot(slot, grid)
  }
  match first_error_in_map(slot.errors) {
    Some(e) => Err(e)
    None => Ok((acc.clone(), slot.numeric_count, slot.non_empty_count))
  }
}

///|
/// Incrementally update ONLY active subscriptions intersecting
/// `(sheet_id, col_id, logical_row, logical_col)`. Returns count of touched subscriptions.
pub fn TieredAggregateRegistry::on_cell_changed(
  self : TieredAggregateRegistry,
  sheet_id : Int32,
  col_id : Int32,
  logical_row : Int32,
  logical_col : Int32,
  old_val : @store.CellValue,
  new_val : @store.CellValue,
  record_touched~ : Bool = true,
) -> Int32 {
  if old_val == new_val {
    if record_touched {
      self.last_edit_touched = 0
    }
    return 0
  }
  let candidates = self.reverse_index.candidates(sheet_id, col_id)
  let mut touched = 0
  for sid in candidates {
    let slot = match self.slots.get(sid) {
      Some(s) => s
      None => continue
    }
    if !slot.initialized || !slot.key.contains(logical_row, logical_col) {
      continue
    }
    let acc = match slot.acc {
      Some(a) => a
      None => continue
    }
    match old_val {
      Empty => ()
      Number(v) => {
        acc.sub(v)
        slot.numeric_count -= 1
        slot.non_empty_count -= 1
      }
      Text(_) | Bool(_) => slot.non_empty_count -= 1
      Error(_) => {
        slot.errors.remove((logical_row, logical_col))
        slot.non_empty_count -= 1
      }
    }
    match new_val {
      Empty => ()
      Number(v) => {
        acc.add(v)
        slot.numeric_count += 1
        slot.non_empty_count += 1
      }
      Text(_) | Bool(_) => slot.non_empty_count += 1
      Error(e) => {
        slot.errors[(logical_row, logical_col)] = e
        slot.non_empty_count += 1
      }
    }
    slot.last_used_tick = self.next_tick()
    touched += 1
  }
  if record_touched {
    self.last_edit_touched = touched
  }
  touched
}
