///|
/// Persistent 32-way HAMT keyed by full 64-bit unsigned integer IDs.
///
/// Structural sharing copies only `O(log_32 N)` nodes along the modified path
/// and never mutates any earlier snapshot.

///|
fn hash_u64(id : UInt64) -> UInt64 {
  // SplitMix64 finalizer for uniform 32-way branching on sequential 64-bit IDs.
  let mut z = id + 0x9E37_79B9_7F4A_7C15UL
  z = (z ^ (z >> 30)) * 0xBF58_476D_1CE4_E5B9UL
  z = (z ^ (z >> 27)) * 0x94D0_49BB_1331_11EBUL
  z ^ (z >> 31)
}

///|
fn popcount32(x : UInt32) -> Int32 {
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
  Branch(UInt32, FixedArray[HamtNode[V]])
}

///|
struct Hamt[V] {
  root : HamtNode[V]
  size : Int32
}

///|
/// Return an empty persistent HAMT.
pub fn[V] Hamt::empty() -> Hamt[V] {
  { root: Empty, size: 0, }
}

///|
/// Return the number of entries in `self` in `O(1)`.
pub fn[V] Hamt::length(self : Hamt[V]) -> Int32 {
  self.size
}

///|
fn[V] hamt_get_with_hash(node : HamtNode[V], key : UInt64, h : UInt64) -> V? {
  let mut cur = node
  let mut shift = 0
  for ;; {
    match cur {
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
        cur = children[pos]
        shift += 5
      }
    }
  }
}

///|
/// Look up `key` in `self`.
pub fn[V] Hamt::get(self : Hamt[V], key : UInt64) -> V? {
  hamt_get_with_hash(self.root, key, hash_u64(key))
}

///|
/// Return whether `key` is present in `self`.
pub fn[V] Hamt::contains(self : Hamt[V], key : UInt64) -> Bool {
  match self.get(key) {
    Some(_) => true
    None => false
  }
}

///|
fn[V] make_branch_two(
  shift : Int32,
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
  shift : Int32,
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
fn[V] hamt_set_with_hash(
  map : Hamt[V],
  key : UInt64,
  h : UInt64,
  val : V,
) -> Hamt[V] {
  let (next_root, added) = hamt_set_node(map.root, key, h, val, 0)
  { root: next_root, size: if added { map.size + 1 } else { map.size }, }
}

///|
/// Insert or update `(key, val)`, copying only nodes along the modified path.
pub fn[V] Hamt::set(self : Hamt[V], key : UInt64, val : V) -> Hamt[V] {
  hamt_set_with_hash(self, key, hash_u64(key), val)
}

///|
fn[V] hamt_remove_node(
  node : HamtNode[V],
  key : UInt64,
  h : UInt64,
  shift : Int32,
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
fn[V] hamt_remove_with_hash(map : Hamt[V], key : UInt64, h : UInt64) -> Hamt[V] {
  let (next_root, removed) = hamt_remove_node(map.root, key, h, 0)
  if removed {
    { root: next_root, size: map.size - 1, }
  } else {
    map
  }
}

///|
/// Remove `key` if present, returning `self` unchanged when absent.
pub fn[V] Hamt::remove(self : Hamt[V], key : UInt64) -> Hamt[V] {
  hamt_remove_with_hash(self, key, hash_u64(key))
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
/// Collect all `(key, value)` pairs in unspecified traversal order in `O(N)`.
pub fn[V] Hamt::to_entries(self : Hamt[V]) -> Array[(UInt64, V)] {
  let out : Array[(UInt64, V)] = Array(capacity=self.size)
  collect_hamt_entries(self.root, out)
  out
}

///|
/// Collect all `(key, value)` pairs sorted ascending by `UInt64` key.
pub fn[V] Hamt::to_sorted_entries(self : Hamt[V]) -> Array[(UInt64, V)] {
  let out = self.to_entries()
  out.sort_by((a, b) => a.0.compare(b.0))
  out
}

///|
fn[V] Hamt::height(self : Hamt[V]) -> Int32 {
  fn node_h(node : HamtNode[V]) -> Int32 {
    match node {
      Empty | Leaf(_, _, _) | Collision(_, _) => 1
      Branch(_, children) => {
        let mut mx = 0
        for child in children {
          let ch = node_h(child)
          if ch > mx {
            mx = ch
          }
        }
        1 + mx
      }
    }
  }
  match self.root {
    Empty => 0
    _ => node_h(self.root)
  }
}
