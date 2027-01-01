///|
/// White-box negative-control tests verifying `verify_invariants` detects
/// corrupted index maps, stale deleted IDs, broken prefix summaries, and
/// out-of-order leaf keys.
fn assert_invariant_fails(
  seq : PersistentSeq[String],
  label : String,
) -> Unit raise {
  try seq.verify_invariants() catch {
    @base.InvalidTarget(_) => ()
    err => fail("\{label}: unexpected error \{Repr(err)}")
  } noraise {
    _ => fail("\{label}: expected verify_invariants to fail")
  }
}

///|
fn make_wb_seq(count : Int32) -> PersistentSeq[String] raise {
  let entries : Array[SeqEntry[String]] = []
  for i in 0..<count {
    let id = (i + 1).to_uint64()
    entries.push(
      SeqEntry::new(@base.NodeId::new(id), @base.NodeRev::new(1UL), 4, "item"),
    )
  }
  PersistentSeq::from_array(entries)
}

///|
test "negative control: corrupted node_to_leaf and stale deleted ID rejected" {
  let seq = make_wb_seq(80)
  seq.verify_invariants()
  // Point NodeId(1) to a nonexistent leaf ID.
  let wrong_leaf : PersistentSeq[String] = {
    ..seq,
    node_to_leaf: seq.node_to_leaf.set(1UL, { leaf_id: 999UL, slot_hint: 0, }),
  }
  assert_invariant_fails(wrong_leaf, "wrong leaf_id in node_to_leaf")

  // Delete NodeId(1) from tree, then inject stale mapping back into node_to_leaf.
  let (after_del, _) = seq.delete_at(0)
  assert_eq(after_del.locate_by_id(@base.NodeId::new(1UL)), None)
  let stale_id : PersistentSeq[String] = {
    ..after_del,
    node_to_leaf: after_del.node_to_leaf.set(1UL, {
      leaf_id: 1UL,
      slot_hint: 0,
    }),
  }
  assert_invariant_fails(stale_id, "stale deleted ID in node_to_leaf")
}

///|
test "negative control: corrupted leaf_to_key and root summary rejected" {
  let seq = make_wb_seq(80)
  let bad_leaf_key : PersistentSeq[String] = {
    ..seq,
    leaf_to_key: seq.leaf_to_key.set(1UL, OrderKey::from_u32(0xFFFF_FFF1U)),
  }
  assert_invariant_fails(bad_leaf_key, "corrupted leaf_to_key")

  let bad_summary_root = match seq.root {
    Some(Internal(children, s, mk, lc, h)) =>
      Some(Internal(children, { ..s, count: s.count + 5, }, mk, lc, h))
    Some(Leaf(lid, lk, items, s)) =>
      Some(Leaf(lid, lk, items, { ..s, weight: s.weight + 5L, }))
    None => None
  }
  assert_invariant_fails(
    { ..seq, root: bad_summary_root, },
    "corrupted root summary",
  )

  // Out-of-order leaf keys at root.
  let bad_order_root = match seq.root {
    Some(Internal(children, s, mk, lc, h)) =>
      match (children[0], children[1]) {
        (Leaf(l0, _, i0, s0), Leaf(l1, k1, i1, s1)) => {
          let next_children = children.copy()
          next_children[0] = Leaf(l0, k1, i0, s0)
          next_children[1] = Leaf(l1, k1, i1, s1)
          Some(Internal(next_children, s, mk, lc, h))
        }
        _ => seq.root
      }
    other => other
  }
  assert_invariant_fails(
    { ..seq, root: bad_order_root, },
    "non-increasing leaf keys",
  )
}

///|
test "negative control: duplicate NodeId across entries rejected" {
  let seq = make_wb_seq(80)
  let bad_dup_root = match seq.root {
    Some(Internal(children, s, mk, lc, h)) =>
      match children[0] {
        Leaf(lid, lk, items, ls) => {
          let next_items = items.copy()
          next_items[1] = next_items[0]
          let next_children = children.copy()
          next_children[0] = Leaf(lid, lk, next_items, ls)
          Some(Internal(next_children, s, mk, lc, h))
        }
        _ => seq.root
      }
    other => other
  }
  assert_invariant_fails({ ..seq, root: bad_dup_root, }, "duplicate NodeId")
}

///|
test "negative control: checked_add_weight and corrupted negative/overflowed summary weights" {
  assert_eq(checked_add_weight(9223372036854775806L, 1L), 9223372036854775807L)
  assert_eq(checked_add_weight(9223372036854775807L, 0L), 9223372036854775807L)
  try ignore(checked_add_weight(9223372036854775807L, 1L)) catch {
    @base.InvalidTarget(_) => ()
    err => fail("unexpected error on Int64 overflow: \{Repr(err)}")
  } noraise {
    _ => fail("expected InvalidTarget on Int64 overflow")
  }
  try ignore(checked_add_weight(-1L, 1L)) catch {
    @base.InvalidTarget(_) => ()
    err => fail("unexpected error on negative lhs: \{Repr(err)}")
  } noraise {
    _ => fail("expected InvalidTarget on negative lhs")
  }
  try ignore(checked_add_weight(1L, -1L)) catch {
    @base.InvalidTarget(_) => ()
    err => fail("unexpected error on negative rhs: \{Repr(err)}")
  } noraise {
    _ => fail("expected InvalidTarget on negative rhs")
  }

  // Corrupted negative and Int32-wrapped summary weights on internal and leaf nodes.
  let seq = make_wb_seq(80)
  let neg_root = match seq.root {
    Some(Internal(children, s, mk, lc, h)) =>
      Some(Internal(children, { ..s, weight: -1L, }, mk, lc, h))
    other => other
  }
  assert_invariant_fails(
    { ..seq, root: neg_root, },
    "negative internal summary weight",
  )

  let wrapped_root = match seq.root {
    Some(Internal(children, s, mk, lc, h)) =>
      Some(Internal(children, { ..s, weight: -2147483648L, }, mk, lc, h))
    other => other
  }
  assert_invariant_fails(
    { ..seq, root: wrapped_root, },
    "overflow-wrapped internal summary weight",
  )

  let neg_leaf = match seq.root {
    Some(Internal(children, s, mk, lc, h)) =>
      match children[0] {
        Leaf(lid, lk, items, ls) => {
          let next_children = children.copy()
          next_children[0] = Leaf(lid, lk, items, { ..ls, weight: -1L, })
          Some(Internal(next_children, s, mk, lc, h))
        }
        _ => seq.root
      }
    other => other
  }
  assert_invariant_fails(
    { ..seq, root: neg_leaf, },
    "negative leaf summary weight",
  )

  let wrapped_leaf = match seq.root {
    Some(Internal(children, s, mk, lc, h)) =>
      match children[0] {
        Leaf(lid, lk, items, ls) => {
          let next_children = children.copy()
          next_children[0] = Leaf(lid, lk, items, {
            ..ls,
            weight: -2147483648L,
          })
          Some(Internal(next_children, s, mk, lc, h))
        }
        _ => seq.root
      }
    other => other
  }
  assert_invariant_fails(
    { ..seq, root: wrapped_leaf, },
    "overflow-wrapped leaf summary weight",
  )

  // find_by_weight must not overflow even when given Int64::MAX offset.
  let two = PersistentSeq::from_array([
    SeqEntry::new(
      @base.NodeId::new(1UL),
      @base.NodeRev::new(1UL),
      2147483647,
      "a",
    ),
    SeqEntry::new(@base.NodeId::new(2UL), @base.NodeRev::new(1UL), 1, "b"),
  ])
  assert_eq(two.find_by_weight(9223372036854775807L), None)
  let neg_single_leaf : Node[String]? = match two.root {
    Some(Node::Leaf(lid, lk, items, s)) =>
      Some(Node::Leaf(lid, lk, items, { ..s, weight: -2147483648L, }))
    other => other
  }
  assert_invariant_fails(
    { ..two, root: neg_single_leaf, },
    "overflow-wrapped single leaf summary weight",
  )

  // make_internal itself must reject Int64 overflow when combining child summaries.
  let fake_entry = SeqEntry::new(
    @base.NodeId::new(1UL),
    @base.NodeRev::new(1UL),
    1,
    "a",
  )
  let huge_left : Node[String] = Node::Leaf(
    1UL,
    OrderKey::from_u32(1U),
    [fake_entry],
    { count: 1, weight: 9223372036854775807L, },
  )
  let one_right : Node[String] = Node::Leaf(
    2UL,
    OrderKey::from_u32(2U),
    [fake_entry],
    { count: 1, weight: 1L, },
  )
  try ignore(make_internal([huge_left, one_right])) catch {
    @base.InvalidTarget(_) => ()
    err => fail("unexpected error on make_internal overflow: \{Repr(err)}")
  } noraise {
    _ => fail("expected InvalidTarget on make_internal overflow")
  }
}
