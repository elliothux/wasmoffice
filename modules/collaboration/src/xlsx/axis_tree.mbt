///|
/// Balanced AVL segment rank-tree with ID-interval reverse index (`O(log S + k)`
/// for both rank -> AxisId and AxisId -> rank) and reference linear replay for
/// P48 XLSX sparse axis identity.

///|
struct TreeNode {
  mut seg : AxisSegment
  mut parent : Int32
  mut left : Int32
  mut right : Int32
  mut height : Int32
  mut visible_len : Int32
  mut total_len : Int32
  mut seg_count : Int32
  mut alive : Bool
}

///|
struct IdIntervalEntry {
  start_idx : Int32
  end_idx : Int32
  node_id : Int32
}

///|
/// Sparse balanced rank-tree representing a sheet row or column axis.
/// An empty axis of 10K or 1M rows stores exactly 1 `Seed` segment.
pub struct AxisTree {
  seed : String
  initial_count : Int32
  max_limit : Int32
  nodes : Array[TreeNode]
  free_list : Array[Int32]
  mut root : Int32
  /// Maps `origin_key` -> sorted non-overlapping `[start_idx, end_idx)` intervals.
  id_index : Map[String, Array[IdIntervalEntry]]
  mut live_nodes : Int32
  mut id_entries_count : Int32
}

///|
pub fn AxisTree::new(
  seed : String,
  initial_count : Int32,
  max_limit : Int32,
) -> AxisTree {
  let tree : AxisTree = {
    seed,
    initial_count,
    max_limit,
    nodes: [],
    free_list: [],
    root: -1,
    id_index: Map([]),
    live_nodes: 0,
    id_entries_count: 0,
  }
  if initial_count > 0 {
    let seg : AxisSegment = {
      id_start: Seed(seed~, index=0),
      length: initial_count,
      hidden: false,
    }
    let nid = tree.alloc_node(seg)
    tree.root = nid
    tree.index_add(seg, nid)
  }
  tree
}

///|
pub fn AxisTree::visible_len(self : AxisTree) -> Int32 {
  if self.root == -1 {
    0
  } else {
    self.nodes[self.root].visible_len
  }
}

///|
pub fn AxisTree::total_len(self : AxisTree) -> Int32 {
  if self.root == -1 {
    0
  } else {
    self.nodes[self.root].total_len
  }
}

///|
pub fn AxisTree::segment_count(self : AxisTree) -> Int32 {
  if self.root == -1 {
    0
  } else {
    self.nodes[self.root].seg_count
  }
}

///|
/// Deterministic byte-size estimate of the AVL tree and reverse ID index.
pub fn AxisTree::estimated_bytes(self : AxisTree) -> Int64 {
  let base = 128L + estimate_string_bytes(self.seed)
  let node_bytes = self.live_nodes.to_int64() * 96L
  let idx_bytes = self.id_entries_count.to_int64() * 48L +
    self.id_index.length().to_int64() * 64L
  base + node_bytes + idx_bytes
}

///|
fn AxisTree::node_height(self : AxisTree, nid : Int32) -> Int32 {
  if nid == -1 {
    0
  } else {
    self.nodes[nid].height
  }
}

///|
fn AxisTree::node_visible(self : AxisTree, nid : Int32) -> Int32 {
  if nid == -1 {
    0
  } else {
    self.nodes[nid].visible_len
  }
}

///|
fn AxisTree::node_total(self : AxisTree, nid : Int32) -> Int32 {
  if nid == -1 {
    0
  } else {
    self.nodes[nid].total_len
  }
}

///|
fn AxisTree::node_segs(self : AxisTree, nid : Int32) -> Int32 {
  if nid == -1 {
    0
  } else {
    self.nodes[nid].seg_count
  }
}

///|
fn AxisTree::alloc_node(self : AxisTree, seg : AxisSegment) -> Int32 {
  let vis = if seg.hidden { 0 } else { seg.length }
  self.live_nodes = self.live_nodes + 1
  match self.free_list.pop() {
    Some(nid) => {
      self.nodes[nid] = {
        seg,
        parent: -1,
        left: -1,
        right: -1,
        height: 1,
        visible_len: vis,
        total_len: seg.length,
        seg_count: 1,
        alive: true,
      }
      nid
    }
    None => {
      let nid = self.nodes.length()
      self.nodes.push({
        seg,
        parent: -1,
        left: -1,
        right: -1,
        height: 1,
        visible_len: vis,
        total_len: seg.length,
        seg_count: 1,
        alive: true,
      })
      nid
    }
  }
}

///|
fn AxisTree::free_node(self : AxisTree, nid : Int32) -> Unit {
  if self.nodes[nid].alive {
    self.nodes[nid].alive = false
    self.nodes[nid].parent = -1
    self.nodes[nid].left = -1
    self.nodes[nid].right = -1
    self.live_nodes = self.live_nodes - 1
    self.free_list.push(nid)
  }
}

///|
fn AxisTree::pull(self : AxisTree, nid : Int32) -> Unit {
  let node = self.nodes[nid]
  let lh = self.node_height(node.left)
  let rh = self.node_height(node.right)
  node.height = 1 + (if lh > rh { lh } else { rh })
  let own_vis = if node.seg.hidden { 0 } else { node.seg.length }
  node.visible_len = self.node_visible(node.left) +
    own_vis +
    self.node_visible(node.right)
  node.total_len = self.node_total(node.left) +
    node.seg.length +
    self.node_total(node.right)
  node.seg_count = self.node_segs(node.left) + 1 + self.node_segs(node.right)
}

///|
fn AxisTree::set_left(self : AxisTree, p : Int32, child : Int32) -> Unit {
  self.nodes[p].left = child
  if child != -1 {
    self.nodes[child].parent = p
  }
}

///|
fn AxisTree::set_right(self : AxisTree, p : Int32, child : Int32) -> Unit {
  self.nodes[p].right = child
  if child != -1 {
    self.nodes[child].parent = p
  }
}

///|
fn AxisTree::replace_child(
  self : AxisTree,
  p : Int32,
  old_child : Int32,
  new_child : Int32,
) -> Unit {
  if p == -1 {
    self.root = new_child
    if new_child != -1 {
      self.nodes[new_child].parent = -1
    }
  } else if self.nodes[p].left == old_child {
    self.set_left(p, new_child)
  } else {
    self.set_right(p, new_child)
  }
}

///|
fn AxisTree::rotate_left(self : AxisTree, x : Int32) -> Int32 {
  let y = self.nodes[x].right
  let b = self.nodes[y].left
  let p = self.nodes[x].parent
  self.set_right(x, b)
  self.set_left(y, x)
  self.replace_child(p, x, y)
  self.pull(x)
  self.pull(y)
  y
}

///|
fn AxisTree::rotate_right(self : AxisTree, y : Int32) -> Int32 {
  let x = self.nodes[y].left
  let b = self.nodes[x].right
  let p = self.nodes[y].parent
  self.set_left(y, b)
  self.set_right(x, y)
  self.replace_child(p, y, x)
  self.pull(y)
  self.pull(x)
  x
}

///|
fn AxisTree::rebalance_up(self : AxisTree, start : Int32) -> Unit {
  let mut cur = start
  while cur != -1 {
    self.pull(cur)
    let bf = self.node_height(self.nodes[cur].left) -
      self.node_height(self.nodes[cur].right)
    if bf > 1 {
      let l = self.nodes[cur].left
      if self.node_height(self.nodes[l].left) <
        self.node_height(self.nodes[l].right) {
        let _ = self.rotate_left(l)
      }
      cur = self.rotate_right(cur)
    } else if bf < -1 {
      let r = self.nodes[cur].right
      if self.node_height(self.nodes[r].right) <
        self.node_height(self.nodes[r].left) {
        let _ = self.rotate_right(r)
      }
      cur = self.rotate_left(cur)
    }
    cur = self.nodes[cur].parent
  }
}

///|
fn AxisTree::subtree_min(self : AxisTree, nid : Int32) -> Int32 {
  let mut cur = nid
  while cur != -1 && self.nodes[cur].left != -1 {
    cur = self.nodes[cur].left
  }
  cur
}

///|
fn AxisTree::subtree_max(self : AxisTree, nid : Int32) -> Int32 {
  let mut cur = nid
  while cur != -1 && self.nodes[cur].right != -1 {
    cur = self.nodes[cur].right
  }
  cur
}

///|
fn AxisTree::prev_node(self : AxisTree, nid : Int32) -> Int32 {
  if self.nodes[nid].left != -1 {
    return self.subtree_max(self.nodes[nid].left)
  }
  let mut cur = nid
  let mut p = self.nodes[cur].parent
  while p != -1 && self.nodes[p].left == cur {
    cur = p
    p = self.nodes[cur].parent
  }
  p
}

///|
fn AxisTree::next_node(self : AxisTree, nid : Int32) -> Int32 {
  if self.nodes[nid].right != -1 {
    return self.subtree_min(self.nodes[nid].right)
  }
  let mut cur = nid
  let mut p = self.nodes[cur].parent
  while p != -1 && self.nodes[p].right == cur {
    cur = p
    p = self.nodes[cur].parent
  }
  p
}

///|
fn AxisTree::insert_node_before(
  self : AxisTree,
  target : Int32,
  new_nid : Int32,
) -> Unit {
  if self.root == -1 {
    self.root = new_nid
    self.nodes[new_nid].parent = -1
    return
  }
  if target == -1 {
    // Append after rightmost node.
    let tail = self.subtree_max(self.root)
    self.set_right(tail, new_nid)
    self.rebalance_up(tail)
    return
  }
  if self.nodes[target].left == -1 {
    self.set_left(target, new_nid)
    self.rebalance_up(target)
  } else {
    let pred = self.subtree_max(self.nodes[target].left)
    self.set_right(pred, new_nid)
    self.rebalance_up(pred)
  }
}

///|
fn AxisTree::insert_node_after(
  self : AxisTree,
  target : Int32,
  new_nid : Int32,
) -> Unit {
  if self.root == -1 {
    self.root = new_nid
    self.nodes[new_nid].parent = -1
    return
  }
  if self.nodes[target].right == -1 {
    self.set_right(target, new_nid)
    self.rebalance_up(target)
  } else {
    let succ = self.subtree_min(self.nodes[target].right)
    self.set_left(succ, new_nid)
    self.rebalance_up(succ)
  }
}

///|
fn AxisTree::unlink_and_free(self : AxisTree, nid : Int32) -> Unit {
  let left = self.nodes[nid].left
  let right = self.nodes[nid].right
  let parent = self.nodes[nid].parent
  if left == -1 {
    self.replace_child(parent, nid, right)
    self.free_node(nid)
    if parent != -1 {
      self.rebalance_up(parent)
    }
  } else if right == -1 {
    self.replace_child(parent, nid, left)
    self.free_node(nid)
    if parent != -1 {
      self.rebalance_up(parent)
    }
  } else {
    // Swap positions with in-order successor (keeping node_ids stable!).
    let succ = self.subtree_min(right)
    let succ_parent = self.nodes[succ].parent
    let succ_right = self.nodes[succ].right
    if succ_parent == nid {
      self.replace_child(parent, nid, succ)
      self.set_left(succ, left)
      self.free_node(nid)
      self.rebalance_up(succ)
    } else {
      self.set_left(succ_parent, succ_right)
      self.replace_child(parent, nid, succ)
      self.set_left(succ, left)
      self.set_right(succ, right)
      self.free_node(nid)
      self.rebalance_up(succ_parent)
    }
  }
}

///|
/// Reverse ID-interval index helpers (`O(log k)` per origin).
fn find_interval_pos(list : Array[IdIntervalEntry], idx : Int32) -> Int32 {
  let mut lo = 0
  let mut hi = list.length()
  while lo < hi {
    let mid = lo + (hi - lo) / 2
    let e = list[mid]
    if idx < e.start_idx {
      hi = mid
    } else if idx >= e.end_idx {
      lo = mid + 1
    } else {
      return mid
    }
  }
  lo
}

///|
fn AxisTree::index_add(self : AxisTree, seg : AxisSegment, nid : Int32) -> Unit {
  let key = seg.id_start.origin_key()
  let entry : IdIntervalEntry = {
    start_idx: seg.id_start.offset_index(),
    end_idx: seg.end_index_exclusive(),
    node_id: nid,
  }
  match self.id_index.get(key) {
    Some(list) => {
      let pos = find_interval_pos(list, entry.start_idx)
      list.insert(pos, entry)
      self.id_entries_count = self.id_entries_count + 1
    }
    None => {
      self.id_index[key] = [entry]
      self.id_entries_count = self.id_entries_count + 1
    }
  }
}

///|
fn AxisTree::index_remove_range(
  self : AxisTree,
  origin_key : String,
  start_idx : Int32,
) -> Unit {
  match self.id_index.get(origin_key) {
    Some(list) => {
      let pos = find_interval_pos(list, start_idx)
      if pos < list.length() && list[pos].start_idx == start_idx {
        let _ = list.remove(pos)
        self.id_entries_count = self.id_entries_count - 1
        if list.is_empty() {
          self.id_index.remove(origin_key)
        }
      }
    }
    None => ()
  }
}

///|
fn AxisTree::index_lookup(self : AxisTree, id : AxisId) -> (Int32, Int32)? {
  let key = id.origin_key()
  let idx = id.offset_index()
  match self.id_index.get(key) {
    Some(list) => {
      let pos = find_interval_pos(list, idx)
      if pos < list.length() {
        let e = list[pos]
        if idx >= e.start_idx && idx < e.end_idx {
          return Some((e.node_id, idx - e.start_idx))
        }
      }
      None
    }
    None => None
  }
}

///|
fn AxisTree::try_coalesce_with_next(self : AxisTree, nid : Int32) -> Unit {
  if nid == -1 {
    return
  }
  let next = self.next_node(nid)
  if next == -1 {
    return
  }
  if self.nodes[nid].seg.can_merge_with(self.nodes[next].seg) {
    let old_a = self.nodes[nid].seg
    let old_b = self.nodes[next].seg
    let origin = old_a.id_start.origin_key()
    self.index_remove_range(origin, old_a.id_start.offset_index())
    self.index_remove_range(origin, old_b.id_start.offset_index())
    let merged : AxisSegment = {
      id_start: old_a.id_start,
      length: old_a.length + old_b.length,
      hidden: old_a.hidden,
    }
    self.nodes[nid].seg = merged
    self.index_add(merged, nid)
    self.unlink_and_free(next)
    // Pull nid up after removing next (if nid wasn't affected by rebalance_up).
    let mut cur = nid
    while cur != -1 {
      self.pull(cur)
      cur = self.nodes[cur].parent
    }
  }
}

///|
/// Maps a 0-based visible rank to its `AxisId` in `O(log S)`.
pub fn AxisTree::rank_to_id(self : AxisTree, rank : Int32) -> AxisId? {
  if rank < 0 || rank >= self.visible_len() {
    return None
  }
  let mut cur = self.root
  let mut rem = rank
  while cur != -1 {
    let lv = self.node_visible(self.nodes[cur].left)
    if rem < lv {
      cur = self.nodes[cur].left
    } else {
      let own_vis = if self.nodes[cur].seg.hidden {
        0
      } else {
        self.nodes[cur].seg.length
      }
      if rem < lv + own_vis {
        return Some(self.nodes[cur].seg.id_at(rem - lv))
      }
      rem = rem - lv - own_vis
      cur = self.nodes[cur].right
    }
  }
  None
}

///|
/// Maps a 0-based raw position (including tombstones) to `(AxisId, hidden)` in `O(log S)`.
pub fn AxisTree::raw_to_id(self : AxisTree, raw_pos : Int32) -> (AxisId, Bool)? {
  if raw_pos < 0 || raw_pos >= self.total_len() {
    return None
  }
  let mut cur = self.root
  let mut rem = raw_pos
  while cur != -1 {
    let lt = self.node_total(self.nodes[cur].left)
    if rem < lt {
      cur = self.nodes[cur].left
    } else {
      let own = self.nodes[cur].seg.length
      if rem < lt + own {
        let seg = self.nodes[cur].seg
        return Some((seg.id_at(rem - lt), seg.hidden))
      }
      rem = rem - lt - own
      cur = self.nodes[cur].right
    }
  }
  None
}

///|
fn AxisTree::raw_pos_to_node(
  self : AxisTree,
  raw_pos : Int32,
) -> (Int32, Int32)? {
  if raw_pos < 0 || raw_pos >= self.total_len() {
    return None
  }
  let mut cur = self.root
  let mut rem = raw_pos
  while cur != -1 {
    let lt = self.node_total(self.nodes[cur].left)
    if rem < lt {
      cur = self.nodes[cur].left
    } else {
      let own = self.nodes[cur].seg.length
      if rem < lt + own {
        return Some((cur, rem - lt))
      }
      rem = rem - lt - own
      cur = self.nodes[cur].right
    }
  }
  None
}

///|
fn AxisTree::node_visible_prefix(self : AxisTree, nid : Int32) -> Int32 {
  let mut vis = self.node_visible(self.nodes[nid].left)
  let mut cur = nid
  let mut p = self.nodes[cur].parent
  while p != -1 {
    if self.nodes[p].right == cur {
      let p_own = if self.nodes[p].seg.hidden {
        0
      } else {
        self.nodes[p].seg.length
      }
      vis = vis + self.node_visible(self.nodes[p].left) + p_own
    }
    cur = p
    p = self.nodes[cur].parent
  }
  vis
}

///|
fn AxisTree::node_raw_prefix(self : AxisTree, nid : Int32) -> Int32 {
  let mut raw = self.node_total(self.nodes[nid].left)
  let mut cur = nid
  let mut p = self.nodes[cur].parent
  while p != -1 {
    if self.nodes[p].right == cur {
      raw = raw + self.node_total(self.nodes[p].left) + self.nodes[p].seg.length
    }
    cur = p
    p = self.nodes[cur].parent
  }
  raw
}

///|
/// Maps an `AxisId` to its 0-based visible rank in `O(log k + log S)`.
/// Returns `None` if the ID is unknown or currently hidden.
pub fn AxisTree::id_to_rank(self : AxisTree, id : AxisId) -> Int32? {
  match self.index_lookup(id) {
    Some((nid, off)) =>
      if self.nodes[nid].seg.hidden {
        None
      } else {
        Some(self.node_visible_prefix(nid) + off)
      }
    None => None
  }
}

///|
/// Maps an `AxisId` to `(raw_pos, hidden)` in `O(log k + log S)`.
pub fn AxisTree::id_to_raw_pos(self : AxisTree, id : AxisId) -> (Int32, Bool)? {
  match self.index_lookup(id) {
    Some((nid, off)) =>
      Some((self.node_raw_prefix(nid) + off, self.nodes[nid].seg.hidden))
    None => None
  }
}

///|
/// Returns the first visible `(AxisId, visible_rank)` whose raw position lies in `[lo, hi]`.
pub fn AxisTree::first_visible_in_raw_range(
  self : AxisTree,
  lo : Int32,
  hi : Int32,
) -> (AxisId, Int32)? {
  let total = self.total_len()
  let start = if lo < 0 { 0 } else { lo }
  let end = if hi >= total { total - 1 } else { hi }
  if start > end || total == 0 {
    return None
  }
  match self.raw_pos_to_node(start) {
    Some((start_nid, off)) => {
      let mut cur = start_nid
      let mut cur_off = off
      let mut cur_raw = start
      while cur != -1 && cur_raw <= end {
        let seg = self.nodes[cur].seg
        if !seg.hidden {
          let rank = self.node_visible_prefix(cur) + cur_off
          return Some((seg.id_at(cur_off), rank))
        }
        let step = seg.length - cur_off
        cur_raw = cur_raw + step
        cur_off = 0
        cur = self.next_node(cur)
      }
      None
    }
    None => None
  }
}

///|
/// Returns the last visible `(AxisId, visible_rank)` whose raw position lies in `[lo, hi]`.
pub fn AxisTree::last_visible_in_raw_range(
  self : AxisTree,
  lo : Int32,
  hi : Int32,
) -> (AxisId, Int32)? {
  let total = self.total_len()
  let start = if lo < 0 { 0 } else { lo }
  let end = if hi >= total { total - 1 } else { hi }
  if start > end || total == 0 {
    return None
  }
  match self.raw_pos_to_node(end) {
    Some((end_nid, off)) => {
      let mut cur = end_nid
      let mut cur_off = off
      let mut cur_raw = end
      while cur != -1 && cur_raw >= start {
        let seg = self.nodes[cur].seg
        if !seg.hidden {
          let rank = self.node_visible_prefix(cur) + cur_off
          return Some((seg.id_at(cur_off), rank))
        }
        let step = cur_off + 1
        cur_raw = cur_raw - step
        cur = self.prev_node(cur)
        if cur != -1 {
          cur_off = self.nodes[cur].seg.length - 1
        }
      }
      None
    }
    None => None
  }
}

///|
/// Splits `nid` at internal `offset` (`0 < offset < length`), returning the right node id.
fn AxisTree::split_node_at(
  self : AxisTree,
  nid : Int32,
  offset : Int32,
) -> Int32 {
  let seg = self.nodes[nid].seg
  let origin = seg.id_start.origin_key()
  self.index_remove_range(origin, seg.id_start.offset_index())
  let left_seg : AxisSegment = {
    id_start: seg.id_start,
    length: offset,
    hidden: seg.hidden,
  }
  let right_seg : AxisSegment = {
    id_start: seg.id_at(offset),
    length: seg.length - offset,
    hidden: seg.hidden,
  }
  self.nodes[nid].seg = left_seg
  self.index_add(left_seg, nid)
  let right_nid = self.alloc_node(right_seg)
  self.index_add(right_seg, right_nid)
  self.insert_node_after(nid, right_nid)
  // Pull nid up in case insert went deeper without touching nid directly.
  let mut cur = nid
  while cur != -1 {
    self.pull(cur)
    cur = self.nodes[cur].parent
  }
  right_nid
}

///|
/// Inserts a contiguous visible run starting with `id_start` before `raw_pos`.
pub fn AxisTree::insert_run_before_raw(
  self : AxisTree,
  raw_pos : Int32,
  id_start : AxisId,
  count : Int32,
) -> Unit {
  if count <= 0 {
    return
  }
  let new_seg : AxisSegment = { id_start, length: count, hidden: false, }
  let total = self.total_len()
  if total == 0 || raw_pos >= total {
    let nid = self.alloc_node(new_seg)
    self.index_add(new_seg, nid)
    self.insert_node_before(-1, nid)
    let prev = self.prev_node(nid)
    if prev != -1 {
      self.try_coalesce_with_next(prev)
    }
    return
  }
  let clamped = if raw_pos < 0 { 0 } else { raw_pos }
  match self.raw_pos_to_node(clamped) {
    Some((target_nid, off)) => {
      let insert_before = if off > 0 {
        self.split_node_at(target_nid, off)
      } else {
        target_nid
      }
      let new_nid = self.alloc_node(new_seg)
      self.index_add(new_seg, new_nid)
      self.insert_node_before(insert_before, new_nid)
      let prev = self.prev_node(new_nid)
      self.try_coalesce_with_next(new_nid)
      if prev != -1 {
        self.try_coalesce_with_next(prev)
      }
    }
    None => ()
  }
}

///|
/// Sets visibility for a single `AxisId` (`hidden = true` keeps gap tombstone).
/// Returns true if the ID existed and its visibility changed.
pub fn AxisTree::set_id_hidden(
  self : AxisTree,
  id : AxisId,
  hidden : Bool,
) -> Bool {
  match self.index_lookup(id) {
    Some((nid, off)) => {
      if self.nodes[nid].seg.hidden == hidden {
        return false
      }
      let mut target = nid
      if off > 0 {
        target = self.split_node_at(target, off)
      }
      if self.nodes[target].seg.length > 1 {
        let _ = self.split_node_at(target, 1)
      }
      self.nodes[target].seg = { ..self.nodes[target].seg, hidden, }
      let mut cur = target
      while cur != -1 {
        self.pull(cur)
        cur = self.nodes[cur].parent
      }
      // Coalesce with next then prev.
      let prev = self.prev_node(target)
      self.try_coalesce_with_next(target)
      if prev != -1 {
        self.try_coalesce_with_next(prev)
      }
      true
    }
    None => false
  }
}

///|
/// Resolves insertion raw position using P48 gap rule:
/// before known `right` neighbor, or end sentinel if `right` is absent.
pub fn AxisTree::resolve_insert_raw_pos(
  self : AxisTree,
  left : AxisId?,
  right : AxisId?,
) -> Int32 {
  match right {
    Some(r) =>
      match self.id_to_raw_pos(r) {
        Some((pos, _)) => pos
        None =>
          match left {
            Some(l) =>
              match self.id_to_raw_pos(l) {
                Some((pos, _)) => pos + 1
                None => self.total_len()
              }
            None => self.total_len()
          }
      }
    None => self.total_len()
  }
}

///|
/// Returns all contiguous segments in current axis order.
pub fn AxisTree::segments_in_order(self : AxisTree) -> Array[AxisSegment] {
  let out : Array[AxisSegment] = []
  let mut cur = if self.root == -1 { -1 } else { self.subtree_min(self.root) }
  while cur != -1 {
    out.push(self.nodes[cur].seg)
    cur = self.next_node(cur)
  }
  out
}

///|
/// Returns all visible `AxisId`s (for small-axis test assertions and parity checks).
pub fn AxisTree::visible_ids_list(self : AxisTree) -> Array[AxisId] {
  let out : Array[AxisId] = []
  let mut cur = if self.root == -1 { -1 } else { self.subtree_min(self.root) }
  while cur != -1 {
    let seg = self.nodes[cur].seg
    if !seg.hidden {
      for i in 0..<seg.length {
        out.push(seg.id_at(i))
      }
    }
    cur = self.next_node(cur)
  }
  out
}
