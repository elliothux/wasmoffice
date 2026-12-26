///|
/// Stress, reference-replay parity, memory-budget, and 3-human + 1-agent
/// fixed-seed fuzz convergence tests for P48 XLSX collaboration.

///|
priv struct XlsxRng {
  mut state : UInt64
}

///|
fn XlsxRng::new(seed : UInt64) -> XlsxRng {
  { state: seed, }
}

///|
fn XlsxRng::next(self : XlsxRng) -> UInt64 {
  let mut x = self.state
  x = x ^ (x << 13)
  x = x ^ (x >> 7)
  x = x ^ (x << 17)
  self.state = x
  x
}

///|
fn XlsxRng::next_int(self : XlsxRng, bound : Int32) -> Int32 {
  if bound <= 1 {
    0
  } else {
    (self.next() % bound.to_uint64()).to_int()
  }
}

///|
test "P48 stress: 1,000-batch insert/delete stays <= 32 MiB and matches reference replay" {
  let wb = @xlsx.XlsxCollabWorkbook::new("stress-r1")
  wb.add_sheet("s1", "Sheet1", initial_rows=10_000, initial_cols=100)
  let rng = XlsxRng::new(0x5EED_4801_CAFE_BABEUL)
  for batch in 0..<1_000 {
    let vis = wb.axis_tree("s1", Row).unwrap().visible_len()
    let is_insert = batch % 3 != 2 || vis <= 20
    if is_insert {
      let pos = rng.next_int(vis + 1)
      let cnt = 1 + rng.next_int(5)
      let op = wb.make_insert_run_op("s1", Row, pos, cnt)
      let _ = wb.submit_axis_op(op)
    } else {
      let pos = rng.next_int(vis - 1)
      let op = wb.make_delete_axis_op("s1", Row, pos, 1)
      let _ = wb.submit_axis_op(op)
    }
    // Spot-check parity periodically during the run.
    if batch % 100 == 99 {
      assert_eq(wb.verify_axis_parity("s1", Row), true)
    }
  }
  let idx_bytes = wb.estimated_index_bytes()
  assert_true(idx_bytes <= @xlsx.DefaultMaxIndexBytes)
  assert_eq(wb.verify_axis_parity("s1", Row), true)
  // Spot-check bidirectional rank <-> AxisId invariant on 200 positions.
  let tree = wb.axis_tree("s1", Row).unwrap()
  let vis = tree.visible_len()
  for i in 0..<200 {
    let r = i * 37 % vis
    let aid = tree.rank_to_id(r).unwrap()
    assert_eq(tree.id_to_rank(aid), Some(r))
  }
}

///|
test "P48 fuzz: 3-human + 1-agent concurrent ops converge under shuffle and duplicates" {
  let replicas = ["human-1", "human-2", "human-3", "agent-1"]
  let wbs : Array[@xlsx.XlsxCollabWorkbook] = []
  for rid in replicas {
    let wb = @xlsx.XlsxCollabWorkbook::new(rid, generation="fuzz-g1")
    wb.add_sheet("s1", "Main", initial_rows=64, initial_cols=16)
    wbs.push(wb)
  }

  let rng = XlsxRng::new(0xA11C_E0B0_B0CA_F00DUL)
  let axis_ops : Array[@xlsx.AxisOp] = []
  let cell_ops : Array[@xlsx.CellWriteOp] = []
  let style_ops : Array[@xlsx.StyleWriteOp] = []

  // Each actor generates concurrent axis inserts, deletes, cell writes, formulas, and styles.
  for round in 0..<25 {
    let actor_idx = round % 4
    let wb = wbs[actor_idx]
    let actor = replicas[actor_idx]
    let is_agent = actor_idx == 3
    let kind = rng.next_int(5)
    if kind == 0 {
      let vis = wb.axis_tree("s1", Row).unwrap().visible_len()
      let pos = rng.next_int(vis + 1)
      let cnt = 1 + rng.next_int(2)
      let op = wb.make_insert_run_op(
        "s1",
        Row,
        pos,
        cnt,
        author_id=actor,
        is_agent_batch=is_agent,
        executor_id=if is_agent { actor } else { "" },
        batch_id="b-\{round}",
      )
      let _ = wb.submit_axis_op(op)
      axis_ops.push(op)
    } else if kind == 1 {
      let vis = wb.axis_tree("s1", Row).unwrap().visible_len()
      if vis > 8 {
        let pos = rng.next_int(vis)
        let op = wb.make_delete_axis_op(
          "s1",
          Row,
          pos,
          1,
          author_id=actor,
          is_agent_batch=is_agent,
          batch_id="b-\{round}",
        )
        let _ = wb.submit_axis_op(op)
        axis_ops.push(op)
      }
    } else if kind == 2 || kind == 3 {
      let vis_r = wb.axis_tree("s1", Row).unwrap().visible_len()
      let vis_c = wb.axis_tree("s1", Column).unwrap().visible_len()
      let r = rng.next_int(if vis_r > 6 { 6 } else { vis_r })
      let c = rng.next_int(if vis_c > 4 { 4 } else { vis_c })
      let addr = @xlsx.format_a1_addr(r, c)
      let content : @xlsx.CellContent = if kind == 2 {
        Number(rng.next_int(100).to_double())
      } else {
        Text("v\{round}")
      }
      let op = wb.capture_cell_write_a1(
        "s1",
        addr,
        content,
        author_id=actor,
        is_agent_batch=is_agent,
        batch_id="b-\{round}",
      )
      let _ = wb.apply_cell_write_op(op)
      cell_ops.push(op)
    } else {
      let ck = wb.cell_key_at("s1", rng.next_int(4), rng.next_int(3)).unwrap()
      let op : @xlsx.StyleWriteOp = {
        id: { replica_id: actor, counter: (round + 100).to_uint64(), step: 0U, },
        lamport: (round + 50).to_uint64(),
        author_id: actor,
        cell: ck,
        prop_key: if round % 2 == 0 {
          "bold"
        } else {
          "fillColor"
        },
        value: if round % 2 == 0 {
          "true"
        } else {
          "#DDEEFF"
        },
        batch_id: "st-\{round}",
      }
      let _ = wb.apply_style_write_op(op)
      style_ops.push(op)
    }
  }

  // Deliver all ops to every replica in different shuffled orders with duplicates!
  for r_idx in 0..<wbs.length() {
    let wb = wbs[r_idx]
    let perm_rng = XlsxRng::new(
      0x1234_5678_9ABC_DEF0UL + r_idx.to_uint64() * 997UL,
    )
    let a_copy = axis_ops.copy()
    let mut i = a_copy.length() - 1
    while i > 0 {
      let j = perm_rng.next_int(i + 1)
      let tmp = a_copy[i]
      a_copy[i] = a_copy[j]
      a_copy[j] = tmp
      i = i - 1
    }
    for op in a_copy {
      let _ = wb.submit_axis_op(op)
      // Duplicate resend must be idempotent.
      assert_eq(wb.submit_axis_op(op), false)
    }
    let c_copy = cell_ops.copy()
    let mut k = c_copy.length() - 1
    while k > 0 {
      let j = perm_rng.next_int(k + 1)
      let tmp = c_copy[k]
      c_copy[k] = c_copy[j]
      c_copy[j] = tmp
      k = k - 1
    }
    for op in c_copy {
      let _ = wb.apply_cell_write_op(op)
      assert_eq(wb.apply_cell_write_op(op), false)
    }
    for op in style_ops {
      let _ = wb.apply_style_write_op(op)
    }
    assert_eq(wb.verify_axis_parity("s1", Row), true)
    assert_eq(wb.verify_axis_parity("s1", Column), true)
  }

  // All 4 replicas MUST converge to the exact same normalized state digest!
  let ref_digest = wbs[0].state_digest()
  let ref_conflict = wbs[0].has_blocking_conflicts()
  for i in 1..<wbs.length() {
    assert_eq(wbs[i].state_digest(), ref_digest)
    assert_eq(wbs[i].has_blocking_conflicts(), ref_conflict)
  }
}
