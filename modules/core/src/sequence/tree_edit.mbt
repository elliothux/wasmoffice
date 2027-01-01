///|
/// Persistent mutation, split/join, range move, and leaf-key rebalance
/// operations for `PersistentSeq[T]`.

///|
fn[T] leaf_key_at(node : Node[T], leaf_idx : Int32) -> OrderKey? {
  let mut cur = node
  let mut rem = leaf_idx
  for ;; {
    match cur {
      Leaf(_, key, _, _) => return if rem == 0 { Some(key) } else { None }
      Internal(children, _, _, _, _) => {
        let mut found = false
        for i in 0..<children.length() {
          let lc = node_leaf_count(children[i])
          if rem < lc {
            cur = children[i]
            found = true
            break
          }
          rem -= lc
        }
        if !found {
          return None
        }
      }
    }
  }
}

///|
/// Return `(leaf_idx, leaf_key, local_offset, leaf_len)` for insertion/split
/// at `rank` (`0 <= rank <= count`).
fn[T] find_leaf_for_rank(
  node : Node[T],
  rank : Int32,
) -> (Int32, OrderKey, Int32, Int32) {
  let mut cur = node
  let mut rem = rank
  let mut l_acc = 0
  for ;; {
    match cur {
      Leaf(_, key, items, _) => return (l_acc, key, rem, items.length())
      Internal(children, _, _, _, _) => {
        let len = children.length()
        let mut idx = len - 1
        for i in 0..<len {
          let c = children[i]
          let cnt = node_summary(c).count
          if rem < cnt || i == len - 1 {
            idx = i
            break
          }
          rem -= cnt
          l_acc += node_leaf_count(c)
        }
        cur = children[idx]
      }
    }
  }
}

///|
fn[T] rekey_range_node(
  node : Node[T],
  base_leaf_idx : Int32,
  lo_leaf : Int32,
  hi_leaf : Int32,
  new_keys : Array[OrderKey],
  l2k : Hamt[OrderKey],
) -> (Node[T], Hamt[OrderKey]) raise @base.CoreError {
  let lc = node_leaf_count(node)
  let node_end = base_leaf_idx + lc
  if node_end <= lo_leaf || base_leaf_idx >= hi_leaf {
    return (node, l2k)
  }
  match node {
    Leaf(lid, _, items, summary) => {
      let nk = new_keys[base_leaf_idx - lo_leaf]
      (Leaf(lid, nk, items, summary), l2k.set(lid, nk))
    }
    Internal(children, _, _, _, _) => {
      let next = FixedArray::make(children.length(), children[0])
      let mut cur_l = base_leaf_idx
      let mut cur_map = l2k
      for i in 0..<children.length() {
        let c = children[i]
        let clc = node_leaf_count(c)
        let (nc, nm) = rekey_range_node(
          c, cur_l, lo_leaf, hi_leaf, new_keys, cur_map,
        )
        next[i] = nc
        cur_map = nm
        cur_l += clc
      }
      (make_internal(next), cur_map)
    }
  }
}

///|
/// Rebalance a minimal contiguous window of leaves around `ins_leaf_idx` to
/// make room for `new_count` new leaf keys strictly ordered at depth
/// `<= MAX_KEY_DIGITS`. Never modifies `node_to_leaf` or any entry's `NodeRev`.
fn[T] rebalance_leaf_keys_for_insert(
  root : Node[T],
  ins_leaf_idx : Int32,
  new_count : Int32,
  l2k : Hamt[OrderKey],
) -> (Node[T], Hamt[OrderKey], Array[OrderKey]) raise @base.CoreError {
  let n_leaves = node_leaf_count(root)
  let mut radius = 1
  let mut chosen_lo = 0
  let mut chosen_hi = n_leaves
  let mut chosen_keys : Array[OrderKey] = []
  for ;; {
    let lo = if ins_leaf_idx - radius < 0 { 0 } else { ins_leaf_idx - radius }
    let hi = if ins_leaf_idx + radius > n_leaves {
      n_leaves
    } else {
      ins_leaf_idx + radius
    }
    let outer_left = if lo > 0 { leaf_key_at(root, lo - 1) } else { None }
    let outer_right = if hi < n_leaves { leaf_key_at(root, hi) } else { None }
    let total_w = hi - lo + new_count
    match
      OrderKey::space_evenly_bounded(
        outer_left,
        outer_right,
        total_w,
        min_step=4,
      ) {
      Some(keys) => {
        chosen_lo = lo
        chosen_hi = hi
        chosen_keys = keys
        break
      }
      None => {
        if lo == 0 && hi == n_leaves {
          match
            OrderKey::space_evenly_bounded(None, None, total_w, min_step=1) {
            Some(keys) => {
              chosen_lo = 0
              chosen_hi = n_leaves
              chosen_keys = keys
              break
            }
            None =>
              abort(
                "leaf OrderKey space exhausted at MAX_KEY_DIGITS=\{MAX_KEY_DIGITS}",
              )
          }
        }
        radius = if radius > n_leaves { n_leaves + 1 } else { radius * 2 }
      }
    }
  }
  let prefix_len = ins_leaf_idx - chosen_lo
  let existing_len = chosen_hi - chosen_lo
  let existing_keys : Array[OrderKey] = Array(capacity=existing_len)
  for i in 0..<prefix_len {
    existing_keys.push(chosen_keys[i])
  }
  let new_keys : Array[OrderKey] = Array(capacity=new_count)
  for i in 0..<new_count {
    new_keys.push(chosen_keys[prefix_len + i])
  }
  for i in prefix_len..<existing_len {
    existing_keys.push(chosen_keys[new_count + i])
  }
  let (nr, nl2k) = rekey_range_node(
    root, 0, chosen_lo, chosen_hi, existing_keys, l2k,
  )
  (nr, nl2k, new_keys)
}

///|
fn[T] allocate_single_leaf_key(
  root : Node[T],
  ins_leaf_idx : Int32,
  l2k : Hamt[OrderKey],
) -> (Node[T], Hamt[OrderKey], OrderKey) raise @base.CoreError {
  let n_leaves = node_leaf_count(root)
  let left_bound = if ins_leaf_idx > 0 {
    leaf_key_at(root, ins_leaf_idx - 1)
  } else {
    None
  }
  let right_bound = if ins_leaf_idx < n_leaves {
    leaf_key_at(root, ins_leaf_idx)
  } else {
    None
  }
  let cand = OrderKey::between(left_bound, right_bound)
  if cand.digit_len() <= MAX_KEY_DIGITS {
    (root, l2k, cand)
  } else {
    let (nr, nl2k, keys) = rebalance_leaf_keys_for_insert(
      root, ins_leaf_idx, 1, l2k,
    )
    (nr, nl2k, keys[0])
  }
}

///|
fn[T] split_leaf_insert(
  leaf_id : UInt64,
  leaf_key : OrderKey,
  items : FixedArray[SeqEntry[T]],
  local_pos : Int32,
  entry : SeqEntry[T],
  new_leaf_id : UInt64,
  new_leaf_key : OrderKey,
  insert_left : Bool,
  n2l : Hamt[LeafLoc],
  l2k : Hamt[OrderKey],
) -> (Node[T], Node[T], Hamt[LeafLoc], Hamt[OrderKey]) raise @base.CoreError {
  let len = items.length()
  let combined = FixedArray::make(len + 1, entry)
  for i in 0..<local_pos {
    combined[i] = items[i]
  }
  combined[local_pos] = entry
  for i in local_pos..<len {
    combined[i + 1] = items[i]
  }
  let mid = combined.length() / 2
  let left_arr = FixedArray::make(mid, combined[0])
  let right_arr = FixedArray::make(combined.length() - mid, combined[mid])
  for i in 0..<mid {
    left_arr[i] = combined[i]
  }
  for i in mid..<combined.length() {
    right_arr[i - mid] = combined[i]
  }
  let mut nn2l = n2l
  let nl2k = l2k.set(new_leaf_id, new_leaf_key)
  if insert_left {
    for i in 0..<left_arr.length() {
      nn2l = nn2l.set(left_arr[i].id.value(), {
        leaf_id: new_leaf_id,
        slot_hint: i,
      })
    }
    if local_pos >= mid {
      nn2l = nn2l.set(entry.id.value(), { leaf_id, slot_hint: local_pos - mid, })
    }
    (
      make_leaf(new_leaf_id, new_leaf_key, left_arr),
      make_leaf(leaf_id, leaf_key, right_arr),
      nn2l,
      nl2k,
    )
  } else {
    if local_pos < mid {
      nn2l = nn2l.set(entry.id.value(), { leaf_id, slot_hint: local_pos, })
    }
    for i in 0..<right_arr.length() {
      nn2l = nn2l.set(right_arr[i].id.value(), {
        leaf_id: new_leaf_id,
        slot_hint: i,
      })
    }
    (
      make_leaf(leaf_id, leaf_key, left_arr),
      make_leaf(new_leaf_id, new_leaf_key, right_arr),
      nn2l,
      nl2k,
    )
  }
}

///|
fn[T] insert_by_rank_node(
  node : Node[T],
  rank : Int32,
  entry : SeqEntry[T],
  split_info : (UInt64, OrderKey, Bool)?,
  n2l : Hamt[LeafLoc],
  l2k : Hamt[OrderKey],
) -> (Node[T], Node[T]?, Hamt[LeafLoc], Hamt[OrderKey]) raise @base.CoreError {
  match node {
    Leaf(lid, lk, items, _) => {
      let len = items.length()
      if len < LEAF_MAX {
        let next = FixedArray::make(len + 1, entry)
        for i in 0..<rank {
          next[i] = items[i]
        }
        next[rank] = entry
        for i in rank..<len {
          next[i + 1] = items[i]
        }
        let nn2l = n2l.set(entry.id.value(), { leaf_id: lid, slot_hint: rank, })
        (make_leaf(lid, lk, next), None, nn2l, l2k)
      } else {
        let (nlid, nlk, ins_left) = split_info.unwrap()
        let (ln, rn, nn2l, nl2k) = split_leaf_insert(
          lid, lk, items, rank, entry, nlid, nlk, ins_left, n2l, l2k,
        )
        (ln, Some(rn), nn2l, nl2k)
      }
    }
    Internal(children, _, _, _, _) => {
      let len = children.length()
      let mut rem = rank
      let mut idx = len - 1
      for i in 0..<len {
        let cnt = node_summary(children[i]).count
        if rem < cnt || i == len - 1 {
          idx = i
          break
        }
        rem -= cnt
      }
      let (lc, opt_rc, nn2l, nl2k) = insert_by_rank_node(
        children[idx],
        rem,
        entry,
        split_info,
        n2l,
        l2k,
      )
      match opt_rc {
        None => {
          let next = FixedArray::make(len, lc)
          for i in 0..<len {
            next[i] = if i == idx { lc } else { children[i] }
          }
          (make_internal(next), None, nn2l, nl2k)
        }
        Some(rc) => {
          let combined = FixedArray::make(len + 1, lc)
          for i in 0..<idx {
            combined[i] = children[i]
          }
          combined[idx] = lc
          combined[idx + 1] = rc
          for i in (idx + 1)..<len {
            combined[i + 1] = children[i]
          }
          if combined.length() <= BRANCH_MAX {
            (make_internal(combined), None, nn2l, nl2k)
          } else {
            let mid = combined.length() / 2
            let left = FixedArray::make(mid, combined[0])
            let right = FixedArray::make(combined.length() - mid, combined[mid])
            for i in 0..<mid {
              left[i] = combined[i]
            }
            for i in mid..<combined.length() {
              right[i - mid] = combined[i]
            }
            (make_internal(left), Some(make_internal(right)), nn2l, nl2k)
          }
        }
      }
    }
  }
}

///|
/// Insert `entry` at 0-based `rank` (`0..=self.length()`), returning a new
/// snapshot without mutating `self`.
///
/// Raises `@base.CoreError::OutOfBounds` if `rank` is out of range, or
/// `@base.CoreError::InvalidTarget` on negative weight or duplicate `NodeId`.
pub fn[T] PersistentSeq::insert_at(
  self : PersistentSeq[T],
  rank : Int32,
  entry : SeqEntry[T],
) -> PersistentSeq[T] raise @base.CoreError {
  let len = self.length()
  if rank < 0 || rank > len {
    raise @base.OutOfBounds(index=rank, len=len + 1)
  }
  validate_weight(entry.weight)
  if !(self.node_to_leaf.get(entry.id.value()) is None) {
    raise @base.InvalidTarget(reason="duplicate NodeId \{entry.id.to_string()}")
  }
  match self.root {
    None => {
      let lid = self.next_leaf_id
      let key = OrderKey::between(None, None)
      let nn2l = self.node_to_leaf.set(entry.id.value(), {
        leaf_id: lid,
        slot_hint: 0,
      })
      let nl2k = self.leaf_to_key.set(lid, key)
      {
        root: Some(make_leaf(lid, key, [entry])),
        node_to_leaf: nn2l,
        leaf_to_key: nl2k,
        next_leaf_id: lid + 1UL,
      }
    }
    Some(root) => {
      let (lidx, _, local_pos, leaf_len) = find_leaf_for_rank(root, rank)
      let mut cur_root = root
      let mut cur_l2k = self.leaf_to_key
      let mut next_lid = self.next_leaf_id
      let split_info : (UInt64, OrderKey, Bool)? = if leaf_len >= LEAF_MAX {
        let insert_left = local_pos < LEAF_MAX / 2
        let ins_pos = if insert_left { lidx } else { lidx + 1 }
        let (nr, nl2k, new_key) = allocate_single_leaf_key(
          cur_root, ins_pos, cur_l2k,
        )
        cur_root = nr
        cur_l2k = nl2k
        let nlid = next_lid
        next_lid += 1UL
        Some((nlid, new_key, insert_left))
      } else {
        None
      }
      let (left, opt_right, nn2l, nl2k) = insert_by_rank_node(
        cur_root,
        rank,
        entry,
        split_info,
        self.node_to_leaf,
        cur_l2k,
      )
      let final_root = match opt_right {
        None => left
        Some(right) => make_internal([left, right])
      }
      {
        root: Some(final_root),
        node_to_leaf: nn2l,
        leaf_to_key: nl2k,
        next_leaf_id: next_lid,
      }
    }
  }
}

///|
fn[T] update_by_rank_node(
  node : Node[T],
  rank : Int32,
  entry : SeqEntry[T],
) -> Node[T] raise @base.CoreError {
  match node {
    Leaf(lid, lk, items, _) => {
      let next = FixedArray::make(items.length(), entry)
      for i in 0..<items.length() {
        next[i] = if i == rank { entry } else { items[i] }
      }
      make_leaf(lid, lk, next)
    }
    Internal(children, _, _, _, _) => {
      let len = children.length()
      let mut rem = rank
      let mut idx = len - 1
      for i in 0..<len {
        let cnt = node_summary(children[i]).count
        if rem < cnt {
          idx = i
          break
        }
        rem -= cnt
      }
      let updated = update_by_rank_node(children[idx], rem, entry)
      let next = FixedArray::make(len, updated)
      for i in 0..<len {
        next[i] = if i == idx { updated } else { children[i] }
      }
      make_internal(next)
    }
  }
}

///|
/// Replace the payload, revision, and weight of the entry at `rank`.
///
/// Raises `@base.CoreError::OutOfBounds` if `rank` is out of range, or
/// `@base.CoreError::InvalidTarget` if `entry.id` does not match the existing
/// entry's `NodeId` at `rank` or if `entry.weight < 0`.
pub fn[T] PersistentSeq::update_at(
  self : PersistentSeq[T],
  rank : Int32,
  entry : SeqEntry[T],
) -> PersistentSeq[T] raise @base.CoreError {
  let len = self.length()
  if rank < 0 || rank >= len {
    raise @base.OutOfBounds(index=rank, len~)
  }
  validate_weight(entry.weight)
  match self.get_by_rank(rank) {
    None => raise @base.OutOfBounds(index=rank, len~)
    Some(existing) =>
      if existing.id != entry.id {
        raise @base.InvalidTarget(
          reason="update_at NodeId mismatch: expected \{existing.id.to_string()}, got \{entry.id.to_string()}",
        )
      }
  }
  { ..self, root: Some(update_by_rank_node(self.root.unwrap(), rank, entry)), }
}

///|
/// Update an entry identified by stable `NodeId` in `O(log N)` time.
///
/// Raises `@base.CoreError::InvalidTarget` if `id` is absent/deleted or if
/// `new_weight < 0`.
pub fn[T] PersistentSeq::update_by_id(
  self : PersistentSeq[T],
  id : @base.NodeId,
  new_rev : @base.NodeRev,
  new_weight : Int32,
  new_payload : T,
) -> PersistentSeq[T] raise @base.CoreError {
  validate_weight(new_weight)
  let rank = match self.locate_by_id(id) {
    None =>
      raise @base.InvalidTarget(
        reason="unknown or deleted NodeId \{id.to_string()}",
      )
    Some(r) => r
  }
  let entry = SeqEntry::new(id, new_rev, new_weight, new_payload)
  { ..self, root: Some(update_by_rank_node(self.root.unwrap(), rank, entry)), }
}

///|
fn[T] merge_or_borrow_children(
  left : Node[T],
  right : Node[T],
  n2l : Hamt[LeafLoc],
  l2k : Hamt[OrderKey],
) -> (Node[T], Node[T]?, Hamt[LeafLoc], Hamt[OrderKey]) raise @base.CoreError {
  match (left, right) {
    (Leaf(llid, llk, litems, _), Leaf(rlid, rlk, ritems, _)) => {
      let total = litems.length() + ritems.length()
      let merged = FixedArray::make(total, litems[0])
      for i in 0..<litems.length() {
        merged[i] = litems[i]
      }
      for i in 0..<ritems.length() {
        merged[litems.length() + i] = ritems[i]
      }
      let mut nn2l = n2l
      if total <= LEAF_MAX {
        for i in 0..<ritems.length() {
          nn2l = nn2l.set(ritems[i].id.value(), {
            leaf_id: llid,
            slot_hint: litems.length() + i,
          })
        }
        (make_leaf(llid, llk, merged), None, nn2l, l2k.remove(rlid))
      } else {
        let mid = total / 2
        let a = FixedArray::make(mid, merged[0])
        let b = FixedArray::make(total - mid, merged[mid])
        for i in 0..<mid {
          a[i] = merged[i]
        }
        for i in mid..<total {
          b[i - mid] = merged[i]
        }
        if mid < litems.length() {
          for i in mid..<litems.length() {
            nn2l = nn2l.set(merged[i].id.value(), {
              leaf_id: rlid,
              slot_hint: i - mid,
            })
          }
        } else if mid > litems.length() {
          for i in litems.length()..<mid {
            nn2l = nn2l.set(merged[i].id.value(), {
              leaf_id: llid,
              slot_hint: i,
            })
          }
        }
        (make_leaf(llid, llk, a), Some(make_leaf(rlid, rlk, b)), nn2l, l2k)
      }
    }
    (Internal(lc, _, _, _, _), Internal(rc, _, _, _, _)) => {
      let total = lc.length() + rc.length()
      let merged = FixedArray::make(total, lc[0])
      for i in 0..<lc.length() {
        merged[i] = lc[i]
      }
      for i in 0..<rc.length() {
        merged[lc.length() + i] = rc[i]
      }
      if total <= BRANCH_MAX {
        (make_internal(merged), None, n2l, l2k)
      } else {
        let mid = total / 2
        let a = FixedArray::make(mid, merged[0])
        let b = FixedArray::make(total - mid, merged[mid])
        for i in 0..<mid {
          a[i] = merged[i]
        }
        for i in mid..<total {
          b[i - mid] = merged[i]
        }
        (make_internal(a), Some(make_internal(b)), n2l, l2k)
      }
    }
    _ => (left, Some(right), n2l, l2k)
  }
}

///|
fn[T] delete_by_rank_node(
  node : Node[T],
  rank : Int32,
  n2l : Hamt[LeafLoc],
  l2k : Hamt[OrderKey],
) -> (Node[T]?, SeqEntry[T], Hamt[LeafLoc], Hamt[OrderKey]) raise @base.CoreError {
  match node {
    Leaf(lid, lk, items, _) => {
      let len = items.length()
      let removed = items[rank]
      let nn2l = n2l.remove(removed.id.value())
      if len == 1 {
        (None, removed, nn2l, l2k.remove(lid))
      } else {
        let next = FixedArray::make(len - 1, items[0])
        let mut w = 0
        for i in 0..<len {
          if i != rank {
            next[w] = items[i]
            w += 1
          }
        }
        (Some(make_leaf(lid, lk, next)), removed, nn2l, l2k)
      }
    }
    Internal(children, _, _, _, _) => {
      let len = children.length()
      let mut rem = rank
      let mut idx = len - 1
      for i in 0..<len {
        let cnt = node_summary(children[i]).count
        if rem < cnt {
          idx = i
          break
        }
        rem -= cnt
      }
      let (opt_child, removed, n2l1, l2k1) = delete_by_rank_node(
        children[idx],
        rem,
        n2l,
        l2k,
      )
      let buf : Array[Node[T]] = []
      for i in 0..<len {
        if i == idx {
          match opt_child {
            Some(c) => buf.push(c)
            None => ()
          }
        } else {
          buf.push(children[i])
        }
      }
      if buf.is_empty() {
        return (None, removed, n2l1, l2k1)
      }
      let target_pos = match opt_child {
        Some(_) => idx
        None => if idx < buf.length() { idx } else { buf.length() - 1 }
      }
      let min_thresh = match buf[target_pos] {
        Leaf(_, _, _, _) => LEAF_MIN
        Internal(_, _, _, _, _) => BRANCH_MIN
      }
      let mut n2l2 = n2l1
      let mut l2k2 = l2k1
      if buf.length() > 1 && node_len(buf[target_pos]) < min_thresh {
        let left_i = if target_pos > 0 { target_pos - 1 } else { 0 }
        let right_i = left_i + 1
        let (a, opt_b, nn2l, nl2k) = merge_or_borrow_children(
          buf[left_i],
          buf[right_i],
          n2l2,
          l2k2,
        )
        n2l2 = nn2l
        l2k2 = nl2k
        match opt_b {
          None => {
            buf[left_i] = a
            ignore(buf.remove(right_i))
          }
          Some(b) => {
            buf[left_i] = a
            buf[right_i] = b
          }
        }
      }
      let arr = FixedArray::make(buf.length(), buf[0])
      for i in 0..<buf.length() {
        arr[i] = buf[i]
      }
      (Some(make_internal(arr)), removed, n2l2, l2k2)
    }
  }
}

///|
/// Delete the entry at `rank`, returning `(next_seq, removed_entry)`.
pub fn[T] PersistentSeq::delete_at(
  self : PersistentSeq[T],
  rank : Int32,
) -> (PersistentSeq[T], SeqEntry[T]) raise @base.CoreError {
  let len = self.length()
  if rank < 0 || rank >= len {
    raise @base.OutOfBounds(index=rank, len~)
  }
  let (opt_nr, removed, nn2l, nl2k) = delete_by_rank_node(
    self.root.unwrap(),
    rank,
    self.node_to_leaf,
    self.leaf_to_key,
  )
  let final_root = match opt_nr {
    None => None
    Some(Internal(children, _, _, _, _)) =>
      if children.length() == 1 {
        Some(children[0])
      } else {
        opt_nr
      }
    Some(_) => opt_nr
  }
  (
    { ..self, root: final_root, node_to_leaf: nn2l, leaf_to_key: nl2k, },
    removed,
  )
}
