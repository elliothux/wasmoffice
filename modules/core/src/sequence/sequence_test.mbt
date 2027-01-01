///|
priv struct TestRng {
  mut state : UInt32
}

///|
fn TestRng::new(seed : UInt32) -> TestRng {
  { state: if seed == 0U { 0x9E37_79B9U } else { seed }, }
}

///|
fn TestRng::next_u32(self : TestRng) -> UInt32 {
  let mut x = self.state
  x = x ^ (x << 13)
  x = x ^ (x >> 17)
  x = x ^ (x << 5)
  self.state = x
  x
}

///|
fn TestRng::next_int(self : TestRng, bound : Int32) -> Int32 {
  if bound <= 1 {
    return 0
  }
  (self.next_u32() % bound.reinterpret_as_uint()).reinterpret_as_int()
}

///|
fn make_entry(
  id : UInt64,
  rev : UInt64,
  text : String,
) -> @sequence.SeqEntry[String] {
  @sequence.SeqEntry::new(
    @base.NodeId::new(id),
    @base.NodeRev::new(rev),
    text.length(),
    text,
  )
}

///|
fn assert_matches_oracle(
  seq : @sequence.PersistentSeq[String],
  oracle : Array[@sequence.SeqEntry[String]],
  deleted : Array[@base.NodeId],
  rng : TestRng,
  check_all_ids~ : Bool = false,
) -> Unit raise {
  let expected_len = oracle.length()
  assert_eq(seq.length(), expected_len)
  assert_eq(seq.is_empty(), expected_len == 0)
  let mut expected_weight = 0L
  for i in 0..<expected_len {
    expected_weight += oracle[i].weight.to_int64()
  }
  assert_eq(seq.total_weight(), expected_weight)
  if check_all_ids || expected_len <= 128 {
    let actual = seq.to_array()
    assert_eq(actual.length(), expected_len)
    for i in 0..<expected_len {
      assert_eq(actual[i], oracle[i])
      assert_eq(seq.get_by_rank(i), Some(oracle[i]))
      assert_eq(seq.locate_by_id(oracle[i].id), Some(i))
      assert_eq(seq.get_by_id(oracle[i].id), Some(oracle[i]))
    }
  } else {
    let probes = 12
    for _ in 0..<probes {
      let idx = rng.next_int(expected_len)
      assert_eq(seq.get_by_rank(idx), Some(oracle[idx]))
      assert_eq(seq.locate_by_id(oracle[idx].id), Some(idx))
      assert_eq(seq.get_by_id(oracle[idx].id), Some(oracle[idx]))
    }
  }
  assert_eq(seq.get_by_rank(-1), None)
  assert_eq(seq.get_by_rank(expected_len), None)
  assert_eq(seq.find_by_weight(-1L), None)
  assert_eq(seq.find_by_weight(expected_weight), None)
  if expected_weight > 0L {
    let probe_off = rng.next_int(expected_weight.to_int()).to_int64()
    let mut acc = 0L
    let mut exp_rank = -1
    let mut exp_start = -1L
    for i in 0..<expected_len {
      let w = oracle[i].weight.to_int64()
      if acc + w > probe_off {
        exp_rank = i
        exp_start = acc
        break
      }
      acc += w
    }
    assert_eq(
      seq.find_by_weight(probe_off),
      Some((exp_rank, exp_start, oracle[exp_rank])),
    )
  }
  let del_len = deleted.length()
  if del_len > 0 {
    let checks = if check_all_ids || del_len <= 16 { del_len } else { 8 }
    for i in 0..<checks {
      let did = if checks == del_len {
        deleted[i]
      } else {
        deleted[rng.next_int(del_len)]
      }
      assert_eq(seq.locate_by_id(did), None)
      assert_eq(seq.get_by_id(did), None)
    }
  }
}

///|
test "step 1: differential fuzzing seed 0xA01F0025 matches naive oracle" {
  let rng = TestRng::new(0xA01F_0025U)
  let initial_texts = ["A", "B", "C", "D"]
  let oracle : Array[@sequence.SeqEntry[String]] = []
  let mut next_id : UInt64 = 1UL
  let mut next_rev : UInt64 = 1UL
  for text in initial_texts {
    oracle.push(make_entry(next_id, next_rev, text))
    next_id += 1UL
    next_rev += 1UL
  }
  let mut seq = @sequence.PersistentSeq::from_array(oracle)
  let s0 = seq
  let s0_oracle = oracle.copy()
  let deleted : Array[@base.NodeId] = []
  let anchor_id = oracle[2].id // "C"
  let mut anchor_alive = true
  seq.verify_invariants()
  assert_matches_oracle(seq, oracle, deleted, rng, check_all_ids=true)

  let steps = 1200
  for step in 0..<steps {
    let len = oracle.length()
    let roll = rng.next_int(100)
    if roll < 15 {
      // Head insert
      let e = make_entry(next_id, next_rev, "h\{step}")
      next_id += 1UL
      next_rev += 1UL
      seq = seq.insert_at(0, e)
      oracle.insert(0, e)
    } else if roll < 30 && anchor_alive {
      // Same-point insert right before pinned anchor
      let pos = seq.locate_by_id(anchor_id).unwrap()
      let e = make_entry(next_id, next_rev, "sp\{step}")
      next_id += 1UL
      next_rev += 1UL
      seq = seq.insert_at(pos, e)
      oracle.insert(pos, e)
    } else if roll < 50 || len < 4 {
      // Random insert (including burst inserts to trigger leaf splits)
      let pos = rng.next_int(len + 1)
      let burst = if roll % 7 == 0 { 12 } else { 1 }
      for b in 0..<burst {
        let e = make_entry(next_id, next_rev, "i\{step}-\{b}")
        next_id += 1UL
        next_rev += 1UL
        let p = pos + b
        seq = seq.insert_at(p, e)
        oracle.insert(p, e)
      }
    } else if roll < 62 {
      // Update by rank or ID
      let pos = rng.next_int(len)
      let old = oracle[pos]
      let new_text = if step % 5 == 0 {
        ""
      } else {
        "u\{old.id.value()}-\{step}"
      }
      let upd = make_entry(old.id.value(), next_rev, new_text)
      next_rev += 1UL
      if step % 2 == 0 {
        seq = seq.update_at(pos, upd)
      } else {
        seq = seq.update_by_id(old.id, upd.rev, upd.weight, upd.payload)
      }
      oracle[pos] = upd
    } else if roll < 76 {
      // Delete single entry
      let pos = rng.next_int(len)
      let (next_seq, removed) = seq.delete_at(pos)
      let exp = oracle.remove(pos)
      assert_eq(removed, exp)
      seq = next_seq
      deleted.push(removed.id)
      if removed.id == anchor_id {
        anchor_alive = false
      }
    } else if roll < 86 {
      // Delete contiguous range (can span multiple leaves)
      let max_cnt = if len < 48 { len } else { 48 }
      let cnt = 1 + rng.next_int(max_cnt)
      let start = rng.next_int(len - cnt + 1)
      let (next_seq, removed) = seq.delete_range(start, cnt)
      assert_eq(removed.length(), cnt)
      for i in 0..<cnt {
        let exp = oracle.remove(start)
        assert_eq(removed[i], exp)
        deleted.push(exp.id)
        if exp.id == anchor_id {
          anchor_alive = false
        }
      }
      seq = next_seq
    } else {
      // Cross-block move_range in post-removal coordinates
      let max_cnt = if len < 72 { len } else { 72 }
      let cnt = 1 + rng.next_int(max_cnt)
      let start = rng.next_int(len - cnt + 1)
      let post_len = len - cnt
      let dest = match step % 4 {
        0 => 0
        1 => post_len
        2 => start
        _ => rng.next_int(post_len + 1)
      }
      seq = seq.move_range(start, cnt, dest)
      if dest != start {
        let chunk : Array[@sequence.SeqEntry[String]] = []
        for _ in 0..<cnt {
          chunk.push(oracle.remove(start))
        }
        for i in 0..<cnt {
          oracle.insert(dest + i, chunk[i])
        }
      }
    }
    assert_matches_oracle(seq, oracle, deleted, rng)
    if step % 25 == 0 || roll >= 76 {
      seq.verify_invariants()
    }
  }
  seq.verify_invariants()
  assert_matches_oracle(seq, oracle, deleted, rng, check_all_ids=true)
  // Original snapshot S0 remains completely intact.
  s0.verify_invariants()
  assert_matches_oracle(s0, s0_oracle, [], rng, check_all_ids=true)
}

///|
test "step 2: snapshot immutability and identity stability across rebalance" {
  let rng = TestRng::new(0x5A0F_1234U)
  let base : Array[@sequence.SeqEntry[String]] = []
  for i in 0..<64 {
    let id = (i + 1).to_uint64()
    base.push(make_entry(id, 10UL + id, "orig-\{id}"))
  }
  let mut seq = @sequence.PersistentSeq::from_array(base)
  let snaps : Array[
    (@sequence.PersistentSeq[String], Array[@sequence.SeqEntry[String]]),
  ] = [(seq, base.copy())]
  let oracle = base.copy()
  let mut next_id : UInt64 = 1000UL

  // 4,500 adversarial head inserts trigger repeated leaf splits and leaf-key rebalances.
  for i in 0..<4500 {
    let e = make_entry(next_id, 1UL, "head-\{i}")
    next_id += 1UL
    seq = seq.insert_at(0, e)
    oracle.insert(0, e)
    if i == 0 || i == 150 || i == 1500 || i == 3000 || i == 4499 {
      snaps.push((seq, oracle.copy()))
    }
  }
  // Also perform cross-block moves and deletes across the rebalanced tree.
  seq = seq.move_range(10, 120, 4200)
  let moved : Array[@sequence.SeqEntry[String]] = []
  for _ in 0..<120 {
    moved.push(oracle.remove(10))
  }
  for i in 0..<120 {
    oracle.insert(4200 + i, moved[i])
  }
  let (seq_after_del, removed) = seq.delete_range(500, 100)
  assert_eq(removed.length(), 100)
  for _ in 0..<100 {
    ignore(oracle.remove(500))
  }
  seq = seq_after_del
  snaps.push((seq, oracle.copy()))

  let final_metrics = seq.metrics()
  assert_true(final_metrics.max_leaf_key_digits <= 12)
  assert_true(final_metrics.tree_height <= 4)

  // Every retained historical snapshot still matches its exact array and IDs.
  for pair in snaps {
    let (snap, exp) = pair
    snap.verify_invariants()
    assert_matches_oracle(snap, exp, [], rng, check_all_ids=false)
  }
  // All untouched original entries retained identical NodeId and NodeRev.
  for orig in base {
    match seq.get_by_id(orig.id) {
      Some(found) => {
        assert_eq(found.id, orig.id)
        assert_eq(found.rev, orig.rev)
        assert_eq(found.payload, orig.payload)
      }
      None => fail("untouched original entry \{orig.id.to_string()} vanished")
    }
  }
}

///|
test "step 3: bounded tree height scaling across N=1000 and N=10000" {
  let e1k : Array[@sequence.SeqEntry[String]] = []
  for i in 0..<1000 {
    let id = (i + 1).to_uint64()
    e1k.push(make_entry(id, 1UL, "p-\{id}"))
  }
  let s1k = @sequence.PersistentSeq::from_array(e1k)
  let m1k = s1k.metrics()
  s1k.verify_invariants()

  let e10k : Array[@sequence.SeqEntry[String]] = []
  for i in 0..<10000 {
    let id = (i + 1).to_uint64()
    e10k.push(make_entry(id, 1UL, "p-\{id}"))
  }
  let s10k = @sequence.PersistentSeq::from_array(e10k)
  let m10k = s10k.metrics()
  s10k.verify_invariants()

  assert_eq(m1k.length, 1000)
  assert_eq(m10k.length, 10000)
  assert_true(m1k.tree_height <= 3)
  assert_true(m10k.tree_height <= 4)
  assert_true(m10k.node_index_height <= 8)
  assert_true(m10k.leaf_index_height <= 6)
  assert_true(m10k.max_leaf_key_digits <= 12)
  assert_true(m10k.leaf_count < 600)

  // Single-point edit on 10k leaves s10k completely untouched.
  let inserted = s10k.insert_at(5000, make_entry(99999UL, 2UL, "inserted"))
  assert_eq(s10k.length(), 10000)
  assert_eq(inserted.length(), 10001)
  assert_eq(s10k.locate_by_id(@base.NodeId::new(99999UL)), None)
  assert_eq(inserted.locate_by_id(@base.NodeId::new(99999UL)), Some(5000))
  assert_eq(s10k.locate_by_id(@base.NodeId::new(5001UL)), Some(5000))
  assert_eq(inserted.locate_by_id(@base.NodeId::new(5001UL)), Some(5001))
  let moved = inserted.move_range(2000, 150, 8000)
  moved.verify_invariants()
  assert_eq(moved.length(), 10001)
  assert_eq(moved.locate_by_id(@base.NodeId::new(2001UL)), Some(8000))
  assert_eq(inserted.locate_by_id(@base.NodeId::new(2001UL)), Some(2000))
}

///|
test "errors, zero-weight skipping, and full 64-bit NodeId keying" {
  let empty : @sequence.PersistentSeq[String] = @sequence.PersistentSeq::empty()
  assert_eq(empty.length(), 0)
  assert_eq(empty.total_weight(), 0L)
  assert_true(empty.is_empty())
  assert_eq(empty.get_by_rank(0), None)
  assert_eq(empty.find_by_weight(0L), None)
  assert_eq(empty.locate_by_id(@base.NodeId::new(1UL)), None)
  empty.verify_invariants()

  // High-bit 64-bit NodeIds sharing identical lower 32 bits must never collide.
  let id_a = @base.NodeId::new(0x0000_0001_0000_0007UL)
  let id_b = @base.NodeId::new(0x0000_0002_0000_0007UL)
  let id_c = @base.NodeId::new(0x0000_0003_0000_0007UL)
  let s = empty
    .insert_at(0, @sequence.SeqEntry::new(id_a, @base.NodeRev::new(1UL), 0, ""))
    .insert_at(
      1,
      @sequence.SeqEntry::new(id_b, @base.NodeRev::new(2UL), 5, "hello"),
    )
    .insert_at(
      2,
      @sequence.SeqEntry::new(id_c, @base.NodeRev::new(3UL), 3, "bye"),
    )
  assert_eq(s.locate_by_id(id_a), Some(0))
  assert_eq(s.locate_by_id(id_b), Some(1))
  assert_eq(s.locate_by_id(id_c), Some(2))
  // Zero-weight entry at rank 0 is skipped by find_by_weight(0L).
  assert_eq(s.find_by_weight(0L).map(t => (t.0, t.1)), Some((1, 0L)))
  assert_eq(s.find_by_weight(4L).map(t => (t.0, t.1)), Some((1, 0L)))
  assert_eq(s.find_by_weight(5L).map(t => (t.0, t.1)), Some((2, 5L)))
  assert_eq(s.find_by_weight(8L), None)

  // Duplicate NodeId rejected.
  try s.insert_at(0, make_entry(id_a.value(), 9UL, "dup")) catch {
    @base.InvalidTarget(_) => ()
    err => fail("unexpected error: \{Repr(err)}")
  } noraise {
    _ => fail("expected duplicate NodeId error")
  }
  // update_at NodeId mismatch rejected.
  try s.update_at(0, make_entry(id_b.value(), 9UL, "wrong")) catch {
    @base.InvalidTarget(_) => ()
    err => fail("unexpected error: \{Repr(err)}")
  } noraise {
    _ => fail("expected NodeId mismatch error")
  }
  // Negative weight rejected.
  try
    s.insert_at(
      0,
      @sequence.SeqEntry::new(
        @base.NodeId::new(99UL),
        @base.NodeRev::new(1UL),
        -1,
        "bad",
      ),
    )
  catch {
    @base.InvalidTarget(_) => ()
    err => fail("unexpected error: \{Repr(err)}")
  } noraise {
    _ => fail("expected negative weight error")
  }
  // Out-of-bounds rank, delete_range, and move_range rejected.
  try s.insert_at(4, make_entry(99UL, 1UL, "oob")) catch {
    @base.OutOfBounds(_) => ()
    err => fail("unexpected error: \{Repr(err)}")
  } noraise {
    _ => fail("expected OutOfBounds on insert_at")
  }
  try s.delete_range(2, 2) catch {
    @base.OutOfBounds(_) => ()
    err => fail("unexpected error: \{Repr(err)}")
  } noraise {
    _ => fail("expected OutOfBounds on delete_range")
  }
  try s.move_range(0, 2, 2) catch {
    @base.OutOfBounds(_) => ()
    err => fail("unexpected error: \{Repr(err)}")
  } noraise {
    _ => fail("expected OutOfBounds on move_range dest_rank")
  }
}

///|
test "aggregate weight above Int32::MAX uses checked Int64 without overflow" {
  let one = @sequence.SeqEntry::new(
    @base.NodeId::new(1UL),
    @base.NodeRev::new(1UL),
    2147483647,
    "a",
  )
  let two = @sequence.SeqEntry::new(
    @base.NodeId::new(2UL),
    @base.NodeRev::new(2UL),
    1,
    "b",
  )
  let seq = @sequence.PersistentSeq::from_array([one, two])
  seq.verify_invariants()
  assert_eq(seq.total_weight(), 2147483648L)
  assert_true(seq.total_weight() >= 0L)
  assert_eq(seq.metrics().total_weight, 2147483648L)
  assert_eq(seq.find_by_weight(0L), Some((0, 0L, one)))
  assert_eq(seq.find_by_weight(2147483646L), Some((0, 0L, one)))
  assert_eq(seq.find_by_weight(2147483647L), Some((1, 2147483647L, two)))
  assert_eq(seq.find_by_weight(2147483648L), None)
  assert_eq(seq.find_by_weight(-1L), None)

  // Multi-leaf sum well beyond Int32::MAX across insert_at, update_at, update_by_id.
  let entries : Array[@sequence.SeqEntry[String]] = []
  for i in 0..<40 {
    entries.push(
      @sequence.SeqEntry::new(
        @base.NodeId::new((i + 1).to_uint64()),
        @base.NodeRev::new(1UL),
        1000000000,
        "x",
      ),
    )
  }
  let mut big = @sequence.PersistentSeq::from_array(entries)
  big.verify_invariants()
  assert_eq(big.total_weight(), 40000000000L)
  let extra = @sequence.SeqEntry::new(
    @base.NodeId::new(41UL),
    @base.NodeRev::new(1UL),
    2147483647,
    "y",
  )
  big = big.insert_at(20, extra)
  big.verify_invariants()
  assert_eq(big.total_weight(), 42147483647L)
  assert_eq(big.find_by_weight(20000000000L), Some((20, 20000000000L, extra)))
  let upd = @sequence.SeqEntry::new(
    @base.NodeId::new(41UL),
    @base.NodeRev::new(2UL),
    5,
    "z",
  )
  big = big.update_at(20, upd)
  big.verify_invariants()
  assert_eq(big.total_weight(), 40000000005L)
  big = big.update_by_id(
    @base.NodeId::new(41UL),
    @base.NodeRev::new(3UL),
    2147483647,
    "w",
  )
  big.verify_invariants()
  assert_eq(big.total_weight(), 42147483647L)
  let (after_del, _) = big.delete_at(20)
  after_del.verify_invariants()
  assert_eq(after_del.total_weight(), 40000000000L)
  let moved = after_del.move_range(0, 10, 30)
  moved.verify_invariants()
  assert_eq(moved.total_weight(), 40000000000L)
}
