///|
/// Reference linear segment-list replay and P46 causal ordering for P48 XLSX axes.

///|
/// Reference linear segment-list replay implementation for P48.1 step-by-step parity.
pub struct RefAxisReplay {
  segments : Array[AxisSegment]
}

///|
pub fn RefAxisReplay::new(
  seed : String,
  initial_count : Int32,
) -> RefAxisReplay {
  let segments : Array[AxisSegment] = []
  if initial_count > 0 {
    segments.push({
      id_start: Seed(seed~, index=0),
      length: initial_count,
      hidden: false,
    })
  }
  { segments, }
}

///|
fn RefAxisReplay::find_raw_pos(self : RefAxisReplay, id : AxisId) -> Int32? {
  let mut raw = 0
  let target_origin = id.origin_key()
  let target_idx = id.offset_index()
  for seg in self.segments {
    if seg.id_start.origin_key() == target_origin {
      let s0 = seg.id_start.offset_index()
      if target_idx >= s0 && target_idx < s0 + seg.length {
        return Some(raw + (target_idx - s0))
      }
    }
    raw = raw + seg.length
  }
  None
}

///|
fn RefAxisReplay::total_len(self : RefAxisReplay) -> Int32 {
  let mut total = 0
  for seg in self.segments {
    total = total + seg.length
  }
  total
}

///|
fn RefAxisReplay::coalesce(self : RefAxisReplay) -> Unit {
  if self.segments.length() <= 1 {
    return
  }
  let merged : Array[AxisSegment] = [self.segments[0]]
  for i in 1..<self.segments.length() {
    let prev = merged[merged.length() - 1]
    let curr = self.segments[i]
    if prev.can_merge_with(curr) {
      merged[merged.length() - 1] = {
        ..prev,
        length: prev.length + curr.length,
      }
    } else {
      merged.push(curr)
    }
  }
  self.segments.clear()
  for s in merged {
    self.segments.push(s)
  }
}

///|
pub fn RefAxisReplay::apply_insert(
  self : RefAxisReplay,
  op : InsertRunOp,
) -> Unit {
  if op.count <= 0 {
    return
  }
  let raw_pos = match op.right {
    Some(r) =>
      match self.find_raw_pos(r) {
        Some(p) => p
        None =>
          match op.left {
            Some(l) =>
              match self.find_raw_pos(l) {
                Some(p) => p + 1
                None => self.total_len()
              }
            None => self.total_len()
          }
      }
    None => self.total_len()
  }
  let new_seg : AxisSegment = {
    id_start: Insert(op_id=op.id.key(), offset=0),
    length: op.count,
    hidden: false,
  }
  let out : Array[AxisSegment] = []
  let mut cur = 0
  let mut inserted = false
  for seg in self.segments {
    let seg_end = cur + seg.length
    if !inserted && raw_pos <= cur {
      out.push(new_seg)
      out.push(seg)
      inserted = true
    } else if !inserted && raw_pos < seg_end {
      let split_off = raw_pos - cur
      out.push({
        id_start: seg.id_start,
        length: split_off,
        hidden: seg.hidden,
      })
      out.push(new_seg)
      out.push({
        id_start: seg.id_at(split_off),
        length: seg.length - split_off,
        hidden: seg.hidden,
      })
      inserted = true
    } else {
      out.push(seg)
    }
    cur = seg_end
  }
  if !inserted {
    out.push(new_seg)
  }
  self.segments.clear()
  for s in out {
    self.segments.push(s)
  }
  self.coalesce()
}

///|
pub fn RefAxisReplay::set_id_hidden(
  self : RefAxisReplay,
  id : AxisId,
  hidden : Bool,
) -> Unit {
  let target_origin = id.origin_key()
  let target_idx = id.offset_index()
  let out : Array[AxisSegment] = []
  for seg in self.segments {
    if seg.id_start.origin_key() == target_origin {
      let s0 = seg.id_start.offset_index()
      let s1 = s0 + seg.length
      if target_idx >= s0 && target_idx < s1 {
        let before = target_idx - s0
        let after = s1 - target_idx - 1
        if before > 0 {
          out.push({
            id_start: seg.id_start,
            length: before,
            hidden: seg.hidden,
          })
        }
        out.push({ id_start: id, length: 1, hidden, })
        if after > 0 {
          out.push({
            id_start: seg.id_at(before + 1),
            length: after,
            hidden: seg.hidden,
          })
        }
        continue
      }
    }
    out.push(seg)
  }
  self.segments.clear()
  for s in out {
    self.segments.push(s)
  }
  self.coalesce()
}

///|
/// Computes deterministic P46 causal topological order over `AxisOp`s:
/// predecessors first, breaking ties by `(lamport, replica_id_utf8, counter, step)`.
pub fn compute_axis_causal_order(ops : Array[AxisOp]) -> Array[AxisOp] {
  let by_key : Map[String, AxisOp] = Map([])
  for op in ops {
    by_key[op.op_id().key()] = op
  }
  let indegree : Map[String, Int32] = Map([])
  let children : Map[String, Array[String]] = Map([])
  for key, op in by_key {
    let mut deg = 0
    for pred in op.preds() {
      let pk = pred.key()
      if by_key.contains(pk) {
        deg = deg + 1
        match children.get(pk) {
          Some(list) => list.push(key)
          None => children[pk] = [key]
        }
      }
    }
    indegree[key] = deg
  }
  let ready : Array[String] = []
  for key, deg in indegree {
    if deg == 0 {
      ready.push(key)
    }
  }
  let ordered : Array[AxisOp] = []
  while !ready.is_empty() {
    let mut best_idx = 0
    for i in 1..<ready.length() {
      let a = by_key.get(ready[i]).unwrap()
      let b = by_key.get(ready[best_idx]).unwrap()
      if @crdt.compare_causal_key(
          a.lamport(),
          a.op_id(),
          b.lamport(),
          b.op_id(),
        ) <
        0 {
        best_idx = i
      }
    }
    let chosen_key = ready.remove(best_idx)
    ordered.push(by_key.get(chosen_key).unwrap())
    match children.get(chosen_key) {
      Some(kids) =>
        for kid in kids {
          let next_deg = indegree.get(kid).unwrap() - 1
          indegree[kid] = next_deg
          if next_deg == 0 {
            ready.push(kid)
          }
        }
      None => ()
    }
  }
  ordered
}

///|
/// Replays an ordered op list from scratch using the reference linear implementation.
pub fn replay_axis_reference(
  seed : String,
  initial_count : Int32,
  ops : Array[AxisOp],
  tombstones : Map[String, Array[String]],
) -> RefAxisReplay {
  let ordered = compute_axis_causal_order(ops)
  let ref_axis = RefAxisReplay::new(seed, initial_count)
  for op in ordered {
    match op {
      Insert(ins) => ref_axis.apply_insert(ins)
      Delete(del) =>
        for t in del.targets {
          let is_still_hidden = match tombstones.get(t.key()) {
            Some(authors) => !authors.is_empty()
            None => false
          }
          if is_still_hidden {
            ref_axis.set_id_hidden(t, true)
          }
        }
    }
  }
  ref_axis
}

///|
/// Checks exact structural segment-by-segment parity between `AxisTree` and `RefAxisReplay`.
pub fn axis_tree_matches_reference(
  tree : AxisTree,
  ref_axis : RefAxisReplay,
) -> Bool {
  let a = tree.segments_in_order()
  let b = ref_axis.segments
  if a.length() != b.length() {
    return false
  }
  for i in 0..<a.length() {
    if a[i] != b[i] {
      return false
    }
  }
  true
}
