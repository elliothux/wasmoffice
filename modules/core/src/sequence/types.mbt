///|
/// Persistent Leaf-Block Sequence (`wasmoffice/core/sequence`).
///
/// Selected by empirical comparison against R01 (`HAMT -> OrderKey -> KeyedSumTree`):
/// - Leaf blocks store 16..32 contiguous `SeqEntry[T]` values (root may hold 1..32).
/// - Internal B-tree nodes branch 16..32 ways (root may hold 2..32) with prefix
///   `(count, weight)` summaries and subtree `leaf_count`, `height`, and `max_key`.
/// - Two persistent 32-way HAMTs map `NodeId -> (LeafId, slot_hint)` and
///   `LeafId -> OrderKey`.
/// - Rank and weight lookups walk only the B-tree in `O(log N)` with zero HAMT lookups.
/// - `locate_by_id` resolves `NodeId -> LeafId -> OrderKey`, seeks the leaf in the
///   B-tree summing left-subtree counts, and checks `slot_hint` before a bounded
///   <= 32-item leaf scan (never scanning the full sequence).
/// - Leaf-key rebalancing touches only leaf labels, never `NodeId`, `NodeRev`, or
///   any earlier snapshot.

///|
const LEAF_MIN : Int32 = 16

///|
const LEAF_MAX : Int32 = 32

///|
const BRANCH_MIN : Int32 = 16

///|
const BRANCH_MAX : Int32 = 32

///|
/// Immutable entry stored in a `PersistentSeq[T]`.
///
/// `weight` is a non-negative caller-defined summary value (for example, UTF-16
/// code-unit length) used by `find_by_weight`.
#derive(Debug, Eq)
pub(all) struct SeqEntry[T] {
  id : @base.NodeId
  rev : @base.NodeRev
  weight : Int32
  payload : T
}

///|
/// Construct a `SeqEntry[T]`.
pub fn[T] SeqEntry::new(
  id : @base.NodeId,
  rev : @base.NodeRev,
  weight : Int32,
  payload : T,
) -> SeqEntry[T] {
  { id, rev, weight, payload, }
}

///|
/// Structural telemetry snapshot for tests, diagnostics, and scaling checks.
#derive(Debug, Eq)
pub(all) struct SeqMetrics {
  tree_height : Int32
  leaf_count : Int32
  node_index_height : Int32
  leaf_index_height : Int32
  max_leaf_key_digits : Int32
  length : Int32
  total_weight : Int64
}

///|
const MAX_AGGREGATE_WEIGHT : Int64 = 9223372036854775807L

///|
fn checked_add_weight(a : Int64, b : Int64) -> Int64 raise @base.CoreError {
  if a < 0L || b < 0L {
    raise @base.InvalidTarget(reason="negative aggregate weight: \{a}, \{b}")
  }
  if a > MAX_AGGREGATE_WEIGHT - b {
    raise @base.InvalidTarget(
      reason="aggregate weight exceeds Int64 max: \{a} + \{b}",
    )
  }
  a + b
}

///|
priv struct Summary {
  count : Int32
  weight : Int64
}

///|
fn Summary::empty() -> Summary {
  { count: 0, weight: 0L, }
}

///|
fn Summary::add(
  self : Summary,
  other : Summary,
) -> Summary raise @base.CoreError {
  {
    count: self.count + other.count,
    weight: checked_add_weight(self.weight, other.weight),
  }
}

///|
fn[T] items_summary(
  items : FixedArray[SeqEntry[T]],
) -> Summary raise @base.CoreError {
  let mut weight = 0L
  for i in 0..<items.length() {
    let w = items[i].weight
    validate_weight(w)
    weight = checked_add_weight(weight, w.to_int64())
  }
  { count: items.length(), weight, }
}

///|
priv struct LeafLoc {
  leaf_id : UInt64
  slot_hint : Int32
}

///|
priv enum Node[T] {
  Leaf(UInt64, OrderKey, FixedArray[SeqEntry[T]], Summary)
  Internal(FixedArray[Node[T]], Summary, OrderKey, Int32, Int32)
}

///|
fn[T] node_summary(node : Node[T]) -> Summary {
  match node {
    Leaf(_, _, _, s) => s
    Internal(_, s, _, _, _) => s
  }
}

///|
fn[T] node_max_key(node : Node[T]) -> OrderKey {
  match node {
    Leaf(_, key, _, _) => key
    Internal(_, _, max_key, _, _) => max_key
  }
}

///|
fn[T] node_min_key(node : Node[T]) -> OrderKey {
  let mut cur = node
  for ;; {
    match cur {
      Leaf(_, key, _, _) => return key
      Internal(children, _, _, _, _) => cur = children[0]
    }
  }
}

///|
fn[T] node_leaf_count(node : Node[T]) -> Int32 {
  match node {
    Leaf(_, _, _, _) => 1
    Internal(_, _, _, lc, _) => lc
  }
}

///|
fn[T] node_height(node : Node[T]) -> Int32 {
  match node {
    Leaf(_, _, _, _) => 1
    Internal(_, _, _, _, h) => h
  }
}

///|
fn[T] node_len(node : Node[T]) -> Int32 {
  match node {
    Leaf(_, _, items, _) => items.length()
    Internal(children, _, _, _, _) => children.length()
  }
}

///|
fn[T] make_leaf(
  leaf_id : UInt64,
  key : OrderKey,
  items : FixedArray[SeqEntry[T]],
) -> Node[T] raise @base.CoreError {
  Leaf(leaf_id, key, items, items_summary(items))
}

///|
fn[T] make_internal(
  children : FixedArray[Node[T]],
) -> Node[T] raise @base.CoreError {
  let mut summary = Summary::empty()
  let mut leaf_count = 0
  let mut max_h = 0
  for i in 0..<children.length() {
    let child = children[i]
    summary = summary.add(node_summary(child))
    leaf_count += node_leaf_count(child)
    let ch = node_height(child)
    if ch > max_h {
      max_h = ch
    }
  }
  Internal(
    children,
    summary,
    node_max_key(children[children.length() - 1]),
    leaf_count,
    max_h + 1,
  )
}

///|
/// Immutable, structurally shared sequence snapshot indexed by rank, cumulative
/// weight, and stable `NodeId`.
///
/// Every mutating method returns a new `PersistentSeq[T]` while leaving all
/// prior snapshots intact.
struct PersistentSeq[T] {
  root : Node[T]?
  node_to_leaf : Hamt[LeafLoc]
  leaf_to_key : Hamt[OrderKey]
  next_leaf_id : UInt64
}

///|
/// Return an empty `PersistentSeq[T]`.
pub fn[T] PersistentSeq::empty() -> PersistentSeq[T] {
  {
    root: None,
    node_to_leaf: Hamt::empty(),
    leaf_to_key: Hamt::empty(),
    next_leaf_id: 1UL,
  }
}

///|
fn validate_weight(weight : Int32) -> Unit raise @base.CoreError {
  if weight < 0 {
    raise @base.InvalidTarget(
      reason="entry weight must be non-negative: \{weight}",
    )
  }
}

///|
/// Bulk-build a balanced `PersistentSeq[T]` from `entries`.
///
/// Raises `@base.CoreError` on negative weight or duplicate `NodeId`.
pub fn[T] PersistentSeq::from_array(
  entries : Array[SeqEntry[T]],
) -> PersistentSeq[T] raise @base.CoreError {
  let n = entries.length()
  if n == 0 {
    return PersistentSeq::empty()
  }
  let chunk = (LEAF_MIN + LEAF_MAX) / 2
  let leaf_arrays : Array[FixedArray[SeqEntry[T]]] = []
  let mut pos = 0
  while pos < n {
    let rem = n - pos
    let take = if rem <= LEAF_MAX {
      rem
    } else if rem - chunk < LEAF_MIN {
      rem / 2
    } else {
      chunk
    }
    let arr = FixedArray::make(take, entries[pos])
    for i in 0..<take {
      let e = entries[pos + i]
      validate_weight(e.weight)
      arr[i] = e
    }
    leaf_arrays.push(arr)
    pos += take
  }
  let keys = generate_spaced_keys(leaf_arrays.length())
  let mut n2l : Hamt[LeafLoc] = Hamt::empty()
  let mut l2k : Hamt[OrderKey] = Hamt::empty()
  let mut level : Array[Node[T]] = Array(capacity=leaf_arrays.length())
  let mut next_id = 1UL
  for li in 0..<leaf_arrays.length() {
    let lid = next_id
    next_id += 1UL
    let key = keys[li]
    let arr = leaf_arrays[li]
    l2k = l2k.set(lid, key)
    for si in 0..<arr.length() {
      let id_val = arr[si].id.value()
      if !(n2l.get(id_val) is None) {
        raise @base.InvalidTarget(
          reason="duplicate NodeId \{arr[si].id.to_string()}",
        )
      }
      n2l = n2l.set(id_val, { leaf_id: lid, slot_hint: si, })
    }
    level.push(make_leaf(lid, key, arr))
  }
  let bchunk = (BRANCH_MIN + BRANCH_MAX) / 2
  while level.length() > 1 {
    let next_level : Array[Node[T]] = []
    let ln = level.length()
    let mut lp = 0
    while lp < ln {
      let rem = ln - lp
      let take = if rem <= BRANCH_MAX {
        rem
      } else if rem - bchunk < BRANCH_MIN {
        rem / 2
      } else {
        bchunk
      }
      let arr = FixedArray::make(take, level[lp])
      for i in 0..<take {
        arr[i] = level[lp + i]
      }
      next_level.push(make_internal(arr))
      lp += take
    }
    level = next_level
  }
  {
    root: Some(level[0]),
    node_to_leaf: n2l,
    leaf_to_key: l2k,
    next_leaf_id: next_id,
  }
}

///|
/// Return the number of entries in this snapshot.
pub fn[T] PersistentSeq::length(self : PersistentSeq[T]) -> Int32 {
  match self.root {
    None => 0
    Some(r) => node_summary(r).count
  }
}

///|
/// Return the sum of all entry weights in this snapshot.
pub fn[T] PersistentSeq::total_weight(self : PersistentSeq[T]) -> Int64 {
  match self.root {
    None => 0L
    Some(r) => node_summary(r).weight
  }
}

///|
/// Return `true` when this snapshot contains no entries.
pub fn[T] PersistentSeq::is_empty(self : PersistentSeq[T]) -> Bool {
  self.root is None
}

///|
/// Return structural height, leaf count, index depths, and summary metrics.
pub fn[T] PersistentSeq::metrics(self : PersistentSeq[T]) -> SeqMetrics {
  let mut max_digits = 0
  fn walk(node : Node[T]) -> Unit {
    match node {
      Leaf(_, key, _, _) => {
        let d = key.digit_len()
        if d > max_digits {
          max_digits = d
        }
      }
      Internal(children, _, _, _, _) =>
        for child in children {
          walk(child)
        }
    }
  }
  let (height, leaves, count, weight) = match self.root {
    None => (0, 0, 0, 0L)
    Some(r) => {
      walk(r)
      let s = node_summary(r)
      (node_height(r), node_leaf_count(r), s.count, s.weight)
    }
  }
  {
    tree_height: height,
    leaf_count: leaves,
    node_index_height: self.node_to_leaf.height(),
    leaf_index_height: self.leaf_to_key.height(),
    max_leaf_key_digits: max_digits,
    length: count,
    total_weight: weight,
  }
}

///|
/// Look up the entry at 0-based `rank` in `O(log N)` time with zero HAMT lookups.
pub fn[T] PersistentSeq::get_by_rank(
  self : PersistentSeq[T],
  rank : Int32,
) -> SeqEntry[T]? {
  if rank < 0 {
    return None
  }
  let mut node = match self.root {
    None => return None
    Some(r) => r
  }
  if rank >= node_summary(node).count {
    return None
  }
  let mut rem = rank
  for ;; {
    match node {
      Leaf(_, _, items, _) =>
        return if rem >= 0 && rem < items.length() {
          Some(items[rem])
        } else {
          None
        }
      Internal(children, _, _, _, _) => {
        let mut found = false
        for i in 0..<children.length() {
          let cnt = node_summary(children[i]).count
          if rem < cnt {
            node = children[i]
            found = true
            break
          }
          rem -= cnt
        }
        if !found {
          return None
        }
      }
    }
  }
}

///|
/// Find the entry covering cumulative weight `offset` in `O(log N)` time.
///
/// Returns `(rank, entry_start_offset, entry)`, or `None` if `offset < 0` or
/// `offset >= self.total_weight()`. Zero-weight entries cover an empty interval
/// and are skipped.
pub fn[T] PersistentSeq::find_by_weight(
  self : PersistentSeq[T],
  offset : Int64,
) -> (Int32, Int64, SeqEntry[T])? {
  if offset < 0L {
    return None
  }
  let mut node = match self.root {
    None => return None
    Some(r) => r
  }
  if offset >= node_summary(node).weight {
    return None
  }
  let mut acc_rank = 0
  let mut acc_weight = 0L
  for ;; {
    match node {
      Leaf(_, _, items, _) => {
        for i in 0..<items.length() {
          let entry = items[i]
          let w = entry.weight.to_int64()
          if w < 0L {
            return None
          }
          if w > offset - acc_weight {
            return Some((acc_rank + i, acc_weight, entry))
          }
          acc_weight += w
        }
        return None
      }
      Internal(children, _, _, _, _) => {
        let mut found = false
        for i in 0..<children.length() {
          let s = node_summary(children[i])
          if s.weight < 0L {
            return None
          }
          if s.weight > offset - acc_weight {
            node = children[i]
            found = true
            break
          }
          acc_rank += s.count
          acc_weight += s.weight
        }
        if !found {
          return None
        }
      }
    }
  }
}

///|
fn[T] PersistentSeq::locate_entry_by_id(
  self : PersistentSeq[T],
  id : @base.NodeId,
) -> (Int32, SeqEntry[T])? {
  let loc = match self.node_to_leaf.get(id.value()) {
    None => return None
    Some(v) => v
  }
  let key = match self.leaf_to_key.get(loc.leaf_id) {
    None => return None
    Some(k) => k
  }
  let mut node = match self.root {
    None => return None
    Some(r) => r
  }
  let mut acc_rank = 0
  for ;; {
    match node {
      Leaf(lid, lk, items, _) => {
        if lid != loc.leaf_id || lk.compare(key) != 0 {
          return None
        }
        let hint = loc.slot_hint
        if hint >= 0 && hint < items.length() && items[hint].id == id {
          return Some((acc_rank + hint, items[hint]))
        }
        for i in 0..<items.length() {
          if items[i].id == id {
            return Some((acc_rank + i, items[i]))
          }
        }
        return None
      }
      Internal(children, _, _, _, _) => {
        let mut lo = 0
        let mut hi = children.length()
        while lo < hi {
          let mid = lo + (hi - lo) / 2
          if node_max_key(children[mid]).compare(key) < 0 {
            lo = mid + 1
          } else {
            hi = mid
          }
        }
        if lo >= children.length() {
          return None
        }
        for i in 0..<lo {
          acc_rank += node_summary(children[i]).count
        }
        node = children[lo]
      }
    }
  }
}

///|
/// Return the current 0-based rank of `id` in `O(log N)` time, or `None` if
/// absent or deleted in this snapshot. Never scans the full sequence.
pub fn[T] PersistentSeq::locate_by_id(
  self : PersistentSeq[T],
  id : @base.NodeId,
) -> Int32? {
  self.locate_entry_by_id(id).map(pair => pair.0)
}

///|
/// Return the entry with `id` in `O(log N)` time, or `None` if absent/deleted.
pub fn[T] PersistentSeq::get_by_id(
  self : PersistentSeq[T],
  id : @base.NodeId,
) -> SeqEntry[T]? {
  self.locate_entry_by_id(id).map(pair => pair.1)
}

///|
/// Materialize all entries in rank order. Intended for iteration and testing.
pub fn[T] PersistentSeq::to_array(
  self : PersistentSeq[T],
) -> Array[SeqEntry[T]] {
  let out : Array[SeqEntry[T]] = Array(capacity=self.length())
  fn walk(node : Node[T]) -> Unit {
    match node {
      Leaf(_, _, items, _) =>
        for i in 0..<items.length() {
          out.push(items[i])
        }
      Internal(children, _, _, _, _) =>
        for child in children {
          walk(child)
        }
    }
  }
  match self.root {
    Some(r) => walk(r)
    None => ()
  }
  out
}

///|
/// Verify all structural, prefix-summary, bounded-key, and bijective index
/// invariants of this snapshot.
pub fn[T] PersistentSeq::verify_invariants(
  self : PersistentSeq[T],
) -> Unit raise @base.CoreError {
  match self.root {
    None =>
      if self.node_to_leaf.length() != 0 || self.leaf_to_key.length() != 0 {
        raise @base.InvalidTarget(reason="empty tree has non-empty index maps")
      }
    Some(root) => {
      let mut prev_key : OrderKey? = None
      let mut leaf_depth = -1
      let mut total_items = 0
      let mut total_leaves = 0
      let seen_ids : Hamt[Unit] = Hamt::empty()
      let seen_ref : Ref[Hamt[Unit]] = Ref(seen_ids)
      fn check(
        node : Node[T],
        depth : Int32,
        is_root : Bool,
      ) -> (Summary, OrderKey, Int32, Int32) raise @base.CoreError {
        match node {
          Leaf(lid, lk, items, stored_s) => {
            if leaf_depth < 0 {
              leaf_depth = depth
            } else if leaf_depth != depth {
              raise @base.InvalidTarget(reason="unbalanced leaf depths")
            }
            if items.length() == 0 || items.length() > LEAF_MAX {
              raise @base.InvalidTarget(
                reason="leaf size out of bounds: \{items.length()}",
              )
            }
            if !is_root && items.length() < LEAF_MIN {
              raise @base.InvalidTarget(
                reason="underflowing leaf: \{items.length()}",
              )
            }
            if lk.digit_len() > MAX_KEY_DIGITS {
              raise @base.InvalidTarget(
                reason="leaf key exceeds MAX_KEY_DIGITS: \{lk.digit_len()}",
              )
            }
            match prev_key {
              Some(pk) =>
                if pk.compare(lk) >= 0 {
                  raise @base.InvalidTarget(
                    reason="leaf keys are not strictly increasing",
                  )
                }
              None => ()
            }
            prev_key = Some(lk)
            match self.leaf_to_key.get(lid) {
              Some(indexed_key) =>
                if indexed_key.compare(lk) != 0 {
                  raise @base.InvalidTarget(
                    reason="leaf_to_key mismatch for leaf \{lid}",
                  )
                }
              None =>
                raise @base.InvalidTarget(
                  reason="missing leaf_to_key entry for leaf \{lid}",
                )
            }
            let actual_s = items_summary(items)
            if stored_s.weight < 0L {
              raise @base.InvalidTarget(reason="negative leaf summary weight")
            }
            if actual_s.count != stored_s.count ||
              actual_s.weight != stored_s.weight {
              raise @base.InvalidTarget(reason="leaf summary mismatch")
            }
            for i in 0..<items.length() {
              let entry = items[i]
              if entry.weight < 0 {
                raise @base.InvalidTarget(
                  reason="negative weight on \{entry.id.to_string()}",
                )
              }
              let id_val = entry.id.value()
              if !(seen_ref.val.get(id_val) is None) {
                raise @base.InvalidTarget(
                  reason="duplicate NodeId \{entry.id.to_string()}",
                )
              }
              seen_ref.val = seen_ref.val.set(id_val, ())
              match self.node_to_leaf.get(id_val) {
                Some(loc) =>
                  if loc.leaf_id != lid {
                    raise @base.InvalidTarget(
                      reason="node_to_leaf mismatch for \{entry.id.to_string()}",
                    )
                  }
                None =>
                  raise @base.InvalidTarget(
                    reason="missing node_to_leaf entry for \{entry.id.to_string()}",
                  )
              }
            }
            total_items += items.length()
            total_leaves += 1
            (actual_s, lk, 1, 1)
          }
          Internal(children, stored_s, stored_mk, stored_lc, stored_h) => {
            if children.length() == 0 || children.length() > BRANCH_MAX {
              raise @base.InvalidTarget(
                reason="internal size out of bounds: \{children.length()}",
              )
            }
            if is_root {
              if children.length() < 2 {
                raise @base.InvalidTarget(
                  reason="root internal has fewer than 2 children",
                )
              }
            } else if children.length() < BRANCH_MIN {
              raise @base.InvalidTarget(
                reason="underflowing internal: \{children.length()}",
              )
            }
            if stored_s.weight < 0L {
              raise @base.InvalidTarget(
                reason="negative internal summary weight",
              )
            }
            let mut sum = Summary::empty()
            let mut lc = 0
            let mut max_h = 0
            let mut last_mk : OrderKey? = None
            for child in children {
              let (cs, cmk, clc, ch) = check(child, depth + 1, false)
              sum = sum.add(cs)
              lc += clc
              last_mk = Some(cmk)
              if ch > max_h {
                max_h = ch
              }
            }
            if sum.count != stored_s.count || sum.weight != stored_s.weight {
              raise @base.InvalidTarget(reason="internal summary mismatch")
            }
            if lc != stored_lc {
              raise @base.InvalidTarget(reason="internal leaf_count mismatch")
            }
            if max_h + 1 != stored_h {
              raise @base.InvalidTarget(reason="internal height mismatch")
            }
            match last_mk {
              Some(mk) =>
                if mk.compare(stored_mk) != 0 {
                  raise @base.InvalidTarget(reason="internal max_key mismatch")
                }
              None => raise @base.InvalidTarget(reason="empty internal node")
            }
            (sum, stored_mk, lc, max_h + 1)
          }
        }
      }
      ignore(check(root, 0, true))
      if total_items != self.node_to_leaf.length() {
        raise @base.InvalidTarget(
          reason="stale entries in node_to_leaf: index=\{self.node_to_leaf.length()} tree=\{total_items}",
        )
      }
      if total_leaves != self.leaf_to_key.length() {
        raise @base.InvalidTarget(
          reason="stale entries in leaf_to_key: index=\{self.leaf_to_key.length()} tree=\{total_leaves}",
        )
      }
    }
  }
}
