///|
/// On-demand `TieredAggregateRegistry` backed by `Kulisch34` superaccumulators,
/// `LiveSpanCursor`, and a deduplicated column reverse index (`SharedRangeBucketIndex`).
/// Unsubscribed columns allocate zero accumulators, and cell edits touch only
/// active subscriptions whose column bucket and row span contain the edited cell.

///|
/// Canonical normalized rectangular range key for deduplicated subscriptions and buckets.
#derive(Debug, Eq, Compare, Hash)
pub struct AggregateRangeKey {
  sheet_id : Int32
  r1 : Int32
  c1 : Int32
  r2 : Int32
  c2 : Int32
}

///|
/// Construct a normalized `AggregateRangeKey` with `r1 <= r2` and `c1 <= c2`.
pub fn AggregateRangeKey::new(
  sheet_id : Int32,
  r1 : Int32,
  c1 : Int32,
  r2 : Int32,
  c2 : Int32,
) -> AggregateRangeKey {
  AggregateRangeKey::{
    sheet_id,
    r1: r1.min(r2),
    c1: c1.min(c2),
    r2: r1.max(r2),
    c2: c1.max(c2),
  }
}

///|
/// Return whether `(row, col)` lies inside this normalized range key.
pub fn AggregateRangeKey::contains(
  self : AggregateRangeKey,
  row : Int32,
  col : Int32,
) -> Bool {
  row >= self.r1 && row <= self.r2 && col >= self.c1 && col <= self.c2
}

///|
/// Opaque handle identifying a deduplicated aggregate subscription slot.
#derive(Debug, Eq, Compare, Hash)
pub struct SubscriptionId(Int32)

///|
/// Summary snapshot produced for a subscribed range (`SUM`, `AVERAGE`, `COUNT`, `COUNTA`).
#derive(Debug, Eq)
pub struct AggregateSummary {
  sum_result : Result[Double, String]
  numeric_count : Int32
  non_empty_count : Int32
  first_error : String?
}

///|
/// Shared range-bucket index deduplicating identical `AggregateRangeKey` entries
/// and indexing active bucket IDs by `(sheet_id, bucket_key)`.
struct SharedRangeBucketIndex {
  col_buckets : Map[(Int32, Int32), Array[Int32]]
  range_groups : Map[AggregateRangeKey, Array[Int32]]
  node_ranges : Map[Int32, Array[AggregateRangeKey]]
}

///|
/// Create an empty `SharedRangeBucketIndex`.
pub fn SharedRangeBucketIndex::new() -> SharedRangeBucketIndex {
  SharedRangeBucketIndex::{
    col_buckets: Map([]),
    range_groups: Map([]),
    node_ranges: Map([]),
  }
}

///|
fn SharedRangeBucketIndex::clone(
  self : SharedRangeBucketIndex,
) -> SharedRangeBucketIndex {
  let col_buckets : Map[(Int32, Int32), Array[Int32]] = Map([])
  self.col_buckets.each((k, ids) => col_buckets[k] = ids.copy())
  let range_groups : Map[AggregateRangeKey, Array[Int32]] = Map([])
  self.range_groups.each((k, ids) => range_groups[k] = ids.copy())
  let node_ranges : Map[Int32, Array[AggregateRangeKey]] = Map([])
  self.node_ranges.each((k, rs) => node_ranges[k] = rs.copy())
  SharedRangeBucketIndex::{ col_buckets, range_groups, node_ranges, }
}

///|
fn push_unique_int(arr : Array[Int32], value : Int32) -> Unit {
  for item in arr {
    if item == value {
      return
    }
  }
  arr.push(value)
}

///|
fn remove_int_value(arr : Array[Int32], value : Int32) -> Unit {
  let mut i = 0
  while i < arr.length() {
    if arr[i] == value {
      ignore(arr.remove(i))
      return
    }
    i += 1
  }
}

///|
fn push_unique_range_key(
  arr : Array[AggregateRangeKey],
  key : AggregateRangeKey,
) -> Unit {
  for item in arr {
    if item == key {
      return
    }
  }
  arr.push(key)
}

///|
/// Register `node_id` on `key` across `bucket_keys` (typically `col_id`s or logical cols).
pub fn SharedRangeBucketIndex::insert_with_keys(
  self : SharedRangeBucketIndex,
  key : AggregateRangeKey,
  bucket_keys : Array[Int32],
  node_id : Int32,
) -> Unit {
  let members = match self.range_groups.get(key) {
    Some(list) => list
    None => {
      let created : Array[Int32] = []
      self.range_groups[key] = created
      created
    }
  }
  push_unique_int(members, node_id)
  let owned = match self.node_ranges.get(node_id) {
    Some(list) => list
    None => {
      let created : Array[AggregateRangeKey] = []
      self.node_ranges[node_id] = created
      created
    }
  }
  push_unique_range_key(owned, key)
  for bk in bucket_keys {
    let ck = (key.sheet_id, bk)
    let bucket = match self.col_buckets.get(ck) {
      Some(list) => list
      None => {
        let created : Array[Int32] = []
        self.col_buckets[ck] = created
        created
      }
    }
    push_unique_int(bucket, node_id)
  }
}

///|
/// Register `node_id` on `key` using logical columns `key.c1..=key.c2`.
pub fn SharedRangeBucketIndex::insert_range(
  self : SharedRangeBucketIndex,
  key : AggregateRangeKey,
  node_id : Int32,
) -> Unit {
  let cols : Array[Int32] = []
  for c in key.c1..<=key.c2 {
    cols.push(c)
  }
  self.insert_with_keys(key, cols, node_id)
}

///|
/// Remove `node_id` from a single `(sheet_id, bucket_key)` bucket.
pub fn SharedRangeBucketIndex::remove_from_bucket(
  self : SharedRangeBucketIndex,
  sheet_id : Int32,
  bucket_key : Int32,
  node_id : Int32,
) -> Unit {
  let ck = (sheet_id, bucket_key)
  match self.col_buckets.get(ck) {
    None => ()
    Some(bucket) => {
      remove_int_value(bucket, node_id)
      if bucket.is_empty() {
        self.col_buckets.remove(ck)
      }
    }
  }
}

///|
/// Remove all bucket entries owned by `sheet_id`.
pub fn SharedRangeBucketIndex::clear_sheet(
  self : SharedRangeBucketIndex,
  sheet_id : Int32,
) -> Unit {
  let stale_cols : Array[(Int32, Int32)] = []
  self.col_buckets.each((k, _) => if k.0 == sheet_id { stale_cols.push(k) })
  for k in stale_cols {
    self.col_buckets.remove(k)
  }
  let stale_ranges : Array[AggregateRangeKey] = []
  self.range_groups.each((rk, _) => {
    if rk.sheet_id == sheet_id {
      stale_ranges.push(rk)
    }
  })
  for rk in stale_ranges {
    self.range_groups.remove(rk)
  }
}

///|
/// Return deduplicated candidate IDs registered for `(sheet_id, bucket_key)`.
pub fn SharedRangeBucketIndex::candidates(
  self : SharedRangeBucketIndex,
  sheet_id : Int32,
  bucket_key : Int32,
) -> Array[Int32] {
  match self.col_buckets.get((sheet_id, bucket_key)) {
    Some(ids) => ids
    None => []
  }
}

///|
/// Remove `node_id` from all logical-column buckets it previously owned.
pub fn SharedRangeBucketIndex::remove_node(
  self : SharedRangeBucketIndex,
  node_id : Int32,
) -> Unit {
  let owned = match self.node_ranges.get(node_id) {
    Some(rs) => rs
    None => return
  }
  for key in owned {
    match self.range_groups.get(key) {
      Some(members) => {
        remove_int_value(members, node_id)
        if members.is_empty() {
          self.range_groups.remove(key)
        }
      }
      None => ()
    }
    for c in key.c1..<=key.c2 {
      self.remove_from_bucket(key.sheet_id, c, node_id)
    }
  }
  self.node_ranges.remove(node_id)
}

///|
/// Return the number of deduplicated unique ranges currently tracked.
pub fn SharedRangeBucketIndex::unique_range_count(
  self : SharedRangeBucketIndex,
) -> Int32 {
  self.range_groups.length()
}

///|
/// Return all IDs sharing the exact range `key`.
pub fn SharedRangeBucketIndex::group_members(
  self : SharedRangeBucketIndex,
  key : AggregateRangeKey,
) -> Array[Int32] {
  match self.range_groups.get(key) {
    Some(ids) => ids
    None => []
  }
}
