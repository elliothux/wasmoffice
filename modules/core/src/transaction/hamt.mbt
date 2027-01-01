///|
/// Persistent 32-way HAMT keyed by full 64-bit unsigned integer IDs.
///
/// Structural sharing copies only `O(log_32 N)` nodes along the modified path
/// and never mutates any earlier snapshot or lineage state.

///|
fn hash_u64(id : UInt64) -> UInt64 {
  let mut z = id + 0x9E37_79B9_7F4A_7C15UL
  z = (z ^ (z >> 30)) * 0xBF58_476D_1CE4_E5B9UL
  z = (z ^ (z >> 27)) * 0x94D0_49BB_1331_11EBUL
  z ^ (z >> 31)
}

///|
fn popcount32(x : UInt) -> Int {
  let mut v = x
  v = v - ((v >> 1) & 0x55555555U)
  v = (v & 0x33333333U) + ((v >> 2) & 0x33333333U)
  v = (v + (v >> 4)) & 0x0f0f0f0fU
  ((v * 0x01010101U) >> 24).reinterpret_as_int()
}

///|
priv enum HamtNode[V] {
  Empty
  Leaf(UInt64, UInt64, V)
  Collision(UInt64, FixedArray[(UInt64, V)])
  Branch(UInt, FixedArray[HamtNode[V]])
}

///|
priv struct Hamt[V] {
  root : HamtNode[V]
  size : Int
}

///|
fn[V] Hamt::empty() -> Hamt[V] {
  { root: Empty, size: 0 }
}

///|
fn[V] Hamt::length(self : Hamt[V]) -> Int {
  self.size
}

///|
fn[V] Hamt::get(self : Hamt[V], key : UInt64) -> V? {
  let h = hash_u64(key)
  let mut node = self.root
  let mut shift = 0
  for ;; {
    match node {
      Empty => return None
      Leaf(k, _, v) => return if k == key { Some(v) } else { None }
      Collision(_, pairs) => {
        for pair in pairs {
          if pair.0 == key {
            return Some(pair.1)
          }
        }
        return None
      }
      Branch(bitmap, children) => {
        let bit_idx = ((h >> shift) & 31UL).to_int()
        let bit = 1U << bit_idx
        if (bitmap & bit) == 0U {
          return None
        }
        let pos = popcount32(bitmap & (bit - 1U))
        node = children[pos]
        shift += 5
      }
    }
  }
}

///|
fn[V] Hamt::contains(self : Hamt[V], key : UInt64) -> Bool {
  match self.get(key) {
    Some(_) => true
    None => false
  }
}

///|
fn[V] make_branch_two(
  shift : Int,
  a_hash : UInt64,
  a_node : HamtNode[V],
  b_hash : UInt64,
  b_node : HamtNode[V],
) -> HamtNode[V] {
  let a_idx = ((a_hash >> shift) & 31UL).to_int()
  let b_idx = ((b_hash >> shift) & 31UL).to_int()
  if a_idx == b_idx {
    let child = make_branch_two(shift + 5, a_hash, a_node, b_hash, b_node)
    Branch(1U << a_idx, [child])
  } else {
    let bitmap = (1U << a_idx) | (1U << b_idx)
    if a_idx < b_idx {
      Branch(bitmap, [a_node, b_node])
    } else {
      Branch(bitmap, [b_node, a_node])
    }
  }
}

///|
fn[V] hamt_set_node(
  node : HamtNode[V],
  key : UInt64,
  h : UInt64,
  val : V,
  shift : Int,
) -> (HamtNode[V], Bool) {
  match node {
    Empty => (Leaf(key, h, val), true)
    Leaf(k, kh, kv) =>
      if k == key {
        (Leaf(key, h, val), false)
      } else if kh == h {
        (Collision(h, [(k, kv), (key, val)]), true)
      } else {
        (make_branch_two(shift, kh, node, h, Leaf(key, h, val)), true)
      }
    Collision(ch, pairs) =>
      if ch == h {
        for i in 0..<pairs.length() {
          if pairs[i].0 == key {
            let next = FixedArray::make(pairs.length(), pairs[0])
            for j in 0..<pairs.length() {
              next[j] = if j == i { (key, val) } else { pairs[j] }
            }
            return (Collision(ch, next), false)
          }
        }
        let next = FixedArray::make(pairs.length() + 1, (key, val))
        for j in 0..<pairs.length() {
          next[j] = pairs[j]
        }
        (Collision(ch, next), true)
      } else {
        (make_branch_two(shift, ch, node, h, Leaf(key, h, val)), true)
      }
    Branch(bitmap, children) => {
      let bit_idx = ((h >> shift) & 31UL).to_int()
      let bit = 1U << bit_idx
      let pos = popcount32(bitmap & (bit - 1U))
      if (bitmap & bit) == 0U {
        let len = children.length()
        let leaf : HamtNode[V] = Leaf(key, h, val)
        let next = FixedArray::make(len + 1, leaf)
        for i in 0..<pos {
          next[i] = children[i]
        }
        next[pos] = leaf
        for i in pos..<len {
          next[i + 1] = children[i]
        }
        (Branch(bitmap | bit, next), true)
      } else {
        let (new_child, added) = hamt_set_node(
          children[pos],
          key,
          h,
          val,
          shift + 5,
        )
        let len = children.length()
        let next = FixedArray::make(len, new_child)
        for i in 0..<len {
          next[i] = if i == pos { new_child } else { children[i] }
        }
        (Branch(bitmap, next), added)
      }
    }
  }
}

///|
fn[V] Hamt::set(self : Hamt[V], key : UInt64, val : V) -> Hamt[V] {
  let h = hash_u64(key)
  let (next_root, added) = hamt_set_node(self.root, key, h, val, 0)
  { root: next_root, size: if added { self.size + 1 } else { self.size } }
}

///|
fn[V] hamt_remove_node(
  node : HamtNode[V],
  key : UInt64,
  h : UInt64,
  shift : Int,
) -> (HamtNode[V], Bool) {
  match node {
    Empty => (Empty, false)
    Leaf(k, _, _) => if k == key { (Empty, true) } else { (node, false) }
    Collision(ch, pairs) => {
      if ch != h {
        return (node, false)
      }
      let mut found = -1
      for i in 0..<pairs.length() {
        if pairs[i].0 == key {
          found = i
          break
        }
      }
      if found < 0 {
        return (node, false)
      }
      if pairs.length() == 2 {
        let keep = if found == 0 { pairs[1] } else { pairs[0] }
        return (Leaf(keep.0, ch, keep.1), true)
      }
      let next = FixedArray::make(pairs.length() - 1, pairs[0])
      let mut w = 0
      for i in 0..<pairs.length() {
        if i != found {
          next[w] = pairs[i]
          w += 1
        }
      }
      (Collision(ch, next), true)
    }
    Branch(bitmap, children) => {
      let bit_idx = ((h >> shift) & 31UL).to_int()
      let bit = 1U << bit_idx
      if (bitmap & bit) == 0U {
        return (node, false)
      }
      let pos = popcount32(bitmap & (bit - 1U))
      let (new_child, removed) = hamt_remove_node(
        children[pos],
        key,
        h,
        shift + 5,
      )
      if !removed {
        return (node, false)
      }
      match new_child {
        Empty => {
          let len = children.length()
          if len == 1 {
            (Empty, true)
          } else if len == 2 {
            let keep = if pos == 0 { children[1] } else { children[0] }
            match keep {
              Leaf(_, _, _) | Collision(_, _) => (keep, true)
              _ => (Branch(bitmap ^ bit, [keep]), true)
            }
          } else {
            let next = FixedArray::make(len - 1, children[0])
            let mut w = 0
            for i in 0..<len {
              if i != pos {
                next[w] = children[i]
                w += 1
              }
            }
            (Branch(bitmap ^ bit, next), true)
          }
        }
        Leaf(_, _, _) | Collision(_, _) =>
          if children.length() == 1 {
            (new_child, true)
          } else {
            let len = children.length()
            let next = FixedArray::make(len, new_child)
            for i in 0..<len {
              next[i] = if i == pos { new_child } else { children[i] }
            }
            (Branch(bitmap, next), true)
          }
        _ => {
          let len = children.length()
          let next = FixedArray::make(len, new_child)
          for i in 0..<len {
            next[i] = if i == pos { new_child } else { children[i] }
          }
          (Branch(bitmap, next), true)
        }
      }
    }
  }
}

///|
fn[V] Hamt::remove(self : Hamt[V], key : UInt64) -> Hamt[V] {
  let h = hash_u64(key)
  let (next_root, removed) = hamt_remove_node(self.root, key, h, 0)
  if removed {
    { root: next_root, size: self.size - 1 }
  } else {
    self
  }
}

///|
fn[V] collect_hamt_entries(
  node : HamtNode[V],
  out : Array[(UInt64, V)],
) -> Unit {
  match node {
    Empty => ()
    Leaf(k, _, v) => out.push((k, v))
    Collision(_, pairs) =>
      for pair in pairs {
        out.push(pair)
      }
    Branch(_, children) =>
      for child in children {
        collect_hamt_entries(child, out)
      }
  }
}

///|
fn[V] Hamt::to_entries(self : Hamt[V]) -> Array[(UInt64, V)] {
  let out : Array[(UInt64, V)] = Array(capacity=self.size)
  collect_hamt_entries(self.root, out)
  out
}

///|
fn[V] Hamt::to_sorted_entries(self : Hamt[V]) -> Array[(UInt64, V)] {
  let out = self.to_entries()
  out.sort_by((a, b) => a.0.compare(b.0))
  out
}
