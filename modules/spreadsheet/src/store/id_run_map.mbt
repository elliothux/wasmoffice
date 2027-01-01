///|
/// Persistent B-tree mapping disjoint live `start_id` runs to `(len, OrderKey)`.

///|
priv struct IdRunEntry {
  start_id : Int32
  len : Int32
  key : OrderKey
}

///|
priv enum IdRunNode {
  Leaf(entries~ : ReadOnlyArray[IdRunEntry])
  Internal(
    children~ : ReadOnlyArray[IdRunNode],
    min_start_id~ : Int32,
    max_start_id~ : Int32,
    height~ : Int32,
  )
}

///|
fn id_node_min_start(node : IdRunNode) -> Int32 {
  match node {
    Leaf(entries~) => entries[0].start_id
    Internal(min_start_id~, ..) => min_start_id
  }
}

///|
fn id_node_max_start(node : IdRunNode) -> Int32 {
  match node {
    Leaf(entries~) => entries[entries.length() - 1].start_id
    Internal(max_start_id~, ..) => max_start_id
  }
}

///|
fn id_node_height(node : IdRunNode) -> Int32 {
  match node {
    Leaf(..) => 1
    Internal(height~, ..) => height
  }
}

///|
fn id_node_len(node : IdRunNode) -> Int32 {
  match node {
    Leaf(entries~) => entries.length()
    Internal(children~, ..) => children.length()
  }
}

///|
fn make_id_internal(children : ReadOnlyArray[IdRunNode]) -> IdRunNode {
  let first = children[0]
  let last = children[children.length() - 1]
  IdRunNode::Internal(
    children~,
    min_start_id=id_node_min_start(first),
    max_start_id=id_node_max_start(last),
    height=id_node_height(last) + 1,
  )
}

///|
fn split_id_entries(arr : Array[IdRunEntry]) -> (IdRunNode, IdRunNode) {
  let mid = arr.length() / 2
  let left : Array[IdRunEntry] = Array(capacity=mid)
  let right : Array[IdRunEntry] = Array(capacity=arr.length() - mid)
  for i in 0..<mid {
    left.push(arr[i])
  }
  for i in mid..<arr.length() {
    right.push(arr[i])
  }
  (
    IdRunNode::Leaf(entries=ReadOnlyArray::from_array(left)),
    IdRunNode::Leaf(entries=ReadOnlyArray::from_array(right)),
  )
}

///|
fn split_id_children(arr : Array[IdRunNode]) -> (IdRunNode, IdRunNode) {
  let mid = arr.length() / 2
  let left : Array[IdRunNode] = Array(capacity=mid)
  let right : Array[IdRunNode] = Array(capacity=arr.length() - mid)
  for i in 0..<mid {
    left.push(arr[i])
  }
  for i in mid..<arr.length() {
    right.push(arr[i])
  }
  (
    make_id_internal(ReadOnlyArray::from_array(left)),
    make_id_internal(ReadOnlyArray::from_array(right)),
  )
}

///|
fn id_find_entry(
  entries : ReadOnlyArray[IdRunEntry],
  axis_id : Int32,
) -> IdRunEntry? {
  let mut lo = 0
  let mut hi = entries.length()
  while lo < hi {
    let mid = lo + (hi - lo) / 2
    if entries[mid].start_id <= axis_id {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  if lo == 0 {
    return None
  }
  let e = entries[lo - 1]
  if axis_id < e.start_id + e.len {
    Some(e)
  } else {
    None
  }
}

///|
fn id_node_find(node : IdRunNode, axis_id : Int32) -> IdRunEntry? {
  let mut cur = node
  while true {
    match cur {
      Leaf(entries~) => return id_find_entry(entries, axis_id)
      Internal(children~, ..) => {
        // Find the last child whose min_start_id <= axis_id, because a run
        // starting inside child k can cover IDs strictly less than child k+1's min_start_id.
        let mut lo = 0
        let mut hi = children.length()
        while lo < hi {
          let mid = lo + (hi - lo) / 2
          if id_node_min_start(children[mid]) <= axis_id {
            lo = mid + 1
          } else {
            hi = mid
          }
        }
        if lo == 0 {
          return None
        }
        cur = children[lo - 1]
      }
    }
  }
  None
}

///|
priv enum IdInsertRes {
  Single(IdRunNode)
  Split(IdRunNode, IdRunNode)
}

///|
fn id_insert_rec(
  node : IdRunNode,
  entry : IdRunEntry,
  max_fanout : Int32,
  touched : Array[Int32],
  allocated : Array[Int32],
) -> IdInsertRes {
  touched[0] = touched[0] + 1
  match node {
    Leaf(entries~) => {
      let mut lo = 0
      let mut hi = entries.length()
      while lo < hi {
        let mid = lo + (hi - lo) / 2
        if entries[mid].start_id < entry.start_id {
          lo = mid + 1
        } else {
          hi = mid
        }
      }
      let next : Array[IdRunEntry] = Array(capacity=entries.length() + 1)
      if lo < entries.length() && entries[lo].start_id == entry.start_id {
        for i in 0..<entries.length() {
          next.push(if i == lo { entry } else { entries[i] })
        }
        allocated[0] = allocated[0] + 1
        return IdInsertRes::Single(
          IdRunNode::Leaf(entries=ReadOnlyArray::from_array(next)),
        )
      }
      for i in 0..<lo {
        next.push(entries[i])
      }
      next.push(entry)
      for i in lo..<entries.length() {
        next.push(entries[i])
      }
      if next.length() <= max_fanout {
        allocated[0] = allocated[0] + 1
        IdInsertRes::Single(
          IdRunNode::Leaf(entries=ReadOnlyArray::from_array(next)),
        )
      } else {
        allocated[0] = allocated[0] + 2
        let (l, r) = split_id_entries(next)
        IdInsertRes::Split(l, r)
      }
    }
    Internal(children~, ..) => {
      let mut lo = 0
      let mut hi = children.length()
      while lo < hi {
        let mid = lo + (hi - lo) / 2
        if id_node_max_start(children[mid]) < entry.start_id {
          lo = mid + 1
        } else {
          hi = mid
        }
      }
      let idx = if lo < children.length() { lo } else { children.length() - 1 }
      let res = id_insert_rec(
        children[idx],
        entry,
        max_fanout,
        touched,
        allocated,
      )
      match res {
        Single(new_child) => {
          let next : Array[IdRunNode] = Array(capacity=children.length())
          for i in 0..<children.length() {
            next.push(if i == idx { new_child } else { children[i] })
          }
          allocated[0] = allocated[0] + 1
          IdInsertRes::Single(make_id_internal(ReadOnlyArray::from_array(next)))
        }
        Split(lc, rc) => {
          let next : Array[IdRunNode] = Array(capacity=children.length() + 1)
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
            IdInsertRes::Single(
              make_id_internal(ReadOnlyArray::from_array(next)),
            )
          } else {
            allocated[0] = allocated[0] + 2
            let (l, r) = split_id_children(next)
            IdInsertRes::Split(l, r)
          }
        }
      }
    }
  }
}

///|
fn id_merge_nodes(left : IdRunNode, right : IdRunNode) -> IdRunNode {
  match (left, right) {
    (Leaf(entries=le), Leaf(entries=re)) => {
      let out : Array[IdRunEntry] = Array(capacity=le.length() + re.length())
      for e in le {
        out.push(e)
      }
      for e in re {
        out.push(e)
      }
      IdRunNode::Leaf(entries=ReadOnlyArray::from_array(out))
    }
    (Internal(children=lc, ..), Internal(children=rc, ..)) => {
      let out : Array[IdRunNode] = Array(capacity=lc.length() + rc.length())
      for c in lc {
        out.push(c)
      }
      for c in rc {
        out.push(c)
      }
      make_id_internal(ReadOnlyArray::from_array(out))
    }
    _ => left
  }
}

///|
fn id_rebalance_children(
  children : Array[IdRunNode],
  idx : Int32,
  min_fanout : Int32,
  max_fanout : Int32,
  allocated : Array[Int32],
) -> Array[IdRunNode] {
  if id_node_len(children[idx]) >= min_fanout || children.length() == 1 {
    return children
  }
  if idx > 0 {
    let merged = id_merge_nodes(children[idx - 1], children[idx])
    let out : Array[IdRunNode] = Array(capacity=children.length())
    for i in 0..<(idx - 1) {
      out.push(children[i])
    }
    if id_node_len(merged) <= max_fanout {
      allocated[0] = allocated[0] + 1
      out.push(merged)
    } else {
      allocated[0] = allocated[0] + 2
      let (l, r) = match merged {
        Leaf(entries~) => split_id_entries(roa_to_array(entries))
        Internal(children=mc, ..) => split_id_children(roa_to_array(mc))
      }
      out.push(l)
      out.push(r)
    }
    for i in (idx + 1)..<children.length() {
      out.push(children[i])
    }
    out
  } else {
    let merged = id_merge_nodes(children[0], children[1])
    let out : Array[IdRunNode] = Array(capacity=children.length())
    if id_node_len(merged) <= max_fanout {
      allocated[0] = allocated[0] + 1
      out.push(merged)
    } else {
      allocated[0] = allocated[0] + 2
      let (l, r) = match merged {
        Leaf(entries~) => split_id_entries(roa_to_array(entries))
        Internal(children=mc, ..) => split_id_children(roa_to_array(mc))
      }
      out.push(l)
      out.push(r)
    }
    for i in 2..<children.length() {
      out.push(children[i])
    }
    out
  }
}

///|
fn id_remove_rec(
  node : IdRunNode,
  start_id : Int32,
  min_fanout : Int32,
  max_fanout : Int32,
  touched : Array[Int32],
  allocated : Array[Int32],
) -> (IdRunNode?, Bool) {
  touched[0] = touched[0] + 1
  match node {
    Leaf(entries~) => {
      let mut lo = 0
      let mut hi = entries.length()
      while lo < hi {
        let mid = lo + (hi - lo) / 2
        if entries[mid].start_id < start_id {
          lo = mid + 1
        } else {
          hi = mid
        }
      }
      if lo >= entries.length() || entries[lo].start_id != start_id {
        return (Some(node), false)
      }
      allocated[0] = allocated[0] + 1
      if entries.length() == 1 {
        return (None, true)
      }
      let next : Array[IdRunEntry] = Array(capacity=entries.length() - 1)
      for i in 0..<entries.length() {
        if i != lo {
          next.push(entries[i])
        }
      }
      (Some(IdRunNode::Leaf(entries=ReadOnlyArray::from_array(next))), true)
    }
    Internal(children~, ..) => {
      let mut lo = 0
      let mut hi = children.length()
      while lo < hi {
        let mid = lo + (hi - lo) / 2
        if id_node_max_start(children[mid]) < start_id {
          lo = mid + 1
        } else {
          hi = mid
        }
      }
      if lo >= children.length() {
        return (Some(node), false)
      }
      let (child_opt, removed) = id_remove_rec(
        children[lo],
        start_id,
        min_fanout,
        max_fanout,
        touched,
        allocated,
      )
      if !removed {
        return (Some(node), false)
      }
      let next : Array[IdRunNode] = Array(capacity=children.length())
      match child_opt {
        None => {
          for i in 0..<children.length() {
            if i != lo {
              next.push(children[i])
            }
          }
          if next.is_empty() {
            return (None, true)
          }
          allocated[0] = allocated[0] + 1
          if next.length() == 1 {
            return (Some(next[0]), true)
          }
          return (Some(make_id_internal(ReadOnlyArray::from_array(next))), true)
        }
        Some(updated) => {
          for i in 0..<children.length() {
            next.push(if i == lo { updated } else { children[i] })
          }
          let rebalanced = id_rebalance_children(
            next, lo, min_fanout, max_fanout, allocated,
          )
          allocated[0] = allocated[0] + 1
          if rebalanced.length() == 1 {
            (Some(rebalanced[0]), true)
          } else {
            (
              Some(make_id_internal(ReadOnlyArray::from_array(rebalanced))),
              true,
            )
          }
        }
      }
    }
  }
}

///|
priv struct IdRunMap {
  root : IdRunNode?
}

///|
fn IdRunMap::empty() -> IdRunMap {
  IdRunMap::{ root: None, }
}

///|
fn IdRunMap::find(self : IdRunMap, axis_id : Int32) -> IdRunEntry? {
  match self.root {
    None => None
    Some(r) => id_node_find(r, axis_id)
  }
}

///|
fn IdRunMap::upsert(
  self : IdRunMap,
  entry : IdRunEntry,
  max_fanout : Int32,
  touched : Array[Int32],
  allocated : Array[Int32],
) -> IdRunMap {
  match self.root {
    None => {
      touched[0] = touched[0] + 1
      allocated[0] = allocated[0] + 1
      IdRunMap::{
        root: Some(IdRunNode::Leaf(entries=ReadOnlyArray::from_array([entry]))),
      }
    }
    Some(r) =>
      match id_insert_rec(r, entry, max_fanout, touched, allocated) {
        Single(nr) => IdRunMap::{ root: Some(nr), }
        Split(l, rr) => {
          allocated[0] = allocated[0] + 1
          IdRunMap::{
            root: Some(make_id_internal(ReadOnlyArray::from_array([l, rr]))),
          }
        }
      }
  }
}

///|
fn IdRunMap::remove(
  self : IdRunMap,
  start_id : Int32,
  max_fanout : Int32,
  touched : Array[Int32],
  allocated : Array[Int32],
) -> IdRunMap {
  let min_fanout = (max_fanout / 2).max(2)
  match self.root {
    None => self
    Some(r) => {
      let (nr_opt, _) = id_remove_rec(
        r, start_id, min_fanout, max_fanout, touched, allocated,
      )
      match nr_opt {
        Some(Internal(children~, ..)) if children.length() == 1 =>
          IdRunMap::{ root: Some(children[0]), }
        other => IdRunMap::{ root: other, }
      }
    }
  }
}
