///|
/// White-box tests for the consolidated persistent 32-way HAMT covering
/// forced hash collisions, deletions, path copying, structural sharing,
/// old-snapshot immutability, full 64-bit keys, and differential parity.

///|
fn[V] hamt_same_node(a : HamtNode[V], b : HamtNode[V]) -> Bool {
  physical_equal(a, b)
}

///|
priv struct HamtRng {
  mut state : UInt32
}

///|
fn HamtRng::new(seed : UInt32) -> HamtRng {
  { state: if seed == 0U { 0x9E37_79B9U } else { seed }, }
}

///|
fn HamtRng::next_u32(self : HamtRng) -> UInt32 {
  let mut x = self.state
  x = x ^ (x << 13)
  x = x ^ (x >> 17)
  x = x ^ (x << 5)
  self.state = x
  x
}

///|
fn HamtRng::next_int(self : HamtRng, bound : Int32) -> Int32 {
  if bound <= 1 {
    return 0
  }
  (self.next_u32() % bound.reinterpret_as_uint()).reinterpret_as_int()
}

///|
test "HAMT forced hash collisions handle insert, update, split, and collapse" {
  let h_col = 0x1234_5678_9ABC_DEF0UL
  let h_other = h_col ^ (1UL << 5) // Shares slot at level 0, diverges at level 1.
  let h_far = h_col ^ 1UL // Diverges at level 0.
  let k1 = 10UL
  let k2 = 20UL
  let k3 = 30UL
  let k_missing = 99UL
  let k_other = 40UL
  let k_far = 50UL

  let m0 : Hamt[String] = Hamt::empty()
  assert_eq(m0.length(), 0)
  assert_eq(hamt_get_with_hash(m0.root, k1, h_col), None)
  assert_eq(m0.to_entries(), [])

  let m1 = hamt_set_with_hash(m0, k1, h_col, "one")
  let m2 = hamt_set_with_hash(m1, k2, h_col, "two")
  let m3 = hamt_set_with_hash(m2, k3, h_col, "three")
  assert_eq(m3.length(), 3)
  assert_true(m3.root is Collision(_, _))
  assert_eq(hamt_get_with_hash(m3.root, k1, h_col), Some("one"))
  assert_eq(hamt_get_with_hash(m3.root, k2, h_col), Some("two"))
  assert_eq(hamt_get_with_hash(m3.root, k3, h_col), Some("three"))
  assert_eq(hamt_get_with_hash(m3.root, k_missing, h_col), None)

  // Updating an entry inside a collision chain preserves size and old snapshots.
  let m3_upd = hamt_set_with_hash(m3, k2, h_col, "TWO")
  assert_eq(m3_upd.length(), 3)
  assert_eq(hamt_get_with_hash(m3_upd.root, k2, h_col), Some("TWO"))
  assert_eq(hamt_get_with_hash(m3.root, k2, h_col), Some("two"))
  assert_eq(m3_upd.to_sorted_entries(), [
    (k1, "one"),
    (k2, "TWO"),
    (k3, "three"),
  ])

  // Removing a missing key with a colliding hash returns the exact same HAMT.
  let m3_noop = hamt_remove_with_hash(m3_upd, k_missing, h_col)
  assert_true(physical_equal(m3_noop, m3_upd))
  // Removing a key whose hash differs from the collision node returns self.
  let m3_noop2 = hamt_remove_with_hash(m3_upd, k_far, h_far)
  assert_true(physical_equal(m3_noop2, m3_upd))

  // Inserting a non-colliding key into a Collision splits via Branch(level0 -> level1).
  let m4 = hamt_set_with_hash(m3_upd, k_other, h_other, "other")
  let m5 = hamt_set_with_hash(m4, k_far, h_far, "far")
  assert_eq(m5.length(), 5)
  assert_true(m5.root is Branch(_, _))
  assert_eq(hamt_get_with_hash(m5.root, k1, h_col), Some("one"))
  assert_eq(hamt_get_with_hash(m5.root, k2, h_col), Some("TWO"))
  assert_eq(hamt_get_with_hash(m5.root, k3, h_col), Some("three"))
  assert_eq(hamt_get_with_hash(m5.root, k_other, h_other), Some("other"))
  assert_eq(hamt_get_with_hash(m5.root, k_far, h_far), Some("far"))

  // Deleting far and other collapses back to Collision cleanly.
  let c3 = hamt_remove_with_hash(
    hamt_remove_with_hash(m5, k_far, h_far),
    k_other,
    h_other,
  )
  assert_eq(c3.length(), 3)
  assert_true(c3.root is Collision(_, _))
  assert_eq(c3.to_sorted_entries(), [(k1, "one"), (k2, "TWO"), (k3, "three")])

  // Deleting 3 -> 2 stays Collision; deleting 2 -> 1 collapses to Leaf; 1 -> 0 Empty.
  let c2 = hamt_remove_with_hash(c3, k2, h_col)
  assert_eq(c2.length(), 2)
  assert_true(c2.root is Collision(_, _))
  assert_eq(hamt_get_with_hash(c2.root, k2, h_col), None)
  let c1 = hamt_remove_with_hash(c2, k1, h_col)
  assert_eq(c1.length(), 1)
  assert_true(c1.root is Leaf(_, _, _))
  assert_eq(hamt_get_with_hash(c1.root, k3, h_col), Some("three"))
  let c0 = hamt_remove_with_hash(c1, k3, h_col)
  assert_eq(c0.length(), 0)
  assert_true(c0.root is Empty)

  // All earlier snapshots remain completely intact.
  assert_eq(m1.to_sorted_entries(), [(k1, "one")])
  assert_eq(m2.to_sorted_entries(), [(k1, "one"), (k2, "two")])
  assert_eq(m3.to_sorted_entries(), [(k1, "one"), (k2, "two"), (k3, "three")])
  assert_eq(m5.length(), 5)
}

///|
test "HAMT path copying preserves structural sharing and old snapshot immutability" {
  let mut base : Hamt[Int32] = Hamt::empty()
  for i in 0..<256 {
    base = base.set(i.to_uint64(), i)
  }
  assert_eq(base.length(), 256)
  match base.root {
    Branch(_, base_children) => {
      assert_true(base_children.length() >= 8)
      // Update key 0; only the single child slot containing key 0 changes.
      let h0 = hash_u64(0UL)
      let bit_idx = (h0 & 31UL).to_int()
      let bit = 1U << bit_idx
      let bitmap = match base.root {
        Branch(bm, _) => bm
        _ => 0U
      }
      let modified_pos = popcount32(bitmap & (bit - 1U))
      let updated = base.set(0UL, 9999)
      let removed = updated.remove(0UL)
      match (updated.root, removed.root) {
        (Branch(_, upd_children), Branch(_, rem_children)) => {
          assert_eq(upd_children.length(), base_children.length())
          let mut shared_on_update = 0
          let mut shared_on_remove = 0
          for i in 0..<base_children.length() {
            if i == modified_pos {
              assert_false(hamt_same_node(base_children[i], upd_children[i]))
            } else {
              assert_true(hamt_same_node(base_children[i], upd_children[i]))
              shared_on_update += 1
            }
          }
          assert_eq(shared_on_update, base_children.length() - 1)
          for i in 0..<rem_children.length() {
            if hamt_same_node(upd_children[i], rem_children[i]) {
              shared_on_remove += 1
            }
          }
          assert_true(shared_on_remove >= rem_children.length() - 1)
        }
        _ => fail("expected Branch roots for 256-key HAMT")
      }
      assert_eq(base.get(0UL), Some(0))
      assert_eq(updated.get(0UL), Some(9999))
      assert_eq(removed.get(0UL), None)
      assert_eq(removed.length(), 255)
      assert_eq(base.length(), 256)
    }
    _ => fail("expected Branch root for 256-key HAMT")
  }
}

///|
test "HAMT differential parity across 64-bit keys, updates, deletes, and snapshots" {
  let rng = HamtRng::new(0xC011_1510U)
  let mut hamt : Hamt[Int32] = Hamt::empty()
  let oracle : Map[UInt64, Int32] = Map([])
  let snapshots : Array[(Hamt[Int32], Array[(UInt64, Int32)])] = []
  let keys : Array[UInt64] = [
    0x0000_0001_0000_0007UL, 0x0000_0002_0000_0007UL, 0x0000_0003_0000_0007UL,
  ]
  for i in 0..<120 {
    keys.push((i.to_uint64() << 32) | (i.to_uint64() & 0xFFUL))
  }
  for step in 0..<1500 {
    let key = keys[rng.next_int(keys.length())]
    let roll = rng.next_int(100)
    if roll < 55 {
      hamt = hamt.set(key, step)
      oracle[key] = step
    } else if roll < 90 {
      let next = hamt.remove(key)
      if !oracle.contains(key) {
        assert_true(physical_equal(next, hamt))
      }
      hamt = next
      oracle.remove(key)
    } else {
      assert_eq(hamt.get(key), oracle.get(key))
      assert_eq(hamt.contains(key), oracle.contains(key))
    }
    assert_eq(hamt.length(), oracle.length())
    if step % 250 == 0 {
      let expected : Array[(UInt64, Int32)] = []
      for k, v in oracle {
        expected.push((k, v))
      }
      expected.sort_by((a, b) => a.0.compare(b.0))
      assert_eq(hamt.to_sorted_entries(), expected)
      snapshots.push((hamt, expected))
    }
  }
  for snap in snapshots {
    assert_eq(snap.0.length(), snap.1.length())
    assert_eq(snap.0.to_sorted_entries(), snap.1)
  }
}
