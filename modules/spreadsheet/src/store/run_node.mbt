///|
/// Persistent 32-ary B-tree node storage backing `AxisTree`.

///|
priv struct AxisRun {
  key : OrderKey
  start_id : Int32
  len : Int32
}

///|
priv enum RunNode {
  Leaf(
    runs~ : ReadOnlyArray[AxisRun],
    total_len~ : Int32,
    run_count~ : Int32,
    max_key~ : OrderKey,
  )
  Internal(
    children~ : ReadOnlyArray[RunNode],
    total_len~ : Int32,
    run_count~ : Int32,
    max_key~ : OrderKey,
    height~ : Int32,
  )
}

///|
fn run_node_total(node : RunNode) -> Int32 {
  match node {
    Leaf(total_len~, ..) => total_len
    Internal(total_len~, ..) => total_len
  }
}

///|
fn run_node_count(node : RunNode) -> Int32 {
  match node {
    Leaf(run_count~, ..) => run_count
    Internal(run_count~, ..) => run_count
  }
}

///|
fn run_node_max_key(node : RunNode) -> OrderKey {
  match node {
    Leaf(max_key~, ..) => max_key
    Internal(max_key~, ..) => max_key
  }
}

///|
fn run_node_height(node : RunNode) -> Int32 {
  match node {
    Leaf(..) => 1
    Internal(height~, ..) => height
  }
}

///|
fn run_node_len(node : RunNode) -> Int32 {
  match node {
    Leaf(runs~, ..) => runs.length()
    Internal(children~, ..) => children.length()
  }
}

///|
fn make_run_leaf(runs : ReadOnlyArray[AxisRun]) -> RunNode {
  let mut tot = 0
  for r in runs {
    tot += r.len
  }
  RunNode::Leaf(
    runs~,
    total_len=tot,
    run_count=runs.length(),
    max_key=runs[runs.length() - 1].key,
  )
}

///|
fn make_run_internal(children : ReadOnlyArray[RunNode]) -> RunNode {
  let mut tot = 0
  let mut cnt = 0
  let mut h = 0
  for c in children {
    tot += run_node_total(c)
    cnt += run_node_count(c)
    let ch = run_node_height(c)
    if ch > h {
      h = ch
    }
  }
  RunNode::Internal(
    children~,
    total_len=tot,
    run_count=cnt,
    max_key=run_node_max_key(children[children.length() - 1]),
    height=h + 1,
  )
}

///|
fn split_run_entries(arr : Array[AxisRun]) -> (RunNode, RunNode) {
  let mid = arr.length() / 2
  let left : Array[AxisRun] = Array(capacity=mid)
  let right : Array[AxisRun] = Array(capacity=arr.length() - mid)
  for i in 0..<mid {
    left.push(arr[i])
  }
  for i in mid..<arr.length() {
    right.push(arr[i])
  }
  (
    make_run_leaf(ReadOnlyArray::from_array(left)),
    make_run_leaf(ReadOnlyArray::from_array(right)),
  )
}

///|
fn split_run_children(arr : Array[RunNode]) -> (RunNode, RunNode) {
  let mid = arr.length() / 2
  let left : Array[RunNode] = Array(capacity=mid)
  let right : Array[RunNode] = Array(capacity=arr.length() - mid)
  for i in 0..<mid {
    left.push(arr[i])
  }
  for i in mid..<arr.length() {
    right.push(arr[i])
  }
  (
    make_run_internal(ReadOnlyArray::from_array(left)),
    make_run_internal(ReadOnlyArray::from_array(right)),
  )
}

///|
fn run_node_at_logical(
  node : RunNode,
  idx_0based : Int32,
) -> (Int32, Int32, AxisRun)? {
  let mut cur = node
  let mut rem = idx_0based
  let mut run_rank = 0
  while true {
    match cur {
      Leaf(runs~, ..) =>
        for i in 0..<runs.length() {
          let r = runs[i]
          if rem < r.len {
            return Some((run_rank + i, rem, r))
          }
          rem -= r.len
        }
      Internal(children~, ..) => {
        let mut found = false
        for c in children {
          let ct = run_node_total(c)
          if rem < ct {
            cur = c
            found = true
            break
          }
          rem -= ct
          run_rank += run_node_count(c)
        }
        if !found {
          return None
        }
      }
    }
  }
  None
}

///|
fn run_node_at_rank(node : RunNode, rank : Int32) -> (Int32, AxisRun)? {
  let mut cur = node
  let mut rem = rank
  let mut log_prefix = 0
  while true {
    match cur {
      Leaf(runs~, ..) => {
        if rem < 0 || rem >= runs.length() {
          return None
        }
        for i in 0..<rem {
          log_prefix += runs[i].len
        }
        return Some((log_prefix + 1, runs[rem]))
      }
      Internal(children~, ..) => {
        let mut found = false
        for c in children {
          let cc = run_node_count(c)
          if rem < cc {
            cur = c
            found = true
            break
          }
          rem -= cc
          log_prefix += run_node_total(c)
        }
        if !found {
          return None
        }
      }
    }
  }
  None
}

///|
fn run_node_prefix_before_key(node : RunNode, key : OrderKey) -> Int32? {
  let mut cur = node
  let mut prefix = 0
  while true {
    match cur {
      Leaf(runs~, ..) => {
        let mut lo = 0
        let mut hi = runs.length()
        while lo < hi {
          let mid = lo + (hi - lo) / 2
          if runs[mid].key.compare(key) < 0 {
            lo = mid + 1
          } else {
            hi = mid
          }
        }
        if lo >= runs.length() || runs[lo].key.compare(key) != 0 {
          return None
        }
        for i in 0..<lo {
          prefix += runs[i].len
        }
        return Some(prefix)
      }
      Internal(children~, ..) => {
        let mut lo = 0
        let mut hi = children.length()
        while lo < hi {
          let mid = lo + (hi - lo) / 2
          if run_node_max_key(children[mid]).compare(key) < 0 {
            lo = mid + 1
          } else {
            hi = mid
          }
        }
        if lo >= children.length() {
          return None
        }
        for i in 0..<lo {
          prefix += run_node_total(children[i])
        }
        cur = children[lo]
      }
    }
  }
  None
}

///|
fn run_node_each_in_range(
  node : RunNode,
  node_log_start : Int32,
  range_start : Int32,
  range_end : Int32,
  f : (Int32, Int32, Int32) -> Unit,
) -> Unit {
  let node_log_end = node_log_start + run_node_total(node) - 1
  if node_log_end < range_start || node_log_start > range_end {
    return
  }
  match node {
    Leaf(runs~, ..) => {
      let mut pos = node_log_start
      for r in runs {
        let r_end = pos + r.len - 1
        if r_end >= range_start {
          if pos > range_end {
            return
          }
          let lo = pos.max(range_start)
          let hi = r_end.min(range_end)
          let off = lo - pos
          f(lo, r.start_id + off, hi - lo + 1)
        }
        pos = r_end + 1
      }
    }
    Internal(children~, ..) => {
      let mut pos = node_log_start
      for c in children {
        let c_len = run_node_total(c)
        let c_end = pos + c_len - 1
        if c_end >= range_start {
          if pos > range_end {
            return
          }
          run_node_each_in_range(c, pos, range_start, range_end, f)
        }
        pos = c_end + 1
      }
    }
  }
}

///|
fn run_node_max_key_digits(node : RunNode) -> Int32 {
  match node {
    Leaf(runs~, ..) => {
      let mut m = 0
      for r in runs {
        let dl = r.key.digit_len()
        if dl > m {
          m = dl
        }
      }
      m
    }
    Internal(children~, ..) => {
      let mut m = 0
      for c in children {
        let cm = run_node_max_key_digits(c)
        if cm > m {
          m = cm
        }
      }
      m
    }
  }
}

///|
priv enum RunInsertRes {
  Single(RunNode)
  Split(RunNode, RunNode)
}

///|
fn run_insert_at_rank(
  node : RunNode,
  rank : Int32,
  run : AxisRun,
  max_fanout : Int32,
  touched : Array[Int32],
  allocated : Array[Int32],
) -> RunInsertRes {
  touched[0] = touched[0] + 1
  match node {
    Leaf(runs~, ..) => {
      let next : Array[AxisRun] = Array(capacity=runs.length() + 1)
      for i in 0..<rank {
        next.push(runs[i])
      }
      next.push(run)
      for i in rank..<runs.length() {
        next.push(runs[i])
      }
      if next.length() <= max_fanout {
        allocated[0] = allocated[0] + 1
        RunInsertRes::Single(make_run_leaf(ReadOnlyArray::from_array(next)))
      } else {
        allocated[0] = allocated[0] + 2
        let (l, r) = split_run_entries(next)
        RunInsertRes::Split(l, r)
      }
    }
    Internal(children~, ..) => {
      let mut rem = rank
      let mut idx = children.length() - 1
      for i in 0..<children.length() {
        let cc = run_node_count(children[i])
        if rem < cc || (i == children.length() - 1 && rem <= cc) {
          idx = i
          break
        }
        rem -= cc
      }
      let res = run_insert_at_rank(
        children[idx],
        rem,
        run,
        max_fanout,
        touched,
        allocated,
      )
      match res {
        Single(new_child) => {
          let next : Array[RunNode] = Array(capacity=children.length())
          for i in 0..<children.length() {
            next.push(if i == idx { new_child } else { children[i] })
          }
          allocated[0] = allocated[0] + 1
          RunInsertRes::Single(
            make_run_internal(ReadOnlyArray::from_array(next)),
          )
        }
        Split(lc, rc) => {
          let next : Array[RunNode] = Array(capacity=children.length() + 1)
          for i in 0..<idx {
            next.push(children[i])
          }
          next.push(lc)
          next.push(rc)
          for i in (idx + 1)..<children.length() {
            next.push(children[i])
          }
          if next.length() <= max_fanout {
            allocated[0] = allocated[0] + 1
            RunInsertRes::Single(
              make_run_internal(ReadOnlyArray::from_array(next)),
            )
          } else {
            allocated[0] = allocated[0] + 2
            let (l, r) = split_run_children(next)
            RunInsertRes::Split(l, r)
          }
        }
      }
    }
  }
}

///|
fn run_replace_at_rank(
  node : RunNode,
  rank : Int32,
  replacement : AxisRun,
  touched : Array[Int32],
  allocated : Array[Int32],
) -> RunNode {
  touched[0] = touched[0] + 1
  allocated[0] = allocated[0] + 1
  match node {
    Leaf(runs~, ..) => {
      let next : Array[AxisRun] = Array(capacity=runs.length())
      for i in 0..<runs.length() {
        next.push(if i == rank { replacement } else { runs[i] })
      }
      make_run_leaf(ReadOnlyArray::from_array(next))
    }
    Internal(children~, ..) => {
      let mut rem = rank
      let mut idx = children.length() - 1
      for i in 0..<children.length() {
        let cc = run_node_count(children[i])
        if rem < cc {
          idx = i
          break
        }
        rem -= cc
      }
      let next : Array[RunNode] = Array(capacity=children.length())
      for i in 0..<children.length() {
        next.push(
          if i == idx {
            run_replace_at_rank(
              children[i],
              rem,
              replacement,
              touched,
              allocated,
            )
          } else {
            children[i]
          },
        )
      }
      make_run_internal(ReadOnlyArray::from_array(next))
    }
  }
}

///|
fn run_merge_nodes(left : RunNode, right : RunNode) -> RunNode {
  match (left, right) {
    (Leaf(runs=lr, ..), Leaf(runs=rr, ..)) => {
      let out : Array[AxisRun] = Array(capacity=lr.length() + rr.length())
      for r in lr {
        out.push(r)
      }
      for r in rr {
        out.push(r)
      }
      make_run_leaf(ReadOnlyArray::from_array(out))
    }
    (Internal(children=lc, ..), Internal(children=rc, ..)) => {
      let out : Array[RunNode] = Array(capacity=lc.length() + rc.length())
      for c in lc {
        out.push(c)
      }
      for c in rc {
        out.push(c)
      }
      make_run_internal(ReadOnlyArray::from_array(out))
    }
    _ => left
  }
}

///|
fn run_rebalance_children(
  children : Array[RunNode],
  idx : Int32,
  min_fanout : Int32,
  max_fanout : Int32,
  allocated : Array[Int32],
) -> Array[RunNode] {
  if run_node_len(children[idx]) >= min_fanout || children.length() == 1 {
    return children
  }
  let left_idx = if idx > 0 { idx - 1 } else { 0 }
  let merged = run_merge_nodes(children[left_idx], children[left_idx + 1])
  let out : Array[RunNode] = Array(capacity=children.length())
  for i in 0..<left_idx {
    out.push(children[i])
  }
  if run_node_len(merged) <= max_fanout {
    allocated[0] = allocated[0] + 1
    out.push(merged)
  } else {
    allocated[0] = allocated[0] + 2
    let (l, r) = match merged {
      Leaf(runs~, ..) => split_run_entries(roa_to_array(runs))
      Internal(children=mc, ..) => split_run_children(roa_to_array(mc))
    }
    out.push(l)
    out.push(r)
  }
  for i in (left_idx + 2)..<children.length() {
    out.push(children[i])
  }
  out
}

///|
fn run_remove_at_rank(
  node : RunNode,
  rank : Int32,
  min_fanout : Int32,
  max_fanout : Int32,
  touched : Array[Int32],
  allocated : Array[Int32],
) -> (RunNode?, AxisRun?) {
  touched[0] = touched[0] + 1
  match node {
    Leaf(runs~, ..) => {
      if rank < 0 || rank >= runs.length() {
        return (Some(node), None)
      }
      let removed = runs[rank]
      allocated[0] = allocated[0] + 1
      if runs.length() == 1 {
        return (None, Some(removed))
      }
      let next : Array[AxisRun] = Array(capacity=runs.length() - 1)
      for i in 0..<runs.length() {
        if i != rank {
          next.push(runs[i])
        }
      }
      (Some(make_run_leaf(ReadOnlyArray::from_array(next))), Some(removed))
    }
    Internal(children~, ..) => {
      let mut rem = rank
      let mut idx = -1
      for i in 0..<children.length() {
        let cc = run_node_count(children[i])
        if rem < cc {
          idx = i
          break
        }
        rem -= cc
      }
      if idx < 0 {
        return (Some(node), None)
      }
      let (child_opt, removed_opt) = run_remove_at_rank(
        children[idx],
        rem,
        min_fanout,
        max_fanout,
        touched,
        allocated,
      )
      if removed_opt is None {
        return (Some(node), None)
      }
      let next : Array[RunNode] = Array(capacity=children.length())
      match child_opt {
        None => {
          for i in 0..<children.length() {
            if i != idx {
              next.push(children[i])
            }
          }
          if next.is_empty() {
            return (None, removed_opt)
          }
          allocated[0] = allocated[0] + 1
          if next.length() == 1 {
            return (Some(next[0]), removed_opt)
          }
          (
            Some(make_run_internal(ReadOnlyArray::from_array(next))),
            removed_opt,
          )
        }
        Some(updated) => {
          for i in 0..<children.length() {
            next.push(if i == idx { updated } else { children[i] })
          }
          let rebalanced = run_rebalance_children(
            next, idx, min_fanout, max_fanout, allocated,
          )
          allocated[0] = allocated[0] + 1
          if rebalanced.length() == 1 {
            (Some(rebalanced[0]), removed_opt)
          } else {
            (
              Some(make_run_internal(ReadOnlyArray::from_array(rebalanced))),
              removed_opt,
            )
          }
        }
      }
    }
  }
}

///|
