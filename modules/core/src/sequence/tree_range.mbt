///|
fn[T] wrap_children_opt(
  children : Array[Node[T]],
) -> Node[T]? raise @base.CoreError {
  if children.is_empty() {
    None
  } else if children.length() == 1 {
    Some(children[0])
  } else {
    let arr = FixedArray::make(children.length(), children[0])
    for i in 0..<children.length() {
      arr[i] = children[i]
    }
    Some(make_internal(arr))
  }
}

///|
fn[T] join_pair(
  left : Node[T],
  right : Node[T],
  n2l : Hamt[LeafLoc],
  l2k : Hamt[OrderKey],
) -> (Node[T], Node[T]?, Hamt[LeafLoc], Hamt[OrderKey]) raise @base.CoreError {
  let lh = node_height(left)
  let rh = node_height(right)
  if lh == rh {
    return merge_or_borrow_children(left, right, n2l, l2k)
  }
  if lh > rh {
    match left {
      Internal(children, _, _, _, _) => {
        let last = children.length() - 1
        let (a, opt_b, nn2l, nl2k) = join_pair(children[last], right, n2l, l2k)
        match opt_b {
          None => {
            let next = FixedArray::make(children.length(), a)
            for i in 0..<last {
              next[i] = children[i]
            }
            next[last] = a
            (make_internal(next), None, nn2l, nl2k)
          }
          Some(b) => {
            let combined = FixedArray::make(children.length() + 1, a)
            for i in 0..<last {
              combined[i] = children[i]
            }
            combined[last] = a
            combined[last + 1] = b
            if combined.length() <= BRANCH_MAX {
              (make_internal(combined), None, nn2l, nl2k)
            } else {
              let mid = combined.length() / 2
              let larr = FixedArray::make(mid, combined[0])
              let rarr = FixedArray::make(
                combined.length() - mid,
                combined[mid],
              )
              for i in 0..<mid {
                larr[i] = combined[i]
              }
              for i in mid..<combined.length() {
                rarr[i - mid] = combined[i]
              }
              (make_internal(larr), Some(make_internal(rarr)), nn2l, nl2k)
            }
          }
        }
      }
      Leaf(_, _, _, _) => (left, Some(right), n2l, l2k)
    }
  } else {
    match right {
      Internal(children, _, _, _, _) => {
        let (a, opt_b, nn2l, nl2k) = join_pair(left, children[0], n2l, l2k)
        match opt_b {
          None => {
            let next = FixedArray::make(children.length(), a)
            next[0] = a
            for i in 1..<children.length() {
              next[i] = children[i]
            }
            (make_internal(next), None, nn2l, nl2k)
          }
          Some(b) => {
            let combined = FixedArray::make(children.length() + 1, a)
            combined[0] = a
            combined[1] = b
            for i in 1..<children.length() {
              combined[i + 1] = children[i]
            }
            if combined.length() <= BRANCH_MAX {
              (make_internal(combined), None, nn2l, nl2k)
            } else {
              let mid = combined.length() / 2
              let larr = FixedArray::make(mid, combined[0])
              let rarr = FixedArray::make(
                combined.length() - mid,
                combined[mid],
              )
              for i in 0..<mid {
                larr[i] = combined[i]
              }
              for i in mid..<combined.length() {
                rarr[i - mid] = combined[i]
              }
              (make_internal(larr), Some(make_internal(rarr)), nn2l, nl2k)
            }
          }
        }
      }
      Leaf(_, _, _, _) => (left, Some(right), n2l, l2k)
    }
  }
}

///|
fn[T] join_trees(
  left : Node[T]?,
  right : Node[T]?,
  n2l : Hamt[LeafLoc],
  l2k : Hamt[OrderKey],
) -> (Node[T]?, Hamt[LeafLoc], Hamt[OrderKey]) raise @base.CoreError {
  match (left, right) {
    (None, r) => (r, n2l, l2k)
    (l, None) => (l, n2l, l2k)
    (Some(l), Some(r)) => {
      let (a, opt_b, nn2l, nl2k) = join_pair(l, r, n2l, l2k)
      match opt_b {
        None => (Some(a), nn2l, nl2k)
        Some(b) => (Some(make_internal([a, b])), nn2l, nl2k)
      }
    }
  }
}

///|
fn[T] split_node(
  node : Node[T],
  rank : Int32,
  cut_info : (UInt64, OrderKey)?,
  n2l : Hamt[LeafLoc],
  l2k : Hamt[OrderKey],
) -> (Node[T]?, Node[T]?, Hamt[LeafLoc], Hamt[OrderKey]) raise @base.CoreError {
  let total = node_summary(node).count
  if rank <= 0 {
    return (None, Some(node), n2l, l2k)
  }
  if rank >= total {
    return (Some(node), None, n2l, l2k)
  }
  match node {
    Leaf(lid, lk, items, _) => {
      let (new_lid, new_lk) = cut_info.unwrap()
      let left_arr = FixedArray::make(rank, items[0])
      for i in 0..<rank {
        left_arr[i] = items[i]
      }
      let rlen = items.length() - rank
      let right_arr = FixedArray::make(rlen, items[rank])
      let mut nn2l = n2l
      for i in 0..<rlen {
        let entry = items[rank + i]
        right_arr[i] = entry
        nn2l = nn2l.set(entry.id.value(), { leaf_id: new_lid, slot_hint: i, })
      }
      let nl2k = l2k.set(new_lid, new_lk)
      (
        Some(make_leaf(lid, lk, left_arr)),
        Some(make_leaf(new_lid, new_lk, right_arr)),
        nn2l,
        nl2k,
      )
    }
    Internal(children, _, _, _, _) => {
      let mut rem = rank
      let mut idx = 0
      for i in 0..<children.length() {
        let cnt = node_summary(children[i]).count
        if rem < cnt {
          idx = i
          break
        }
        rem -= cnt
        if rem == 0 {
          idx = i + 1
          break
        }
      }
      let left_prefix : Array[Node[T]] = []
      for i in 0..<idx {
        left_prefix.push(children[i])
      }
      if rem == 0 {
        let right_suffix : Array[Node[T]] = []
        for i in idx..<children.length() {
          right_suffix.push(children[i])
        }
        return (
          wrap_children_opt(left_prefix),
          wrap_children_opt(right_suffix),
          n2l,
          l2k,
        )
      }
      let (sub_l, sub_r, n2l1, l2k1) = split_node(
        children[idx],
        rem,
        cut_info,
        n2l,
        l2k,
      )
      let right_suffix : Array[Node[T]] = []
      for i in (idx + 1)..<children.length() {
        right_suffix.push(children[i])
      }
      let (left_tree, n2l2, l2k2) = join_trees(
        wrap_children_opt(left_prefix),
        sub_l,
        n2l1,
        l2k1,
      )
      let (right_tree, n2l3, l2k3) = join_trees(
        sub_r,
        wrap_children_opt(right_suffix),
        n2l2,
        l2k2,
      )
      (left_tree, right_tree, n2l3, l2k3)
    }
  }
}

///|
fn[T] split_tree(
  root : Node[T]?,
  rank : Int32,
  n2l : Hamt[LeafLoc],
  l2k : Hamt[OrderKey],
  next_lid : UInt64,
) -> (Node[T]?, Node[T]?, Hamt[LeafLoc], Hamt[OrderKey], UInt64) raise @base.CoreError {
  match root {
    None => (None, None, n2l, l2k, next_lid)
    Some(r) => {
      let total = node_summary(r).count
      if rank <= 0 {
        return (None, Some(r), n2l, l2k, next_lid)
      }
      if rank >= total {
        return (Some(r), None, n2l, l2k, next_lid)
      }
      let (lidx, _, local_pos, leaf_len) = find_leaf_for_rank(r, rank)
      let mut cur_root = r
      let mut cur_l2k = l2k
      let mut cur_next = next_lid
      let cut_info : (UInt64, OrderKey)? = if local_pos > 0 &&
        local_pos < leaf_len {
        let (nr, nl2k, new_key) = allocate_single_leaf_key(
          cur_root,
          lidx + 1,
          cur_l2k,
        )
        cur_root = nr
        cur_l2k = nl2k
        let nlid = cur_next
        cur_next += 1UL
        Some((nlid, new_key))
      } else {
        None
      }
      let (lt, rt, nn2l, nl2k) = split_node(
        cur_root, rank, cut_info, n2l, cur_l2k,
      )
      (lt, rt, nn2l, nl2k, cur_next)
    }
  }
}

///|
fn[T] collect_and_remove_tree(
  node : Node[T],
  out : Array[SeqEntry[T]],
  n2l : Hamt[LeafLoc],
  l2k : Hamt[OrderKey],
) -> (Hamt[LeafLoc], Hamt[OrderKey]) {
  match node {
    Leaf(lid, _, items, _) => {
      let mut nn2l = n2l
      for i in 0..<items.length() {
        let entry = items[i]
        out.push(entry)
        nn2l = nn2l.remove(entry.id.value())
      }
      (nn2l, l2k.remove(lid))
    }
    Internal(children, _, _, _, _) => {
      let mut cur_n2l = n2l
      let mut cur_l2k = l2k
      for child in children {
        let (nn, nl) = collect_and_remove_tree(child, out, cur_n2l, cur_l2k)
        cur_n2l = nn
        cur_l2k = nl
      }
      (cur_n2l, cur_l2k)
    }
  }
}

///|
/// Delete `[start_rank, start_rank + count)` in `O(log N + count)` time using
/// structural split/join. Returns `(next_seq, removed_entries)`.
pub fn[T] PersistentSeq::delete_range(
  self : PersistentSeq[T],
  start_rank : Int32,
  count : Int32,
) -> (PersistentSeq[T], Array[SeqEntry[T]]) raise @base.CoreError {
  let len = self.length()
  if count < 0 || start_rank < 0 || start_rank > len || count > len - start_rank {
    raise @base.OutOfBounds(index=start_rank, len~)
  }
  if count == 0 {
    return (self, [])
  }
  if count == 1 {
    let (next, removed) = self.delete_at(start_rank)
    return (next, [removed])
  }
  let (left, rest, n2l1, l2k1, lid1) = split_tree(
    self.root,
    start_rank,
    self.node_to_leaf,
    self.leaf_to_key,
    self.next_leaf_id,
  )
  let (mid, right, n2l2, l2k2, lid2) = split_tree(rest, count, n2l1, l2k1, lid1)
  let removed : Array[SeqEntry[T]] = Array(capacity=count)
  let (n2l3, l2k3) = match mid {
    None => (n2l2, l2k2)
    Some(m) => collect_and_remove_tree(m, removed, n2l2, l2k2)
  }
  let (joined, n2l4, l2k4) = join_trees(left, right, n2l3, l2k3)
  (
    { root: joined, node_to_leaf: n2l4, leaf_to_key: l2k4, next_leaf_id: lid2, },
    removed,
  )
}

///|
/// Rekey `mid` leaves to fit strictly between `left` and `right`, expanding a
/// minimal leaf window across the seam of `left` / `right` if needed.
/// Never touches `node_to_leaf` for interior leaves of `mid`.
fn[T] rekey_mid_between(
  left : Node[T]?,
  mid : Node[T],
  right : Node[T]?,
  l2k : Hamt[OrderKey],
) -> (Node[T]?, Node[T], Node[T]?, Hamt[OrderKey]) raise @base.CoreError {
  let m_leaves = node_leaf_count(mid)
  let lk = left.map(node_max_key)
  let rk = right.map(node_min_key)
  match OrderKey::space_evenly_bounded(lk, rk, m_leaves, min_step=4) {
    Some(mid_keys) => {
      let (new_mid, nl2k) = rekey_range_node(mid, 0, 0, m_leaves, mid_keys, l2k)
      (left, new_mid, right, nl2k)
    }
    None => {
      let l_total = match left {
        None => 0
        Some(l) => node_leaf_count(l)
      }
      let r_total = match right {
        None => 0
        Some(r) => node_leaf_count(r)
      }
      let max_span = if l_total > r_total { l_total } else { r_total }
      let mut radius = 1
      let mut l_lo = 0
      let mut r_hi = r_total
      let mut chosen_keys : Array[OrderKey] = []
      for ;; {
        let next_l_lo = if l_total - radius < 0 { 0 } else { l_total - radius }
        let next_r_hi = if radius > r_total { r_total } else { radius }
        let outer_left = match left {
          Some(l) =>
            if next_l_lo > 0 {
              leaf_key_at(l, next_l_lo - 1)
            } else {
              None
            }
          None => None
        }
        let outer_right = match right {
          Some(r) =>
            if next_r_hi < r_total {
              leaf_key_at(r, next_r_hi)
            } else {
              None
            }
          None => None
        }
        let total_w = l_total - next_l_lo + m_leaves + next_r_hi
        match
          OrderKey::space_evenly_bounded(
            outer_left,
            outer_right,
            total_w,
            min_step=4,
          ) {
          Some(keys) => {
            l_lo = next_l_lo
            r_hi = next_r_hi
            chosen_keys = keys
            break
          }
          None => {
            if next_l_lo == 0 && next_r_hi == r_total {
              match
                OrderKey::space_evenly_bounded(None, None, total_w, min_step=1) {
                Some(keys) => {
                  l_lo = 0
                  r_hi = r_total
                  chosen_keys = keys
                  break
                }
                None =>
                  abort(
                    "leaf OrderKey space exhausted at MAX_KEY_DIGITS=\{MAX_KEY_DIGITS}",
                  )
              }
            }
            radius = if radius > max_span { max_span + 1 } else { radius * 2 }
          }
        }
      }
      let l_rekey_len = l_total - l_lo
      let l_keys : Array[OrderKey] = Array(capacity=l_rekey_len)
      for i in 0..<l_rekey_len {
        l_keys.push(chosen_keys[i])
      }
      let mid_keys : Array[OrderKey] = Array(capacity=m_leaves)
      for i in 0..<m_leaves {
        mid_keys.push(chosen_keys[l_rekey_len + i])
      }
      let r_keys : Array[OrderKey] = Array(capacity=r_hi)
      for i in 0..<r_hi {
        r_keys.push(chosen_keys[l_rekey_len + m_leaves + i])
      }
      let mut cur_l2k = l2k
      let new_left = match left {
        None => None
        Some(l) =>
          if l_rekey_len > 0 {
            let (nl, nl2k) = rekey_range_node(
              l, 0, l_lo, l_total, l_keys, cur_l2k,
            )
            cur_l2k = nl2k
            Some(nl)
          } else {
            Some(l)
          }
      }
      let (new_mid, nl2k_mid) = rekey_range_node(
        mid, 0, 0, m_leaves, mid_keys, cur_l2k,
      )
      cur_l2k = nl2k_mid
      let new_right = match right {
        None => None
        Some(r) =>
          if r_hi > 0 {
            let (nr, nl2k) = rekey_range_node(r, 0, 0, r_hi, r_keys, cur_l2k)
            cur_l2k = nl2k
            Some(nr)
          } else {
            Some(r)
          }
      }
      (new_left, new_mid, new_right, cur_l2k)
    }
  }
}

///|
/// Move the contiguous slice `[start_rank, start_rank + count)` to `dest_rank`
/// in **post-removal coordinates** (`0 <= dest_rank <= self.length() - count`).
///
/// Equivalent to removing `[start_rank, start_rank + count)` and inserting that
/// slice at `dest_rank`. Preserves every moved entry's exact `NodeId` and
/// `NodeRev` and leaves interior moved leaves untouched in `node_to_leaf`.
pub fn[T] PersistentSeq::move_range(
  self : PersistentSeq[T],
  start_rank : Int32,
  count : Int32,
  dest_rank : Int32,
) -> PersistentSeq[T] raise @base.CoreError {
  let len = self.length()
  if count < 0 || start_rank < 0 || start_rank > len || count > len - start_rank {
    raise @base.OutOfBounds(index=start_rank, len~)
  }
  let post_len = len - count
  if dest_rank < 0 || dest_rank > post_len {
    raise @base.OutOfBounds(index=dest_rank, len=post_len + 1)
  }
  if count == 0 || dest_rank == start_rank {
    return self
  }
  let (left, rest, n2l1, l2k1, lid1) = split_tree(
    self.root,
    start_rank,
    self.node_to_leaf,
    self.leaf_to_key,
    self.next_leaf_id,
  )
  let (mid_opt, right, n2l2, l2k2, lid2) = split_tree(
    rest, count, n2l1, l2k1, lid1,
  )
  let mid = mid_opt.unwrap()
  let (base, n2l3, l2k3) = join_trees(left, right, n2l2, l2k2)
  let (d_left, d_right, n2l4, l2k4, lid3) = split_tree(
    base, dest_rank, n2l3, l2k3, lid2,
  )
  let (rl, rmid, rr, l2k5) = rekey_mid_between(d_left, mid, d_right, l2k4)
  let (lm, n2l5, l2k6) = join_trees(rl, Some(rmid), n2l4, l2k5)
  let (final_root, n2l6, l2k7) = join_trees(lm, rr, n2l5, l2k6)
  {
    root: final_root,
    node_to_leaf: n2l6,
    leaf_to_key: l2k7,
    next_leaf_id: lid3,
  }
}
